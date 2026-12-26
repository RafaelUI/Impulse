import Foundation
import NaturalLanguage
import Accelerate

// MARK: - Отрывки книги
//
// Для сравнения «отрывок с отрывком» нужны куски короче, чем для поиска (480 токенов):
// на длинных смысл усредняется. На романе из 31 главы самые точные совпадения дали
// куски примерно по 60 слов.

nonisolated struct BookPassage: Identifiable, Sendable {
    /// Порядковый номер отрывка в книге.
    let id: Int
    let chapterID: UUID
    let chapterTitle: String
    /// Место в тексте главы — чтобы открыть его в редакторе.
    let range: NSRange
    let text: String
    let vector: [Float]
}

nonisolated struct SimilarPair: Identifiable, Sendable {
    let first: BookPassage
    let second: BookPassage
    let score: Float
    var id: String { "\(first.id)-\(second.id)" }
}

nonisolated enum PassageSplitter {
    static let targetWords = 60
    /// Абзац закончился — можно остановиться и раньше.
    static let paragraphWords = 40
    /// Остаток короче присоединяется к предыдущему отрывку.
    static let minWords = 20

    /// Делит текст по предложениям, не разрывая их.
    static func split(_ text: String) -> [NSRange] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        var ranges: [NSRange] = []
        var start: String.Index? = nil
        var end = text.startIndex
        var words = 0

        func flush() {
            guard let from = start else { return }
            let range = NSRange(from..<end, in: text)
            if words < minWords, let last = ranges.last {
                ranges[ranges.count - 1] = NSUnionRange(last, range)
            } else {
                ranges.append(range)
            }
            start = nil
            words = 0
        }
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { r, _ in
            let sentence = text[r]
            let count = sentence.split(whereSeparator: \.isWhitespace).count
            guard count > 0 else { return true }
            if start == nil { start = r.lowerBound }
            end = r.upperBound
            words += count
            let endsParagraph = sentence.last?.isNewline == true
            if words >= targetWords || (endsParagraph && words >= paragraphWords) { flush() }
            return true
        }
        flush()
        return ranges
    }
}

// MARK: - Сравнение векторов

nonisolated enum PassageMath {

    /// Отрывки ближе этого числа шагов — соседние, они похожи просто потому, что идут подряд.
    static let neighborGap = 3
    /// Чтобы один отрывок не занял весь список.
    private static let maxPairsPerPassage = 2
    /// Сколько ближайших отрывков показывают, насколько отрывок «типичный».
    private static let neighbours = 10

    static func dot(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count else { return 0 }
        return vDSP.dot(a, b)
    }

    /// Пары с косинусом выше порога. Порядок — не по самому косинусу: есть «типичные» отрывки,
    /// похожие понемногу на всё подряд, и они забирали бы верх списка. Поэтому из сходства пары
    /// вычитается обычное для каждого из двух отрывков сходство с его ближайшими соседями (CSLS).
    /// На романе связанных пар в первой сотне стало 46 вместо 33.
    static func similarPairs(in passages: [BookPassage], threshold: Float, limit: Int = 60) -> [SimilarPair] {
        guard let dim = passages.first?.vector.count, dim > 0,
              passages.allSatisfy({ $0.vector.count == dim }) else { return [] }
        let n = passages.count
        let matrix = passages.flatMap(\.vector)
        var transposed = [Float](repeating: 0, count: n * dim)
        vDSP_mtrans(matrix, 1, &transposed, 1, vDSP_Length(dim), vDSP_Length(n))

        // Блоками, чтобы не держать в памяти всю матрицу n × n
        let block = 256
        var scores = [Float](repeating: 0, count: block * n)
        var found: [(score: Float, a: Int, b: Int)] = []
        var usual = [Float](repeating: 0, count: n)
        for start in stride(from: 0, to: n, by: block) {
            if Task.isCancelled { return [] }
            let rows = min(block, n - start)
            matrix.withUnsafeBufferPointer { m in
                vDSP_mmul(m.baseAddress! + start * dim, 1, transposed, 1, &scores, 1,
                          vDSP_Length(rows), vDSP_Length(n), vDSP_Length(dim))
            }
            for r in 0..<rows {
                let a = start + r
                var nearest: [Float] = []       // по убыванию
                for b in 0..<n where abs(a - b) >= neighborGap {
                    let score = scores[r * n + b]
                    if b > a, score >= threshold { found.append((score, a, b)) }
                    guard nearest.count < neighbours || score > nearest[nearest.count - 1] else { continue }
                    nearest.insert(score, at: nearest.firstIndex { $0 < score } ?? nearest.count)
                    if nearest.count > neighbours { nearest.removeLast() }
                }
                usual[a] = nearest.isEmpty ? 0 : nearest.reduce(0, +) / Float(nearest.count)
            }
        }

        func special(_ f: (score: Float, a: Int, b: Int)) -> Float { 2 * f.score - usual[f.a] - usual[f.b] }
        found.sort { special($0) > special($1) }
        var used = [Int: Int]()
        var pairs: [SimilarPair] = []
        for f in found {
            guard used[f.a, default: 0] < maxPairsPerPassage,
                  used[f.b, default: 0] < maxPairsPerPassage else { continue }
            used[f.a, default: 0] += 1
            used[f.b, default: 0] += 1
            pairs.append(SimilarPair(first: passages[f.a], second: passages[f.b], score: f.score))
            if pairs.count == limit { break }
        }
        return pairs
    }
}

// MARK: - Индекс книги

struct RelatedPassage: Identifiable {
    let passage: BookPassage
    let score: Float
    var id: Int { passage.id }
}

struct RelatedContent {
    var passages: [RelatedPassage] = []
    var characters: [Character] = []
    var isEmpty: Bool { passages.isEmpty && characters.isEmpty }
}

extension EmbeddingService {

    /// Все отрывки книги с векторами. Готовые векторы берутся из памяти или с диска.
    /// - Parameter draftChapterID: глава, которую сейчас пишут. Её векторы на диск не попадают:
    ///   иначе каждая пауза в наборе добавляла бы в файл новые, тут же устаревающие записи.
    func passages(in project: WritingProject, draftChapterID: UUID? = nil,
                  onProgress: (Int, Int) -> Void = { _, _ in }) async -> [BookPassage] {
        let chapters = (project.chapters ?? [])
            .sorted { $0.orderIndex < $1.orderIndex }
            .map { (id: $0.id, title: $0.title, text: $0.text) }
        var result: [BookPassage] = []
        var texts: [String] = []
        let projectID = project.id
        for (i, chapter) in chapters.enumerated() {
            onProgress(i, chapters.count)
            let text = chapter.text
            let ranges = await Task.detached { PassageSplitter.split(text) }.value
            for range in ranges {
                let passage = (text as NSString).substring(with: range)
                texts.append(passage)
                let slot = VectorSlot(project: projectID, kind: .passage, writes: chapter.id != draftChapterID)
                guard let vector = await vector(for: passage, slot: slot)
                else {
                    if Task.isCancelled { return [] }
                    continue
                }
                result.append(BookPassage(
                    id: result.count, chapterID: chapter.id, chapterTitle: chapter.title, range: range,
                    text: passage.trimmingCharacters(in: .whitespacesAndNewlines), vector: vector))
            }
        }
        onProgress(chapters.count, chapters.count)
        await finishPass(VectorSlot(project: projectID, kind: .passage), texts: texts)
        return result
    }

    /// Похожие места книги, самые выразительные — первыми.
    func similarPlaces(in project: WritingProject,
                       onProgress: (Int, Int) -> Void) async -> [SimilarPair] {
        let all = await passages(in: project, onProgress: onProgress)
        guard !Task.isCancelled else { return [] }
        let threshold = calibration.similar
        return await Task.detached(priority: .userInitiated) {
            PassageMath.similarPairs(in: all, threshold: threshold)
        }.value
    }

    /// Что в книге связано с местом, где стоит курсор.
    func related(toTextAt cursor: Int, of chapter: Chapter) async -> RelatedContent {
        guard let project = chapter.project,
              let place = Self.context(in: chapter.text, around: cursor) else { return RelatedContent() }
        guard let query = await vector(for: (chapter.text as NSString).substring(with: place), slot: nil)
        else { return RelatedContent() }

        var content = RelatedContent()
        let all = await passages(in: project, draftChapterID: chapter.id)
        guard !Task.isCancelled else { return content }

        // Отрывки, где стоит курсор, и их соседи автору и так видны
        let here = all.filter {
            $0.chapterID == chapter.id && NSIntersectionRange($0.range, place).length > 0
        }.map(\.id)
        content.passages = all
            .filter { p in !here.contains { abs($0 - p.id) < PassageMath.neighborGap } }
            .map { RelatedPassage(passage: $0, score: PassageMath.dot(query, $0.vector)) }
            .filter { $0.score >= calibration.related }
            .sorted { $0.score > $1.score }
            .prefix(5).map { $0 }

        var characters: [(Character, Float)] = []
        let cardSlot = VectorSlot(project: project.id, kind: .card)
        // Отмеченных в главе автор и так знает: предлагаем остальных
        let linked = Set((chapter.characters ?? []).map(\.id))
        for character in project.characters ?? [] where !linked.contains(character.id) {
            let about = [character.role, character.biography, character.appearance, character.plotRole]
                .filter { !$0.isEmpty }
            guard !about.isEmpty,
                  let v = await vector(for: ([character.name] + about).joined(separator: " "), slot: cardSlot)
            else { continue }
            let score = PassageMath.dot(query, v)
            if score >= calibration.character { characters.append((character, score)) }
        }
        content.characters = characters.sorted { $0.1 > $1.1 }.prefix(3).map(\.0)
        return content
    }

    /// Абзац с курсором. К короткому (реплика, одна фраза) добавляются предыдущие,
    /// пока не наберётся достаточно слов. nil — слов слишком мало, искать нечего.
    static func context(in text: String, around cursor: Int, minWords: Int = 30) -> NSRange? {
        let ns = text as NSString
        guard ns.length > 0 else { return nil }
        func words(_ r: NSRange) -> Int { ns.substring(with: r).split(whereSeparator: \.isWhitespace).count }
        var range = ns.paragraphRange(for: NSRange(location: min(max(cursor, 0), ns.length), length: 0))
        while words(range) < minWords, range.location > 0 {
            range = NSUnionRange(ns.paragraphRange(for: NSRange(location: range.location - 1, length: 0)), range)
        }
        return words(range) >= 8 ? range : nil
    }
}
