import Testing
import AppKit
import Foundation
import ImageIO
import SetkaCore
@testable import SetkaApp

@Suite("V1: подтверждённое состояние без окон")
@MainActor struct Phase2RuntimeTests {
    @MainActor final class Fixture {
        let root: URL
        let settings: SettingsStore
        let layout: LayoutStore
        var snapshots: [SetkaState] = []
        var entries: [JournalEntry] = []
        init(blockLayout: Bool = false) throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("setka-runtime-\(UUID())")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            settings = SettingsStore(fileURL: root.appendingPathComponent("settings.json"))
            #expect(settings.save(Settings()))
            if blockLayout {
                let file = root.appendingPathComponent("blocker")
                try Data([1]).write(to: file)
                layout = LayoutStore(fileURL: file.appendingPathComponent("layout.json"))
            } else {
                layout = LayoutStore(fileURL: root.appendingPathComponent("layout.json"))
                #expect(layout.save(Layout(pages: [Page(name: "Original", nodes: [.app(path: "/A.app")])])))
            }
        }
        deinit { try? FileManager.default.removeItem(at: root) }
        func state(scan: (@Sendable () async -> [AppItem])? = nil,
                   snapshotFails: Bool = false, journalFails: Bool = false) -> AppState {
            AppState(settingsStore: settings, layoutStore: layout, startWatching: false,
                snapshotWriter: { [self] state in
                    if snapshotFails { throw CocoaError(.fileWriteUnknown) }
                    snapshots.append(state); return UUID().uuidString
                }, recordWriter: { [self] entry in
                    if journalFails { throw CocoaError(.fileWriteUnknown) }
                    entries.append(entry)
                }, scanOverride: scan, modeReader: { false }, modeWriter: { _ in false }, statusUpdater: { _ in })
        }
    }

    @Test("Addressed status reads loaded shelf without rescanning or persistence")
    func addressedStatusDoesNotMutate() async throws {
        let fixture = try Fixture()
        let path = "/not/on/disk/Card.app"
        let state = fixture.state(scan: { [AppItem(path: path, name: "Loaded", bundleID: nil, isDev: true, stage: "beta")] })
        #expect(state.rescan() == nil)
        await state.waitForPendingScan()
        var settings = state.settings; settings.showWorkshop = false
        #expect(state.applySettings(settings, persist: true) == nil)
        let beforeSettings = try Data(contentsOf: fixture.root.appendingPathComponent("settings.json"))
        let beforeLayout = try Data(contentsOf: fixture.root.appendingPathComponent("layout.json"))
        let snapshots = fixture.snapshots.count, entries = fixture.entries.count
        let revision = state.iconRevision
        let loaded = state.workshopCardStatus(path: path)
        #expect(loaded.ok && loaded.workshopCard?.loaded == true)
        #expect(loaded.workshopCard?.workshopEnabled == false)
        #expect(state.workshopCardStatus(path: "/unknown/Card.app").workshopCard?.loaded == false)
        #expect(state.workshopCardStatus(path: "relative").refusal == .required)
        #expect(fixture.snapshots.count == snapshots && fixture.entries.count == entries)
        #expect(try Data(contentsOf: fixture.root.appendingPathComponent("settings.json")) == beforeSettings)
        #expect(try Data(contentsOf: fixture.root.appendingPathComponent("layout.json")) == beforeLayout)
        #expect(state.iconRevision == revision && !state.controlMode)
    }

    @Test("Grid preview reflows live and persists only one applied change")
    func gridPreviewDoesNotPersistUntilApply() throws {
        let fixture = try Fixture()
        let original = Layout(pages: [Page(name: "Проверка", nodes: (1...13).map { .app(path: "/App\($0).app") })])
        try #require(fixture.layout.save(original))
        let state = fixture.state()
        let initialSettings = state.settings
        state.openSettingsPreview()
        var draft = try #require(state.settingsPreview)
        draft.rows = 2
        state.changeGridSettingsPreview(draft)
        draft.columns = 3
        state.changeGridSettingsPreview(draft)
        draft.iconSize = 80
        state.changeGridSettingsPreview(draft)
        let preview = state.layoutForSettingsPreview

        #expect(preview.pages.map { $0.nodes.count } == [6, 6, 1])
        #expect(preview.allAppPaths == original.allAppPaths)
        #expect(state.settingsForPresentation.iconSize == 80)
        #expect(state.layout == original && state.settings == initialSettings)
        #expect(try fixture.layout.loadChecked() == original)
        #expect(try fixture.settings.loadChecked() == initialSettings)
        #expect(fixture.snapshots.isEmpty && fixture.entries.isEmpty)

        #expect(state.applyGridSettingsPreview())
        #expect(state.settingsPreview != nil && !state.hasGridSettingsChanges)
        #expect(state.layout == preview && state.settings.columns == 3 && state.settings.rows == 2)
        #expect(try fixture.layout.loadChecked() == preview)
        #expect(try fixture.settings.loadChecked() == state.settings)
        #expect(fixture.snapshots.count == 1 && fixture.entries.count == 1)
        #expect(state.applyGridSettingsPreview())
        #expect(fixture.entries.count == 1)
    }

    @Test("Escape discards a grid draft and a failed save keeps it available")
    func gridPreviewCancelAndFailure() throws {
        let fixture = try Fixture()
        let state = fixture.state(snapshotFails: true)
        let original = state.settings
        state.openSettingsPreview()
        var draft = try #require(state.settingsPreview)
        draft.columns = 3
        state.changeGridSettingsPreview(draft)

        #expect(!state.applyGridSettingsPreview())
        #expect(state.hasGridSettingsChanges && state.settingsForPresentation.columns == 3)
        #expect(state.settings == original)
        #expect(try fixture.settings.loadChecked() == original)
        state.handleEscape()
        #expect(state.settingsPreview == nil && state.settingsForPresentation == original)
        #expect(fixture.entries.isEmpty)
    }

    @Test("Grid draft keeps its edits and merges unrelated settings")
    func gridPreviewMergesCurrentSettings() throws {
        let fixture = try Fixture()
        let state = fixture.state()
        state.openSettingsPreview()
        var draft = GridSettingsDraft(state.settingsForPresentation)
        draft.rows = 3
        state.changeGridSettingsPreview(draft)

        var incoming = state.settings
        incoming.columns += 1
        incoming.showWorkshop.toggle()
        #expect(state.applySettings(incoming, persist: true) == nil)
        #expect(state.settingsForPresentation.rows == 3)
        #expect(state.settingsForPresentation.columns == incoming.columns)

        draft = GridSettingsDraft(state.settingsForPresentation)
        draft.columns -= 1
        state.changeGridSettingsPreview(draft)
        #expect(state.applyGridSettingsPreview())
        #expect(state.settings.columns == incoming.columns - 1)
        #expect(state.settings.rows == 3 && state.settings.showWorkshop == incoming.showWorkshop)
    }

    @Test("Снимок не записан: память и настройки на диске не меняются")
    func failedSnapshotDoesNotApply() throws {
        let fixture = try Fixture()
        let state = fixture.state(snapshotFails: true)
        let old = state.settings
        var fresh = old; fresh.columns = 3
        #expect(state.applySettings(fresh, persist: true) == .corrupted)
        #expect(state.settings == old)
        #expect(try fixture.settings.loadChecked() == old)
        #expect(fixture.entries.isEmpty)
        #expect(state.persistenceError != nil)
        state.dismissPersistenceError()
        #expect(state.persistenceError == nil)
    }

    @Test("Ошибка второй записи откатывает первую, успех не журналируется")
    func layoutFailureRollsBackSettings() throws {
        let fixture = try Fixture(blockLayout: true)
        let state = fixture.state()
        let old = state.settings
        var fresh = old; fresh.columns = 3
        #expect(state.applySettings(fresh, persist: true) == .corrupted)
        #expect(state.settings == old)
        #expect(try fixture.settings.loadChecked() == old)
        #expect(fixture.entries.isEmpty)
    }

    @Test("Ошибка журнала видна после сохранения, отказ mode не поднимает режим")
    func journalAndModeFailuresAreVisible() throws {
        let fixture = try Fixture()
        let state = fixture.state(journalFails: true)
        var fresh = state.settings; fresh.iconSize = 80
        #expect(state.applySettings(fresh, persist: true) == .corrupted)
        #expect(try fixture.settings.loadChecked().iconSize == 80)
        #expect(state.persistenceError != nil)
        state.setControlMode(true)
        #expect(!state.controlMode)
        #expect(state.persistenceError != nil)
    }

    actor DelayedScan {
        var continuations: [CheckedContinuation<[AppItem], Never>] = []
        func scan() async -> [AppItem] { await withCheckedContinuation { continuations.append($0) } }
        func waitForRequests(_ count: Int) async {
            while continuations.count < count { await Task.yield() }
        }
        func finish(_ index: Int, paths: [String]) {
            continuations[index].resume(returning: paths.map { AppItem(path: $0, name: $0, bundleID: nil) })
        }
    }

    @Test("Снимок скана включает правку человека во время ожидания")
    func scanSnapshotIsTakenAtApplication() async throws {
        let fixture = try Fixture()
        let scan = DelayedScan()
        let state = fixture.state(scan: { await scan.scan() })
        #expect(state.rescan() == nil)
        await scan.waitForRequests(1)
        #expect(state.updateLayout { $0.pages[0].name = "Human edit" })
        await scan.finish(0, paths: ["/A.app", "/B.app"])
        await state.waitForPendingScan()
        #expect(state.layout.pages.first?.name == "Human edit")
        #expect(fixture.snapshots.last?.layout.pages.first?.name == "Human edit")
        #expect(fixture.snapshots.last?.layout.allAppPaths == ["/A.app"])
        #expect(fixture.entries.last?.operation == .rescan)
    }

    @Test("Поздний старый скан не заменяет уже принятый новый")
    func staleScanCannotReplaceNewer() async throws {
        let fixture = try Fixture()
        let scan = DelayedScan()
        let state = fixture.state(scan: { await scan.scan() })
        state.rescan(); let first = state.pendingScanTask
        await scan.waitForRequests(1)
        state.rescan(); let second = state.pendingScanTask
        await scan.waitForRequests(2)
        await scan.finish(1, paths: ["/A.app", "/B.app"])
        await second?.value
        await scan.finish(0, paths: ["/A.app", "/OLD.app"])
        await first?.value
        #expect(state.appsByPath["/B.app"] != nil)
        #expect(state.appsByPath["/OLD.app"] == nil)
        #expect(fixture.entries.filter { $0.operation == .rescan }.count == 1)
    }

    private func key(_ code: UInt16) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
            isARepeat: false, keyCode: code)!
    }

    @Test("Клавиатура папки выбирает её детей, редактор получает клавиши сам")
    func folderKeyboardAndEditor() throws {
        let fixture = try Fixture()
        let state = fixture.state()
        let child = GroupNode(id: "child", name: "Child", items: [])
        let parent = GroupNode(id: "parent", name: "Parent", children: [.group(child), .app(path: "/A.app")])
        #expect(state.updateLayout { $0.pages = [Page(nodes: [.group(parent)])] })
        state.openGroupID = "parent"
        #expect(state.handleKey(key(124)))
        #expect(state.selectedID == "group:child")
        #expect(state.handleKey(key(36)))
        #expect(state.openGroupID == "child")
        state.textEditingIsActive = true
        #expect(!state.handleKey(key(36)))
        #expect(!state.handleKey(key(123)))
        #expect(!state.handleKey(key(53)))
    }

    @Test("Тот же путь custom PNG после замены получает новый кэш")
    func cacheRefreshAtSamePath() async throws {
        let fixture = try Fixture()
        let path = fixture.root.appendingPathComponent("icon.png")
        func write(_ red: CGFloat, date: Date) throws {
            let context = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8,
                bytesPerRow: 256, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(CGColor(red: red, green: 0, blue: 1 - red, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
            let destination = CGImageDestinationCreateWithURL(path as CFURL, "public.png" as CFString, 1, nil)!
            CGImageDestinationAddImage(destination, context.makeImage()!, nil)
            #expect(CGImageDestinationFinalize(destination))
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: path.path)
        }
        try write(1, date: Date(timeIntervalSince1970: 1_700_000_000))
        let firstKey = IconCache.fingerprint(path.path)
        let first = await IconCache.shared.icon(for: "/unused.app", pixelSize: 64, customIconFile: path.path)
        try write(0, date: Date(timeIntervalSince1970: 1_700_000_001))
        let secondKey = IconCache.fingerprint(path.path)
        let second = await IconCache.shared.icon(for: "/unused.app", pixelSize: 64, customIconFile: path.path)
        #expect(firstKey != secondKey)
        #expect(first !== second)
        #expect(first.tiffRepresentation != second.tiffRepresentation)
    }
}

extension Phase2RuntimeTests {
    @Test("Повреждённый layout переживает автоматический rescan побайтно")
    func corruptLayoutCannotBeOverwrittenByAutomaticScan() async throws {
        let fixture = try Fixture()
        let file = fixture.root.appendingPathComponent("layout.json")
        let original = Data("{ damaged-layout".utf8)
        try original.write(to: file)
        let state = fixture.state(scan: { [AppItem(path: "/A.app", name: "A", bundleID: nil)] })
        state.rescan(actor: .file)
        await state.waitForPendingScan()
        #expect(try Data(contentsOf: file) == original)
        #expect(fixture.snapshots.isEmpty)
        #expect(fixture.entries.isEmpty)
        #expect(state.persistenceError != nil)
        #expect(!state.updateLayout { $0.pages = [Page()] })
        #expect(try Data(contentsOf: file) == original)
    }

    @Test("Повреждённые settings не заменяются ни rescan, ни UI-настройкой")
    func corruptSettingsCannotBeOverwrittenImplicitly() async throws {
        let fixture = try Fixture()
        let file = fixture.root.appendingPathComponent("settings.json")
        let original = Data("{ damaged-settings".utf8)
        try original.write(to: file)
        let state = fixture.state(scan: { [AppItem(path: "/A.app", name: "A", bundleID: nil)] })
        state.rescan(actor: .file)
        await state.waitForPendingScan()
        var next = state.settings; next.iconSize = 80
        #expect(state.applySettings(next, persist: true) == .corrupted)
        #expect(try Data(contentsOf: file) == original)
        #expect(fixture.snapshots.isEmpty)
    }

    @Test("Назначение scroll остаётся на полке через momentum и движение курсора")
    func scrollGestureDestinationIsLatched() {
        var routing = ScrollGestureRouting()
        let destinations = [
            routing.routesToShelf(phase: .began, momentum: [], insideShelf: true),
            routing.routesToShelf(phase: .changed, momentum: [], insideShelf: false),
            routing.routesToShelf(phase: .ended, momentum: [], insideShelf: false),
            routing.routesToShelf(phase: [], momentum: .began, insideShelf: false),
            routing.routesToShelf(phase: [], momentum: .changed, insideShelf: false),
            routing.routesToShelf(phase: [], momentum: .ended, insideShelf: false),
            routing.routesToShelf(phase: .began, momentum: [], insideShelf: false),
            routing.routesToShelf(phase: .changed, momentum: [], insideShelf: true),
            routing.routesToShelf(phase: .cancelled, momentum: [], insideShelf: true),
            routing.routesToShelf(phase: .began, momentum: [], insideShelf: true),
        ]
        #expect(destinations == [true, true, true, true, true, true, false, false, false, true])
    }
}

extension Phase2RuntimeTests {
    @Test("Явное перечтение исправленного layout снимает recovery gate")
    func explicitLayoutRecovery() async throws {
        let fixture = try Fixture()
        let file = fixture.root.appendingPathComponent("layout.json")
        try Data("broken".utf8).write(to: file)
        let state = fixture.state(scan: { [AppItem(path: "/A.app", name: "A", bundleID: nil)] })
        let repaired = Layout(pages: [Page(name: "Repaired", nodes: [.app(path: "/A.app")])])
        try JSONEncoder().encode(repaired).write(to: file)
        #expect(state.reloadLayoutFromDisk() == nil)
        await state.waitForPendingScan()
        #expect(state.layout == repaired)
        #expect(state.persistenceError == nil)
        #expect(fixture.entries.last?.operation == .reloadLayout)
    }

    @Test("Явное перечтение исправленных settings снимает recovery gate")
    func explicitSettingsRecovery() throws {
        let fixture = try Fixture()
        let file = fixture.root.appendingPathComponent("settings.json")
        try Data("broken".utf8).write(to: file)
        let state = fixture.state()
        var repaired = Settings(); repaired.iconSize = 80
        try JSONEncoder().encode(repaired).write(to: file)
        #expect(state.reloadSettingsFromDisk() == nil)
        #expect(state.settings.iconSize == 80)
        #expect(state.persistenceError == nil)
    }
}

extension Phase2RuntimeTests {
    @Test("Обычный rescan не вытесняет explicit import и не переписывает repaired байты")
    func supersededRecoveryKeepsGateClosed() async throws {
        for corruptAtStart in [true, false] {
            let fixture = try Fixture()
            let file = fixture.root.appendingPathComponent("layout.json")
            if corruptAtStart { try Data("broken".utf8).write(to: file) }
            let scan = DelayedScan()
            let state = fixture.state(scan: { await scan.scan() })
            let repaired = Layout(pages: [Page(name: "Repaired", nodes: [.app(path: "/A.app")])])
            let repairedBytes = try JSONEncoder().encode(repaired)
            try repairedBytes.write(to: file)
            #expect(state.reloadLayoutFromDisk() == nil)
            let first = state.pendingScanTask
            await scan.waitForRequests(1)
            #expect(state.rescan(actor: .file) == .busy)
            #expect(try Data(contentsOf: file) == repairedBytes)
            await scan.finish(0, paths: ["/A.app"])
            await first?.value
            #expect(try Data(contentsOf: file) == repairedBytes)
            #expect(state.layout == repaired)
            #expect(state.persistenceError == nil)
            #expect(fixture.entries.last?.result == .success)
            #expect(state.updateLayout { $0.pages[0].name = "Further edit" })
        }
    }

    @Test("Два повреждённых файла восстанавливаются одним явным reload в любом порядке")
    func bothCorruptFilesCanRecover() async throws {
        for reloadSettingsFirst in [true, false] {
            let fixture = try Fixture()
            let layoutFile = fixture.root.appendingPathComponent("layout.json")
            let settingsFile = fixture.root.appendingPathComponent("settings.json")
            try Data("broken".utf8).write(to: layoutFile)
            try Data("broken".utf8).write(to: settingsFile)
            let state = fixture.state(scan: { [AppItem(path: "/A.app", name: "A", bundleID: nil)] })
            let repairedLayout = Layout(pages: [Page(name: "Repaired", nodes: [.app(path: "/A.app")])])
            var repairedSettings = Settings(); repairedSettings.iconSize = 80
            try JSONEncoder().encode(repairedLayout).write(to: layoutFile)
            try JSONEncoder().encode(repairedSettings).write(to: settingsFile)
            let refusal = reloadSettingsFirst ? state.reloadSettingsFromDisk() : state.reloadLayoutFromDisk()
            #expect(refusal == nil)
            await state.waitForPendingScan()
            #expect(state.layout == repairedLayout)
            #expect(state.settings == repairedSettings)
            #expect(state.persistenceError == nil)
            #expect(state.updateLayout { $0.pages[0].name = "Further edit" })
        }
    }
}
