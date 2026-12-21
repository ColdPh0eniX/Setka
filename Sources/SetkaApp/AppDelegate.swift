import AppKit
import SetkaCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var ipcServer: IPCServer?
    private var appWatcher: AppWatcher?
    private var napActivity: NSObjectProtocol?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Обрыв IPC-клиента не должен убивать приложение.
        signal(SIGPIPE, SIG_IGN)
        // URL-канал (setka://show и т.п.) для Shortcuts/Raycast; регистрируется
        // до didFinish, чтобы поймать URL, с которого нас запустили.
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleURLEvent(_:withReply:)),
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL)
        )
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        FontLoader.registerBundledFonts()
        NSApp.setActivationPolicy(.regular)
        // Refresh the running tile after a package update at the same path.
        NSApp.applicationIconImage = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        // Без этого App Nap замораживает главную очередь скрытого оверлея,
        // и IPC-команды (setka show и др.) перестают отвечать.
        napActivity = ProcessInfo.processInfo.beginActivity(
            options: .background,
            reason: L10n.text("IPC-сервер Сетки должен отвечать при скрытом оверлее", "Setka must respond to local commands while hidden")
        )
        DevApps.ensureDirectoryExists()
        // Токен коннектора — единственный способ для мозга Ланы назваться «лана».
        ConnectorToken.ensureExists()
        // Кольцо снимков: каталог 0700 сразу, а не при первой записи.
        SnapshotStore.ensureDirectoryExists()
        startIPCServer()
        startAppWatcher()
        StatusItemController.shared.update(visible: AppState.shared.settings.showMenuBarIcon)
        // Запуск приложения = «открыть Сетку»; курсор ещё на иконке, по которой кликнули.
        if CommandLine.arguments.contains("--background") {
            AppState.shared.willShow()
            BetaUpdates.shared.checkIfDue()
        } else {
            OverlayController.shared.show(fromDock: true)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        ipcServer?.stop()
    }

    // Клик по иконке в Доке при уже работающем приложении.
    func applicationShouldHandleReopen(_ sender: NSApplication,
                                       hasVisibleWindows flag: Bool) -> Bool {
        OverlayController.shared.toggleFromReopen()
        return false
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // MARK: - IPC (unix socket, команда setka)

    private func startIPCServer() {
        let server = IPCServer { request, actor in
            Self.handle(request, actor: actor)
        }
        server.start()
        ipcServer = server
    }

    /// Актор приходит из точки входа (peer-cred сокета либо токен) и дальше
    /// едет в AppState — гейт стоит там, а не здесь: этот switch не единственный
    /// путь к изменяющим операциям и завтра может перестать быть главным.
    @MainActor
    private static func handle(_ request: IPCRequest, actor: SetkaActor) -> IPCResponse {
        if request.path != nil && request.command != .status { return .refused(.noAuthority) }
        let state = AppState.shared
        if request.command == .status, let path = request.path {
            return state.workshopCardStatus(path: path)
        }
        let overlay = OverlayController.shared

        switch request.command {
        case .language:
            guard let operation = request.language else { return .refused(.noAuthority) }
            return state.languageControl(operation, actor: actor, reason: request.reason)
        case .storage:
            guard let operation = request.storage else { return .refused(.noAuthority) }
            return state.storageControl(operation, actor: actor, reason: request.reason)
        case .theme:
            guard let operation = request.theme else { return .refused(.noAuthority) }
            return state.themeControl(operation, actor: actor, reason: request.reason)
        case .workshop:
            guard let action = request.workshop else { return .refused(.noAuthority) }
            return state.workshopControl(action, actor: actor, reason: request.reason)
        case .show:
            overlay.show()
            return .success(L10n.text("показано", "shown"))
        case .hide:
            overlay.hide()
            return .success(L10n.text("скрыто", "hidden"))
        case .toggle:
            return .success(overlay.toggle() ? L10n.text("показано", "shown") : L10n.text("скрыто", "hidden"))
        case .rescan:
            if let refusal = state.rescan(actor: actor, reason: request.reason) {
                return .refused(refusal)
            }
            return .success(L10n.text("пересканирование запущено", "rescan started"))
        case .reloadSettings:
            if let refusal = state.reloadSettingsFromDisk(actor: actor,
                                                          reason: request.reason) {
                return .refused(refusal)
            }
            return .success(L10n.text("перечтение настроек запущено", "settings reload started"))
        case .reloadLayout:
            if let refusal = state.reloadLayoutFromDisk(actor: actor,
                                                        reason: request.reason) {
                return .refused(refusal)
            }
            return .success(L10n.text("перечтение раскладки запущено", "layout reload started"))
        case .undo:
            if let refusal = state.undo(actor: actor, reason: request.reason,
                                        entryID: request.entry) {
                return .refused(refusal)
            }
            return .success(L10n.text("откат выполнен", "change undone"))
        case .page:
            guard let page = request.page else { return .refused(.required) }
            guard let index = IPCRequest.pageIndex(for: page) else { return .refused(.limit) }
            overlay.show()
            state.goToPage(index)
            return .success(L10n.text("страница \(state.currentPage + 1)", "page \(state.currentPage + 1)"))
        case .status:
            let version = Bundle.main
                .object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
            return IPCResponse(ok: true, status: IPCStatus(
                visible: overlay.isVisible,
                apps: state.appsByPath.count,
                pages: state.pages.count,
                currentPage: state.currentPage + 1,
                version: version
            ))
        }
    }

    // MARK: - setka:// URL

    @objc private func handleURLEvent(_ event: NSAppleEventDescriptor,
                                      withReply reply: NSAppleEventDescriptor) {
        guard let string = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              let url = URL(string: string) else { return }
        // Актор здесь ВСЕГДА «неизвестный»: схема доступна любому процессу через
        // `open`, подтвердить некого. Поэтому остаются только показ/скрытие —
        // дешёвая обратимая операция. Управляющий `rescan` отсюда убран: он
        // необратим, а актору взяться неоткуда.
        switch url.host()?.lowercased() {
        case "show": OverlayController.shared.show()
        case "hide": OverlayController.shared.hide()
        case "toggle": OverlayController.shared.toggle()
        default: break
        }
    }

    // MARK: - Слежение за каталогами приложений

    private func startAppWatcher() {
        // Появление/исчезновение .app и манифестов DevApps — точка входа «файл».
        let watcher = AppWatcher(paths: AppScanner.defaultRoots.map(\.path)
                                        + [DevApps.directory.path]) {
            Task { @MainActor in
                AppState.shared.rescan(actor: .file)
            }
        }
        watcher.start()
        appWatcher = watcher
    }
}
