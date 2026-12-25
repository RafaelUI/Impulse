import Foundation

// MARK: - Сравнение двух текстов
//
//  1. Абзацы ставятся друг напротив друга: одинаковые и похожие — в пару, остальные отдельно.
//  2. Внутри похожих абзацев ищутся отличия по словам.
//  3. Если общего почти нет, отличия не выделяются: подсветка всего текста ни о чём не говорит.

nonisolated struct TextComparison: Sendable {

    enum Mark: Sendable { case same, removed, added }

    struct Piece: Sendable, Equatable {
        var text: String
        var mark: Mark
    }

    /// Абзац слева и абзац напротив него.
    struct Row: Identifiable, Sendable {
        let id: Int
        let left: [Piece]
        let right: [Piece]
        /// Оба текста вместе, по абзацам.
        let merged: [[Piece]]
        /// Номер правки с нуля. nil — отличий нет. Соседние изменённые абзацы — одна правка.
        var edit: Int?
    }

    enum Verdict: Sendable { case edits, equal, unrelated, emptyLeft, emptyRight, empty }

    let rows: [Row]
    let edits: Int
    let verdict: Verdict

    init(_ a: String, _ b: String) {
        let left = Self.paragraphs(a), right = Self.paragraphs(b)

        func plain(_ verdict: Verdict) -> (rows: [Row], verdict: Verdict) {
            let l = left.map(\.text).joined(separator: "\n"), r = right.map(\.text).joined(separator: "\n")
            let row = Row(id: 0, left: [Piece(text: l, mark: .same)], right: [Piece(text: r, mark: .same)],
                          merged: [[Piece(text: l.isEmpty ? r : l, mark: .same)]], edit: nil)
            return ([row], verdict)
        }

        if left.isEmpty || right.isEmpty {
            (rows, verdict) = plain(left.isEmpty ? (right.isEmpty ? .empty : .emptyLeft) : .emptyRight)
            edits = 0
            return
        }

        var rows: [Row] = []
        var same = 0
        var edits = 0
        var pendingLeft: [Paragraph] = [], pendingRight: [Paragraph] = []

        func add(_ l: [Piece], _ r: [Piece], _ merged: [[Piece]], isChanged: Bool) {
            var edit: Int? = nil
            if isChanged {
                if rows.last?.edit == nil { edits += 1 }
                edit = edits - 1
            }
            rows.append(Row(id: rows.count, left: l, right: r, merged: merged, edit: edit))
        }
        /// Абзацы без пары: удалённые и добавленные рядом стоят друг напротив друга.
        func flush() {
            for i in 0 ..< max(pendingLeft.count, pendingRight.count) {
                let l = pendingLeft.indices.contains(i) ? [Piece(text: pendingLeft[i].text, mark: .removed)] : []
                let r = pendingRight.indices.contains(i) ? [Piece(text: pendingRight[i].text, mark: .added)] : []
                add(l, r, [l, r].filter { !$0.isEmpty }, isChanged: true)
            }
            pendingLeft = []
            pendingRight = []
        }

        for step in Self.align(left, right) {
            switch step {
            case .left(let i):  pendingLeft.append(left[i])
            case .right(let j): pendingRight.append(right[j])
            case .pair(let i, let j):
                flush()
                let l = left[i], r = right[j]
                if l.cores == r.cores {
                    same += l.words.count
                    add([Piece(text: l.text, mark: .same)], [Piece(text: r.text, mark: .same)],
                        [[Piece(text: r.text, mark: .same)]], isChanged: false)
                } else {
                    let d = Self.words(l, r)
                    same += d.same
                    add(d.left, d.right, [d.merged], isChanged: true)
                }
            }
        }
        flush()

        let total = left.map(\.words.count).reduce(0, +) + right.map(\.words.count).reduce(0, +)
        if edits > 0, total >= 12, Double(2 * same) / Double(total) < 0.15 {
            (self.rows, verdict) = plain(.unrelated)
            self.edits = 0
        } else {
            self.rows = rows
            self.edits = edits
            verdict = edits == 0 ? .equal : .edits
        }
    }

    // MARK: Абзацы и слова

    /// Слово или знак препинания вместе с пробелами после него.
    private struct Token {
        var core: String
        var tail = ""
        var isWord: Bool
        var text: String { core + tail }
    }

    private struct Paragraph {
        let text: String
        let tokens: [Token]
        let cores: [String]
        /// Слова для оценки похожести, по порядку номеров.
        let words: [Int]
    }

    private static func paragraphs(_ text: String) -> [Paragraph] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let line = line.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { return nil }
            let tokens = tokens(line)
            return Paragraph(text: line, tokens: tokens, cores: tokens.map(\.core),
                             words: tokens.filter(\.isWord).map { $0.core.lowercased().hashValue }.sorted())
        }
    }

    private static func tokens(_ line: String) -> [Token] {
        var result: [Token] = []
        for ch in line {
            if ch.isWhitespace {
                if !result.isEmpty { result[result.count - 1].tail.append(ch) }
                continue
            }
            let continues = result.last.map { $0.isWord && $0.tail.isEmpty } ?? false
            if ch.isLetter || ch.isNumber || (continues && (ch == "'" || ch == "’")) {
                if continues { result[result.count - 1].core.append(ch) } else { result.append(Token(core: String(ch), isWord: true)) }
            } else {
                result.append(Token(core: String(ch), isWord: false))
            }
        }
        return result
    }

    // MARK: Пары абзацев

    private enum Step { case pair(Int, Int), left(Int), right(Int) }

    /// Больше этого числа сочетаний абзацев не перебираем.
    private static let limit = 400_000

    private static func align(_ a: [Paragraph], _ b: [Paragraph]) -> [Step] {
        align(a, 0 ..< a.count, b, 0 ..< b.count, usesAnchors: true)
    }

    private static func align(_ a: [Paragraph], _ ra: Range<Int>, _ b: [Paragraph], _ rb: Range<Int>,
                              usesAnchors: Bool) -> [Step] {
        var ra = ra, rb = rb
        var head: [Step] = [], tail: [Step] = []
        while let i = ra.first, let j = rb.first, a[i].cores == b[j].cores {
            head.append(.pair(i, j))
            ra = ra.dropFirst(); rb = rb.dropFirst()
        }
        while let i = ra.last, let j = rb.last, a[i].cores == b[j].cores {
            tail.append(.pair(i, j))
            ra = ra.dropLast(); rb = rb.dropLast()
        }
        tail.reverse()

        let middle: [Step]
        if ra.isEmpty || rb.isEmpty {
            middle = ra.map { .left($0) } + rb.map { .right($0) }
        } else if ra.count * rb.count <= limit {
            middle = pairs(a, ra, b, rb)
        } else if usesAnchors {
            middle = anchored(a, ra, b, rb)
        } else {
            middle = ra.map { .left($0) } + rb.map { .right($0) }
        }
        return head + middle + tail
    }

    /// Лучшие пары: длинный общий абзац важнее совпавшего имени персонажа.
    private static func pairs(_ a: [Paragraph], _ ra: Range<Int>, _ b: [Paragraph], _ rb: Range<Int>) -> [Step] {
        let m = ra.count, n = rb.count, width = n + 1
        var best = [Float](repeating: 0, count: (m + 1) * width)
        var gain = [Float](repeating: 0, count: m * n)
        for i in stride(from: m - 1, through: 0, by: -1) {
            for j in stride(from: n - 1, through: 0, by: -1) {
                let g = self.gain(a[ra.lowerBound + i], b[rb.lowerBound + j])
                gain[i * n + j] = g
                var top = max(best[(i + 1) * width + j], best[i * width + j + 1])
                if g > 0 { top = max(top, g + best[(i + 1) * width + j + 1]) }
                best[i * width + j] = top
            }
        }

        var steps: [Step] = []
        var i = 0, j = 0
        while i < m, j < n {
            let g = gain[i * n + j]
            if g > 0, best[i * width + j] == g + best[(i + 1) * width + j + 1] {
                steps.append(.pair(ra.lowerBound + i, rb.lowerBound + j)); i += 1; j += 1
            } else if best[i * width + j] == best[(i + 1) * width + j] {
                steps.append(.left(ra.lowerBound + i)); i += 1
            } else {
                steps.append(.right(rb.lowerBound + j)); j += 1
            }
        }
        while i < m { steps.append(.left(ra.lowerBound + i)); i += 1 }
        while j < n { steps.append(.right(rb.lowerBound + j)); j += 1 }
        return steps
    }

    private static func gain(_ a: Paragraph, _ b: Paragraph) -> Float {
        let count = a.words.count + b.words.count
        if a.cores == b.cores { return Float(max(count, 1)) + 0.5 }
        guard count > 0 else { return 0 }
        var i = 0, j = 0, common = 0
        while i < a.words.count, j < b.words.count {
            if a.words[i] == b.words[j] { common += 1; i += 1; j += 1 }
            else if a.words[i] < b.words[j] { i += 1 } else { j += 1 }
        }
        let share = Float(2 * common) / Float(count)
        return share >= 0.4 ? share * Float(count) : 0
    }

    /// Очень длинные тексты сначала делим одинаковыми абзацами.
    private static func anchored(_ a: [Paragraph], _ ra: Range<Int>, _ b: [Paragraph], _ rb: Range<Int>) -> [Step] {
        var removed: Set<Int> = [], inserted: Set<Int> = []
        for change in b[rb].map(\.cores).difference(from: a[ra].map(\.cores)) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        var steps: [Step] = []
        var i = 0, j = 0
        while i < ra.count || j < rb.count {
            let fromI = i, fromJ = j
            while removed.contains(i) { i += 1 }
            while inserted.contains(j) { j += 1 }
            steps += align(a, ra.lowerBound + fromI ..< ra.lowerBound + i,
                           b, rb.lowerBound + fromJ ..< rb.lowerBound + j, usesAnchors: false)
            guard i < ra.count, j < rb.count else { break }
            steps.append(.pair(ra.lowerBound + i, rb.lowerBound + j))
            i += 1
            j += 1
        }
        return steps
    }

    // MARK: Отличия внутри абзаца

    private struct Run {
        var isSame: Bool
        var left: [Token] = []
        var right: [Token] = []
    }

    private static func words(_ a: Paragraph, _ b: Paragraph) -> (left: [Piece], right: [Piece], merged: [Piece], same: Int) {
        var removed: Set<Int> = [], inserted: Set<Int> = []
        for change in b.cores.difference(from: a.cores) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }

        var runs: [Run] = []
        func append(_ isSame: Bool, _ l: Token?, _ r: Token?) {
            if runs.last?.isSame != isSame { runs.append(Run(isSame: isSame)) }
            if let l { runs[runs.count - 1].left.append(l) }
            if let r { runs[runs.count - 1].right.append(r) }
        }
        var i = 0, j = 0
        while i < a.tokens.count || j < b.tokens.count {
            if removed.contains(i) { append(false, a.tokens[i], nil); i += 1 }
            else if inserted.contains(j) { append(false, nil, b.tokens[j]); j += 1 }
            else { append(true, a.tokens[i], b.tokens[j]); i += 1; j += 1 }
        }

        // Запятая или «и» между двумя заменами — часть одной замены, иначе подсветка рябит
        var joined: [Run] = []
        for (n, run) in runs.enumerated() {
            let letters = run.left.filter(\.isWord).map(\.core.count).reduce(0, +)
            let isInside = n > 0 && n < runs.count - 1
            let run = run.isSame && isInside && letters <= 2 ? Run(isSame: false, left: run.left, right: run.right) : run
            if !run.isSame, joined.last?.isSame == false {
                joined[joined.count - 1].left += run.left
                joined[joined.count - 1].right += run.right
            } else {
                joined.append(run)
            }
        }

        var left: [Piece] = [], right: [Piece] = [], merged: [Piece] = []
        /// Пробел после последнего слова не подсвечиваем.
        func add(_ tokens: [Token], _ mark: Mark, to pieces: inout [Piece]) {
            guard var last = tokens.last else { return }
            let text = tokens.map(\.text).joined()
            guard mark != .same, !last.tail.isEmpty else { put(text, mark, &pieces); return }
            let tail = last.tail
            last.tail = ""
            put(tokens.dropLast().map(\.text).joined() + last.text, mark, &pieces)
            put(tail, .same, &pieces)
        }
        func put(_ text: String, _ mark: Mark, _ pieces: inout [Piece]) {
            if pieces.last?.mark == mark { pieces[pieces.count - 1].text += text } else { pieces.append(Piece(text: text, mark: mark)) }
        }
        var same = 0
        for run in joined {
            if run.isSame {
                same += run.left.filter(\.isWord).count
                add(run.left, .same, to: &left)
                add(run.right, .same, to: &right)
                add(run.right, .same, to: &merged)
            } else {
                add(run.left, .removed, to: &left)
                add(run.right, .added, to: &right)
                add(run.left, .removed, to: &merged)
                // Замена в самом конце абзаца: между старым и новым нужен пробел
                if !run.left.isEmpty, !run.right.isEmpty, merged.last?.mark == .removed { put(" ", .same, &merged) }
                add(run.right, .added, to: &merged)
            }
        }
        return (left, right, merged, same)
    }
}
