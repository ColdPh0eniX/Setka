import Testing
import Foundation
@testable import SetkaCore

@Suite("Вложенные папки")
struct NestedGroupsTests {
    private var base: Layout {
        Layout(pages: [
            Page(nodes: [
                .group(GroupNode(id: "g1", name: "Первая", items: ["/1.app", "/2.app"])),
                .group(GroupNode(id: "g2", name: "Вторая", items: ["/3.app", "/4.app"])),
                .app(path: "/loose.app"),
            ])
        ])
    }

    @Test("Объединение: содержимое переезжает, папка исчезает")
    func merge() {
        var layout = base
        LayoutOps.mergeGroups(draggedID: "g1", into: "g2", in: &layout)
        #expect(LayoutOps.findGroup(id: "g1", in: layout) == nil)
        let g2 = LayoutOps.findGroup(id: "g2", in: layout)
        #expect(g2?.items == ["/3.app", "/4.app", "/1.app", "/2.app"])
        #expect(layout.pages[0].nodes.count == 2)
    }

    @Test("Вложение: папка становится дочерней")
    func nest() {
        var layout = base
        #expect(LayoutOps.canNest(draggedID: "g1", into: "g2", in: layout))
        LayoutOps.nestGroup(draggedID: "g1", into: "g2", in: &layout)
        let g2 = LayoutOps.findGroup(id: "g2", in: layout)
        #expect(g2?.hasSubgroups == true)
        #expect(LayoutOps.findGroup(id: "g1", in: layout)?.items == ["/1.app", "/2.app"])
        #expect(LayoutOps.parentGroupID(of: "g1", in: layout) == "g2")
        #expect(layout.allAppPaths.count == 5)
    }

    @Test("Глубина ограничена: во вложенную и с подпапками вкладывать нельзя")
    func depthLimit() {
        var layout = base
        LayoutOps.nestGroup(draggedID: "g1", into: "g2", in: &layout)
        LayoutOps.append(.group(GroupNode(id: "g3", name: "Третья", items: ["/5.app"])),
                         to: &layout, page: 0)
        // g1 теперь вложена — в неё нельзя.
        #expect(!LayoutOps.canNest(draggedID: "g3", into: "g1", in: layout))
        // g2 содержит подпапку — её никуда нельзя.
        #expect(!LayoutOps.canNest(draggedID: "g2", into: "g3", in: layout))
        // Простую g3 в верхнеуровневую g2 — можно.
        #expect(LayoutOps.canNest(draggedID: "g3", into: "g2", in: layout))
    }

    @Test("placeApp переносит приложение между группами и растворяет источник")
    func placeAppMovesBetweenGroups() {
        var layout = base
        LayoutOps.placeApp(path: "/1.app", inGroup: "g2", at: 0, in: &layout)
        // g1 осталась с одним «/2.app» → растворилась в приложение.
        #expect(LayoutOps.findGroup(id: "g1", in: layout) == nil)
        #expect(layout.pages[0].nodes.first?.id == "app:/2.app")
        #expect(LayoutOps.findGroup(id: "g2", in: layout)?.items
                == ["/1.app", "/3.app", "/4.app"])
    }

    @Test("placeApp с страницы в группу не плодит дубликат")
    func placeAppFromPage() {
        var layout = base
        LayoutOps.placeApp(path: "/loose.app", inGroup: "g2", at: 99, in: &layout)
        #expect(layout.pages[0].nodes.count == 2) // loose ушёл со страницы
        #expect(LayoutOps.findGroup(id: "g2", in: layout)?.items
                == ["/3.app", "/4.app", "/loose.app"])
        #expect(layout.allAppPaths.count == 5)
    }

    @Test("Старый формат items читается, новый children пишется")
    func codableMigration() throws {
        let legacy = #"{"pages":[{"nodes":[{"type":"group","name":"Г","items":["/a.app"]}]}]}"#
        let layout = try JSONDecoder().decode(Layout.self, from: Data(legacy.utf8))
        guard case .group(let group)? = layout.pages.first?.nodes.first else {
            Issue.record("группа не прочиталась"); return
        }
        #expect(group.items == ["/a.app"])

        let encoded = String(data: try JSONEncoder().encode(layout), encoding: .utf8)!
        #expect(encoded.contains(#""children""#))
    }

    @Test("Merge со сканом чистит вложенные группы рекурсивно")
    func mergeCleansNested() {
        var layout = base
        LayoutOps.nestGroup(draggedID: "g1", into: "g2", in: &layout)
        // Приложения g1 исчезли с диска.
        let merged = LayoutMerger.merge(layout: layout,
                                        scannedPaths: ["/3.app", "/4.app", "/loose.app"],
                                        itemsPerPage: 10)
        #expect(LayoutOps.findGroup(id: "g1", in: merged) == nil)
        #expect(LayoutOps.findGroup(id: "g2", in: merged)?.children.count == 2)
    }
}
