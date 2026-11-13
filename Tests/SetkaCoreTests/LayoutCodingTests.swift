import Testing
import Foundation
@testable import SetkaCore

@Suite("Кодирование раскладки")
struct LayoutCodingTests {
    @Test("GridNode кодируется с дискриминатором type и восстанавливается")
    func gridNodeRoundtrip() throws {
        let layout = Layout(pages: [
            Page(nodes: [
                .app(path: "/Applications/Safari.app"),
                .group(GroupNode(name: "Игры", items: ["/Applications/Chess.app"])),
            ])
        ])
        let data = try JSONEncoder().encode(layout)
        let decoded = try JSONDecoder().decode(Layout.self, from: data)
        #expect(decoded == layout)

        let json = String(data: data, encoding: .utf8)!
        #expect(json.contains(#""type":"app""#))
        #expect(json.contains(#""type":"group""#))
    }

    @Test("Settings ограничиваются разумными пределами")
    func settingsClamp() {
        var s = Settings()
        s.columns = 99
        s.rows = 0
        s.iconSize = 5
        let c = s.clamped()
        #expect(c.columns == 12)
        #expect(c.rows == 2)
        #expect(c.iconSize == 48)
    }
}
