import SwiftUI
import SwiftData
import AppKit

// MARK: - Сайдбар рабочего пространства
//
// Заменяет системный List(selection:): тот красит выделенную строку сплошным
// AccentColor (жёлтая плашка с белым текстом). Здесь выделение — лёгкая золотая
// подложка, а золотыми становятся только иконка и текст выбранного пункта.

struct WorkspaceSidebar<Item: Hashable & Identifiable>: View {
    let items: [Item]
    @Binding var selection: Item?
    let title: (Item) -> LocalizedStringKey
    let icon: (Item) -> String
    /// Если задан — внизу сайдбара карточка с объёмом, целью и серией.
    var project: WritingProject? = nil

    var body: some View {
        VStack(spacing: 0) {
            sections
            if let project {
                ProjectSummaryCard(project: project)
                    .padding(.horizontal, Theme.Spacing.s - 2)
                    .padding(.bottom, Theme.Spacing.s)
            }
        }
        .background(Theme.Palette.background.ignoresSafeArea())
    }

    private var sections: some View {
        ScrollView {
            VStack(spacing: 2) {
                ForEach(items) { item in
                    SidebarRow(
                        title: title(item),
                        icon: icon(item),
                        isSelected: selection == item
                    ) {
                        selection = item
                    }
                }
            }
            .padding(.horizontal, Theme.Spacing.s - 2)
            .padding(.vertical, Theme.Spacing.xs)
        }
        .scrollIndicators(.never)
    }
}

private struct SidebarRow: View {
    let title: LocalizedStringKey
    let icon: String
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Spacing.s - 2) {
                Image(systemName: icon)
                    .symbolVariant(isSelected ? .fill : .none)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(isSelected ? Theme.Palette.accent : Theme.Palette.textSecondary)
                    .frame(width: 20)
                Text(title)
                    .font(.body.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Theme.Palette.accent : Theme.Palette.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.Spacing.s - 2)
            .frame(height: 32)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.small + 2, style: .continuous)
                    .fill(background)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.small + 2, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .animation(.easeOut(duration: 0.15), value: isSelected)
    }

    private var background: Color {
        if isSelected { return Theme.Palette.accent.opacity(0.14) }
        if isHovered  { return Theme.Palette.textPrimary.opacity(0.05) }
        return .clear
    }
}

// MARK: - Двойная панель (сайдбар + список)
//
// Сайдбар и список — одна панель одного тона, от тулбара до низа окна. Между ними
// разделитель, а правый край списка обведён линией со скруглением сверху и снизу.

private struct ListPanelContour: Shape {
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        // Сверху линия выходит из разделителя под тулбаром, снизу уходит в край окна
        let right = rect.maxX - 0.5
        let top = rect.minY - 0.5
        let bottom = rect.maxY - 0.5
        var path = Path()
        path.move(to: CGPoint(x: right - radius, y: top))
        path.addArc(tangent1End: CGPoint(x: right, y: top),
                    tangent2End: CGPoint(x: right, y: bottom), radius: radius)
        path.addArc(tangent1End: CGPoint(x: right, y: bottom),
                    tangent2End: CGPoint(x: right - radius, y: bottom), radius: radius)
        return path
    }
}

extension View {
    /// `backdrop` — фон соседней колонки, он виден за скруглёнными углами.
    /// `leadingDivider` — линия между сайдбаром и списком; при скрытом сайдбаре не нужна.
    func listPanel(width: CGFloat = 240, backdrop: Color, leadingDivider: Bool) -> some View {
        let radius = Theme.Radius.large
        return self
            .frame(width: width)
            .background(Theme.Palette.background)
            .clipShape(UnevenRoundedRectangle(bottomTrailingRadius: radius, topTrailingRadius: radius))
            .overlay {
                ListPanelContour(radius: radius)
                    .stroke(Theme.Palette.border, lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .leading) {
                if leadingDivider {
                    Rectangle()
                        .fill(Theme.Palette.border)
                        .frame(width: 1)
                        .allowsHitTesting(false)
                }
            }
            .background(backdrop)
    }
}

// MARK: - Панель справа от текста
//
// Зеркальная пара к списку слева: тот же тон, скругление и линия по контуру.

private struct SidePanelContour: Shape {
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let left = rect.minX + 0.5
        let top = rect.minY - 0.5
        let bottom = rect.maxY - 0.5
        var path = Path()
        path.move(to: CGPoint(x: left + radius, y: top))
        path.addArc(tangent1End: CGPoint(x: left, y: top),
                    tangent2End: CGPoint(x: left, y: bottom), radius: radius)
        path.addArc(tangent1End: CGPoint(x: left, y: bottom),
                    tangent2End: CGPoint(x: left + radius, y: bottom), radius: radius)
        return path
    }
}

extension View {
    /// Панель выезжает из-за правого края окна. Показывать и прятать внутри `withAnimation(.sidePanel)`,
    /// причём состояние должно быть в @State: изменения @AppStorage не анимируются.
    func sidePanel(width: CGFloat = 280) -> some View {
        let radius = Theme.Radius.large
        return self
            .frame(width: width)
            .background(Theme.Palette.background)
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: radius))
            .overlay {
                SidePanelContour(radius: radius)
                    .stroke(Theme.Palette.border, lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .transition(.move(edge: .trailing))
    }
}

extension Animation {
    static let sidePanel = Animation.smooth(duration: 0.32)
}

// MARK: - Строка списка: отступы, выделение, наведение

private struct ListRowSelection: ViewModifier {
    let isSelected: Bool
    @State private var isHovered = false

    private var fill: Color {
        if isSelected { return Theme.Palette.accent.opacity(0.14) }
        if isHovered  { return Theme.Palette.textPrimary.opacity(0.05) }
        return .clear
    }

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, Theme.Spacing.xs)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.small + 2, style: .continuous)
                    .fill(fill)
            )
            .padding(.horizontal, Theme.Spacing.xs)
            .padding(.vertical, 1)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
    }
}

extension View {
    func listRowSelection(_ isSelected: Bool) -> some View {
        modifier(ListRowSelection(isSelected: isSelected))
    }
}

// MARK: - Шапка списка

struct ListHeader<Buttons: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let buttons: Buttons

    var body: some View {
        HStack(spacing: 2) {
            Text(title)
                .font(.callout.weight(.medium))
                .foregroundStyle(Theme.Palette.textSecondary)
            Spacer(minLength: 0)
            buttons
        }
        // Высота и верхний отступ — как у первой строки сайдбара
        .frame(height: 32)
        .padding(.leading, Theme.Spacing.m)
        .padding(.trailing, Theme.Spacing.s - 2)
        .padding(.top, Theme.Spacing.xs)
        .padding(.bottom, Theme.Spacing.xxs)
    }
}

struct ListHeaderButton: View {
    let icon: String
    var isActive: Bool = false
    var foreground: Color = Theme.Palette.textSecondary
    let help: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            GlassToolbarIcon(icon, isActive: isActive, size: 28, iconSize: 13,
                             foreground: foreground, glass: false)
        }
        .buttonStyle(PressButtonStyle())
        .help(help)
        .accessibilityLabel(Text(help))
    }
}

// MARK: - Список документов (главы, сцены): строка

/// Номер, название и объём; справа — статус (если не черновик) и цветная метка.
struct DocumentListRow: View {
    /// Порядковый номер в проекте (не в отфильтрованном списке).
    let number: Int
    var numberWidth: CGFloat = 18
    let title: String
    let status: ChapterStatus
    /// nil — метки выключены или у документа её нет.
    var label: RowLabelColor? = nil
    let isSelected: Bool
    /// Меняется вместе с текстом — сигнал пересчитать слова.
    let revision: AnyHashable
    let emptyText: LocalizedStringKey
    let text: () -> String
    let onSelect: () -> Void

    /// nil — ещё не посчитано. Считаем в фоне и с паузой, а не на каждую букву.
    @State private var words: Int? = nil

    /// Пока не посчитано — пустая строка той же высоты, чтобы список не прыгал.
    private var volume: Text {
        guard let words else { return Text(verbatim: " ") }
        return words == 0 ? Text(emptyText) : Text("\(words) сл.")
    }

    var body: some View {
        Button(action: onSelect) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
                Text(verbatim: "\(number)")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(isSelected ? Theme.Palette.accent : Theme.Palette.textSecondary)
                    .frame(width: numberWidth, alignment: .trailing)

                VStack(alignment: .leading, spacing: 2) {
                    (title.isEmpty ? Text("Без названия") : Text(verbatim: title))
                        .font(.body)
                        .foregroundStyle(isSelected ? Theme.Palette.accent : Theme.Palette.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    volume
                        .font(.caption)
                        .foregroundStyle(Theme.Palette.textSecondary)
                }

                Spacer(minLength: 0)

                // Черновик — обычное состояние, его не отмечаем: значок виден, когда он что-то сообщает
                if status != .draft {
                    Image(systemName: status.icon)
                        .font(.callout)
                        .foregroundStyle(status.color)
                        .help(LocalizedStringKey(status.rawValue))
                }
                if let label {
                    Circle()
                        .fill(label.color)
                        .frame(width: 10, height: 10)
                }
            }
            .listRowSelection(isSelected)
        }
        .buttonStyle(.plain)
        .task(id: revision) {
            if words != nil {
                try? await Task.sleep(for: .milliseconds(800))
                guard !Task.isCancelled else { return }
            }
            let text = text()
            let count = await Task.detached(priority: .utility) {
                text.split(whereSeparator: \.isWhitespace).count
            }.value
            guard !Task.isCancelled else { return }
            words = count
        }
    }
}

// MARK: - Список документов: шапка

/// Заголовок и кнопки: цветные метки, фильтр, «+» с формой создания.
struct DocumentListHeader<Form: View>: View {
    let title: LocalizedStringKey
    let addHelp: LocalizedStringKey
    @Binding var showLabels: Bool
    @Binding var isAdding: Bool
    @ViewBuilder var form: Form

    // Фильтр общий для глав и сцен. Читаем через @AppStorage: чтение UserDefaults
    // напрямую SwiftUI не отслеживает
    @AppStorage(ChapterListFilter.statusesKey) private var statusesRaw: String = ""
    @AppStorage(ChapterListFilter.colorsKey)   private var colorsRaw: String = ""
    @State private var showFilter = false

    var body: some View {
        ListHeader(title: title) {
            ListHeaderButton(icon: "tag", isActive: showLabels, help: "Цветные метки") {
                showLabels.toggle()
            }

            ListHeaderButton(icon: "line.3.horizontal.decrease",
                             isActive: !statusesRaw.isEmpty || !colorsRaw.isEmpty, help: "Фильтр") {
                showFilter = true
            }
            .popover(isPresented: $showFilter, arrowEdge: .bottom) {
                ChapterFilterPopover()
            }

            ListHeaderButton(icon: "plus", foreground: Theme.Palette.accent, help: addHelp) {
                isAdding = true
            }
            .popover(isPresented: $isAdding, arrowEdge: .bottom) {
                form
            }
        }
    }
}

// MARK: - Пустое состояние
//
// Общий вид для пустых списков. minWidth не даёт словам переноситься по буквам,
// даже если колонке предложили узкую ширину.

struct EmptyStateView: View {
    let icon: String
    let title: LocalizedStringKey
    var hint: LocalizedStringKey? = nil

    var body: some View {
        VStack(spacing: Theme.Spacing.xs) {
            Image(systemName: icon)
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(Theme.Palette.textSecondary.opacity(0.5))
                .padding(.bottom, Theme.Spacing.xxs)
            Text(title)
                .font(.callout.weight(.medium))
                .foregroundStyle(Theme.Palette.textSecondary)
            if let hint {
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(Theme.Palette.textSecondary.opacity(0.7))
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(minWidth: 180)
        .padding(.horizontal, Theme.Spacing.m)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.Palette.background.ignoresSafeArea())
    }
}

// MARK: - Строки для AppKit

/// Text() сам следит за языком, выбранным в настройках, а надписям AppKit нужна готовая строка.
enum AppText {
    static func string(_ key: String, _ locale: Locale) -> String {
        let language = locale.language.languageCode?.identifier ?? "ru"
        guard let path = Bundle.main.path(forResource: language, ofType: "lproj"),
              let bundle = Bundle(path: path) else { return key }
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }
}

// MARK: - Карточка проекта (низ сайдбара)

struct ProjectSummaryCard: View {
    let project: WritingProject

    @AppStorage private var goal: Int
    @State private var isEditingGoal = false
    /// Считаются в .task с паузой: полный подсчёт слов книги на каждое
    /// нажатие клавиши был бы заметно дорогим.
    @State private var words = 0
    @State private var streak = 0
    @State private var draftGoal = ""

    init(project: WritingProject) {
        self.project = project
        _goal = AppStorage(wrappedValue: 0, "projectWordGoal.\(project.id.uuidString)")
    }

    /// Дешёвый признак изменений: дата последней правки и число глав/сцен.
    private var changeKey: Int {
        var hasher = Hasher()
        hasher.combine(project.lastEditedAt)
        hasher.combine(project.chapters?.count ?? 0)
        hasher.combine(project.scenes?.count ?? 0)
        return hasher.finalize()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s - 2) {
            Text(project.title.isEmpty ? String(localized: "Без названия") : project.title)
                .font(.system(.headline, design: .serif))
                .foregroundStyle(Theme.Palette.textPrimary)
                .lineLimit(2)

            HStack {
                if project.type == .screenplay {
                    Text("\((project.scenes ?? []).count) сцен")
                } else {
                    Text("\((project.chapters ?? []).count) глав")
                }
                Spacer()
                Text("\(words) слов")
            }
            .font(.caption)
            .foregroundStyle(Theme.Palette.textSecondary)

            if goal > 0 {
                let progress = min(Double(words) / Double(goal), 1)
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
                    .tint(Theme.Palette.accent)
                Text("\(Int((progress * 100).rounded()))% от цели")
                    .font(.caption)
                    .foregroundStyle(Theme.Palette.textSecondary)
            }

            HStack {
                if streak > 0 {
                    Label {
                        Text("\(streak) дн. подряд")
                    } icon: {
                        Image(systemName: "flame.fill")
                    }
                    .foregroundStyle(Theme.Palette.accent)
                }
                Spacer()
                Button {
                    draftGoal = goal > 0 ? String(goal) : ""
                    isEditingGoal = true
                } label: {
                    Text(goal > 0 ? "Цель" : "Задать цель")
                        .padding(.vertical, Theme.Spacing.xxs)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.Palette.accent)
                .popover(isPresented: $isEditingGoal, arrowEdge: .trailing) {
                    goalEditor
                }
            }
            .font(.caption.weight(.medium))
        }
        .padding(Theme.Spacing.s + 2)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                .fill(Theme.Palette.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                .strokeBorder(Theme.Palette.border, lineWidth: 1)
        )
        .task(id: changeKey) {
            // Первый подсчёт — сразу, дальше — когда пользователь сделал паузу в наборе.
            if words > 0 || streak > 0 {
                try? await Task.sleep(for: .milliseconds(800))
                guard !Task.isCancelled else { return }
            }
            words = project.totalWordCount
            streak = ActivityLog.streak(for: project)
        }
    }

    private var goalEditor: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text("Цель по объёму")
                .font(.headline)
                .foregroundStyle(Theme.Palette.textPrimary)
            TextField("Например, 80 000", text: $draftGoal)
                .textFieldStyle(.roundedBorder)
                .frame(width: 200)
                .onSubmit(saveGoal)
            HStack {
                if goal > 0 {
                    Button("Убрать цель") {
                        goal = 0
                        isEditingGoal = false
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.Palette.textSecondary)
                }
                Spacer()
                Button("Сохранить", action: saveGoal)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(Theme.Spacing.m)
    }

    private func saveGoal() {
        goal = Int(draftGoal.filter(\.isNumber)) ?? 0
        isEditingGoal = false
    }
}

// MARK: - Превью текста для подсказок

enum TextPreview {
    /// Начало текста одной строкой, обрезанное по границе слова с многоточием.
    static func snippet(_ text: String, limit: Int = 140) -> String {
        // Читаем только начало: подсказка пересчитывается для каждой строки списка,
        // и проход по полному тексту всех глав заметно тормозил набор на большой книге.
        var flat = ""
        var length = 0
        var needsSpace = false
        for character in text {
            if character.isWhitespace {
                needsSpace = length > 0
                continue
            }
            if needsSpace {
                flat.append(" ")
                length += 1
                needsSpace = false
            }
            flat.append(character)
            length += 1
            if length > limit { break }
        }
        guard length > limit else { return flat }
        var cut = String(flat.prefix(limit))
        if let space = cut.lastIndex(of: " "), cut.distance(from: cut.startIndex, to: space) > limit * 3 / 5 {
            cut = String(cut[..<space])
        }
        return cut.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)) + "…"
    }

    static func tooltip(_ text: String, empty: LocalizedStringKey) -> Text {
        let s = snippet(text)
        return s.isEmpty ? Text(empty) : Text(verbatim: s)
    }
}

// MARK: - Отложенное сохранение
//
// Текст попадает в модель сразу, а на диск пишется после паузы в наборе — не на каждый символ.
// Если пауз нет, запись всё равно идёт раз в несколько секунд. При закрытии окна, уходе
// в другое приложение и выходе несохранённое записывается немедленно.

@MainActor
enum DeferredSave {
    private static let pause: TimeInterval = 0.7
    private static let maxWait: TimeInterval = 5

    private static var context: ModelContext?
    private static var firstChange: Date?
    private static var task: Task<Void, Never>?
    private static var observers: [NSObjectProtocol] = []

    static func schedule(_ newContext: ModelContext) {
        installObservers()
        if let context, context !== newContext { flush() }
        context = newContext

        let started = firstChange ?? Date()
        firstChange = started
        let delay = min(pause, max(0, maxWait - Date().timeIntervalSince(started)))

        task?.cancel()
        task = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            flush()
        }
    }

    /// Записывает отложенные изменения прямо сейчас.
    static func flush() {
        task?.cancel()
        task = nil
        firstChange = nil
        guard let pending = context else { return }
        context = nil
        try? pending.save()
    }

    private static func installObservers() {
        guard observers.isEmpty else { return }
        let names = [NSApplication.willTerminateNotification,
                     NSApplication.willResignActiveNotification,
                     NSWindow.willCloseNotification]
        // queue: nil — обработчик выполняется сразу, до закрытия окна или выхода.
        observers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in
                MainActor.assumeIsolated { flush() }
            }
        }
    }
}

// MARK: - Дни работы над проектом (для серии)
//
// Храним в UserDefaults список дат «yyyy-MM-dd», когда в проекте менялся текст.
// Дополнительно учитываем даты последних правок глав и сцен.

enum ActivityLog {
    private static var lastRecorded: [UUID: String] = [:]

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static func key(_ id: UUID) -> String { "activityDays.\(id.uuidString)" }

    static func record(_ projectID: UUID?) {
        guard let id = projectID else { return }
        let today = formatter.string(from: Date())
        guard lastRecorded[id] != today else { return }
        lastRecorded[id] = today

        var days = UserDefaults.standard.stringArray(forKey: key(id)) ?? []
        guard !days.contains(today) else { return }
        days.append(today)
        if days.count > 400 { days.removeFirst(days.count - 400) }
        UserDefaults.standard.set(days, forKey: key(id))
    }

    /// Сколько дней подряд (по сегодня или по вчера включительно) шла работа.
    static func streak(for project: WritingProject) -> Int {
        var days = Set(UserDefaults.standard.stringArray(forKey: key(project.id)) ?? [])
        for date in (project.chapters ?? []).map(\.updatedAt) + (project.scenes ?? []).map(\.updatedAt) {
            days.insert(formatter.string(from: date))
        }
        let calendar = Calendar.current
        var day = Date()
        if !days.contains(formatter.string(from: day)) {
            day = calendar.date(byAdding: .day, value: -1, to: day) ?? day
        }
        var count = 0
        while days.contains(formatter.string(from: day)) {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = previous
        }
        return count
    }
}

// MARK: - Сводка по проекту

extension ScreenScene {
    /// Текст активной вариации (основной текст сцены живёт в вариациях).
    var activeText: String {
        let all = variations
        guard !all.isEmpty else { return text }
        return all[min(max(activeVariationIndex, 0), all.count - 1)].text
    }
}

extension WritingProject {
    /// Последнее изменение: самая свежая правка главы или сцены, иначе дата создания.
    var lastEditedAt: Date {
        let edits = (chapters ?? []).map(\.updatedAt) + (scenes ?? []).map(\.updatedAt)
        return max(edits.max() ?? createdAt, createdAt)
    }

    var totalWordCount: Int {
        let texts = (chapters ?? []).map(\.text) + (scenes ?? []).map(\.activeText)
        return texts.reduce(0) { $0 + $1.split(whereSeparator: \.isWhitespace).count }
    }
}
