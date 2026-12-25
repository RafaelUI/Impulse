import Foundation

// MARK: - Поиск по словам
//
// Быстрый поиск без модели: персонажи, записи о мире, события, главы и сцены.
//  • В названии достаточно одного слова запроса: по «девушка приехала на смерть бабушки»
//    находятся событие «Смерть Зои Львовны» и локация «Дом бабушки».
//  • В тексте записи должны встретиться все слова, иначе длинный запрос находил бы всё подряд.
//  • Окончания не важны: «Марина» находит «Марину», но не «Марию».
//  • Последнее слово могут ещё дописывать, поэтому оно ищется и по началу: «мар» — «Марина».

nonisolated struct KeywordMatcher {

    struct Match {
        /// 0...1. Совпадение в названии всегда выше совпадения в тексте.
        let score: Float
        /// Где нашлось в тексте: номер поля и место в нём. nil — нашлось в названии.
        let place: (field: Int, range: NSRange)?
    }

    private struct Term {
        let word: String
        let regex: NSRegularExpression
    }

    private let query: String
    private let terms: [Term]

    /// nil — искать нечего: запрос пуст или из одной буквы.
    init?(_ query: String) {
        let words = Self.words(query)
        let meaningful = words.filter { !Self.stopWords.contains($0) }
        let used = meaningful.isEmpty ? words : meaningful
        let terms = used.enumerated().compactMap { i, word in
            (try? NSRegularExpression(pattern: Self.pattern(word, isLast: i == used.count - 1),
                                      options: .caseInsensitive)).map { Term(word: word, regex: $0) }
        }
        guard !terms.isEmpty else { return nil }
        self.terms = terms
        self.query = words.joined(separator: " ")
    }

    func match(title: String, fields: [String] = []) -> Match? {
        let inTitle = terms.filter { first($0, in: title) != nil }.count
        if inTitle > 0 {
            let share = Float(inTitle) / Float(terms.count)
            let whole = Self.words(title).joined(separator: " ") == query
            return Match(score: 0.6 + 0.3 * share + (whole ? 0.1 : 0), place: nil)
        }

        guard terms.allSatisfy({ term in fields.contains { first(term, in: $0) != nil } }) else { return nil }
        // Показываем место, где стоит самое длинное слово: оно обычно самое редкое
        guard let rarest = terms.max(by: { $0.word.count < $1.word.count }) else { return nil }
        for (i, field) in fields.enumerated() {
            if let range = first(rarest, in: field) { return Match(score: 0.4, place: (i, range)) }
        }
        return nil
    }

    private func first(_ term: Term, in text: String) -> NSRange? {
        guard !text.isEmpty else { return nil }
        let range = term.regex.rangeOfFirstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length))
        return range.location == NSNotFound ? nil : range
    }

    /// Кусок текста вокруг найденного слова, по границам слов.
    static func snippet(_ text: String, around range: NSRange, before: Int = 40, after: Int = 110) -> String {
        let ns = text as NSString
        var start = max(0, range.location - before)
        var end = min(ns.length, NSMaxRange(range) + after)
        let spaces = CharacterSet.whitespacesAndNewlines
        if start > 0 {
            let space = ns.rangeOfCharacter(from: spaces, range: NSRange(location: start, length: range.location - start))
            start = space.location == NSNotFound ? range.location : NSMaxRange(space)
        }
        if end < ns.length {
            let tail = NSRange(location: NSMaxRange(range), length: end - NSMaxRange(range))
            let space = ns.rangeOfCharacter(from: spaces, options: .backwards, range: tail)
            end = space.location == NSNotFound ? NSMaxRange(range) : space.location
        }
        var flat = ns.substring(with: NSRange(location: start, length: end - start))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        // «слово.…» и «слово,…» выглядят опечаткой
        while end < ns.length, let last = flat.last, ".,;:".contains(last) { flat.removeLast() }
        return (start > 0 ? "…" : "") + flat + (end < ns.length ? "…" : "")
    }

    // MARK: Слова

    private static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 1 }
    }

    /// Слово в любой форме. `isLast` — слово могут ещё дописывать.
    static func pattern(_ word: String, isLast: Bool) -> String {
        let letter = "[\\p{L}\\p{N}]"
        let forms = "\(escaped(stem(word)))(?:\(endings.joined(separator: "|")))?(?!\(letter))"
        let typed = isLast ? "|\(escaped(word))\(letter)*" : ""
        return "(?<!\(letter))(?:\(forms)\(typed))"
    }

    static func escaped(_ word: String) -> String {
        NSRegularExpression.escapedPattern(for: word).replacingOccurrences(of: "[её]", with: "[её]", options: .regularExpression)
    }

    private static let endings = ["ами", "ями", "ого", "его", "ому", "ему", "ыми", "ими", "ою", "ею",
                                  "ой", "ей", "ом", "ем", "ам", "ям", "ах", "ях", "ов", "ев", "ую", "юю",
                                  "ая", "яя", "ое", "ее", "ые", "ие", "ый", "ий", "ым", "им", "ых", "их",
                                  "а", "я", "о", "е", "ё", "и", "ы", "у", "ю", "ь", "й",
                                  // en, de, fr
                                  "es", "s"]

    /// Слово без окончания. У коротких вроде «Зоя» остаются две буквы, у остальных — не меньше трёх.
    private static func stem(_ word: String) -> String {
        for ending in endings where word.hasSuffix(ending) {
            let left = word.count - ending.count
            if left >= 3 || (left == 2 && ending.count == 1 && ending != "s") { return String(word.dropLast(ending.count)) }
        }
        return word
    }

    static let stopWords: Set<String> = [
        "на", "в", "во", "и", "или", "но", "а", "по", "за", "из", "от", "до", "к", "ко", "у", "о", "об", "с", "со",
        "не", "ни", "же", "бы", "ли", "то", "что", "чтобы", "как", "где", "когда", "кто", "под", "над", "при", "для",
        "он", "она", "оно", "они", "его", "её", "ее", "их", "им", "ей", "ему", "мы", "вы", "ты", "это", "этот", "эта",
        "был", "была", "были", "было", "есть", "про", "через", "после", "перед", "без", "свой", "своя", "свою",
        "the", "an", "of", "to", "in", "on", "at", "and", "or", "is", "was", "for", "with", "his", "her", "he", "she", "it",
        "der", "die", "das", "und", "ein", "eine", "im", "am", "mit", "von", "zu", "ist", "er", "sie", "es",
        "le", "la", "les", "un", "une", "des", "de", "du", "et", "est", "il", "elle", "dans", "sur", "avec", "au",
    ]
}

// MARK: - Цитата в тексте
//
// Ищет в книге то, что написано в запросе, слово за словом. Регистр, знаки препинания,
// переносы строк и окончания не важны. Если такой фразы нет, ищет почти такую: место, где рядом
// стоят почти все слова запроса, — цитату часто помнят неточно.

nonisolated struct TextFinder {

    enum Kind { case word, phrase, near }

    /// `.word` — в запросе одно слово, иначе `.phrase`.
    let kind: Kind
    private let regex: NSRegularExpression
    private let terms: [NSRegularExpression]
    private let window: Int

    /// nil — запрос слишком общий, чтобы искать его в тексте.
    init?(_ query: String) {
        let words = query.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let meaningful = words.filter { $0.count > 1 && !KeywordMatcher.stopWords.contains($0) }
        guard !meaningful.isEmpty else { return nil }
        kind = words.count == 1 ? .word : .phrase

        // Вставили целый абзац — формы слов уже ни к чему
        let isLong = words.count > 15
        let pattern = words.enumerated().map { i, word -> String in
            let isLast = i == words.count - 1
            if !isLong && word.count > 3 || words.count == 1 { return KeywordMatcher.pattern(word, isLast: isLast) }
            let edge = isLast ? "" : "(?![\\p{L}\\p{N}])"
            return "(?<![\\p{L}\\p{N}])\(KeywordMatcher.escaped(word))\(edge)"
        }.joined(separator: "[^\\p{L}\\p{N}]{1,12}")
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
        self.regex = regex

        var seen: Set<String> = []
        terms = meaningful.filter { seen.insert($0).inserted }.prefix(40).compactMap {
            try? NSRegularExpression(pattern: KeywordMatcher.pattern($0, isLast: false), options: .caseInsensitive)
        }
        window = query.count * 3 / 2 + 40
    }

    func matches(in text: String, limit: Int) -> [NSRange] {
        guard limit > 0 else { return [] }
        var found: [NSRange] = []
        regex.enumerateMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length)) { match, _, stop in
            if let match { found.append(match.range) }
            if found.count >= limit { stop.pointee = true }
        }
        return found
    }

    /// Место, где рядом стоит больше всего слов запроса. nil — меньше трёх четвертей.
    func nearest(in text: String) -> (range: NSRange, share: Double)? {
        guard terms.count >= 3 else { return nil }
        let whole = NSRange(location: 0, length: (text as NSString).length)
        var hits: [(term: Int, range: NSRange)] = []
        for (i, term) in terms.enumerated() {
            hits += term.matches(in: text, range: whole).map { (i, $0.range) }
        }
        hits.sort { $0.range.location < $1.range.location }

        var best: (range: NSRange, count: Int)? = nil
        var counts = [Int](repeating: 0, count: terms.count)
        var distinct = 0, first = 0
        for hit in hits {
            if counts[hit.term] == 0 { distinct += 1 }
            counts[hit.term] += 1
            // Убираем слева то, что не помещается в окно или уже повторилось
            while NSMaxRange(hit.range) - hits[first].range.location > window || counts[hits[first].term] > 1 {
                counts[hits[first].term] -= 1
                if counts[hits[first].term] == 0 { distinct -= 1 }
                first += 1
            }
            let range = NSUnionRange(hits[first].range, hit.range)
            if distinct > best?.count ?? 0 || (distinct == best?.count && range.length < best!.range.length) {
                best = (range, distinct)
            }
        }
        guard let best, best.count * 4 >= terms.count * 3 else { return nil }
        return (best.range, Double(best.count) / Double(terms.count))
    }

    /// Отрывок вокруг найденного и место найденного в нём.
    static func excerpt(_ text: String, around range: NSRange) -> (text: String, highlight: NSRange) {
        let ns = text as NSString
        func flat(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        var found = flat(ns.substring(with: range))
        if found.count > 220 { found = found.prefix(220) + "…" }

        let full = KeywordMatcher.snippet(text, around: range, before: 40, after: 110)
        // Слово может стоять в отрывке не один раз: нужное — примерно в 40 знаках от начала
        var place = NSRange(location: NSNotFound, length: 0)
        var from = 0
        while from < (full as NSString).length {
            let next = (full as NSString).range(of: found, range: NSRange(location: from, length: (full as NSString).length - from))
            guard next.location != NSNotFound else { break }
            let target = min(range.location, 40)
            if place.location == NSNotFound || abs(next.location - target) < abs(place.location - target) { place = next }
            from = NSMaxRange(next)
        }
        // Длинная цитата обрезана — показываем её саму
        guard place.location != NSNotFound else { return (found, NSRange(location: 0, length: (found as NSString).length)) }
        return (full, place)
    }
}

// MARK: - Поиск по проекту

extension EmbeddingService {

    func keywordSearch(query: String, in project: WritingProject,
                       types: Set<SearchResultType>? = nil) -> [SearchResult] {
        guard let matcher = KeywordMatcher(query) else { return [] }
        var results: [SearchResult] = []

        /// `note` — подпись, когда совпало название; иначе показываем найденное место.
        func add(_ type: SearchResultType, _ title: String, note: String = "", fields: [String],
                 _ target: (inout SearchResult, KeywordMatcher.Match) -> Void) {
            if let types, !types.contains(type) { return }
            guard let match = matcher.match(title: title, fields: fields) else { return }
            let snippet = match.place.map { KeywordMatcher.snippet(fields[$0.field], around: $0.range) }
                ?? TextPreview.snippet(note)
            var result = SearchResult(type: type, title: title.isEmpty ? String(localized: "Без названия") : title,
                                      snippet: snippet, score: match.score)
            target(&result, match)
            results.append(result)
        }

        for c in (project.characters ?? []).sorted(by: { $0.createdAt < $1.createdAt }) {
            add(.character, c.name, note: c.role,
                fields: [c.role, c.biography, c.appearance, c.plotRole, c.abilities]) { r, _ in r.character = c }
        }
        for role in (project.screenRoles ?? []).sorted(by: { $0.createdAt < $1.createdAt }) {
            add(.screenRole, role.name, note: role.role,
                fields: [role.role, role.biography, role.appearance, role.plotRole, role.abilities]) { r, _ in r.screenRole = role }
        }

        if let world = project.worldBuilding {
            for l in world.locations ?? [] {
                add(.location, l.name, note: l.shortDescription.isEmpty ? l.type : l.shortDescription,
                    fields: [l.type, l.shortDescription, l.info, l.atmosphere, l.geography,
                             l.artifacts, l.organizations, l.events]) { r, _ in r.location = l }
            }
            for s in world.structures ?? [] {
                add(.worldStructure, s.name, note: s.type.isEmpty ? s.details : s.type,
                    fields: [s.type, s.details]) { r, _ in r.worldStructure = s }
            }
            for m in world.metaphysics ?? [] {
                add(.metaphysics, m.name, note: m.details,
                    fields: [m.details, m.implications]) { r, _ in r.worldMetaphysics = m }
            }
            for w in world.resources ?? [] {
                add(.worldResource, w.name, note: w.details,
                    fields: [w.details, w.rules, w.limitations]) { r, _ in r.worldResource = w }
            }
            for c in world.concepts ?? [] {
                add(.worldConcept, c.name, note: c.category.isEmpty ? c.details : c.category,
                    fields: [c.category, c.details]) { r, _ in r.worldConcept = c }
            }
        }

        for track in (project.timelineTracks ?? []).sorted(by: { $0.orderIndex < $1.orderIndex }) {
            for node in track.eventNodes {
                add(.timelineEvent, node.title, note: node.note.isEmpty ? track.title : node.note,
                    fields: [node.note]) { r, _ in r.eventID = node.id }
            }
        }

        // Цитата целиком важнее, чем её слова, разбросанные по главе
        let quote = TextFinder(query).flatMap { $0.kind == .word ? nil : $0 }
        func quoted(_ type: SearchResultType, _ title: String, in text: String) -> SearchResult? {
            if let types, !types.contains(type) { return nil }
            guard let range = quote?.matches(in: text, limit: 1).first else { return nil }
            let excerpt = TextFinder.excerpt(text, around: range)
            var result = SearchResult(type: type, title: title.isEmpty ? String(localized: "Без названия") : title,
                                      snippet: excerpt.text, score: 0.95)
            result.highlight = excerpt.highlight
            return result
        }

        for chapter in (project.chapters ?? []).sorted(by: { $0.orderIndex < $1.orderIndex }) {
            if var result = quoted(.chapter, chapter.title, in: chapter.text),
               let range = quote?.matches(in: chapter.text, limit: 1).first {
                result.chapter = chapter
                result.jump = TextJump(chapterID: chapter.id, range: range,
                                       text: (chapter.text as NSString).substring(with: range))
                results.append(result)
                continue
            }
            add(.chapter, chapter.title, note: chapter.text, fields: [chapter.text, chapter.notes]) { r, match in
                r.chapter = chapter
                if let place = match.place, place.field == 0 {
                    r.jump = TextJump(chapterID: chapter.id, range: place.range,
                                      text: (chapter.text as NSString).substring(with: place.range))
                }
            }
        }
        for scene in (project.scenes ?? []).sorted(by: { $0.orderIndex < $1.orderIndex }) {
            if var result = quoted(.scene, scene.title, in: scene.variations.map(\.text).joined(separator: "\n")) {
                result.scene = scene
                results.append(result)
                continue
            }
            add(.scene, scene.title, note: scene.activeText,
                fields: scene.variations.map(\.text) + [scene.text, scene.notes]) { r, _ in r.scene = scene }
        }

        // При равной оценке сохраняем порядок, в котором собирали
        return results.enumerated()
            .sorted { ($1.element.score, $0.offset) < ($0.element.score, $1.offset) }
            .map(\.element)
    }
}
