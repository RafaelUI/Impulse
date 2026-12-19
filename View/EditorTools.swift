import SwiftUI
import AppKit

// MARK: - Инструменты редактора (центральная группа тулбара)
//
// Спецсимволы · цитата · контрольный список | скачать как TXT.
// Видна только когда открыта глава или сцена.

struct EditorToolsGroup: View {
    /// Текст для экспорта берётся в момент нажатия — всегда актуальный.
    let exportText: () -> String
    let exportName: String

    @State private var showCharacters = false
    @State private var target = TextTarget()

    var body: some View {
        GlassToolbarGroup {
            Button {
                // Запоминаем редактор ДО открытия поповера: поповер может забрать фокус.
                target.view = EditorTarget.current()
                showCharacters = true
            } label: {
                GlassToolbarIcon("character.textbox", isActive: showCharacters, size: 36, glass: false)
            }
            .buttonStyle(PressButtonStyle())
            .help("Спецсимволы")
            .popover(isPresented: $showCharacters, arrowEdge: .bottom) {
                SpecialCharactersGrid { insert($0) }
            }

            Button {
                EditorTarget.editor()?.toggleQuote()
            } label: {
                GlassToolbarIcon("text.quote", size: 36, glass: false)
            }
            .buttonStyle(PressButtonStyle())
            .help("Цитата")

            Button {
                EditorTarget.editor()?.toggleChecklist()
            } label: {
                GlassToolbarIcon("checklist", size: 36, glass: false)
            }
            .buttonStyle(PressButtonStyle())
            .help("Контрольный список")

            Rectangle()
                .fill(Theme.Palette.border)
                .frame(width: 1, height: 16)
                .padding(.horizontal, Theme.Spacing.xxs)

            Button {
                ExportService.exportPlainText(exportText(), suggestedName: exportName)
            } label: {
                GlassToolbarIcon("square.and.arrow.down", size: 36, glass: false)
            }
            .buttonStyle(PressButtonStyle())
            .help("Скачать как TXT")
        }
    }

    private func insert(_ symbol: String) {
        guard let view = target.view ?? EditorTarget.current() else { return }
        view.window?.makeFirstResponder(view)
        view.insertText(symbol, replacementRange: view.selectedRange())
    }
}

/// Слабая ссылка на редактор, в который вставлять символы.
final class TextTarget {
    weak var view: NSTextView?
}

// MARK: - Сетка спецсимволов

struct SpecialCharactersGrid: View {
    let onPick: (String) -> Void

    private static let punctuation = ["—", "«", "»", "…", "§", "№", "†", "‡", "⁂", "❧", "★", "♫", "✂"]
    private static let numbers     = ["➊", "➋", "➌", "➍", "➎", "➏", "➐", "➑", "➒", "➓"]

    private let columns = Array(repeating: GridItem(.fixed(40), spacing: Theme.Spacing.xxs), count: 5)

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            grid(Self.punctuation)
            Rectangle().fill(Theme.Palette.border).frame(height: 1)
            grid(Self.numbers)
        }
        .padding(Theme.Spacing.s)
    }

    private func grid(_ symbols: [String]) -> some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: Theme.Spacing.xxs) {
            ForEach(symbols, id: \.self) { symbol in
                SymbolCell(symbol: symbol) { onPick(symbol) }
            }
        }
    }
}

private struct SymbolCell: View {
    let symbol: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(verbatim: symbol)
                .font(.system(size: 20, design: .serif))
                .foregroundStyle(Theme.Palette.textPrimary)
                .frame(width: 40, height: 40)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.small + 2, style: .continuous)
                        .fill(isHovered ? Theme.Palette.accent.opacity(0.15) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(PressButtonStyle(scale: 0.9))
        .onHover { isHovered = $0 }
    }
}

// MARK: - Поиск активного редактора

enum EditorTarget {
    /// Куда вставлять символы: поле с фокусом (в т.ч. заметки), иначе редактор главы.
    static func current() -> NSTextView? {
        let window = NSApp.keyWindow ?? NSApp.mainWindow
        if let tv = window?.firstResponder as? NSTextView, tv.isEditable { return tv }
        return findEditor(in: window?.contentView)
    }

    /// Что форматировать (цитата, чек-лист): только основной редактор текста.
    static func editor() -> ImpulseTextView? {
        let window = NSApp.keyWindow ?? NSApp.mainWindow
        if let tv = window?.firstResponder as? ImpulseTextView { return tv }
        return findEditor(in: window?.contentView)
    }

    private static func findEditor(in view: NSView?) -> ImpulseTextView? {
        guard let view, !view.isHiddenOrHasHiddenAncestor else { return nil }
        if let tv = view as? ImpulseTextView, tv.isEditable { return tv }
        for sub in view.subviews {
            if let found = findEditor(in: sub) { return found }
        }
        return nil
    }
}

// MARK: - Цитата и контрольный список

extension NSTextView {

    static let quoteIndent: CGFloat = 28
    static let uncheckedMark = "☐"
    static let checkedMark   = "☑"

    // MARK: Цитата — стиль абзаца: отступ слева + курсив.
    // Хранится в RTF как обычный отступ, поэтому переживает сохранение.

    func toggleQuote() {
        guard let storage = textStorage else { return }
        let str = string as NSString
        let range = str.paragraphRange(for: selectedRange())
        let makeQuote = !isQuoteParagraph(at: range.location)
        let manager = NSFontManager.shared

        if range.length > 0, shouldChangeText(in: range, replacementString: nil) {
            storage.beginEditing()
            storage.enumerateAttribute(.paragraphStyle, in: range) { value, r, _ in
                let style = ((value as? NSParagraphStyle) ?? .default).mutableCopy() as! NSMutableParagraphStyle
                Self.configure(style, quote: makeQuote)
                storage.addAttribute(.paragraphStyle, value: style, range: r)
            }
            storage.enumerateAttribute(.font, in: range) { value, r, _ in
                guard let font = value as? NSFont else { return }
                let newFont = makeQuote
                    ? manager.convert(font, toHaveTrait: .italicFontMask)
                    : manager.convert(font, toNotHaveTrait: .italicFontMask)
                storage.addAttribute(.font, value: newFont, range: r)
            }
            storage.endEditing()
            didChangeText()
        }

        // Чтобы новый текст в пустой строке тоже стал (или перестал быть) цитатой
        let typingStyle = ((typingAttributes[.paragraphStyle] as? NSParagraphStyle) ?? .default)
            .mutableCopy() as! NSMutableParagraphStyle
        Self.configure(typingStyle, quote: makeQuote)
        typingAttributes[.paragraphStyle] = typingStyle
        if let font = typingAttributes[.font] as? NSFont {
            typingAttributes[.font] = makeQuote
                ? manager.convert(font, toHaveTrait: .italicFontMask)
                : manager.convert(font, toNotHaveTrait: .italicFontMask)
        }
    }

    private func isQuoteParagraph(at location: Int) -> Bool {
        let style: NSParagraphStyle?
        if let storage = textStorage, storage.length > 0 {
            style = storage.attribute(.paragraphStyle, at: min(location, storage.length - 1),
                                      effectiveRange: nil) as? NSParagraphStyle
        } else {
            style = typingAttributes[.paragraphStyle] as? NSParagraphStyle
        }
        return style?.headIndent == Self.quoteIndent && style?.firstLineHeadIndent == Self.quoteIndent
    }

    private static func configure(_ style: NSMutableParagraphStyle, quote: Bool) {
        style.headIndent          = quote ? quoteIndent : 0
        style.firstLineHeadIndent = quote ? quoteIndent : 0
        style.paragraphSpacingBefore = quote ? 6 : 0
        style.paragraphSpacing       = quote ? 6 : 0
    }

    // MARK: Контрольный список — строки, начинающиеся с «☐ » / «☑ ».
    // Это обычный текст: сохраняется в RTF, находится поиском, попадает в TXT.

    func toggleChecklist() {
        guard let storage = textStorage else { return }
        let str = string as NSString
        let full = str.paragraphRange(for: selectedRange())

        var paragraphs: [NSRange] = []
        str.enumerateSubstrings(in: full, options: [.byParagraphs, .substringNotRequired]) { _, r, _, _ in
            paragraphs.append(r)
        }
        if paragraphs.isEmpty { paragraphs = [NSRange(location: full.location, length: 0)] }

        let removing = paragraphs.allSatisfy { hasChecklistMarker(at: $0.location) }
        var ranges: [NSValue] = []
        var strings: [String] = []
        for p in paragraphs {
            if removing {
                ranges.append(NSValue(range: NSRange(location: p.location, length: 2)))
                strings.append("")
            } else if !hasChecklistMarker(at: p.location) {
                ranges.append(NSValue(range: NSRange(location: p.location, length: 0)))
                strings.append(Self.uncheckedMark + " ")
            }
        }
        guard !ranges.isEmpty,
              shouldChangeText(inRanges: ranges, replacementStrings: strings) else { return }

        storage.beginEditing()
        for (value, text) in zip(ranges, strings).reversed() {
            let r = value.rangeValue
            let attrs = r.location < storage.length
                ? storage.attributes(at: r.location, effectiveRange: nil)
                : typingAttributes
            storage.replaceCharacters(in: r, with: NSAttributedString(string: text, attributes: attrs))
        }
        storage.endEditing()
        didChangeText()
    }

    func hasChecklistMarker(at location: Int) -> Bool {
        let str = string as NSString
        guard location + 2 <= str.length else { return false }
        let prefix = str.substring(with: NSRange(location: location, length: 2))
        return prefix == Self.uncheckedMark + " " || prefix == Self.checkedMark + " "
    }
}
