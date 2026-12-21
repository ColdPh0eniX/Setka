import Foundation
import Testing
import SetkaCore
@testable import SetkaApp

@Suite("Interface language via assistant without showing windows")
@MainActor struct LanguageCommandRuntimeTests {
    typealias Fixture = Phase2RuntimeTests.Fixture

    private func enabledState(_ fixture: Fixture, failJournal: Bool = false,
                              update: @escaping (InterfaceLanguage) -> Void = { _ in }) -> AppState {
        AppState(settingsStore: fixture.settings, layoutStore: fixture.layout, startWatching: false,
                 snapshotWriter: { state in
                     fixture.snapshots.append(state)
                     return UUID().uuidString
                 }, recordWriter: { entry in
                     if failJournal { throw CocoaError(.fileWriteUnknown) }
                     fixture.entries.append(entry)
                 }, modeReader: { true }, modeWriter: { _ in false },
                 statusUpdater: { _ in }, languageUpdater: update)
    }

    @Test func closedGateAllowsReadingButNeverChangingLanguage() throws {
        let fixture = try Fixture()
        let state = fixture.state()
        let settingsURL = fixture.root.appendingPathComponent("settings.json")
        let bytes = try Data(contentsOf: settingsURL)
        let status = state.languageControl(.status, actor: .human, reason: nil)
        #expect(status.ok && status.language?.canChange == false)
        #expect(status.language?.refusal == .noPermission)
        #expect(status.language?.language == .system)
        #expect(status.language?.resolved == InterfaceLanguage.system.resolved)
        let preview = state.languageControl(.preview(.en), actor: .human, reason: "Preview")
        #expect(!preview.ok && preview.refusal == .noPermission && preview.language?.changed == false)
        #expect(fixture.entries.isEmpty)
        let denied = state.languageControl(.set(.en), actor: .human, reason: "Switch")
        #expect(!denied.ok && denied.refusal == .noPermission && denied.language?.changed == false)
        #expect(!state.controlMode && fixture.snapshots.isEmpty)
        #expect(fixture.entries.count == 1 && fixture.entries.first?.actor == .agent)
        #expect(try Data(contentsOf: settingsURL) == bytes)
    }

    @Test func previewApplyRepeatAndRestorePreserveLayoutAndPreferences() throws {
        let fixture = try Fixture()
        let original = Settings(columns: 8, rows: 4, showWorkshop: false, appearance: .orchestra)
        #expect(fixture.settings.save(original))
        let settingsURL = fixture.root.appendingPathComponent("settings.json")
        let layoutURL = fixture.root.appendingPathComponent("layout.json")
        let settings = try Data(contentsOf: settingsURL)
        let layout = try Data(contentsOf: layoutURL)
        var updates: [InterfaceLanguage] = []
        let state = enabledState(fixture, update: { updates.append($0) })
        updates.removeAll()
        let trial = state.languageControl(.preview(.en), actor: .human, reason: "Preview")
        let result = try #require(trial.language)
        #expect(result.ok && result.dryRun && result.wouldChange && !result.changed)
        #expect(result.language == .system && result.target == .en)
        #expect(fixture.entries.isEmpty && fixture.snapshots.isEmpty && updates.isEmpty)
        #expect(try Data(contentsOf: settingsURL) == settings)

        let write = state.languageControl(.set(.en), actor: .human, reason: "Switch")
        let saved = try #require(write.language)
        #expect(saved.ok && saved.changed && saved.language == .en && saved.resolved == .en)
        #expect(updates == [.en])
        let data = try JSONEncoder().encode(write)
        let decoded = try JSONDecoder().decode(IPCResponse.self, from: data)
        #expect(decoded.language == saved)
        var expected = original
        expected.interfaceLanguage = .en
        #expect(try fixture.settings.loadChecked() == expected)
        #expect(fixture.snapshots.first?.settings == original)
        let entry = try #require(fixture.entries.first)
        #expect(entry.actor == .agent && entry.reasonSelfReported == "Switch")
        let hash = SetkaState(layout: state.layout, settings: state.settings).hash
        #expect(UndoPlan.decide(entries: fixture.entries, currentStateHash: hash,
                                requestedEntryID: entry.id) == .restore(entry))

        // Recreate the model after a lost response. Verify state before retrying.
        let reopened = enabledState(fixture)
        #expect(reopened.languageControl(.status, actor: .agent, reason: nil).language?.language == .en)
        let retry = reopened.languageControl(.set(.en), actor: .agent, reason: "Switch")
        #expect(retry.ok && retry.language?.changed == false)
        #expect(fixture.entries.count == 1 && fixture.snapshots.count == 1)
        let reverse = reopened.languageControl(.set(.system), actor: .lana, reason: "Restore")
        #expect(reverse.ok && reverse.language?.changed == true)
        #expect(try fixture.settings.loadChecked() == original)
        #expect(try Data(contentsOf: layoutURL) == layout)
    }

    @Test func rejectsInvalidReasonsAndUntrustedCallers() throws {
        let fixture = try Fixture()
        let state = enabledState(fixture)
        for action in [IPCLanguageRequest.preview(.en), .set(.en)] {
            #expect(state.languageControl(action, actor: .agent, reason: nil).refusal == .required)
            #expect(state.languageControl(action, actor: .human, reason: "\u{0}").refusal == .required)
            let long = String(repeating: "a", count: 201)
            #expect(state.languageControl(action, actor: .lana, reason: long).refusal == .limit)
            #expect(state.languageControl(action, actor: .file, reason: "Change").refusal == .noPermission)
            #expect(state.languageControl(action, actor: .unknown, reason: "Change").refusal == .noPermission)
        }
        #expect(fixture.snapshots.isEmpty)
        #expect(try fixture.settings.loadChecked() == Settings())
    }

    @Test func journalFailureReportsPersistedChoice() throws {
        let fixture = try Fixture()
        let state = enabledState(fixture, failJournal: true)
        let response = state.languageControl(.set(.ru), actor: .agent, reason: "Switch")
        #expect(!response.ok && response.refusal == .corrupted)
        #expect(response.language?.changed == true && response.language?.language == .ru)
        #expect(try fixture.settings.loadChecked().interfaceLanguage == .ru)
    }
}
