import AppKit
import SetkaCore
import Testing
@testable import SetkaApp

@Suite("Страницы и миниатюры")
struct PageManagerTests {
    private let desktop = CGSize(width: 2560, height: 1440)

    @Test("Панель принимает навигацию и Enter, оставляя ввод имени и системные сочетания штатным обработчикам")
    func keyboardRouting() {
        #expect(PageManagerInput.command(for: 123, flags: [], editing: false) == .turn(-1))
        #expect(PageManagerInput.command(for: 124, flags: [], editing: false) == .turn(1))
        #expect(PageManagerInput.command(for: 36, flags: [], editing: false) == .open)
        #expect(PageManagerInput.command(for: 53, flags: [], editing: false) == .close)
        #expect(PageManagerInput.command(for: 36, flags: [], editing: true) == nil)
        #expect(PageManagerInput.command(for: 53, flags: [], editing: true) == nil)
        #expect(PageManagerInput.command(for: 123, flags: .command, editing: false) == nil)
    }

    @Test("В кадре центральная страница и только два ближайших соседа")
    func visiblePages() {
        let strip = PageStrip(count: 500, selected: 41, viewport: desktop)
        #expect(Array(strip.visible) == [40, 41, 42])
        #expect(strip.offset(of: 41) == 0)
        #expect(strip.offset(of: 40) == -strip.offset(of: 42))
        #expect(strip.offset(of: 42) - strip.screen.width / 2 < strip.width / 2)
        #expect(strip.neighbor(14) == 42)
        #expect(strip.neighbor(-5) == 40)
        #expect(strip.neighbor(0) == nil)
    }

    @Test("Границы после изменения числа страниц и пустая сетка")
    func changedPageCount() {
        let empty = PageStrip(count: 0, selected: 4, viewport: .zero)
        #expect(empty.visible.isEmpty)
        #expect(empty.neighbor(-1) == nil)
        #expect(empty.neighbor(1) == nil)
        let one = PageStrip(count: 1, selected: 3, viewport: desktop)
        #expect(Array(one.visible) == [0])
        #expect(one.neighbor(1) == nil)
        #expect(one.neighbor(-1) == nil)
        let last = PageStrip(count: 3, selected: 7, viewport: desktop)
        #expect(Array(last.visible) == [1, 2])
        #expect(last.selected == 2)
        #expect(last.neighbor(1) == nil)
        #expect(last.neighbor(-1) == 1)
    }

    @Test("Лента умещается по ширине и высоте на узком, широком и низком экранах")
    func fitViewport() {
        for size in [CGSize(width: 640, height: 480), CGSize(width: 768, height: 1024),
                     CGSize(width: 1728, height: 420), desktop] {
            let strip = PageStrip(count: 5, selected: 0, viewport: size)
            #expect(strip.width + 44 < size.width)
            #expect(strip.screen.height + 180 < size.height)
            #expect(strip.screen.width > 0)
            #expect(strip.screen.width < strip.width)
        }
    }

    @Test("Перестановка требует горизонтального переноса на соседний экран")
    func reorder() {
        let strip = PageStrip(count: 3, selected: 1, viewport: desktop)
        #expect(strip.dropTarget(CGSize(width: 8, height: 0)) == nil)
        #expect(strip.dropTarget(CGSize(width: 120, height: 320)) == nil)
        #expect(strip.dropTarget(CGSize(width: -700, height: 0)) == 0)
        #expect(strip.dropTarget(CGSize(width: 700, height: 0)) == 2)
        let first = PageStrip(count: 3, selected: 0, viewport: desktop)
        #expect(first.dropTarget(CGSize(width: -700, height: 0)) == nil)
    }

    @Test("Позиции папок сохраняются, миниатюры учитывают вложенные приложения и ограничение 2×2")
    func folderOrder() {
        let nested = GroupNode(name: "Вложенная", items: ["b", "c", "d", "e"])
        let folder = GroupNode(name: "Проекты", children: [.app(path: "a"), .group(nested)])
        let page = Page(nodes: [.app(path: "first"), .group(folder),
                                .group(GroupNode(name: "Пустая", items: [])), .app(path: "last")])
        let preview = PageMiniaturePlan(page: page, settings: AppSettings(groupMiniGrid: 2), revision: 1)
        #expect(preview.tiles == [.app("first"), .folder(["a", "b", "c", "d"]),
                                  .folder([]), .app("last")])
        let updated = PageMiniaturePlan(page: page, settings: AppSettings(groupMiniGrid: 3), revision: 2)
        #expect(updated.tiles[1] == .folder(["a", "b", "c", "d", "e"]))
        #expect(updated != preview)
    }
}
