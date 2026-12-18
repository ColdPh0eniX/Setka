import AppKit
import Foundation
import SetkaCore
import Testing
@testable import SetkaApp

@Suite("Settings overlay and page transactions")
@MainActor struct AppearanceAndLayoutTests {
    @Test("Build 9 settings still encode to the same sorted bytes used for undo")
    func compatibleSettings() throws {
        let legacy = Data(#"{"background":{"type":"gradient"},"columns":8,"edgeFlipDelay":1,"groupMiniGrid":3,"homePage":0,"iconSize":96,"reduceMotion":false,"rows":5,"showMenuBarIcon":false,"showWorkshop":true}"#.utf8)
        let old = try JSONDecoder().decode(AppSettings.self, from: legacy)
        #expect(old.workshopIconSize == 56 && old.appearance == .graphite)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        #expect(try encoder.encode(old) == legacy)
        let newer = try JSONDecoder().decode(AppSettings.self,
            from: Data(#"{"appearance":"future","rows":6,"workshopIconSize":400}"#.utf8))
        #expect(newer.appearance == .graphite && newer.rows == 6)
        #expect(newer.clamped().workshopIconSize == 96)
        #expect(AppSettings(workshopIconSize: 1).clamped().workshopIconSize == 32)
    }

    @Test("Closing the panel discards only the uncommitted dimensions")
    func closePanel() throws {
        let fixture = try Phase2RuntimeTests.Fixture()
        let state = fixture.state()
        let old = state.layout
        state.openSettingsPreview()
        var draft = try #require(state.settingsPreview)
        draft.workshopIconSize = 44
        state.changeGridSettingsPreview(draft)
        #expect(state.settingsForPresentation.workshopIconSize == 44)
        #expect(state.layoutForSettingsPreview == old)
        #expect(state.settings.workshopIconSize == 56)
        var current = state.settings
        current.appearance = .orchestra
        #expect(state.applySettings(current, persist: true) == nil)
        #expect(state.settingsForPresentation.appearance == .orchestra)
        #expect(state.settingsForPresentation.workshopIconSize == 44)
        state.closeSettingsPreview()
        #expect(state.settingsPreview == nil)
        #expect(state.layout == old && state.settings == current)
        #expect(try fixture.settings.loadChecked() == current)
        #expect(fixture.snapshots.count == 1)
    }

    @Test("Applying shelf size is one change and keeps the grid, folders and theme")
    func applyShelfSize() throws {
        let fixture = try Phase2RuntimeTests.Fixture()
        let state = fixture.state()
        let old = state.layout
        state.openSettingsPreview()
        for step in stride(from: 32, through: 96, by: 4) {
            var draft = try #require(state.settingsPreview)
            draft.workshopIconSize = Double(step)
            state.changeGridSettingsPreview(draft)
        }
        #expect(fixture.entries.isEmpty)
        #expect(state.applyGridSettingsPreview())
        state.handleEscape()
        #expect(state.settings.iconSize == 96 && state.layout == old)
        #expect(try fixture.settings.loadChecked().workshopIconSize == 96)
        #expect(fixture.snapshots.count == 1 && fixture.entries.count == 1)
        #expect(Theme.palette(for: .graphite).accent != Theme.palette(for: .orchestra).accent)
    }

    @Test("Page and home designation move in one save, or neither moves", arguments: [false, true])
    func pageMove(failure: Bool) throws {
        let fixture = try Phase2RuntimeTests.Fixture()
        let a = Page(name: "Первая", nodes: [.app(path: "/A.app")])
        let b = Page(name: "Вторая", nodes: [.app(path: "/B.app")])
        try #require(fixture.layout.save(GridLayout(pages: [a, b])))
        let state = fixture.state(snapshotFails: failure)
        #expect(state.movePage(from: 0, to: 1) == !failure)
        #expect(state.layout.pages == (failure ? [a, b] : [b, a]))
        #expect(state.settings.homePage == (failure ? 0 : 1))
        #expect(state.currentPage == state.settings.homePage)
        #expect(try fixture.layout.loadChecked() == state.layout)
        #expect(try fixture.settings.loadChecked() == state.settings)
        #expect(fixture.entries.count == (failure ? 0 : 1))
    }

    @Test("Swapping real pages preserves the single result and keyboard cursor of a search")
    func moveDuringSearch() async throws {
        let fixture = try Phase2RuntimeTests.Fixture()
        let pages = [Page(nodes: [.app(path: "/A.app")]), Page(nodes: [.app(path: "/B.app")])]
        try #require(fixture.layout.save(GridLayout(pages: pages)))
        let state = fixture.state(scan: {
            [AppItem(path: "/A.app", name: "Alpha", bundleID: nil),
             AppItem(path: "/B.app", name: "Bravo", bundleID: nil)]
        })
        state.rescan()
        await state.waitForPendingScan()
        state.searchQuery = "Bravo"
        state.showPageManager = true
        #expect(state.movePage(from: 0, to: 1))
        state.showPageManager = false
        #expect(state.currentPage == 0)
        #expect(state.currentPageNodes == [.app(path: "/B.app")])
        #expect(state.settings.homePage == 1)
    }

    @Test("A saved swap follows the page even when writing the journal failed")
    func swapWithUnrecordedJournal() throws {
        let fixture = try Phase2RuntimeTests.Fixture()
        let a = Page(name: "Первая", nodes: [.app(path: "/A.app")])
        let b = Page(name: "Вторая", nodes: [.app(path: "/B.app")])
        try #require(fixture.layout.save(GridLayout(pages: [a, b])))
        let state = fixture.state(journalFails: true)
        #expect(state.movePage(from: 0, to: 1))
        #expect(try fixture.layout.loadChecked().pages == [b, a])
        #expect(state.currentPage == 1 && state.settings.homePage == 1)
        #expect(state.persistenceError != nil && fixture.entries.isEmpty)
    }

    @Test("Closing settings eats the entire click but preserves a slider drag")
    func outsideClick() {
        let rect = CGRect(x: 938, y: 70, width: 408, height: 690)
        let inside = CGPoint(x: 950, y: 300)
        let outside = CGPoint(x: 200, y: 220)
        var routing = SettingsOutsideClick()
        #expect(routing.action(.leftMouseDown, point: inside, panel: rect) == .forward)
        #expect(routing.action(.leftMouseDragged, point: outside, panel: rect) == .forward)
        #expect(routing.action(.leftMouseUp, point: outside, panel: rect) == .forward)
        #expect(routing.action(.leftMouseDown, point: outside, panel: rect) == .dismiss)
        #expect(routing.action(.leftMouseDragged, point: inside, panel: nil) == .consume)
        #expect(routing.action(.leftMouseUp, point: outside, panel: nil) == .consume)
        #expect(routing.action(.leftMouseDown, point: outside, panel: nil) == .forward)
        #expect(routing.action(.leftMouseUp, point: outside, panel: nil) == .forward)
        #expect(routing.action(.rightMouseDown, point: outside, panel: rect) == .dismiss)
        #expect(routing.action(.rightMouseUp, point: outside, panel: nil) == .consume)
    }

    @Test("A rejected shelf launch never becomes a persistence failure")
    func unavailableShortcut() throws {
        let fixture = try Phase2RuntimeTests.Fixture()
        let state = fixture.state()
        let before = state.layout
        let missing = AppItem(path: fixture.root.appendingPathComponent("Missing.app").path,
                              name: "Демо", bundleID: nil, isDev: true)
        state.launch(missing)
        #expect(state.launchError?.contains("Демо") == true)
        #expect(state.persistenceError == nil)
        #expect(state.layout == before && fixture.entries.isEmpty)
        state.dismissLaunchError()
        #expect(state.launchError == nil)
    }

    @Test("The shelf is capped only by the viewport, never by column count")
    func independentShelf() {
        let viewport = CGSize(width: 1280, height: 720)
        let limit = ResponsiveIconLayout.shelfLimit(viewport: viewport)
        let grid = ResponsiveIconLayout.side(viewport: viewport, configured: 80,
                                              columns: 12, rows: 8, hasShelf: true, shelfSize: 96)
        #expect(grid < limit && limit == 90)
        #expect(ResponsiveIconLayout.shelfLimit(viewport: CGSize(width: 2560, height: 1440)) == 96)
    }
}
