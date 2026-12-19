import Foundation
import Testing
import SetkaCore
@testable import SetkaApp

@Suite("Separate colour and geometry drafts")
@MainActor struct ThemePreviewTests {
    typealias Fixture = Phase2RuntimeTests.Fixture

    @Test func accentOnlyKeepsBaseAndShelfBehaviour() {
        var settings = Settings(appearance: .orchestra)
        var style = settings.themeStyle
        style.accent = "#95EFFF"
        settings.customTheme = style
        let palette = Theme.palette(for: settings)
        #expect(palette.isOrchestra)
        #expect(palette.accent != Theme.orchestra.accent)
        #expect(palette.panel == Theme.orchestra.panel)
    }

    @Test func sliderDoesNotWriteOrCommitWithGrid() throws {
        let f = try Fixture()
        let state = f.state()
        let original = state.settings
        state.openSettingsPreview()
        var style = original.themeStyle
        style.accent = "#B5E4F9"
        for value in 0...100 {
            style.shadow = value
            state.previewTheme(style)
        }
        #expect(state.settingsForPresentation.customTheme == style)
        #expect(!state.hasGridSettingsChanges)
        #expect(f.snapshots.isEmpty && f.entries.isEmpty)
        var grid = try #require(state.settingsPreview)
        grid.rows = original.rows == 3 ? 5 : 3
        state.changeGridSettingsPreview(grid)
        #expect(state.applyGridSettingsPreview())
        #expect(state.settings.customTheme == nil)
        #expect(state.settingsForPresentation.customTheme == style)
        state.closeSettingsPreview()
        #expect(state.settingsForPresentation.customTheme == nil)
        #expect(try f.settings.loadChecked().customTheme == nil)
        #expect(f.snapshots.count == 1)
    }

    @Test func saveOnlyColoursAndResetLater() throws {
        let f = try Fixture()
        let state = f.state()
        let original = state.settings
        state.openSettingsPreview()
        var grid = try #require(state.settingsPreview)
        grid.columns = original.columns == 5 ? 7 : 5
        state.changeGridSettingsPreview(grid)
        var style = original.themeStyle
        style.accent = "#abefe5"
        state.previewTheme(style)
        #expect(state.saveTheme(style))
        #expect(state.hasGridSettingsChanges)
        #expect(try f.settings.loadChecked().columns == original.columns)
        #expect(state.settings.customTheme == style.normalized)
        #expect(state.saveTheme(style))
        #expect(f.snapshots.count == 1)
        state.closeSettingsPreview()
        #expect(!state.saveTheme(nil))
        state.openSettingsPreview()
        #expect(state.saveTheme(nil))
        #expect(state.settings == original)
        #expect(f.snapshots.count == 2)
    }

    @Test func invalidPaletteAndBrokenStorageCannotReplaceSavedTheme() throws {
        let f = try Fixture()
        let state = f.state(snapshotFails: true)
        state.openSettingsPreview()
        var style = state.settings.themeStyle
        style.text = style.surface
        state.previewTheme(style)
        #expect(state.settingsForPresentation.customTheme == nil)
        #expect(!state.saveTheme(style))
        style.text = "#EEEEFF"
        #expect(!state.saveTheme(style))
        #expect(state.settings.customTheme == nil)
        #expect(f.entries.isEmpty)
    }
}
