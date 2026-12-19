import Foundation
import Testing
import SetkaCore
@testable import SetkaApp

@Suite("Agent theme control without windows")
@MainActor struct ThemeControlRuntimeTests {
    typealias Fixture = Phase2RuntimeTests.Fixture

    private func enabledState(_ fixture: Fixture, failSnapshot: Bool = false,
                              failJournal: Bool = false) -> AppState {
        AppState(settingsStore: fixture.settings, layoutStore: fixture.layout, startWatching: false,
                 snapshotWriter: { state in
                     if failSnapshot { throw CocoaError(.fileWriteUnknown) }
                     fixture.snapshots.append(state)
                     return UUID().uuidString
                 }, recordWriter: { entry in
                     if failJournal { throw CocoaError(.fileWriteUnknown) }
                     fixture.entries.append(entry)
                 }, modeReader: { true }, modeWriter: { _ in false }, statusUpdater: { _ in })
    }

    private func send(_ args: [String], to state: AppState) throws -> IPCThemeReceipt {
        let request = try ThemeArguments.request(args)
        let command = try #require(request.theme)
        let response = state.themeControl(command, actor: .human, reason: request.reason)
        let data = try JSONEncoder().encode(response)
        let decoded = try JSONDecoder().decode(IPCResponse.self, from: data)
        let receipt = try #require(decoded.theme)
        #expect(receipt.action == command.action)
        #expect(receipt.ok == decoded.ok && receipt.refusal == decoded.refusal)
        return receipt
    }

    @Test func disabledControlAllowsOnlyReadAndCalculation() throws {
        let fixture = try Fixture()
        let state = fixture.state()
        let before = state.settings
        let status = try send(["status"], to: state)
        #expect(status.ok && !status.canChange && status.accessRefusal == .noPermission)
        let preview = try send(["preview", "--shadow", "100"], to: state)
        #expect(preview.ok && !preview.canChange && !preview.changed && preview.wouldChange)
        #expect(preview.proposed?.palette.shadow == 100)
        #expect(fixture.entries.isEmpty && fixture.snapshots.isEmpty)
        let denied = try send(["apply", "--shadow", "100", "--reason", "Preview"], to: state)
        #expect(!denied.ok && !denied.changed && denied.refusal == .noPermission)
        #expect(!state.controlMode && state.settings == before)
        #expect(try fixture.settings.loadChecked() == before)
        #expect(fixture.entries.count == 1 && fixture.entries.first?.actor == .agent)
        #expect(fixture.snapshots.isEmpty)
    }

    @Test func applyFollowUpRepeatAndResetKeepProfileAndLayout() throws {
        let fixture = try Fixture()
        let original = Settings(columns: 6, background: .image(path: "/demo.png"), showWorkshop: false)
        try #require(fixture.settings.save(original))
        let state = enabledState(fixture)
        let layoutURL = fixture.root.appendingPathComponent("layout.json")
        let layout = try Data(contentsOf: layoutURL)
        let options = ["--base", "orchestra", "--accent", "#aaffee", "--shadow", "72"]
        let preview = try send(["preview"] + options, to: state)
        #expect(preview.ok && preview.wouldChange && !preview.changed)
        #expect(state.settings == original && fixture.entries.isEmpty && fixture.snapshots.isEmpty)
        #expect(try fixture.settings.loadChecked() == original)

        let command = ["apply"] + options + ["--reason", "Brand"]
        let applied = try send(command, to: state)
        #expect(applied.ok && applied.changed && applied.current == preview.proposed)
        #expect(applied.current.palette.accent == "#AAFFEE")
        #expect(applied.current.base == .orchestra && applied.current.custom)
        #expect(fixture.snapshots.first?.settings == original)
        let entry = try #require(fixture.entries.last)
        #expect(entry.actor == .agent && entry.reasonSelfReported == "Brand")
        let hash = SetkaState(layout: state.layout, settings: state.settings).hash
        #expect(UndoPlan.decide(entries: fixture.entries, currentStateHash: hash,
                                requestedEntryID: entry.id) == .restore(entry))

        // A lost response is checked against actual saved state before a retry.
        let reopened = enabledState(fixture)
        let status = try send(["status"], to: reopened)
        #expect(status.current == applied.current)
        let repeated = try send(command, to: reopened)
        #expect(repeated.ok && !repeated.changed && !repeated.wouldChange)
        #expect(fixture.entries.count == 1 && fixture.snapshots.count == 1)
        let amended = try send(["apply", "--shadow", "15", "--reason", "Softer"], to: reopened)
        #expect(amended.ok && amended.changed && amended.current.palette.shadow == 15)
        #expect(amended.current.palette.accent == "#AAFFEE")
        let reset = try send(["reset", "--reason", "Factory"], to: reopened)
        #expect(reset.current.palette == .preset(.orchestra) && !reset.current.custom)
        let restored = try send(["apply", "--base", "graphite", "--reason", "Restore"], to: reopened)
        #expect(restored.ok && !restored.current.custom)
        #expect(try fixture.settings.loadChecked() == original)
        #expect(try Data(contentsOf: layoutURL) == layout)
    }

    @Test func directWritesNeedPermissionAndReason() throws {
        let fixture = try Fixture()
        let state = enabledState(fixture)
        let request = try #require(ThemeArguments.request(["apply", "--shadow", "1", "--reason", "x"]).theme)
        #expect(state.themeControl(request, actor: .agent, reason: nil).refusal == .required)
        #expect(state.themeControl(request, actor: .human, reason: "\u{0}").refusal == .required)
        let long = String(repeating: "a", count: 201)
        #expect(state.themeControl(request, actor: .lana, reason: long).refusal == .limit)
        #expect(state.themeControl(request, actor: .unknown, reason: "Test").refusal == .noPermission)
        #expect(state.themeControl(request, actor: .file, reason: "Test").refusal == .noPermission)
        #expect(fixture.snapshots.isEmpty)
        #expect(try fixture.settings.loadChecked() == Settings())
    }

    @Test func pendingHumanDraftIsNeverOverwritten() throws {
        let fixture = try Fixture()
        let state = enabledState(fixture)
        state.openSettingsPreview()
        var draft = try #require(state.settingsPreview)
        draft.rows = 3
        state.changeGridSettingsPreview(draft)
        let preview = try send(["preview", "--shadow", "0"], to: state)
        #expect(preview.ok && !preview.canChange && preview.accessRefusal == .busy)
        let overwrite = try send(["apply", "--shadow", "0", "--reason", "Test"], to: state)
        let reset = try send(["reset", "--base", "orchestra", "--reason", "Test"], to: state)
        #expect(overwrite.refusal == .busy && reset.refusal == .busy)
        #expect(state.settingsPreview == draft && state.settings == Settings())
        #expect(fixture.entries.isEmpty && fixture.snapshots.isEmpty)
        state.closeSettingsPreview()
        let saved = try send(["apply", "--shadow", "0", "--reason", "Test"], to: state)
        #expect(saved.ok && saved.changed)
    }

    @Test func unreadableColorsDoNotSave() throws {
        let fixture = try Fixture()
        let state = enabledState(fixture)
        for args in [["preview", "--text", "#15181B"],
                     ["apply", "--accent", "#15181B", "--reason", "Test"]] {
            let rejected = try send(args, to: state)
            #expect(!rejected.ok && rejected.refusal == .limit && !rejected.changed)
            #expect(rejected.validationError != nil)
        }
        #expect(try fixture.settings.loadChecked() == Settings())
        #expect(fixture.entries.isEmpty && fixture.snapshots.isEmpty)
    }

    @Test func failedSaveAndFailedJournalReportActualState() throws {
        let fixture = try Fixture()
        let command = ["apply", "--shadow", "35", "--reason", "Test"]
        let rejected = try send(command, to: enabledState(fixture, failSnapshot: true))
        #expect(rejected.refusal == .corrupted && !rejected.changed)
        #expect(try fixture.settings.loadChecked() == Settings())
        let lostAudit = try send(command, to: enabledState(fixture, failJournal: true))
        #expect(lostAudit.refusal == .corrupted && lostAudit.changed)
        #expect(try fixture.settings.loadChecked().themeStyle.shadow == 35)
        let recovered = try send(["status"], to: enabledState(fixture))
        #expect(recovered.current == lostAudit.current)
    }
}
