import Foundation
import Combine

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
}

enum SearchResultType: String {
    case chapter        = "Глава"
    case character      = "Персонаж"
    case worldResource  = "Ресурс мира"
    case worldConcept   = "Концепция"
    case worldStructure = "Структура мира"
    case metaphysics    = "Метафизика"
    case scene          = "Сцена"
    case screenRole     = "Роль"
    var icon: String {
        switch self {
        case .chapter:        return "doc.text"
        case .character:      return "person.fill"
        case .worldResource:  return "sparkles"
        case .worldConcept:   return "lightbulb.fill"
        case .worldStructure: return "building.columns.fill"
        case .metaphysics:    return "atom"
        case .scene:          return "film"
        case .screenRole:     return "person.crop.rectangle"
        }
    }
}

// MARK: - Chunking

/// A text chunk produced by sentence-aware chunking. Carries its position within the parent.
nonisolated struct ChunkWithParent: Sendable {
    let chunkText: String
    let chunkIndex: Int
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

    /// Порог косинуса, ниже которого результат не показываем. Проверен для harrier-270m-lit
    /// на романе из 31 главы и пробных проектах: лучшие оценки по посторонним запросам не выше
    /// 0.22, верные ответы обычно 0.3–0.6, запросы из одного слова — от 0.28.
    /// После замены весов откалибровать заново.
    static let semanticThreshold: Float = 0.25

    @Published var isReady = false
    @Published var isSearching = false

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
            isReady = true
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

    // MARK: - Keyword Search (по всем типам данных)

    func keywordSearch(query: String, in project: WritingProject) -> [SearchResult] {
        let terms = query.lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { $0.count > 1 }
        guard !terms.isEmpty else { return [] }

        var results: [SearchResult] = []

        // Главы — по названию и тексту
        for chapter in project.chapters ?? [] {
            let fields = [chapter.title, chapter.text, chapter.notes]
            if let (score, snippet) = keywordScore(terms: terms, in: fields, fullText: chapter.text) {
                results.append(SearchResult(
                    type: .chapter,
                    title: chapter.title.isEmpty ? "Без названия" : chapter.title,
                    snippet: snippet,
                    score: score,
                    chapter: chapter
                ))
            }
        }

        // Персонажи — по всем полям
        for character in project.characters ?? [] {
            let fields = [character.name, character.role, character.biography,
                         character.appearance, character.plotRole,
                         character.abilities]
            let fullText = fields.joined(separator: " ")
            if let (score, snippet) = keywordScore(terms: terms, in: fields, fullText: fullText) {
                results.append(SearchResult(
                    type: .character,
                    title: character.name,
                    snippet: snippet,
                    score: score,
                    character: character
                ))
            }
        }

        // Сцены (сценарий) — ищем по заголовку, заметкам и текстам всех вариаций
        for scene in project.scenes ?? [] {
            let variationTexts = scene.variations.map { $0.text }
            let allVariationsText = variationTexts.joined(separator: " ")
            let fields = [scene.title, allVariationsText, scene.notes]
            let bestSnippetSource = variationTexts.first(where: { !$0.isEmpty }) ?? scene.text
            if let (score, snippet) = keywordScore(terms: terms, in: fields, fullText: bestSnippetSource) {
                results.append(SearchResult(
                    type: .scene,
                    title: scene.title.isEmpty ? "Без названия" : scene.title,
                    snippet: snippet,
                    score: score,
                    scene: scene
                ))
            }
        }

        // Роли (сценарий)
        for role in project.screenRoles ?? [] {
            let fields = [role.name, role.role, role.biography, role.appearance, role.plotRole, role.abilities]
            let fullText = fields.joined(separator: " ")
            if let (score, snippet) = keywordScore(terms: terms, in: fields, fullText: fullText) {
                results.append(SearchResult(
                    type: .screenRole,
                    title: role.name,
                    snippet: snippet,
                    score: score,
                    screenRole: role
                ))
            }
        }

        // Мироустройство
        if let world = project.worldBuilding {

            for resource in world.resources ?? [] {
                let fields = [resource.name, resource.details, resource.rules, resource.limitations]
                if let (score, snippet) = keywordScore(terms: terms, in: fields, fullText: fields.joined(separator: " ")) {
                    results.append(SearchResult(
                        type: .worldResource,
                        title: resource.name,
                        snippet: snippet,
                        score: score,
                        worldResource: resource
                    ))
                }
            }

            for concept in world.concepts ?? [] {
                let fields = [concept.name, concept.details, concept.category]
                if let (score, snippet) = keywordScore(terms: terms, in: fields, fullText: fields.joined(separator: " ")) {
                    results.append(SearchResult(
                        type: .worldConcept,
                        title: concept.name,
                        snippet: snippet,
                        score: score,
                        worldConcept: concept
                    ))
                }
            }

            for structure in world.structures ?? [] {
                let fields = [structure.name, structure.type, structure.details]
                if let (score, snippet) = keywordScore(terms: terms, in: fields, fullText: fields.joined(separator: " ")) {
                    results.append(SearchResult(
                        type: .worldStructure,
                        title: structure.name,
                        snippet: snippet,
                        score: score,
                        worldStructure: structure
                    ))
                }
            }

            for meta in world.metaphysics ?? [] {
                let fields = [meta.name, meta.details, meta.implications]
                if let (score, snippet) = keywordScore(terms: terms, in: fields, fullText: fields.joined(separator: " ")) {
                    results.append(SearchResult(
                        type: .metaphysics,
                        title: meta.name,
                        snippet: snippet,
                        score: score,
                        worldMetaphysics: meta
                    ))
                }
            }
        }

        return results.sorted { $0.score > $1.score }
    }

    // MARK: - Semantic Chapter Search

    func semanticChapterSearch(
        query: String,
        chapters: [Chapter],
        threshold: Float = EmbeddingService.semanticThreshold,
        onProgress: @escaping () -> Void = {},
        onResult: @escaping (SearchResult) -> Void
    ) async {
        guard isReady else { return }
        guard let queryEmbedding = await embed(text: query, isQuery: true) else { print("🔎HARRIER query embed FAILED (isReady=\(isReady))"); return }

        for chapter in chapters {
            // Прогресс считаем по всем просмотренным, а не только по найденным
            defer { if !Task.isCancelled { onProgress() } }

            guard !chapter.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let fullText = [chapter.title, chapter.text].filter { !$0.isEmpty }.joined(separator: " ")
            guard !fullText.isEmpty else { continue }

            // Sentence-aware chunking with overlap
            let chunks = await chunkText(fullText)
            guard !chunks.isEmpty else { continue }

            var bestScore: Float = 0
            var bestChunkText = ""

            for chunk in chunks {
                guard let chunkEmb = await embed(text: chunk.chunkText) else { continue }
                let score = cosineSimilarity(queryEmbedding, chunkEmb)
                if score > bestScore {
                    bestScore = score
                    bestChunkText = chunk.chunkText
                }
            }

            guard !Task.isCancelled else { return }
            print("🔎HARRIER bestScore=\(bestScore) (threshold \(threshold))")
            if bestScore > threshold {
                // Small-to-Big: matched via chunk, return parent chapter; chunk text is the snippet
                onResult(SearchResult(
                    type: .chapter,
                    title: chapter.title.isEmpty ? "Без названия" : chapter.title,
                    snippet: String(bestChunkText.prefix(150)),
                    score: bestScore,
                    chapter: chapter
                ))
            }

            await Task.yield()
        }
    }

    // MARK: - Semantic Scene Search

    func semanticSceneSearch(
        query: String,
        scenes: [ScreenScene],
        threshold: Float = EmbeddingService.semanticThreshold,
        onProgress: @escaping () -> Void = {},
        onResult: @escaping (SearchResult) -> Void
    ) async {
        guard isReady else { return }
        guard let queryEmbedding = await embed(text: query, isQuery: true) else { print("🔎HARRIER query embed FAILED (isReady=\(isReady))"); return }

        for scene in scenes {
            // Прогресс считаем по всем просмотренным, а не только по найденным
            defer { if !Task.isCancelled { onProgress() } }

            let variationTexts = scene.variations.map { $0.text }.filter { !$0.isEmpty }
            let fullText = ([scene.title] + variationTexts).filter { !$0.isEmpty }.joined(separator: " ")
            guard !fullText.isEmpty else { continue }

            let chunks = await chunkText(fullText)
            guard !chunks.isEmpty else { continue }

            var bestScore: Float = 0
            var bestChunkText = ""

            for chunk in chunks {
                guard let chunkEmb = await embed(text: chunk.chunkText) else { continue }
                let score = cosineSimilarity(queryEmbedding, chunkEmb)
                if score > bestScore {
                    bestScore = score
                    bestChunkText = chunk.chunkText
                }
            }

            guard !Task.isCancelled else { return }
            print("🔎HARRIER bestScore=\(bestScore) (threshold \(threshold))")
            if bestScore > threshold {
                // Small-to-Big: matched via chunk, return parent scene
                onResult(SearchResult(
                    type: .scene,
                    title: scene.title.isEmpty ? "Без названия" : scene.title,
                    snippet: String(bestChunkText.prefix(150)),
                    score: bestScore,
                    scene: scene
                ))
            }

            await Task.yield()
        }
    }

    // MARK: - Semantic Search (главы + персонажи)

    func semanticSearch(query: String, in project: WritingProject) async -> [SearchResult] {
        guard isReady else { return [] }
        guard let queryEmbedding = await embed(text: query, isQuery: true) else { return [] }

        var results: [SearchResult] = []

        for chapter in project.chapters ?? [] {
            let text = [chapter.title, chapter.text].filter { !$0.isEmpty }.joined(separator: " ")
            guard !text.isEmpty else { continue }

            let chunks = await chunkText(text)
            var bestScore: Float = 0
            var bestChunkText = ""
            for chunk in chunks {
                guard let emb = await embed(text: chunk.chunkText) else { continue }
                let score = cosineSimilarity(queryEmbedding, emb)
                if score > bestScore { bestScore = score; bestChunkText = chunk.chunkText }
            }

            if bestScore > EmbeddingService.semanticThreshold {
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
            guard !text.isEmpty, let emb = await embed(text: text) else { continue }
            let score = cosineSimilarity(queryEmbedding, emb)
            if score > EmbeddingService.semanticThreshold {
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

    // MARK: - Keyword Scoring

    /// Возвращает (score, snippet) если хотя бы один термин найден
    private func keywordScore(terms: [String], in fields: [String], fullText: String) -> (Float, String)? {
        let lowerFields = fields.map { $0.lowercased() }

        var matchCount = 0
        var totalWeight: Float = 0
        var bestSnippet = ""

        for term in terms {
            for (i, field) in lowerFields.enumerated() {
                if field.contains(term) {
                    matchCount += 1
                    // Первое поле (обычно название) весит больше
                    totalWeight += i == 0 ? 2.0 : 1.0

                    if bestSnippet.isEmpty {
                        bestSnippet = makeSnippet(from: fields[i], query: term)
                    }
                }
            }
        }

        guard matchCount > 0 else { return nil }

        // Нормализуем score: совпадение в названии (вес 2) vs тексте (вес 1).
        // Диапазон 0.3–0.95: title-only → ~0.3, полное покрытие → ~0.95.
        let maxPossible = Float(terms.count) * 2.0   // лучший случай: все термины в названии
        let normalized = min(totalWeight / maxPossible, 1.0)
        let score = Float(0.30) + normalized * Float(0.65)

        return (score, bestSnippet)
    }

    // MARK: - Sentence-Aware Chunking with Overlap

    /// Public API: splits `text` into sentence-aware chunks with a small overlap between neighbors.
    func chunkText(_ text: String) async -> [ChunkWithParent] {
        await embedder?.chunks(of: text) ?? []
    }

    // MARK: - Embedding

    /// nil — модель не загружена или поиск уже отменён.
    private func embed(text: String, isQuery: Bool = false) async -> [Float]? {
        guard let embedder, !Task.isCancelled else { return nil }
        return await embedder.embed(text, isQuery: isQuery)
    }

    private func cosineSimilarity(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count else { return 0 }
        return zip(a, b).reduce(0) { $0 + $1.0 * $1.1 }
    }

    private func makeSnippet(from text: String, query: String) -> String {
        let words = query.lowercased().components(separatedBy: .whitespaces)
        let lower = text.lowercased()
        for word in words {
            if let range = lower.range(of: word) {
                let start = lower.index(range.lowerBound, offsetBy: -60, limitedBy: lower.startIndex) ?? lower.startIndex
                let end   = lower.index(range.upperBound, offsetBy: 80,  limitedBy: lower.endIndex)   ?? lower.endIndex
                return "..." + String(text[start..<end]) + "..."
            }
        }
        return String(text.prefix(120))
    }
}
