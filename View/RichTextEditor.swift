import SwiftUI
import AppKit

// MARK: - RichTextEditor
//
// NSViewRepresentable wrapping NSTextView with RTF storage.
// Stores formatted text as RTF Data; also keeps a plain-text
// mirror updated on every change for search and export.

struct RichTextEditor: NSViewRepresentable {

    /// RTF data binding (what gets persisted in SwiftData)
    @Binding var rtfData: Data
    /// Plain-text mirror binding (for search / export / word count)
    @Binding var plainText: String

    var fontSize: Double
    var horizontalPadding: Double
    var topPadding: Double
    /// Наибольшая ширина строки. nil — текст занимает всё место между отступами.
    var columnWidth: Double? = nil
    /// Название над текстом (не входит в сам текст).
    var title: String? = nil
    /// Подсказка в пустом редакторе.
    var placeholder: String? = nil
    /// Чей это текст: глава или вариация сцены. Если тот же текст открыт в двух окнах,
    /// по нему редакторы узнают о правках друг друга.
    var documentID: UUID? = nil
    /// Поисковый запрос из тулбара — подсвечивает совпадения в тексте
    var searchQuery: String = ""
    /// Показать это место текста; выполняется один раз, затем вызывается onJumped.
    var jump: TextJump? = nil
    var onJumped: () -> Void = {}
    /// Позиция курсора. nil — никому не нужна.
    var onCursorMove: ((Int) -> Void)? = nil

    // MARK: makeNSView

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = ImpulseTextView.scrollableTextView()

        guard let textView = scrollView.documentView as? NSTextView else {
            return scrollView
        }

        textView.delegate = context.coordinator
        textView.isRichText = true
        textView.allowsUndo = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.usesFontPanel = true
        textView.usesRuler = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = true
        textView.isContinuousSpellCheckingEnabled = true
        textView.backgroundColor = .clear
        textView.drawsBackground = false
        applyLayout(to: textView)

        scrollView.backgroundColor = .clear
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true

        applyFont(to: textView)
        loadContent(into: textView)
        (textView as? ImpulseTextView)?.updatePlaceholder()
        context.coordinator.appliedFontSize = fontSize
        context.coordinator.attach(textView, documentID: documentID)

        return scrollView
    }

    // MARK: updateNSView

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }

        // Update font when settings change
        // Сравнивать с textView.font нельзя: это шрифт первой буквы, а глава может
        // начинаться с заголовка
        if context.coordinator.appliedFontSize != fontSize {
            context.coordinator.appliedFontSize = fontSize
            applyFont(to: textView)
        }

        applyLayout(to: textView)

        // NOTE: содержимое НЕ перезагружаем по сравнению RTF-байтов.
        // Сериализация RTF не идемпотентна (цветовые таблицы / нормализация
        // атрибутов), из-за чего любое сравнение почти всегда давало "не равно"
        // и триггерило перезагрузку, которая «запекала» чёрный цвет и сбрасывала
        // шрифты. Идентичность документа теперь задаётся через .id(chapter.id)
        // на уровне SwiftUI: при смене главы создаётся свежий NSTextView и
        // makeNSView -> loadContent отрабатывает заново.

        // Обновляем подсветку поискового запроса если он изменился
        if context.coordinator.lastHighlightedQuery != searchQuery {
            context.coordinator.lastHighlightedQuery = searchQuery
            applyHighlight(to: textView, query: searchQuery)
        }

        context.coordinator.onCursorMove = onCursorMove
        if let jump, context.coordinator.lastJumpID != jump.id {
            context.coordinator.lastJumpID = jump.id
            let onJumped = onJumped
            // Следующий проход: у только что созданного редактора ещё нет окна и размера
            DispatchQueue.main.async { [weak textView] in
                if let textView { Self.show(jump, in: textView) }
                onJumped()
            }
        }
    }

    private static func show(_ jump: TextJump, in textView: NSTextView) {
        guard let range = jump.currentRange(in: textView.string) else { return }
        textView.window?.makeFirstResponder(textView)
        // Курсор в начало, а не выделение: иначе первая же буква стёрла бы отрывок
        textView.setSelectedRange(NSRange(location: range.location, length: 0))
        textView.scrollRangeToVisible(range)
        textView.showFindIndicator(for: range)
    }

    // MARK: makeCoordinator

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    // MARK: - Helpers

    /// Ширина колонки, при которой в строке около 70 знаков — удобно для долгого чтения.
    /// Растёт вместе со шрифтом, поэтому число знаков почти не меняется.
    static func comfortableWidth(fontSize: Double) -> Double { fontSize * 36 + 10 }

    private func applyLayout(to textView: NSTextView) {
        (textView as? ImpulseTextView)?.columnLayout = ImpulseTextView.ColumnLayout(
            side: horizontalPadding,
            top: topPadding,
            columnWidth: columnWidth.map { CGFloat($0) },
            title: title,
            placeholder: placeholder,
            fontSize: fontSize
        )
    }

    private func applyHighlight(to textView: NSTextView, query: String) {
        guard let storage = textView.textStorage else { return }
        let fullRange = NSRange(location: 0, length: storage.length)

        storage.beginEditing()
        // Сначала убираем все предыдущие подсветки
        storage.removeAttribute(.backgroundColor, range: fullRange)

        let trimmed = query.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty {
            let text = storage.string as NSString
            var searchStart = 0
            while searchStart < storage.length {
                let range = text.range(
                    of: trimmed,
                    options: [.caseInsensitive, .diacriticInsensitive],
                    range: NSRange(location: searchStart, length: storage.length - searchStart)
                )
                guard range.location != NSNotFound else { break }
                storage.addAttribute(
                    .backgroundColor,
                    value: NSColor(named: "AccentColor")?.withAlphaComponent(0.35) ?? NSColor.yellow.withAlphaComponent(0.4),
                    range: range
                )
                searchStart = range.location + max(range.length, 1)
            }
        }
        storage.endEditing()
    }

    private func applyFont(to textView: NSTextView) {
        let font = NSFont(name: "Georgia", size: fontSize)
            ?? NSFont.systemFont(ofSize: fontSize)

        // Apply to entire storage if not empty
        if let storage = textView.textStorage, storage.length > 0 {
            let oldBody = TextScale.bodySize(in: storage, current: font.pointSize)
            storage.beginEditing()
            storage.enumerateAttribute(.font,
                                       in: NSRange(location: 0, length: storage.length)) { existingFont, range, _ in
                guard let existingFont = existingFont as? NSFont else { return }
                // Жирный, курсив и уровень заголовка сохраняются, меняется масштаб
                let level = TextScale.level(of: existingFont, body: oldBody)
                let newFont = NSFontManager.shared.convert(existingFont,
                                                           toSize: TextScale.size(level, body: font.pointSize))
                storage.addAttribute(.font, value: newFont, range: range)
            }
            storage.endEditing()
        }
        textView.typingAttributes[.font] = font
        // Шрифт, к которому приводится вставленный текст
        (textView as? ImpulseTextView)?.bodyFont = font
    }

    /// Цвет текста редактора. Динамический системный/ассетный цвет, который
    /// следует за светлой/тёмной темой. Намеренно НЕ хранится в RTF —
    /// применяется только для отображения (см. applyTextColor / textDidChange).
    private var displayTextColor: NSColor {
        NSColor(named: "PrimaryText") ?? .labelColor
    }

    /// Принудительно проставляет цвет текста по всему содержимому и в
    /// typingAttributes. Без этого RTF round-trip терял цвет и текст
    /// становился чёрным (невидимым на тёмном фоне редактора).
    private func applyTextColor(to textView: NSTextView) {
        let color = displayTextColor
        if let storage = textView.textStorage, storage.length > 0 {
            storage.beginEditing()
            storage.addAttribute(.foregroundColor, value: color,
                                 range: NSRange(location: 0, length: storage.length))
            storage.endEditing()
        }
        textView.typingAttributes[.foregroundColor] = color
        textView.insertionPointColor = color
        // Цвет, к которому приводится вставленный текст
        (textView as? ImpulseTextView)?.bodyColor = color
    }

    private func loadContent(into textView: NSTextView) {
        if !rtfData.isEmpty,
           let attrStr = NSAttributedString(rtf: rtfData, documentAttributes: nil) {
            // Restore text, then re-apply font size (RTF stores its own fonts)
            textView.textStorage?.setAttributedString(attrStr)
            applyFont(to: textView)
        } else if !plainText.isEmpty {
            // Migration path: existing plain text, no RTF yet
            let font = NSFont(name: "Georgia", size: fontSize)
                ?? NSFont.systemFont(ofSize: fontSize)
            let attrStr = NSAttributedString(
                string: plainText,
                attributes: [.font: font]
            )
            textView.textStorage?.setAttributedString(attrStr)
        } else {
            textView.string = ""
        }
        // Цвет применяем поверх любого загруженного контента (и пустого тоже).
        applyTextColor(to: textView)
    }

    // MARK: - Coordinator

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: RichTextEditor
        var isEditing = false
        var lastHighlightedQuery: String = ""
        var lastJumpID: UUID? = nil
        var appliedFontSize: Double = 0
        var onCursorMove: ((Int) -> Void)? = nil

        init(_ parent: RichTextEditor) {
            self.parent = parent
        }

        // MARK: Один текст в двух окнах
        //
        // Редактор читает текст при создании, а при правке записывает его целиком. Без обмена
        // второе окно держало бы старый текст и первой же буквой стирало написанное в первом.

        private static let didEdit = Notification.Name("RichTextEditor.didEdit")
        private weak var textView: NSTextView?
        private var documentID: UUID?
        private var isStale = false
        private var refreshTask: Task<Void, Never>?

        func attach(_ textView: NSTextView, documentID: UUID?) {
            self.textView = textView
            self.documentID = documentID
            let center = NotificationCenter.default
            for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
                center.addObserver(self, selector: #selector(didUndo), name: name, object: nil)
            }
            guard documentID != nil else { return }
            center.addObserver(self, selector: #selector(otherDidEdit), name: Self.didEdit, object: nil)
            center.addObserver(self, selector: #selector(windowBecameKey), name: NSWindow.didBecomeKeyNotification, object: nil)
        }

        /// При ⌘Z и ⇧⌘Z NSTextView меняет текст, но textDidChange не присылает: без этого отмена
        /// оставалась только на экране, и после перехода в другую главу отменённое возвращалось.
        @objc private func didUndo(_ note: Notification) {
            guard let textView, let manager = textView.undoManager, note.object as? UndoManager === manager,
                  textView.window?.firstResponder === textView else { return }
            textView.didChangeText()
        }

        private func announceEdit() {
            guard let documentID else { return }
            NotificationCenter.default.post(name: Self.didEdit, object: self, userInfo: ["id": documentID])
        }

        @objc private func otherDidEdit(_ note: Notification) {
            guard let sender = note.object as? Coordinator, sender !== self,
                  note.userInfo?["id"] as? UUID == documentID else { return }
            isStale = true
            // Пока там печатают, обновляемся с паузой: длинную главу незачем перестраивать на каждую букву
            refreshTask?.cancel()
            refreshTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                self?.refreshIfStale()
            }
        }

        /// Перешли в это окно: показываем свежий текст сразу, до первого нажатия клавиши.
        @objc private func windowBecameKey(_ note: Notification) {
            if note.object as? NSWindow === textView?.window { refreshIfStale() }
        }

        private func refreshIfStale() {
            guard isStale, let textView else { return }
            isStale = false
            refreshTask?.cancel()
            let selection = textView.selectedRange()
            let scroll = textView.enclosingScrollView?.contentView
            let origin = scroll?.bounds.origin

            var editor = parent
            editor.fontSize = appliedFontSize
            editor.loadContent(into: textView)
            (textView as? ImpulseTextView)?.updatePlaceholder()

            let length = (textView.string as NSString).length
            let start = min(selection.location, length)
            textView.setSelectedRange(NSRange(location: start, length: min(selection.length, length - start)))
            if let scroll, let origin {
                scroll.scroll(to: origin)
                textView.enclosingScrollView?.reflectScrolledClipView(scroll)
            }
            // Шаги отмены относились к прежнему тексту
            textView.undoManager?.removeAllActions()
        }

        func textDidBeginEditing(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView,
                  let storage = textView.textStorage else { return }
            // Убираем подсветку как только пользователь начал печатать
            let fullRange = NSRange(location: 0, length: storage.length)
            storage.beginEditing()
            storage.removeAttribute(.backgroundColor, range: fullRange)
            storage.endEditing()
            lastHighlightedQuery = ""
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let onCursorMove, let textView = notification.object as? NSTextView else { return }
            let location = textView.selectedRange().location
            // Выделение меняется и во время обновления вью, а менять State в этот момент нельзя
            DispatchQueue.main.async { onCursorMove(location) }
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView,
                  let storage = textView.textStorage else { return }

            isEditing = true
            defer { isEditing = false }

            // Extract plain text
            parent.plainText = storage.string

            // Extract RTF БЕЗ цвета текста, чтобы он не "запекался" в данные
            // и оставался независимым от темы (цвет проставляется при загрузке).
            let stripped = NSMutableAttributedString(attributedString: storage)
            let range = NSRange(location: 0, length: stripped.length)
            stripped.removeAttribute(.foregroundColor, range: range)
            if let rtf = stripped.rtf(from: range, documentAttributes: [:]) {
                parent.rtfData = rtf
            }
            announceEdit()
        }
    }
}

// MARK: - Text formatting helpers (called from Format menu)

extension NSTextView {

    /// Заголовок — Georgia Bold, на треть крупнее основного текста
    func applyHeading() {
        applyParagraphFont(size: TextScale.size(.heading, body: bodySize), bold: true)
    }

    /// Подзаголовок — Georgia Bold, чуть крупнее основного текста
    func applySubheading() {
        applyParagraphFont(size: TextScale.size(.subheading, body: bodySize), bold: true)
    }

    private var bodySize: CGFloat { (self as? ImpulseTextView)?.bodyFont.pointSize ?? 17 }

    /// Курсив — переключает italic на выделении (или на слове под курсором)
    func applyItalic() {
        guard let storage = textStorage else { return }
        let range = effectiveSelectionRange()
        guard range.length > 0 else { return }

        // Определяем: весь ли диапазон уже italic
        var allItalic = true
        storage.enumerateAttribute(.font, in: range) { val, _, stop in
            guard let font = val as? NSFont else { allItalic = false; stop.pointee = true; return }
            if !font.fontDescriptor.symbolicTraits.contains(.italic) {
                allItalic = false
                stop.pointee = true
            }
        }

        // Без этого вызова оформление не попадает в отмену (⌘Z)
        guard shouldChangeText(in: range, replacementString: nil) else { return }
        storage.beginEditing()
        storage.enumerateAttribute(.font, in: range) { val, r, _ in
            guard let font = val as? NSFont else { return }
            let newFont = allItalic
                ? NSFontManager.shared.convert(font, toNotHaveTrait: .italicFontMask)
                : NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
            storage.addAttribute(.font, value: newFont, range: r)
        }
        storage.endEditing()
        didChangeText()
    }

    /// Подчёркивание — переключает underline на выделении
    func applyUnderline() {
        guard let storage = textStorage else { return }
        let range = effectiveSelectionRange()
        guard range.length > 0 else { return }

        // Определяем: весь ли диапазон уже подчёркнут
        var allUnderlined = true
        storage.enumerateAttribute(.underlineStyle, in: range) { val, _, stop in
            let style = (val as? Int) ?? 0
            if style == 0 { allUnderlined = false; stop.pointee = true }
        }

        let newStyle = allUnderlined ? 0 : NSUnderlineStyle.single.rawValue
        guard shouldChangeText(in: range, replacementString: nil) else { return }
        storage.beginEditing()
        if newStyle == 0 {
            storage.removeAttribute(.underlineStyle, range: range)
        } else {
            storage.addAttribute(.underlineStyle, value: newStyle, range: range)
        }
        storage.endEditing()
        didChangeText()
    }

    // MARK: Private helpers

    private func applyParagraphFont(size: CGFloat, bold: Bool) {
        guard let storage = textStorage else { return }
        let range = effectiveParagraphRange()

        let baseFont = NSFont(name: "Georgia", size: size)
            ?? NSFont.systemFont(ofSize: size)
        let font = bold
            ? NSFontManager.shared.convert(baseFont, toHaveTrait: .boldFontMask)
            : baseFont

        guard range.length > 0, shouldChangeText(in: range, replacementString: nil) else {
            // Пустая строка: менять нечего, но печатать дальше нужно этим шрифтом
            typingAttributes[.font] = font
            return
        }
        storage.beginEditing()
        storage.addAttribute(.font, value: font, range: range)
        storage.endEditing()
        didChangeText()
    }

    /// Диапазон выделения (если есть) — для inline-стилей
    private func effectiveSelectionRange() -> NSRange {
        selectedRange()
    }

    /// Диапазон целых параграфов выделения — для блочных стилей (заголовки)
    private func effectiveParagraphRange() -> NSRange {
        let sel = selectedRange()
        let str = string as NSString
        if sel.length > 0 { return str.paragraphRange(for: sel) }
        return str.paragraphRange(for: NSRange(location: sel.location, length: 0))
    }
}
