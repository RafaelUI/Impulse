import AppKit

// MARK: - Размеры текста главы
//
// Размер основного текста выбирается в настройках, а в RTF главы лежит тот, что был при
// последней правке. Поэтому заголовок узнаётся не по пунктам, а по отношению к основному тексту.

enum TextScale {
    /// При основном тексте 17 pt это 22 и 19 pt.
    static let heading: CGFloat = 22.0 / 17.0
    static let subheading: CGFloat = 19.0 / 17.0

    enum Level { case body, subheading, heading }

    /// Заголовки всегда жирные: обычный текст другого размера — это не заголовок, а случайность.
    static func level(of font: NSFont, body: CGFloat) -> Level {
        guard font.fontDescriptor.symbolicTraits.contains(.bold), body > 0 else { return .body }
        let ratio = font.pointSize / body
        return ratio >= 1.2 ? .heading : ratio >= 1.05 ? .subheading : .body
    }

    static func size(_ level: Level, body: CGFloat) -> CGFloat {
        switch level {
        case .body:       return body
        case .subheading: return (body * subheading).rounded()
        case .heading:    return (body * heading).rounded()
        }
    }

    /// Размер основного текста, с которым глава была сохранена.
    /// - Parameter current: размер из настроек — на случай, когда по тексту судить нельзя.
    static func bodySize(in text: NSAttributedString, current: CGFloat) -> CGFloat {
        var regular: [CGFloat: Int] = [:]
        var bold: [CGFloat: Int] = [:]
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let font = value as? NSFont,
                  !(text.string as NSString).substring(with: range)
                    .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            if font.fontDescriptor.symbolicTraits.contains(.bold) {
                bold[font.pointSize, default: 0] += range.length
            } else {
                regular[font.pointSize, default: 0] += range.length
            }
        }
        if let size = regular.max(by: { $0.value < $1.value })?.key { return size }
        // Весь текст жирный. Одни заголовки без текста — частый случай: глава только начата.
        guard let smallest = bold.keys.min() else { return current }
        for level in [Level.heading, .subheading] where abs(smallest - size(level, body: current)) < 0.6 {
            return current
        }
        return smallest
    }
}
