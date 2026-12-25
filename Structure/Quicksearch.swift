import SwiftUI

// MARK: - Быстрый поиск в тулбаре
//
// Ищет по словам, сразу и без модели. Если нужного нет, последняя строка открывает
// раздел «Поиск» с тем же запросом — там поиск по смыслу.

struct WorkspaceSearchBar: View {
    let project: WritingProject
    var scope: SearchScope = .book
    /// Перейти к поиску по смыслу с этим запросом.
    let onDeepSearch: (String) -> Void
    let onSelect: (SearchResult) -> Void

    @State private var query = ""
    @State private var results: [SearchResult] = []
    @State private var isExpanded = false
    /// Номер строки; строка после последнего результата — «Искать по смыслу».
    @State private var selected = 0
    @State private var searchTask: Task<Void, Never>? = nil
    @FocusState private var isFocused: Bool

    private static let limit = 12
    private static let rowHeight: CGFloat = 48

    var body: some View {
        SearchField(prompt: "Search documents...", text: $query, isFocused: $isFocused,
                    onMove: { selected = min(max(selected + $0, 0), results.count) },
                    onSubmit: { choose(selected) },
                    onClear: clear)
            .onChange(of: query) { _, text in schedule(text) }
            .onChange(of: isFocused) { _, focused in if !focused { isExpanded = false } }
            .popover(isPresented: $isExpanded, arrowEdge: .bottom) { dropdown }
    }

    private var dropdown: some View {
        VStack(alignment: .leading, spacing: 0) {
            if results.isEmpty {
                Text("Точных совпадений нет")
                    .font(.callout)
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .padding(.horizontal, Theme.Spacing.m)
                    .frame(height: 36)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(results.enumerated()), id: \.element.id) { i, result in
                                Button { choose(i) } label: {
                                    ExactResultLabel(result: result, isHighlighted: selected == i)
                                        .frame(height: Self.rowHeight - 14)
                                        .listRowSelection(selected == i)
                                }
                                .buttonStyle(.plain)
                                .onHover { if $0 { selected = i } }
                            }
                        }
                    }
                    .frame(height: min(CGFloat(results.count), 8) * Self.rowHeight)
                    .onChange(of: selected) { _, i in
                        if results.indices.contains(i) { proxy.scrollTo(results[i].id) }
                    }
                }
            }

            Divider().padding(.vertical, Theme.Spacing.xxs)

            Button { choose(results.count) } label: {
                HStack(spacing: Theme.Spacing.xs) {
                    Image(systemName: "sparkle.magnifyingglass")
                        .font(.callout)
                        .frame(width: 20)
                    Text("Искать по смыслу")
                        .font(.body)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Theme.Palette.accent)
                .listRowSelection(selected == results.count)
            }
            .buttonStyle(.plain)
            .onHover { if $0 { selected = results.count } }
        }
        .padding(.vertical, Theme.Spacing.xs)
        .frame(width: 380)
        .background(Theme.Palette.background)
    }

    // MARK: - Логика

    private func schedule(_ text: String) {
        searchTask?.cancel()
        let text = text.trimmingCharacters(in: .whitespaces)
        guard text.count > 1 else {
            results = []
            isExpanded = false
            return
        }
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            results = Array(EmbeddingService.shared
                .keywordSearch(query: text, in: project, types: scope.keywordTypes).prefix(Self.limit))
            selected = 0
            isExpanded = true
        }
    }

    private func choose(_ i: Int) {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        // Нажали Return раньше, чем появились результаты
        guard isExpanded else { schedule(query); return }
        if results.indices.contains(i) {
            guard results[i].isAlive else { schedule(query); return }
            onSelect(results[i])
        } else {
            onDeepSearch(text)
        }
        clear()
    }

    private func clear() {
        searchTask?.cancel()
        query = ""
        results = []
        isExpanded = false
        isFocused = false
    }
}
