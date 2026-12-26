import SwiftUI
import SwiftData
import UniformTypeIdentifiers

// MARK: - Chapter Appearances Section

struct ChapterAppearancesSection: View {
    @Bindable var character: Character
    var onChapterTap: (Chapter) -> Void = { _ in }
    @State private var showChapterPicker = false

    /// Все главы книги по порядку — отсюда же берутся номера.
    private var ordered: [Chapter] {
        (character.project?.chapters ?? []).sorted { $0.orderIndex < $1.orderIndex }
    }

    var body: some View {
        let ids = Set((character.appearsInChapters ?? []).map(\.id))
        let chapters = ordered
        let linked = chapters.enumerated().filter { ids.contains($0.element.id) }
        let available = chapters.filter { !ids.contains($0.id) }

        ProfileLinksSection(title: "Главы", addHelp: "Добавить главу",
                            canAdd: !available.isEmpty, isPicking: $showChapterPicker,
                            emptyText: linked.isEmpty ? "Ни одной главы не добавлено" : nil) {
            FlowLayout {
                ForEach(linked, id: \.element.id) { index, chapter in
                    LinkChip(number: index + 1, title: chapter.title, onOpen: { onChapterTap(chapter) }) {
                        character.appearsInChapters?.removeAll { $0.id == chapter.id }
                        chapter.characters?.removeAll { $0.id == character.id }
                    }
                }
            }
        } picker: {
            ChapterPickerPopover(chapters: available) { chapter in
                character.appearsInChapters = (character.appearsInChapters ?? []) + [chapter]
                if !(chapter.characters ?? []).contains(where: { $0.id == character.id }) {
                    chapter.characters = (chapter.characters ?? []) + [character]
                }
                showChapterPicker = false
            }
        }
    }
}

struct ChapterPickerPopover: View {
    var chapters: [Chapter]
    var onSelect: (Chapter) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Выберите главу")
                .font(.headline)
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 8)

            Divider()

            if chapters.isEmpty {
                Text("Все главы уже добавлены")
                    .font(.subheadline)
                    .foregroundStyle(Color("SecondaryText"))
                    .padding(16)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(chapters, id: \.id) { chapter in
                            Button {
                                onSelect(chapter)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(chapter.title.isEmpty ? String(localized: "Без названия") : chapter.title)
                                            .font(.body)
                                            .foregroundStyle(Color("PrimaryText"))
                                        Text(LocalizedStringKey(chapter.status.rawValue))
                                            .font(.caption)
                                            .foregroundStyle(chapter.status.color)
                                    }
                                    Spacer()
                                    Image(systemName: "plus")
                                        .foregroundStyle(Color("AccentColor"))
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                            }
                            .buttonStyle(.plain)
                            Divider()
                        }
                    }
                }
                .frame(maxHeight: 280)
            }
        }
        .frame(minWidth: 240)
        .background(Color("PrimaryAccent"))
    }
}

// MARK: - Chapter List Filter

/// Shared filter state stored in AppStorage (comma-separated raw values, empty = no filter)
enum ChapterListFilter {
    static let statusesKey = "chapterFilterStatuses"
    static let colorsKey   = "chapterFilterColors"

    static var isActive: Bool {
        let statuses = UserDefaults.standard.string(forKey: statusesKey) ?? ""
        let colors   = UserDefaults.standard.string(forKey: colorsKey) ?? ""
        return !statuses.isEmpty || !colors.isEmpty
    }

    static func activeStatuses() -> Set<ChapterStatus> {
        statuses(from: UserDefaults.standard.string(forKey: statusesKey) ?? "")
    }

    static func statuses(from raw: String) -> Set<ChapterStatus> {
        Set(raw.split(separator: ",").compactMap { ChapterStatus(rawValue: String($0)) })
    }

    static func activeColors() -> Set<RowLabelColor> {
        colors(from: UserDefaults.standard.string(forKey: colorsKey) ?? "")
    }

    static func colors(from raw: String) -> Set<RowLabelColor> {
        Set(raw.split(separator: ",").compactMap { RowLabelColor(rawValue: String($0)) })
    }

    static func toggleStatus(_ status: ChapterStatus) {
        var active = activeStatuses()
        if active.contains(status) { active.remove(status) } else { active.insert(status) }
        UserDefaults.standard.set(active.map(\.rawValue).joined(separator: ","), forKey: statusesKey)
    }

    static func toggleColor(_ color: RowLabelColor) {
        var active = activeColors()
        if active.contains(color) { active.remove(color) } else { active.insert(color) }
        UserDefaults.standard.set(active.map(\.rawValue).joined(separator: ","), forKey: colorsKey)
    }

    static func clearAll() {
        UserDefaults.standard.set("", forKey: statusesKey)
        UserDefaults.standard.set("", forKey: colorsKey)
    }
}

// MARK: - Filter Popover

struct ChapterFilterPopover: View {
    @AppStorage(ChapterListFilter.statusesKey) private var statusesRaw: String = ""
    @AppStorage(ChapterListFilter.colorsKey)   private var colorsRaw: String = ""

    private var activeStatuses: Set<ChapterStatus> { ChapterListFilter.statuses(from: statusesRaw) }
    private var activeColors: Set<RowLabelColor>   { ChapterListFilter.colors(from: colorsRaw) }
    private var hasFilters: Bool { !statusesRaw.isEmpty || !colorsRaw.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack {
                Text("Фильтр")
                    .font(.headline)
                    .foregroundStyle(Color("PrimaryText"))
                Spacer()
                if hasFilters {
                    Button("Сбросить") { ChapterListFilter.clearAll() }
                        .buttonStyle(.plain)
                        .font(.subheadline)
                        .foregroundStyle(Color("AccentColor"))
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // Status section
                    Text("Статус")
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(Color("SecondaryText"))
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                        .padding(.bottom, 4)

                    ForEach(ChapterStatus.allCases, id: \.self) { status in
                        let isOn = activeStatuses.contains(status)
                        Button {
                            ChapterListFilter.toggleStatus(status)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: status.icon)
                                    .foregroundStyle(status.color)
                                    .frame(width: 16)
                                Text(LocalizedStringKey(status.rawValue))
                                    .foregroundStyle(Color("PrimaryText"))
                                Spacer()
                                if isOn {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(Color("AccentColor"))
                                        .font(.system(size: 12, weight: .semibold))
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }

                    Divider().padding(.top, 4)

                    // Color label section
                    Text("Метка")
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(Color("SecondaryText"))
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                        .padding(.bottom, 4)

                    ForEach(RowLabelColor.allCases, id: \.self) { lc in
                        let isOn = activeColors.contains(lc)
                        Button {
                            ChapterListFilter.toggleColor(lc)
                        } label: {
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(lc.color)
                                    .frame(width: 12, height: 12)
                                Text(lc.title)
                                    .foregroundStyle(Color("PrimaryText"))
                                Spacer()
                                if isOn {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(Color("AccentColor"))
                                        .font(.system(size: 12, weight: .semibold))
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: 360)
        }
        .frame(width: 220)
        .background(Color("PrimaryAccent"))
    }
}

// MARK: - Row Label Color

enum RowLabelColor: String, CaseIterable {
    case red    = "red"
    case orange = "orange"
    case yellow = "yellow"
    case green  = "green"
    case blue   = "blue"
    case purple = "purple"
    case gray   = "gray"

    var title: LocalizedStringKey {
        switch self {
        case .red:    return "Красный"
        case .orange: return "Оранжевый"
        case .yellow: return "Жёлтый"
        case .green:  return "Зелёный"
        case .blue:   return "Синий"
        case .purple: return "Лиловый"
        case .gray:   return "Серый"
        }
    }

    var color: Color {
        switch self {
        case .red:    return Color(red: 0.95, green: 0.30, blue: 0.30)
        case .orange: return Color(red: 0.98, green: 0.60, blue: 0.20)
        case .yellow: return Color(red: 0.98, green: 0.85, blue: 0.20)
        case .green:  return Color(red: 0.30, green: 0.80, blue: 0.45)
        case .blue:   return Color(red: 0.25, green: 0.55, blue: 0.95)
        case .purple: return Color(red: 0.65, green: 0.35, blue: 0.90)
        case .gray:   return Color(red: 0.60, green: 0.60, blue: 0.65)
        }
    }
}

// MARK: - Chapter Row

private struct ChapterRow: View {
    let chapter: Chapter
    let number: Int
    var numberWidth: CGFloat = 18
    let isSelected: Bool
    var isDragTarget: Bool = false
    var showLabels: Bool = false
    let onSelect: () -> Void
    let onRename: () -> Void
    let onDelete: () -> Void

    var body: some View {
        DocumentListRow(
            number: number,
            numberWidth: numberWidth,
            title: chapter.title,
            status: chapter.status,
            label: showLabels ? RowLabelColor(rawValue: chapter.colorLabel) : nil,
            isSelected: isSelected,
            revision: chapter.updatedAt,
            emptyText: "Глава пуста",
            text: { chapter.text },
            onSelect: onSelect
        )
        .overlay(alignment: .top) {
            if isDragTarget {
                Rectangle()
                    .fill(Color("AccentColor"))
                    .frame(height: 2)
                    .padding(.horizontal, 8)
            }
        }
        .contextMenu {
            Button("Переименовать", action: onRename)
            Divider()
            Menu {
                Button { chapter.colorLabel = "" } label: {
                    Label("Убрать метку" as LocalizedStringKey, systemImage: chapter.colorLabel.isEmpty ? "checkmark" : "circle")
                }
                Divider()
                ForEach(RowLabelColor.allCases, id: \.self) { lc in
                    Button { chapter.colorLabel = lc.rawValue } label: {
                        Label(lc.title, systemImage: chapter.colorLabel == lc.rawValue ? "checkmark.circle.fill" : "circle.fill")
                    }
                }
            } label: {
                Text("Метка" as LocalizedStringKey)
            }
            Divider()
            Button("Удалить", role: .destructive, action: onDelete)
        }
    }
}

// MARK: - Drop Delegate

private struct ChapterDropDelegate: DropDelegate {
    let targetChapter: Chapter
    let chapters: [Chapter]
    @Binding var draggingID: UUID?
    @Binding var dropTargetID: UUID?
    let onReorder: (UUID, UUID) -> Void

    func dropEntered(info: DropInfo) {
        dropTargetID = targetChapter.id
    }

    func dropExited(info: DropInfo) {
        if dropTargetID == targetChapter.id {
            dropTargetID = nil
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        defer {
            draggingID = nil
            dropTargetID = nil
        }
        guard let fromID = draggingID else { return false }
        onReorder(fromID, targetChapter.id)
        return true
    }

    func validateDrop(info: DropInfo) -> Bool {
        draggingID != nil && draggingID != targetChapter.id
    }
}

// MARK: - Chapter List

struct ChapterListView: View {
    var project: WritingProject
    @Binding var selectedChapter: Chapter?
    @AppStorage("showChapterLabels") private var showLabels: Bool = false
    @AppStorage(ChapterListFilter.statusesKey) private var statusesRaw: String = ""
    @AppStorage(ChapterListFilter.colorsKey)   private var colorsRaw: String = ""
    @Environment(\.modelContext) private var modelContext

    @State private var isAdding = false
    @State private var newTitle = ""
    @State private var editingChapter: Chapter? = nil
    @State private var editingTitle = ""
    @State private var draggingChapterID: UUID? = nil
    @State private var dropTargetID: UUID? = nil

    var sorted: [Chapter] {
        let all = (project.chapters ?? []).sorted { $0.orderIndex < $1.orderIndex }
        // Именно через @AppStorage: чтение UserDefaults напрямую SwiftUI не отслеживает,
        // и список не обновлялся при выборе фильтра
        let statuses = ChapterListFilter.statuses(from: statusesRaw)
        let colors   = ChapterListFilter.colors(from: colorsRaw)
        guard !statuses.isEmpty || !colors.isEmpty else { return all }
        return all.filter { chapter in
            let statusMatch = statuses.isEmpty || statuses.contains(chapter.status)
            let colorMatch: Bool = {
                guard !colors.isEmpty else { return true }
                guard let lc = RowLabelColor(rawValue: chapter.colorLabel) else { return false }
                return colors.contains(lc)
            }()
            return statusMatch && colorMatch
        }
    }

    /// Номера по порядку в книге: при включённом фильтре они не сдвигаются.
    private var numbers: [UUID: Int] {
        let all = (project.chapters ?? []).sorted { $0.orderIndex < $1.orderIndex }
        return Dictionary(all.enumerated().map { ($1.id, $0 + 1) }, uniquingKeysWith: { first, _ in first })
    }

    var body: some View {
        VStack(spacing: 0) {
            DocumentListHeader(title: "Главы", addHelp: "Новая глава",
                               showLabels: $showLabels, isAdding: $isAdding) {
                newChapterForm
            }
            chapterList
        }
        .background(Theme.Palette.background)
            .popover(isPresented: Binding(
                get: { editingChapter != nil },
                set: { if !$0 { editingChapter = nil } }
            )) {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Переименовать главу")
                        .font(.headline)
                        .foregroundStyle(Color("PrimaryText"))
                    TextField("Название", text: $editingTitle)
                        .textFieldStyle(.plain)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .frame(width: 220)
                        .glassEffect(in: .rect(cornerRadius: 8))
                    HStack {
                        Button("Отмена") { editingChapter = nil }
                            .buttonStyle(.plain)
                            .foregroundStyle(Color("SecondaryText"))
                        Spacer()
                        Button("Сохранить") {
                            editingChapter?.title = editingTitle
                            try? modelContext.save()
                            editingChapter = nil
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(editingTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                .padding(18)
            }
    }

    private var isFiltered: Bool { !statusesRaw.isEmpty || !colorsRaw.isEmpty }

    private var newChapterForm: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Новая глава")
                .font(.headline)
                .foregroundStyle(Color("PrimaryText"))
            TextField("Название главы", text: $newTitle)
                .textFieldStyle(.plain)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(width: 220)
                .glassEffect(in: .rect(cornerRadius: 8))
                .onSubmit {
                    if !newTitle.trimmingCharacters(in: .whitespaces).isEmpty {
                        addChapter(); isAdding = false
                    }
                }
            HStack {
                Button("Отмена") { newTitle = ""; isAdding = false }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color("SecondaryText"))
                Spacer()
                Button("Создать") { addChapter(); isAdding = false }
                    .buttonStyle(.borderedProminent)
                    .disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(18)
    }

    @ViewBuilder
    private var chapterList: some View {
        let numbers = numbers
        ScrollView {
            VStack(spacing: 0) {
                ForEach(sorted, id: \.id) { chapter in
                    ChapterRow(
                        chapter: chapter,
                        number: numbers[chapter.id] ?? 0,
                        numberWidth: numbers.count > 99 ? 28 : 18,
                        isSelected: selectedChapter?.persistentModelID == chapter.persistentModelID,
                        isDragTarget: dropTargetID == chapter.id,
                        showLabels: showLabels,
                        onSelect: { selectedChapter = chapter },
                        onRename: {
                            editingChapter = chapter
                            editingTitle = chapter.title
                        },
                        onDelete: {
                            if selectedChapter?.id == chapter.id { selectedChapter = nil }
                            Trash.put(.chapter,
                                      title: chapter.title.isEmpty ? "Без названия" : chapter.title,
                                      text: chapterSnapshot(chapter), payload: TrashPayload(chapter),
                                      project: project, in: modelContext)
                            modelContext.delete(chapter)
                            try? modelContext.save()
                        }
                    )
                    .help(TextPreview.tooltip(chapter.text, empty: "Глава пуста"))
                    .onDrag {
                        draggingChapterID = chapter.id
                        return NSItemProvider(object: chapter.id.uuidString as NSString)
                    }
                    .onDrop(of: [.plainText], delegate: ChapterDropDelegate(
                        targetChapter: chapter,
                        chapters: sorted,
                        draggingID: $draggingChapterID,
                        dropTargetID: $dropTargetID,
                        onReorder: { fromID, toID in
                            reorderChapters(from: fromID, to: toID)
                        }
                    ))
                }
            }
            .padding(.bottom, Theme.Spacing.xs)
        }
        .background(Color("PrimaryAccent"))
        .overlay {
            if (project.chapters ?? []).isEmpty {
                emptyChaptersView
            } else if isFiltered && sorted.isEmpty {
                EmptyStateView(icon: "line.3.horizontal.decrease", title: "Ничего не найдено")
            }
        }
    }

    private func reorderChapters(from fromID: UUID, to toID: UUID) {
        // Переставляем в полном списке: при включённом фильтре `sorted` — только часть глав,
        // и новые номера совпали бы с номерами скрытых
        var reordered = (project.chapters ?? []).sorted { $0.orderIndex < $1.orderIndex }
        guard
            let fromIdx = reordered.firstIndex(where: { $0.id == fromID }),
            let toIdx   = reordered.firstIndex(where: { $0.id == toID }),
            fromIdx != toIdx
        else { return }
        let item = reordered.remove(at: fromIdx)
        reordered.insert(item, at: toIdx)
        for (newIndex, chapter) in reordered.enumerated() {
            chapter.orderIndex = newIndex
        }
        try? modelContext.save()
    }

    @ViewBuilder
    private var emptyChaptersView: some View {
        EmptyStateView(icon: "doc.text", title: "Глав пока нет", hint: "Нажмите + чтобы добавить первую")
    }

    private func addChapter() {
        let title = newTitle.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return }
        // Не count: после удаления главы он может совпасть с номером существующей
        let nextIndex = ((project.chapters ?? []).map(\.orderIndex).max() ?? -1) + 1
        let chapter = Chapter(title: title, orderIndex: nextIndex)
        chapter.project = project
        project.chapters = (project.chapters ?? []) + [chapter]
        try? modelContext.save()
        selectedChapter = chapter
        newTitle = ""
    }
}

// MARK: - Chapter Editor

struct ChapterEditorView: View {
    @Bindable var chapter: Chapter
    /// Место, которое нужно показать после открытия главы.
    @Binding var jump: TextJump?
    var links = ChapterPanelLinks()
    @Environment(\.modelContext) private var modelContext
    /// Запоминается между запусками. Не @AppStorage: его изменения не анимируются.
    @State private var showPanel = UserDefaults.standard.bool(forKey: Self.panelKey)
    private static let panelKey = "chapterPanelShown"
    @AppStorage("editorFontSize") private var fontSize: Double = 17
    @AppStorage("editorPadding")  private var editorPadding: Double = 30
    @AppStorage("editorNarrowColumn") private var narrowColumn = true
    @Environment(\.locale) private var locale
    /// Дебаунс-задача автосохранения (чтобы не писать в SwiftData/CloudKit на каждый символ)
    @State private var saveTask: Task<Void, Never>? = nil
    @State private var cursor = 0

    var body: some View {
        VStack(spacing: 0) {
            // ── Редактор + боковая панель ─────────────────────────
            HStack(spacing: 0) {
                RichTextEditor(
                    rtfData: Bindable(chapter).textData,
                    plainText: Bindable(chapter).text,
                    fontSize: fontSize,
                    horizontalPadding: editorPadding,
                    topPadding: 16,
                    columnWidth: narrowColumn ? RichTextEditor.comfortableWidth(fontSize: fontSize) : nil,
                    title: chapter.title.isEmpty ? AppText.string("Без названия", locale) : chapter.title,
                    placeholder: AppText.string("Начните писать...", locale),
                    documentID: chapter.id,
                    jump: jump?.chapterID == chapter.id ? jump : nil,
                    onJumped: { jump = nil },
                    onCursorMove: { cursor = $0 }
                )
                // Идентичность редактора привязана к главе: при переключении
                // создаётся свежий NSTextView, контент глав больше не "протекает".
                .id(EditorReloads.shared.key(chapter.id))
                .background(Color("Editor"))

                // ── Боковая панель ────────────────────────────────
                if showPanel {
                    ChapterPanel(chapter: chapter, cursor: cursor, links: links)
                        .sidePanel()
                }
            }
        }
        .background(Color("Editor"))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                GlassToolbarGroup {
                    Button {
                        withAnimation(.sidePanel) {
                            showPanel.toggle()
                        }
                        UserDefaults.standard.set(showPanel, forKey: Self.panelKey)
                    } label: {
                        GlassToolbarIcon("sidebar.right", isActive: showPanel, size: 36, glass: false)
                    }
                    .buttonStyle(PressButtonStyle())
                    .help("Панель главы")

                    Button {
                        FocusWindowManager.shared.open(
                            value: FocusEditorValue(kind: .chapter, id: chapter.id),
                            modelContainer: modelContext.container
                        )
                    } label: {
                        GlassToolbarIcon("arrow.up.left.and.arrow.down.right", size: 36, glass: false)
                    }
                    .buttonStyle(PressButtonStyle())
                    .help("Открыть в окне фокуса (⌘⇧F)")
                    .keyboardShortcut("f", modifiers: [.command, .shift])
                }
            }
            .sharedBackgroundVisibility(.hidden)
        }
        .onChange(of: chapter.text) {
            chapter.updatedAt = Date()
            ActivityLog.record(chapter.project?.id)
            saveTask?.cancel()
            saveTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(700))
                guard !Task.isCancelled else { return }
                try? modelContext.save()
                ChapterVersions.recordIfNeeded(chapter, in: modelContext)
            }
        }
        .onChange(of: chapter.id) { cursor = 0 }
    }
}

// MARK: - Выбор локации

struct LocationPickerPopover: View {
    var locations: [WorldLocation]
    var onSelect: (WorldLocation) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Выберите локацию")
                .font(.headline)
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 8)
            Divider()
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(locations, id: \.id) { location in
                        Button { onSelect(location) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(location.name.isEmpty ? String(localized: "Без названия") : location.name)
                                        .font(.body)
                                        .foregroundStyle(Color("PrimaryText"))
                                    if !location.type.isEmpty {
                                        Text(location.type)
                                            .font(.caption)
                                            .foregroundStyle(Color("SecondaryText"))
                                    }
                                }
                                Spacer()
                                Image(systemName: "plus")
                                    .foregroundStyle(Color("AccentColor"))
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                        }
                        .buttonStyle(.plain)
                        Divider()
                    }
                }
            }
            .frame(maxHeight: 280)
        }
        .frame(minWidth: 240)
        .background(Color("PrimaryAccent"))
    }
}

// MARK: - Trash Snapshot

private func chapterSnapshot(_ chapter: Chapter) -> String {
    var lines: [String] = []
    lines.append("Название: \(chapter.title)")
    lines.append("Статус: \(chapter.status.rawValue)")
    if !chapter.tags.isEmpty {
        lines.append("Теги: \(chapter.tags.joined(separator: ", "))")
    }
    if !chapter.notes.isEmpty {
        lines.append("\n— Заметки —\n\(chapter.notes)")
    }
    if !chapter.text.isEmpty {
        lines.append("\n— Текст —\n\(chapter.text)")
    }
    return lines.joined(separator: "\n")
}

