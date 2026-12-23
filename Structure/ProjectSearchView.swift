import SwiftUI

// MARK: - SearchScope
//
// Передаётся при вызове ProjectSearchView — определяет, что именно искать.
// Каждый воркспейс создаёт свой набор:
//
//   BookWorkspace:
//     ProjectSearchView(project: project, scope: .book, ...)
//
//   ScreenplayWorkspace (пример будущего):
//     ProjectSearchView(project: project, scope: .screenplay, ...)

struct SearchScope {
    var allowKeywordTypes: Set<SearchResultType>    // Типы для быстрого поиска по словам
    var allowSemanticChapters: Bool                  // Включать ли глубокий семантический поиск по тексту глав
    var allowSemanticScenes: Bool                    // Включать ли семантический поиск по сценам

    // Готовые пресеты для разных воркспейсов
    static let book = SearchScope(
        allowKeywordTypes: [.chapter, .character, .worldResource,
                            .worldConcept, .worldStructure, .metaphysics],
        allowSemanticChapters: true,
        allowSemanticScenes: false
    )

    static let screenplay = SearchScope(
        allowKeywordTypes: [.scene, .screenRole],
        allowSemanticChapters: false,
        allowSemanticScenes: true
    )

    static let novel = SearchScope(
        allowKeywordTypes: [.chapter, .character],
        allowSemanticChapters: true,
        allowSemanticScenes: false
    )
}

// MARK: - ProjectSearchView

struct ProjectSearchView: View {
    let project: WritingProject
    let scope: SearchScope
    var onChapterSelect: (Chapter) -> Void = { _ in }
    var onCharacterSelect: (Character) -> Void = { _ in }
    var onSceneSelect: (ScreenScene) -> Void = { _ in }
    var onScreenRoleSelect: (ScreenRole) -> Void = { _ in }

    @ObservedObject private var service = EmbeddingService.shared

    // Keyword search
    @State private var query = ""
    @State private var keywordResults: [SearchResult] = []
    @State private var keywordTask: Task<Void, Never>? = nil

    // Semantic search
    @State private var semanticResults: [SearchResult] = []
    /// Уверенность по id главы или сцены. Пусто, пока поиск не закончен.
    @State private var confidences: [UUID: Float] = [:]
    @State private var semanticTask: Task<Void, Never>? = nil
    @State private var isSemanticRunning = false
    @State private var semanticProgress: Int = 0
    @State private var semanticTotal: Int = 0

    // UI state
    @State private var showEmpty = false
    @State private var emptyDelayTask: Task<Void, Never>? = nil
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            searchFieldView
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

            Divider()

            if showEmpty && semanticResults.isEmpty && !isSemanticRunning {
                ContentUnavailableView(
                    "Ничего не найдено",
                    systemImage: "doc.text.magnifyingglass",
                    description: Text("Попробуйте другую формулировку")
                )
            } else {
                ConstellationView(
                    query: query,
                    nodes: constellationNodes,
                    processingProgress: semanticTotal > 0
                        ? Float(semanticProgress) / Float(semanticTotal)
                        : 1.0,
                    isProcessing: isSemanticRunning,
                    onSelect: { node in
                        if let result = semanticResults.first(where: { $0.id == node.id }) {
                            handleSelect(result)
                        }
                    }
                )
            }
        }
        .background(Color("PrimaryAccent"))
    }

    // ── TextField — единственный экземпляр во всём view ────────────────
    private var searchFieldView: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(isSearchFocused ? Color("AccentColor") : Color("SecondaryText"))
                .font(.system(size: 15))
                .animation(.easeInOut(duration: 0.15), value: isSearchFocused)

            TextField("Поиск по проекту...", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .focused($isSearchFocused)
                .onSubmit { runSearch() }
                .onChange(of: query) { _, new in scheduleSearch(new) }

            if isSemanticRunning {
                ProgressView()
                    .controlSize(.small)
                    .help("Семантический поиск: \(semanticProgress)/\(semanticTotal) глав")
            } else if !query.isEmpty {
                Button { clearSearch() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color("SecondaryText").opacity(0.6))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .background(Color("Editor"), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color("AccentColor").opacity(isSearchFocused ? 0.3 : 0), lineWidth: 1)
                .animation(.easeInOut(duration: 0.15), value: isSearchFocused)
        )
    }

    // MARK: - Constellation Data

    private var constellationNodes: [ConstellationNode] {
        semanticResults.map { r in
            ConstellationNode(id: r.id, chapter: r.title, score: r.score, snippet: r.snippet, type: r.type,
                              strength: service.calibration.strength(r.score),
                              confidence: (r.chapter?.id ?? r.scene?.id).flatMap { confidences[$0] })
        }
    }

    // MARK: - Logic

    private func scheduleSearch(_ text: String) {
        keywordTask?.cancel()
        semanticTask?.cancel()
        emptyDelayTask?.cancel()
        showEmpty = false

        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            clearSearch()
            return
        }

        // Keyword — дебаунс 150ms (только для showEmpty-детекции)
        keywordTask = Task {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            let found = service.keywordSearch(query: trimmed, in: project)
                .filter { scope.allowKeywordTypes.contains($0.type) }
            await MainActor.run { keywordResults = found }
        }

        // Semantic — после 400ms паузы
        if scope.allowSemanticChapters || scope.allowSemanticScenes {
            semanticTask = Task {
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                await runSemanticSearch(query: trimmed)
            }
        }

        // "Ничего не найдено" — только через 2 секунды
        emptyDelayTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeInOut(duration: 0.3)) {
                    showEmpty = true
                }
            }
        }
    }

    private func runSearch() {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        scheduleSearch(trimmed)
    }

    private func runSemanticSearch(query: String) async {
        if scope.allowSemanticScenes {
            let scenes = project.scenes ?? []
            guard !scenes.isEmpty else { return }

            await MainActor.run {
                semanticResults = []
                confidences = [:]
                isSemanticRunning = true
                semanticProgress = 0
                semanticTotal = scenes.count
            }

            let found = await service.semanticSceneSearch(
                query: query,
                scenes: scenes,
                onProgress: { semanticProgress += 1 }
            ) { result in
                var updated = semanticResults
                updated.append(result)
                updated.sort { $0.score > $1.score }
                semanticResults = updated
            }
            guard !Task.isCancelled else { return }
            confidences = found
        } else if scope.allowSemanticChapters {
            let chapters = project.chapters ?? []
            guard !chapters.isEmpty else { return }

            await MainActor.run {
                semanticResults = []
                confidences = [:]
                isSemanticRunning = true
                semanticProgress = 0
                semanticTotal = chapters.count
            }

            let found = await service.semanticChapterSearch(
                query: query,
                chapters: chapters,
                onProgress: { semanticProgress += 1 }
            ) { result in
                var updated = semanticResults
                updated.append(result)
                updated.sort { $0.score > $1.score }
                semanticResults = updated
            }
            guard !Task.isCancelled else { return }
            confidences = found
        }

        await MainActor.run {
            isSemanticRunning = false
        }
    }

    private func clearSearch() {
        keywordTask?.cancel()
        semanticTask?.cancel()
        emptyDelayTask?.cancel()
        query = ""
        keywordResults = []
        semanticResults = []
        confidences = [:]
        isSemanticRunning = false
        showEmpty = false
    }

    private func handleSelect(_ result: SearchResult) {
        if let chapter    = result.chapter    { onChapterSelect(chapter) }
        if let character  = result.character  { onCharacterSelect(character) }
        if let scene      = result.scene      { onSceneSelect(scene) }
        if let screenRole = result.screenRole { onScreenRoleSelect(screenRole) }
    }
}
