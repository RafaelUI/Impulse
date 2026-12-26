import SwiftUI

// MARK: - Общие части окон «Новый проект» и «Импорт книги»

/// Заголовок с засечками, крестик и, если нужно, «Назад».
struct SheetHeader: View {
    let title: LocalizedStringKey
    var back: (() -> Void)? = nil
    let close: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            if let back { iconButton("chevron.left", help: "Назад", action: back) }
            Text(title)
                .font(.system(.title2, design: .serif, weight: .semibold))
                .foregroundStyle(Theme.Palette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            iconButton("xmark", help: "Закрыть", action: close)
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.top, Theme.Spacing.l - 4)
        .padding(.bottom, Theme.Spacing.m)
    }

    private func iconButton(_ icon: String, help: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.Palette.textSecondary)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Theme.Palette.textSecondary.opacity(0.12)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(Text(help))
    }
}

/// Название проекта: крупное поле с засечками, как в карточках.
struct ProjectTitleField: View {
    @Binding var title: String
    var focus: FocusState<Bool>.Binding

    var body: some View {
        TextField("Название проекта", text: $title)
            .textFieldStyle(.plain)
            .font(.system(.title2, design: .serif, weight: .medium))
            .foregroundStyle(Theme.Palette.textPrimary)
            .focused(focus)
            .padding(.horizontal, Theme.Spacing.m)
            .frame(height: 52)
            .background(Theme.Palette.editor,
                        in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                    .strokeBorder(focus.wrappedValue ? Theme.Palette.accent.opacity(0.5) : Theme.Palette.border,
                                  lineWidth: 1)
            )
    }
}

/// Главная кнопка внизу окна. Срабатывает и по Enter.
struct SheetMainButton: View {
    let title: LocalizedStringKey
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.body.weight(.medium))
                .foregroundStyle(isEnabled ? Theme.Palette.accent : Theme.Palette.textSecondary.opacity(0.6))
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .contentShape(Capsule())
        }
        .buttonStyle(GlassCapsuleButtonStyle(glass: .impulseBackground))
        .keyboardShortcut(.defaultAction)
    }
}
