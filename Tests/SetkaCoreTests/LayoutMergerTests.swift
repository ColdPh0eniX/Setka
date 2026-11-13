import Testing
@testable import SetkaCore

@Suite("Слияние раскладки со сканом")
struct LayoutMergerTests {
    private func appPaths(_ nodes: [GridNode]) -> [String] {
        nodes.compactMap { if case .app(let p) = $0 { p } else { nil } }
    }

    @Test("Пустая раскладка наполняется страницами по itemsPerPage")
    func initialFill() {
        let paths = (1 ... 7).map { "/Applications/App\($0).app" }
        let merged = LayoutMerger.merge(layout: Layout(), scannedPaths: paths, itemsPerPage: 3)
        #expect(merged.pages.count == 3)
        #expect(merged.pages[0].nodes.count == 3)
        #expect(merged.pages[2].nodes.count == 1)
        #expect(merged.allAppPaths == Set(paths))
    }

    @Test("Исчезнувшие приложения удаляются, пустые группы схлопываются")
    func removalAndGroupCollapse() {
        let layout = Layout(pages: [
            Page(nodes: [
                .app(path: "/A.app"),
                .group(GroupNode(name: "Группа", items: ["/B.app", "/C.app"])),
                .app(path: "/D.app"),
            ])
        ])
        // B и C исчезли → группа схлопывается; D исчез.
        let merged = LayoutMerger.merge(layout: layout, scannedPaths: ["/A.app"], itemsPerPage: 10)
        #expect(merged.pages.count == 1)
        #expect(merged.pages[0].nodes.count == 1)
        #expect(appPaths(merged.pages[0].nodes) == ["/A.app"])
    }

    @Test("Новые приложения добавляются в конец, порядок существующих не меняется")
    func appendPreservesOrder() {
        let layout = Layout(pages: [
            Page(nodes: [.app(path: "/Z.app"), .app(path: "/A.app")])
        ])
        let merged = LayoutMerger.merge(layout: layout,
                                        scannedPaths: ["/A.app", "/M.app", "/Z.app"],
                                        itemsPerPage: 2)
        #expect(appPaths(merged.pages[0].nodes) == ["/Z.app", "/A.app"]) // порядок сохранён
        #expect(merged.pages.count == 2) // перелив
        #expect(appPaths(merged.pages[1].nodes) == ["/M.app"])
    }

    @Test("Приложения внутри групп не считаются новыми")
    func groupedAppsNotDuplicated() {
        let layout = Layout(pages: [
            Page(nodes: [.group(GroupNode(name: "Г", items: ["/A.app"]))])
        ])
        let merged = LayoutMerger.merge(layout: layout, scannedPaths: ["/A.app"], itemsPerPage: 5)
        #expect(merged.pages[0].nodes.count == 1)
        #expect(merged.allAppPaths == ["/A.app"])
    }

    // MARK: - Мастерская: витрина, а не раскладка (2.5)

    @Test("Приложение мастерской не попадает в страницы")
    func devAppNotAddedToPages() {
        let merged = LayoutMerger.merge(layout: Layout(),
                                        scannedPaths: ["/A.app", "/dev/Лана.app"],
                                        itemsPerPage: 10,
                                        devPaths: ["/dev/Лана.app"])
        #expect(merged.allAppPaths == ["/A.app"])
    }

    @Test("Приложение мастерской вычищается из старой раскладки, в том числе из группы")
    func devAppRemovedFromExistingLayout() {
        let layout = Layout(pages: [
            Page(nodes: [
                .app(path: "/A.app"),
                .app(path: "/dev/Лана.app"),
                .group(GroupNode(name: "Г", items: ["/B.app", "/dev/Свиток.app"])),
                .group(GroupNode(name: "Только dev", items: ["/dev/Оберег.app"])),
            ])
        ])
        let merged = LayoutMerger.merge(
            layout: layout,
            scannedPaths: ["/A.app", "/B.app", "/dev/Лана.app", "/dev/Свиток.app", "/dev/Оберег.app"],
            itemsPerPage: 10,
            devPaths: ["/dev/Лана.app", "/dev/Свиток.app", "/dev/Оберег.app"])
        // Осталось: A и группа с одним B; группа из одного dev схлопнулась.
        #expect(merged.allAppPaths == ["/A.app", "/B.app"])
        #expect(merged.pages[0].nodes.count == 2)
    }

    @Test("Установленная копия и сборка в мастерской — разные записи")
    func installedAndWorkshopCopiesAreSeparate() {
        // Один и тот же по смыслу «Свиток», но разные пути: установленный
        // остаётся в раскладке, сборка уходит на полку.
        let merged = LayoutMerger.merge(
            layout: Layout(),
            scannedPaths: ["/Applications/Svitok.app", "/dev/Свиток/dist/Svitok.app"],
            itemsPerPage: 10,
            devPaths: ["/dev/Свиток/dist/Svitok.app"])
        #expect(merged.allAppPaths == ["/Applications/Svitok.app"])
    }

    @Test("Reflow перенарезает страницы, сохраняя порядок узлов")
    func reflowKeepsOrder() {
        let layout = Layout(pages: [
            Page(nodes: [.app(path: "/1.app"), .app(path: "/2.app"), .app(path: "/3.app")]),
            Page(nodes: [.app(path: "/4.app"), .app(path: "/5.app")]),
        ])
        let reflowed = LayoutMerger.reflow(layout: layout, itemsPerPage: 2)
        #expect(reflowed.pages.count == 3)
        #expect(appPaths(reflowed.pages.flatMap(\.nodes)) ==
                ["/1.app", "/2.app", "/3.app", "/4.app", "/5.app"])
    }
}
