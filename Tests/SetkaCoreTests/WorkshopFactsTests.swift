import Testing
import Foundation
@testable import SetkaCore

@Suite("Мастерская: возраст сборки и наличие иконки")
struct WorkshopFactsTests {
    private func age(minutesAgo: Double) -> String {
        let now = Date()
        return WorkshopFacts.humanAge(from: now.addingTimeInterval(-minutesAgo * 60), now: now)
    }

    @Test("Свежая сборка — «только что»")
    func justNow() {
        #expect(age(minutesAgo: 0) == "только что")
        #expect(age(minutesAgo: 0.5) == "только что")
        // Часы перевели или файл приехал из бэкапа — не ошибка, а «только что».
        let now = Date()
        #expect(WorkshopFacts.humanAge(from: now.addingTimeInterval(600), now: now) == "только что")
    }

    @Test("Минуты и часы склоняются, единственное число — без цифры")
    func minutesAndHours() {
        #expect(age(minutesAgo: 1) == "минуту назад")
        #expect(age(minutesAgo: 2) == "2 минуты назад")
        #expect(age(minutesAgo: 5) == "5 минут назад")
        #expect(age(minutesAgo: 21) == "21 минуту назад")
        #expect(age(minutesAgo: 60) == "час назад")
        #expect(age(minutesAgo: 60 * 3) == "3 часа назад")
        #expect(age(minutesAgo: 60 * 5) == "5 часов назад")
        #expect(age(minutesAgo: 60 * 11) == "11 часов назад")
    }

    @Test("Дни, месяцы и годы склоняются")
    func daysMonthsYears() {
        let day = 60.0 * 24
        #expect(age(minutesAgo: day) == "день назад")
        #expect(age(minutesAgo: day * 3) == "3 дня назад")
        #expect(age(minutesAgo: day * 7) == "7 дней назад")
        #expect(age(minutesAgo: day * 12) == "12 дней назад")
        #expect(age(minutesAgo: day * 30) == "месяц назад")
        #expect(age(minutesAgo: day * 62) == "2 месяца назад")
        #expect(age(minutesAgo: day * 200) == "6 месяцев назад")
        // 360 дней — ещё не год: считаем порог в днях, а не в «12 месяцах по 30».
        #expect(age(minutesAgo: day * 360) == "12 месяцев назад")
        #expect(age(minutesAgo: day * 400) == "год назад")
        #expect(age(minutesAgo: day * 800) == "2 года назад")
        #expect(age(minutesAgo: day * 365 * 5) == "5 лет назад")
    }

    @Test("Правило склонения: 1/2-4/остальные, 11-14 — всегда «много»")
    func pluralRule() {
        #expect(WorkshopFacts.plural(1, "день", "дня", "дней") == "день")
        #expect(WorkshopFacts.plural(2, "день", "дня", "дней") == "дня")
        #expect(WorkshopFacts.plural(5, "день", "дня", "дней") == "дней")
        #expect(WorkshopFacts.plural(11, "день", "дня", "дней") == "дней")
        #expect(WorkshopFacts.plural(12, "день", "дня", "дней") == "дней")
        #expect(WorkshopFacts.plural(14, "день", "дня", "дней") == "дней")
        #expect(WorkshopFacts.plural(21, "день", "дня", "дней") == "день")
        #expect(WorkshopFacts.plural(22, "день", "дня", "дней") == "дня")
        #expect(WorkshopFacts.plural(101, "день", "дня", "дней") == "день")
        #expect(WorkshopFacts.plural(111, "день", "дня", "дней") == "дней")
    }

    // MARK: - Своя иконка у бандла

    private func makeBundle(iconFile: String?, iconName: String? = nil,
                            createIcns: Bool) throws -> URL {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("setka-icon-\(UUID().uuidString)", isDirectory: true)
        let bundle = root.appendingPathComponent("Demo.app", isDirectory: true)
        let resources = bundle.appendingPathComponent("Contents/Resources", isDirectory: true)
        try fm.createDirectory(at: resources, withIntermediateDirectories: true)

        var plist: [String: Any] = ["CFBundleName": "Demo"]
        if let iconFile { plist["CFBundleIconFile"] = iconFile }
        if let iconName { plist["CFBundleIconName"] = iconName }
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml,
                                                      options: 0)
        try data.write(to: bundle.appendingPathComponent("Contents/Info.plist"))
        if createIcns, let iconFile {
            let name = iconFile.hasSuffix(".icns") ? iconFile : iconFile + ".icns"
            try Data([0]).write(to: resources.appendingPathComponent(name))
        }
        return bundle
    }

    @Test("Иконки нет: ни ключа в Info.plist, ни файла")
    func noIconAtAll() throws {
        let bundle = try makeBundle(iconFile: nil, createIcns: false)
        defer { try? FileManager.default.removeItem(at: bundle.deletingLastPathComponent()) }
        #expect(WorkshopFacts.bundleHasOwnIcon(bundlePath: bundle.path) == false)
    }

    @Test("Ключ есть, а файла .icns нет — иконки нет (так собран Свиток)")
    func iconKeyWithoutFile() throws {
        let bundle = try makeBundle(iconFile: "AppIcon", createIcns: false)
        defer { try? FileManager.default.removeItem(at: bundle.deletingLastPathComponent()) }
        #expect(WorkshopFacts.bundleHasOwnIcon(bundlePath: bundle.path) == false)
    }

    @Test("Ключ и файл на месте — иконка своя")
    func iconKeyWithFile() throws {
        let bundle = try makeBundle(iconFile: "Оберег", createIcns: true)
        defer { try? FileManager.default.removeItem(at: bundle.deletingLastPathComponent()) }
        #expect(WorkshopFacts.bundleHasOwnIcon(bundlePath: bundle.path) == true)
    }

    @Test("CFBundleIconName (каталог ассетов) считается своей иконкой")
    func iconNameCountsAsOwn() throws {
        let bundle = try makeBundle(iconFile: nil, iconName: "AppIcon", createIcns: false)
        defer { try? FileManager.default.removeItem(at: bundle.deletingLastPathComponent()) }
        #expect(WorkshopFacts.bundleHasOwnIcon(bundlePath: bundle.path) == true)
    }

    @Test("Несуществующий бандл — иконки нет, даты нет")
    func missingBundle() {
        #expect(WorkshopFacts.bundleHasOwnIcon(bundlePath: "/nope/Nope.app") == false)
        #expect(WorkshopFacts.buildDate(bundlePath: "/nope/Nope.app") == nil)
    }

    @Test("Дата сборки — mtime бандла")
    func buildDateIsBundleMtime() throws {
        let bundle = try makeBundle(iconFile: nil, createIcns: false)
        defer { try? FileManager.default.removeItem(at: bundle.deletingLastPathComponent()) }
        let date = WorkshopFacts.buildDate(bundlePath: bundle.path)
        #expect(date != nil)
        #expect(abs(date!.timeIntervalSinceNow) < 60)
    }
}
