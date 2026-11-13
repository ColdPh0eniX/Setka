import Foundation
import Darwin

/// Кто обратился к Сетке. Актор — свойство точки входа, а не поле запроса:
/// в `IPCRequest` его нет и быть не должно (см. закрытый список аргументов там же).
///
/// Значения — по-русски, как в закрытом словаре отказов `IPCRefusal`.
public enum SetkaActor: String, Codable, Sendable, CaseIterable {
    /// Рука Антона: наш собственный `setka-cli` из того же бандла.
    case human = "человек"
    /// Любой сторонний процесс, постучавшийся в сокет.
    case agent = "агент"
    /// Мозг Ланы: предъявлен валидный токен коннектора.
    case lana = "лана"
    /// Правка файла данных (layout.json, settings.json, DevApps/*.json).
    case file = "файл"
    /// Подтвердить некого: URL-схема `setka://` доступна любому процессу.
    case unknown = "неизвестный"
}

/// Определение актора по точке входа.
///
/// ИЗВЕСТНЫЙ ПРЕДЕЛ МОДЕЛИ (говорим честно, чинить не пытаемся).
/// Всё, что работает под одним UID, — один принципал. Сторонний процесс может
/// просто запустить наш же `setka-cli` (или сделать exec на него) и получить
/// права `человек`; может прочитать файл токена и стать `лана`; может править
/// layout.json и стать `файл`. Разделения принципалов внутри одного UID у нас
/// нет — ни песочницы, ни подписи с разными Team ID, ни отдельного демона.
/// Peer-cred отвечает на вопрос «какой бинарник на том конце», а не «кто его
/// запустил». Это данность модели безопасности macOS для пользовательских
/// приложений без entitlements, а не баг Сетки: гейт режима (`ControlGate`)
/// защищает от случайного и от ленивого доступа, а не от целенаправленного
/// злоумышленника, уже исполняющего код под учёткой Антона.
public enum EntryPoint {
    /// Путь к доверенному CLI — `setka-cli` рядом с исполняемым файлом приложения.
    /// Подменяется в тестах; в работе не меняется.
    nonisolated(unsafe) public static var trustedCLIPath: String = defaultTrustedCLIPath()

    /// `…/Setka.app/Contents/MacOS/setka-cli` — сосед нашего бинарника.
    public static func defaultTrustedCLIPath() -> String {
        let ownDirectory = (Bundle.main.executablePath.map(URL.init(fileURLWithPath:))
            ?? URL(fileURLWithPath: CommandLine.arguments.first ?? "/"))
            .resolvingSymlinksInPath()
            .deletingLastPathComponent()
        return ownDirectory.appendingPathComponent("setka-cli").path
    }

    /// PID процесса на том конце unix-сокета. nil — ядро не ответило.
    public static func peerPID(ofSocket fd: Int32) -> pid_t? {
        var pid: pid_t = 0
        var size = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0, pid > 0 else {
            return nil
        }
        return pid
    }

    /// Полный путь исполняемого файла процесса. nil — процесс уже умер либо
    /// ядро не отдало путь.
    public static func executablePath(ofPID pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let written = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard written > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(written)), as: UTF8.self)
    }

    /// Учётная запись соединения определяется ядром, независимо от CLI и токена.
    public static func peerUID(ofSocket fd: Int32) -> uid_t? {
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0 else { return nil }
        return uid
    }

    public static func acceptsPeer(uid: uid_t?, owner: uid_t = geteuid()) -> Bool {
        guard let uid else { return false }
        return uid == owner
    }

    /// Актор для соединения по сокету.
    ///
    /// Порядок: сперва спрашиваем ядро, кто на том конце (`LOCAL_PEERPID` →
    /// `proc_pidpath`); наш собственный `setka-cli` — `человек`, всё остальное —
    /// `агент`. Валидный токен коннектора поднимает до `лана` независимо от
    /// peer-cred: токен и есть подтверждение для мозга Ланы.
    ///
    /// Если peer-cred недоступен (ядро не ответило, процесс успел умереть,
    /// путь не читается) — актор `агент`: меньшее из прав, а не большее.
    public static func actorForSocket(fd: Int32, token: String?) -> SetkaActor {
        if ConnectorToken.matches(token) { return .lana }
        guard let pid = peerPID(ofSocket: fd),
              let path = executablePath(ofPID: pid) else { return .agent }
        let peer = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        let trusted = URL(fileURLWithPath: trustedCLIPath).resolvingSymlinksInPath().path
        return peer == trusted ? .human : .agent
    }
}

/// Гейт двух режимов Сетки. Стоит в точке применения (`AppState`), а не в
/// обработчике команд: новый путь вызова упрётся в него сам.
///
/// Режим 1 (по умолчанию) — обычный лаунчер: менять состояние вправе только рука.
/// Режим 2 («Лана за пультом») — изменяющие операции открыты и для агентов.
/// Переключается ТОЛЬКО тумблером в настройках: глагола, расширяющего
/// собственные права, у модели нет и не будет — ни в IPC, ни в URL-схеме,
/// ни через правку settings.json. Достоверное состояние режима лежит в
/// отдельном файле `control-mode` (`ControlModeStore`), который пишет ровно
/// один вызов — `AppState.setControlMode`. В settings.json режима нет: тот
/// файл приглашён к ручной правке, и режим в нём поднимался бы по приглашению.
public enum ControlGate {
    /// Вправе ли актор менять состояние Сетки.
    public static func allows(actor: SetkaActor, controlMode: Bool) -> Bool {
        switch actor {
        case .human:
            // Рука Антона — всегда: это его приложение.
            return true
        case .file:
            // Правка файла данных руками — обещанный способ управления Сеткой
            // («правьте руками — применяется на лету»). Защита здесь файловая:
            // кто может писать в ~/Library/Application Support/Setka, тот и так
            // может всё. Источник правки неизвестен — это честно записано в
            // актора, а не спрятано под «человеком».
            //
            // Решение осознанное и НЕ спрятанное: файловый канал режимом не
            // закрывается, и это прямо написано агентам в AI-GUIDE.md.
            // Исключение из этого исключения — сам режим: он вынесен из
            // settings.json в `control-mode` именно потому, что через
            // приглашённый файл поднимать себе права нельзя.
            return true
        case .agent, .lana:
            return controlMode
        case .unknown:
            // URL-схема: подтвердить некого. Изменяющих операций не бывает
            // ни в каком режиме — иначе `open setka://…` был бы дверью без замка.
            return false
        }
    }

    /// Отказ из закрытого словаря, если актору нельзя; nil — можно.
    public static func refusal(actor: SetkaActor, controlMode: Bool) -> IPCRefusal? {
        allows(actor: actor, controlMode: controlMode) ? nil : .noPermission
    }
}

/// Гейт объяснения: изменяющая команда не от руки Антона обязана нести `reason`.
///
/// Смысл не в том, что объяснению можно верить — нельзя, это самоотчёт модели.
/// Смысл в том, что действие без объяснения нельзя предъявить человеку: в
/// квитанции останется «кто-то что-то переставил». Поэтому нет объяснения —
/// отказ `нужно`, и операция не исполняется.
public enum ReasonGate {
    /// Предел длины: 200 знаков. Длиннее — отказ `предел`, а не молчаливая
    /// обрезка: обрезанное объяснение хуже отсутствующего, оно выглядит целым.
    public static let maxLength = 200

    /// Нужен ли `reason` этому актору.
    ///
    /// ОСОЗНАННОЕ ОТСТУПЛЕНИЕ, названное вслух: `файл` объяснения не приносит.
    /// У правки layout.json/settings.json нет запроса, куда его положить, —
    /// требовать `reason` значило бы закрыть обещанный файловый канал
    /// («правьте руками — применяется на лету»). В журнале такая операция
    /// стоит с актором `файл` и пустым объяснением: источник неизвестен,
    /// и это записано честно, а не спрятано.
    public static func isRequired(for actor: SetkaActor) -> Bool {
        switch actor {
        case .agent, .lana: return true
        case .human, .file, .unknown: return false
        }
    }

    /// Отказ из закрытого словаря, если объяснения нет или оно длиннее предела.
    public static func refusal(actor: SetkaActor, reason: String?) -> IPCRefusal? {
        let trimmed = reason?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmed, trimmed.count > maxLength { return .limit }
        if isRequired(for: actor), trimmed?.isEmpty ?? true { return .required }
        return nil
    }

    /// Объяснение в том виде, в каком оно ложится в журнал: без управляющих
    /// символов (одна запись — одна строка) и не длиннее предела.
    public static func sanitized(_ reason: String?) -> String? {
        guard let reason else { return nil }
        let scalars = reason.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        let text = String(String.UnicodeScalarView(scalars))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : String(text.prefix(maxLength))
    }
}
