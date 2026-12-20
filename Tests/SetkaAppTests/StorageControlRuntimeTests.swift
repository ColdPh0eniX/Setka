import Foundation
import Testing
import SetkaCore
@testable import SetkaApp

@Suite("Storage control in a temporary profile, no windows")
@MainActor struct StorageControlRuntimeTests {
    typealias Fixture = Phase2RuntimeTests.Fixture

    private func makeState(_ fixture: Fixture, mode: Bool = true) -> AppState {
        AppState(startWatching: false, storageHome: fixture.root.resolvingSymlinksInPath(),
                 snapshotWriter: { state in
                     fixture.snapshots.append(state)
                     return UUID().uuidString
                 },
                 recordWriter: { fixture.entries.append($0) },
                 scanOverride: { [AppItem(path: "/A.app", name: "A", bundleID: "test.a")] },
                 modeReader: { mode }, modeWriter: { _ in false }, statusUpdater: { _ in })
    }

    @Test func bundledCLIStillNeedsPermissionAndReason() throws {
        let fixture = try Fixture()
        let status = try IPCStorageRequest(action: .status)
        let open = try IPCStorageRequest(action: .open)
        let export = try IPCStorageRequest(action: .export)
        let preview = try IPCStorageRequest(action: .preview, name: "A.json")
        let disabled = makeState(fixture, mode: false)
        disabled.overlayIsVisible = true
        let receipt = try #require(disabled.storageControl(status, actor: .human, reason: nil).storage)
        #expect(receipt.ok && !receipt.canOpen && !receipt.canExport && !receipt.canPreview)
        #expect(receipt.accessRefusal == .noPermission)
        for action in [open, export, preview] {
            let reply = disabled.storageControl(action, actor: .human, reason: action.action.needsReason ? "Why" : nil)
            #expect(reply.refusal == .noPermission)
        }
        #expect(disabled.settingsPreview == nil && !disabled.storageRequested)
        let enabled = makeState(fixture)
        for action in [open, export] {
            #expect(enabled.storageControl(action, actor: .human, reason: nil).refusal == .required)
            #expect(enabled.storageControl(action, actor: .agent, reason: "\u{0}").refusal == .required)
            let long = String(repeating: "a", count: 201)
            #expect(enabled.storageControl(action, actor: .lana, reason: long).refusal == .limit)
        }
        for actor in [SetkaActor.file, .unknown] {
            #expect(enabled.storageControl(status, actor: actor, reason: nil).storage == nil)
            #expect(enabled.storageControl(open, actor: actor, reason: "Why").refusal == .noPermission)
        }
        #expect(!FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent("Transfers").path))
    }

    @Test func openingRequiresVisibleIdleOverlayAndPreservesDraft() throws {
        let fixture = try Fixture()
        let state = makeState(fixture)
        let request = try IPCStorageRequest(action: .open)
        func open() -> IPCResponse { state.storageControl(request, actor: .human, reason: "Review") }

        #expect(open().refusal == .busy)
        #expect(!state.overlayIsVisible && state.settingsPreview == nil && !state.storageRequested)
        state.overlayIsVisible = true
        state.showWelcome()
        #expect(open().refusal == .busy)
        state.closeWelcome(completed: false)
        state.showingInfo = true
        #expect(open().refusal == .busy)
        state.showingInfo = false
        state.showPageManager = true
        #expect(open().refusal == .busy)
        state.showPageManager = false
        state.textEditingIsActive = true
        #expect(open().refusal == .busy)
        state.textEditingIsActive = false
        state.openSettingsPreview()
        var draft = try #require(state.settingsPreview)
        draft.iconSize += 1
        state.changeGridSettingsPreview(draft)
        #expect(open().refusal == .busy)
        #expect(state.settingsPreview == draft && !state.storageRequested)
        state.closeSettingsPreview()
        #expect(open().ok)
        #expect(state.settingsPreview != nil && state.storageRequested)
        #expect(open().refusal == .busy)
        #expect(fixture.snapshots.isEmpty)
    }

    @Test func exportThenPreviewWithoutImportingOrFollowingLinks() async throws {
        let fixture = try Fixture()
        let state = makeState(fixture)
        #expect(state.rescan() == nil)
        await state.waitForPendingScan()
        let original = SetkaState(layout: state.layout, settings: state.settings)
        let home = fixture.root.resolvingSymlinksInPath()
        let transfers = home.appendingPathComponent("Transfers")
        let status = try IPCStorageRequest(action: .status)
        let before = try #require(state.storageControl(status, actor: .agent, reason: nil).storage)
        #expect(before.canExport && before.canPreview && !before.canOpen)
        #expect(before.storageHome == home.path && before.storageDirectory == home.path)
        let request = try IPCStorageRequest(action: .export)
        let export = state.storageControl(request, actor: .human, reason: "Move")
        #expect(export.ok)
        let path = try #require(export.storage?.exportedPath)
        let url = URL(fileURLWithPath: path)
        #expect(url.deletingLastPathComponent().path == transfers.path)
        #expect(IPCStorageRequest.validName(url.lastPathComponent))
        let data = try Data(contentsOf: url)
        #expect(!String(decoding: data, as: UTF8.self).contains("/A.app"))
        let preview = try IPCStorageRequest(action: .preview, name: url.lastPathComponent)
        let response = state.storageControl(preview, actor: .lana, reason: nil)
        let wire = try JSONEncoder().encode(response)
        let decoded = try JSONDecoder().decode(IPCResponse.self, from: wire)
        let result = try #require(decoded.storage)
        #expect(result.ok && result.matched == 1 && result.missing == 0 && result.added == 0)
        #expect(result.exportedPath == nil)
        #expect(!String(decoding: wire, as: UTF8.self).contains("test.a"))
        let link = transfers.appendingPathComponent("alias.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        let linked = try IPCStorageRequest(action: .preview, name: link.lastPathComponent)
        #expect(state.storageControl(linked, actor: .agent, reason: nil).refusal == .corrupted)
        #expect(try Data(contentsOf: url) == data)
        #expect(SetkaState(layout: state.layout, settings: state.settings) == original)
        #expect(!state.overlayIsVisible && state.settingsPreview == nil)
    }
}
