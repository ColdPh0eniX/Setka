import Darwin
import Foundation
import Testing
@testable import SetkaCore

@Suite("Выбор папки Сетки")
struct ProfileStorageTests {
    private let state = SetkaState(
        layout: Layout(pages: [Page(name: "Моя", nodes: [.app(path: "/Applications/Sample.app")])]),
        settings: Settings(columns: 6, appearance: .orchestra)
    )

    private func isolated(_ test: (ProfileStorage, URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let chosen = root.appendingPathComponent("Выбор", isDirectory: true)
        try FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        try test(ProfileStorage(home: root.appendingPathComponent("Setka", isDirectory: true)), chosen)
    }

    private func save(_ state: SetkaState, _ storage: ProfileStorage, _ folder: URL) throws {
        try storage.write(JSONEncoder().encode(state.settings), named: "settings.json", in: folder)
        try storage.write(JSONEncoder().encode(state.layout), named: "layout.json", in: folder)
    }

    private func assertContents(_ state: SetkaState, at folder: URL) throws {
        let layout = try Data(contentsOf: folder.appendingPathComponent("layout.json"))
        let settings = try Data(contentsOf: folder.appendingPathComponent("settings.json"))
        #expect(try JSONDecoder().decode(Layout.self, from: layout) == state.layout)
        #expect(try JSONDecoder().decode(Settings.self, from: settings) == state.settings)
    }

    private func snapshots(_ storage: ProfileStorage) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(
            at: storage.home.appendingPathComponent("ProfileBackups"), includingPropertiesForKeys: nil
        )
    }

    @Test func firstRunPreviewAndRepeat() throws {
        try isolated { storage, folder in
            let target = folder.appendingPathComponent("Setka", isDirectory: true)
            #expect(try storage.current() == storage.home)
            #expect(try storage.read("layout.json", in: storage.home) == nil)
            #expect(try storage.destination(for: folder) == target)
            #expect(!FileManager.default.fileExists(atPath: storage.home.path))
            #expect(!FileManager.default.fileExists(atPath: target.path))
            #expect(try storage.move(to: folder, state: state) == target)
            try assertContents(state, at: target)
            try assertContents(state, at: #require(try snapshots(storage).first))
            #expect(try ProfileStorage(home: storage.home).current() == target)
            #expect(try storage.move(to: folder, state: state) == target)
            #expect(try snapshots(storage).count == 1)
            #expect(try storage.move(to: nil, state: state) == storage.home)
            #expect(try storage.current() == storage.home)
            try assertContents(state, at: storage.home)
            #expect(try storage.move(to: folder, state: state) == target)
        }
    }

    @Test func transferAndReturnPreserveServiceFiles() throws {
        try isolated { storage, folder in
            try save(state, storage, storage.home)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: storage.home.path)
            let localOnly = storage.home.appendingPathComponent("control-mode")
            let bytes = Data("локально".utf8)
            try bytes.write(to: localOnly)
            let target = try storage.move(to: folder, state: state)
            #expect(try FileManager.default.contentsOfDirectory(atPath: target.path).sorted()
                    == ["layout.json", "settings.json"])
            #expect(try Data(contentsOf: localOnly) == bytes)
            #expect(throws: (any Error).self) { try storage.write(bytes, named: "control-mode", in: target) }
            #expect(throws: (any Error).self) { try storage.read("../control-mode", in: target) }
            #expect(throws: (any Error).self) { try storage.write(bytes, named: "layout.json", in: storage.home) }
            var changed = state
            changed.settings.columns = 8
            changed.layout.pages.append(Page(name: "Следующая"))
            try save(changed, storage, target)
            try assertContents(state, at: storage.home)
            #expect(try storage.move(to: nil, state: changed) == storage.home)
            try assertContents(changed, at: storage.home)
            #expect(try Data(contentsOf: localOnly) == bytes)
        }
    }

    @Test func unavailableVolumeAndExplicitRecovery() throws {
        try isolated { storage, folder in
            let target = try storage.move(to: folder, state: state)
            var changed = state
            changed.settings.columns = 8
            try save(changed, storage, target)
            let offline = folder.appendingPathExtension("offline")
            try FileManager.default.moveItem(at: folder, to: offline)
            #expect(throws: (any Error).self) { try storage.current() }
            #expect(throws: (any Error).self) { try storage.move(to: nil, state: state) }
            #expect(throws: (any Error).self) { try save(state, storage, target) }
            #expect(!FileManager.default.fileExists(atPath: folder.path))
            #expect(try storage.recoverDefault() == storage.home)
            #expect(try storage.recoverDefault() == storage.home)
            try assertContents(state, at: storage.home)
            try assertContents(changed, at: offline.appendingPathComponent("Setka"))
        }
    }

    @Test func finderMetadataIsPreservedButCannotRedirectTheTransfer() throws {
        try isolated { storage, folder in
            let target = try storage.move(to: folder, state: state)
            _ = try storage.move(to: nil, state: state)
            let metadata = target.appendingPathComponent(".DS_Store")
            let bytes = Data("Finder".utf8)
            try bytes.write(to: metadata)
            _ = try storage.move(to: folder, state: state)
            #expect(try Data(contentsOf: metadata) == bytes)
            _ = try storage.move(to: nil, state: state)
            try FileManager.default.removeItem(at: metadata)
            try FileManager.default.createSymbolicLink(at: metadata,
                withDestinationURL: storage.home.appendingPathComponent("settings.json"))
            #expect(throws: (any Error).self) { try storage.move(to: folder, state: state) }
            #expect(try storage.current() == storage.home)
        }
    }

    @Test func changedInactiveDestinationIsNotOverwritten() throws {
        try isolated { storage, folder in
            try save(state, storage, storage.home)
            let target = try storage.move(to: folder, state: state)
            let inactive = storage.home.appendingPathComponent("layout.json")
            let bytes = Data("ручная правка".utf8)
            try bytes.write(to: inactive)
            #expect(throws: (any Error).self) { try storage.move(to: nil, state: state) }
            #expect(throws: (any Error).self) { try storage.recoverDefault() }
            #expect(try storage.current() == target)
            #expect(try Data(contentsOf: inactive) == bytes)
            try assertContents(state, at: target)
        }
    }

    @Test func importBackupAndStaleState() throws {
        try isolated { storage, folder in
            try save(state, storage, storage.home)
            try storage.backup(state: state)
            #expect(try storage.current() == storage.home)
            try assertContents(state, at: #require(try snapshots(storage).first))
            var stale = state
            stale.settings.columns = 10
            #expect(throws: (any Error).self) { try storage.backup(state: stale) }
            #expect(throws: (any Error).self) { try storage.move(to: folder, state: stale) }
            #expect(try snapshots(storage).count == 1)
            #expect(try storage.current() == storage.home)
        }
    }

    @Test func unsafeFoldersAndExistingFiles() throws {
        try isolated { storage, folder in
            try save(state, storage, storage.home)
            let nested = storage.home.appendingPathComponent("snapshots")
            try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: false)
            #expect(throws: (any Error).self) { try storage.destination(for: nested) }
            let alias = folder.appendingPathExtension("link")
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: folder)
            #expect(throws: (any Error).self) { try storage.move(to: alias, state: state) }
            let target = folder.appendingPathComponent("Setka")
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            let unknown = target.appendingPathComponent("чужой")
            let bytes = Data([1, 2, 3])
            try bytes.write(to: unknown)
            #expect(throws: (any Error).self) { try storage.move(to: folder, state: state) }
            #expect(try Data(contentsOf: unknown) == bytes)
            try FileManager.default.moveItem(at: unknown, to: target.appendingPathComponent("settings.json"))
            #expect(throws: (any Error).self) { try storage.move(to: folder, state: state) }
            #expect(try storage.current() == storage.home)
        }
    }

    @Test(arguments: [0o500, 0o720, 0o702, 0o777])
    func refusedPermissions(mode: Int) throws {
        try isolated { storage, folder in
            try save(state, storage, storage.home)
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: folder.path)
            defer { _ = chmod(folder.path, 0o700) }
            #expect(throws: (any Error).self) { try storage.move(to: folder, state: state) }
            #expect(try storage.current() == storage.home)
            try assertContents(state, at: storage.home)
        }
    }

    @Test func backupFailureKeepsOldProfile() throws {
        try isolated { storage, folder in
            try save(state, storage, storage.home)
            let blocked = storage.home.appendingPathComponent("ProfileBackups")
            try Data().write(to: blocked)
            #expect(throws: (any Error).self) { try storage.move(to: folder, state: state) }
            #expect(try storage.current() == storage.home)
            #expect(!FileManager.default.fileExists(atPath: storage.home.appendingPathComponent("profile-location.json").path))
            try assertContents(state, at: storage.home)
        }
    }

    @Test func brokenSnapshotDoesNotSwitchLocation() throws {
        try isolated { storage, folder in
            let target = try storage.move(to: folder, state: state)
            let backup = try #require(try snapshots(storage).first)
            try JSONEncoder().encode(Settings()).write(to: backup.appendingPathComponent("settings.json"))
            #expect(throws: (any Error).self) { try storage.recoverDefault() }
            #expect(try storage.current() == target)
            try assertContents(state, at: target)
        }
    }

    @Test func disconnectedSecondVolumeRestoresLatestTransfer() throws {
        try isolated { storage, folder in
            let first = try storage.move(to: folder, state: state)
            var changed = state
            changed.layout.pages.append(Page(name: "После переноса"))
            try save(changed, storage, first)
            let second = folder.appendingPathExtension("second")
            try FileManager.default.createDirectory(at: second, withIntermediateDirectories: false)
            _ = try storage.move(to: second, state: changed)
            try FileManager.default.moveItem(at: second, to: second.appendingPathExtension("offline"))
            #expect(try storage.recoverDefault() == storage.home)
            try assertContents(changed, at: storage.home)
            try assertContents(changed, at: first)
        }
    }

    @Test func failedPointerAndLockedTransferDoNotResetProfile() throws {
        try isolated { storage, folder in
            try save(state, storage, storage.home)
            let local = try ProfileStorage.Directory.openExisting(storage.home)
            #expect(flock(local.fd, LOCK_EX | LOCK_NB) == 0)
            #expect(throws: (any Error).self) { try storage.move(to: folder, state: state) }
            #expect(flock(local.fd, LOCK_UN) == 0)
            let marker = storage.home.appendingPathComponent("profile-location.json")
            try Data("повреждён".utf8).write(to: marker)
            #expect(throws: (any Error).self) { try storage.current() }
            #expect(throws: (any Error).self) { try storage.move(to: folder, state: state) }
            try assertContents(state, at: storage.home)
        }
    }

    @Test func replacedFolderAndLinkedFiles() throws {
        try isolated { storage, folder in
            try save(state, storage, storage.home)
            let target = try storage.move(to: folder, state: state)
            let saved = folder.appendingPathComponent("исходный")
            try FileManager.default.moveItem(at: target, to: saved)
            try FileManager.default.copyItem(at: saved, to: target)
            #expect(throws: (any Error).self) { try storage.current() }
            try FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: saved, to: target)
            let layout = target.appendingPathComponent("layout.json")
            let original = storage.home.appendingPathComponent("layout.json")
            try FileManager.default.removeItem(at: layout)
            try FileManager.default.createSymbolicLink(at: layout, withDestinationURL: original)
            #expect(throws: (any Error).self) { try storage.read("layout.json", in: target) }
            try FileManager.default.removeItem(at: layout)
            try FileManager.default.linkItem(at: original, to: layout)
            #expect(throws: (any Error).self) { try storage.write(Data(), named: "layout.json", in: target) }
            try assertContents(state, at: storage.home)
        }
    }
}
