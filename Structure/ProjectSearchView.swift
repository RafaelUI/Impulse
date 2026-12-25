import SwiftUI
import SwiftData

// MARK: - Что искать
//
// У каждого рабочего пространства свой набор: в книге — главы и всё о мире, в сценарии — сцены и роли.

struct SearchScope {
    /// Типы для точных совпадений.
    var keywordTypes: Set<SearchResultType>
    /// Искать по смыслу в сценах, а не в главах.
    var usesScenes: Bool

    static let book = SearchScope(
        keywordTypes: [.chapter, .character, .location, .worldStructure, .metaphysics,
                       .worldResource, .worldConcept, .timelineEvent],
        usesScenes: false
    )

    static let screenplay = SearchScope(
        keywordTypes: [.scene, .screenRole, .timelineEvent],
        usesScenes: true
    )

    static let novel = SearchScope(
        keywordTypes: [.chapter, .character],
        usesScenes: false
    )
}

// MARK: - Состояние поиска
//
// Живёт в рабочем пространстве, а не в самом экране: открыли найденную главу, вернулись —
// запрос и результаты на месте.

@Observable
final class ProjectSearch {
    var query = ""

    /// Места, где стоят сами слова запроса.
    private(set) var quotes: [SearchResult] = []
    private(set) var quoteKind: TextFinder.Kind = .word
    /// Персонажи, записи о мире, события, названия глав.
    private(set) var cards: [SearchResult] = []
    /// Места книги, близкие по смыслу, лучшие первыми.
    private(set) var places: [SearchResult] = []
    private(set) var stars: [ConstellationNode] = []

    private(set) var isSearching = false
    private(set) var done = 0
    private(set) var total = 0
    /// Поиск по текущему запросу закончен.
    private(set) var isFinished = false

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var searched = ""
    @ObservationIgnored private var stamp = 0

    var text: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    var progress: Double { total > 0 ? Double(done) / Double(total) : 0 }

    func clear() {
        query = ""
        reset()
    }

    private func reset() {
        task?.cancel()
        searched = ""
        quotes = []
        cards = []
        places = []
        stars = []
        isSearching = false
        isFinished = false
    }

    /// Экран открыли снова: ищем заново, только если книга с тех пор изменилась.
    func refresh(_ project: WritingProject, _ scope: SearchScope) {
        if text != searched || stamp != Self.stamp(project) { start(project, scope, now: true) }
    }

    /// `now` — без паузы на набор текста.
    func start(_ project: WritingProject, _ scope: SearchScope, now: Bool = false) {
        let text = text
        guard !text.isEmpty else { reset(); return }
        // Добавили пробел в конце — искать нечего
        guard now || text != searched else { return }

        task?.cancel()
        searched = text
        stamp = Self.stamp(project)
        places = []
        stars = []
        isFinished = false
        isSearching = false
        done = 0
        total = 0

        task = Task {
            let service = EmbeddingService.shared
            if !now { try? await Task.sleep(for: .milliseconds(120)) }
            guard !Task.isCancelled else { return }
            // Главы — только по названию: их текст ищется ниже
            cards = service.keywordSearch(query: text, in: project, types: scope.keywordTypes)
                .filter { ($0.type != .chapter && $0.type != .scene) || ($0.score >= 0.6 && $0.highlight == nil) }
            let units = Self.units(project, scope)
            (quoteKind, quotes) = Self.quotes(text, in: units)

            if !now { try? await Task.sleep(for: .milliseconds(280)) }
            guard !Task.isCancelled else { return }
            // Модель ещё загружается: экран запустит поиск снова, когда она будет готова
            guard service.isReady else { return }

            isSearching = true
            total = units.count
            let found = await service.searchPlaces(query: text, units: units, project: project.id) { [weak self] done, total in
                guard !Task.isCancelled else { return }
                self?.done = done
                self?.total = total
            }
            guard !Task.isCancelled else { return }
            let exact = quoteKind == .word ? [] : quotes
            // Место, уже найденное дословно, второй раз не показываем
            places = found.filter { place in
                !exact.contains { quote in
                    guard let a = quote.position, let b = place.position else { return false }
                    return a.unit == b.unit && NSIntersectionRange(a.range, b.range).length > 0
                }
            }
            stars = Self.stars(places, quotes: Array(exact.prefix(4)), calibration: service.calibration)
            isSearching = false
            isFinished = true
        }
    }

    private static func units(_ project: WritingProject, _ scope: SearchScope) -> [SearchUnit] {
        if scope.usesScenes {
            return (project.scenes ?? []).sorted { $0.orderIndex < $1.orderIndex }.map { scene in
                SearchUnit(title: scene.title,
                           text: scene.variations.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n"),
                           scene: scene)
            }
        }
        return (project.chapters ?? []).sorted { $0.orderIndex < $1.orderIndex }.map {
            SearchUnit(title: $0.title, text: $0.text, chapter: $0)
        }
    }

    /// Больше на экране не нужно: дальше проще уточнить запрос.
    private static let maxQuotes = 200

    private static func quotes(_ text: String, in units: [SearchUnit]) -> (TextFinder.Kind, [SearchResult]) {
        guard let finder = TextFinder(text) else { return (.word, []) }
        func result(_ i: Int, _ range: NSRange) -> SearchResult {
            let unit = units[i]
            let excerpt = TextFinder.excerpt(unit.text, around: range)
            var result = SearchResult(type: unit.scene == nil ? .chapter : .scene,
                                      title: unit.title.isEmpty ? String(localized: "Без названия") : unit.title,
                                      snippet: excerpt.text, score: 1, chapter: unit.chapter, scene: unit.scene)
            result.highlight = excerpt.highlight
            result.position = BookPosition(unit: i, count: units.count, range: range, length: (unit.text as NSString).length)
            result.jump = unit.chapter.map {
                TextJump(chapterID: $0.id, range: range, text: (unit.text as NSString).substring(with: range))
            }
            return result
        }

        var found: [SearchResult] = []
        for (i, unit) in units.enumerated() where found.count < maxQuotes {
            found += finder.matches(in: unit.text, limit: maxQuotes - found.count).map { result(i, $0) }
        }
        if !found.isEmpty || finder.kind == .word { return (finder.kind, found) }

        let near = units.enumerated()
            .compactMap { i, unit in finder.nearest(in: unit.text).map { (i: i, range: $0.range, share: $0.share) } }
            .sorted { ($1.share, $0.i) < ($0.share, $1.i) }
        return (.near, near.prefix(3).map { result($0.i, $0.range) })
    }

    private static func stamp(_ project: WritingProject) -> Int {
        var hasher = Hasher()
        hasher.combine(project.lastEditedAt)
        hasher.combine(project.chapters?.count)
        hasher.combine(project.scenes?.count)
        hasher.combine(project.characters?.count)
        hasher.combine(project.screenRoles?.count)
        return hasher.finalize()
    }

    // MARK: Звёзды

    /// Дословно найденное стоит ближе всего к центру.
    static func stars(_ places: [SearchResult], quotes: [SearchResult], calibration: ModelCalibration) -> [ConstellationNode] {
        let closeness = closeness(places.map(\.score), strength: calibration.strength)
        // В книге из одной главы её название ничего не скажет — подписываем первыми словами
        let isSingle = ((quotes + places).first?.position?.count ?? 0) < 2
        let all = quotes.map { ($0, 1.0) } + zip(places, closeness).map { ($0, quotes.isEmpty ? $1 : $1 * 0.85) }
        return all.map { place, closeness in
            let label = isSingle ? place.snippet.split(separator: " ").prefix(4).joined(separator: " ") : place.title
            return ConstellationNode(id: place.id, label: label.count > 26 ? label.prefix(24) + "…" : label,
                                     closeness: closeness, position: place.position)
        }
    }

    /// Близость для рисунка. Оценки модели лежат кучно, и по ним одним все звёзды стояли бы на одном
    /// круге. Поэтому к самой оценке добавляется отставание от лучшего места: порядок тот же,
    /// а разница видна.
    static func closeness(_ scores: [Float], strength: (Float) -> Float) -> [Double] {
        guard let best = scores.max(), let worst = scores.min() else { return [] }
        let span = max(best - worst, 0.12)
        return scores.map { Double(0.4 * min(max(strength($0), 0), 1) + 0.6 * (1 - (best - $0) / span)) }
    }
}

// MARK: - Экран поиска

struct ProjectSearchView: View {
    let project: WritingProject
    let scope: SearchScope
    @Bindable var search: ProjectSearch
    var leadingDivider = true
    let onOpen: (SearchResult) -> Void

    @ObservedObject private var service = EmbeddingService.shared
    @FocusState private var isFocused: Bool
    @State private var highlighted: UUID? = nil
    /// Строка, к которой нужно прокрутить список: её выбрали в созвездии или стрелками.
    @State private var scrollTarget: UUID? = nil
    @State private var showAllCards = false
    @State private var showAllQuotes = false

    private static let limit = 5

    private var visibleCards: [SearchResult] {
        showAllCards ? search.cards : Array(search.cards.prefix(Self.limit))
    }
    private var visibleQuotes: [SearchResult] {
        showAllQuotes ? search.quotes : Array(search.quotes.prefix(Self.limit))
    }
    /// Одно слово — скорее всего имя, тогда карточки важнее. Фразу ищут в тексте.
    private var cardsFirst: Bool { search.quoteKind == .word }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                SearchField(prompt: "Поиск по проекту...", text: $search.query, isFocused: $isFocused,
                            onMove: move, onSubmit: submit, onClear: { search.clear() })
                    .padding(.horizontal, Theme.Spacing.s)
                    .padding(.top, Theme.Spacing.s)
                    .padding(.bottom, Theme.Spacing.xs)
                results
            }
            .listPanel(width: 320, backdrop: Theme.Palette.background, leadingDivider: leadingDivider)

            sky
        }
        .background(Theme.Palette.background)
        .onAppear {
            isFocused = true
            search.refresh(project, scope)
        }
        .onChange(of: search.query) {
            highlighted = nil
            showAllCards = false
            showAllQuotes = false
            search.start(project, scope)
        }
        .onChange(of: service.isReady) { _, ready in
            if ready { search.start(project, scope, now: true) }
        }
    }

    // MARK: Созвездие

    private var sky: some View {
        ConstellationView(
            nodes: search.stars,
            isActive: !search.text.isEmpty,
            isProcessing: search.isSearching,
            progress: search.progress,
            highlighted: highlighted,
            onHover: { id in
                highlighted = id
                if let id { scrollTarget = id }
            },
            onSelect: { id in
                if let result = (search.quotes + search.places).first(where: { $0.id == id }) { open(result) }
            }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            if let count = search.stars.first?.position?.count, count > 1 {
                Text(scope.usesScenes ? "Ближе к центру — ближе по смыслу. Цифры — номера сцен."
                                      : "Ближе к центру — ближе по смыслу. Цифры — номера глав.")
                    .font(.caption)
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .padding(.bottom, Theme.Spacing.s)
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: Список

    @ViewBuilder
    private var results: some View {
        if search.text.isEmpty {
            EmptyStateView(icon: "sparkle.magnifyingglass", title: "Опишите место своими словами",
                           hint: "Например, «ссора на пристани» или «герой узнаёт правду». Имена и названия тоже найдутся.")
        } else if search.isFinished, search.places.isEmpty, search.cards.isEmpty, search.quotes.isEmpty {
            EmptyStateView(icon: "doc.text.magnifyingglass", title: "Ничего не найдено",
                           hint: "Попробуйте другую формулировку")
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if cardsFirst { cardsSection }
                        quotesSection
                        if !cardsFirst { cardsSection }

                        sectionTitle("По смыслу")
                        if search.isFinished {
                            if search.places.isEmpty {
                                status(Text("Ничего не найдено"))
                            }
                            ForEach(search.places) { result in
                                row(result) {
                                    PlaceResultLabel(result: result, isBest: result.id == search.places.first?.id,
                                                     isHighlighted: highlighted == result.id)
                                }
                            }
                        } else if !service.isReady {
                            status(Text("Загрузка модели поиска..."), isBusy: true)
                        } else {
                            status(search.done > 0 ? Text("Прочитано \(search.done) из \(search.total)") : Text("Ищу…"),
                                   isBusy: true)
                        }
                    }
                    .padding(.bottom, Theme.Spacing.m)
                }
                .onChange(of: scrollTarget) { _, id in
                    guard let id else { return }
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id) }
                    scrollTarget = nil
                }
            }
        }
    }

    @ViewBuilder
    private var cardsSection: some View {
        if !search.cards.isEmpty {
            sectionTitle("Карточки")
            ForEach(visibleCards) { result in
                row(result) { ExactResultLabel(result: result, isHighlighted: highlighted == result.id) }
            }
            moreButton(search.cards.count, isExpanded: $showAllCards)
        }
    }

    @ViewBuilder
    private var quotesSection: some View {
        if !search.quotes.isEmpty {
            switch search.quoteKind {
            case .word:   sectionTitle("В тексте")
            case .phrase: sectionTitle("Дословно в тексте")
            case .near:   sectionTitle("Почти дословно")
            }
            ForEach(visibleQuotes) { result in
                row(result) { PlaceResultLabel(result: result, isBest: false, isHighlighted: highlighted == result.id) }
            }
            moreButton(search.quotes.count, isExpanded: $showAllQuotes)
        }
    }

    @ViewBuilder
    private func moreButton(_ count: Int, isExpanded: Binding<Bool>) -> some View {
        if count > Self.limit {
            Button { isExpanded.wrappedValue.toggle() } label: {
                (isExpanded.wrappedValue ? Text("Свернуть") : Text("Ещё \(count - Self.limit)"))
                    .font(.callout)
                    .foregroundStyle(Theme.Palette.accent)
                    .padding(.horizontal, Theme.Spacing.m)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func sectionTitle(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.callout.weight(.medium))
            .foregroundStyle(Theme.Palette.textSecondary)
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.top, Theme.Spacing.s)
            .padding(.bottom, Theme.Spacing.xxs)
    }

    private func status(_ text: Text, isBusy: Bool = false) -> some View {
        HStack(spacing: Theme.Spacing.xs) {
            if isBusy { ProgressView().controlSize(.small) }
            text
                .font(.callout.monospacedDigit())
                .foregroundStyle(Theme.Palette.textSecondary)
        }
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.vertical, Theme.Spacing.xxs)
    }

    private func row(_ result: SearchResult, @ViewBuilder label: () -> some View) -> some View {
        Button { open(result) } label: { label().listRowSelection(highlighted == result.id) }
            .buttonStyle(.plain)
            .id(result.id)
            .onHover { inside in
                if inside { highlighted = result.id } else if highlighted == result.id { highlighted = nil }
            }
    }

    // MARK: Действия

    private func open(_ result: SearchResult) {
        // Пока поиск был открыт, найденное могли удалить, например на другом устройстве
        guard result.isAlive else { search.start(project, scope, now: true); return }
        onOpen(result)
    }

    private func move(_ step: Int) {
        let ids = (cardsFirst ? visibleCards + visibleQuotes : visibleQuotes + visibleCards).map(\.id) + search.places.map(\.id)
        guard !ids.isEmpty else { return }
        let next = highlighted.flatMap(ids.firstIndex).map { min(max($0 + step, 0), ids.count - 1) }
            ?? (step > 0 ? 0 : ids.count - 1)
        highlighted = ids[next]
        scrollTarget = ids[next]
    }

    private func submit() {
        if let id = highlighted, let result = (search.cards + search.quotes + search.places).first(where: { $0.id == id }) {
            open(result)
        } else if !search.isFinished {
            search.start(project, scope, now: true)
        }
    }
}

// MARK: - Строки результатов

private extension SearchResult {
    /// Отрывок, в котором найденные слова выделены золотым.
    var markedSnippet: AttributedString {
        var text = AttributedString(snippet)
        if let highlight, let range = Range(highlight, in: text) {
            text[range].foregroundColor = Theme.Palette.accent
        }
        return text
    }
}

/// Персонаж, запись о мире, событие: значок, название, тип и подпись.
struct ExactResultLabel: View {
    let result: SearchResult
    let isHighlighted: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
            Image(systemName: result.type.icon)
                .font(.callout)
                .foregroundStyle(isHighlighted ? Theme.Palette.accent : Theme.Palette.textSecondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
                    Text(verbatim: result.title)
                        .font(.body)
                        .foregroundStyle(isHighlighted ? Theme.Palette.accent : Theme.Palette.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(LocalizedStringKey(result.type.rawValue))
                        .font(.caption)
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .fixedSize()
                }
                if !result.snippet.isEmpty {
                    Text(result.markedSnippet)
                        .font(.caption)
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .lineLimit(1)
                }
            }
        }
    }
}

/// Место книги: номер главы, название, уверенность и сам отрывок.
private struct PlaceResultLabel: View {
    let result: SearchResult
    let isBest: Bool
    let isHighlighted: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let position = result.position, position.count > 1 {
                    Text(verbatim: "\(position.unit + 1)")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(isHighlighted ? Theme.Palette.accent : Theme.Palette.textSecondary)
                }
                Text(verbatim: result.title)
                    .font(.body)
                    .foregroundStyle(isHighlighted ? Theme.Palette.accent : Theme.Palette.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let confidence = result.confidence {
                    confidenceText(confidence)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(confidence >= 0.5 ? Theme.Palette.accent : Theme.Palette.textSecondary)
                        .fixedSize()
                }
            }
            if !result.snippet.isEmpty {
                Text(result.markedSnippet)
                    .font(.system(.callout, design: .serif))
                    .foregroundStyle(Theme.Palette.textPrimary.opacity(0.75))
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
            }
        }
    }

    /// Процент — только когда есть чем похвастаться. Низкое число здесь значит «подходят и другие
    /// места», а читалось бы как «плохой результат».
    private func confidenceText(_ value: Float) -> Text {
        if value >= 0.5 { return Text(Double(min(value, 0.99)), format: .percent.precision(.fractionLength(0))) }
        // Лучший результат не бывает «отдалённым»: ничего ближе в книге нет
        return Text(isBest || value >= 0.15 ? "возможно" : "отдалённо")
    }
}

// MARK: - Поле поиска

/// Общее для экрана поиска и тулбара. Стрелки вверх и вниз ходят по результатам.
struct SearchField: View {
    let prompt: LocalizedStringKey
    @Binding var text: String
    var isFocused: FocusState<Bool>.Binding
    let onMove: (Int) -> Void
    let onSubmit: () -> Void
    let onClear: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isFocused.wrappedValue ? Theme.Palette.accent : Theme.Palette.textSecondary)

            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(.body)
                .foregroundStyle(Theme.Palette.textPrimary)
                .focused(isFocused)
                .onSubmit(onSubmit)
                .onKeyPress(.downArrow) { onMove(1); return .handled }
                .onKeyPress(.upArrow) { onMove(-1); return .handled }

            if !text.isEmpty {
                Button(action: onClear) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Theme.Palette.textSecondary.opacity(0.7))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Очистить")
                .accessibilityLabel(Text("Очистить"))
            }
        }
        .padding(.horizontal, Theme.Spacing.s + 2)
        .frame(height: 40)
        .glassEffect(.impulse, in: .capsule)
        .overlay(Capsule().strokeBorder(Theme.Palette.accent.opacity(isFocused.wrappedValue ? 0.35 : 0), lineWidth: 1))
        .animation(.easeOut(duration: 0.15), value: isFocused.wrappedValue)
    }
}
