import Foundation
import Testing
@testable import SetkaCore

@Suite("Colour validation and compatible settings")
struct ThemeStyleTests {
    @Test func legacySettingsDoNotAcquireExtraFields() throws {
        for base in Settings.Appearance.allCases {
            let original = Settings(columns: 9, appearance: base)
            let data = try JSONEncoder().encode(original)
            #expect(!String(decoding: data, as: UTF8.self).contains("customTheme"))
            let loaded = try JSONDecoder().decode(Settings.self, from: data)
            #expect(original == loaded)
            #expect(loaded.themeStyle == ThemeStyle.preset(base))
            #expect(loaded.themeStyle.validationError == nil)
        }
    }

    @Test func malformedThemeIsLocalToPalette() throws {
        for value in ["true", "{}", ##"{"background":"#010101","surface":"#FAFAFA","text":"#FFFFFF","accent":"#C7CEFF","shadow":20}"##] {
            let data = Data(#"{"columns":8,"appearance":"orchestra","customTheme":\#(value)}"#.utf8)
            let loaded = try JSONDecoder().decode(Settings.self, from: data)
            #expect(loaded == Settings(columns: 8, appearance: .orchestra))
        }
    }

    @Test func preserveChangesOnReload() throws {
        var settings = Settings(appearance: .orchestra)
        var style = settings.themeStyle
        style.accent = "#a0eee3"
        style.shadow = 0
        settings.customTheme = style
        let loaded = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings))
        #expect(loaded.themeStyle == style.normalized)
        #expect(loaded.themeStyle.accent == "#A0EEE3")
        #expect(loaded.appearance == .orchestra)
    }

    @Test func literalColoursAndContrast() {
        var style = ThemeStyle.preset(.graphite)
        for bad in ["#F00", "#FFFFFFFF", " red   ", "#+FFFFF", "#００００００", "#123456", "#242424"] {
            style.accent = bad
            #expect(style.validationError != nil)
        }
        style.accent = "#B7D2FF"
        style.shadow = 100
        #expect(style.validationError == nil)
        style.shadow = 101
        #expect(style.validationError != nil)
        style.shadow = -1
        #expect(style.validationError != nil)
        style.shadow = 50
        style.background = "#454545"
        style.accent = "#909090"
        #expect(style.validationError != nil)
        style.accent = "#B7D2FF"
        style.text = "#292929"
        #expect(style.validationError != nil)
        style.text = "#FFFFFF"
        style.background = "#FFFFFF"
        #expect(style.validationError != nil)
    }
}
