import SwiftUI

// MARK: - Абзац сравнения

extension TextComparison.Mark {
    /// Первый текст — голубой, второй — золотой.
    var color: Color {
        switch self {
        case .same:    return .clear
        case .removed: return Color(red: 0.33, green: 0.58, blue: 0.90).opacity(0.32)
        case .added:   return Theme.Palette.accent.opacity(0.32)
        }
    }
}

struct ComparisonParagraph: View {
    let pieces: [TextComparison.Piece]
    var fontSize: Double = 15
    /// Зачёркивать слова первого текста: нужно, когда оба текста сложены в один.
    var strikesRemoved = false
    /// Приглушить: отличий в абзаце нет.
    var isQuiet = false

    var body: some View {
        var text = AttributedString()
        for piece in pieces {
            var part = AttributedString(piece.text)
            if piece.mark != .same { part.backgroundColor = piece.mark.color }
            if piece.mark == .removed, strikesRemoved { part.strikethroughStyle = .single }
            text += part
        }
        return Text(text)
            .font(.system(size: fontSize, design: .serif))
            .lineSpacing(4)
            .foregroundStyle(Theme.Palette.textPrimary.opacity(isQuiet ? 0.6 : 1))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Перезагрузка редактора
//
// Редактор читает текст один раз, при создании, а дальше сам пишет в модель. Когда текст главы
// заменили не из редактора (вернули старую версию), открытый редактор нужно создать заново:
// иначе он покажет прежний текст и запишет его поверх нового.

@Observable
final class EditorReloads {
    static let shared = EditorReloads()

    struct Key: Hashable {
        let id: UUID
        let count: Int
    }

    private var counts: [UUID: Int] = [:]

    /// Для `.id(...)` редактора.
    func key(_ id: UUID) -> Key { Key(id: id, count: counts[id] ?? 0) }

    func reload(_ id: UUID) { counts[id, default: 0] += 1 }
}
