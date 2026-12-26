import SwiftUI
import SwiftData

// MARK: - Окно фокуса
//
// Только текст: ни списков, ни панелей. Полоса с названием появляется, когда мышь у верхнего края.
// Открывает окно FocusWindowManager.

struct FocusEditorValue: Codable, Hashable {
    enum Kind: String, Codable { case chapter, scene }
    let kind: Kind
    let id: UUID
}

struct FocusEditorDispatchView: View {
    let value: FocusEditorValue
    let close: () -> Void

    @ObservedObject private var languageManager = LanguageManager.shared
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
            case .chapter: FocusChapterEditorView(id: value.id, close: close)
            case .scene:   FocusSceneEditorView(id: value.id, close: close)
            }
        }
        .frame(minWidth: 600, minHeight: 400)
        .preferredColorScheme(preferredColorScheme)
        // Окно создаётся в обход SwiftUI, поэтому язык приложения само не получает
        .environment(\.locale, languageManager.currentLocale)
    }
}

// MARK: - Глава

private struct FocusChapterEditorView: View {
    let close: () -> Void

    @Environment(\.modelContext) private var modelContext
    // Только нужная глава: без условия в память грузились тексты всех книг
    @Query private var found: [Chapter]
    @State private var saveTask: Task<Void, Never>? = nil

    init(id: UUID, close: @escaping () -> Void) {
        self.close = close
        _found = Query(filter: #Predicate<Chapter> { $0.id == id })
    }

    var body: some View {
        if let chapter = found.first {
            FocusEditor(title: chapter.title, text: Bindable(chapter).text, rtf: Bindable(chapter).textData,
                        documentID: chapter.id, close: close) { EmptyView() }
                .id(EditorReloads.shared.key(chapter.id))
                .onChange(of: chapter.text) {
                    chapter.updatedAt = Date()
                    ActivityLog.record(chapter.project?.id)
                    DeferredSave.schedule(modelContext)
                    saveTask?.cancel()
                    saveTask = Task {
                        try? await Task.sleep(for: .milliseconds(700))
                        guard !Task.isCancelled else { return }
                        ChapterVersions.recordIfNeeded(chapter, in: modelContext)
                    }
                }
        } else {
            FocusMissing(text: "Глава не найдена")
        }
    }
}

// MARK: - Сцена

private struct FocusSceneEditorView: View {
    let close: () -> Void

    @Environment(\.modelContext) private var modelContext
    @Query private var found: [ScreenScene]
    @State private var activeIndex = 0

    init(id: UUID, close: @escaping () -> Void) {
        self.close = close
        _found = Query(filter: #Predicate<ScreenScene> { $0.id == id })
    }

    var body: some View {
        if let scene = found.first {
            editor(scene)
                .onAppear {
                    scene.materializeVariationsIfNeeded()
                    activeIndex = min(scene.activeVariationIndex, max(0, scene.variations.count - 1))
                }
                .onChange(of: activeIndex) { _, index in
                    scene.activeVariationIndex = index
                    try? modelContext.save()
                }
        } else {
            FocusMissing(text: "Сцена не найдена")
        }
    }

    @ViewBuilder
    private func editor(_ scene: ScreenScene) -> some View {
        // Редактор привязан к id вариации, а не к номеру вкладки
        if let id = scene.variationID(at: activeIndex) {
            let text = scene.textBinding(forVariation: id)
            FocusEditor(title: scene.title, text: text, rtf: scene.rtfBinding(forVariation: id),
                        documentID: id, close: close) {
                SceneVariationTabBar(
                    variations: scene.variations,
                    activeIndex: $activeIndex,
                    onAdd: {
                        var variations = scene.variations
                        guard variations.count < 6 else { return }
                        variations.append(SceneVariation(title: "Variation \(variations.count + 1)"))
                        scene.variations = variations
                        activeIndex = variations.count - 1
                        try? modelContext.save()
                    },
                    onDelete: { index in
                        activeIndex = scene.removeVariation(at: index, active: activeIndex)
                        scene.activeVariationIndex = activeIndex
                        try? modelContext.save()
                    }
                )
                .padding(.bottom, Theme.Spacing.xs)
            }
            .onChange(of: text.wrappedValue) {
                scene.updatedAt = Date()
                ActivityLog.record(scene.project?.id)
                DeferredSave.schedule(modelContext)
            }
        }
    }
}

// MARK: - Редактор с полосой

private struct FocusEditor<Extra: View>: View {
    let title: String
    @Binding var text: String
    @Binding var rtf: Data
    let documentID: UUID
    let close: () -> Void
    /// Вторая строка полосы: вкладки вариаций у сцены.
    @ViewBuilder let extra: Extra

    @Environment(\.locale) private var locale
    @AppStorage("editorFontSize") private var fontSize: Double = 17
    @AppStorage("editorNarrowColumn") private var narrowColumn = true

    @State private var isBarShown = false
    @State private var barHeight: CGFloat = 0

    /// Мышь выше этой линии показывает полосу.
    private static var hotZone: CGFloat { 44 }

    var body: some View {
        ZStack(alignment: .top) {
            Theme.Palette.editor.ignoresSafeArea()

            // Отступ сверху постоянный: полоса ложится поверх, и текст под ней не прыгает
            RichTextEditor(
                rtfData: $rtf,
                plainText: $text,
                fontSize: fontSize,
                horizontalPadding: 40,
                topPadding: 48,
                columnWidth: narrowColumn ? RichTextEditor.comfortableWidth(fontSize: fontSize) : nil,
                placeholder: AppText.string("Начните писать...", locale),
                documentID: documentID
            )
            .id(documentID)

            if isBarShown {
                bar.transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .onContinuousHover { phase in
            var shows = false
            if case .active(let point) = phase {
                // Показанная полоса держится, пока мышь над ней: у сцены она выше верхней зоны
                shows = point.y < (isBarShown ? max(barHeight, Self.hotZone) : Self.hotZone)
            }
            guard shows != isBarShown else { return }
            withAnimation(.easeOut(duration: 0.18)) { isBarShown = shows }
        }
    }

    private var bar: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.Spacing.s) {
                (title.isEmpty ? Text("Без названия") : Text(verbatim: title))
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text("\(text.split(whereSeparator: \.isWhitespace).count) сл.")
                    .font(.callout.monospacedDigit())
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Theme.Palette.textSecondary.opacity(0.12)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Закрыть окно фокуса")
                .accessibilityLabel(Text("Закрыть окно фокуса"))
            }
            .foregroundStyle(Theme.Palette.textSecondary)
            .padding(.horizontal, Theme.Spacing.l - 4)
            .frame(height: 40)
            extra
        }
        .frame(maxWidth: .infinity)
        .background(.ultraThinMaterial)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.Palette.border).frame(height: 1) }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { barHeight = $0 }
    }
}

private struct FocusMissing: View {
    let text: LocalizedStringKey

    var body: some View {
        ZStack {
            Theme.Palette.editor.ignoresSafeArea()
            Text(text).foregroundStyle(Theme.Palette.textSecondary)
        }
    }
}
