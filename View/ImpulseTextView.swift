import AppKit

// MARK: - ImpulseTextView
//
// NSTextView для RichTextEditor. Главное отличие — вставка.
//
// Проблема: редактор богатый (isRichText), поэтому текст из браузера, Word, Telegram и т.п.
// приходит со СВОИМИ атрибутами (шрифт ~12 pt, чёрный цвет). Они перекрывают typingAttributes,
// поэтому «задать кремовый цвет и размер для набора» на вставку не влияет.
//
// Решение: вставляем как есть, затем сразу приводим вставленный фрагмент к виду редактора:
// шрифт → гарнитура и размер редактора (жирный/курсив сохраняются), цвет → цвет текста
// редактора, фон → убираем. Вставка и приведение — один шаг отмены (⌘Z).
//
// Текст, скопированный из самого редактора, не трогаем: иначе заголовки (22 pt) потеряли бы размер.

extension NSPasteboard.PasteboardType {
    /// Метка «эти данные скопированы из редактора Impulse».
    static let impulseInternal = NSPasteboard.PasteboardType("com.impulseleap.impulse.rich-text")
}

final class ImpulseTextView: NSTextView {

    /// Основной шрифт и цвет редактора — выставляет RichTextEditor.
    var bodyFont: NSFont = .systemFont(ofSize: 17)
    var bodyColor: NSColor = .labelColor

    // MARK: Колонка текста, название и подсказка
    //
    // Название лежит внутри прокрутки, над первой строкой, и уезжает вместе с текстом.
    // Это отдельная надпись, а не часть документа: в RTF, поиск и экспорт она не попадает.

    struct ColumnLayout: Equatable {
        /// Наименьший отступ по бокам.
        var side: CGFloat = 0
        var top: CGFloat = 0
        /// Наибольшая ширина строки; лишнее место делится поровну слева и справа.
        var columnWidth: CGFloat? = nil
        var title: String? = nil
        var placeholder: String? = nil
        var fontSize: CGFloat = 17
    }

    var columnLayout = ColumnLayout() {
        didSet {
            guard columnLayout != oldValue else { return }
            updateLabels()
            layoutColumn()
        }
    }

    private var titleLabel: NSTextField?
    private var placeholderLabel: NSTextField?

    private func updateLabels() {
        titleLabel = label(titleLabel, text: columnLayout.title,
                           size: columnLayout.fontSize * 1.6, color: NSColor(named: "PrimaryText"))
        placeholderLabel = label(placeholderLabel, text: columnLayout.placeholder,
                                 size: columnLayout.fontSize, color: NSColor(named: "SecondaryText"))
        updatePlaceholder()
    }

    private func label(_ existing: NSTextField?, text: String?, size: CGFloat, color: NSColor?) -> NSTextField? {
        guard let text else {
            existing?.removeFromSuperview()
            return nil
        }
        let field = existing ?? NSTextField(wrappingLabelWithString: "")
        field.isSelectable = false
        field.stringValue = text
        field.font = NSFont(name: "Georgia", size: size) ?? .systemFont(ofSize: size)
        field.textColor = color ?? .labelColor
        if field.superview !== self { addSubview(field) }
        return field
    }

    func updatePlaceholder() {
        placeholderLabel?.isHidden = !string.isEmpty
    }

    override func didChangeText() {
        super.didChangeText()
        updatePlaceholder()
    }

    override func setFrameSize(_ newSize: NSSize) {
        let oldWidth = frame.width
        super.setFrameSize(newSize)
        // Высота меняется при каждом наборе строки, а колонка зависит только от ширины
        if frame.width != oldWidth { layoutColumn() }
    }

    private func layoutColumn() {
        var side = columnLayout.side
        if let columnWidth = columnLayout.columnWidth {
            side = max(side, ((bounds.width - columnWidth) / 2).rounded(.down))
        }
        let textLeft = side + (textContainer?.lineFragmentPadding ?? 0)
        let textWidth = max(bounds.width - textLeft * 2, 0)
        var top = columnLayout.top

        // У NSTextField свои 2 pt по бокам — сдвигаем, чтобы буквы встали ровно над текстом
        func place(_ field: NSTextField, y: CGFloat) -> CGFloat {
            let width = textWidth + 4
            let fit = NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)
            let height = ceil(field.cell?.cellSize(forBounds: fit).height ?? 0)
            field.frame = NSRect(x: textLeft - 2, y: y, width: width, height: height)
            return height
        }

        if let titleLabel, textWidth > 0 {
            let titleTop: CGFloat = 40
            top = titleTop + place(titleLabel, y: titleTop) + 20
        }
        if let placeholderLabel, textWidth > 0 {
            _ = place(placeholderLabel, y: top)
        }

        let inset = NSSize(width: side, height: top)
        if textContainerInset != inset { textContainerInset = inset }
    }

    // MARK: Контрольный список

    /// Клик по «☐»/«☑» в начале строки переключает отметку.
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 1, toggleCheckbox(at: convert(event.locationInWindow, from: nil)) {
            return
        }
        super.mouseDown(with: event)
    }

    private func toggleCheckbox(at point: NSPoint) -> Bool {
        // Клик по названию над текстом — не клик по первой строке
        guard point.y >= textContainerOrigin.y else { return false }
        let index = characterIndexForInsertion(at: point)
        let str = string as NSString
        for c in [index, index - 1] where c >= 0 && c < str.length {
            let r = NSRange(location: c, length: 1)
            let ch = str.substring(with: r)
            guard ch == Self.uncheckedMark || ch == Self.checkedMark,
                  str.paragraphRange(for: NSRange(location: c, length: 0)).location == c else { continue }
            let replacement = ch == Self.uncheckedMark ? Self.checkedMark : Self.uncheckedMark
            if shouldChangeText(in: r, replacementString: replacement) {
                textStorage?.replaceCharacters(in: r, with: replacement)
                didChangeText()
            }
            return true
        }
        return false
    }

    /// Enter в строке списка добавляет новый пункт; Enter в пустом пункте завершает список.
    override func insertNewline(_ sender: Any?) {
        let str = string as NSString
        let selection = selectedRange()
        let paragraph = str.paragraphRange(for: NSRange(location: selection.location, length: 0))
        guard selection.length == 0, hasChecklistMarker(at: paragraph.location) else {
            super.insertNewline(sender)
            return
        }
        let content = str.substring(with: paragraph).trimmingCharacters(in: .whitespacesAndNewlines)
        if content == Self.uncheckedMark || content == Self.checkedMark {
            let markerRange = NSRange(location: paragraph.location, length: 2)
            if shouldChangeText(in: markerRange, replacementString: "") {
                textStorage?.replaceCharacters(in: markerRange, with: "")
                didChangeText()
            }
            return
        }
        super.insertNewline(sender)
        insertText(Self.uncheckedMark + " ", replacementRange: selectedRange())
    }

    // MARK: Копирование — помечаем свои данные

    override func copy(_ sender: Any?) {
        let hadSelection = selectedRange().length > 0
        super.copy(sender)
        if hadSelection { markPasteboardAsInternal() }
    }

    override func cut(_ sender: Any?) {
        let hadSelection = selectedRange().length > 0
        super.cut(sender)
        if hadSelection { markPasteboardAsInternal() }
    }

    private func markPasteboardAsInternal() {
        let board = NSPasteboard.general
        board.addTypes([.impulseInternal], owner: nil)
        board.setData(Data([1]), forType: .impulseInternal)
    }

    // MARK: Вставка

    override func paste(_ sender: Any?) {
        performPaste { super.paste(sender) }
    }

    override func pasteAsRichText(_ sender: Any?) {
        performPaste { super.pasteAsRichText(sender) }
    }

    private func performPaste(_ action: () -> Void) {
        let isInternal = NSPasteboard.general.types?.contains(.impulseInternal) == true
        let selection = selectedRange()
        let oldLength = textStorage?.length ?? 0

        undoManager?.beginUndoGrouping()
        action()
        if !isInternal {
            normalizePasted(selection: selection, oldLength: oldLength)
        }
        undoManager?.endUndoGrouping()
    }

    /// Приводит только что вставленный фрагмент к виду редактора.
    private func normalizePasted(selection: NSRange, oldLength: Int) {
        guard let storage = textStorage else { return }

        // Вставка заменила выделение (selection.length) на новый текст
        let insertedLength = storage.length - (oldLength - selection.length)
        guard insertedLength > 0 else { return }
        let range = NSRange(location: selection.location, length: insertedLength)
        guard NSMaxRange(range) <= storage.length else { return }

        // shouldChangeText/didChangeText — чтобы изменение попало в undo и в сохранение
        guard shouldChangeText(in: range, replacementString: nil) else { return }

        let manager = NSFontManager.shared
        let family = bodyFont.familyName
        let size = bodyFont.pointSize

        storage.beginEditing()
        // value == nil у кусков без шрифта — им тоже ставим шрифт редактора
        storage.enumerateAttribute(.font, in: range) { value, runRange, _ in
            var font = (value as? NSFont) ?? bodyFont
            if let family, font.familyName != family {
                font = manager.convert(font, toFamily: family)   // жирный / курсив сохраняются
            }
            font = manager.convert(font, toSize: size)
            storage.addAttribute(.font, value: font, range: runRange)
        }
        storage.addAttribute(.foregroundColor, value: bodyColor, range: range)
        storage.removeAttribute(.backgroundColor, range: range)   // белая «плашка» из браузера
        storage.endEditing()
        didChangeText()

        // Дальше печатаем в стиле вставленного (уже приведённого) конца, а не в чужом
        let last = NSMaxRange(range) - 1
        if last >= 0 {
            var attrs = storage.attributes(at: last, effectiveRange: nil)
            attrs[.foregroundColor] = bodyColor
            typingAttributes = attrs
        }
    }
}
