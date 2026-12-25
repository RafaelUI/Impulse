import SwiftUI
import SwiftData

// MARK: - Focus Editor Window Value

/// Передаётся в FocusWindowManager.open() для открытия редактора
struct FocusEditorValue: Codable, Hashable {
    enum Kind: String, Codable { case chapter, scene }
    let kind: Kind
    let id: UUID
}

// MARK: - Focus Editor Dispatcher
// Получает значение из FocusWindowManager и загружает нужную модель

struct FocusEditorDispatchView: View {
    let value: FocusEditorValue

    @AppStorage("appColorScheme") private var colorSchemeRaw: String = "system"
    private var preferredColorScheme: ColorScheme? {
        switch colorSchemeRaw {
        case "light": return .light
        case "dark":  return .dark
        default:      return nil
        }
    }

    var body: some View {
        Group {
            switch value.kind {
            case .chapter:
                FocusChapterEditorView(chapterID: value.id)
            case .scene:
                FocusSceneEditorView(sceneID: value.id)
            }
        }
        .preferredColorScheme(preferredColorScheme)
    }
}

// MARK: - Focus Chapter Editor

struct FocusChapterEditorView: View {
    let chapterID: UUID

    @Environment(\.modelContext) private var modelContext
    @AppStorage("editorFontSize") private var fontSize: Double = 17
    @AppStorage("editorFocusPadding") private var focusPadding: Double = 40

    @Query private var chapters: [Chapter]
    private var chapter: Chapter? { chapters.first { $0.id == chapterID } }

    @State private var showControls = false

    var body: some View {
        Group {
            if let chapter {
                editorView(chapter: chapter)
            } else {
                Color("Editor").ignoresSafeArea()
                    .overlay {
                        Text("Глава не найдена")
                            .foregroundStyle(.secondary)
                    }
            }
        }
        .frame(minWidth: 600, minHeight: 400)
    }

    @ViewBuilder
    private func editorView(chapter: Chapter) -> some View {
        ZStack(alignment: .top) {
            Color("Editor").ignoresSafeArea()

            // ── Редактор ──────────────────────────────────────────
            ZStack(alignment: .topLeading) {
                if chapter.text.isEmpty && chapter.textData.isEmpty {
                    Text("Начните писать...")
                        .foregroundStyle(Color("SecondaryText").opacity(0.4))
                        .font(.system(size: fontSize, design: .serif))
                        .padding(.top, 16)
                        .padding(.leading, focusPadding + 6)
                        .allowsHitTesting(false)
                }
                RichTextEditor(
                    rtfData: Bindable(chapter).textData,
                    plainText: Bindable(chapter).text,
                    fontSize: fontSize,
                    horizontalPadding: focusPadding,
                    topPadding: showControls ? 44 : 16
                )
                .id(EditorReloads.shared.key(chapter.id))
                .animation(.easeInOut(duration: 0.2), value: showControls)
            }
            .background(Color("Editor"))

            // ── Плавающая панель ──────────────────────────────────
            if showControls {
                focusBar(
                    title: chapter.title.isEmpty ? "Без названия" : chapter.title,
                    wordCount: chapter.text.split { $0.isWhitespace }.count
                )
                .transition(.move(edge: .top).combined(with: .opacity))
            }

        }
        .onContinuousHover { phase in
            switch phase {
            case .active(let location):
                let inTopZone = location.y < 44
                withAnimation(.easeOut(duration: 0.15)) { showControls = inTopZone }
            case .ended:
                withAnimation(.easeIn(duration: 0.2)) { showControls = false }
            }
        }
        .onChange(of: chapter.text) { _, _ in
            chapter.updatedAt = Date()
            ActivityLog.record(chapter.project?.id)
            DeferredSave.schedule(modelContext)
        }
    }

    @ViewBuilder
    private func focusBar(title: String, wordCount: Int) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color("SecondaryText").opacity(0.7))
                .lineLimit(1)
            Spacer()
            Text("\(wordCount) сл.")
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(Color("SecondaryText").opacity(0.5))
            Button { NSApp.keyWindow?.close() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color("SecondaryText").opacity(0.6))
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color("SecondaryText").opacity(0.1)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Закрыть окно фокуса")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity)
        .background(Material.ultraThin)
    }
}

// MARK: - Focus Scene Editor

struct FocusSceneEditorView: View {
    let sceneID: UUID

    @Environment(\.modelContext) private var modelContext
    @AppStorage("editorFontSize") private var fontSize: Double = 17
    @AppStorage("editorFocusPadding") private var focusPadding: Double = 40

    @Query private var scenes: [ScreenScene]
    private var scene: ScreenScene? { scenes.first { $0.id == sceneID } }

    @State private var activeIndex: Int = 0
    @State private var showControls = false

    var body: some View {
        Group {
            if let scene {
                editorView(scene: scene)
            } else {
                Color("Editor").ignoresSafeArea()
                    .overlay {
                        Text("Сцена не найдена")
                            .foregroundStyle(.secondary)
                    }
            }
        }
        .frame(minWidth: 600, minHeight: 400)
    }

    @ViewBuilder
    private func editorView(scene: ScreenScene) -> some View {
        // Редактор привязан к id активной вариации, а не к индексу вкладки
        let activeVariationID = scene.variationID(at: activeIndex)
        let currentText: Binding<String> = activeVariationID.map { scene.textBinding(forVariation: $0) } ?? .constant("")
        let currentRTF: Binding<Data> = activeVariationID.map { scene.rtfBinding(forVariation: $0) } ?? .constant(Data())

        // Высота панели: строка + вкладки вариаций
        let barHeight: CGFloat = 60

        ZStack(alignment: .top) {
            Color("Editor").ignoresSafeArea()

            // ── Редактор ──────────────────────────────────────────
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
                    topPadding: showControls ? barHeight : 16
                )
                .id(activeVariationID)
                .animation(.easeInOut(duration: 0.2), value: showControls)
            }
            .background(Color("Editor"))

            // ── Плавающая панель ──────────────────────────────────
            if showControls {
                VStack(spacing: 0) {
                    focusBar(
                        title: scene.title.isEmpty ? "Без названия" : scene.title,
                        wordCount: currentText.wrappedValue.split { $0.isWhitespace }.count
                    )
                    variationTabBar(scene: scene)
                        .padding(.vertical, 4)
                        .padding(.horizontal, 20)
                        .background(Material.ultraThin)
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }

        }
        .onContinuousHover { phase in
            switch phase {
            case .active(let location):
                let inTopZone = location.y < barHeight
                withAnimation(.easeOut(duration: 0.15)) { showControls = inTopZone }
            case .ended:
                withAnimation(.easeIn(duration: 0.2)) { showControls = false }
            }
        }
        .onAppear {
            scene.materializeVariationsIfNeeded()
            activeIndex = min(scene.activeVariationIndex, max(0, scene.variations.count - 1))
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
    }

    @ViewBuilder
    private func focusBar(title: String, wordCount: Int) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color("SecondaryText").opacity(0.7))
                .lineLimit(1)

            Spacer()

            Text("\(wordCount) сл.")
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(Color("SecondaryText").opacity(0.5))

            Button {
                NSApp.keyWindow?.close()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color("SecondaryText").opacity(0.6))
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color("SecondaryText").opacity(0.1)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Закрыть окно фокуса")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity)
        .background(Material.ultraThin)
    }

    @ViewBuilder
    private func variationTabBar(scene: ScreenScene) -> some View {
        SceneVariationTabBar(
            variations: scene.variations,
            activeIndex: $activeIndex,
            onAdd: {
                var vars = scene.variations
                guard vars.count < 6 else { return }
                vars.append(SceneVariation(title: "Variation \(vars.count + 1)"))
                scene.variations = vars
                activeIndex = vars.count - 1
                try? modelContext.save()
            },
            onDelete: { index in
                activeIndex = scene.removeVariation(at: index, active: activeIndex)
                try? modelContext.save()
            }
        )
    }
}
