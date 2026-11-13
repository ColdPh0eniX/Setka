import Foundation

/// Настройки приложения — сериализуются в человекочитаемый settings.json.
public struct Settings: Codable, Equatable, Sendable {
    /// Фон сетки.
    public enum Background: Codable, Equatable, Sendable {
        /// Живой анимированный градиент (по умолчанию).
        case gradient
        /// Пользовательское изображение.
        case image(path: String)

        private enum CodingKeys: String, CodingKey { case type, path }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            switch try container.decode(String.self, forKey: .type) {
            case "image":
                self = .image(path: try container.decode(String.self, forKey: .path))
            default:
                self = .gradient
            }
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .gradient:
                try container.encode("gradient", forKey: .type)
            case .image(let path):
                try container.encode("image", forKey: .type)
                try container.encode(path, forKey: .path)
            }
        }
    }

    public var columns: Int
    public var rows: Int
    /// Размер иконки в пунктах.
    public var iconSize: Double
    public var background: Background
    /// Отключить все анимации (тишина и экономия ресурсов).
    public var reduceMotion: Bool
    public var showMenuBarIcon: Bool
    public var showWorkshop: Bool
    /// Мини-иконки в плитке группы: 2 → 2×2, 3 → 3×3.
    public var groupMiniGrid: Int
    /// Интервал повторного перелистывания при удержании иконки у края (сек).
    public var edgeFlipDelay: Double
    /// Главная страница (0-базная) — открывается при показе Сетки.
    public var homePage: Int

    // Поля `controlMode` здесь НЕТ и быть не должно. Режим 2 («Лана за пультом»)
    // живёт в отдельном хранилище `ControlModeStore` — settings.json приглашён
    // к ручной правке, и режим в нём был бы подъёмом прав по приглашению.
    // Ключ `controlMode`, встреченный в файле, игнорируется, но не молча:
    // см. `Settings.mentionsControlMode` и предупреждение в настройках.

    public init(columns: Int = 7, rows: Int = 5, iconSize: Double = 96,
                background: Background = .gradient, reduceMotion: Bool = false,
                showMenuBarIcon: Bool = false, groupMiniGrid: Int = 3,
                edgeFlipDelay: Double = 1.0, homePage: Int = 0, showWorkshop: Bool = true) {
        self.columns = columns
        self.rows = rows
        self.iconSize = iconSize
        self.background = background
        self.reduceMotion = reduceMotion
        self.showMenuBarIcon = showMenuBarIcon
        self.showWorkshop = showWorkshop
        self.groupMiniGrid = groupMiniGrid
        self.edgeFlipDelay = edgeFlipDelay
        self.homePage = homePage
    }

    // Терпимый декодер: отсутствующие ключи получают значения по умолчанию,
    // чтобы старый settings.json не сбрасывался при появлении новых полей.
    // Лишние ключи (в том числе устаревший `controlMode`) просто не читаются —
    // файл со старым ключом разбирается без ошибки и ничего не сбрасывает.
    private enum CodingKeys: String, CodingKey {
        case columns, rows, iconSize, background, reduceMotion, showMenuBarIcon,
             groupMiniGrid, edgeFlipDelay, homePage, showWorkshop
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Settings()
        columns = try c.decodeIfPresent(Int.self, forKey: .columns) ?? defaults.columns
        rows = try c.decodeIfPresent(Int.self, forKey: .rows) ?? defaults.rows
        iconSize = try c.decodeIfPresent(Double.self, forKey: .iconSize) ?? defaults.iconSize
        background = try c.decodeIfPresent(Background.self, forKey: .background) ?? defaults.background
        reduceMotion = try c.decodeIfPresent(Bool.self, forKey: .reduceMotion) ?? defaults.reduceMotion
        showMenuBarIcon = try c.decodeIfPresent(Bool.self, forKey: .showMenuBarIcon) ?? defaults.showMenuBarIcon
        showWorkshop = try c.decodeIfPresent(Bool.self, forKey: .showWorkshop) ?? defaults.showWorkshop
        groupMiniGrid = try c.decodeIfPresent(Int.self, forKey: .groupMiniGrid) ?? defaults.groupMiniGrid
        edgeFlipDelay = try c.decodeIfPresent(Double.self, forKey: .edgeFlipDelay) ?? defaults.edgeFlipDelay
        homePage = try c.decodeIfPresent(Int.self, forKey: .homePage) ?? defaults.homePage
    }

    /// Есть ли в сыром содержимом settings.json ключ `controlMode`.
    ///
    /// Это признак попытки поднять себе права правкой файла настроек: поля с
    /// таким именем у нас больше нет, класть его туда некому и незачем.
    /// Поведение при этом не меняется (значение игнорируется), но факт
    /// показывается человеку в настройках и уходит в NSLog — тихо проглотить
    /// нельзя: молчаливый обход хуже изменённого правила.
    public static func mentionsControlMode(in data: Data) -> Bool {
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let dictionary = object as? [String: Any] else { return false }
        return dictionary.keys.contains("controlMode")
    }

    /// Ограничение значений разумными пределами (защита от ручной правки файла).
    public func clamped() -> Settings {
        var s = self
        s.columns = min(max(s.columns, 3), 12)
        s.rows = min(max(s.rows, 2), 10)
        s.iconSize = min(max(s.iconSize, 48), 192)
        s.groupMiniGrid = min(max(s.groupMiniGrid, 2), 3)
        s.edgeFlipDelay = min(max(s.edgeFlipDelay, 0.3), 3.0)
        s.homePage = max(s.homePage, 0)
        return s
    }
}

/// Пути хранения данных Сетки.
public enum SetkaPaths {
    public static var supportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Setka", isDirectory: true)
    }
    public static var settingsFile: URL { supportDirectory.appendingPathComponent("settings.json") }
    public static var layoutFile: URL { supportDirectory.appendingPathComponent("layout.json") }
    public static var socketFile: URL { supportDirectory.appendingPathComponent("setka.sock") }
    /// Токен коннектора для мозга Ланы (0600).
    public static var connectorTokenFile: URL {
        supportDirectory.appendingPathComponent("connector-token")
    }
    /// Достоверное состояние режима 2 (0600). Намеренно ОТДЕЛЬНО от
    /// settings.json: тот приглашён к ручной правке, а режим — нет.
    /// Пишется только из тумблера настроек (см. ControlModeStore).
    public static var controlModeFile: URL {
        supportDirectory.appendingPathComponent("control-mode")
    }
    /// Кольцевой буфер снимков «до» (каталог 0700, файлы 0600).
    public static var snapshotsDirectory: URL {
        supportDirectory.appendingPathComponent("snapshots", isDirectory: true)
    }
    /// Журнал операций, append-only, одна строка — один факт (0600).
    public static var journalFile: URL {
        supportDirectory.appendingPathComponent("journal.jsonl")
    }
    /// Единственный архив журнала: ротация по размеру затирает предыдущий.
    public static var journalArchiveFile: URL {
        supportDirectory.appendingPathComponent("journal.1.jsonl")
    }
}
