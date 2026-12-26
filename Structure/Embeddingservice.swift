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

// MARK: - Embedding Service

@MainActor
final class EmbeddingService: ObservableObject {

    static let shared = EmbeddingService()

    private var embedder: HarrierEmbedder?

    /// Пороги и кривая уверенности текущей модели (calibration.json рядом с весами).
    private(set) var calibration = ModelCalibration.fallback

    @Published var isReady = false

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
}
