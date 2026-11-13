import Foundation

/// Токен коннектора: единственный способ для мозга Ланы назваться `лана`.
/// Правда — файл `~/Library/Application Support/Setka/connector-token`
/// (0600, каталог 0700). Никакой криптографии своей не изобретаем: это просто
/// разделяемый секрет в файле, который читается правами файловой системы.
///
/// Токен — не «поле актора в запросе»: он не сообщает, кто пришёл, а
/// подтверждает владение секретом, выданным приложением. Актор из него
/// выводит `EntryPoint.actorForSocket`, а не обработчик команды.
public enum ConnectorToken {
    /// Подменяется в тестах — боевой токен они не трогают.
    nonisolated(unsafe) public static var fileURL: URL = SetkaPaths.connectorTokenFile

    /// 32 случайных байта → base64url без «=» (43 символа).
    public static func generate() -> String {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0 ..< 32).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Токен при старте приложения: есть — оставляем, нет — заводим.
    @discardableResult
    public static func ensureExists(at url: URL? = nil) -> String? {
        let url = url ?? fileURL
        if let existing = read(from: url) { return existing }
        let token = generate()
        return write(token, to: url) ? token : nil
    }

    /// Запись с правами 0600; каталог — 0700.
    /// `attributes:` в createDirectory применяется только к вновь создаваемым
    /// каталогам, поэтому права на каталог ставим безусловно.
    @discardableResult
    public static func write(_ token: String, to url: URL? = nil) -> Bool {
        let url = url ?? fileURL
        let directory = url.deletingLastPathComponent()
        let manager = FileManager.default
        try? manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                     attributes: [.posixPermissions: 0o700])
        try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let created = manager.createFile(atPath: url.path, contents: Data((token + "\n").utf8),
                                         attributes: [.posixPermissions: 0o600])
        if created {
            try? manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
        return created
    }

    public static func read(from url: URL? = nil) -> String? {
        let url = url ?? fileURL
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Совпадает ли предъявленный токен с записанным. Пустой/отсутствующий —
    /// нет; отсутствие файла — нет.
    public static func matches(_ candidate: String?, storedIn url: URL? = nil) -> Bool {
        guard let candidate, !candidate.isEmpty,
              let stored = read(from: url) else { return false }
        return constantTimeEquals(candidate, stored)
    }

    /// Сравнение постоянного времени: без ранних выходов, в том числе по длине.
    public static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        var diff = x.count ^ y.count
        for i in 0 ..< max(x.count, y.count) {
            let cx = i < x.count ? x[i] : 0
            let cy = i < y.count ? y[i] : 0
            diff |= Int(cx ^ cy)
        }
        return diff == 0
    }
}
