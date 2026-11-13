import Testing
import Foundation
import Darwin
@testable import SetkaCore

/// Suite последовательный: тесты подменяют глобальные точки настройки
/// (`EntryPoint.trustedCLIPath`, `ConnectorToken.fileURL`) — параллельный запуск
/// перемешал бы подмены между собой.
@Suite("Актор точки входа", .serialized)
struct EntryPointActorTests {
    /// Свежий каталог под токен: боевой ~/Library/.../connector-token тесты не трогают.
    private func withTemporaryToken(_ body: (URL) throws -> Void) rethrows {
        let previous = ConnectorToken.fileURL
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("setka-token-\(UUID().uuidString)", isDirectory: true)
        ConnectorToken.fileURL = directory.appendingPathComponent("connector-token")
        defer {
            ConnectorToken.fileURL = previous
            try? FileManager.default.removeItem(at: directory)
        }
        try body(ConnectorToken.fileURL)
    }

    /// Пара соединённых сокетов: на том конце — сам тестовый процесс.
    private func withSocketPair(_ body: (Int32) throws -> Void) rethrows {
        var fds: [Int32] = [-1, -1]
        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
        defer { close(fds[0]); close(fds[1]) }
        try body(fds[0])
    }

    @Test("Тело запроса не может назначить актора")
    func actorCannotComeFromRequestBody() throws {
        // Поля actor в закрытом списке аргументов нет — запрос отвергается целиком.
        let json = #"{"command":"rescan","actor":"человек"}"#
        #expect(throws: IPCRequest.UnknownArgument.self) {
            try JSONDecoder().decode(IPCRequest.self, from: Data(json.utf8))
        }
        // И даже если бы разобрался — взять актора из IPCRequest неоткуда:
        // у структуры есть только command, page и token.
        let plain = try JSONDecoder().decode(IPCRequest.self,
                                             from: Data(#"{"command":"rescan"}"#.utf8))
        #expect(plain.command == .rescan)
        #expect(plain.token == nil)
    }

    @Test("Свой setka-cli на том конце сокета — актор человек")
    func ownCLIPeerIsHuman() throws {
        let previous = EntryPoint.trustedCLIPath
        defer { EntryPoint.trustedCLIPath = previous }
        // «Доверенный CLI» = сам тестовый процесс: он и стоит на том конце пары.
        EntryPoint.trustedCLIPath = try #require(EntryPoint.executablePath(ofPID: getpid()))
        try withTemporaryToken { _ in
            try withSocketPair { fd in
                #expect(EntryPoint.actorForSocket(fd: fd, token: nil) == .human)
            }
        }
    }

    @Test("Чужой процесс на том конце сокета — актор агент")
    func foreignPeerIsAgent() throws {
        let previous = EntryPoint.trustedCLIPath
        defer { EntryPoint.trustedCLIPath = previous }
        EntryPoint.trustedCLIPath = "/usr/bin/false" // заведомо не мы
        try withTemporaryToken { _ in
            try withSocketPair { fd in
                #expect(EntryPoint.actorForSocket(fd: fd, token: nil) == .agent)
            }
        }
    }

    @Test("Peer-cred недоступен — актор агент, а не человек")
    func missingPeerCredentialsFallBackToAgent() throws {
        // getsockopt на не-сокете отвечает ENOTSOCK: прав от этого не прибавляется.
        let previous = EntryPoint.trustedCLIPath
        defer { EntryPoint.trustedCLIPath = previous }
        EntryPoint.trustedCLIPath = try #require(EntryPoint.executablePath(ofPID: getpid()))
        try withTemporaryToken { _ in
            #expect(EntryPoint.peerPID(ofSocket: -1) == nil)
            #expect(EntryPoint.actorForSocket(fd: -1, token: nil) == .agent)
        }
    }

    @Test("Верный токен даёт лану независимо от peer-cred, неверный — нет")
    func tokenGivesLana() throws {
        let previous = EntryPoint.trustedCLIPath
        defer { EntryPoint.trustedCLIPath = previous }
        EntryPoint.trustedCLIPath = "/usr/bin/false"
        try withTemporaryToken { url in
            let token = try #require(ConnectorToken.ensureExists())
            #expect(token.count == 43) // 32 байта → base64url без «=»
            #expect(ConnectorToken.read(from: url) == token)

            try withSocketPair { fd in
                #expect(EntryPoint.actorForSocket(fd: fd, token: token) == .lana)
                #expect(EntryPoint.actorForSocket(fd: fd, token: token + "x") == .agent)
                #expect(EntryPoint.actorForSocket(fd: fd, token: "") == .agent)
                #expect(EntryPoint.actorForSocket(fd: fd, token: nil) == .agent)
            }
        }
    }

    @Test("Файл токена: права 0600, каталог 0700")
    func tokenFilePermissions() throws {
        try withTemporaryToken { url in
            ConnectorToken.ensureExists()
            let manager = FileManager.default
            let file = try manager.attributesOfItem(atPath: url.path)
            let directory = try manager.attributesOfItem(
                atPath: url.deletingLastPathComponent().path)
            #expect(file[.posixPermissions] as? NSNumber == 0o600)
            #expect(directory[.posixPermissions] as? NSNumber == 0o700)
        }
    }

    @Test("Сравнение токена не падает на разной длине")
    func constantTimeComparisonHandlesLengths() {
        #expect(ConnectorToken.constantTimeEquals("abc", "abc"))
        #expect(!ConnectorToken.constantTimeEquals("abc", "abcd"))
        #expect(!ConnectorToken.constantTimeEquals("abcd", "abc"))
        #expect(!ConnectorToken.constantTimeEquals("", "abc"))
        #expect(!ConnectorToken.constantTimeEquals("abc", ""))
        #expect(ConnectorToken.constantTimeEquals("", ""))
        // Кириллица и разная длина в байтах — тоже без падения.
        #expect(!ConnectorToken.constantTimeEquals("токен", "token"))
    }

    @Test("Актор называется словами протокола")
    func actorRawValues() {
        let expected: [SetkaActor: String] = [
            .human: "человек",
            .agent: "агент",
            .lana: "лана",
            .file: "файл",
            .unknown: "неизвестный",
        ]
        for (actor, raw) in expected {
            #expect(actor.rawValue == raw)
        }
        #expect(SetkaActor.allCases.count == expected.count)
    }
}

@Suite("Гейт двух режимов")
struct ControlGateTests {
    @Test("Режим 1: изменяющая операция от агента отказывается кодом нет_права")
    func agentRefusedWhenModeOff() {
        #expect(ControlGate.allows(actor: .agent, controlMode: false) == false)
        #expect(ControlGate.refusal(actor: .agent, controlMode: false) == .noPermission)
        #expect(ControlGate.allows(actor: .lana, controlMode: false) == false)
        #expect(ControlGate.refusal(actor: .lana, controlMode: false) == .noPermission)
    }

    @Test("Режим 1: рука Антона проходит")
    func humanPassesWhenModeOff() {
        #expect(ControlGate.allows(actor: .human, controlMode: false))
        #expect(ControlGate.refusal(actor: .human, controlMode: false) == nil)
    }

    @Test("Режим 2: проходят и человек, и агент, и лана")
    func everyoneConfirmedPassesWhenModeOn() {
        #expect(ControlGate.allows(actor: .human, controlMode: true))
        #expect(ControlGate.allows(actor: .agent, controlMode: true))
        #expect(ControlGate.allows(actor: .lana, controlMode: true))
    }

    @Test("Правка файла принимается в обоих режимах — источник записан честно")
    func fileActorAlwaysPasses() {
        #expect(ControlGate.allows(actor: .file, controlMode: false))
        #expect(ControlGate.allows(actor: .file, controlMode: true))
    }

    @Test("Неизвестный актор (URL-схема) не меняет ничего ни в каком режиме")
    func unknownActorNeverPasses() {
        #expect(ControlGate.allows(actor: .unknown, controlMode: false) == false)
        #expect(ControlGate.allows(actor: .unknown, controlMode: true) == false)
        #expect(ControlGate.refusal(actor: .unknown, controlMode: true) == .noPermission)
    }
}

@Suite("Закрытый список аргументов запроса")
struct IPCRequestStrictDecodingTests {
    @Test("Запрос с лишним ключом отвергается")
    func unknownKeyRejected() {
        let holes = [
            #"{"command":"page","page":2,"unlocked":true}"#,
            #"{"command":"rescan","actor":"человек"}"#,
            #"{"command":"show","controlMode":true}"#,
            // `reason` и `entry` теперь в закрытом списке (см. ниже), а вот
            // «снимок» своим именем никто не объявлял.
            #"{"command":"undo","snapshot":"любой"}"#,
        ]
        for json in holes {
            #expect(throws: IPCRequest.UnknownArgument.self) {
                try JSONDecoder().decode(IPCRequest.self, from: Data(json.utf8))
            }
        }
    }

    @Test("Разрешённые ключи разбираются как раньше")
    func allowedKeysDecode() throws {
        let request = try JSONDecoder().decode(
            IPCRequest.self, from: Data(#"{"command":"page","page":3}"#.utf8))
        #expect(request.command == .page)
        #expect(request.page == 3)
        #expect(request.token == nil)

        let withToken = try JSONDecoder().decode(
            IPCRequest.self, from: Data(#"{"command":"rescan","token":"абв"}"#.utf8))
        #expect(withToken.token == "абв")
    }

    @Test("Запрос без токена кодируется без лишних полей")
    func encodingStaysMinimal() throws {
        let data = try JSONEncoder().encode(IPCRequest(command: .show))
        let json = String(data: data, encoding: .utf8)!
        #expect(!json.contains("token"))
        #expect(!json.contains("page"))
        let back = try JSONDecoder().decode(IPCRequest.self, from: data)
        #expect(back.command == .show)
    }

    @Test("Битый JSON остаётся ошибкой разбора, а не отказом органа")
    func brokenJSONIsNotUnknownArgument() {
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(IPCRequest.self, from: Data("не json".utf8))
        }
    }
}

@Suite("Режим 2 живёт вне settings.json", .serialized)
struct ControlModeStorageTests {
    /// Свежий каталог под `control-mode`: боевой файл тесты не трогают.
    private func withTemporaryStore(_ body: (URL) throws -> Void) rethrows {
        let previous = ControlModeStore.fileURL
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("setka-mode-\(UUID().uuidString)", isDirectory: true)
        ControlModeStore.fileURL = directory.appendingPathComponent("control-mode")
        defer {
            ControlModeStore.fileURL = previous
            try? FileManager.default.removeItem(at: directory)
        }
        try body(ControlModeStore.fileURL)
    }

    @Test("Нет файла — режим выключен")
    func missingFileIsOff() {
        withTemporaryStore { _ in
            #expect(ControlModeStore.read() == false)
        }
    }

    @Test("Режим переживает перезапуск: записали — прочитали заново")
    func survivesRestart() {
        withTemporaryStore { _ in
            #expect(ControlModeStore.write(true))
            // Чтение с нуля — ровно то, что делает AppState при старте.
            #expect(ControlModeStore.read())
            #expect(ControlModeStore.write(false))
            #expect(ControlModeStore.read() == false)
        }
    }

    @Test("Файл режима пишется правами 0600, каталог — 0700")
    func permissionsAreTight() throws {
        try withTemporaryStore { url in
            #expect(ControlModeStore.write(true))
            let fm = FileManager.default
            let file = try #require(try fm.attributesOfItem(atPath: url.path)[.posixPermissions]
                                    as? NSNumber)
            #expect(file.intValue == 0o600)
            let directory = try #require(
                try fm.attributesOfItem(atPath: url.deletingLastPathComponent().path)[.posixPermissions]
                as? NSNumber)
            #expect(directory.intValue == 0o700)
        }
    }

    @Test("Мусор в файле режима читается как «выключено», а не как «включено»")
    func garbageIsOff() {
        withTemporaryStore { url in
            #expect(ControlModeStore.write(true))
            for garbage in ["true", "1", "yes", "", "   ", "включено сегодня"] {
                try? garbage.write(to: url, atomically: true, encoding: .utf8)
                #expect(ControlModeStore.read() == false, "«\(garbage)» не должно включать режим")
            }
        }
    }

    @Test("controlMode в settings.json режим не поднимает")
    func settingsCannotRaiseMode() throws {
        // Ровно воспроизведённая дыра: агент дописал ключ в приглашённый файл.
        let tampered = """
        {
          "background" : { "type" : "gradient" },
          "columns" : 8,
          "controlMode" : true,
          "edgeFlipDelay" : 1,
          "groupMiniGrid" : 3,
          "homePage" : 0,
          "iconSize" : 96,
          "reduceMotion" : false,
          "rows" : 5,
          "showMenuBarIcon" : false
        }
        """
        let data = Data(tampered.utf8)
        // Файл читается без ошибки и ничего не сбрасывает…
        let decoded = try JSONDecoder().decode(Settings.self, from: data)
        #expect(decoded.columns == 8)
        #expect(decoded.rows == 5)
        #expect(decoded.iconSize == 96)
        // …но источником правды о режиме он не является: правда — своё хранилище.
        withTemporaryStore { _ in
            #expect(ControlModeStore.read() == false)
        }
    }

    @Test("Ключ controlMode в файле замечен — предупреждение будет показано")
    func strayKeyIsNoticed() {
        let withKey = Data(#"{"columns":8,"controlMode":true}"#.utf8)
        let withoutKey = Data(#"{"columns":8}"#.utf8)
        #expect(Settings.mentionsControlMode(in: withKey))
        #expect(Settings.mentionsControlMode(in: withoutKey) == false)
        // Значение ключа роли не играет: сам факт присутствия — сигнал.
        #expect(Settings.mentionsControlMode(in: Data(#"{"controlMode":false}"#.utf8)))
        // Битый JSON предупреждением не считается — у него своя дорога (.bak).
        #expect(Settings.mentionsControlMode(in: Data("не json".utf8)) == false)
    }

    @Test("Settings ни при каком раскладе не пишет controlMode в файл")
    func encodedSettingsNeverCarryTheKey() throws {
        let data = try JSONEncoder().encode(Settings())
        let json = try #require(String(data: data, encoding: .utf8))
        #expect(!json.contains("controlMode"))
    }

    @Test("Старый settings.json без нового поля читается и ничего не сбрасывает")
    func legacySettingsStillLoad() throws {
        let legacy = """
        {
          "background" : { "type" : "gradient" },
          "columns" : 7,
          "edgeFlipDelay" : 1,
          "groupMiniGrid" : 3,
          "homePage" : 0,
          "iconSize" : 96,
          "reduceMotion" : false,
          "rows" : 5,
          "showMenuBarIcon" : false
        }
        """
        let decoded = try JSONDecoder().decode(Settings.self, from: Data(legacy.utf8))
        #expect(decoded.columns == 7)
        #expect(decoded.rows == 5)
        #expect(decoded.iconSize == 96)
    }

    @Test("Путь хранилища — отдельный файл рядом с токеном, а не settings.json")
    func pathIsSeparate() {
        #expect(SetkaPaths.controlModeFile.lastPathComponent == "control-mode")
        #expect(SetkaPaths.controlModeFile != SetkaPaths.settingsFile)
        #expect(SetkaPaths.controlModeFile.deletingLastPathComponent()
                == SetkaPaths.connectorTokenFile.deletingLastPathComponent())
    }
}
