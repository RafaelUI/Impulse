import Foundation
import AppKit
import SwiftData
import UniformTypeIdentifiers

// MARK: - Импорт книги
//
// Два вида источников:
//  1. Рукопись (DOCX, DOC, ODT, RTF, TXT, Markdown или текст, скопированный из другого
//     редактора) — делится на главы по заголовкам.
//  2. JSON со всей книгой (главы, персонажи, мир, таймлайны) — формат описан в ImportPrompt,
//     рассчитан на то, что файл пишет нейросеть. Поэтому разбор терпимый: лишний текст вокруг
//     JSON, ```-блоки, несколько частей подряд, переносы строк внутри строк, числа строками.
//
// Объекты в JSON ссылаются друг на друга по именам, а не по id.

// MARK: - Промежуточная модель

struct ImportedBook {
    struct Chapter {
        var title = ""
        var text = NSAttributedString()
        /// true — в тексте есть оформление, его нужно сохранить в RTF.
        var isFormatted = false
        var notes = ""
        var status: ChapterStatus = .draft
        var color = ""
        var tags: [String] = []
        var characters: [String] = []
        var locations: [String] = []
    }
    struct Person {
        var name = "", role = "", appearance = "", biography = "", abilities = "", plotRole = ""
        var age: Int? = nil
        var locations: [String] = []
    }
    struct Place {
        var name = "", type = "", description = "", atmosphere = "", geography = ""
        var artifacts = "", organizations = "", parent = ""
    }
    struct WorldEntry {
        var name = "", type = "", details = "", rules = "", limitations = "", implications = ""
    }
    struct Track {
        var title = ""
        var events: [Event] = []
    }
    struct Event {
        var title = "", note = ""
        /// Номер главы (с 1) или её название.
        var chapter = "", endChapter = ""
        var characters: [String] = []
        var locations: [String] = []
    }

    var title = ""
    var genres: [String] = []
    var chapters: [Chapter] = []
    var characters: [Person] = []
    var locations: [Place] = []
    var resources: [WorldEntry] = []
    var metaphysics: [WorldEntry] = []
    var concepts: [WorldEntry] = []
    var structures: [WorldEntry] = []
    var timelines: [Track] = []
    /// Рукопись без единого заголовка: вся она стала одной главой.
    var isUndivided = false

    var eventCount: Int { timelines.reduce(0) { $0 + $1.events.count } }

    var isEmpty: Bool {
        chapters.isEmpty && characters.isEmpty && locations.isEmpty && timelines.isEmpty
            && resources.isEmpty && metaphysics.isEmpty && concepts.isEmpty && structures.isEmpty
    }

    /// Нейросеть часто отдаёт длинную книгу частями — складываем их по порядку.
    mutating func append(_ other: ImportedBook) {
        isUndivided = chapters.isEmpty && other.isUndivided
        if title.isEmpty { title = other.title }
        if genres.isEmpty { genres = other.genres }
        chapters    += other.chapters
        characters  += other.characters
        locations   += other.locations
        resources   += other.resources
        metaphysics += other.metaphysics
        concepts    += other.concepts
        structures  += other.structures
        for track in other.timelines {
            if let i = timelines.firstIndex(where: { ImportService.key($0.title) == ImportService.key(track.title) }) {
                timelines[i].events += track.events
            } else {
                timelines.append(track)
            }
        }
    }
}

enum ImportError: Error, Equatable {
    case unreadable(String)
    case unsupported(String)
    case truncatedJSON
    case invalidJSON
    case empty
}

// MARK: - Import Service

@MainActor
enum ImportService {

    static let fileTypes: [UTType] = [
        .json, .plainText, .rtf,
        UTType(filenameExtension: "docx"),
        UTType(filenameExtension: "doc"),
        UTType(filenameExtension: "odt"),
        UTType(filenameExtension: "md"),
    ].compactMap { $0 }

    private static let documentTypes: [String: NSAttributedString.DocumentType] = [
        "docx": .officeOpenXML, "doc": .docFormat, "odt": .openDocument, "rtf": .rtf,
    ]
    private static let textExtensions: Set<String> = ["txt", "text", "md", "markdown", "json", ""]

    // MARK: Чтение

    static func read(files urls: [URL]) throws -> ImportedBook {
        var book = ImportedBook()
        // «часть 2» раньше «часть 10»
        let sorted = urls.sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
        for url in sorted {
            var part = try read(file: url)
            // Каждая глава в своём файле: имя файла — это название главы
            if sorted.count > 1, part.isUndivided, part.chapters.count == 1 {
                part.chapters[0].title = url.deletingPathExtension().lastPathComponent
            }
            book.append(part)
        }
        guard !book.isEmpty else { throw ImportError.empty }
        if book.title.isEmpty, let first = sorted.first {
            // Несколько файлов — скорее всего, папка с книгой
            book.title = sorted.count > 1 ? first.deletingLastPathComponent().lastPathComponent
                                          : first.deletingPathExtension().lastPathComponent
        }
        return book
    }

    /// Текст, скопированный из другого редактора. Берём его с оформлением, если оно есть.
    static func read(pasteboard: NSPasteboard) throws -> ImportedBook {
        let plain = pasteboard.string(forType: .string) ?? ""
        let isMarkdown = plain.range(of: #"(?m)^#{1,6}\s+\S"#, options: .regularExpression) != nil
        if !looksLikeJSON(plain), !isMarkdown, let rich = richText(from: pasteboard) {
            let book = manuscript(normalized(rich), isFormatted: true)
            if !book.isEmpty { return book }
        }
        return try read(text: plain)
    }

    private static func richText(from pasteboard: NSPasteboard) -> NSAttributedString? {
        if let data = pasteboard.data(forType: .rtf),
           let text = NSAttributedString(rtf: data, documentAttributes: nil), text.length > 0 { return text }
        if let data = pasteboard.data(forType: .rtfd),
           let text = NSAttributedString(rtfd: data, documentAttributes: nil), text.length > 0 { return text }
        // Google Docs и браузеры отдают HTML. Картинки убираем: иначе система пойдёт за ними в сеть
        guard let html = pasteboard.string(forType: .html) else { return nil }
        let clean = html.replacingOccurrences(of: #"(?is)<(img|link|script|iframe)\b[^>]*>"#, with: "",
                                              options: .regularExpression)
        let text = try? NSAttributedString(
            data: Data(clean.utf8),
            options: [.documentType: NSAttributedString.DocumentType.html,
                      .characterEncoding: String.Encoding.utf8.rawValue],
            documentAttributes: nil)
        return (text?.length ?? 0) > 0 ? text : nil
    }

    static func read(text: String) throws -> ImportedBook {
        let book = try parse(text)
        guard !book.isEmpty else { throw ImportError.empty }
        return book
    }

    private static func read(file url: URL) throws -> ImportedBook {
        let ext = url.pathExtension.lowercased()
        // В окно можно перетащить что угодно, а не только то, что разрешает выбор файлов
        guard documentTypes[ext] != nil || textExtensions.contains(ext) else {
            throw ImportError.unsupported(url.lastPathComponent)
        }
        guard let data = try? Data(contentsOf: url) else {
            throw ImportError.unreadable(url.lastPathComponent)
        }
        if let type = documentTypes[ext] {
            guard let text = try? NSAttributedString(
                data: data, options: [.documentType: type], documentAttributes: nil
            ) else { throw ImportError.unreadable(url.lastPathComponent) }
            // Нейросети иногда отдают JSON внутри документа
            if looksLikeJSON(text.string) { return try parse(text.string) }
            return manuscript(normalized(text), isFormatted: true)
        }
        guard let text = decode(data) else { throw ImportError.unreadable(url.lastPathComponent) }
        if ext == "json" { return try parseJSON(text) }
        return try parse(text)
    }

    private static func decode(_ data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            return String(data: data, encoding: .utf16)
        }
        var text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1251)
        if text?.hasPrefix("\u{FEFF}") == true { text?.removeFirst() }
        return text
    }

    private static func parse(_ text: String) throws -> ImportedBook {
        if looksLikeJSON(text) { return try parseJSON(text) }
        return manuscript(MarkdownText.attributed(text, keepHeadings: true), isFormatted: true)
    }

    private static func looksLikeJSON(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{") || trimmed.contains("```json") { return true }
        return trimmed.range(of: #"\{\s*"(title|chapters|characters|locations|timelines|genres)"\s*:"#,
                             options: .regularExpression) != nil
    }

    // MARK: JSON

    private typealias Object = [String: Any]

    private static func parseJSON(_ text: String) throws -> ImportedBook {
        let (blocks, isTruncated) = jsonBlocks(in: text)
        if isTruncated { throw ImportError.truncatedJSON }

        var book = ImportedBook()
        for block in blocks {
            guard let data = block.data(using: .utf8),
                  let root = try? JSONSerialization.jsonObject(with: data, options: .json5Allowed) as? Object
            else { throw ImportError.invalidJSON }
            book.append(makeBook(from: root))
        }
        guard !blocks.isEmpty else { throw ImportError.invalidJSON }
        return book
    }

    /// Находит в тексте объекты верхнего уровня { … } и заодно экранирует «голые»
    /// переносы строк внутри строк: нейросети ставят их вместо \n, а JSON такое запрещает.
    private static func jsonBlocks(in text: String) -> (blocks: [String], isTruncated: Bool) {
        var blocks: [String] = []
        var current = String.UnicodeScalarView()
        var depth = 0
        var inString = false
        var isEscaped = false

        for ch in text.unicodeScalars {
            if depth == 0 {
                guard ch == "{" else { continue }
                depth = 1
                current = String.UnicodeScalarView([ch])
                continue
            }
            if inString {
                if isEscaped {
                    isEscaped = false
                } else if ch == "\\" {
                    isEscaped = true
                } else if ch == "\"" {
                    inString = false
                } else if ch == "\n" {
                    current.append(contentsOf: "\\n".unicodeScalars); continue
                } else if ch == "\t" {
                    current.append(contentsOf: "\\t".unicodeScalars); continue
                } else if ch.value < 0x20 {
                    continue
                }
                current.append(ch)
                continue
            }
            current.append(ch)
            switch ch {
            case "\"": inString = true
            case "{": depth += 1
            case "}":
                depth -= 1
                if depth == 0 { blocks.append(String(current)) }
            default: break
            }
        }
        return (blocks, depth > 0)
    }

    private static func makeBook(from json: Object) -> ImportedBook {
        // Книга может лежать внутри обёртки {"book": {…}}
        let root = (json["book"] as? Object) ?? (json["project"] as? Object) ?? json
        let world = (root["world"] as? Object) ?? (root["worldBuilding"] as? Object) ?? root

        var book = ImportedBook()
        book.title = line(root["title"])
        book.genres = list(root["genres"])

        book.chapters = objects(root["chapters"]).map { o in
            let source = string(o["text"])
            let text = MarkdownText.attributed(source, keepHeadings: false)
            var c = ImportedBook.Chapter()
            c.title = line(o["title"])
            c.text = text
            c.isFormatted = MarkdownText.hasFormatting(text)
            c.notes = string(o["notes"])
            c.status = status(string(o["status"]))
            c.color = RowLabelColor(rawValue: line(o["color"]).lowercased())?.rawValue ?? ""
            c.tags = list(o["tags"]).compactMap(tagKey)
            c.characters = list(o["characters"])
            c.locations = list(o["locations"])
            return c
        }
        book.characters = objects(root["characters"]).map { o in
            ImportedBook.Person(
                name: line(o["name"]), role: line(o["role"]), appearance: string(o["appearance"]),
                biography: string(o["biography"]), abilities: string(o["abilities"]),
                plotRole: string(o["plotRole"]), age: Int(line(o["age"]).prefix { $0.isNumber }),
                locations: list(o["locations"])
            )
        }.filter { !$0.name.isEmpty }
        book.locations = objects(world["locations"]).map { o in
            ImportedBook.Place(
                name: line(o["name"]), type: line(o["type"]), description: string(o["description"]),
                atmosphere: string(o["atmosphere"]), geography: string(o["geography"]),
                artifacts: string(o["artifacts"]), organizations: string(o["organizations"]),
                parent: line(o["parent"])
            )
        }.filter { !$0.name.isEmpty }
        book.resources   = worldEntries(world["resources"])
        book.metaphysics = worldEntries(world["metaphysics"])
        book.concepts    = worldEntries(world["concepts"])
        book.structures  = worldEntries(world["structures"])
        book.timelines = objects(root["timelines"]).map { o in
            ImportedBook.Track(title: line(o["title"]), events: objects(o["events"]).map { e in
                ImportedBook.Event(
                    title: line(e["title"]), note: string(e["note"]),
                    chapter: line(e["chapter"]), endChapter: line(e["endChapter"]),
                    characters: list(e["characters"]), locations: list(e["locations"])
                )
            })
        }
        return book
    }

    private static func worldEntries(_ value: Any?) -> [ImportedBook.WorldEntry] {
        objects(value).map { o in
            ImportedBook.WorldEntry(
                name: line(o["name"]), type: line(o["type"] ?? o["category"]),
                details: string(o["details"]), rules: string(o["rules"]),
                limitations: string(o["limitations"]), implications: string(o["implications"])
            )
        }.filter { !$0.name.isEmpty }
    }

    // MARK: Терпимое чтение значений

    private static func objects(_ value: Any?) -> [Object] {
        (value as? [Any])?.compactMap { $0 as? Object } ?? []
    }

    /// Строка, число или массив строк (склеивается по строкам).
    private static func string(_ value: Any?) -> String {
        switch value {
        case let s as String:   return s.trimmingCharacters(in: .whitespacesAndNewlines)
        case let n as NSNumber: return n.stringValue
        case let a as [Any]:    return a.map { string($0) }.filter { !$0.isEmpty }.joined(separator: "\n")
        default:                return ""
        }
    }

    private static func line(_ value: Any?) -> String {
        string(value).replacingOccurrences(of: "\n", with: " ")
    }

    /// Массив строк или одна строка через запятую.
    private static func list(_ value: Any?) -> [String] {
        let items = (value as? [Any])?.map { line($0) }
            ?? line(value).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        return items.filter { !$0.isEmpty }
    }

    private static func status(_ raw: String) -> ChapterStatus {
        switch raw.lowercased() {
        case "in_progress", "в работе":          return .inProgress
        case "done", "готово":                   return .done
        case "needs_revision", "на доработке":   return .needsRevision
        default:                                 return .draft
        }
    }

    /// «plot_twist», «tag.plot_twist» → ключ тега приложения; незнакомые теги пропускаем.
    private static func tagKey(_ raw: String) -> String? {
        let name = raw.lowercased().replacingOccurrences(of: " ", with: "_")
        let key = name.hasPrefix("tag.") ? name : "tag." + name
        return allChapterTagKeys.contains(key) ? key : nil
    }

    // MARK: Рукопись → главы

    private static let numberWords =
        "(?:перв|втор|трет|четв[её]рт|пят|шест|седьм|восьм|девят|десят|(?:один|две|три|четыр|пят|шест|сем|восем|девят)надцат|двадцат|тридцат|сороков|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)"

    /// «Глава 3», «Глава III. Название», «Глава 3 Название», «Chapter Two», «Глава первая».
    /// «Глава семьи вошёл» и «Глава 3 рассказывает» — не заголовки.
    private static let numberedHeading = try! NSRegularExpression(
        pattern: #"^(?:глава|chapter|kapitel|chapitre)\s+(?:№\s*)?(?:\d+|[ivxlc]+|"# + numberWords
            + #"\p{L}*)(?:\s*[.:—–-]\s*(.*)|\s+(?=(?-i:[«"“А-ЯЁA-Z]))(.*)|\s*)$"#,
        options: [.caseInsensitive]
    )
    private static let namedHeading = try! NSRegularExpression(
        pattern: #"^(?:пролог|эпилог|предисловие|послесловие|интерлюдия|prologue|epilogue|interlude|prolog|epilog)(?:\s*[.:—–-].*)?$"#,
        options: [.caseInsensitive]
    )

    private static func manuscript(_ text: NSAttributedString, isFormatted: Bool) -> ImportedBook {
        let string = text.string as NSString
        var lines: [(range: NSRange, text: String, level: Int)] = []
        string.enumerateSubstrings(in: NSRange(location: 0, length: string.length),
                                   options: [.byParagraphs]) { sub, _, enclosing, _ in
            var level = 0
            if enclosing.length > 0 {
                level = (text.attribute(MarkdownText.headingLevel, at: enclosing.location,
                                        effectiveRange: nil) as? Int) ?? 0
            }
            lines.append((enclosing, (sub ?? "").trimmingCharacters(in: .whitespaces), level))
        }

        func matches(_ regex: NSRegularExpression, _ s: String) -> Bool {
            regex.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil
        }
        var headings = lines.indices.filter { i in
            let s = lines[i].text
            return !s.isEmpty && s.count <= 90 && (matches(numberedHeading, s) || matches(namedHeading, s))
        }
        var bookTitle = ""
        if headings.isEmpty {
            // Нет слов «Глава N» — берём заголовки Markdown / Word самого верхнего
            // уровня, который встречается хотя бы дважды.
            let levels = Dictionary(grouping: lines.indices.filter { lines[$0].level > 0 && !lines[$0].text.isEmpty },
                                    by: { lines[$0].level })
            if let level = levels.filter({ $0.value.count > 1 }).keys.min() {
                headings = levels[level] ?? []
            }
        }
        if let first = headings.first {
            // Одиночный заголовок выше уровнем до первой главы — это название книги
            bookTitle = lines[..<first].first { $0.level == 1 && !$0.text.isEmpty }?.text ?? ""
        }

        var book = ImportedBook()
        book.title = bookTitle

        func add(title: String, from start: Int, to end: Int) {
            let body = NSMutableAttributedString()
            if start < end {
                let range = NSUnionRange(lines[start].range, lines[end - 1].range)
                body.append(text.attributedSubstring(from: range))
            }
            trim(body)
            // Глава без текста — это нормально, но только если у неё был заголовок
            guard body.length > 0 || !headings.isEmpty else { return }
            body.removeAttribute(MarkdownText.headingLevel, range: NSRange(location: 0, length: body.length))
            var chapter = ImportedBook.Chapter()
            chapter.title = title
            chapter.text = body
            chapter.isFormatted = isFormatted && MarkdownText.hasFormatting(body)
            book.chapters.append(chapter)
        }

        guard let first = headings.first else {
            add(title: String(localized: "Без названия"), from: 0, to: lines.count)
            book.isUndivided = true
            return book
        }
        // Текст до первой главы (кроме названия книги) не теряем
        let preface = lines[..<first].filter { !$0.text.isEmpty && $0.text != bookTitle }
        if bookTitle.isEmpty, preface.count == 1, preface[0].text.count <= 90 {
            book.title = preface[0].text          // одна короткая строка — название книги
        } else if !preface.isEmpty {
            let start = lines[..<first].firstIndex { !$0.text.isEmpty && $0.text != bookTitle } ?? 0
            add(title: String(localized: "Начало"), from: start, to: first)
        }
        for (n, i) in headings.enumerated() {
            let end = n + 1 < headings.count ? headings[n + 1] : lines.count
            add(title: chapterTitle(lines[i].text), from: i + 1, to: end)
        }
        return book
    }

    /// «Глава 3. Маяк» → «Маяк»; «Глава 3» остаётся как есть.
    private static func chapterTitle(_ heading: String) -> String {
        let ns = heading as NSString
        guard let m = numberedHeading.firstMatch(in: heading, range: NSRange(location: 0, length: ns.length))
        else { return heading }
        for group in 1..<m.numberOfRanges where m.range(at: group).location != NSNotFound {
            let title = ns.substring(with: m.range(at: group)).trimmingCharacters(in: CharacterSet(charactersIn: " «»\"“”"))
            if !title.isEmpty { return title }
        }
        return heading
    }

    /// Убирает пустые строки и разделители «---» по краям главы.
    private static func trim(_ text: NSMutableAttributedString) {
        func strip(_ pattern: String) {
            let r = (text.string as NSString).range(of: pattern, options: .regularExpression)
            if r.location != NSNotFound, r.length > 0 { text.deleteCharacters(in: r) }
        }
        strip(#"^\s+"#)
        strip(#"(\s*\n-{3,}\s*|\s+)$"#)
    }

    /// Приводит документ Word/RTF к виду редактора: Georgia, без цветов, фона, картинок и
    /// чужих отступов. Жирный, курсив и подчёркивание остаются.
    private static func normalized(_ source: NSAttributedString) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let body = TextScale.bodySize(in: source, current: 12)
        let headings = visualHeadings(in: source, body: body)
        source.enumerateAttributes(in: NSRange(location: 0, length: source.length)) { attrs, range, _ in
            let text = (source.string as NSString).substring(with: range)
                .replacingOccurrences(of: "\u{FFFC}", with: "")
                .replacingOccurrences(of: "\u{2028}", with: "\n")
                .replacingOccurrences(of: "\u{0C}", with: "\n")
            let traits = (attrs[.font] as? NSFont)?.fontDescriptor.symbolicTraits ?? []
            let level = (attrs[.font] as? NSFont).map { TextScale.level(of: $0, body: body) } ?? .body
            var new: [NSAttributedString.Key: Any] = [
                .font: MarkdownText.font(bold: traits.contains(.bold), italic: traits.contains(.italic),
                                         size: TextScale.size(level, body: 17))
            ]
            if let underline = attrs[.underlineStyle] as? Int, underline != 0 { new[.underlineStyle] = underline }
            if let level = (attrs[.paragraphStyle] as? NSParagraphStyle)?.headerLevel, level > 0 {
                new[MarkdownText.headingLevel] = level
            } else if let heading = headings.first(where: { NSLocationInRange(range.location, $0.range) }) {
                new[MarkdownText.headingLevel] = heading.level
            }
            result.append(NSAttributedString(string: text, attributes: new))
        }
        return result
    }

    /// Word, Pages и LibreOffice не сообщают, что строка — заголовок, поэтому узнаём её по виду:
    /// короткий абзац, целиком набранный крупнее основного текста. Самый крупный размер — уровень 1.
    private static func visualHeadings(in text: NSAttributedString,
                                       body: CGFloat) -> [(range: NSRange, level: Int)] {
        let string = text.string as NSString
        var found: [(range: NSRange, size: CGFloat)] = []
        string.enumerateSubstrings(in: NSRange(location: 0, length: string.length),
                                   options: .byParagraphs) { sub, range, _, _ in
            let line = (sub ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, line.count <= 90 else { return }
            var smallest = CGFloat.greatestFiniteMagnitude
            text.enumerateAttribute(.font, in: range) { value, part, _ in
                guard !string.substring(with: part).trimmingCharacters(in: .whitespaces).isEmpty else { return }
                smallest = min(smallest, (value as? NSFont)?.pointSize ?? body)
            }
            if smallest < .greatestFiniteMagnitude, smallest >= body * 1.15 { found.append((range, smallest)) }
        }
        let sizes = Set(found.map { $0.size.rounded() }).sorted(by: >)
        return found.map { item in (item.range, (sizes.firstIndex(of: item.size.rounded()) ?? 0) + 1) }
    }

    // MARK: - Запись в базу

    /// Создаёт проект и всё его содержимое. Возвращает проект и имена, на которые книга
    /// ссылается, но которых в ней нет (такие связи пропускаются).
    static func insert(_ book: ImportedBook, title: String,
                       into context: ModelContext) throws -> (project: WritingProject, missing: [String]) {
        let project = WritingProject(title: title, type: .book)
        project.genres = book.genres
        context.insert(project)
        var missing: [String] = []

        // Мир
        let world = WorldBuilding()
        context.insert(world)
        world.project = project
        project.worldBuilding = world

        let locations = book.locations.map { p -> WorldLocation in
            let l = WorldLocation(name: p.name)
            l.type = p.type
            l.shortDescription = p.description
            l.atmosphere = p.atmosphere
            l.geography = p.geography
            l.artifacts = p.artifacts
            l.organizations = p.organizations
            context.insert(l)
            return l
        }
        world.locations = locations
        let findLocation = finder(locations, name: \.name)
        for (place, location) in zip(book.locations, locations) where !place.parent.isEmpty {
            guard let parent = findLocation(place.parent) else { missing.append(place.parent); continue }
            // Замкнутый круг (А в Б, Б в А) сломал бы древо локаций
            if !isInside(parent, location, locations) { location.parentID = parent.id }
        }

        world.resources = book.resources.map { e in
            let r = WorldResource(name: e.name)
            r.details = e.details; r.rules = e.rules; r.limitations = e.limitations
            context.insert(r); return r
        }
        world.metaphysics = book.metaphysics.map { e in
            let m = MetaphysicsConcept(name: e.name)
            m.details = e.details; m.implications = e.implications
            context.insert(m); return m
        }
        world.concepts = book.concepts.map { e in
            let c = WorldConcept(name: e.name)
            c.details = e.details; c.category = e.type
            context.insert(c); return c
        }
        world.structures = book.structures.map { e in
            let s = WorldStructure(name: e.name, type: e.type)
            s.details = e.details
            context.insert(s); return s
        }

        // Персонажи
        let start = Date()
        let characters = book.characters.enumerated().map { i, p -> Character in
            let c = Character(name: p.name, role: p.role, age: p.age)
            c.appearance = p.appearance
            c.biography = p.biography
            c.abilities = p.abilities
            c.plotRole = p.plotRole
            c.createdAt = start.addingTimeInterval(Double(i) * 0.001)   // порядок как в файле
            context.insert(c)
            return c
        }
        project.characters = characters
        let findCharacter = finder(characters, name: \.name)

        func resolve<T: AnyObject>(_ names: [String], _ find: (String) -> T?) -> [T] {
            var result: [T] = []
            for name in names {
                guard let item = find(name) else { missing.append(name); continue }
                if !result.contains(where: { $0 === item }) { result.append(item) }
            }
            return result
        }

        for (person, character) in zip(book.characters, characters) {
            character.worldLocations = resolve(person.locations, findLocation)
        }

        // Главы
        let chapters = book.chapters.enumerated().map { i, source -> Chapter in
            let c = Chapter(title: source.title, orderIndex: i)
            c.text = source.text.string
            if source.isFormatted,
               let rtf = source.text.rtf(from: NSRange(location: 0, length: source.text.length),
                                         documentAttributes: [:]) {
                c.textData = rtf
            }
            c.notes = source.notes
            c.status = source.status
            c.colorLabel = source.color
            c.tags = source.tags
            context.insert(c)
            return c
        }
        project.chapters = chapters
        for (source, chapter) in zip(book.chapters, chapters) {
            chapter.characters = resolve(source.characters, findCharacter)
            chapter.locations = resolve(source.locations, findLocation)
        }

        // Таймлайны
        let titles = book.chapters.map { key($0.title) }
        func chapterIndex(_ reference: String) -> Int? {
            if let i = titles.firstIndex(of: key(reference)) { return i }
            // «3» или «Глава 3»
            let digits = reference.drop { !$0.isNumber }.prefix { $0.isNumber }
            guard let n = Int(digits), titles.indices.contains(n - 1) else { return nil }
            return n - 1
        }
        project.timelineTracks = book.timelines.enumerated().map { i, source in
            let track = TimelineTrack(title: source.title, orderIndex: i)
            track.nodes = nodes(for: source.events, chapterIndex: chapterIndex) { event in
                (resolve(event.characters, findCharacter).map(\.id),
                 resolve(event.locations, findLocation).map(\.id))
            }
            context.insert(track)
            return track
        }

        do {
            try context.save()
        } catch {
            context.delete(project)
            throw error
        }
        var seen = Set<String>()
        return (project, missing.filter { seen.insert(key($0)).inserted })
    }

    /// Расставляет события по колонкам глав. Точки одной главы делят её ширину поровну.
    private static func nodes(
        for events: [ImportedBook.Event],
        chapterIndex: (String) -> Int?,
        links: (ImportedBook.Event) -> (characters: [UUID], locations: [UUID])
    ) -> [TimelineNode] {
        var columns: [Int: [Int]] = [:]          // колонка → индексы точек слева направо
        var nodes: [TimelineNode] = []
        var lastColumn = 0

        func add(_ node: TimelineNode, column: Int) {
            columns[column, default: []].append(nodes.count)
            nodes.append(node)
        }
        for event in events {
            // Глава не указана — ставим рядом с предыдущим событием
            let from = chapterIndex(event.chapter) ?? lastColumn
            let linked = links(event)
            var start = TimelineNode(x: 0)
            start.title = event.title
            start.note = event.note
            start.characterIDs = linked.characters
            start.locationIDs = linked.locations

            if let to = chapterIndex(event.endChapter), to >= from {
                // Связи только у начала: иначе событие дважды попало бы в карточки
                var end = TimelineNode(x: 0, linkedID: start.id)
                end.title = event.title
                end.note = event.note
                start.linkedID = end.id
                start.eventType = .range
                add(start, column: from)
                add(end, column: to)
            } else {
                add(start, column: from)
            }
            lastColumn = from
        }
        for (column, indices) in columns {
            for (slot, i) in indices.enumerated() {
                let share = CGFloat(slot + 1) / CGFloat(indices.count + 1)
                nodes[i].x = (CGFloat(column) + share) * chapterColumnWidth
            }
        }
        return nodes
    }

    // MARK: Поиск по имени

    /// Регистр, «ё» и лишние пробелы не важны.
    nonisolated static func key(_ name: String) -> String {
        name.lowercased().replacingOccurrences(of: "ё", with: "е")
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Точное совпадение, иначе единственный объект, в имени которого есть все слова
    /// запроса или наоборот: «Марта» → «Марта Вельд».
    private static func finder<T>(_ items: [T], name: KeyPath<T, String>) -> (String) -> T? {
        let keys = items.map { key($0[keyPath: name]) }
        let words = keys.map { Set($0.split(separator: " ")) }
        return { query in
            let q = key(query)
            guard !q.isEmpty else { return nil }
            if let i = keys.firstIndex(of: q) { return items[i] }
            let qWords = Set(q.split(separator: " "))
            let found = items.indices.filter {
                !words[$0].isEmpty && (qWords.isSubset(of: words[$0]) || words[$0].isSubset(of: qWords))
            }
            return found.count == 1 ? items[found[0]] : nil
        }
    }

    private static func isInside(_ candidate: WorldLocation, _ location: WorldLocation,
                                 _ all: [WorldLocation]) -> Bool {
        var current: WorldLocation? = candidate
        while let c = current {
            if c.id == location.id { return true }
            current = all.first { $0.id == c.parentID }
        }
        return false
    }
}

// MARK: - Простой Markdown → текст редактора
//
// **жирный**, *курсив*, «> цитата», «# заголовок». Остальное — как есть.

@MainActor
enum MarkdownText {
    /// Служебная пометка уровня заголовка: нужна для деления на главы, в базу не попадает.
    static let headingLevel = NSAttributedString.Key("impulse.headingLevel")

    static func font(bold: Bool = false, italic: Bool = false, size: CGFloat = 17) -> NSFont {
        var font = NSFont(name: "Georgia", size: size) ?? .systemFont(ofSize: size)
        if bold   { font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
        if italic { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
        return font
    }

    static func hasFormatting(_ text: NSAttributedString) -> Bool {
        var found = false
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attrs, _, stop in
            let traits = (attrs[.font] as? NSFont)?.fontDescriptor.symbolicTraits ?? []
            if traits.contains(.bold) || traits.contains(.italic)
                || attrs[.underlineStyle] != nil || attrs[.paragraphStyle] != nil {
                found = true
                stop.pointee = true
            }
        }
        return found
    }

    /// keepHeadings — пометить заголовки уровнем (для деления рукописи на главы).
    static func attributed(_ source: String, keepHeadings: Bool) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        for (i, raw) in lines.enumerated() {
            var line = raw
            var attrs: [NSAttributedString.Key: Any] = [:]
            var bold = false, italic = false, size: CGFloat = 17

            if let r = line.range(of: #"^\s{0,3}#{1,6}\s+"#, options: .regularExpression) {
                let level = line[r].filter { $0 == "#" }.count
                line.removeSubrange(r)
                bold = true
                size = TextScale.size(level <= 2 ? .heading : .subheading, body: 17)
                if keepHeadings { attrs[headingLevel] = level }
            } else if let r = line.range(of: #"^\s{0,3}>\s?"#, options: .regularExpression) {
                line.removeSubrange(r)
                italic = true
                // Те же отступы, что у кнопки «Цитата» в редакторе
                let style = NSMutableParagraphStyle()
                style.headIndent = NSTextView.quoteIndent
                style.firstLineHeadIndent = NSTextView.quoteIndent
                style.paragraphSpacingBefore = 6
                style.paragraphSpacing = 6
                attrs[.paragraphStyle] = style
            }
            for run in inlineRuns(line) {
                attrs[.font] = font(bold: bold || run.bold, italic: italic || run.italic, size: size)
                result.append(NSAttributedString(string: run.text, attributes: attrs))
            }
            if i < lines.count - 1 {
                attrs[.font] = font(bold: bold, italic: italic, size: size)
                result.append(NSAttributedString(string: "\n", attributes: attrs))
            }
        }
        return result
    }

    private static let inline = try! NSRegularExpression(
        pattern: #"(\*\*\*|\*\*|\*)(?=[^\s*])([^*]+?)(?<=[^\s*])\1(?!\*)"#
    )

    private static func inlineRuns(_ line: String) -> [(text: String, bold: Bool, italic: Bool)] {
        let ns = line as NSString
        var runs: [(text: String, bold: Bool, italic: Bool)] = []
        var position = 0
        for m in inline.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
            if m.range.location > position {
                runs.append((ns.substring(with: NSRange(location: position, length: m.range.location - position)), false, false))
            }
            let marks = m.range(at: 1).length
            runs.append((ns.substring(with: m.range(at: 2)), marks >= 2, marks != 2))
            position = NSMaxRange(m.range)
        }
        if position < ns.length { runs.append((ns.substring(from: position), false, false)) }
        return runs
    }
}
