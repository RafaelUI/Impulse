import SwiftUI
import SwiftData

// MARK: - Настройки
//
// Слева разделы, справа содержимое. Открываются со стартового экрана и по ⌘, из любого места.

struct SettingsView: View {

    enum Section: String, CaseIterable, Identifiable {
        case look     = "Вид и текст"
        case projects = "Проекты"
        case history  = "История глав"
        case trash    = "Корзина"
        case cache    = "Кэш поиска"

        var id: String { rawValue }
        var icon: String {
            switch self {
            case .look:     return "textformat"
            case .projects: return "folder"
            case .history:  return "clock"
            case .trash:    return "trash"
            case .cache:    return "internaldrive"
            }
        }
    }

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var languageManager = LanguageManager.shared
    @State private var section: Section? = .look

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Настройки")
                    .font(.system(.title3, design: .serif, weight: .semibold))
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .padding(.horizontal, Theme.Spacing.l - 2)
                    .padding(.top, Theme.Spacing.l - 4)
                    .padding(.bottom, Theme.Spacing.xs)
                WorkspaceSidebar(items: Section.allCases, selection: $section,
                                 title: { LocalizedStringKey($0.rawValue) }, icon: { $0.icon })
            }
            .frame(width: 200)

            Rectangle().fill(Theme.Palette.border).frame(width: 1)

            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(LocalizedStringKey((section ?? .look).rawValue))
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Theme.Palette.textPrimary)
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.Palette.textSecondary)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(Theme.Palette.textSecondary.opacity(0.12)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .help("Закрыть")
                    .accessibilityLabel(Text("Закрыть"))
                }
                .padding(.horizontal, Theme.Spacing.l)
                .padding(.top, Theme.Spacing.m + 2)
                .padding(.bottom, Theme.Spacing.m)

                if section == .history {
                    Rectangle().fill(Theme.Palette.border).frame(height: 1)
                }
                page.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .background(Theme.Palette.background)
        .frame(minWidth: 820, idealWidth: 900, minHeight: 540, idealHeight: 620)
        .environment(\.locale, languageManager.currentLocale)
    }

    @ViewBuilder
    private var page: some View {
        switch section ?? .look {
        case .look:     LookSettings()
        case .projects: ProjectSettings()
        case .history:  ChapterHistoryView()
        case .trash:    TrashView()
        case .cache:    CacheSettings()
        }
    }
}

// MARK: - Общие части

extension View {
    /// Плашка со строками.
    func settingsBox() -> some View {
        background(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous).fill(Theme.Palette.editor))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                .strokeBorder(Theme.Palette.border, lineWidth: 1))
    }
}

private struct SettingsRow<Control: View>: View {
    let title: LocalizedStringKey
    var isFirst = false
    @ViewBuilder let control: Control

    var body: some View {
        VStack(spacing: 0) {
            if !isFirst {
                Rectangle().fill(Theme.Palette.border).frame(height: 1).padding(.leading, Theme.Spacing.m)
            }
            HStack {
                Text(title).font(.body).foregroundStyle(Theme.Palette.textPrimary)
                Spacer(minLength: Theme.Spacing.m)
                control
            }
            .padding(.horizontal, Theme.Spacing.m)
            .frame(height: 44)
        }
    }
}

/// Переключатель из двух режимов в стеклянной капсуле.
struct ModeSwitch: View {
    let first: LocalizedStringKey
    let second: LocalizedStringKey
    @Binding var isSecond: Bool
    /// false — второй режим сейчас невозможен.
    var canUseSecond = true

    var body: some View {
        HStack(spacing: 2) {
            option(first, isOn: !(isSecond && canUseSecond)) { isSecond = false }
            option(second, isOn: isSecond && canUseSecond) { isSecond = true }
                .disabled(!canUseSecond)
                .opacity(canUseSecond ? 1 : 0.45)
        }
        .padding(3)
        .glassCapsule()
    }

    private func option(_ title: LocalizedStringKey, isOn: Bool, action: @escaping () -> Void) -> some View {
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
}

// MARK: - Вид и текст

private struct LookSettings: View {
    @AppStorage("appColorScheme")     private var scheme = "system"
    @AppStorage("editorFontSize")     private var fontSize: Double = 17
    @AppStorage("editorPadding")      private var padding: Double = 30
    @AppStorage("editorNarrowColumn") private var narrowColumn = true
    @ObservedObject private var languageManager = LanguageManager.shared

    private let schemes: [(id: String, icon: String, title: LocalizedStringKey)] = [
        ("system", "circle.lefthalf.filled", "Системная"),
        ("light",  "sun.max",                "Светлая"),
        ("dark",   "moon",                   "Тёмная"),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                HStack(spacing: Theme.Spacing.xs + 2) {
                    ForEach(schemes, id: \.id) { item in schemeButton(item.id, icon: item.icon, title: item.title) }
                }

                VStack(spacing: 0) {
                    SettingsRow(title: "Язык интерфейса", isFirst: true) { languageMenu }
                    SettingsRow(title: "Размер шрифта") {
                        slider($fontSize, in: 11 ... 28, step: 1, label: "Размер шрифта", unit: "pt")
                    }
                    SettingsRow(title: "Узкая колонка текста") {
                        Toggle("Узкая колонка текста", isOn: $narrowColumn)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .tint(Theme.Palette.accent)
                    }
                    SettingsRow(title: "Отступ текста") {
                        slider($padding, in: 0 ... 60, step: 5, label: "Отступ текста", unit: "px")
                    }
                }
                .settingsBox()

                Text("Так текст будет выглядеть в редакторе")
                    .font(.callout)
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .padding(.top, Theme.Spacing.xxs)
                sample
            }
            .padding(.horizontal, Theme.Spacing.l)
            .padding(.bottom, Theme.Spacing.l)
        }
    }

    private func schemeButton(_ id: String, icon: String, title: LocalizedStringKey) -> some View {
        let isOn = scheme == id
        return Button { scheme = id } label: {
            HStack(spacing: Theme.Spacing.xs) {
                Image(systemName: icon).font(.system(size: 14, weight: .medium))
                Text(title).font(.body.weight(isOn ? .semibold : .regular))
            }
            .foregroundStyle(isOn ? Theme.Palette.accent : Theme.Palette.textSecondary)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                .fill(isOn ? Theme.Palette.accent.opacity(0.12) : Theme.Palette.editor))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                .strokeBorder(isOn ? Theme.Palette.accent.opacity(0.4) : Theme.Palette.border, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var languageMenu: some View {
        Menu {
            ForEach(languageManager.availableLanguages, id: \.id) { language in
                Button { languageManager.setLanguage(language.id) } label: {
                    if languageManager.currentLanguage == language.id {
                        Label(language.label, systemImage: "checkmark")
                    } else {
                        Text(verbatim: language.label)
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(verbatim: languageManager.availableLanguages.first { $0.id == languageManager.currentLanguage }?.label ?? "Русский")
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
    }

    /// Округляем сами: со `step` системный ползунок рисует под собой деления.
    private func slider(_ value: Binding<Double>, in range: ClosedRange<Double>, step: Double,
                        label: LocalizedStringKey, unit: String) -> some View {
        HStack(spacing: Theme.Spacing.s) {
            Slider(value: Binding(get: { value.wrappedValue },
                                  set: { new in
                                      let rounded = (new / step).rounded() * step
                                      if rounded != value.wrappedValue { value.wrappedValue = rounded }
                                  }), in: range) { Text(label) }
                .labelsHidden()
                .controlSize(.small)
                .tint(Theme.Palette.accent)
                .frame(width: 170)
            Text(verbatim: "\(Int(value.wrappedValue)) \(unit)")
                .font(.callout.monospacedDigit())
                .foregroundStyle(Theme.Palette.textSecondary)
                .frame(width: 42, alignment: .trailing)
        }
    }

    /// Уменьшенный кусок редактора: ширина колонки, отступ и размер букв в тех же пропорциях.
    private var sample: some View {
        GeometryReader { geo in
            let scale = 0.72
            Text("Туман поднялся к утру. Над водой проступили четыре опоры старого моста, и город стал слышен раньше, чем виден: хлопнула дверь, загремело ведро, кто-то окликнул лодочника по имени.\n\nНикто не ответил. Лодка стояла у причала пустая, и вёсла в ней были сухими.")
                .font(.custom("Georgia", fixedSize: fontSize))
                .lineSpacing(fontSize * 0.3)
                .foregroundStyle(Theme.Palette.textPrimary)
                .frame(maxWidth: narrowColumn ? RichTextEditor.comfortableWidth(fontSize: fontSize) : .infinity, alignment: .leading)
                .padding(.horizontal, padding)
                .padding(.top, 22)
                .frame(width: geo.size.width / scale, height: geo.size.height / scale, alignment: .top)
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .frame(height: 170)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
        .settingsBox()
        .accessibilityHidden(true)
    }
}

// MARK: - Проекты

private struct ProjectSettings: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \WritingProject.createdAt, order: .reverse) private var projects: [WritingProject]

    @State private var deleting: WritingProject? = nil
    @State private var renaming: WritingProject? = nil
    @State private var newTitle = ""

    var body: some View {
        Group {
            if projects.isEmpty {
                EmptyStateView(icon: "folder", title: "Проектов нет")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(projects) { project in
                            if project.id != projects.first?.id {
                                Rectangle().fill(Theme.Palette.border).frame(height: 1).padding(.leading, Theme.Spacing.xxl)
                            }
                            row(project)
                        }
                    }
                    .settingsBox()
                    .padding(.horizontal, Theme.Spacing.l)
                    .padding(.bottom, Theme.Spacing.l)
                }
            }
        }
        .alert("Переименовать проект", isPresented: isPresented($renaming)) {
            TextField("Название", text: $newTitle)
            Button("Сохранить", action: rename)
            Button("Отмена", role: .cancel) {}
        }
        .alert("Удалить проект?", isPresented: isPresented($deleting)) {
            Button("Удалить", role: .destructive) {
                guard let project = deleting else { return }
                ChapterSnapshot.deleteAll(of: project, in: modelContext)
                modelContext.delete(project)
                try? modelContext.save()
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("«\(deleting?.title ?? "")» и все его данные будут удалены без возможности восстановления.")
        }
    }

    private func isPresented(_ project: Binding<WritingProject?>) -> Binding<Bool> {
        Binding(get: { project.wrappedValue != nil }, set: { if !$0 { project.wrappedValue = nil } })
    }

    private func rename() {
        let title = newTitle.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return }
        renaming?.title = title
        try? modelContext.save()
    }

    private func row(_ project: WritingProject) -> some View {
        HStack(spacing: Theme.Spacing.s) {
            Image(systemName: project.type.icon)
                .foregroundStyle(Theme.Palette.textSecondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                (project.title.isEmpty ? Text("Без названия") : Text(verbatim: project.title))
                    .font(.body)
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .lineLimit(1)
                Group {
                    if project.type == .screenplay {
                        Text("\((project.scenes ?? []).count) сцен")
                    } else {
                        Text("\((project.chapters ?? []).count) глав")
                    }
                }
                .font(.caption)
                .foregroundStyle(Theme.Palette.textSecondary)
            }
            Spacer(minLength: 0)
            Menu { actions(project) } label: {
                GlassToolbarIcon("ellipsis", size: 28, iconSize: 13, foreground: Theme.Palette.textSecondary, glass: false)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Действия с проектом")
            .accessibilityLabel(Text("Действия с проектом"))
        }
        .padding(.horizontal, Theme.Spacing.s)
        .padding(.vertical, Theme.Spacing.xs + 2)
        .contentShape(Rectangle())
        .contextMenu { actions(project) }
    }

    @ViewBuilder
    private func actions(_ project: WritingProject) -> some View {
        Button {
            newTitle = project.title
            renaming = project
        } label: { Label("Переименовать", systemImage: "pencil") }

        Menu {
            Button { ExportService.exportAsDOCX(project) } label: { Label("DOCX", systemImage: "doc.richtext") }
            Button { ExportService.exportAsTXT(project) } label: { Label("TXT", systemImage: "doc.plaintext") }
            Button { ExportService.exportAsImpulse(project) } label: { Label("ZIP", systemImage: "archivebox") }
            if project.type == .screenplay {
                Button { ExportService.exportAsFountain(project) } label: { Label("Fountain", systemImage: "text.alignleft") }
            }
        } label: { Label("Экспортировать", systemImage: "arrow.up.forward.square") }

        Divider()
        Button(role: .destructive) { deleting = project } label: { Label("Удалить проект", systemImage: "trash") }
    }
}

private extension ChapterSnapshot {
    /// Удаляет снимки всех глав книги. Снимок связан с главой только через её id, поэтому
    /// вместе с книгой он сам не удаляется. Вызывать до удаления книги.
    static func deleteAll(of project: WritingProject, in context: ModelContext) {
        let chapterIDs = (project.chapters ?? []).map(\.id)
        let snapshots = FetchDescriptor<ChapterSnapshot>(
            predicate: #Predicate { chapterIDs.contains($0.chapterID) }
        )
        for snapshot in (try? context.fetch(snapshots)) ?? [] { context.delete(snapshot) }
    }
}

// MARK: - Кэш поиска

private struct CacheSettings: View {
    @ObservedObject private var service = EmbeddingService.shared
    @Environment(\.locale) private var locale
    @State private var size: Int? = nil
    @State private var isClearing = false

    private var isDisabled: Bool { isClearing || (size ?? 0) == 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            Text("Помогает быстро искать по смыслу и находить похожие места. Тексты книг при очистке не удаляются: кэш создастся заново, когда понадобится.")
                .font(.callout)
                .foregroundStyle(Theme.Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            SettingsRow(title: "Занимает на диске", isFirst: true) {
                Group {
                    if let size {
                        size == 0 ? Text("Пусто")
                                  : Text(verbatim: Int64(size).formatted(.byteCount(style: .file).locale(locale))).monospacedDigit()
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                .foregroundStyle(Theme.Palette.textSecondary)

                Button("Очистить кэш") {
                    isClearing = true
                    Task {
                        await service.clearCache()
                        size = await service.cacheSize()
                        isClearing = false
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.Palette.accent)
                .opacity(isDisabled ? 0.4 : 1)
                .disabled(isDisabled)
                .padding(.leading, Theme.Spacing.s)
            }
            .settingsBox()
        }
        .padding(.horizontal, Theme.Spacing.l)
        .task(id: service.isReady) { size = await service.cacheSize() }
    }
}

// MARK: - Команда «Настройки…» (⌘,)

private struct SettingsShownKey: FocusedValueKey {
    typealias Value = Binding<Bool>
}

extension FocusedValues {
    var settingsShown: Binding<Bool>? {
        get { self[SettingsShownKey.self] }
        set { self[SettingsShownKey.self] = newValue }
    }
}

struct SettingsCommands: Commands {
    @FocusedValue(\.settingsShown) private var settingsShown

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Настройки…") { settingsShown?.wrappedValue = true }
                .keyboardShortcut(",", modifiers: .command)
                .disabled(settingsShown == nil)
        }
    }
}
