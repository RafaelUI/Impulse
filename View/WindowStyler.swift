import SwiftUI
import AppKit

/// Невидимый NSView, который находит своё окно и применяет к нему стиль:
/// прозрачный тулбар в цвет фона и колонки split view без разделителей и серого фона.
///
/// Стилизация идёт только при появлении в окне, при смене `token` и при смене
/// темы — а не на каждое обновление SwiftUI. И всегда на следующем такте runloop,
/// вне цикла отрисовки SwiftUI (иначе AppKit пишет в консоль
/// «NSCGSTransactionCreatedDuringCommitError»).
struct WindowStyler: NSViewRepresentable {
    /// Меняйте, когда меняется структура окна (раздел, видимость колонок) —
    /// это запускает повторную стилизацию.
    var token: AnyHashable = 0

    func makeNSView(context: Context) -> StylerView {
        let view = StylerView()
        view.token = token
        return view
    }

    func updateNSView(_ nsView: StylerView, context: Context) {
        nsView.update(token: token)
    }
}

final class StylerView: NSView {

    fileprivate(set) var token: AnyHashable = 0
    private var isStylePending = false

    // KVO на toolbar.isVisible — SwiftUI иногда переключает тулбар в overlay-режим.
    private var toolbarObservation: NSKeyValueObservation?
    private weak var observedToolbar: NSToolbar?

    func update(token newToken: AnyHashable) {
        guard newToken != token else { return }
        token = newToken
        scheduleStyle()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { scheduleStyle() }
    }

    /// Светлая/тёмная тема: цвет слоя заголовка нужно пересчитать.
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        scheduleStyle()
    }

    /// Несколько запросов подряд схлопываются в одну стилизацию.
    private func scheduleStyle() {
        guard !isStylePending else { return }
        isStylePending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isStylePending = false
            self.applyWindowStyle()
            self.installToolbarGuard()
            // Колонки split view появляются чуть позже — даём SwiftUI их собрать.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.hideSplitViewDividers()
            }
        }
    }

    // MARK: - Toolbar Guard

    private func installToolbarGuard() {
        guard let toolbar = window?.toolbar, toolbar !== observedToolbar else { return }
        toolbarObservation?.invalidate()
        observedToolbar = toolbar
        toolbarObservation = toolbar.observe(\.isVisible, options: [.new]) { [weak self] _, change in
            guard change.newValue == false else { return }
            DispatchQueue.main.async {
                if let toolbar = self?.window?.toolbar, !toolbar.isVisible {
                    toolbar.isVisible = true
                }
            }
        }
    }

    // MARK: - Окно

    private func applyWindowStyle() {
        guard let window else { return }
        if !window.titlebarAppearsTransparent { window.titlebarAppearsTransparent = true }
        if window.titleVisibility != .hidden { window.titleVisibility = .hidden }
        if window.titlebarSeparatorStyle != .none { window.titlebarSeparatorStyle = .none }
        if let toolbar = window.toolbar, !toolbar.isVisible { toolbar.isVisible = true }

        guard let color = NSColor(named: "PrimaryAccent") else { return }
        if window.backgroundColor != color { window.backgroundColor = color }

        // Слой области заголовка: cgColor берём в текущей теме окна.
        if let titlebarView = window.standardWindowButton(.closeButton)?.superview?.superview {
            titlebarView.wantsLayer = true
            window.effectiveAppearance.performAsCurrentDrawingAppearance {
                titlebarView.layer?.backgroundColor = color.cgColor
            }
        }
    }

    // MARK: - Split view

    private func hideSplitViewDividers() {
        guard let contentView = window?.contentView else { return }
        styleSplitViews(in: contentView, depth: 0)
    }

    /// Ищем NSSplitView, не заходя в текст и прокрутку: там тысячи вью
    /// (фрагменты TextKit), и split view там не бывает.
    private func styleSplitViews(in view: NSView, depth: Int) {
        guard depth < 40 else { return }
        if view is NSTextView || view is NSScrollView { return }
        if let splitView = view as? NSSplitView {
            styleSplitView(splitView)
        }
        for sub in view.subviews {
            styleSplitViews(in: sub, depth: depth + 1)
        }
    }

    private func styleSplitView(_ splitView: NSSplitView) {
        // Скрываем divider — subview, не входящий в arrangedSubviews
        let arranged = Set(splitView.arrangedSubviews.map { ObjectIdentifier($0) })
        for sub in splitView.subviews where !arranged.contains(ObjectIdentifier(sub)) {
            if sub.alphaValue != 0 { sub.alphaValue = 0 }
        }
        // Убираем NSVisualEffectView (серый фон сайдбара) в каждой колонке
        for column in splitView.arrangedSubviews {
            removeVisualEffect(in: column, depth: 2)
        }
    }

    private func removeVisualEffect(in view: NSView, depth: Int) {
        guard depth >= 0 else { return }
        if let effect = view as? NSVisualEffectView, effect.state != .inactive {
            effect.material = .windowBackground
            effect.blendingMode = .withinWindow
            effect.state = .inactive
            effect.wantsLayer = true
            effect.layer?.backgroundColor = .clear
        }
        for sub in view.subviews {
            removeVisualEffect(in: sub, depth: depth - 1)
        }
    }
}
