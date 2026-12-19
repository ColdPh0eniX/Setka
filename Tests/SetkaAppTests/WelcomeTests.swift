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

    private func key(_ code: UInt16, repeating: Bool = false,
                     modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                         windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                         isARepeat: repeating, keyCode: code)!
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
        state.advanceWelcome()
        #expect(state.welcomeStep == .search)
        state.closeWelcome(completed: false)
        state.presentWelcomeIfNeeded()
        #expect(state.showingWelcome && state.welcomeStep == .intro)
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

    @Test func startAdvancesAndOnlyDoneCompletes() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let fixture = try Fixture()
        let state = model(fixture, defaults)
        state.advanceWelcome()
        #expect(!state.showingWelcome && state.welcomeStep == .intro)
        state.presentWelcomeIfNeeded()
        state.previousWelcome()
        #expect(state.welcomeStep == .intro)
        for step in [WelcomeStep.search, .pages, .workshop] {
            state.advanceWelcome()
            state.showWelcome()
            #expect(state.showingWelcome && state.welcomeStep == step)
            #expect(!defaults.bool(forKey: "welcomeCompletedV1"))
        }
        state.advanceWelcome()
        #expect(!state.showingWelcome && state.welcomeStep == .intro)
        #expect(defaults.bool(forKey: "welcomeCompletedV1"))
        let next = model(fixture, defaults)
        next.presentWelcomeIfNeeded()
        #expect(!next.showingWelcome)
        next.showWelcome()
        #expect(next.showingWelcome && next.welcomeStep == .intro)
        next.closeWelcome()
    }

    @Test func completedCardFromBuild14CanReplayWithoutLosingDraft() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "welcomeCompletedV1")
        let fixture = try Fixture()
        let state = model(fixture, defaults)
        state.presentWelcomeIfNeeded()
        #expect(!state.showingWelcome)
        state.openSettingsPreview()
        var draft = try #require(state.settingsPreview)
        draft.columns = 4
        state.changeGridSettingsPreview(draft)
        state.showWelcome()
        #expect(state.handleKey(key(124, modifiers: [.numericPad, .function])))
        #expect(state.welcomeStep == .search)
        #expect(state.handleKey(key(124, repeating: true)))
        #expect(state.welcomeStep == .search)
        #expect(state.handleKey(key(123)))
        #expect(state.welcomeStep == .intro)
        #expect(state.handleKey(key(36)))
        #expect(state.handleKey(key(53)))
        #expect(!state.showingWelcome)
        #expect(state.handleKey(key(53, repeating: true)))
        #expect(state.settingsPreview == draft)
        #expect(state.handleKey(key(53)))
        #expect(state.settingsPreview == nil)
        #expect(try fixture.settings.loadChecked() == state.settings)
        #expect(state.settings.columns != draft.columns)
    }

    @Test(arguments: [UInt16(36), 76, 124])
    func heldFinalKeyCannotReachTheGrid(_ code: UInt16) throws {
        let fixture = try Fixture()
        let group = GroupNode(id: "group", name: "Group", items: [])
        try #require(fixture.layout.save(Layout(pages: [Page(nodes: [.group(group)])])))
        let state = fixture.state()
        state.showWelcome()
        #expect(!state.handleKey(key(124, modifiers: [.option, .control])))
        #expect(!state.handleKey(key(48)))
        #expect(!state.handleKey(key(49)))
        #expect(state.welcomeStep == .intro)
        for step in [WelcomeStep.search, .pages, .workshop] {
            #expect(state.handleKey(key(code)))
            #expect(state.welcomeStep == step)
        }
        #expect(state.handleKey(key(code)))
        #expect(!state.showingWelcome)
        #expect(state.handleKey(key(code, repeating: true)))
        #expect(state.openGroupID == nil && state.selectedID == nil)
        #expect(state.handleKey(key(code)))
        if code == 124 {
            #expect(state.selectedID == "group:group")
        } else {
            #expect(state.openGroupID == group.id)
        }
    }

    @Test func infoBlocksGridUntilDismissed() async throws {
        let fixture = try Fixture()
        let state = fixture.state(scan: { [] })
        state.searchQuery = "Сетка"
        state.showingInfo = true
        let item = AppItem(path: "/missing/index.html", name: "Демо", bundleID: nil, isDev: false)
        state.launch(item)
        #expect(state.launchError == nil)
        for code in [UInt16(36), 76, 124, 123, 121] {
            #expect(state.handleKey(key(code)))
        }
        #expect(!state.handleKey(key(48)))
        #expect(!state.handleKey(key(49)))
        let wheel = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                                         wheelCount: 2, wheel1: 0, wheel2: 100, wheel3: 0))
        let event = try #require(NSEvent(cgEvent: wheel))
        #expect(state.handleScroll(event))
        #expect(state.showingInfo && !state.showingWelcome && state.welcomeStep == .intro)
        #expect(state.handleKey(key(53)))
        #expect(state.handleKey(key(53, repeating: true)))
        #expect(!state.showingInfo && state.searchQuery == "Сетка")
        state.showingInfo = true
        state.showWelcome()
        #expect(state.showingWelcome && !state.showingInfo)
        state.closeWelcome()
        state.showingInfo = true
        state.openSettingsPreview()
        #expect(!state.showingInfo && state.settingsPreview != nil)
        state.closeSettingsPreview()
        state.showingInfo = true
        state.willShow()
        await state.waitForPendingScan()
        #expect(!state.showingInfo)
        state.launch(item)
        #expect(state.launchError != nil)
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
