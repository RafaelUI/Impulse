import SwiftUI

// MARK: - Дизайн-токены Impulse
//
// Единый источник цветов, отступов и радиусов. Новые и переработанные экраны
// берут значения только отсюда, без «магических» чисел в коде вью.
// Имена цветов в ассетах пока старые (PrimaryAccent = фон и т.д.) —
// здесь они получают смысловые имена.

enum Theme {

    enum Palette {
        /// Фон окна.
        static let background    = Color("PrimaryAccent")
        /// Приподнятые поверхности: карточки, панели, сайдбар.
        static let surface       = Color("Sidebar")
        /// Фон текстового редактора.
        static let editor        = Color("Editor")
        static let border        = Color("Border")
        static let textPrimary   = Color("PrimaryText")
        static let textSecondary = Color("SecondaryText")
        /// Золотой акцент — только для главного действия и выделения.
        static let accent        = Color("AccentColor")
    }

    /// Шкала отступов, шаг 4.
    enum Spacing {
        static let xxs: CGFloat = 4
        static let xs:  CGFloat = 8
        static let s:   CGFloat = 12
        static let m:   CGFloat = 16
        static let l:   CGFloat = 24
        static let xl:  CGFloat = 32
        static let xxl: CGFloat = 48
    }

    enum Radius {
        static let small:  CGFloat = 6
        static let medium: CGFloat = 10
        static let large:  CGFloat = 14
    }
}
