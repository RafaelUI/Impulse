import AppKit

// MARK: - DOCX с оформлением
//
// Минимальный документ Office Open XML: курсив, жирный, подчёркивание, цитаты и заголовки.
// Главы — «Заголовок 1», поэтому в Word, Pages и Google Docs работает навигация и оглавление.

struct DocxDocument {

    enum Style: String {
        case body = "Normal"
        case heading1 = "Heading1"      // глава, с новой страницы
        case heading2 = "Heading2"
        case heading3 = "Heading3"
        case quote = "Quote"

        /// Размер заголовка в половинах пункта; nil — обычный текст.
        var headingSize: Int? {
            switch self {
            case .heading1: return 36
            case .heading2: return 30
            case .heading3: return 26
            case .body, .quote: return nil
            }
        }
    }

    private var paragraphs: [String] = []

    mutating func add(_ text: String, style: Style) {
        paragraphs.append(Self.paragraph(Self.run(text, style: style), style: style))
    }

    /// Текст главы. RTF берётся, только если он совпадает с обычной копией текста:
    /// по ней работают поиск и остальные форматы, расходиться они не должны.
    mutating func add(rtf: Data, plain: String) {
        let text: NSAttributedString
        if !rtf.isEmpty, let rich = NSAttributedString(rtf: rtf, documentAttributes: nil), rich.string == plain {
            text = rich
        } else {
            text = NSAttributedString(string: plain)
        }
        let body = TextScale.bodySize(in: text, current: 17)
        let string = text.string as NSString
        var ranges: [NSRange] = []
        string.enumerateSubstrings(in: NSRange(location: 0, length: string.length),
                                   options: [.byParagraphs, .substringNotRequired]) { _, range, _, _ in
            ranges.append(range)
        }
        paragraphs += ranges.map { Self.paragraph(text, $0, body: body) }
    }

    private static func paragraph(_ text: NSAttributedString, _ range: NSRange, body: CGFloat) -> String {
        guard range.length > 0 else { return paragraph("", style: .body) }
        let indent = (text.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle)?
            .headIndent ?? 0
        var style: Style = indent > 0 ? .quote : .body
        if let font = text.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont {
            switch TextScale.level(of: font, body: body) {
            case .heading:    style = .heading2
            case .subheading: style = .heading3
            case .body:       break
            }
        }
        var runs = ""
        text.enumerateAttributes(in: range) { attributes, part, _ in
            let traits = (attributes[.font] as? NSFont)?.fontDescriptor.symbolicTraits ?? []
            runs += run((text.string as NSString).substring(with: part), style: style,
                        bold: traits.contains(.bold), italic: traits.contains(.italic),
                        underline: (attributes[.underlineStyle] as? Int ?? 0) != 0)
        }
        return paragraph(runs, style: style)
    }

    private static func paragraph(_ runs: String, style: Style) -> String {
        let properties = style == .body ? "" : "<w:pPr><w:pStyle w:val=\"\(style.rawValue)\"/></w:pPr>"
        return "<w:p>\(properties)\(runs)</w:p>"
    }

    private static func run(_ text: String, style: Style, bold: Bool = false, italic: Bool = false,
                            underline: Bool = false) -> String {
        guard !text.isEmpty else { return "" }
        // Вид заголовка повторяем и здесь: TextEdit и сам импорт Impulse не читают его из стилей.
        // Порядок свойств задан форматом.
        var properties = ""
        if bold || style.headingSize != nil { properties += "<w:b/>" }
        if italic { properties += "<w:i/>" }
        if let size = style.headingSize { properties += "<w:sz w:val=\"\(size)\"/>" }
        if underline { properties += "<w:u w:val=\"single\"/>" }
        var content = ""
        var plain = ""
        func flush() {
            if !plain.isEmpty { content += "<w:t xml:space=\"preserve\">\(plain)</w:t>" }
            plain = ""
        }
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": plain += "&amp;"
            case "<": plain += "&lt;"
            case ">": plain += "&gt;"
            case "\t": flush(); content += "<w:tab/>"
            case "\n", "\r", "\u{2028}", "\u{2029}": flush(); content += "<w:br/>"
            // Остальные управляющие символы и вложения в XML запрещены или бессмысленны
            case _ where scalar.value < 0x20 || (0x7F...0x9F).contains(scalar.value)
                || [0xFFFC, 0xFFFE, 0xFFFF].contains(scalar.value): break
            default: plain.unicodeScalars.append(scalar)
            }
        }
        flush()
        return "<w:r>\(properties.isEmpty ? "" : "<w:rPr>\(properties)</w:rPr>")\(content)</w:r>"
    }

    // MARK: Файлы внутри .docx

    var entries: [(path: String, data: Data)] {
        let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        let word = "xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\""
        let relations = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        let types = "application/vnd.openxmlformats-officedocument.wordprocessingml"
        let files = [
            ("[Content_Types].xml", """
                <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\
                <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
                <Default Extension="xml" ContentType="application/xml"/>\
                <Override PartName="/word/document.xml" ContentType="\(types).document.main+xml"/>\
                <Override PartName="/word/styles.xml" ContentType="\(types).styles+xml"/></Types>
                """),
            ("_rels/.rels", """
                <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
                <Relationship Id="rId1" Type="\(relations)/officeDocument" Target="word/document.xml"/></Relationships>
                """),
            ("word/_rels/document.xml.rels", """
                <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
                <Relationship Id="rId1" Type="\(relations)/styles" Target="styles.xml"/></Relationships>
                """),
            ("word/styles.xml", "<w:styles \(word)>" + Self.styles + "</w:styles>"),
            // A4, поля 2,5 см
            ("word/document.xml", "<w:document \(word)><w:body>" + paragraphs.joined()
                + "<w:sectPr><w:pgSz w:w=\"11906\" w:h=\"16838\"/><w:pgMar w:top=\"1417\" w:right=\"1417\" "
                + "w:bottom=\"1417\" w:left=\"1417\" w:header=\"708\" w:footer=\"708\" w:gutter=\"0\"/></w:sectPr>"
                + "</w:body></w:document>"),
        ]
        return files.map { ($0.0, Data((head + $0.1).utf8)) }
    }

    private static let styles: String = {
        func heading(_ level: Int, size: Int, before: Int, newPage: Bool = false) -> String {
            """
            <w:style w:type="paragraph" w:styleId="Heading\(level)"><w:name w:val="heading \(level)"/>\
            <w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/>\
            <w:pPr><w:keepNext/>\(newPage ? "<w:pageBreakBefore/>" : "")\
            <w:spacing w:before="\(before)" w:after="240"/><w:outlineLvl w:val="\(level - 1)"/></w:pPr>\
            <w:rPr><w:b/><w:sz w:val="\(size)"/></w:rPr></w:style>
            """
        }
        return """
            <w:docDefaults><w:rPrDefault><w:rPr>\
            <w:rFonts w:ascii="Georgia" w:hAnsi="Georgia" w:eastAsia="Georgia" w:cs="Georgia"/><w:sz w:val="24"/>\
            </w:rPr></w:rPrDefault><w:pPrDefault><w:pPr><w:spacing w:line="300" w:lineRule="auto"/></w:pPr></w:pPrDefault>\
            </w:docDefaults>\
            <w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:qFormat/></w:style>
            """
            + heading(1, size: Style.heading1.headingSize ?? 36, before: 0, newPage: true)
            + heading(2, size: Style.heading2.headingSize ?? 30, before: 240)
            + heading(3, size: Style.heading3.headingSize ?? 26, before: 240)
            + """
            <w:style w:type="paragraph" w:styleId="Quote"><w:name w:val="Quote"/><w:basedOn w:val="Normal"/><w:qFormat/>\
            <w:pPr><w:ind w:left="567"/></w:pPr></w:style>
            """
    }()
}
