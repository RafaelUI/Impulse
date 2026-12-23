import SwiftUI

// MARK: - Liquid Glass — общий стиль кнопок и тулбара
//
// Перенесено из Axon (GlassIconButton / PressButtonStyle). Вместо системного авто-стекла,
// которое на тёмном фоне выглядит плоским серым, используем прозрачное тонированное
// стекло: тинт фона приложения с пониженной непрозрачностью, чтобы стекло преломляло
// контент под собой и давало блики.
//
// Чтобы сделать стекло плотнее или прозрачнее — меняйте только glassTintOpacity.

private let glassTintOpacity: Double = 1.0

extension Glass {
    /// Нейтральное тонированное стекло в цвет фона приложения.
    static var impulse: Glass {
        .regular.tint(Color("PrimaryAccent").opacity(glassTintOpacity))
    }

    /// Стекло, тонированное полным цветом фона (как в Axon):
    /// на ровном тёмном фоне выглядит чистым, без серой «мути», видны только блики.
    static var impulseBackground: Glass {
        .regular.tint(Color("PrimaryAccent"))
    }

    /// Акцентное стекло (золотой оттенок) — для главных действий.
    static var impulseAccent: Glass {
        .regular.tint(Color("AccentColor").opacity(0.22))
    }
}

// MARK: - Press animation

/// Пружинное нажатие, как в Axon.
struct PressButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.92

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1.0)
            .animation(
                configuration.isPressed
                    ? .spring(duration: 0.15, bounce: 0.0)
                    : .spring(duration: 0.45, bounce: 0.30),
                value: configuration.isPressed
            )
    }
}

// MARK: - Круглая стеклянная иконка (для тулбара и кнопок-иконок)

/// Только внешний вид. Кладётся в label любой Button вместе с
/// `.buttonStyle(PressButtonStyle())`.
struct GlassToolbarIcon: View {
    let systemName: String
    var isActive: Bool = false
    var size: CGFloat = 40
    var iconSize: CGFloat = 16
    var foreground: Color? = nil
    /// false — иконка без собственного стекла (внутри GlassToolbarGroup стекло общее).
    var glass: Bool = true

    init(_ systemName: String, isActive: Bool = false, size: CGFloat = 40, iconSize: CGFloat = 16,
         foreground: Color? = nil, glass: Bool = true) {
        self.systemName = systemName
        self.isActive = isActive
        self.size = size
        self.iconSize = iconSize
        self.foreground = foreground
        self.glass = glass
    }

    var body: some View {
        Image(systemName: systemName)
            .symbolVariant(isActive ? .fill : .none)
            .font(.system(size: iconSize, weight: .semibold))
            .foregroundStyle(isActive ? Color("AccentColor") : (foreground ?? Color("PrimaryText")))
            .frame(width: size, height: size)
            .background {
                // Активное состояние внутри группы подсвечиваем золотым кружком
                if !glass && isActive {
                    Circle().fill(Color("AccentColor").opacity(0.18))
                }
            }
            .contentShape(Circle())
            .modifier(OptionalGlassCircle(enabled: glass))
    }
}

private struct OptionalGlassCircle: ViewModifier {
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled { content.glassEffect(.impulse, in: .circle) } else { content }
    }
}

/// Готовая кнопка: стеклянный круг с иконкой.
struct GlassIconButton: View {
    let icon: String
    var isActive: Bool = false
    var size: CGFloat = 40
    var iconSize: CGFloat = 16
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            GlassToolbarIcon(icon, isActive: isActive, size: size, iconSize: iconSize)
        }
        .buttonStyle(PressButtonStyle())
    }
}

// MARK: - Стеклянная капсула (кнопки на экране приветствия и т.п.)

/// Стиль для Button: паддинги и цвет текста задаёт сам label.
struct GlassCapsuleButtonStyle: ButtonStyle {
    var glass: Glass = .impulse

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .glassEffect(glass.interactive(), in: .capsule)
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(
                configuration.isPressed
                    ? .spring(duration: 0.15, bounce: 0.0)
                    : .spring(duration: 0.45, bounce: 0.30),
                value: configuration.isPressed
            )
    }
}

extension View {
    /// Стеклянная капсула вокруг произвольного контента (группа вкладок, поиск, чип).
    func glassCapsule(_ glass: Glass = .impulse) -> some View {
        self.glassEffect(glass, in: .capsule)
    }
}


// MARK: - Группа кнопок в одном ToolbarItem

/// Несколько кнопок в ОДНОЙ стеклянной капсуле (как системная группа тулбара, но с нашим
/// прозрачным стеклом). Кладётся внутрь одного ToolbarItem вместе с
/// `.sharedBackgroundVisibility(.hidden)`. Иконки внутри: `GlassToolbarIcon(..., size: 36, glass: false)`.
struct GlassToolbarGroup<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 2) { content }
            .padding(2)
            .glassEffect(.impulse, in: .capsule)
    }
}

extension View {
    /// Место под `count` кнопок по 36 pt, даже если сейчас их меньше.
    /// Группа — один элемент NSToolbar, и AppKit меняет его ширину рывком, не дожидаясь анимации
    /// SwiftUI: кнопки съезжались друг на друга. При постоянной ширине капсула плавно
    /// сжимается внутри, а свободное место справа просто пустое.
    func toolbarSlots(_ count: Int) -> some View {
        frame(width: CGFloat(count) * 36 + CGFloat(count - 1) * 2 + 4, alignment: .leading)
    }
}

// MARK: - Разделитель под тулбаром

/// Тонкая линия между прозрачным тулбаром и контентом ниже — без неё они сливаются.
struct ToolbarDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color("Border"))
            .frame(height: 1)
    }
}

extension View {
    /// Ставит линию сразу под тулбаром (на нижней границе верхней safe area).
    func toolbarDivider() -> some View {
        safeAreaInset(edge: .top, spacing: 0) { ToolbarDivider() }
    }
}
