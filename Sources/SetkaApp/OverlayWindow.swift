import AppKit
import SetkaCore
import SwiftUI
import UniformTypeIdentifiers

/// Consume the release as well. A drag begun on a control still belongs to it.
struct SettingsOutsideClick {
    enum Action { case forward, dismiss, consume }
    private var swallowed: Set<NSEvent.EventType> = []

    mutating func action(_ type: NSEvent.EventType, point: CGPoint, panel: CGRect?) -> Action {
        switch type {
        case .leftMouseDown, .rightMouseDown:
            let up: NSEvent.EventType = type == .leftMouseDown ? .leftMouseUp : .rightMouseUp
            swallowed.remove(up)
            guard let panel, !panel.isEmpty, !panel.contains(point) else { return .forward }
            swallowed.insert(up)
            return .dismiss
        case .leftMouseDragged, .rightMouseDragged:
            return swallowed.contains(type == .leftMouseDragged ? .leftMouseUp : .rightMouseUp)
                ? .consume : .forward
        case .leftMouseUp, .rightMouseUp:
            return swallowed.remove(type) == nil ? .forward : .consume
        default:
            return .forward
        }
    }
}

/// Безрамочное окно обязано явно уметь становиться key, иначе клавиатура не работает.
final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    private var settingsClick = SettingsOutsideClick()

    override func sendEvent(_ event: NSEvent) {
        guard attachedSheet == nil else { super.sendEvent(event); return }
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .leftMouseDragged, .rightMouseDragged,
             .leftMouseUp, .rightMouseUp:
            let state = AppState.shared
            let frame = state.settingsPreview == nil || state.showingWelcome ? nil : state.settingsPanelFrame
            var point = event.locationInWindow
            if let view = contentView, frame != nil {
                point = view.convert(point, from: nil)
                if !view.isFlipped { point.y = view.bounds.height - point.y }
            }
            switch settingsClick.action(event.type, point: point, panel: frame) {
            case .dismiss: state.closeSettingsPreview(); return
            case .consume: return
            case .forward: break
            }
        default: break
        }
        super.sendEvent(event)
    }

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
    private var filePicker: NSSavePanel?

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
        AppState.shared.presentWelcomeIfNeeded()
        BetaUpdates.shared.checkIfDue()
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
        // The panel can disappear before mouse-up. End dwell, reorder and
        // repeated edge flips immediately, without committing the drop.
        if DragController.shared.isDragging { DragController.shared.cancel() }
        AppState.shared.resetScrolling()
        AppState.shared.showingInfo = false
        AppState.shared.closeWelcome(completed: false)
        AppState.shared.closeSettingsPreview()
        AppState.shared.overlayIsVisible = false
        filePicker?.cancel(nil)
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

    func openSettings() {
        if !isVisible || hideWork != nil { show() }
        AppState.shared.closeWelcome()
        DragController.shared.cancel()
        AppState.shared.resetScrolling()
        AppState.shared.openSettingsPreview()
    }

    func chooseBackgroundImage() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.image]
        picker.allowsMultipleSelection = false
        picker.message = L10n.text("Выберите фоновое изображение", "Choose a background image")
        picker.prompt = L10n.text("Выбрать", "Choose")
        presentFilePicker(picker) { url in
            guard AppState.shared.settingsPreview != nil else { return }
            AppState.shared.setBackgroundImage(path: url.path)
        }
    }

    /// The overlay floats above ordinary windows. A sheet belongs to the same
    /// display and temporarily owns keyboard, scrolling and dismissal.
    func presentFilePicker(_ picker: NSSavePanel, onSelection: @escaping @MainActor (URL) -> Void) {
        guard let panel, panel.isVisible, hideWork == nil, filePicker == nil else { return }
        filePicker = picker
        NotificationCenter.default.addObserver(self, selector: #selector(filePickerDidResignKey(_:)),
                                               name: NSWindow.didResignKeyNotification, object: picker)
        let revision = presentationRevision
        let fromWelcome = AppState.shared.welcomeStorage
        picker.beginSheetModal(for: panel) { [weak self, weak picker] result in
            guard let self, let picker, self.filePicker === picker else { return }
            NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: picker)
            picker.orderOut(nil)
            self.filePicker = nil
            let state = AppState.shared
            let stillOpen = fromWelcome ? state.welcomeStorage :
                state.settingsPreview != nil && !state.showingWelcome
            guard self.presentationRevision == revision, stillOpen, result == .OK,
                  let url = picker.url, url.isFileURL else { return }
            onSelection(url)
        }
    }

    @objc private func filePickerDidResignKey(_ notification: Notification) {
        guard let picker = filePicker, notification.object as? NSWindow === picker else { return }
        DispatchQueue.main.async { [weak self, weak picker] in
            guard let self, let picker, self.filePicker === picker,
                  !picker.isKeyWindow, self.panel?.isKeyWindow != true, !NSApp.isActive else { return }
            self.hide()
        }
    }

    // MARK: - NSWindowDelegate

    // Уход фокуса в другое приложение (Cmd-Tab и т.п.) закрывает Сетку, как Launchpad.
    func windowDidResignKey(_ notification: Notification) {
        NSLog("Setka overlay resign: presenting=%d active=%d key=%d", isPresenting, NSApp.isActive, panel?.isKeyWindow ?? false)
        guard !isPresenting, filePicker == nil else { return }
        let revision = presentationRevision
        // Смена политики может отправить resign перед передачей фокуса панели.
        // Проверяем итоговое состояние в следующей итерации главной очереди.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.presentationRevision == revision,
                  !self.isPresenting, self.filePicker == nil,
                  self.panel?.isKeyWindow != true else { return }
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
            guard let self, self.filePicker == nil, let panel = self.panel, panel.isVisible,
                  event.window === panel else { return event }
            if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
               event.charactersIgnoringModifiers == "," {
                if !AppState.shared.showingWelcome { self.openSettings() }
                return nil
            }
            return AppState.shared.handleKey(event) ? nil : event
        }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, self.filePicker == nil, self.hideWork == nil,
                  let panel = self.panel, panel.isVisible,
                  event.window === panel else { return event }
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
