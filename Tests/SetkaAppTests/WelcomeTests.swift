import AppKit
import Testing
import SetkaCore
@testable import SetkaApp

@Suite("First-run card")
@MainActor struct WelcomeTests {
    typealias Fixture = Phase2RuntimeTests.Fixture

    private func model(_ fixture: Fixture, _ defaults: UserDefaults) -> AppState {
        AppState(settingsStore: fixture.settings, layoutStore: fixture.layout,
                 startWatching: false, welcomeDefaults: defaults,
                 snapshotWriter: { _ in "test" }, recordWriter: { _ in },
                 scanOverride: { [] }, modeReader: { false },
                 modeWriter: { _ in false }, statusUpdater: { _ in })
    }

    @Test func firstPresentationSkipAndReplay() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let fixture = try Fixture()
        let state = model(fixture, defaults)
        #expect(!state.showingWelcome)
        state.presentWelcomeIfNeeded()
        #expect(state.showingWelcome)
        state.closeWelcome(completed: false)
        state.presentWelcomeIfNeeded()
        #expect(state.showingWelcome)
        let item = AppItem(path: "/missing/index.html", name: "Демо", bundleID: nil, isDev: false)
        state.launch(item)
        #expect(state.launchError == nil)
        state.handleEscape()
        state.launch(item)
        #expect(state.launchError != nil)
        #expect(!state.showingWelcome)
        let next = model(fixture, defaults)
        next.presentWelcomeIfNeeded()
        #expect(!next.showingWelcome)
        next.openSettingsPreview()
        var draft = try #require(next.settingsPreview)
        draft.columns = 4
        next.changeGridSettingsPreview(draft)
        next.showWelcome()
        #expect(next.showingWelcome)
        var settings = next.settings
        settings.showWorkshop = false
        next.applySettings(settings, persist: true)
        next.closeWelcome()
        #expect(next.settingsPreview == draft)
        #expect(!next.controlMode)
        #expect(!model(fixture, defaults).settings.showWorkshop)
        #expect(next.settings.columns != draft.columns)
    }

    @Test func installedBuildHasItsOwnStage() {
        #expect(BetaUpdates.versionLabel(version: "0.9.3", build: 14, stage: "beta") == "0.9.3 · Бета · сборка 14")
        #expect(BetaUpdates.versionLabel(version: "1.0", build: 20, stage: "release") == "1.0 · Релиз · сборка 20")
        #expect(BetaUpdates.versionLabel(version: "dev", build: 0, stage: nil) == "dev · сборка 0")
    }

    @Test func copiesOnlyStaticAgentInstructions() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        #expect(AgentPromptButton.copyPrompt(to: board))
        let text = try #require(board.string(forType: .string))
        #expect(text == WorkshopGuide.agentPrompt)
        for word in ["workshop status", "--dry-run", "GUIDE.md", "WORKSHOP_STANDARD.md",
                     "workshop on", "workshop off", "status --path", "index.html"] {
            #expect(text.contains(word))
        }
        #expect(!text.contains("/Users/"))
    }
}
