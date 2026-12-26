import SwiftUI
import AppKit

// MARK: - Горячие клавиши
//
// Отдельное окно: его можно держать рядом и работать дальше. Открывается из меню «Справка»,
// по ⌘/ и из справки на стартовом экране. Поменяли клавишу в коде — поправьте и здесь.

private struct ShortcutGroup: Identifiable {
    struct Item: Identifiable {
        /// Варианты через «или»: каждый — клавиши, которые нажимают вместе.
        let keys: [[String]]
        let title: LocalizedStringKey
        let id = UUID()

        init(_ title: LocalizedStringKey, _ keys: [String]...) {
            self.title = title
            self.keys = keys
        }
    }

    let title: LocalizedStringKey
    let items: [Item]
    let id = UUID()

    static let left: [ShortcutGroup] = [
        ShortcutGroup(title: "Текст", items: [
            Item("Заголовок", ["⇧", "⌘", "1"]),
            Item("Подзаголовок", ["⇧", "⌘", "2"]),
            Item("Курсив", ["⌘", "Y"]),
            Item("Подчёркнутый", ["⌘", "U"]),
            Item("Цитата", ["⇧", "⌘", "'"]),
            Item("Контрольный список", ["⇧", "⌘", "L"]),
            Item("Окно фокуса", ["⇧", "⌘", "F"]),
            Item("Отменить", ["⌘", "Z"]),
            Item("Повторить", ["⇧", "⌘", "Z"]),
        ]),
        ShortcutGroup(title: "Приложение", items: [
            Item("Создать проект", ["⌘", "N"]),
            Item("Импортировать книгу", ["⇧", "⌘", "I"]),
            Item("Настройки", ["⌘", ","]),
            Item("Горячие клавиши", ["⌘", "/"]),
        ]),
    ]

    static let right: [ShortcutGroup] = [
        ShortcutGroup(title: "Сценарий", items: [
            Item("Панель «О сцене»", ["⌘", "I"]),
            Item("Правки в сравнении", ["⌥", "⌘", "↑"], ["⌥", "⌘", "↓"]),
        ]),
        ShortcutGroup(title: "Таймлайн", items: [
            Item("Сдвинуть событие", ["←"], ["→"]),
            Item("Удалить событие", ["⌫"]),
            Item("Снять выделение", ["esc"]),
        ]),
        ShortcutGroup(title: "Поиск", items: [
            Item("Ходить по результатам", ["↑"], ["↓"]),
            Item("Открыть", ["↩"]),
        ]),
    ]
}

private struct ShortcutsView: View {
    @ObservedObject private var languageManager = LanguageManager.shared
    @AppStorage("appColorScheme") private var colorSchemeRaw = "system"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                Text("Горячие клавиши")
                    .font(.system(.title2, design: .serif, weight: .semibold))
                    .foregroundStyle(Theme.Palette.textPrimary)
                HStack(alignment: .top, spacing: Theme.Spacing.l) {
                    column(ShortcutGroup.left)
                    column(ShortcutGroup.right)
                }
            }
            .padding(Theme.Spacing.l)
        }
        .frame(minWidth: 640, minHeight: 360)
        .background(Theme.Palette.background.ignoresSafeArea())
        .preferredColorScheme(colorSchemeRaw == "light" ? .light : colorSchemeRaw == "dark" ? .dark : nil)
        .environment(\.locale, languageManager.currentLocale)
    }

    private func column(_ groups: [ShortcutGroup]) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            ForEach(groups) { group in
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text(group.title)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(Theme.Palette.textSecondary)
                    VStack(spacing: 0) {
                        ForEach(group.items) { item in
                            if item.id != group.items.first?.id {
                                Rectangle().fill(Theme.Palette.border).frame(height: 1).padding(.leading, Theme.Spacing.s)
                            }
                            row(item)
                        }
                    }
                    .settingsBox()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func row(_ item: ShortcutGroup.Item) -> some View {
        HStack(spacing: Theme.Spacing.xs) {
            Text(item.title)
                .font(.body)
                .foregroundStyle(Theme.Palette.textPrimary)
                .lineLimit(1)
            Spacer(minLength: Theme.Spacing.xs)
            ForEach(Array(item.keys.enumerated()), id: \.offset) { _, keys in
                HStack(spacing: 3) {
                    ForEach(keys, id: \.self) { key in
                        Text(verbatim: key)
                            .font(.callout.weight(.medium))
                            .foregroundStyle(Theme.Palette.accent)
                            .padding(.horizontal, 5)
                            .frame(minWidth: 24, minHeight: 24)
                            .background(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                                .fill(Theme.Palette.accent.opacity(0.12)))
                    }
                }
            }
        }
        .padding(.horizontal, Theme.Spacing.s)
        .frame(height: 38)
    }
}

// MARK: - Окно

@MainActor
enum ShortcutsWindow {
    private static var window: NSWindow?

    static func show() {
        if let window {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
            return
        }
        let new = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 740, height: 660),
                           styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                           backing: .buffered, defer: false)
        new.title = AppText.string("Горячие клавиши", LanguageManager.shared.currentLocale)
        new.titleVisibility = .hidden
        new.titlebarAppearsTransparent = true
        new.isReleasedWhenClosed = false
        new.contentView = NSHostingView(rootView: ShortcutsView())
        new.center()
        // Окно одно и переиспользуется: закрытое просто спрятано
        window = new
        new.makeKeyAndOrderFront(nil)
    }
}
