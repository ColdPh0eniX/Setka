import AppKit
import SwiftUI

/// Безрамочное окно обязано явно уметь становиться key, иначе клавиатура не работает.
final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    // Страховочный путь для Esc: если событие дошло до окна мимо
    // локального монитора, responder chain превратит его в cancelOperation.
    override func cancelOperation(_ sender: Any?) {
        AppState.shared.handleEscape()
    }
}

/// Управляет полноэкранным оверлеем Сетки: показ, скрытие, клавиатура, прокрутка.
@MainActor
final class OverlayController: NSObject, NSWindowDelegate {
    static let shared = OverlayController()

    private var panel: OverlayPanel?
    private var keyMonitor: Any?
    private var scrollMonitor: Any?
    private var lastShownAt = Date.distantPast
    private var hideWork: DispatchWorkItem?
    private var isPresenting = false
    private var presentationRevision: UInt = 0
    private var savedPresentationOptions: NSApplication.PresentationOptions?

    func show(fromDock: Bool = false) {
        hideWork?.cancel(); hideWork = nil
        presentationRevision &+= 1
        let revision = presentationRevision
        isPresenting = true
        if savedPresentationOptions == nil {
            savedPresentationOptions = NSApp.presentationOptions
        }
        let panel = self.panel ?? makePanel()
        AppState.shared.willShow()
        let screen = screenUnderCursor()
        panel.setFrame(screen.frame, display: true)

        // Точка раскрытия: при клике по Доку курсор стоит на его иконке.
        let state = AppState.shared
        if fromDock {
            let mouse = NSEvent.mouseLocation
            let frame = screen.frame
            state.revealAnchor = UnitPoint(
                x: (mouse.x - frame.minX) / max(frame.width, 1),
                y: 1 - (mouse.y - frame.minY) / max(frame.height, 1) // AppKit → SwiftUI
            )
            state.revealFromDock = true
        } else {
            state.revealAnchor = .center
            state.revealFromDock = false
        }
        // Как Launchpad: на время показа прячем Док и меню-бар.
        NSApp.presentationOptions = [.autoHideDock, .autoHideMenuBar]
        panel.level = .screenSaver
        panel.orderFrontRegardless()
        panel.makeKey()
        lastShownAt = Date()
        isPresenting = false
        NSLog("Setka overlay regular presented: active=%d key=%d space=%d", NSApp.isActive, panel.isKeyWindow, panel.isOnActiveSpace)
        DispatchQueue.main.async { [weak self, weak panel] in
            guard let self, self.presentationRevision == revision,
                  panel?.isVisible == true else { return }
            AppState.shared.overlayIsVisible = true
        }
    }

    func hide() {
        guard hideWork == nil,
              isPresenting || AppState.shared.overlayIsVisible || panel?.isVisible == true else { return }
        presentationRevision &+= 1
        let revision = presentationRevision
        isPresenting = false
        // Сначала анимация растворения, потом настоящий orderOut.
        AppState.shared.overlayIsVisible = false
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.presentationRevision == revision else { return }
                self.panel?.orderOut(nil)
                let options = self.savedPresentationOptions
                self.savedPresentationOptions = nil
                self.hideWork = nil
                NSApp.presentationOptions = options ?? []
            }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.26, execute: work)
    }

    /// Возвращает намеренное состояние: окно прячется с задержкой на анимацию,
    /// поэтому спрашивать `isVisible` сразу после вызова бесполезно — оно ещё старое.
    @discardableResult
    func toggle() -> Bool {
        if AppState.shared.overlayIsVisible { hide(); return false }
        show(); return true
    }

    /// Reopen (клик по Доку / повторный open) может прийти сразу после запуска —
    /// в этом окне не прячем, иначе оверлей закрывается, не успев показаться.
    func toggleFromReopen() {
        if Date().timeIntervalSince(lastShownAt) < 3.0 {
            show(fromDock: true)
        } else if AppState.shared.overlayIsVisible {
            hide()
        } else {
            show(fromDock: true)
        }
    }

    var isVisible: Bool { panel?.isVisible == true }

    // MARK: - NSWindowDelegate

    // Уход фокуса в другое приложение (Cmd-Tab и т.п.) закрывает Сетку, как Launchpad.
    func windowDidResignKey(_ notification: Notification) {
        NSLog("Setka overlay resign: presenting=%d active=%d key=%d", isPresenting, NSApp.isActive, panel?.isKeyWindow ?? false)
        guard !isPresenting else { return }
        let revision = presentationRevision
        // Смена политики может отправить resign перед передачей фокуса панели.
        // Проверяем итоговое состояние в следующей итерации главной очереди.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.presentationRevision == revision,
                  !self.isPresenting, self.panel?.isKeyWindow != true else { return }
            self.hide()
        }
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let panel else { return }
        NSLog("Setka overlay compositor: visible=%d key=%d space=%d frame=%@", panel.occlusionState.contains(.visible), panel.isKeyWindow, panel.isOnActiveSpace, NSStringFromRect(panel.frame))
    }

    // MARK: - Приватное

    private func makePanel() -> OverlayPanel {
        let panel = OverlayPanel(
            contentRect: .zero,
            styleMask: [.borderless, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications,
                                    .fullScreenAuxiliary, .stationary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.animationBehavior = .none
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: RootView())
        self.panel = panel
        installMonitors()
        return panel
    }

    /// Локальные мониторы: клавиатура (поиск с ходу, стрелки, Enter, Esc) и прокрутка (страницы).
    private func installMonitors() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isVisible else { return event }
            return AppState.shared.handleKey(event) ? nil : event
        }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, self.isVisible else { return event }
            return AppState.shared.handleScroll(event) ? nil : event
        }
    }

    /// Экран, на котором сейчас курсор (NSScreen.main — это экран key-окна, не курсора).
    private func screenUnderCursor() -> NSScreen {
        // Только для локальной проверки: не открывать оверлей на рабочих мониторах.
        if let file = ProcessInfo.processInfo.environment["SETKA_TEST_DISPLAY_FILE"],
           let id = try? String(contentsOfFile: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
           let screen = NSScreen.screens.first(where: {
               ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.stringValue == id
           }) { return screen }
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens[0]
    }
}
