import SwiftUI
import SwiftData
import UniformTypeIdentifiers

// MARK: - Scene Row

private struct SceneRow: View {
    let scene: ScreenScene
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
            title: scene.title,
            status: scene.status,
            label: showLabels ? RowLabelColor(rawValue: scene.colorLabel) : nil,
            isSelected: isSelected,
            revision: [scene.updatedAt.timeIntervalSinceReferenceDate, Double(scene.activeVariationIndex)],
            emptyText: "Сцена пуста",
            text: { scene.activeText },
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
                Button { scene.colorLabel = "" } label: {
                    Label("Убрать метку" as LocalizedStringKey, systemImage: scene.colorLabel.isEmpty ? "checkmark" : "circle")
                }
                Divider()
                ForEach(RowLabelColor.allCases, id: \.self) { lc in
                    Button { scene.colorLabel = lc.rawValue } label: {
                        Label(lc.title, systemImage: scene.colorLabel == lc.rawValue ? "checkmark.circle.fill" : "circle.fill")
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

private struct SceneDropDelegate: DropDelegate {
    let targetScene: ScreenScene
    let scenes: [ScreenScene]
    @Binding var draggingID: UUID?
    @Binding var dropTargetID: UUID?
    let onReorder: (UUID, UUID) -> Void

    func dropEntered(info: DropInfo) { dropTargetID = targetScene.id }
    func dropExited(info: DropInfo) { if dropTargetID == targetScene.id { dropTargetID = nil } }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        defer { draggingID = nil; dropTargetID = nil }
        guard let fromID = draggingID else { return false }
        onReorder(fromID, targetScene.id)
        return true
    }

    func validateDrop(info: DropInfo) -> Bool {
        draggingID != nil && draggingID != targetScene.id
    }
}

// MARK: - Scene List

struct SceneListView: View {
    var project: WritingProject
    @Binding var selectedScene: ScreenScene?
    @AppStorage("showSceneLabels") private var showLabels: Bool = false
    @AppStorage(ChapterListFilter.statusesKey) private var statusesRaw: String = ""
    @AppStorage(ChapterListFilter.colorsKey)   private var colorsRaw: String = ""
    @Environment(\.modelContext) private var modelContext

    @State private var isAdding = false
    @State private var newTitle = ""
    @State private var editingScene: ScreenScene? = nil
    @State private var editingTitle = ""
    @State private var draggingSceneID: UUID? = nil
    @State private var dropTargetID: UUID? = nil

    var sorted: [ScreenScene] {
        let all = (project.scenes ?? []).sorted { $0.orderIndex < $1.orderIndex }
        let statuses = ChapterListFilter.statuses(from: statusesRaw)
        let colors   = ChapterListFilter.colors(from: colorsRaw)
        guard !statuses.isEmpty || !colors.isEmpty else { return all }
        return all.filter { scene in
            let statusMatch = statuses.isEmpty || statuses.contains(scene.status)
            let colorMatch: Bool = {
                guard !colors.isEmpty else { return true }
                guard let lc = RowLabelColor(rawValue: scene.colorLabel) else { return false }
                return colors.contains(lc)
            }()
            return statusMatch && colorMatch
        }
    }

    /// Номера по порядку в сценарии: при включённом фильтре они не сдвигаются.
    private var numbers: [UUID: Int] {
        let all = (project.scenes ?? []).sorted { $0.orderIndex < $1.orderIndex }
        return Dictionary(all.enumerated().map { ($1.id, $0 + 1) }, uniquingKeysWith: { first, _ in first })
    }

    private var isFiltered: Bool { !statusesRaw.isEmpty || !colorsRaw.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            DocumentListHeader(title: "Сцены", addHelp: "Новая сцена",
                               showLabels: $showLabels, isAdding: $isAdding) {
                newSceneForm
            }
            sceneList
        }
        .background(Theme.Palette.background)
            .popover(isPresented: Binding(
                get: { editingScene != nil },
                set: { if !$0 { editingScene = nil } }
            )) {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Переименовать сцену")
                        .font(.headline)
                        .foregroundStyle(Color("PrimaryText"))
                    TextField("Название", text: $editingTitle)
                        .textFieldStyle(.plain)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .frame(width: 220)
                        .glassEffect(in: .rect(cornerRadius: 8))
                    HStack {
                        Button("Отмена") { editingScene = nil }
                            .buttonStyle(.plain)
                            .foregroundStyle(Color("SecondaryText"))
                        Spacer()
                        Button("Сохранить") {
                            editingScene?.title = editingTitle
                            try? modelContext.save()
                            editingScene = nil
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(editingTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                .padding(18)
            }
    }

    private var newSceneForm: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Новая сцена")
                .font(.headline)
                .foregroundStyle(Color("PrimaryText"))
            TextField("Название сцены", text: $newTitle)
                .textFieldStyle(.plain)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(width: 220)
                .glassEffect(in: .rect(cornerRadius: 8))
                .onSubmit {
                    if !newTitle.trimmingCharacters(in: .whitespaces).isEmpty {
                        addScene(); isAdding = false
                    }
                }
            HStack {
                Button("Отмена") { newTitle = ""; isAdding = false }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color("SecondaryText"))
                Spacer()
                Button("Создать") { addScene(); isAdding = false }
                    .buttonStyle(.borderedProminent)
                    .disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(18)
    }

    @ViewBuilder
    private var sceneList: some View {
        let numbers = numbers
        ScrollView {
            VStack(spacing: 0) {
                ForEach(sorted, id: \.id) { scene in
                    SceneRow(
                        scene: scene,
                        number: numbers[scene.id] ?? 0,
                        numberWidth: numbers.count > 99 ? 28 : 18,
                        isSelected: selectedScene?.persistentModelID == scene.persistentModelID,
                        isDragTarget: dropTargetID == scene.id,
                        showLabels: showLabels,
                        onSelect: { selectedScene = scene },
                        onRename: {
                            editingScene = scene
                            editingTitle = scene.title
                        },
                        onDelete: {
                            if selectedScene?.id == scene.id { selectedScene = nil }
                            Trash.put(.scene,
                                      title: scene.title.isEmpty ? "Без названия" : scene.title,
                                      text: sceneSnapshot(scene), payload: TrashPayload(scene),
                                      project: project, in: modelContext)
                            modelContext.delete(scene)
                            try? modelContext.save()
                        }
                    )
                    .help(TextPreview.tooltip(scene.activeText, empty: "Сцена пуста"))
                    .onDrag {
                        draggingSceneID = scene.id
                        return NSItemProvider(object: scene.id.uuidString as NSString)
                    }
                    .onDrop(of: [.plainText], delegate: SceneDropDelegate(
                        targetScene: scene,
                        scenes: sorted,
                        draggingID: $draggingSceneID,
                        dropTargetID: $dropTargetID,
                        onReorder: { fromID, toID in
                            reorderScenes(from: fromID, to: toID)
                        }
                    ))
                }
            }
            .padding(.bottom, Theme.Spacing.xs)
        }
        .background(Theme.Palette.background)
        .overlay {
            if (project.scenes ?? []).isEmpty {
                EmptyStateView(icon: "film", title: "Сцен пока нет", hint: "Нажмите + чтобы добавить первую")
            } else if isFiltered && sorted.isEmpty {
                EmptyStateView(icon: "line.3.horizontal.decrease", title: "Ничего не найдено")
            }
        }
    }

    private func reorderScenes(from fromID: UUID, to toID: UUID) {
        // Переставляем в полном списке: при включённом фильтре `sorted` — только часть сцен,
        // и новые номера совпали бы с номерами скрытых
        var reordered = (project.scenes ?? []).sorted { $0.orderIndex < $1.orderIndex }
        guard
            let fromIdx = reordered.firstIndex(where: { $0.id == fromID }),
            let toIdx   = reordered.firstIndex(where: { $0.id == toID }),
            fromIdx != toIdx
        else { return }
        let item = reordered.remove(at: fromIdx)
        reordered.insert(item, at: toIdx)
        for (newIndex, scene) in reordered.enumerated() {
            scene.orderIndex = newIndex
        }
        try? modelContext.save()
    }

    private func addScene() {
        let title = newTitle.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return }
        // Не count: после удаления сцены он может совпасть с номером существующей
        let nextIndex = ((project.scenes ?? []).map(\.orderIndex).max() ?? -1) + 1
        let scene = ScreenScene(title: title, orderIndex: nextIndex)
        scene.project = project
        project.scenes = (project.scenes ?? []) + [scene]
        try? modelContext.save()
        selectedScene = scene
        newTitle = ""
    }
}

// MARK: - Scene Editor (no right sidebar)

struct SceneEditorView: View {
    @Bindable var scene: ScreenScene
    var onOpenRole: (ScreenRole) -> Void = { _ in }
    @Environment(\.modelContext) private var modelContext
    @AppStorage("editorFontSize") private var fontSize: Double = 17
    @AppStorage("editorPadding")  private var editorPadding: Double = 30
    @AppStorage("editorNarrowColumn") private var narrowColumn = true
    /// Запоминается между запусками. Не @AppStorage: его изменения не анимируются.
    @State private var showPanel = UserDefaults.standard.bool(forKey: Self.panelKey)
    private static let panelKey = "scenePanelShown"
    @Environment(\.locale) private var locale

    // Локальный индекс активной вариации (синхронизируется с моделью)
    @State private var activeIndex: Int = 0

    private var variations: [SceneVariation] { scene.variations }

    /// Редактор привязан к id активной вариации, а не к индексу вкладки: даже устаревший
    /// NSTextView не может записать текст в чужую вариацию.
    private var activeVariationID: UUID? { scene.variationID(at: activeIndex) }

    private var currentText: Binding<String> {
        guard let id = activeVariationID else { return .constant("") }
        return scene.textBinding(forVariation: id)
    }

    private var currentRTF: Binding<Data> {
        guard let id = activeVariationID else { return .constant(Data()) }
        return scene.rtfBinding(forVariation: id)
    }

    var body: some View {
        HStack(spacing: 0) {
            editor
            if showPanel {
                ScenePanel(scene: scene, variation: activeIndex, onOpenRole: onOpenRole)
                    .id(scene.persistentModelID)
                    .sidePanel()
            }
        }
        .background(Color("Editor"))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                GlassToolbarGroup {
                    Button {
                        withAnimation(.sidePanel) { showPanel.toggle() }
                        UserDefaults.standard.set(showPanel, forKey: Self.panelKey)
                    } label: {
                        GlassToolbarIcon("sidebar.right", isActive: showPanel, size: 36, glass: false)
                    }
                    .buttonStyle(PressButtonStyle())
                    .help("О сцене (⌘I)")
                    .keyboardShortcut("i", modifiers: .command)

                    Button {
                        FocusWindowManager.shared.open(
                            value: FocusEditorValue(kind: .scene, id: scene.id),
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
        .onChange(of: activeIndex) { _, newIndex in
            scene.activeVariationIndex = newIndex
            try? modelContext.save()
        }
        .onChange(of: currentText.wrappedValue) { _, _ in
            scene.updatedAt = Date()
            ActivityLog.record(scene.project?.id)
            DeferredSave.schedule(modelContext)
        }
        .onChange(of: scene.persistentModelID) { _, _ in
            // При смене сцены восстанавливаем последний активный индекс
            activeIndex = min(scene.activeVariationIndex, max(0, scene.variations.count - 1))
        }
        .onAppear {
            scene.materializeVariationsIfNeeded()
            activeIndex = min(scene.activeVariationIndex, max(0, scene.variations.count - 1))
        }
    }

    private var editor: some View {
        VStack(spacing: 0) {
            // Вкладки вариаций — над текстом сцены (в тулбаре их прятал overflow)
            SceneVariationTabBar(
                variations: variations,
                activeIndex: $activeIndex,
                onAdd: addVariation,
                onDelete: deleteVariation
            )
            .frame(maxWidth: .infinity)
            .padding(.top, Theme.Spacing.s)
            .padding(.bottom, Theme.Spacing.xxs)
            .background(Color("Editor"))

            RichTextEditor(
                rtfData: currentRTF,
                plainText: currentText,
                fontSize: fontSize,
                horizontalPadding: editorPadding,
                topPadding: 16,
                columnWidth: narrowColumn ? RichTextEditor.comfortableWidth(fontSize: fontSize) : nil,
                title: scene.title.isEmpty ? AppText.string("Без названия", locale) : scene.title,
                placeholder: AppText.string("Начните писать...", locale),
                documentID: activeVariationID
            )
            .id(activeVariationID)
            .background(Color("Editor"))
        }
    }

    private func addVariation() {
        var vars = scene.variations
        guard vars.count < 6 else { return }
        let newTitle = "Variation \(vars.count + 1)"
        vars.append(SceneVariation(title: newTitle))
        scene.variations = vars
        activeIndex = vars.count - 1
        scene.activeVariationIndex = activeIndex
        try? modelContext.save()
    }

    private func deleteVariation(at index: Int) {
        activeIndex = scene.removeVariation(at: index, active: activeIndex)
        scene.activeVariationIndex = activeIndex
        try? modelContext.save()
    }
}

// MARK: - Variation Tab Bar

struct SceneVariationTabBar: View {
    let variations: [SceneVariation]
    @Binding var activeIndex: Int
    let onAdd: () -> Void
    let onDelete: (Int) -> Void

    var body: some View {
        // В тесноте, например рядом с панелью «О сцене», остаются одни номера
        ViewThatFits(in: .horizontal) {
            tabs(isCompact: false)
            tabs(isCompact: true)
        }
        .padding(.horizontal, 4)
        .frame(height: 40)
        .glassCapsule()
    }

    private func tabs(isCompact: Bool) -> some View {
        HStack(spacing: 4) {
            ForEach(Array(variations.enumerated()), id: \.element.id) { index, _ in
                variationTab(index: index, isCompact: isCompact)
            }

            if variations.count < 6 {
                Button(action: onAdd) {
                    Image(systemName: "plus")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color("SecondaryText"))
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Добавить вариацию")
            }
        }
    }

    /// Пустую вариацию удаляем сразу, непустую — только после подтверждения (удаление необратимо).
    private func requestDelete(_ index: Int) {
        guard variations.indices.contains(index) else { return }
        if variations[index].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            onDelete(index)
            return
        }
        let alert = NSAlert()
        alert.messageText = "Удалить вариацию?"
        alert.informativeText = "Текст этой вариации будет удалён без возможности восстановления."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Удалить").hasDestructiveAction = true
        alert.addButton(withTitle: "Отмена")
        if let window = NSApp.keyWindow {
            alert.beginSheetModal(for: window) { response in
                if response == .alertFirstButtonReturn { onDelete(index) }
            }
        } else if alert.runModal() == .alertFirstButtonReturn {
            onDelete(index)
        }
    }

    @ViewBuilder
    private func variationTab(index: Int, isCompact: Bool) -> some View {
        let isActive = index == activeIndex

        HStack(spacing: 3) {
            Button(action: { activeIndex = index }) {
                // Название в данных всегда «Variation N», показываем его на языке приложения
                (isCompact ? Text(verbatim: "\(index + 1)") : Text("Вариация \(index + 1)"))
                    .font(.system(size: 14, weight: isActive ? .semibold : .regular))
                    .foregroundStyle(isActive ? Color("AccentColor") : Color("SecondaryText"))
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            .help("Вариация \(index + 1)")
            .accessibilityLabel(Text("Вариация \(index + 1)"))

            if variations.count > 1 {
                Button(action: { requestDelete(index) }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(isActive ? Color("AccentColor").opacity(0.8) : Color("SecondaryText").opacity(0.6))
                }
                .buttonStyle(.plain)
                .help("Удалить вариацию")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(isActive ? Color("AccentColor").opacity(0.12) : Color.clear)
                .padding(.horizontal, 6)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(isActive ? Color("AccentColor").opacity(0.3) : Color.clear, lineWidth: 1)
                .padding(.horizontal, 6)
        )
    }
}

// MARK: - Fullscreen Scene Editor

struct FullscreenSceneEditor: View {
    @Bindable var scene: ScreenScene
    var onClose: () -> Void

    @Environment(\.modelContext) private var modelContext
    @AppStorage("editorFontSize") private var fontSize: Double = 17
    @AppStorage("editorFocusPadding") private var focusPadding: Double = 40
    @State private var activeIndex: Int = 0
    @State private var showControls = true
    @State private var hideTask: Task<Void, Never>? = nil

    private var variations: [SceneVariation] { scene.variations }

    /// Редактор привязан к id активной вариации, а не к индексу вкладки: даже устаревший
    /// NSTextView не может записать текст в чужую вариацию.
    private var activeVariationID: UUID? { scene.variationID(at: activeIndex) }

    private var currentText: Binding<String> {
        guard let id = activeVariationID else { return .constant("") }
        return scene.textBinding(forVariation: id)
    }

    private var currentRTF: Binding<Data> {
        guard let id = activeVariationID else { return .constant(Data()) }
        return scene.rtfBinding(forVariation: id)
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color("Editor").ignoresSafeArea()

            // ── Текстовый редактор ────────────────────────────────
            ZStack(alignment: .topLeading) {
                if currentText.wrappedValue.isEmpty && currentRTF.wrappedValue.isEmpty {
                    Text("Начните писать...")
                        .foregroundStyle(Color("SecondaryText").opacity(0.4))
                        .font(.system(size: fontSize, design: .serif))
                        .padding(.top, 16)
                        .padding(.leading, focusPadding + 6)
                        .allowsHitTesting(false)
                }
                RichTextEditor(
                    rtfData: currentRTF,
                    plainText: currentText,
                    fontSize: fontSize,
                    horizontalPadding: focusPadding,
                    topPadding: 16
                )
                .id(activeVariationID)
            }
            .background(Color("Editor"))

            // ── Панель управления ─────────────────────────────────
            if showControls {
                VStack(spacing: 0) {
                    HStack {
                        Text(scene.title.isEmpty ? "Без названия" : scene.title)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color("SecondaryText").opacity(0.6))
                        Spacer()
                        let wordCount = currentText.wrappedValue.split(separator: " ").count
                        Text("\(wordCount) сл.")
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundStyle(Color("SecondaryText").opacity(0.5))
                        Button {
                            onClose()
                        } label: {
                            Image(systemName: "arrow.down.right.and.arrow.up.left")
                                .font(.system(size: 14))
                                .foregroundStyle(Color("SecondaryText").opacity(0.6))
                                .frame(width: 28, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Выйти из полноэкранного режима (Esc)")
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial)

                    // Табы вариаций
                    SceneVariationTabBar(
                        variations: variations,
                        activeIndex: $activeIndex,
                        onAdd: {
                            var vars = scene.variations
                            guard vars.count < 6 else { return }
                            vars.append(SceneVariation(title: "Variation \(vars.count + 1)"))
                            scene.variations = vars
                            activeIndex = vars.count - 1
                        },
                        onDelete: { index in
                            activeIndex = scene.removeVariation(at: index, active: activeIndex)
                        }
                    )
                    .padding(.vertical, 6)
                    .padding(.horizontal, 20)
                    .background(.ultraThinMaterial)
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            scene.materializeVariationsIfNeeded()
            activeIndex = min(scene.activeVariationIndex, max(0, scene.variations.count - 1))
            resetHideTimer()
        }
        .onKeyPress(.escape) {
            onClose()
            return .handled
        }
        .onChange(of: activeIndex) { _, newIndex in
            scene.activeVariationIndex = newIndex
            try? modelContext.save()
        }
        .onChange(of: currentText.wrappedValue) { _, _ in
            scene.updatedAt = Date()
            ActivityLog.record(scene.project?.id)
            DeferredSave.schedule(modelContext)
            resetHideTimer()
        }
        .onContinuousHover { phase in
            if case .active = phase { resetHideTimer() }
        }
    }

    private func resetHideTimer() {
        hideTask?.cancel()
        withAnimation(.easeInOut(duration: 0.2)) { showControls = true }
        hideTask = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeInOut(duration: 0.5)) { showControls = false }
            }
        }
    }
}

// MARK: - Trash Snapshot

private func sceneSnapshot(_ scene: ScreenScene) -> String {
    var lines: [String] = []
    lines.append("Название: \(scene.title)")
    lines.append("Статус: \(scene.status.rawValue)")
    if !scene.notes.isEmpty { lines.append("\n— Заметки —\n\(scene.notes)") }
    // Текст сцены живёт в вариациях; scene.text остался только от старых версий
    let variations = scene.variations.map(\.text)
    if variations.allSatisfy(\.isEmpty) {
        if !scene.text.isEmpty { lines.append("\n— Текст —\n\(scene.text)") }
    } else {
        for (i, text) in variations.enumerated() where !text.isEmpty {
            lines.append("\n— \(variations.count > 1 ? "Вариация \(i + 1)" : "Текст") —\n\(text)")
        }
    }
    return lines.joined(separator: "\n")
}
