import AppKit
import SwiftUI
import SetkaCore

enum WelcomeStep: Int, CaseIterable {
    case intro, search, pages, workshop
}

struct GridSettingsDraft: Equatable {
    var columns: Int
    var rows: Int
    var iconSize: Double
    var workshopIconSize: Double

    init(_ settings: AppSettings) {
        columns = settings.columns
        rows = settings.rows
        iconSize = settings.iconSize
        workshopIconSize = settings.workshopIconSize
    }

    func merging(into settings: AppSettings, changedFrom base: Self) -> AppSettings {
        var merged = settings
        if columns != base.columns { merged.columns = columns }
        if rows != base.rows { merged.rows = rows }
        if iconSize != base.iconSize { merged.iconSize = iconSize }
        if workshopIconSize != base.workshopIconSize { merged.workshopIconSize = workshopIconSize }
        return merged.clamped()
    }
}

/// Центральное состояние Сетки: раскладка, поиск, страницы, выбор, клавиатура.
@MainActor
final class AppState: ObservableObject {
    static let shared = AppState(welcomeDefaults: .standard, storageHome: SetkaPaths.supportDirectory, languageUpdater: L10n.activate)

    private let welcomeDefaults: UserDefaults?
    private static let welcomeKey = "welcomeCompletedV1"
    @Published private(set) var showingWelcome = false
    @Published private(set) var welcomeStep: WelcomeStep = .intro
    @Published var showingInfo = false
    private var modalKeyCodes: Set<UInt16> = []

    var workshopStorageReady: Bool {
        !storageBusy && storageError == nil && !settingsNeedsRecovery && !layoutNeedsRecovery && !layoutReloadInProgress
    }

    /// Called only by foreground presentation. Starting IPC in the background
    /// must neither consume the introduction nor bring up a window.
    func presentWelcomeIfNeeded() {
        guard let welcomeDefaults, !welcomeDefaults.bool(forKey: Self.welcomeKey) else { return }
        showWelcome()
    }

    func showWelcome() {
        showingInfo = false
        guard !showingWelcome else { return }
        resetScrolling()
        showingWelcome = true
    }

    func advanceWelcome() {
        guard showingWelcome else { return }
        guard let next = WelcomeStep(rawValue: welcomeStep.rawValue + 1) else {
            closeWelcome()
            return
        }
        welcomeStep = next
    }

    func previousWelcome() {
        guard showingWelcome, let previous = WelcomeStep(rawValue: welcomeStep.rawValue - 1) else { return }
        welcomeStep = previous
    }

    func closeWelcome(completed: Bool = true) {
        guard showingWelcome else { return }
        if completed { welcomeDefaults?.set(true, forKey: Self.welcomeKey) }
        welcomeStorage = false
        showingWelcome = false
        welcomeStep = .intro
    }

    private var settingsStore: SettingsStore
    private var layoutStore: LayoutStore
    private let profile: ProfileStorage?
    private let watchesSettings: Bool
    let storageHome: URL
    @Published private(set) var storageDirectory: URL
    @Published private(set) var storageError: String?
    @Published private(set) var storageBusy = false
    @Published private(set) var workshopLocation: URL?
    @Published private(set) var workshopLocationError: String?
    @Published var storageRequested = false
    @Published var welcomeStorage = false
    private let snapshotWriter: (SetkaState) throws -> String
    private let recordWriter: (JournalEntry) throws -> Void
    private let modeWriter: (Bool) -> Bool
    private let statusUpdater: (Bool) -> Void
    private let languageUpdater: (InterfaceLanguage) -> Void
    private let scanOverride: (@Sendable () async -> [AppItem])?
    private var layoutReloadInProgress = false
    private var settingsNeedsRecovery = false
    private var layoutNeedsRecovery = false
    private var scrollRouting = ScrollGestureRouting()
    private var scanRevision: UInt = 0
    private var scanTask: Task<Void, Never>?
    @Published private(set) var iconRevision = 0
    @Published private(set) var persistenceError: String?
    @Published private var launchFailure: LocalizedNotice?
    var launchError: String? { launchFailure?.message }
    private var launchRevision: UInt = 0

    func dismissLaunchError() { launchFailure = nil }
    @Published var textEditingIsActive = false

    func dismissPersistenceError() { persistenceError = nil }

    @Published private(set) var appsByPath: [String: AppItem] = [:]
    @Published private(set) var layout = GridLayout()
    @Published private(set) var settings = AppSettings()
    @Published private(set) var settingsPreview: GridSettingsDraft?
    @Published private(set) var backgroundImageRevision = 0
    private var settingsPreviewBase: GridSettingsDraft?
    // Measured in the root view. No redraw is needed for event routing.
    var settingsPanelFrame: CGRect = .zero
    @Published var searchQuery = "" {
        didSet { if searchQuery != oldValue { currentPage = 0; selectedID = nil } }
    }
    @Published var currentPage = 0
    @Published var selectedID: String?
    /// Раскрытая группа (этап 4).
    @Published var openGroupID: String?
    /// Оверлей на экране: пока скрыт — фоновая анимация заморожена (CPU ≈ 0).
    @Published var overlayIsVisible = false
    /// Точка, из которой раскрывается оверлей (иконка в Доке при reopen).
    @Published var revealAnchor: UnitPoint = .center
    /// true — раскрытие из Дока (сильный зум), false — мягкое появление (CLI/URL).
    @Published var revealFromDock = false

    /// Режим 2 («Лана за пультом»). ПРАВДА — файл `control-mode`, не settings.json:
    /// тот приглашён к ручной правке, и режим в нём поднимался бы по приглашению
    /// (см. ControlModeStore). Пишется только из `setControlMode`.
    @Published private(set) var controlMode = false

    /// В settings.json встретился ключ `controlMode` — попытка поднять права
    /// правкой файла. Значение проигнорировано, но человек об этом узнаёт:
    /// строка-предупреждение в настройках плюс NSLog из SettingsStore.
    @Published private(set) var settingsFileMentionsControlMode = false

    init(settingsStore: SettingsStore = SettingsStore(), layoutStore: LayoutStore = LayoutStore(),
         startWatching: Bool = true, welcomeDefaults: UserDefaults? = nil,
         storageHome: URL? = nil,
         snapshotWriter: @escaping (SetkaState) throws -> String = { try SnapshotStore.takeChecked($0) },
         recordWriter: @escaping (JournalEntry) throws -> Void = { try Journal.appendChecked($0) },
         scanOverride: (@Sendable () async -> [AppItem])? = nil,
         modeReader: () -> Bool = { ControlModeStore.read() },
         modeWriter: @escaping (Bool) -> Bool = { ControlModeStore.write($0) },
         statusUpdater: @escaping (Bool) -> Void = { StatusItemController.shared.update(visible: $0) },
         languageUpdater: @escaping (InterfaceLanguage) -> Void = { _ in }) {
        let home = storageHome ?? settingsStore.fileURL.deletingLastPathComponent()
        self.storageHome = home
        self.storageDirectory = home
        self.profile = storageHome.map { ProfileStorage(home: $0) }
        self.watchesSettings = startWatching
        self.welcomeDefaults = welcomeDefaults
        self.settingsStore = settingsStore
        self.layoutStore = layoutStore
        self.snapshotWriter = snapshotWriter
        self.recordWriter = recordWriter
        self.scanOverride = scanOverride
        self.modeWriter = modeWriter
        self.statusUpdater = statusUpdater
        self.languageUpdater = languageUpdater
        controlMode = modeReader()
        if let profile {
            refreshWorkshopLocation()
            do { bindStores(try profile.current()) }
            catch { storageUnavailable(error); return }
        }
        loadStores()
    }

    private func bindStores(_ directory: URL) {
        settingsStore.stopWatching()
        storageDirectory = directory
        settingsStore = SettingsStore(fileURL: directory.appendingPathComponent("settings.json"), profile: profile)
        layoutStore = LayoutStore(fileURL: directory.appendingPathComponent("layout.json"), profile: profile)
        storageError = nil
    }

    private func loadStores() {
        settings = settingsStore.load()
        languageUpdater(settings.interfaceLanguage)
        if workshopLocationError != nil { refreshWorkshopLocation() }
        settingsFileMentionsControlMode = settingsStore.sawControlModeKey
        if let saved = layoutStore.load() { layout = saved }
        settingsNeedsRecovery = settingsStore.lastError != nil
        layoutNeedsRecovery = layoutStore.lastError != nil
        if settingsNeedsRecovery || layoutNeedsRecovery {
            persistenceError = L10n.text("Не удалось загрузить данные; исходные файлы сохранены", "Could not load your data. The original files are intact.")
        }
        watchSettings()
    }

    private func watchSettings() {
        if watchesSettings {
            settingsStore.startWatching(onChange: { [weak self] fresh in
                guard let self, self.profileAvailable() else { return }
                self.applySettings(fresh, persist: false, actor: .file)
                self.settingsFileMentionsControlMode = self.settingsStore.sawControlModeKey
            }, onError: { [weak self] message in
                guard self?.profileAvailable() == true else { return }
                self?.settingsNeedsRecovery = true
                self?.persistenceError = message
            })
        }
    }

    var itemsPerPage: Int { settings.columns * settings.rows }

    // MARK: - Страницы

    /// Приложения сетки — без мастерской: у неё своя витрина (полка), и в
    /// страницы с поиском она не подмешивается, иначе иконка была бы сразу
    /// в двух местах, а перенос из результатов поиска вернул бы её в layout.json.
    // Rebuild these indexes only when a scan completes, never per drag or keystroke.
    private var sortedApps: [AppItem] = []
    private(set) var workshopApps: [AppItem] = []

    private func indexApps(_ items: [AppItem]) {
        let index = Dictionary(items.map { ($0.path, $0) }, uniquingKeysWith: { _, last in last })
        // The scanner already returns name order. Keep its long sorted runs instead
        // of sorting randomized dictionary values. Resolve duplicate paths first.
        let unique = index.count == items.count ? items : Array(index.values)
        sortedApps = unique.filter { !$0.isDev }.sorted {
            let comparison = $0.name.localizedStandardCompare($1.name)
            return comparison == .orderedSame ? $0.path < $1.path : comparison == .orderedAscending
        }
        workshopApps = index.values.filter(\.isDev).sorted(by: WorkshopPresentation.orderedBefore)
        appsByPath = index
    }

    /// Read only: uses the last loaded shelf snapshot even when the shelf is hidden.
    func workshopCardStatus(path: String) -> IPCResponse {
        guard WorkshopCardQuery.accepts(path: path) else { return .refused(.required) }
        return IPCResponse(ok: true, workshopCard: WorkshopCardQuery.lookup(
            path: path, in: workshopApps, workshopEnabled: settings.showWorkshop))
    }

    var filteredApps: [AppItem] {
        guard !searchQuery.isEmpty else { return sortedApps }
        return sortedApps.filter { $0.name.localizedCaseInsensitiveContains(searchQuery) }
    }

    /// Страницы узлов: при поиске — результаты, иначе — раскладка.
    var pages: [[GridNode]] {
        if searchQuery.isEmpty {
            return layout.pages.map(\.nodes)
        }
        return searchPages(itemsPerPage: itemsPerPage)
    }

    func searchPages(itemsPerPage: Int) -> [[GridNode]] {
        let nodes = filteredApps.map { GridNode.app(path: $0.path) }
        guard !nodes.isEmpty else { return [] }
        return stride(from: 0, to: nodes.count, by: itemsPerPage).map {
            Array(nodes[$0 ..< min($0 + itemsPerPage, nodes.count)])
        }
    }

    var currentPageNodes: [GridNode] {
        let visible = pages
        return visible.indices.contains(currentPage) ? visible[currentPage] : []
    }

    // Предпросмотр живёт отдельно от сохранённых настроек и состояния IPC.
    @Published private var themePreview: ThemeStyle?

    private var gridPreviewSettings: AppSettings {
        guard let settingsPreview, let settingsPreviewBase else { return settings }
        return settingsPreview.merging(into: settings, changedFrom: settingsPreviewBase)
    }

    var settingsForPresentation: AppSettings {
        var result = gridPreviewSettings
        if let themePreview { result.customTheme = themePreview }
        return result
    }

    // Only the explicit save action writes a snapshot. A grid or shelf edit
    // must never implicitly accept the colours currently under the pointer.
    func previewTheme(_ style: ThemeStyle?) {
        guard settingsPreview != nil, style?.validationError == nil else { return }
        let next = style?.normalized
        if themePreview != next { themePreview = next }
    }

    func saveTheme(_ style: ThemeStyle?) -> Bool {
        guard settingsPreview != nil, style?.validationError == nil else { return false }
        var target = settings
        target.customTheme = style?.normalized == ThemeStyle.preset(target.appearance) ? nil : style?.normalized
        guard applySettings(target, persist: true) == nil, settings == target else { return false }
        themePreview = nil
        return true
    }

    var hasGridSettingsChanges: Bool { gridPreviewSettings != settings }

    var layoutForSettingsPreview: GridLayout {
        auditState.applyingSettings(gridPreviewSettings).layout
    }

    func openSettingsPreview() {
        showingInfo = false
        guard settingsPreview == nil else { return }
        openGroupID = nil
        showPageManager = false
        folderDropPrompt = nil
        textEditingIsActive = false
        resetGridSettingsPreview()
    }

    func changeGridSettingsPreview(_ draft: GridSettingsDraft) {
        guard settingsPreview != nil, GridSettingsDraft(settingsForPresentation) != draft else { return }
        settingsPreviewBase = GridSettingsDraft(settings)
        settingsPreview = draft
    }

    func resetGridSettingsPreview() {
        let draft = GridSettingsDraft(settings)
        settingsPreviewBase = draft
        settingsPreview = draft
    }

    func closeSettingsPreview() {
        guard settingsPreview != nil else { return }
        storageRequested = false
        settingsPanelFrame = .zero
        themePreview = nil
        settingsPreviewBase = nil
        settingsPreview = nil
    }

    @discardableResult
    func applyGridSettingsPreview() -> Bool {
        guard hasGridSettingsChanges else { return true }
        let target = gridPreviewSettings
        applySettings(target, persist: true)
        guard settings == target else { return false }
        resetGridSettingsPreview()
        return true
    }

    func setBackgroundImage(path: String) {
        var fresh = settings
        fresh.background = .image(path: path)
        applySettings(fresh, persist: true)
        if settings.background == fresh.background { backgroundImageRevision &+= 1 }
    }

    // MARK: - Обратимость: допуск, снимок, журнал

    /// Последние действия НЕ человека — для квитанции в настройках.
    /// Собирается из наших собственных полей журнала (правило 8).
    @Published private(set) var receipts: [JournalEntry] = []

    /// Запись, которую сейчас можно отменить кнопкой. nil — откат невозможен
    /// (нечего откатывать либо состояние с тех пор изменилось).
    @Published private(set) var undoTarget: JournalEntry?

    /// Счётчик записей в журнал: интерфейс перечитывает квитанцию по его смене,
    /// а не лезет в файл на каждом кадре.
    @Published private(set) var journalRevision = 0

    /// Текущее состояние, которое умеет вернуть откат.
    private var auditState: SetkaState { SetkaState(layout: layout, settings: settings) }

    /// Допуск изменяющей операции в точке применения: гейт режима, запрет для
    /// необратимых по смыслу операций, гейт объяснения. Отказ пишется в журнал
    /// здесь же — отказ тоже факт. nil = можно.
    private func admit(_ operation: SetkaOperation, actor: SetkaActor,
                       reason: String?, arguments: JournalArguments = .none) -> IPCRefusal? {
        guard !storageBusy else { return .busy }
        guard storageError == nil else { return .corrupted }
        var refusal = ControlGate.refusal(actor: actor, controlMode: controlMode)
        // Перестройка раскладки остаётся решением человека даже в режиме 2:
        // снимок вернёт порядок иконок, но не вернёт потраченное на него время.
        // Это НЕ непоследовательность — см. SetkaOperation.risk.
        if refusal == nil, operation.humanOnly, actor != .human { refusal = .required }
        if refusal == nil { refusal = ReasonGate.refusal(actor: actor, reason: reason) }
        guard let refusal else { return nil }
        NSLog("Сетка: отказ %@ актору %@ на операции %@",
              refusal.rawValue, actor.rawValue, operation.rawValue)
        note(operation, actor: actor, reason: reason, arguments: arguments,
             snapshot: nil, stateAfter: nil, result: .refused(refusal))
        return refusal
    }

    /// Строка в журнал плюс сигнал интерфейсу перечитать квитанцию.
    @discardableResult
    private func note(_ operation: SetkaOperation, actor: SetkaActor, reason: String?,
                      arguments: JournalArguments = .none, snapshot: String?,
                      stateAfter: SetkaState?, result: JournalResult) -> Bool {
        do {
            try recordWriter(JournalEntry(time: Date(), actor: actor, operation: operation,
                arguments: arguments, reasonSelfReported: ReasonGate.sanitized(reason),
                risk: operation.risk, snapshotBefore: snapshot, stateAfter: stateAfter?.hash,
                result: result))
            undoTarget = nil
            journalRevision &+= 1
            return true
        } catch {
            persistenceError = L10n.text("Не удалось сохранить журнал операции; проверь данные перед повтором", "Could not save the activity log. Check your data before trying again.")
            return false
        }
    }

    /// Снимок и запись на диск предшествуют изменению наблюдаемого состояния.
    private func commit(_ next: SetkaState, operation: SetkaOperation, actor: SetkaActor,
                        reason: String?, arguments: JournalArguments = .none,
                        persistSettings: Bool = true, recoveringSettings: Bool = false,
                        recoveringLayout: Bool = false) -> IPCRefusal? {
        guard !storageBusy else { return .busy }
        guard profileAvailable() else { return .corrupted }
        guard (!settingsNeedsRecovery || recoveringSettings),
              (!layoutNeedsRecovery || recoveringLayout) else {
            persistenceError = L10n.text("Данные требуют восстановления или перечтения. Проверь файлы и явно перечитай их; автоматическая запись заблокирована", "Your data needs to be restored or reloaded. Check the files and reload them to resume automatic saves.")
            return .corrupted
        }
        let before = auditState
        guard next != before else {
            if recoveringSettings { settingsNeedsRecovery = false }
            if recoveringLayout { layoutNeedsRecovery = false }
            if !settingsNeedsRecovery && !layoutNeedsRecovery { persistenceError = nil }
            return nil
        }
        let snapshot: String
        do { snapshot = try snapshotWriter(before) }
        catch {
            persistenceError = L10n.text("Не удалось сохранить снимок; изменение не применено", "Could not save a snapshot. No changes were made.")
            return .corrupted
        }
        let settingsAlreadyMatches = recoveringSettings && (try? settingsStore.loadChecked()) == next.settings
        let wroteSettings = persistSettings && next.settings != before.settings && !settingsAlreadyMatches
        if wroteSettings, !settingsStore.save(next.settings) {
            persistenceError = L10n.text("Не удалось сохранить настройки; изменение не применено", "Could not save settings. No changes were made.")
            return .corrupted
        }
        let layoutAlreadyMatches = recoveringLayout && (try? layoutStore.loadChecked()) == next.layout
        if next.layout != before.layout, !layoutAlreadyMatches, !layoutStore.save(next.layout) {
            let rollbackOK = !wroteSettings || settingsStore.save(before.settings)
            persistenceError = rollbackOK
                ? L10n.text("Не удалось сохранить раскладку; изменение не применено", "Could not save the layout. No changes were made.")
                : L10n.text("Настройки записаны частично: откат тоже не удался. Перечитай данные перед повтором", "Some settings were saved, but Setka could not undo them. Reload your data before trying again.")
            return .corrupted
        }
        layout = next.layout
        let languageChanged = settings.interfaceLanguage != next.settings.interfaceLanguage
        settings = next.settings
        if languageChanged {
            languageUpdater(settings.interfaceLanguage)
            if workshopLocationError != nil { refreshWorkshopLocation() }
        }
        if recoveringSettings { settingsNeedsRecovery = false }
        if recoveringLayout { layoutNeedsRecovery = false }
        let pageCount = searchQuery.isEmpty ? layout.pages.count : pages.count
        currentPage = min(currentPage, max(pageCount - 1, 0))
        statusUpdater(settings.showMenuBarIcon)
        guard note(operation, actor: actor, reason: reason, arguments: arguments,
                   snapshot: snapshot, stateAfter: auditState, result: .success) else {
            return .corrupted
        }
        persistenceError = nil
        return nil
    }

    /// Перечитать квитанцию: чтение файла уходит на служебную очередь,
    /// главный поток ждёт только готовый результат.
    func loadReceipts() async {
        let revision = journalRevision
        // Journal.tail сам заходит на служебную очередь — сюда нельзя попасть
        // с неё же, иначе очередь заклинит на самой себе.
        let entries = await Task.detached(priority: .utility) {
            Journal.tail(limit: 200)
        }.value
        guard !Task.isCancelled, revision == journalRevision else { return }
        receipts = Array(entries.filter { $0.actor != .human }.suffix(5).reversed())
        // Кнопка «Отменить» показывается ровно тогда, когда откат разрешён:
        // решение принимает та же самая функция, что и внутри самого отката,
        // чтобы кнопка не обещала того, чего не будет.
        if case .restore(let target) = UndoPlan.decide(entries: entries,
                                                       currentStateHash: auditState.hash) {
            undoTarget = target
        } else {
            undoTarget = nil
        }
    }

    // MARK: - Настройки

    /// Тумблер режима 2 — единственный путь смены, и он только из настроек.
    /// Единственное место во всём приложении, которое пишет `control-mode`:
    /// ни IPC, ни URL-схема, ни перечитывание settings.json сюда не приводят.
    func setControlMode(_ on: Bool) {
        guard on != controlMode else { return }
        guard modeWriter(on) else {
            persistenceError = L10n.text("Не удалось сохранить режим управления; режим не изменён", "Could not save the control mode. The previous mode is still active.")
            return
        }
        controlMode = on
        persistenceError = nil
    }

    @discardableResult
    func applySettings(_ fresh: AppSettings, persist: Bool,
                       actor: SetkaActor = .human, reason: String? = nil) -> IPCRefusal? {
        if let refusal = admit(.settings, actor: actor, reason: reason) { return refusal }
        return commit(auditState.applyingSettings(fresh), operation: .settings,
                      actor: actor, reason: reason, persistSettings: persist)
    }

    @discardableResult
    func rescan(actor: SetkaActor = .human, reason: String? = nil) -> IPCRefusal? {
        if let refusal = admit(.rescan, actor: actor, reason: reason) { return refusal }
        guard !layoutReloadInProgress else {
            note(.rescan, actor: actor, reason: reason, snapshot: nil,
                 stateAfter: nil, result: .refused(.busy))
            return .busy
        }
        performRescan(operation: .rescan, actor: actor, reason: reason)
        return nil
    }

    /// Результат старого скана не заменяет более новый. Снимок берётся при
    /// применении на main actor, после всех промежуточных изменений человека.
    private func performRescan(operation: SetkaOperation, actor: SetkaActor,
                               reason: String?, requestedLayout: GridLayout? = nil,
                               requestedSettings: AppSettings? = nil) {
        scanRevision &+= 1
        if requestedLayout != nil { layoutReloadInProgress = true }
        let revision = scanRevision
        let requestedAtHash = auditState.hash
        let categoriesTable = scanOverride == nil ? Resources.categoriesTable() : [:]
        let override = scanOverride
        scanTask = Task { [weak self] in
            let items = await Task.detached(priority: .userInitiated) {
                if let override { return await override() }
                let provider = CategoryProvider(localizedTable: categoriesTable)
                return AppScanner().scan().map { item in
                    var enriched = item
                    let category = provider.category(for: item.url)
                    enriched.categoryUTI = category.uti
                    enriched.categoryName = category.name
                    return enriched
                }
            }.value
            guard let self else { return }
            defer {
                if requestedLayout != nil, self.scanRevision == revision { self.layoutReloadInProgress = false }
            }
            guard self.scanRevision == revision else { return }
            if requestedLayout != nil, self.auditState.hash != requestedAtHash {
                self.note(operation, actor: actor, reason: reason, snapshot: nil,
                          stateAfter: nil, result: .refused(.expired))
                return
            }
            let targetSettings = requestedSettings?.clamped() ?? self.settings
            let merged = LayoutMerger.merge(layout: requestedLayout ?? self.layout,
                scannedPaths: items.map(\.path), itemsPerPage: targetSettings.columns * targetSettings.rows,
                devPaths: Set(items.filter(\.isDev).map(\.path)))
            self.indexApps(items)
            IconCache.shared.invalidateAll()
            self.iconRevision &+= 1
            let before = self.auditState
            let refusal = self.commit(SetkaState(layout: merged, settings: targetSettings),
                operation: operation, actor: actor, reason: reason,
                recoveringSettings: requestedSettings != nil, recoveringLayout: requestedLayout != nil)
            if refusal == nil, before == self.auditState {
                self.note(operation, actor: actor, reason: reason, snapshot: nil,
                          stateAfter: nil, result: .success)
            }
            if self.currentPage >= self.pages.count { self.currentPage = max(0, self.pages.count - 1) }
        }
    }

    var pendingScanTask: Task<Void, Never>? { scanTask }
    func waitForPendingScan() async { await scanTask?.value }

    /// Принудительно перечитать settings.json (команда reload-settings).
    @discardableResult
    func reloadSettingsFromDisk(actor: SetkaActor = .human,
                                reason: String? = nil) -> IPCRefusal? {
        if let refusal = admit(.reloadSettings, actor: actor, reason: reason) { return refusal }
        guard !layoutReloadInProgress else { return .busy }
        do {
            let fresh = try settingsStore.loadChecked()
            settingsFileMentionsControlMode = settingsStore.sawControlModeKey
            if layoutNeedsRecovery {
                let recoveredLayout = try layoutStore.loadChecked()
                performRescan(operation: .reloadSettings, actor: actor, reason: reason,
                    requestedLayout: recoveredLayout, requestedSettings: fresh)
                return nil
            }
            return commit(auditState.applyingSettings(fresh), operation: .reloadSettings,
                          actor: actor, reason: reason, persistSettings: false, recoveringSettings: true)
        } catch {
            settingsNeedsRecovery = true
            persistenceError = L10n.text("Не удалось перечитать настройки; прежнее состояние сохранено", "Could not reload settings. The previous settings are still active.")
            return .corrupted
        }
    }

    /// Перечитать layout.json (команда reload-layout — внешнее редактирование
    /// раскладки скриптами/ИИ). После загрузки — свежий скан, чтобы подобрать
    /// новые приложения и вычистить исчезнувшие.
    /// nil — раскладка перечитана; иначе отказ из закрытого словаря.
    @discardableResult
    func reloadLayoutFromDisk(actor: SetkaActor = .human,
                              reason: String? = nil) -> IPCRefusal? {
        if let refusal = admit(.reloadLayout, actor: actor, reason: reason) { return refusal }
        guard !layoutReloadInProgress else { return .busy }
        do {
            let fresh = try layoutStore.loadChecked()
            // Защищаем также обычный внешний импорт: следующий rescan не
            // должен сохранить старую память поверх ещё не принятого файла.
            layoutNeedsRecovery = true
            let recoveredSettings = settingsNeedsRecovery ? try settingsStore.loadChecked() : nil
            if recoveredSettings != nil { settingsFileMentionsControlMode = settingsStore.sawControlModeKey }
            performRescan(operation: .reloadLayout, actor: actor, reason: reason,
                          requestedLayout: fresh, requestedSettings: recoveredSettings)
            return nil
        } catch {
            layoutNeedsRecovery = true
            persistenceError = L10n.text("Не удалось перечитать раскладку; прежнее состояние сохранено", "Could not reload the layout. The previous layout is still active.")
            return .corrupted
        }
    }

    /// Заново по алфавиту (существующие страницы и группы теряются).
    ///
    /// Только рукой Антона. Снимок теперь есть, и раскладку откат вернёт —
    /// но операция остаётся необратимой ПО СМЫСЛУ, поэтому `admit` отказывает
    /// всем, кроме человека, словом `нужно` (нужно решение человека).
    @discardableResult
    func rebuildAlphabetical(actor: SetkaActor = .human,
                             reason: String? = nil) -> IPCRefusal? {
        if let refusal = admit(.rebuildAlphabetical, actor: actor, reason: reason) {
            return refusal
        }
        let items = sortedApps.map { (path: $0.path, name: $0.name) }
        let next = CategoryLayoutBuilder.alphabetical(items: items, itemsPerPage: itemsPerPage)
        let refusal = commit(SetkaState(layout: next, settings: settings), operation: .rebuildAlphabetical,
                             actor: actor, reason: reason)
        if refusal == nil { currentPage = 0 }
        return refusal
    }

    /// Заново по категориям: страница = категория (существующая раскладка теряется).
    /// Тоже только рукой — см. `rebuildAlphabetical`.
    @discardableResult
    func rebuildByCategories(actor: SetkaActor = .human,
                             reason: String? = nil) -> IPCRefusal? {
        if let refusal = admit(.rebuildByCategories, actor: actor, reason: reason) {
            return refusal
        }
        let provider = CategoryProvider(localizedTable: Resources.categoriesTable())
        let items = sortedApps.map {
            (path: $0.path, name: $0.name, category: provider.displayName(for: $0))
        }
        let next = CategoryLayoutBuilder.byCategories(items: items, itemsPerPage: itemsPerPage)
        let refusal = commit(SetkaState(layout: next, settings: settings), operation: .rebuildByCategories,
                             actor: actor, reason: reason)
        if refusal == nil { currentPage = 0 }
        return refusal
    }

    // MARK: - Откат

    /// Вернуть состояние из снимка. Сам изменяющая операция — гейт как у прочих.
    ///
    /// ЗАЩИТА ОТ ОТКАТА ЧУЖОЙ РАБОТЫ. По умолчанию откатывается последняя
    /// откатываемая запись журнала. Перед восстановлением текущее состояние
    /// сверяется с отпечатком, который эта запись оставила в поле `state_after`.
    /// Совпало — с тех пор никто ничего не менял, восстанавливать безопасно.
    /// Не совпало — Антон (или кто-то ещё) уже переставил иконки после действия
    /// ИИ, и восстановление снимка стёрло бы ЕГО работу. Тогда отказ `срок`:
    /// снимок протух, и мы не трогаем ничего.
    ///
    /// nil — откат выполнен; иначе отказ из закрытого словаря.
    @discardableResult
    func undo(actor: SetkaActor = .human, reason: String? = nil,
              entryID: String? = nil) -> IPCRefusal? {
        let arguments = JournalArguments(entry: entryID)
        if let refusal = admit(.undo, actor: actor, reason: reason, arguments: arguments) {
            return refusal
        }
        // Снимки и журнал пишутся на служебной очереди; дожидаемся её, иначе
        // можно прочитать журнал без только что дописанной строки.
        SetkaAudit.flush()
        let entries = Journal.tail(limit: 200)

        // Решение (в том числе защита от отката чужой работы) живёт в ядре
        // и покрыто тестами — см. UndoPlan.decide.
        let decision = UndoPlan.decide(entries: entries, currentStateHash: auditState.hash,
                                       requestedEntryID: entryID)
        guard case .restore(let target) = decision else {
            guard case .refuse(let refusal) = decision else { return nil }
            return refuseUndo(refusal, actor: actor, reason: reason, arguments: arguments)
        }
        guard let snapshotID = target.snapshotBefore,
              let snapshot = SnapshotStore.read(id: snapshotID) else {
            return refuseUndo(.corrupted, actor: actor, reason: reason, arguments: arguments)
        }

        // Снимок перед самим откатом: откат отката = возврат вперёд.
        let refusal = commit(snapshot.state, operation: .undo, actor: actor, reason: reason,
                             arguments: JournalArguments(entry: target.id))
        if refusal == nil { selectedID = nil; openGroupID = nil }
        return refusal
    }

    private func refuseUndo(_ refusal: IPCRefusal, actor: SetkaActor, reason: String?,
                            arguments: JournalArguments) -> IPCRefusal {
        NSLog("Сетка: откат отказан кодом %@", refusal.rawValue)
        note(.undo, actor: actor, reason: reason, arguments: arguments,
             snapshot: nil, stateAfter: nil, result: .refused(refusal))
        return refusal
    }

    /// Имя текущей страницы (страницы-категории именованы).
    var currentPageName: String? {
        guard searchQuery.isEmpty,
              layout.pages.indices.contains(currentPage) else { return nil }
        return layout.pages[currentPage].name
    }

    // MARK: - Группы

    func group(withID id: String) -> GroupNode? {
        LayoutOps.findGroup(id: id, in: layout)
    }

    // MARK: - Страницы: создание при переносе, очистка пустых, управление

    /// Пустая страница в конец — когда иконку тянут за правый край последней.
    func createTrailingPageForDrag() {
        guard DragController.shared.isDragging, searchQuery.isEmpty else { return }
        guard let last = layout.pages.last, !last.nodes.isEmpty else { return }
        updateLayout { $0.pages.append(Page()) }
    }

    /// Страницы без иконок исчезают (кроме единственной).
    func cleanupEmptyPages() {
        guard folderDropPrompt == nil else { return } // дождаться решения диалога
        updateLayout { layout in
            guard layout.pages.count > 1 else { return }
            layout.pages.removeAll { $0.nodes.isEmpty }
            if layout.pages.isEmpty { layout.pages = [Page()] }
        }
        currentPage = min(currentPage, max(pages.count - 1, 0))
    }

    /// Поменять страницы местами (менеджер страниц). «Главная» следует за своей страницей.
    @discardableResult
    func movePage(from: Int, to: Int) -> Bool {
        guard layout.pages.indices.contains(from), layout.pages.indices.contains(to),
              from != to, admit(.layout, actor: .human, reason: nil) == nil else { return false }
        func destination(_ i: Int) -> Int { i == from ? to : (i == to ? from : i) }
        var next = auditState
        next.layout.pages.swapAt(from, to)
        next.settings.homePage = destination(settings.homePage)
        let selected = destination(currentPage)
        // The layout can be saved before a journal failure. Keep the warning, but
        // follow the applied page. Search has an independent cursor.
        _ = commit(next, operation: .layout, actor: .human, reason: nil)
        guard auditState == next else { return false }
        if searchQuery.isEmpty { currentPage = selected }
        return true
    }

    func renamePage(_ index: Int, to name: String) {
        guard layout.pages.indices.contains(index) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        updateLayout { $0.pages[index].name = trimmed.isEmpty ? nil : trimmed }
    }

    func setHomePage(_ index: Int) {
        var fresh = settings
        fresh.homePage = index
        applySettings(fresh, persist: true)
    }

    /// Менеджер страниц открыт.
    @Published var showPageManager = false

    // MARK: - Диалог «папка на папку»

    struct FolderDropPrompt: Equatable {
        let draggedID: String
        let targetID: String
        let draggedName: String
        let targetName: String
        let canNest: Bool
    }

    @Published var folderDropPrompt: FolderDropPrompt?

    func presentFolderDropPrompt(draggedID: String, targetID: String) {
        guard let dragged = group(withID: draggedID),
              let target = group(withID: targetID) else { return }
        folderDropPrompt = FolderDropPrompt(
            draggedID: draggedID,
            targetID: targetID,
            draggedName: dragged.name,
            targetName: target.name,
            canNest: LayoutOps.canNest(draggedID: draggedID, into: targetID, in: layout)
        )
    }

    func resolveFolderDrop(merge: Bool) {
        guard let prompt = folderDropPrompt else { return }
        updateLayout { layout in
            if merge {
                LayoutOps.mergeGroups(draggedID: prompt.draggedID,
                                      into: prompt.targetID, in: &layout)
            } else {
                LayoutOps.nestGroup(draggedID: prompt.draggedID,
                                    into: prompt.targetID, in: &layout)
            }
        }
        folderDropPrompt = nil
        cleanupEmptyPages()
    }

    func cancelFolderDrop() {
        folderDropPrompt = nil
        cleanupEmptyPages()
    }

    func renameGroup(id: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        updateLayout { layout in
            guard let (p, i) = LayoutOps.locate(nodeID: "group:\(id)", in: layout),
                  case .group(var group) = layout.pages[p].nodes[i] else { return }
            group.name = trimmed
            layout.pages[p].nodes[i] = .group(group)
        }
    }

    /// Разгруппировать: содержимое группы встаёт на её место (работает и для вложенных).
    func ungroup(id: String) {
        updateLayout { layout in
            guard let group = LayoutOps.findGroup(id: id, in: layout) else { return }
            if let parentID = LayoutOps.parentGroupID(of: id, in: layout) {
                LayoutOps.mutateGroup(id: parentID, in: &layout) { p in
                    var parent = p
                    if let i = parent.children.firstIndex(where: { $0.id == "group:\(id)" }) {
                        parent.children.replaceSubrange(i ... i, with: group.children)
                    }
                    return parent
                }
            } else if let (p, i) = LayoutOps.locate(nodeID: "group:\(id)", in: layout) {
                layout.pages[p].nodes.replaceSubrange(i ... i, with: group.children)
            }
        }
        if openGroupID == id { openGroupID = nil }
    }

    /// Индекс ячейки страницы под точкой (для выноса из группы).
    func dropIndexOnPage(at point: CGPoint) -> Int? {
        DragController.shared.pageMetrics.indexAt(point)
    }

    /// Изменение раскладки (drag-and-drop, группы) с автосохранением.
    /// Из интерфейса актор всегда `человек` — отсюда значение по умолчанию.
    @discardableResult
    func updateLayout(actor: SetkaActor = .human, reason: String? = nil,
                      _ transform: (inout GridLayout) -> Void) -> Bool {
        guard admit(.layout, actor: actor, reason: reason) == nil else { return false }
        var copy = layout
        transform(&copy)
        // Раскладка не изменилась — ни снимка, ни строки в журнале. Этот путь
        // дёргается спекулятивно (уборка пустых страниц после каждого переноса),
        // и пустые снимки вытеснили бы из кольца настоящие.
        guard copy != layout else { return false }
        return commit(SetkaState(layout: copy, settings: settings), operation: .layout,
                      actor: actor, reason: reason) == nil
    }

    // MARK: - Запуск

    func launch(_ item: AppItem) {
        guard !showingWelcome, !showingInfo else { return }
        launchRevision &+= 1
        let request = launchRevision
        launchFailure = nil
        if item.url.pathExtension.lowercased() == "html" {
            // Resolve the user's browser, not the file handler or a command from
            // the manifest. No URL from the prototype is passed to the launcher.
            guard item.isDev, let scheme = URL(string: "https://example.invalid/"),
                  let browser = NSWorkspace.shared.urlForApplication(toOpen: scheme),
                  DevApps.permitsHTMLPreview(at: item.url) else {
                launchFailure = LocalizedNotice("Не удалось открыть «\(item.name)». Проверь браузер и путь к index.html.", "Could not open “\(item.name)”. Check the browser and the path to index.html.")
                return
            }
            NSWorkspace.shared.open([item.url], withApplicationAt: browser,
                                    configuration: NSWorkspace.OpenConfiguration()) { [weak self] app, error in
                let opened = app != nil && error == nil
                Task { @MainActor in
                    guard let self, self.launchRevision == request else { return }
                    if opened { OverlayController.shared.hide() }
                    else { self.launchFailure = LocalizedNotice("Не удалось открыть «\(item.name)» в браузере.", "Could not open “\(item.name)” in the browser.") }
                }
            }
            return
        }
        // Check the approved path again. Never follow a different shortcut as a fallback.
        if item.isDev && !DevApps.permitsWorkshopLaunch(at: item.url, appID: item.appID) {
            launchFailure = FileManager.default.fileExists(atPath: item.path)
                ? LocalizedNotice("Не удалось подтвердить путь к «\(item.name)». Проверь привязку на полке.", "Could not verify the path to “\(item.name)”. Check the link on the shelf.")
                : LocalizedNotice("«\(item.name)» не найдено по пути из карточки. Обнови ярлык на полке.", "“\(item.name)” was not found at the saved path. Update the shortcut on the shelf.")
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: item.url, configuration: config) { [weak self] app, error in
            let opened = app != nil && error == nil
            Task { @MainActor in
                guard let self, self.launchRevision == request else { return }
                if opened {
                    OverlayController.shared.hide()
                } else {
                    self.launchFailure = LocalizedNotice("macOS не удалось открыть «\(item.name)». Проверь приложение.", "macOS could not open “\(item.name)”. Check the app.")
                }
            }
        }
    }

    var keyboardNodes: [GridNode] {
        if let id = openGroupID, let group = group(withID: id) { return group.children }
        return currentPageNodes
    }

    private func activateSelection() {
        let nodes = keyboardNodes
        guard let node = nodes.first(where: { $0.id == selectedID }) ?? nodes.first else { return }
        switch node {
        case .app(let path):
            if let item = appsByPath[path] { launch(item) }
        case .group(let group):
            openGroupID = group.id
        }
    }

    // MARK: - Показ/скрытие

    func willShow() {
        // A late completion must not hide a newly opened grid.
        launchRevision &+= 1
        launchFailure = nil
        showingInfo = false
        resetScrolling()
        searchQuery = ""
        selectedID = nil
        openGroupID = nil
        showPageManager = false
        currentPage = min(settings.homePage, max(pages.count - 1, 0))
        if profileAvailable(), appsByPath.isEmpty { rescan() }
    }

    // MARK: - Клавиатура

    /// Esc: шаг назад — диалог → менеджер страниц → группа → поиск → закрытие.
    func handleEscape() {
        if showingWelcome {
            if welcomeStorage { welcomeStorage = false; return }
            closeWelcome()
        } else if showingInfo {
            showingInfo = false
        } else if settingsPreview != nil {
            closeSettingsPreview()
        } else if folderDropPrompt != nil {
            cancelFolderDrop()
        } else if showPageManager {
            showPageManager = false
        } else if let groupID = openGroupID {
            // Из вложенной группы возвращаемся в родительскую.
            openGroupID = LayoutOps.parentGroupID(of: groupID, in: layout)
        } else if !searchQuery.isEmpty {
            searchQuery = ""
        } else {
            OverlayController.shared.hide()
        }
    }

    /// true — событие обработано и дальше не идёт.
    func handleKey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return false }
        // The panel monitors keyDown only. Holding Return on the last step must
        // not launch a grid item when the card disappears. A fresh press ends
        // the suppression for that key, even if other keys were pressed.
        if event.isARepeat {
            if modalKeyCodes.contains(event.keyCode) { return true }
        } else {
            modalKeyCodes.remove(event.keyCode)
        }
        if showingWelcome || showingInfo {
            guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return false }
            modalKeyCodes.insert(event.keyCode)
            guard !event.isARepeat else { return true }
            if welcomeStorage && event.keyCode != 53 { return false }
            switch event.keyCode {
            case 53: handleEscape()
            case 36, 76, 124: advanceWelcome()
            case 123: previousWelcome()
            case 48, 49: return false // Tab and Space belong to the card's controls.
            default: break
            }
            return true
        }
        if settingsPreview != nil {
            guard event.keyCode == 53 else { return false }
            closeSettingsPreview()
            return true
        }
        if showPageManager { return PageManagerInput.handleKey(event, editing: textEditingIsActive) }
        // Имя папки/страницы редактирует TextField, не глобальная навигация.
        guard !textEditingIsActive else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command) || flags.contains(.control) { return false }

        switch event.keyCode {
        case 53: // Esc
            handleEscape()
            return true
        case 36, 76: // Return / Enter
            activateSelection()
            return true
        case 123: moveSelection(dx: -1, dy: 0); return true
        case 124: moveSelection(dx: 1, dy: 0); return true
        case 125: moveSelection(dx: 0, dy: 1); return true
        case 126: moveSelection(dx: 0, dy: -1); return true
        case 116: if openGroupID == nil { goToPage(currentPage - 1) }; return true // Page Up
        case 121: if openGroupID == nil { goToPage(currentPage + 1) }; return true // Page Down
        case 48: // Tab — следующая страница
            if openGroupID == nil {
                goToPage(event.modifierFlags.contains(.shift) ? currentPage - 1 : currentPage + 1)
            }
            return true
        default:
            // Символы и Backspace идут в фокусированное поле поиска.
            return false
        }
    }

    func goToPage(_ index: Int) {
        let clamped = min(max(index, 0), max(pages.count - 1, 0))
        guard clamped != currentPage else { return }
        currentPage = clamped
        selectedID = nil
    }

    private func moveSelection(dx: Int, dy: Int) {
        let nodes = keyboardNodes
        guard !nodes.isEmpty else { return }
        let inGroup = openGroupID != nil
        let cols = inGroup ? 4 : settings.columns

        guard let idx = nodes.firstIndex(where: { $0.id == selectedID }) else {
            selectedID = nodes[0].id
            return
        }

        let col = idx % cols + dx
        let row = idx / cols + dy

        if col < 0 {
            if !inGroup, currentPage > 0 {
                goToPage(currentPage - 1)
                selectedID = currentPageNodes.last?.id
            }
            return
        }
        if col >= cols {
            if !inGroup, currentPage < pages.count - 1 {
                goToPage(currentPage + 1)
                selectedID = currentPageNodes.first?.id
            }
            return
        }
        guard row >= 0 else { return }

        let newIdx = row * cols + col
        if newIdx < nodes.count {
            selectedID = nodes[newIdx].id
        } else if dy > 0 {
            selectedID = nodes.last?.id
        }
    }

    // MARK: - Прокрутка: страницы «прилипают» к пальцам, доводка на отпускании

    private var dragAccumulator: CGFloat = 0
    private var lastDragDelta: CGFloat = 0

    func resetScrolling() {
        scrollRouting.reset()
        resetPan()
    }

    private func resetPan() {
        dragAccumulator = 0
        lastDragDelta = 0
        if PagingState.shared.dragOffset != 0 { PagingState.shared.dragOffset = 0 }
    }

    @discardableResult
    func handleScroll(_ event: NSEvent) -> Bool {
        if showingInfo { return true }
        guard !showingWelcome else { return false }
        guard settingsPreview == nil, openGroupID == nil, folderDropPrompt == nil else { return false }
        if showPageManager && textEditingIsActive { return true }
        var point = event.locationInWindow
        if let view = event.window?.contentView {
            point = view.convert(point, from: nil)
            if !view.isFlipped { point.y = view.bounds.height - point.y }
        }
        let action = scrollRouting.action(
            x: event.scrollingDeltaX, y: event.scrollingDeltaY,
            precise: event.hasPreciseScrollingDeltas, time: event.timestamp,
            phase: event.phase, momentum: event.momentumPhase,
            insideShelf: settings.showWorkshop && DragController.shared.shelfFrame.contains(point),
            pageManager: showPageManager)
        switch action {
        case .handled: break
        case .native: return false
        case .moveShelf(let distance): WorkshopWheel.move(by: distance)
        case .step(let step):
            if showPageManager { PageManagerInput.turn(by: step) }
            else { goToPage(currentPage + step) }
        case .pan(let delta):
            if event.phase.contains(.began) { resetPan() }
            if delta != 0 {
                let width = max(PagingState.shared.width, 1)
                panPages(accumulated: min(max(dragAccumulator + delta, -width), width))
            }
        case .cancel: resetPan()
        case .settle: settlePages()
        }
        return true
    }

    /// Панорамирование зажатой ЛКМ по пустому месту (как свайп тачпадом).
    func panPages(accumulated: CGFloat) {
        lastDragDelta = accumulated - dragAccumulator
        dragAccumulator = accumulated
        PagingState.shared.dragOffset = rubberBanded(accumulated)
    }

    func endPanPages() {
        settlePages()
    }

    /// За краями первой/последней страницы движение вязнет (резинка).
    private func rubberBanded(_ raw: CGFloat) -> CGFloat {
        let width = max(PagingState.shared.width, 1)
        let total = -CGFloat(currentPage) * width + raw
        let pageCount = searchQuery.isEmpty ? layout.pages.count : pages.count
        let minTotal = -CGFloat(max(pageCount - 1, 0)) * width
        if total > 0 {
            return raw - total + total * 0.25
        }
        if total < minTotal {
            let excess = total - minTotal
            return raw - excess + excess * 0.25
        }
        return raw
    }

    /// Отпускание: открывается страница, занявшая большую часть экрана (или флик).
    private func settlePages() {
        let paging = PagingState.shared
        let step = PageWheel.swipeStep(offset: paging.dragOffset, width: paging.width,
                                       lastDelta: lastDragDelta)
        let target = min(max(currentPage + step, 0), max(pages.count - 1, 0))

        dragAccumulator = 0
        lastDragDelta = 0
        withAnimation(settings.reduceMotion ? nil : .spring(duration: 0.32, bounce: 0.14)) {
            currentPage = target
            paging.dragOffset = 0
        }
        selectedID = nil
    }
}

extension AppState {
    var storageTransferReady: Bool {
        profile != nil && workshopStorageReady && !hasGridSettingsChanges && themePreview == nil && !sortedApps.isEmpty
    }

    private func storageUnavailable(_ error: Error) {
        settingsStore.stopWatching()
        storageError = error.localizedDescription
        persistenceError = L10n.text("Профиль недоступен. Проверь «Хранение данных» в настройках.", "Profile unavailable. Check Data Storage in Settings.")
    }

    private func profileAvailable() -> Bool {
        guard storageError == nil, !storageBusy else { return false }
        do { try profile?.validate(storageDirectory); return true }
        catch { storageUnavailable(error); return false }
    }

    func refreshStorageStatus() {
        guard profile != nil, !storageBusy else { return }
        _ = profileAvailable()
        refreshWorkshopLocation()
    }

    private func refreshWorkshopLocation() {
        do {
            workshopLocation = try WorkshopLocation(home: storageHome).current()
            workshopLocationError = nil
        } catch {
            workshopLocation = nil
            workshopLocationError = error.localizedDescription
        }
    }

    private func readyProfile(requiresApps: Bool = false) throws -> ProfileStorage {
        guard !storageBusy, !layoutReloadInProgress, !hasGridSettingsChanges, themePreview == nil
        else { throw TransferError.pending }
        guard let profile, profileAvailable(), !settingsNeedsRecovery, !layoutNeedsRecovery
        else { throw TransferError.unavailable }
        if requiresApps && sortedApps.isEmpty { throw TransferError.noScan }
        return profile
    }

    func storageDestination(parent: URL?) throws -> URL {
        let profile = try readyProfile()
        return try profile.destination(for: parent)
    }

    func moveProfile(to parent: URL?) async throws {
        await waitForPendingScan()
        let profile = try readyProfile()
        let target = try storageDestination(parent: parent)
        guard target.path != storageDirectory.path else { return }
        let state = auditState
        storageBusy = true
        defer { storageBusy = false }
        settingsStore.stopWatching()
        do {
            let directory = try await Task.detached {
                try profile.move(to: parent, state: state)
            }.value
            bindStores(directory)
            watchSettings()
        } catch {
            watchSettings()
            throw error
        }
    }

    func restoreLocalProfile() async throws {
        try await reconnectProfile(restore: true)
    }

    /// The original folder takes priority. Restoring an older snapshot requires
    /// a separate confirmation and never removes anything on the absent disk.
    func reconnectProfile(restore: Bool = false) async throws {
        guard let profile, storageError != nil, !storageBusy else { throw TransferError.unavailable }
        storageBusy = true
        do {
            let directory = try await Task.detached {
                try restore ? profile.recoverDefault() : profile.current()
            }.value
            try profile.validate(directory)
            bindStores(directory)
            loadStores()
            guard !settingsNeedsRecovery, !layoutNeedsRecovery else { throw TransferError.unavailable }
        } catch {
            storageBusy = false
            storageUnavailable(error)
            throw error
        }
        storageBusy = false
        persistenceError = nil
        if settingsPreview != nil { resetGridSettingsPreview() }
        statusUpdater(settings.showMenuBarIcon)
        rescan()
        await waitForPendingScan()
    }

    func validateWorkshopFolder(_ root: URL) throws {
        _ = try readyProfile()
        try WorkshopLocation(home: storageHome).validate(root)
    }

    func chooseWorkshopFolder(_ url: URL?) async throws {
        _ = try readyProfile()
        try WorkshopLocation(home: storageHome).set(url)
        refreshWorkshopLocation()
        guard workshopLocation?.path == url?.path else { throw TransferError.changed }
        rescan()
        await waitForPendingScan()
    }

    func exportProfile(to url: URL) async throws {
        await waitForPendingScan()
        _ = try readyProfile(requiresApps: true)
        guard !ProfileTransfer.contains(storageHome, url), !ProfileTransfer.contains(storageDirectory, url)
        else { throw TransferError.overlap }
        let state = auditState, apps = sortedApps
        try await Task.detached {
            try ProfileTransfer.write(PortableProfile.export(state: state, apps: apps), to: url)
        }.value
    }

    private func proposal(_ data: Data) throws -> ProfileProposal {
        let before = auditState
        let preview = try PortableProfile.preview(data: data, current: before, apps: sortedApps)
        return ProfileProposal(before: before, directory: storageDirectory,
                               revision: iconRevision, preview: preview)
    }

    func prepareImport(from url: URL) async throws -> ProfileProposal {
        let data = try await Task.detached { try ProfileTransfer.read(url) }.value
        await waitForPendingScan()
        _ = try readyProfile(requiresApps: true)
        return try proposal(data)
    }

    /// The interface confirms the immutable preview. The selected file is never reopened.
    func applyImport(_ proposal: ProfileProposal) async throws {
        await waitForPendingScan()
        let profile = try readyProfile(requiresApps: true)
        guard proposal.directory == storageDirectory, proposal.before == auditState,
              proposal.revision == iconRevision else { throw TransferError.changed }
        let next = proposal.preview.state
        guard next != auditState else { return }
        guard admit(.importProfile, actor: .human, reason: nil) == nil else { throw TransferError.access }
        try profile.backup(state: proposal.before)
        guard commit(next, operation: .importProfile, actor: .human, reason: nil) == nil
        else { throw TransferError.unavailable }
        openGroupID = nil
        selectedID = nil
        searchQuery = ""
        currentPage = min(settings.homePage, max(0, layout.pages.count - 1))
        if settingsPreview != nil { resetGridSettingsPreview() }
    }

    func exportForAgent(actor: SetkaActor, reason: String?) throws -> URL {
        guard (actor == .agent || actor == .lana), controlMode,
              ReasonGate.refusal(actor: actor, reason: reason) == nil else { throw TransferError.access }
        _ = try readyProfile(requiresApps: true)
        let data = try PortableProfile.export(state: auditState, apps: sortedApps)
        let url = try ProfileTransfer.exchange(home: storageHome, create: true)
            .appendingPathComponent("Setka-\(UUID().uuidString).json")
        try ProfileTransfer.write(data, to: url)
        return url
    }

    func previewForAgent(name: String, actor: SetkaActor, reason: String?) throws -> ProfileProposal {
        guard (actor == .agent || actor == .lana), controlMode, IPCStorageRequest.validName(name)
        else { throw TransferError.access }
        _ = try readyProfile(requiresApps: true)
        let url = try ProfileTransfer.exchange(home: storageHome, create: false).appendingPathComponent(name)
        return try proposal(ProfileTransfer.read(url, forAgent: true))
    }
}
