import Foundation
import Combine
import SwiftData

// MARK: - Search Result

struct SearchResult: Identifiable {
    let id = UUID()
    let type: SearchResultType
    let title: String
    let snippet: String
    let score: Float
    // Целевые объекты — только один будет заполнен
    var chapter: Chapter?           = nil
    var character: Character?       = nil
    var worldResource: WorldResource?       = nil
    var worldConcept: WorldConcept?         = nil
    var worldStructure: WorldStructure?     = nil
    var worldMetaphysics: MetaphysicsConcept? = nil
    // Screenplay
    var scene: ScreenScene?          = nil
    var screenRole: ScreenRole?     = nil
    var location: WorldLocation?    = nil
    /// Событие таймлайна.
    var eventID: UUID?              = nil
    /// Место в книге: по нему ставится звезда в созвездии.
    var position: BookPosition?     = nil
    /// Найденные слова внутри `snippet`.
    var highlight: NSRange?          = nil
    /// Уверенность 0...1, что это нужное место. nil — модель не откалибрована или поиск по словам.
    var confidence: Float?           = nil
    /// Куда перейти в тексте главы.
    var jump: TextJump?              = nil
}

/// Место внутри главы или сцены.
nonisolated struct BookPosition: Equatable, Sendable {
    /// Номер главы с нуля и сколько их всего.
    let unit: Int
    let count: Int
    /// 0 — начало главы, 1 — конец.
    let share: Double
    let range: NSRange

    init(unit: Int, count: Int, range: NSRange, length: Int) {
        self.unit = unit
        self.count = count
        self.range = range
        share = min(1, (Double(range.location) + Double(range.length) / 2) / Double(max(length, 1)))
    }
}

extension SearchResult {
    /// false — найденное успели удалить.
    var isAlive: Bool {
        let models: [(any PersistentModel)?] = [chapter, character, worldResource, worldConcept, worldStructure,
                                                worldMetaphysics, scene, screenRole, location]
        let found = models.compactMap { $0 }
        return found.isEmpty ? eventID != nil : found.allSatisfy { !$0.isDeleted && $0.modelContext != nil }
    }
}

enum SearchResultType: String {
    case chapter        = "Глава"
    case character      = "Персонаж"
    case worldResource  = "Сила или ресурс"
    case worldConcept   = "Идея"
    case worldStructure = "Организация"
    case metaphysics    = "Закон"
    case location       = "Локация"
    case timelineEvent  = "Событие"
    case scene          = "Сцена"
    case screenRole     = "Роль"

    var icon: String {
        switch self {
        case .chapter:        return "doc.text"
        case .character:      return "person"
        case .worldResource:  return "sparkles"
        case .worldConcept:   return "lightbulb"
        case .worldStructure: return "building.columns"
        case .metaphysics:    return "atom"
        case .location:       return "mappin.and.ellipse"
        case .timelineEvent:  return "calendar.day.timeline.left"
        case .scene:          return "film"
        case .screenRole:     return "person"
        }
    }
}

// MARK: - Chunking

/// A text chunk produced by sentence-aware chunking. Carries its position within the parent.
nonisolated struct ChunkWithParent: Sendable {
    let chunkText: String
    let chunkIndex: Int
    /// Место в исходном тексте.
    let range: NSRange
}

// MARK: - Search Mode

enum SearchMode: String, CaseIterable {
    case semantic = "По смыслу"
    case keyword  = "По словам"
    case combined = "Комбинированный"}

// MARK: - Embedding Service

@MainActor
final class EmbeddingService: ObservableObject {

    static let shared = EmbeddingService()

    private var embedder: HarrierEmbedder?

    /// Пороги и кривая уверенности текущей модели (calibration.json рядом с весами).
    private(set) var calibration = ModelCalibration.fallback

    @Published var isReady = false
    @Published var isSearching = false

    /// Книги, которые сейчас есть в базе. nil — список ещё не получен.
    private var existingProjects: Set<UUID>? = nil

    private init() {
        Task { await load() }
    }

    private func load() async {
        guard let url = Bundle.main.url(forResource: HarrierEmbedder.folderName, withExtension: nil) else {
            print("🔎HARRIER load: папка \(HarrierEmbedder.folderName) NOT FOUND in bundle")
            return
        }
        do {
            embedder = try await HarrierEmbedder(directory: url)
            calibration = ModelCalibration.load(from: url)
            isReady = true
            if let existingProjects { await embedder?.keepOnly(existingProjects) }
            print("🔎HARRIER load done")
        } catch {
            print("🔎HARRIER load error = \(error)")
        }
    }

    // MARK: - Главный метод поиска

    func search(query: String, in project: WritingProject, mode: SearchMode = .combined) async -> [SearchResult] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }

        isSearching = true
        defer { isSearching = false }

        switch mode {
        case .keyword:
            return keywordSearch(query: q, in: project)
        case .semantic:
            return await semanticSearch(query: q, in: project)
        case .combined:
            // Запускаем оба параллельно, затем объединяем
            async let semantic = semanticSearch(query: q, in: project)
            let keyword = keywordSearch(query: q, in: project)
            let semResults = await semantic
            return merge(semantic: semResults, keyword: keyword)
        }
    }

    // MARK: - Semantic Search (главы + персонажи)

    func semanticSearch(query: String, in project: WritingProject) async -> [SearchResult] {
        guard isReady else { return [] }
        guard let queryEmbedding = await embed(text: query, isQuery: true) else { return [] }

        var results: [SearchResult] = []
        let chunkSlot = VectorSlot(project: project.id, kind: .chunk)
        let cardSlot = VectorSlot(project: project.id, kind: .card)
        var chunkTexts: [String] = []
        var cardTexts: [String] = []

        for chapter in project.chapters ?? [] {
            let text = [chapter.title, chapter.text].filter { !$0.isEmpty }.joined(separator: " ")
            guard !text.isEmpty else { continue }

            let chunks = await chunkText(text)
            chunkTexts += chunks.map(\.chunkText)
            var bestScore: Float = 0
            var bestChunkText = ""
            for chunk in chunks {
                guard let emb = await vector(for: chunk.chunkText, slot: chunkSlot) else { continue }
                let score = cosineSimilarity(queryEmbedding, emb)
                if score > bestScore { bestScore = score; bestChunkText = chunk.chunkText }
            }

            if bestScore > calibration.searchThreshold {
                results.append(SearchResult(
                    type: .chapter,
                    title: chapter.title.isEmpty ? "Без названия" : chapter.title,
                    snippet: String(bestChunkText.prefix(150)),
                    score: bestScore,
                    chapter: chapter
                ))
            }
        }

        for character in project.characters ?? [] {
            let text = [character.name, character.role, character.biography,
                        character.appearance, character.plotRole]
                .filter { !$0.isEmpty }.joined(separator: " ")
            guard !text.isEmpty else { continue }
            cardTexts.append(text)
            guard let emb = await vector(for: text, slot: cardSlot) else { continue }
            let score = cosineSimilarity(queryEmbedding, emb)
            if score > calibration.searchThreshold {
                let snippet = [character.role, character.biography].first(where: { !$0.isEmpty }) ?? ""
                results.append(SearchResult(
                    type: .character,
                    title: character.name,
                    snippet: String(snippet.prefix(120)),
                    score: score,
                    character: character
                ))
            }
        }

        // У сценария глав нет, его фрагменты читает другой поиск — их не трогаем
        if !chunkTexts.isEmpty { await finishPass(chunkSlot, texts: chunkTexts) }
        await finishPass(cardSlot, texts: cardTexts)
        return results.sorted { $0.score > $1.score }
    }

    // MARK: - Merge: объединение семантики и ключевых слов

    private func merge(semantic: [SearchResult], keyword: [SearchResult]) -> [SearchResult] {
        var merged: [String: SearchResult] = [:]

        // Ключ для дедупликации — тип + заголовок (lower-cased для надёжности)
        func key(_ r: SearchResult) -> String { "\(r.type.rawValue):\(r.title.lowercased())" }

        for result in semantic {
            merged[key(result)] = result
        }

        for result in keyword {
            let k = key(result)
            if let existing = merged[k] {
                // Оба метода нашли один элемент — берём лучший score и дополнительно бустим
                let combined = min(max(existing.score, result.score) + 0.05, 1.0)
                merged[k] = SearchResult(
                    type: existing.type,
                    title: existing.title,
                    snippet: existing.snippet.isEmpty ? result.snippet : existing.snippet,
                    score: combined,
                    chapter: existing.chapter,
                    character: existing.character,
                    worldResource: existing.worldResource ?? result.worldResource,
                    worldConcept: existing.worldConcept ?? result.worldConcept,
                    worldStructure: existing.worldStructure ?? result.worldStructure,
                    worldMetaphysics: existing.worldMetaphysics ?? result.worldMetaphysics
                )
            } else {
                // Только keyword нашёл (мироустройство, таймлайн) — включаем как есть
                merged[k] = result
            }
        }

        return merged.values.sorted { $0.score > $1.score }
    }

    // MARK: - Sentence-Aware Chunking with Overlap

    /// Public API: splits `text` into sentence-aware chunks with a small overlap between neighbors.
    func chunkText(_ text: String) async -> [ChunkWithParent] {
        await embedder?.chunks(of: text) ?? []
    }

    // MARK: - Embedding

    /// nil — модель не загружена или поиск уже отменён.
    func embed(text: String, isQuery: Bool = false) async -> [Float]? {
        guard let embedder, !Task.isCancelled else { return nil }
        return await embedder.embed(text, isQuery: isQuery)
    }

    /// Вектор текста книги (не запроса).
    func vector(for text: String, slot: VectorSlot?) async -> [Float]? {
        guard let embedder, !Task.isCancelled else { return nil }
        return await embedder.embed(text, slot: slot)
    }

    // MARK: - Кэш векторов на диске

    /// Вызывать только после полного, не прерванного прохода по книге.
    func finishPass(_ slot: VectorSlot, texts: [String]) async {
        guard !Task.isCancelled else { return }
        await embedder?.finishPass(slot, texts: texts)
    }

    /// Список книг изменился: векторы удалённых книг больше не нужны.
    func projectsChanged(_ ids: Set<UUID>) async {
        // Пустой список сразу после запуска — скорее всего, база или iCloud ещё не загрузились
        guard !ids.isEmpty || existingProjects != nil else { return }
        existingProjects = ids
        await embedder?.keepOnly(ids)
    }

    /// nil — модель ещё не загружена.
    func cacheSize() async -> Int? { await embedder?.diskUsage() }

    func clearCache() async { await embedder?.clearCache() }

    private func cosineSimilarity(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count else { return 0 }
        return zip(a, b).reduce(0) { $0 + $1.0 * $1.1 }
    }
}
