import Testing
@testable import SetkaCore

@Suite("Операции drag-and-drop над раскладкой")
struct LayoutOpsTests {
    private func paths(_ nodes: [GridNode]) -> [String] {
        nodes.map { node in
            switch node {
            case .app(let p): return p
            case .group(let g): return "[\(g.name):\(g.items.joined(separator: ","))]"
            }
        }
    }

    private var base: Layout {
        Layout(pages: [
            Page(nodes: [.app(path: "/A.app"), .app(path: "/B.app"), .app(path: "/C.app")]),
            Page(nodes: [.app(path: "/D.app")]),
        ])
    }

    @Test("Перенос узла в другую позицию своей страницы")
    func moveWithinPage() {
        var layout = base
        LayoutOps.move(nodeID: "app:/A.app", in: &layout, toPage: 0, at: 2)
        #expect(paths(layout.pages[0].nodes) == ["/B.app", "/C.app", "/A.app"])
    }

    @Test("Перенос узла на другую страницу")
    func moveAcrossPages() {
        var layout = base
        LayoutOps.move(nodeID: "app:/B.app", in: &layout, toPage: 1, at: 0)
        #expect(paths(layout.pages[0].nodes) == ["/A.app", "/C.app"])
        #expect(paths(layout.pages[1].nodes) == ["/B.app", "/D.app"])
    }

    @Test("Бросок приложения на приложение создаёт группу из двух")
    func combineCreatesGroup() {
        var layout = base
        LayoutOps.combine(draggedPath: "/A.app", targetNodeID: "app:/C.app",
                          in: &layout, fallbackPage: 0, newGroupName: "Группа")
        #expect(paths(layout.pages[0].nodes) == ["/B.app", "[Группа:/C.app,/A.app]"])
    }

    @Test("Бросок приложения на группу добавляет его в группу")
    func combineAppendsToGroup() {
        var layout = Layout(pages: [
            Page(nodes: [
                .group(GroupNode(id: "g1", name: "Г", items: ["/X.app"])),
                .app(path: "/A.app"),
            ])
        ])
        LayoutOps.combine(draggedPath: "/A.app", targetNodeID: "group:g1",
                          in: &layout, fallbackPage: 0, newGroupName: "Группа")
        #expect(paths(layout.pages[0].nodes) == ["[Г:/X.app,/A.app]"])
    }

    @Test("Цель исчезла — узел возвращается на страницу, а не теряется")
    func combineFallback() {
        var layout = base
        LayoutOps.combine(draggedPath: "/A.app", targetNodeID: "app:/GONE.app",
                          in: &layout, fallbackPage: 1, newGroupName: "Группа")
        #expect(layout.allAppPaths.contains("/A.app"))
        #expect(paths(layout.pages[1].nodes) == ["/D.app", "/A.app"])
    }

    @Test("Reorder внутри группы")
    func reorderInGroup() {
        var layout = Layout(pages: [
            Page(nodes: [.group(GroupNode(id: "g1", name: "Г",
                                          items: ["/1.app", "/2.app", "/3.app"]))])
        ])
        LayoutOps.reorderInGroup(path: "/3.app", groupID: "g1", in: &layout, at: 0)
        guard case .group(let g) = layout.pages[0].nodes[0] else {
            Issue.record("группа исчезла"); return
        }
        #expect(g.items == ["/3.app", "/1.app", "/2.app"])
    }

    @Test("Вынос из группы: группа из двух растворяется в приложение")
    func extractDissolvesPair() {
        var layout = Layout(pages: [
            Page(nodes: [.group(GroupNode(id: "g1", name: "Г",
                                          items: ["/1.app", "/2.app"]))])
        ])
        LayoutOps.extractFromGroup(path: "/1.app", groupID: "g1",
                                   in: &layout, toPage: 0, at: nil)
        #expect(paths(layout.pages[0].nodes) == ["/2.app", "/1.app"])
    }

    @Test("Вынос из большой группы сохраняет группу и вставляет по индексу")
    func extractKeepsBigGroup() {
        var layout = Layout(pages: [
            Page(nodes: [
                .app(path: "/A.app"),
                .group(GroupNode(id: "g1", name: "Г",
                                 items: ["/1.app", "/2.app", "/3.app"])),
            ])
        ])
        LayoutOps.extractFromGroup(path: "/2.app", groupID: "g1",
                                   in: &layout, toPage: 0, at: 0)
        #expect(paths(layout.pages[0].nodes) == ["/2.app", "/A.app", "[Г:/1.app,/3.app]"])
    }
}
