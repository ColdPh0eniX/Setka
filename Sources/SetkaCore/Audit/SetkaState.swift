import Foundation
import CryptoKit

/// Состояние Сетки, которое умеет вернуть откат: раскладка и настройки.
///
/// Больше в снимок ничего не входит намеренно. Список установленных приложений
/// (`appsByPath`) — не состояние, а факт о диске: его возвращать некуда и незачем.
/// Режим 2 (`control-mode`) в снимок тоже не входит и откатом не меняется:
/// иначе откат стал бы глаголом, расширяющим собственные права.
public struct SetkaState: Codable, Equatable, Sendable {
    public var layout: Layout
    public var settings: Settings

    public init(layout: Layout, settings: Settings) {
        self.layout = layout
        self.settings = settings
    }

    /// Обычная смена сетки перенарезает страницы; восстановление снимка сохраняет их.
    public func applyingSettings(_ fresh: Settings, reflowLayout: Bool = true) -> SetkaState {
        let clamped = fresh.clamped()
        let gridChanged = settings.columns != clamped.columns || settings.rows != clamped.rows
        let nextLayout = reflowLayout && gridChanged
            ? LayoutMerger.reflow(layout: layout, itemsPerPage: clamped.columns * clamped.rows)
            : layout
        return SetkaState(layout: nextLayout, settings: clamped)
    }

    /// Детерминированная сериализация состояния.
    public func serialized() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)) ?? Data()
    }

    /// Отпечаток состояния — SHA-256 от детерминированной сериализации, hex.
    ///
    /// Нужен ровно для одного: перед откатом сверить, не изменилось ли
    /// состояние с тех пор, как откатываемая операция его оставила. Сравнивать
    /// целые раскладки дорого и хрупко, хранить их в журнале — жирно;
    /// 64 знака в строке журнала решают ту же задачу.
    public var hash: String {
        let digest = SHA256.hash(data: serialized())
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

/// Служебная очередь обратимости: снимки и журнал пишутся здесь, а не на
/// главном потоке — ответ на команду их не ждёт.
///
/// Очередь одна и последовательная нарочно: снимок «до» обязан лечь на диск
/// раньше, чем строка журнала, которая на него ссылается, а откат обязан
/// увидеть обе. Порядок гарантирован самой очередью, отдельных замков не нужно.
public enum SetkaAudit {
    public static let queue = DispatchQueue(label: "ru.setka.audit", qos: .utility)

    /// Дождаться, пока очередь допишет всё начатое. Вызывается только оттуда,
    /// где читать журнал и снимки нужно наверняка (откат, квитанция).
    public static func flush() {
        queue.sync {}
    }

    /// Каталог данных: 0700 безусловно (`attributes:` в createDirectory
    /// действует только на вновь созданный каталог).
    static func ensureDirectoryChecked(_ url: URL, permissions: Int = 0o700) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: url, withIntermediateDirectories: true,
                                     attributes: [.posixPermissions: permissions])
        try manager.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
    }

    static func ensureDirectory(_ url: URL, permissions: Int = 0o700) {
        let manager = FileManager.default
        try? manager.createDirectory(at: url, withIntermediateDirectories: true,
                                     attributes: [.posixPermissions: permissions])
        try? manager.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
    }
}
