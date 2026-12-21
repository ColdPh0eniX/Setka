import SetkaCore
import Testing
@testable import SetkaApp

@Suite("Language changes inside Settings")
@MainActor struct LanguagePreviewTests {
    @Test func immediateLanguageChangeKeepsGridEditsPending() throws {
        let fixture = try Phase2RuntimeTests.Fixture()
        let state = fixture.state()
        let original = state.layout
        state.openSettingsPreview()
        var draft = try #require(state.settingsPreview)
        draft.columns = 4
        draft.rows = 3
        draft.workshopIconSize = 44
        state.changeGridSettingsPreview(draft)

        for choice in [InterfaceLanguage.en, .ru] {
            var next = state.settings
            next.interfaceLanguage = choice
            #expect(state.applySettings(next, persist: true) == nil)
            #expect(state.settingsPreview == draft && state.hasGridSettingsChanges)
            #expect(state.settingsForPresentation.interfaceLanguage == choice)
            #expect(state.settingsForPresentation.columns == draft.columns)
            #expect(state.settingsForPresentation.rows == draft.rows)
            #expect(state.settingsForPresentation.workshopIconSize == draft.workshopIconSize)
            #expect(try fixture.settings.loadChecked() == next)
            #expect(try fixture.layout.loadChecked() == original)
        }

        #expect(state.applyGridSettingsPreview())
        state.closeSettingsPreview()
        let saved = try fixture.settings.loadChecked()
        #expect(saved.interfaceLanguage == .ru)
        #expect(saved.columns == draft.columns && saved.rows == draft.rows)
        #expect(saved.workshopIconSize == draft.workshopIconSize)
    }
}
