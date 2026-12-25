import SwiftUI
import SwiftData

// MARK: - Сравнение вариаций сцены
//
// Слева сцены, справа сразу две вариации выбранной сцены: абзацы стоят друг напротив друга,
// отличия выделены. Сами тексты сравнивает TextComparison.

struct SceneComparisonView: View {
    let project: WritingProject
    /// Сцена, открытая в редакторе: с неё и начинаем.
    var openedScene: ScreenScene? = nil
    var leadingDivider = true
    let onOpenScene: (ScreenScene) -> Void

    @State private var selected: ScreenScene? = nil
    /// Число вариаций по сценам. Они лежат в JSON, разбирать его на каждую перерисовку дорого.
    @State private var counts: [UUID: Int] = [:]

    private var scenes: [ScreenScene] {
        (project.scenes ?? []).sorted { $0.orderIndex < $1.orderIndex }
    }

    var body: some View {
        let scenes = scenes
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                ListHeader(title: "Сцены") { EmptyView() }
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(scenes.enumerated()), id: \.element.id) { i, scene in
                            row(scene, number: i + 1, numberWidth: scenes.count > 99 ? 28 : 18)
                        }
                    }
                    .padding(.bottom, Theme.Spacing.xs)
                }
                .overlay {
                    if scenes.isEmpty { EmptyStateView(icon: "film", title: "Сцен пока нет") }
                }
            }
            .listPanel(backdrop: Theme.Palette.editor, leadingDivider: leadingDivider)

            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.Palette.editor)
        }
        .task(id: scenes.map { [$0.id.hashValue, $0.updatedAt.hashValue] }) {
            counts = Dictionary(scenes.map { ($0.id, $0.variations.count) }, uniquingKeysWith: { a, _ in a })
            if selected == nil || !scenes.contains(where: { $0.id == selected?.id }) {
                let comparable = scenes.filter { counts[$0.id] ?? 0 > 1 }
                selected = comparable.first { $0.id == openedScene?.id } ?? comparable.first ?? scenes.first
            }
        }
    }

    private func row(_ scene: ScreenScene, number: Int, numberWidth: CGFloat) -> some View {
        let isSelected = selected?.id == scene.id
        let count = counts[scene.id] ?? 1
        return Button { selected = scene } label: {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
                Text(verbatim: "\(number)")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(isSelected ? Theme.Palette.accent : Theme.Palette.textSecondary)
                    .frame(width: numberWidth, alignment: .trailing)
                VStack(alignment: .leading, spacing: 2) {
                    (scene.title.isEmpty ? Text("Без названия") : Text(verbatim: scene.title))
                        .font(.body)
                        .foregroundStyle(isSelected ? Theme.Palette.accent
                                         : count > 1 ? Theme.Palette.textPrimary : Theme.Palette.textSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text("\(count) вариаций")
                        .font(.caption)
                        .foregroundStyle(Theme.Palette.textSecondary)
                }
                Spacer(minLength: 0)
            }
            .listRowSelection(isSelected)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var detail: some View {
        if let scene = selected {
            if (counts[scene.id] ?? 1) > 1 {
                VariationComparison(scene: scene)
                    .id(scene.persistentModelID)
            } else {
                VStack(spacing: Theme.Spacing.s) {
                    Image(systemName: "rectangle.split.2x1")
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(Theme.Palette.textSecondary.opacity(0.5))
                    VStack(spacing: Theme.Spacing.xxs) {
                        Text("Сравнивать пока нечего")
                            .font(.callout.weight(.medium))
                        Text("Добавьте вторую вариацию кнопкой + над текстом сцены")
                            .font(.caption)
                    }
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .multilineTextAlignment(.center)
                    Button { onOpenScene(scene) } label: {
                        Text("Открыть сцену")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(Theme.Palette.accent)
                            .padding(.horizontal, Theme.Spacing.m)
                            .frame(height: 32)
                    }
                    .buttonStyle(GlassCapsuleButtonStyle())
                }
            }
        }
    }
}

// MARK: - Две вариации рядом

private struct VariationComparison: View {
    @Bindable var scene: ScreenScene

    @Environment(\.modelContext) private var modelContext
    @AppStorage("editorFontSize") private var fontSize: Double = 17
    @AppStorage("comparisonTogether") private var isTogether = false

    @State private var variations: [SceneVariation] = []
    // Номера, а не id: у старых сцен вариации ещё не записаны, и id у них каждый раз новый
    @State private var a = 0
    @State private var b = 1
    @State private var result: TextComparison? = nil
    @State private var current = 0

    private struct Source: Equatable {
        let a: Int
        let b: Int
        let texts: [String]
    }

    /// Разные или пустые тексты в один не сложить, их показываем только рядом.
    private var canMerge: Bool {
        switch result?.verdict {
        case .edits, .equal, nil: return true
        default:                  return false
        }
    }
    private var together: Bool { isTogether && canMerge }

    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                header(proxy)
                Rectangle().fill(Theme.Palette.border).frame(height: 1)
                sides
                Rectangle().fill(Theme.Palette.border).frame(height: 1)
                if let result { text(result) } else { Spacer(minLength: 0) }
            }
        }
        .onChange(of: scene.updatedAt, initial: true) { load() }
        .task(id: Source(a: a, b: b, texts: variations.map(\.text))) {
            guard variations.indices.contains(a), variations.indices.contains(b) else { return }
            let left = variations[a].text, right = variations[b].text
            let new = await Task.detached(priority: .userInitiated) { TextComparison(left, right) }.value
            guard !Task.isCancelled else { return }
            result = new
            current = 0
        }
    }

    private func load() {
        let isFirst = variations.isEmpty
        variations = scene.variations
        let last = max(variations.count - 1, 0)
        if isFirst {
            a = min(scene.activeVariationIndex, last)
            b = a < last ? a + 1 : 0
        } else {
            a = min(a, last)
            b = min(b, last)
            if a == b { b = a == 0 ? last : 0 }
        }
    }

    // MARK: Шапка

    private func header(_ proxy: ScrollViewProxy) -> some View {
        HStack(spacing: Theme.Spacing.s) {
            HStack(spacing: 2) {
                modeButton("Рядом", isOn: !together) { isTogether = false }
                modeButton("Вместе", isOn: together) { isTogether = true }
                    .disabled(!canMerge)
                    .opacity(canMerge ? 1 : 0.45)
            }
            .padding(3)
            .glassCapsule()

            Spacer(minLength: 0)

            switch result?.verdict {
            case .edits:
                let edits = result?.edits ?? 0
                Text("Правка \(current + 1) из \(edits)")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(Theme.Palette.textSecondary)
                HStack(spacing: 0) {
                    ListHeaderButton(icon: "chevron.up", foreground: Theme.Palette.textPrimary,
                                     help: "Предыдущая правка (⌥⌘↑)") { move(-1, proxy) }
                        .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                    ListHeaderButton(icon: "chevron.down", foreground: Theme.Palette.textPrimary,
                                     help: "Следующая правка (⌥⌘↓)") { move(1, proxy) }
                        .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                }
            case .equal:      note("Тексты одинаковые")
            case .unrelated:  note("Вариации почти не совпадают, поэтому отличия не выделены")
            case .emptyLeft:  note("В вариации A пока нет текста")
            case .emptyRight: note("В вариации B пока нет текста")
            case .empty:      note("В обеих вариациях пока нет текста")
            case nil:         EmptyView()
            }
        }
        .padding(.horizontal, Theme.Spacing.m)
        .frame(height: 52)
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(Theme.Palette.textSecondary)
            .lineLimit(1)
    }

    private func modeButton(_ title: LocalizedStringKey, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.callout.weight(isOn ? .semibold : .regular))
                .foregroundStyle(isOn ? Theme.Palette.accent : Theme.Palette.textSecondary)
                .padding(.horizontal, Theme.Spacing.s)
                .frame(height: 26)
                .background(Capsule().fill(isOn ? Theme.Palette.accent.opacity(0.14) : .clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func move(_ step: Int, _ proxy: ScrollViewProxy) {
        guard let result, result.edits > 0 else { return }
        current = (current + step + result.edits) % result.edits
        guard let row = result.rows.first(where: { $0.edit == current }) else { return }
        withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(row.id, anchor: .center) }
    }

    // MARK: Выбор вариаций

    private var sides: some View {
        HStack(spacing: Theme.Spacing.xs) {
            side(.removed, index: a, onChoose: chooseA)
                .frame(maxWidth: .infinity, alignment: .leading)
            ListHeaderButton(icon: "arrow.left.arrow.right", help: "Поменять местами") { (a, b) = (b, a) }
            side(.added, index: b, onChoose: chooseB)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, Theme.Spacing.m)
        .frame(height: 44)
    }

    // Выбрали вариацию, которая уже стоит напротив, — меняем их местами
    private func chooseA(_ index: Int) {
        if index == b { b = a }
        a = index
    }

    private func chooseB(_ index: Int) {
        if index == a { a = b }
        b = index
    }

    private func side(_ mark: TextComparison.Mark, index: Int, onChoose: @escaping (Int) -> Void) -> some View {
        HStack(spacing: Theme.Spacing.xs) {
            Text(verbatim: mark == .removed ? "A" : "B")
                .font(.caption.weight(.bold))
                .foregroundStyle(Theme.Palette.textPrimary)
                .frame(width: 20, height: 20)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous).fill(mark.color))

            Menu {
                ForEach(variations.indices, id: \.self) { i in
                    Button { onChoose(i) } label: {
                        if i == index { Label("Вариация \(i + 1)", systemImage: "checkmark") } else { Text("Вариация \(i + 1)") }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Text("Вариация \(index + 1)")
                        .font(.body.weight(.medium))
                        .foregroundStyle(Theme.Palette.textPrimary)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Theme.Palette.textSecondary)
                }
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()

            if scene.activeVariationIndex == index {
                Text("основная")
                    .font(.caption)
                    .foregroundStyle(Theme.Palette.textSecondary)
            } else {
                Button {
                    scene.activeVariationIndex = index
                    try? modelContext.save()
                } label: {
                    Text("Сделать основной")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Theme.Palette.accent)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Эта вариация будет открываться в редакторе сцены")
            }
        }
        .lineLimit(1)
    }

    // MARK: Текст

    private func text(_ result: TextComparison) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(result.rows) { row in
                    rowView(row, isQuiet: result.verdict == .edits && row.edit == nil,
                            isCurrent: row.edit == current && result.edits > 1)
                        .id(row.id)
                }
            }
            .padding(.vertical, Theme.Spacing.m)
        }
        .background(alignment: .center) {
            if !together { Rectangle().fill(Theme.Palette.border).frame(width: 1) }
        }
    }

    private func rowView(_ row: TextComparison.Row, isQuiet: Bool, isCurrent: Bool) -> some View {
        Group {
            if together {
                VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                    ForEach(Array(row.merged.enumerated()), id: \.offset) { _, pieces in
                        paragraph(pieces, isQuiet: isQuiet)
                    }
                }
                .frame(maxWidth: RichTextEditor.comfortableWidth(fontSize: fontSize), alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, Theme.Spacing.l)
            } else {
                HStack(alignment: .top, spacing: 0) {
                    paragraph(row.left, isQuiet: isQuiet)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Theme.Spacing.l)
                    paragraph(row.right, isQuiet: isQuiet)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Theme.Spacing.l)
                }
            }
        }
        .padding(.vertical, 5)
        .background(alignment: .leading) {
            if isCurrent {
                ZStack(alignment: .leading) {
                    Theme.Palette.textPrimary.opacity(0.04)
                    Theme.Palette.accent.frame(width: 2)
                }
            }
        }
    }

    private func paragraph(_ pieces: [TextComparison.Piece], isQuiet: Bool) -> some View {
        var text = AttributedString()
        for piece in pieces {
            var part = AttributedString(piece.text)
            if piece.mark != .same { part.backgroundColor = piece.mark.color }
            if piece.mark == .removed, together { part.strikethroughStyle = .single }
            text += part
        }
        return Text(text)
            .font(.system(size: fontSize - 1, design: .serif))
            .lineSpacing(4)
            .foregroundStyle(Theme.Palette.textPrimary.opacity(isQuiet ? 0.6 : 1))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private extension TextComparison.Mark {
    /// A — голубой, B — золотой.
    var color: Color {
        switch self {
        case .same:    return .clear
        case .removed: return Color(red: 0.33, green: 0.58, blue: 0.90).opacity(0.32)
        case .added:   return Theme.Palette.accent.opacity(0.32)
        }
    }
}
