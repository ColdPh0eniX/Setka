import Foundation
import Testing
import SetkaCore
@testable import SetkaApp

@Suite("Workshop visibility without windows")
@MainActor struct WorkshopControlRuntimeTests {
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
                 }, scanOverride: {
                     [AppItem(path: "/Demo.app", name: "Demo", bundleID: nil, isDev: true)]
                 }, modeReader: { true }, modeWriter: { _ in false }, statusUpdater: { _ in })
    }

    @Test func bundledCLIStillNeedsPermission() throws {
        let fixture = try Fixture()
        #expect(fixture.settings.save(Settings(showWorkshop: false)))
        let state = fixture.state()
        let url = fixture.root.appendingPathComponent("settings.json")
        let bytes = try Data(contentsOf: url)
        let status = state.workshopControl(.status, actor: .human, reason: nil)
        #expect(status.ok && status.workshop?.canChange == false)
        #expect(status.workshop?.refusal == .noPermission)
        let preview = state.workshopControl(.previewOn, actor: .human, reason: "Show")
        #expect(!preview.ok && preview.refusal == .noPermission)
        #expect(fixture.entries.isEmpty)
        let refused = state.workshopControl(.on, actor: .human, reason: "Show")
        #expect(!refused.ok && refused.refusal == .noPermission)
        #expect(refused.workshop?.changed == false)
        #expect(!state.settings.showWorkshop && !state.controlMode)
        #expect(fixture.entries.count == 1 && fixture.entries.last?.actor == .agent)
        #expect(fixture.snapshots.isEmpty && fixture.entries.last?.snapshotBefore == nil)
        #expect(try Data(contentsOf: url) == bytes)
    }

    @Test func previewCommitRepeatAndReverseRespectExistingLayout() async throws {
        let fixture = try Fixture()
        let original = Settings(showWorkshop: false)
        #expect(fixture.settings.save(original))
        let state = enabledState(fixture)
        #expect(state.rescan() == nil)
        await state.waitForPendingScan()
        let layoutURL = fixture.root.appendingPathComponent("layout.json")
        let layout = try Data(contentsOf: layoutURL)
        let snapshots = fixture.snapshots.count, entries = fixture.entries.count
        let trial = state.workshopControl(.previewOn, actor: .human, reason: "Show")
        let receipt = try #require(trial.workshop)
        #expect(receipt.ok && receipt.dryRun && receipt.canChange && receipt.wouldChange)
        #expect(!receipt.changed && !receipt.workshopEnabled && receipt.selectedCount == 1)
        #expect(try fixture.settings.loadChecked() == original)
        #expect(fixture.snapshots.count == snapshots && fixture.entries.count == entries)

        let success = state.workshopControl(.on, actor: .human, reason: "Show")
        #expect(success.ok && success.workshop?.changed == true)
        #expect(success.workshop?.workshopEnabled == true)
        #expect(try fixture.settings.loadChecked().showWorkshop)
        #expect(fixture.snapshots.last?.settings == original)
        let entry = try #require(fixture.entries.last)
        #expect(entry.actor == .agent && entry.reasonSelfReported == "Show")
        let hash = SetkaState(layout: state.layout, settings: state.settings).hash
        #expect(UndoPlan.decide(entries: fixture.entries, currentStateHash: hash,
                                requestedEntryID: entry.id) == .restore(entry))

        // Simulate a lost reply. Read first, then repeat the exact target.
        let status = state.workshopControl(.status, actor: .agent, reason: nil)
        #expect(status.workshop?.workshopEnabled == true && status.workshop?.selectedCount == 1)
        let repeated = state.workshopControl(.on, actor: .agent, reason: "Show")
        #expect(repeated.ok && repeated.workshop?.changed == false)
        #expect(fixture.snapshots.count == snapshots + 1 && fixture.entries.count == entries + 1)
        let reversed = state.workshopControl(.off, actor: .lana, reason: "Restore")
        #expect(reversed.ok && reversed.workshop?.changed == true)
        #expect(reversed.workshop?.workshopEnabled == false && reversed.workshop?.selectedCount == 1)
        #expect(try fixture.settings.loadChecked() == original)
        #expect(try Data(contentsOf: layoutURL) == layout)
    }

    @Test func missingExplanationAndUntrustedOriginAreRefused() throws {
        let fixture = try Fixture()
        #expect(fixture.settings.save(Settings(showWorkshop: false)))
        let state = enabledState(fixture)
        for action in [IPCWorkshopAction.previewOn, .on] {
            #expect(state.workshopControl(action, actor: .agent, reason: nil).refusal == .required)
            #expect(state.workshopControl(action, actor: .human, reason: "\u{0}").refusal == .required)
            let long = String(repeating: "a", count: 201)
            #expect(state.workshopControl(action, actor: .lana, reason: long).refusal == .limit)
            #expect(state.workshopControl(action, actor: .unknown, reason: "Show").refusal == .noPermission)
        }
        #expect(fixture.snapshots.isEmpty && !state.settings.showWorkshop)
        #expect(try fixture.settings.loadChecked() == Settings(showWorkshop: false))
    }

    @Test func failuresBeforeAndAfterPersistenceReportActualState() throws {
        let fixture = try Fixture()
        #expect(fixture.settings.save(Settings(showWorkshop: false)))
        let failed = enabledState(fixture, failSnapshot: true)
            .workshopControl(.on, actor: .agent, reason: "Show")
        #expect(!failed.ok && failed.refusal == .corrupted && failed.workshop?.changed == false)
        #expect(try fixture.settings.loadChecked() == Settings(showWorkshop: false))
        let lostAudit = enabledState(fixture, failJournal: true)
            .workshopControl(.on, actor: .agent, reason: "Show")
        #expect(!lostAudit.ok && lostAudit.refusal == .corrupted && lostAudit.workshop?.changed == true)
        #expect(lostAudit.workshop?.workshopEnabled == true)
        let reopened = enabledState(fixture).workshopControl(.status, actor: .agent, reason: nil)
        #expect(reopened.ok && reopened.workshop?.workshopEnabled == true)
    }
}
