import Foundation

/// Факты о сборке из мастерской, которых нет у обычной иконки в сетке:
/// возраст сборки и наличие у бандла собственной иконки.
///
/// Оба факта — про СОСТОЯНИЕ файла, а не про его содержимое: ни строки из
/// чужого `Info.plist`, ни путей наружу отсюда не выходит. Наружу уходят
/// только наши собственные слова («3 дня назад») и да/нет.
public enum WorkshopFacts {
    /// Когда бандл последний раз собран — mtime самой папки `.app`.
    /// nil — файла нет или атрибуты не читаются.
    public static func buildDate(bundlePath: String) -> Date? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: bundlePath)
        return attributes?[.modificationDate] as? Date
    }

    /// Есть ли у бандла СВОЯ иконка.
    ///
    /// Надёжного способа отличить «системная заглушка» от настоящей иконки в
    /// NSWorkspace нет (сравнивать картинки на глаз — гадание), поэтому спрашиваем
    /// первоисточник: `Info.plist` бандла. Иконка считается своей, если
    /// объявлен `CFBundleIconName` (каталог ассетов — файла на диске нет, проверить
    /// нечего) либо `CFBundleIconFile`, и названный им `.icns` действительно
    /// лежит в `Contents/Resources`. Свежесобранный бандл без иконки (или с
    /// ключом, но без файла — так собран Свиток) честно даёт false.
    public static func bundleHasOwnIcon(bundlePath: String) -> Bool {
        let contents = URL(fileURLWithPath: bundlePath).appendingPathComponent("Contents")
        let plistURL = contents.appendingPathComponent("Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil) as? [String: Any] else { return false }

        if let name = plist["CFBundleIconName"] as? String,
           !name.trimmingCharacters(in: .whitespaces).isEmpty {
            return true
        }
        guard let file = plist["CFBundleIconFile"] as? String,
              !file.trimmingCharacters(in: .whitespaces).isEmpty else { return false }

        let resources = contents.appendingPathComponent("Resources")
        let candidates = file.lowercased().hasSuffix(".icns") ? [file] : [file, file + ".icns"]
        return candidates.contains {
            FileManager.default.fileExists(atPath: resources.appendingPathComponent($0).path)
        }
    }

    /// Возраст сборки человеческим языком: «только что», «час назад», «3 дня назад».
    /// Единица — самая крупная, которая уже набралась; единственное число идёт
    /// без цифры («минуту назад»), потому что «1 минуту назад» человек не говорит.
    public static func humanAge(from date: Date, now: Date = Date()) -> String {
        let seconds = now.timeIntervalSince(date)
        // Часы на машине переводят, файлы приезжают из бэкапов — «в будущем»
        // это не ошибка, а нормальный случай; говорим «только что».
        guard seconds >= 60 else { return L10n.text("только что", "just now") }

        let minutes = Int(seconds / 60)
        if minutes < 60 { return ago(minutes, "минуту", "минуты", "минут", english: "minute") }

        let hours = minutes / 60
        if hours < 24 { return ago(hours, "час", "часа", "часов", english: "hour") }

        let days = hours / 24
        if days < 30 { return ago(days, "день", "дня", "дней", english: "day") }

        // Порог года считаем в днях, а не в «12 месяцах по 30»: иначе 360 дней
        // дали бы «0 лет назад».
        if days < 365 { return ago(max(days / 30, 1), "месяц", "месяца", "месяцев", english: "month") }

        return ago(days / 365, "год", "года", "лет", english: "year")
    }

    /// «час назад» / «3 дня назад» — единственное число без цифры.
    private static func ago(_ count: Int, _ one: String, _ few: String, _ many: String, english: String) -> String {
        if L10n.isEnglish {
            return count == 1 ? "1 \(english) ago" : "\(count) \(english)s ago"
        }
        let word = plural(count, one, few, many)
        return count == 1 ? "\(word) назад" : "\(count) \(word) назад"
    }

    /// Русское склонение по числу: 1 день, 2 дня, 5 дней (11–14 — всегда «дней»).
    public static func plural(_ count: Int, _ one: String, _ few: String, _ many: String) -> String {
        let n = abs(count)
        if n % 100 >= 11, n % 100 <= 14 { return many }
        switch n % 10 {
        case 1: return one
        case 2, 3, 4: return few
        default: return many
        }
    }
}
