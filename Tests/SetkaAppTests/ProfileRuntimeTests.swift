import Testing
import Foundation
import SetkaCore
@testable import SetkaApp

@Suite("Хранение профиля в работе Сетки")
@MainActor struct ProfileRuntimeTests {
    private let fm = FileManager.default

    private func folder(_ root: URL, _ name: String) throws -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try fm.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return url
    }

    private func isolated(_ test: (URL, URL) async throws -> Void) async throws {
        let sandbox = try #require(ProcessInfo.processInfo.environment["SETKA_IPC_TEST_DIRECTORY"])
        let base = URL(fileURLWithPath: sandbox, isDirectory: true).deletingLastPathComponent()
        let root = try folder(base, UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        try await test(root, root.appendingPathComponent("Setka", isDirectory: true))
    }

    private func make(_ home: URL, watching: Bool = false) -> AppState {
        AppState(startWatching: watching, storageHome: home,
                 snapshotWriter: { _ in UUID().uuidString }, recordWriter: { _ in },
                 scanOverride: { [AppItem(path: "/Here/A.app", name: "A", bundleID: "test.a"),
                                  AppItem(path: "/Here/B.app", name: "B", bundleID: "test.b")] },
                 modeReader: { false }, modeWriter: { _ in false }, statusUpdater: { _ in })
    }

    @Test func firstRunMoveRelaunchAndReturn() async throws {
        try await isolated { root, home in
            let model = make(home)
            model.showWelcome()
            model.welcomeStorage = true
            model.handleEscape()
            #expect(model.showingWelcome && !model.welcomeStorage)
            let parent = try folder(root, "Выбор")
            let destination = try model.storageDestination(parent: parent)
            #expect(!fm.fileExists(atPath: destination.path))
            try await model.moveProfile(to: parent)
            model.closeWelcome()
            #expect(model.rescan() == nil)
            await model.waitForPendingScan()
            let original = try Data(contentsOf: home.appendingPathComponent("settings.json"))
            var edit = model.settings
            edit.columns = 5
            edit.iconSize = 64
            #expect(model.applySettings(edit, persist: true) == nil)
            #expect(try Data(contentsOf: home.appendingPathComponent("settings.json")) == original)
            #expect(try fm.contentsOfDirectory(atPath: destination.path).sorted() == ["layout.json", "settings.json"])
            let relaunched = make(home)
            #expect(relaunched.settings == edit)
            #expect(relaunched.layout == model.layout)
            #expect(relaunched.storageDirectory.path == destination.path)
            try await relaunched.moveProfile(to: nil)
            let after = make(home)
            #expect(after.storageDirectory == home && after.settings == edit && after.layout == model.layout)
        }
    }

    @Test func offlineBlocksWritesAndOffersTwoDistinctRecoveries() async throws {
        try await isolated { root, home in
            let model = make(home)
            let parent = try folder(root, "Drive")
            let offline = root.appendingPathComponent("Disconnected")
            let original = model.settings
            try await model.moveProfile(to: parent)
            var latest = original
            latest.reduceMotion.toggle()
            #expect(model.applySettings(latest, persist: true) == nil)
            try fm.moveItem(at: parent, to: offline)
            #expect(model.applySettings(original, persist: true) == .corrupted)
            let restart = make(home)
            #expect(restart.storageError != nil)
            #expect(restart.rescan() == .corrupted)
            #expect(!fm.fileExists(atPath: parent.path))
            try fm.moveItem(at: offline, to: parent)
            try await restart.reconnectProfile()
            #expect(restart.storageError == nil && restart.settings == latest)
            try fm.moveItem(at: parent, to: offline)
            restart.refreshStorageStatus()
            #expect(restart.storageError != nil)
            try await restart.restoreLocalProfile()
            #expect(restart.storageDirectory == home && restart.settings == original)
            #expect(make(home).settings == original)
            #expect(fm.fileExists(atPath: offline.appendingPathComponent("Setka/settings.json").path))
        }
    }

    @Test func portableImportUsesConfirmedDataAndRejectsStalePreview() async throws {
        try await isolated { root, home in
            let model = make(home)
            model.rescan()
            await model.waitForPendingScan()
            let local = root.appendingPathComponent("local.json")
            try await model.exportProfile(to: local)
            await #expect(throws: (any Error).self) { try await model.exportProfile(to: local) }
            let foreign = root.appendingPathComponent("transfer.json")
            let apps = [AppItem(path: "/There/A.app", name: "A", bundleID: "test.a"),
                        AppItem(path: "/There/C.app", name: "C", bundleID: "test.c")]
            let pages = [Page(name: "Travel", nodes: apps.map { .app(path: $0.path) })]
            var incoming = model.settings
            incoming.showWorkshop.toggle()
            incoming.reduceMotion.toggle()
            let input = SetkaState(layout: .init(pages: pages), settings: incoming)
            try PortableProfile.export(state: input, apps: apps).write(to: foreign)
            let first = try await model.prepareImport(from: foreign)
            #expect(first.matched == 1 && first.missing == 1 && first.added == 1)
            model.renamePage(0, to: "Local")
            await #expect(throws: (any Error).self) { try await model.applyImport(first) }
            #expect(model.layout.pages.first?.name == "Local")
            let confirmed = try await model.prepareImport(from: foreign)
            try Data("changed".utf8).write(to: foreign)
            try await model.applyImport(confirmed)
            #expect(model.layout.pages.first?.name == "Travel")
            #expect(model.layout.allAppPaths == ["/Here/A.app", "/Here/B.app"])
            #expect(model.settings.reduceMotion == incoming.reduceMotion)
            #expect(model.settings.showWorkshop != incoming.showWorkshop && !model.controlMode)
            #expect(make(home).layout == model.layout)
            #expect(try fm.contentsOfDirectory(atPath: home.appendingPathComponent("ProfileBackups").path).count == 1)
        }
    }

    @Test func selectedProjectsStayHereAndCannotOverlap() async throws {
        try await isolated { root, home in
            let model = make(home)
            let projects = try folder(root, "Projects")
            try await model.chooseWorkshopFolder(projects)
            #expect(throws: (any Error).self) { try model.storageDestination(parent: projects) }
            let parent = try folder(root, "Profile")
            try await model.moveProfile(to: parent)
            let fresh = make(home)
            #expect(fresh.workshopLocation?.path == projects.path)
            #expect(throws: (any Error).self) { try fresh.validateWorkshopFolder(parent) }
            try await fresh.chooseWorkshopFolder(nil)
            #expect(make(home).workshopLocation == nil)
        }
    }

    @Test func oldWatcherCannotChangeNewSettings() async throws {
        try await isolated { root, home in
            let model = make(home, watching: true)
            let parent = try folder(root, "Personal")
            try await model.moveProfile(to: parent)
            var changed = model.settings
            changed.reduceMotion.toggle()
            let bytes = try JSONEncoder().encode(changed)
            try bytes.write(to: home.appendingPathComponent("settings.json"), options: .atomic)
            try await Task.sleep(for: .milliseconds(500))
            #expect(model.settings != changed)
            try bytes.write(to: model.storageDirectory.appendingPathComponent("settings.json"), options: .atomic)
            for _ in 0..<30 where model.settings != changed { try await Task.sleep(for: .milliseconds(100)) }
            #expect(model.settings == changed)
        }
    }
}
