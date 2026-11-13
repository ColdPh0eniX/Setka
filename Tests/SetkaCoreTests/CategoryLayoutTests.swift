import Testing
@testable import SetkaCore

@Suite("Раскладка по категориям")
struct CategoryLayoutTests {
    @Test("Страница = категория, категории и приложения по алфавиту")
    func categoriesBecomePages() {
        let layout = CategoryLayoutBuilder.byCategories(items: [
            ("/b.app", "Браузер", "Интернет"),
            ("/z.app", "Здоровье", "Медицина"),
            ("/a.app", "Аптека", "Медицина"),
        ], itemsPerPage: 10)
        #expect(layout.pages.count == 2)
        #expect(layout.pages[0].name == "Интернет")
        #expect(layout.pages[1].name == "Медицина")
        #expect(layout.pages[1].nodes.map(\.id) == ["app:/a.app", "app:/z.app"])
    }

    @Test("Большая категория переливается на «Имя 2»")
    func overflowGetsNumberedPages() {
        let items = (1 ... 5).map { ("/app\($0).app", "Прило\($0)", "Утилиты") }
        let layout = CategoryLayoutBuilder.byCategories(items: items, itemsPerPage: 2)
        #expect(layout.pages.count == 3)
        #expect(layout.pages[0].name == "Утилиты 1")
        #expect(layout.pages[2].name == "Утилиты 3")
        #expect(layout.pages[2].nodes.count == 1)
    }

    @Test("Алфавитная перестройка: страницы без имён, порядок по имени")
    func alphabeticalRebuild() {
        let layout = CategoryLayoutBuilder.alphabetical(items: [
            ("/y.app", "Яндекс"), ("/a.app", "Акварель"), ("/m.app", "Мольберт"),
        ], itemsPerPage: 2)
        #expect(layout.pages.count == 2)
        #expect(layout.pages[0].name == nil)
        #expect(layout.pages[0].nodes.map(\.id) == ["app:/a.app", "app:/m.app"])
        #expect(layout.pages[1].nodes.map(\.id) == ["app:/y.app"])
    }
}
