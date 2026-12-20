import Foundation
import Testing
@testable import SetkaCore

@Suite("Перенос настроек и раскладки между Mac")
struct PortableProfileTests {
    private let a = AppItem(path: "/Old/First.app", name: "Первое", bundleID: "com.example.First")
    private let b = AppItem(path: "/Old/Second.app", name: "Второе", bundleID: "com.example.second")
    private let shelf = AppItem(path: "/Private/Stage.app", name: "Эскиз",
                                bundleID: "com.example.stage", isDev: true)
    private let first = AppItem(path: "/Local/Moved.app", name: "На месте", bundleID: "com.example.first")
    private let extra = AppItem(path: "/Local/Extra.app", name: "Ещё", bundleID: nil)
    private let blank = SetkaState(layout: Layout(pages: [Page()]), settings: Settings())

    private var original: SetkaState {
        var settings = Settings(columns: 3, rows: 2, iconSize: 64,
                                background: .image(path: "/Private/wall.jpg"), reduceMotion: true,
                                showMenuBarIcon: true, groupMiniGrid: 2, edgeFlipDelay: 1.5, homePage: 1,
                                showWorkshop: false, workshopIconSize: 48, appearance: .orchestra)
        settings.customTheme = .preset(.orchestra)
        settings.customTheme?.shadow = 32
        let child = GroupNode(id: "local-secret", name: "Связь", items: [a.path, shelf.path])
        return SetkaState(layout: Layout(pages: [
            Page(name: "Архив", nodes: [.app(path: b.path)]),
            Page(name: "Для работы", nodes: [.group(GroupNode(name: "Моя папка", children: [.group(child)]))])
        ]), settings: settings)
    }

    private func exported() throws -> Data {
        try PortableProfile.export(state: original, apps: [a, b, shelf])
    }

    @Test("В файле нет путей и полки. На другом Mac сохраняются местные параметры и папки")
    func roundTrip() throws {
        let data = try exported()
        let text = String(decoding: data, as: UTF8.self)
        for token in ["/Old", "/Private", "local-secret", "com.example.stage", "Первое",
                      "controlMode", "showWorkshop", "showMenuBarIcon", "wall.jpg"] {
            #expect(!text.contains(token))
        }
        let kept = GroupNode(id: "portable-1", name: "Своя", items: [extra.path])
        var local = blank
        local.settings.background = .image(path: "/Local/Photo.jpg")
        local.layout.pages = [Page(name: "Здесь", nodes: [.group(kept), .app(path: first.path)])]
        let apps = [shelf, first, extra]
        let result = try PortableProfile.preview(data: data, current: local, apps: apps)
        #expect(result.matched == 1)
        #expect(result.missing == 1)
        #expect(result.added == 1)
        #expect(result.state.layout.allAppPaths == Set([first.path, extra.path]))
        var expected = original.settings
        expected.background = local.settings.background
        expected.showWorkshop = local.settings.showWorkshop
        expected.showMenuBarIcon = local.settings.showMenuBarIcon
        expected.homePage = 0
        #expect(result.state.settings == expected)
        let pages = result.state.layout.pages
        #expect(pages.map(\.name) == ["Для работы", "Здесь"])
        #expect(pages.last?.nodes == [.group(kept)])
        guard case .group(let outer)? = pages.first?.nodes.first,
              case .group(let inner)? = outer.children.first else {
            Issue.record("Потеряны вложенные папки")
            return
        }
        #expect(outer.name == "Моя папка")
        #expect(inner.name == "Связь")
        #expect(inner.items == [first.path])
        #expect(Set([outer.id, inner.id, kept.id]).count == 3)
        let repeated = try PortableProfile.preview(data: data, current: result.state, apps: apps)
        #expect(repeated.state == result.state)
    }

    @Test("Две копии приложения пропускаются на обеих сторонах. Местные элементы не теряются")
    func ambiguous() throws {
        let data = try exported()
        let apps = [a, first, b, extra, shelf]
        let proposal = try PortableProfile.preview(data: data, current: blank, apps: apps)
        #expect(proposal.matched == 1)
        #expect(proposal.missing == 1)
        #expect(proposal.added == 3)
        #expect(proposal.state.layout.pages.first?.nodes == [.app(path: b.path)])
        #expect(proposal.state.layout.allAppPaths == Set([a.path, first.path, b.path, extra.path]))
        let noAmbiguous = try PortableProfile.export(state: original, apps: apps)
        #expect(!String(decoding: noAmbiguous, as: UTF8.self).contains("com.example.first"))
        #expect(throws: (any Error).self) {
            try PortableProfile.preview(data: data, current: original, apps: [a, first, shelf])
        }
    }

    @Test("Оставшиеся местные страницы делятся под новый размер без смены порядка")
    func localOverflow() throws {
        let more = (0..<8).map { AppItem(path: "/Local/\($0).app", name: "\($0)", bundleID: nil) }
        var local = blank
        local.layout.pages = [Page(name: "Старые", nodes: more.map { .app(path: $0.path) })]
        let proposal = try PortableProfile.preview(data: exported(), current: local, apps: [a, b] + more)
        let pages = proposal.state.layout.pages
        #expect(proposal.state.settings.homePage == 1)
        #expect(pages.map { $0.nodes.count } == [1, 1, 6, 2])
        #expect(pages.dropFirst(2).first?.name == "Старые")
        #expect(pages.dropFirst(2).flatMap(\.nodes) == local.layout.pages[0].nodes)
    }

    @Test("Именованные пустые страницы и знаки пунктуации сохраняются один раз")
    func emptyNamedPage() throws {
        var source = original
        let empty = Page(name: "Планы: [Май] \"Тест\"")
        source.layout.pages.insert(empty, at: 0)
        let data = try PortableProfile.export(state: source, apps: [a, b])
        var local = blank
        let kept = Page(name: "На потом")
        local.layout.pages = [empty, kept]
        let result = try PortableProfile.preview(data: data, current: local, apps: [a, b])
        #expect(result.state.layout.pages.first == empty)
        #expect(result.state.layout.pages.last == kept)
        #expect(result.state.layout.pages.count == 4)
        let repeated = try PortableProfile.preview(data: data, current: result.state, apps: [a, b])
        #expect(repeated.state == result.state)
    }

    @Test("Чужие поля, подмена пути, дубли, нечитаемая тема и ошибки структуры отклоняются")
    func malformed() throws {
        let text = String(decoding: try exported(), as: UTF8.self)
        let edits = [
            (#""version":1"#, #""version":2"#),
            (#""version":1"#, #""version":1,"controlMode":2"#),
            (#""version":1"#, #""version":1,"version":1"#),
            (#""columns":3"#, #""columns":0"#),
            (#""homePage":1"#, #""homePage":999"#),
            (#""shadow":32"#, #""shadow":130"#),
            (#""shadow":32"#, #""shadow":32,"extra":false"#),
            ("#F9F7F3", "#0E0E11"),
            ("com.example.second", "com.example.FIRST"),
            ("com.example.second", "file:/Foreign.app"),
            ("Архив", "/Private/Home"),
            (#""bundleID":"com.example.first""#, #""bundleID":"com.example.first","path":"local""#),
            (#""bundleID":"com.example.first""#, #""name":"Лишняя","children":[{"bundleID":"com.example.first"}]"#)
        ]
        for (before, after) in edits {
            let raw = text.replacingOccurrences(of: before, with: after)
            try #require(raw != text)
            #expect(throws: (any Error).self) {
                try PortableProfile.preview(data: Data(raw.utf8), current: blank, apps: [a, b])
            }
        }
        let tooLarge = Data(repeating: 32, count: PortableProfile.maximumBytes + 1)
        for data in [tooLarge, Data(), Data(repeating: 91, count: 10_000)] {
            #expect(throws: (any Error).self) {
                try PortableProfile.preview(data: data, current: blank, apps: [a, b])
            }
        }
    }
}
