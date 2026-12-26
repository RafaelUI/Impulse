import SwiftUI
import AppKit
import SwiftData

// MARK: - Окно для SwiftUI-содержимого

/// То, что содержимому нужно знать об окне: где мышь и развёрнуто ли оно на весь экран.
@Observable
final class FocusWindowState {
    @ObservationIgnored fileprivate(set) weak var window: NSWindow?
    fileprivate(set) var isFullScreen = false

    func close() { window?.close() }

    /// Сколько места сверху закрывает система, когда мышь у края экрана: полоса заголовка,
    /// а на экранах без выреза ещё и строка меню.
    var systemInset: CGFloat {
        guard isFullScreen else { return 0 }
        let hasNotch = (window?.screen?.safeAreaInsets.top ?? 0) > 0
        return hasNotch ? 28 : 28 + NSStatusBar.system.thickness
    }

    /// Мышь в верхних `height` точках окна. Полоса заголовка тоже считается: над ней SwiftUI
    /// мышь уже не видит.
    func isMouseAtTop(_ height: CGFloat) -> Bool {
        guard let window, window.isVisible else { return false }
        let mouse = NSEvent.mouseLocation, frame = window.frame
        let titlebar = isFullScreen ? 0 : frame.height - window.contentLayoutRect.height
        let top = isFullScreen ? window.screen?.frame.maxY ?? frame.maxY : frame.maxY
        return (frame.minX ... frame.maxX).contains(mouse.x)
            && mouse.y <= top && mouse.y > frame.maxY - titlebar - height
    }
}

// MARK: - Focus Window Manager
// Открывает окно фокусного редактора через AppKit напрямую,
// минуя SwiftUI WindowGroup (чтобы избежать краша NSMenu при переключении окон)

@MainActor
final class FocusWindowManager {

    static let shared = FocusWindowManager()
    private init() {}

    // Храним открытые окна по ID объекта, чтобы не дублировать
    private var openWindows: [UUID: NSWindow] = [:]
    private var observers: [UUID: [NSObjectProtocol]] = [:]
    private var appearances: [UUID: NSKeyValueObservation] = [:]

    func open(value: FocusEditorValue, modelContainer: ModelContainer) {
        // Если окно для этого объекта уже открыто — просто поднимем его
        if let existing = openWindows[value.id] {
            if existing.isMiniaturized { existing.deminiaturize(nil) }
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let window = FocusNSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
            styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        let state = FocusWindowState()
        state.window = window
        let rootView = FocusEditorDispatchView(value: value, window: state)
            .modelContainer(modelContainer)
        let hosting = NSHostingView(rootView: rootView)
        hosting.sizingOptions = [.minSize]
        window.contentView = hosting
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
        window.minSize = NSSize(width: 600, height: 400)
        window.center()
        window.isReleasedWhenClosed = false

        // Цвет фона из assets
        if let color = NSColor(named: "Editor") {
            window.backgroundColor = color
        }

        // Отслеживаем закрытие, чтобы освободить ссылку
        let id = value.id
        func observe(_ name: Notification.Name, _ action: @escaping @MainActor () -> Void) -> NSObjectProtocol {
            NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { _ in
                MainActor.assumeIsolated(action)
            }
        }
        observers[id] = [
            observe(NSWindow.willCloseNotification) { [weak self] in
                self?.openWindows.removeValue(forKey: id)
                self?.appearances.removeValue(forKey: id)
                self?.observers.removeValue(forKey: id)?.forEach(NotificationCenter.default.removeObserver)
            },
            observe(NSWindow.willEnterFullScreenNotification) { state.isFullScreen = true },
            observe(NSWindow.didEnterFullScreenNotification) { [weak window] in Self.paintTitlebar(of: window) },
            observe(NSWindow.willExitFullScreenNotification) { state.isFullScreen = false },
            observe(NSWindow.didExitFullScreenNotification) { [weak window] in Self.paintTitlebar(of: window) },
        ]
        // Сменили тему — цвет слоя сам не пересчитается
        appearances[id] = window.observe(\.effectiveAppearance) { window, _ in
            DispatchQueue.main.async { [weak window] in Self.paintTitlebar(of: window) }
        }

        openWindows[id] = window
        window.makeKeyAndOrderFront(nil)
        Self.paintTitlebar(of: window)
    }

    /// В полноэкранном режиме система рисует полосу заголовка серой. Красим её в цвет редактора,
    /// как в главном окне (WindowStyler).
    private static func paintTitlebar(of window: NSWindow?) {
        guard let window, let color = NSColor(named: "Editor"),
              let titlebar = window.standardWindowButton(.closeButton)?.superview?.superview else { return }
        titlebar.wantsLayer = true
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            titlebar.layer?.backgroundColor = color.cgColor
        }
    }
}

// NSWindow-подкласс, который НЕ добавляется в список окон приложения как сцена SwiftUI
private final class FocusNSWindow: NSWindow {
    // Переопределяем, чтобы окно не замусоривало меню "Window"
    // (оно туда попадёт через стандартный NSApp.addWindowsItem, но без SwiftUI-дерева меню)
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
