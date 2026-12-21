import Foundation
import Testing
@testable import SetkaCore

@Suite("Interface language and profile compatibility")
struct InterfaceLanguageTests {
    @Test func followsPreferredSupportedLanguage() {
        #expect(InterfaceLanguage.preferred(in: ["fr", "ru-RU", "en"]) == .ru)
        #expect(InterfaceLanguage.preferred(in: ["EN_GB", "ru"]) == .en)
        #expect(InterfaceLanguage.preferred(in: ["rue", "fr"]) == .en)
        #expect(InterfaceLanguage.preferred(in: []) == .en)
        #expect(InterfaceLanguage.system.resolved == InterfaceLanguage.preferred(in: Locale.preferredLanguages))
        #expect(InterfaceLanguage.ru.resolved == .ru)
        #expect(InterfaceLanguage.en.resolved == .en)
    }

    @Test func preservesLegacySnapshotAndUndoHash() throws {
        // The pre-language format omits the system choice, even with a custom shelf size.
        let legacy = Data(#"{"layout":{"pages":[{"nodes":[]}]},"settings":{"appearance":"orchestra","background":{"type":"gradient"},"columns":8,"edgeFlipDelay":1,"groupMiniGrid":3,"homePage":0,"iconSize":96,"reduceMotion":false,"rows":5,"showMenuBarIcon":false,"showWorkshop":true,"workshopIconSize":48}}"#.utf8)
        var state = try JSONDecoder().decode(SetkaState.self, from: legacy)
        #expect(state.settings.interfaceLanguage == .system)
        #expect(state.serialized() == legacy)
        let baseline = state.hash
        #expect(baseline == "8395cc74c8059fa656b50221ad7078a7b2699665fa04d99f3331a079499e10d8")
        for choice in [InterfaceLanguage.ru, .en] {
            state.settings.interfaceLanguage = choice
            #expect(state.hash != baseline)
            let restored = try JSONDecoder().decode(SetkaState.self, from: state.serialized())
            #expect(restored == state)
        }
        state.settings.interfaceLanguage = .system
        #expect(state.hash == baseline)
    }

    @Test func invalidChoiceLeavesOtherSettingsIntact() throws {
        for raw in [#""fr""#, "false", "null"] {
            let data = Data(#"{"columns":9,"interfaceLanguage":\#(raw)}"#.utf8)
            let decoded = try JSONDecoder().decode(Settings.self, from: data)
            #expect(decoded == Settings(columns: 9))
        }
    }

    @Test func profileImportKeepsLanguageOfReceivingMac() throws {
        let item = AppItem(path: "/Sample.app", name: "Sample", bundleID: "com.example.sample")
        var source = SetkaState(layout: Layout(pages: [Page(name: "Моя папка", nodes: [.app(path: item.path)])]),
                                settings: Settings(columns: 8))
        source.settings.interfaceLanguage = .en
        let data = try PortableProfile.export(state: source, apps: [item])
        #expect(!String(decoding: data, as: UTF8.self).contains("interfaceLanguage"))
        var destination = SetkaState(layout: Layout(pages: [Page()]), settings: Settings())
        destination.settings.interfaceLanguage = .ru
        let preview = try PortableProfile.preview(data: data, current: destination, apps: [item])
        #expect(preview.matched == 1)
        #expect(preview.state.settings.columns == 8)
        #expect(preview.state.settings.interfaceLanguage == .ru)
        #expect(preview.state.layout.pages.first?.name == "Моя папка")
    }

    @Test func concurrentTranslationsStayLocalToEachTask() async {
        async let english = Self.labels(.en)
        async let russian = Self.labels(.ru)
        let (en, ru) = await (english, russian)
        #expect(en == ["Setka", "Alpha", "Beta", "Release", "1 day ago", "2 days ago"])
        #expect(ru == ["Сетка", "Альфа", "Бета", "Релиз", "день назад", "2 дня назад"])
    }

    private static func labels(_ language: InterfaceLanguage) async -> [String] {
        await L10n.$override.withValue(language) {
            let now = Date(timeIntervalSince1970: 864_000)
            let name = SetkaIntroduction.name
            await Task.yield()
            #expect(SetkaIntroduction.aboutText.contains(name))
            #expect(SetkaIntroduction.tourText.contains(language == .en ? "Search" : "Поиск"))
            #expect(WorkshopGuide.agentPrompt.contains(language == .en ? "Workshop" : "Мастерская"))
            #expect(WorkshopGuide.agentPrompt.contains("workshop status"))
            return [name, WorkshopStage.dev.title, WorkshopStage.beta.title, WorkshopStage.release.title,
                    WorkshopFacts.humanAge(from: now.addingTimeInterval(-86_400), now: now),
                    WorkshopFacts.humanAge(from: now.addingTimeInterval(-172_800), now: now)]
        }
    }
}
