import Testing
import Foundation
@testable import SetkaCore

/// Состояние для снимков: две страницы, чтобы отличать «до» от «после».
private func state(columns: Int = 7, pages: [String]...) -> SetkaState {
    let layout = Layout(pages: pages.map { Page(nodes: $0.map { GridNode.app(path: $0) }) })
    var settings = Settings()
    settings.columns = columns
    return SetkaState(layout: layout, settings: settings)
}

/// Свежий каталог снимков: боевое кольцо тесты не трогают.
private func withTemporarySnapshots(_ body: (URL) throws -> Void) rethrows {
    let previous = SnapshotStore.directory
    let directory = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("setka-snap-\(UUID().uuidString)", isDirectory: true)
    SnapshotStore.directory = directory
    defer {
        SnapshotStore.directory = previous
        try? FileManager.default.removeItem(at: directory)
    }
    try body(directory)
}

/// Свежая пара файлов журнала: боевой journal.jsonl тесты не трогают.
private func withTemporaryJournal(_ body: (URL) throws -> Void) rethrows {
    let previousFile = Journal.fileURL
    let previousArchive = Journal.archiveURL
    let directory = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("setka-journal-\(UUID().uuidString)", isDirectory: true)
    Journal.fileURL = directory.appendingPathComponent("journal.jsonl")
    Journal.archiveURL = directory.appendingPathComponent("journal.1.jsonl")
    defer {
        Journal.fileURL = previousFile
        Journal.archiveURL = previousArchive
        try? FileManager.default.removeItem(at: directory)
    }
    try body(Journal.fileURL)
}

/// Все проверки обратимости — в одном последовательном наборе.
/// Снимки и журнал настраиваются глобальными точками (`SnapshotStore.directory`,
/// `Journal.fileURL`): параллельный запуск наборов перемешал бы подмены между
/// собой, и падало бы не то, что сломано.
@Suite("Обратимость", .serialized)
struct ReversibilityTests {
    @Suite("Отпечаток состояния")
    struct StateHashTests {
        @Test("Одинаковые состояния дают одинаковый отпечаток, разные — разный")
        func hashDistinguishes() {
            let a = state(pages: ["/Applications/A.app"])
            let same = state(pages: ["/Applications/A.app"])
            let moved = state(pages: ["/Applications/B.app"])
            #expect(a.hash == same.hash)
            #expect(a.hash != moved.hash)
            // Настройки — тоже часть состояния.
            #expect(a.hash != state(columns: 8, pages: ["/Applications/A.app"]).hash)
            #expect(a.hash.count == 64)
        }
    }

    @Suite("Кольцевой буфер снимков", .serialized)
    struct SnapshotStoreTests {
        @Test("Снимок берётся и читается обратно тем же состоянием")
        func snapshotRoundtrip() throws {
            try withTemporarySnapshots { _ in
                let before = state(pages: ["/Applications/A.app", "/Applications/B.app"])
                let id = SnapshotStore.take(before)
                SetkaAudit.flush()
                let restored = try #require(SnapshotStore.read(id: id))
                #expect(restored.id == id)
                #expect(restored.state == before)
                #expect(restored.state.hash == before.hash)
            }
        }

        @Test("Кольцо: 25 снимков → на диске 20 последних, старые вытеснены")
        func ringEvictsOldest() {
            withTemporarySnapshots { _ in
                var ids: [String] = []
                var moment = Date(timeIntervalSince1970: 1_700_000_000)
                for index in 0 ..< 25 {
                    ids.append(SnapshotStore.take(state(pages: ["/Applications/\(index).app"]),
                                                  at: moment))
                    moment.addTimeInterval(1)
                }
                SetkaAudit.flush()
                #expect(SnapshotStore.identifiers().count == SnapshotStore.depth)
                // Пять первых вытеснены…
                for id in ids.prefix(5) {
                    #expect(SnapshotStore.read(id: id) == nil)
                }
                // …двадцать последних на месте.
                for id in ids.suffix(SnapshotStore.depth) {
                    #expect(SnapshotStore.read(id: id) != nil)
                }
            }
        }

        @Test("Каталог снимков 0700, файлы 0600")
        func permissionsAreTight() throws {
            try withTemporarySnapshots { directory in
                SnapshotStore.take(state(pages: ["/Applications/A.app"]))
                SetkaAudit.flush()
                let manager = FileManager.default
                let directoryMode = try #require(
                    try manager.attributesOfItem(atPath: directory.path)[.posixPermissions] as? NSNumber)
                #expect(directoryMode.intValue == 0o700)
                let name = try #require(SnapshotStore.fileNames().first)
                let fileMode = try #require(
                    try manager.attributesOfItem(atPath: directory.appendingPathComponent(name).path)[
                        .posixPermissions] as? NSNumber)
                #expect(fileMode.intValue == 0o600)
            }
        }
    }

    @Suite("Журнал", .serialized)
    struct JournalTests {
        private func entry(operation: SetkaOperation = .layout, actor: SetkaActor = .agent,
                           reason: String? = "переставил иконку ближе к краю",
                           snapshot: String? = "снимок-1", after: String? = "хеш-1",
                           result: JournalResult = .success) -> JournalEntry {
            JournalEntry(time: Date(), actor: actor, operation: operation,
                         reasonSelfReported: reason, risk: operation.risk,
                         snapshotBefore: snapshot, stateAfter: after, result: result)
        }

        @Test("Запись пишется строкой JSON и читается обратно")
        func appendAndRead() throws {
            try withTemporaryJournal { url in
                Journal.appendNow(entry())
                Journal.appendNow(entry(operation: .rescan, actor: .lana))
                let text = try String(contentsOf: url, encoding: .utf8)
                #expect(text.split(separator: "\n").count == 2)
                let entries = Journal.tail()
                #expect(entries.count == 2)
                #expect(entries[0].operation == .layout)
                #expect(entries[1].operation == .rescan)
                #expect(entries[1].actor == .lana)
            }
        }

        @Test("Объяснение помечено как самоотчёт: ключ reason_self_reported")
        func reasonIsMarkedAsSelfReported() throws {
            try withTemporaryJournal { url in
                Journal.appendNow(entry(reason: "хочу как лучше"))
                let text = try String(contentsOf: url, encoding: .utf8)
                #expect(text.contains("reason_self_reported"))
                // Просто «reason» без пометки в файле не встречается — читающий
                // не должен принять объяснение модели за факт.
                #expect(!text.contains("\"reason\""))
            }
        }

        @Test("Отказ — тоже факт: он попадает в журнал")
        func refusalIsRecorded() {
            withTemporaryJournal { _ in
                Journal.appendNow(entry(actor: .agent, reason: nil, snapshot: nil, after: nil,
                                        result: .refused(.required)))
                let entries = Journal.tail()
                #expect(entries.count == 1)
                #expect(entries[0].result == .refused(.required))
                #expect(entries[0].result.word == "нужно")
                // Отказ ничего не изменил — откатывать нечего.
                #expect(entries[0].isUndoable == false)
            }
        }

        @Test("Токен в журнал не попадает ни целиком, ни частями")
        func tokenNeverReachesTheJournal() throws {
            try withTemporaryJournal { url in
                let token = ConnectorToken.generate()
                // Запрос с токеном разбирается — токен есть в протоколе…
                let json = #"{"command":"rescan","token":"\#(token)","reason":"свежий скан"}"#
                let request = try JSONDecoder().decode(IPCRequest.self, from: Data(json.utf8))
                #expect(request.token == token)
                // …а вот положить его в журнал некуда: поля для него нет в типе.
                Journal.record(operation: .rescan, actor: .lana,
                               reason: request.reason, snapshotBefore: "снимок-1",
                               stateAfter: state(pages: ["/Applications/A.app"]),
                               result: .success)
                SetkaAudit.flush()
                let text = try String(contentsOf: url, encoding: .utf8)
                #expect(!text.contains(token))
                #expect(!text.contains("token"))
                // И даже кусок токена в журнале не встречается.
                #expect(!text.contains(String(token.prefix(8))))
                #expect(text.contains("свежий скан"))
            }
        }

        @Test("Ротация по размеру: журнал уезжает в единственный архив")
        func rotationKeepsOneArchive() throws {
            try withTemporaryJournal { url in
                // Подкладываем «журнал», уже переросший предел.
                SetkaAudit.ensureDirectory(url.deletingLastPathComponent())
                let fat = Data(repeating: 0x41, count: Journal.rotationLimit + 1)
                try fat.write(to: url)
                Journal.appendNow(entry())

                let manager = FileManager.default
                #expect(manager.fileExists(atPath: Journal.archiveURL.path))
                let archiveSize = try #require(
                    manager.attributesOfItem(atPath: Journal.archiveURL.path)[.size] as? NSNumber)
                #expect(archiveSize.intValue > Journal.rotationLimit)
                // Новый журнал начат с нуля и содержит ровно одну свежую запись.
                #expect(Journal.tail().count == 1)

                // Вторая ротация затирает первый архив, а не плодит второй.
                try fat.write(to: url)
                Journal.appendNow(entry(operation: .undo))
                let names = try manager.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
                #expect(names.filter { $0.hasPrefix("journal") }.count == 2)
            }
        }

        @Test("Чужая строка в журнале в квитанцию не попадает")
        func foreignLineIsSkipped() throws {
            try withTemporaryJournal { url in
                Journal.appendNow(entry())
                // Кто-то дописал свою строку с «операцией», которой у нас нет.
                let handle = try FileHandle(forWritingTo: url)
                _ = try handle.seekToEnd()
                try handle.write(contentsOf: Data(
                    #"{"operation":"выдать_права","actor":"человек"}"# .utf8 + [0x0A]))
                try handle.close()
                let entries = Journal.tail()
                // Разбирается только наша строка: квитанцию человеку приложение
                // собирает из своих полей, а не из того, что нашлось в файле.
                #expect(entries.count == 1)
                #expect(entries[0].operation == .layout)
            }
        }
    }

    @Suite("Гейт объяснения")
    struct ReasonGateTests {
        @Test("Изменяющая от агента без объяснения — отказ нужно")
        func agentWithoutReasonIsRefused() {
            #expect(ReasonGate.refusal(actor: .agent, reason: nil) == .required)
            #expect(ReasonGate.refusal(actor: .agent, reason: "") == .required)
            #expect(ReasonGate.refusal(actor: .agent, reason: "   \n ") == .required)
            #expect(ReasonGate.refusal(actor: .lana, reason: nil) == .required)
        }

        @Test("С объяснением агент проходит")
        func agentWithReasonPasses() {
            #expect(ReasonGate.refusal(actor: .agent, reason: "убираю дубли со второй страницы") == nil)
        }

        @Test("От руки Антона объяснение не требуется")
        func humanNeedsNoReason() {
            #expect(ReasonGate.isRequired(for: .human) == false)
            #expect(ReasonGate.refusal(actor: .human, reason: nil) == nil)
            // Файловый канал объяснения принести не может — и не обязан.
            #expect(ReasonGate.refusal(actor: .file, reason: nil) == nil)
        }

        @Test("Объяснение длиннее 200 знаков — отказ предел")
        func tooLongReasonIsRefused() {
            let long = String(repeating: "я", count: ReasonGate.maxLength + 1)
            #expect(ReasonGate.refusal(actor: .agent, reason: long) == .limit)
            #expect(ReasonGate.refusal(actor: .human, reason: long) == .limit)
            #expect(ReasonGate.refusal(actor: .agent,
                                       reason: String(repeating: "я", count: 200)) == nil)
        }

        @Test("В журнал объяснение уходит без управляющих символов и не длиннее предела")
        func sanitizedReason() {
            #expect(ReasonGate.sanitized("две\nстроки") == "двестроки")
            #expect(ReasonGate.sanitized("  \t ") == nil)
            #expect(ReasonGate.sanitized(nil) == nil)
            #expect(ReasonGate.sanitized(String(repeating: "я", count: 500))?.count
                    == ReasonGate.maxLength)
        }

        @Test("Поле reason есть в закрытом списке аргументов запроса")
        func reasonIsAnAllowedKey() throws {
            let request = try JSONDecoder().decode(
                IPCRequest.self,
                from: Data(#"{"command":"undo","reason":"вернуть как было","entry":"E-1"}"#.utf8))
            #expect(request.command == .undo)
            #expect(request.reason == "вернуть как было")
            #expect(request.entry == "E-1")
        }
    }

    @Suite("Откат: защита от отката чужой работы")
    struct UndoPlanTests {
        private func entry(id: String, after: String, snapshot: String? = "снимок",
                           result: JournalResult = .success,
                           operation: SetkaOperation = .layout) -> JournalEntry {
            JournalEntry(id: id, time: Date(), actor: .lana, operation: operation,
                         reasonSelfReported: "порядок", risk: operation.risk,
                         snapshotBefore: snapshot, stateAfter: after, result: result)
        }

        @Test("Состояние не менялось — откатываем последнюю запись")
        func restoresLastEntry() {
            let entries = [entry(id: "1", after: "хеш-A"), entry(id: "2", after: "хеш-Б")]
            #expect(UndoPlan.decide(entries: entries, currentStateHash: "хеш-Б")
                    == .restore(entries[1]))
        }

        @Test("Антон переставил иконки после ИИ — откат отказывает кодом срок")
        func staleSnapshotIsRefused() {
            let entries = [entry(id: "1", after: "хеш-Б")]
            // Текущее состояние уже другое: снимок вернул бы не только действие ИИ,
            // но и стёр бы работу Антона поверх него.
            #expect(UndoPlan.decide(entries: entries, currentStateHash: "хеш-рука-Антона")
                    == .refuse(.expired))
        }

        @Test("Откатывать нечего — тоже срок")
        func nothingToUndo() {
            #expect(UndoPlan.decide(entries: [], currentStateHash: "хеш") == .refuse(.expired))
            // Отказы и операции без снимка откатывать нечем.
            let refusals = [entry(id: "1", after: "хеш", snapshot: nil,
                                  result: .refused(.noPermission))]
            #expect(UndoPlan.decide(entries: refusals, currentStateHash: "хеш")
                    == .refuse(.expired))
        }

        @Test("Названная запись откатывается, только если она последняя")
        func onlyLastEntryMayBeNamed() {
            let entries = [entry(id: "1", after: "хеш-A"), entry(id: "2", after: "хеш-Б")]
            #expect(UndoPlan.decide(entries: entries, currentStateHash: "хеш-Б",
                                    requestedEntryID: "2") == .restore(entries[1]))
            #expect(UndoPlan.decide(entries: entries, currentStateHash: "хеш-Б",
                                    requestedEntryID: "1") == .refuse(.expired))
            #expect(UndoPlan.decide(entries: entries, currentStateHash: "хеш-Б",
                                    requestedEntryID: "нет такой") == .refuse(.expired))
        }

        @Test("Откат восстанавливает ровно то состояние, что было до операции")
        func snapshotRestoresPreviousState() throws {
            try withTemporarySnapshots { _ in
                let before = state(pages: ["/Applications/A.app", "/Applications/B.app"])
                let after = state(pages: ["/Applications/B.app", "/Applications/A.app"])
                #expect(before.hash != after.hash)

                let snapshotID = SnapshotStore.take(before)
                SetkaAudit.flush()
                let entries = [entry(id: "1", after: after.hash, snapshot: snapshotID)]

                guard case .restore(let target) = UndoPlan.decide(entries: entries,
                                                                  currentStateHash: after.hash) else {
                    Issue.record("Откат должен был разрешиться")
                    return
                }
                let restoredID = try #require(target.snapshotBefore)
                let snapshot = try #require(SnapshotStore.read(id: restoredID))
                #expect(snapshot.state == before)
            }
        }
    }

    @Suite("Класс риска и особый случай перестройки")
    struct RiskClassTests {
        @Test("Перестройка остаётся необратимой и только для человека")
        func rebuildStaysIrreversible() {
            for operation in [SetkaOperation.rebuildAlphabetical, .rebuildByCategories] {
                #expect(operation.risk == .irreversible)
                #expect(operation.humanOnly)
            }
        }

        @Test("Со снимком и откатом прочие операции стали обратимыми")
        func othersAreReversible() {
            for operation in [SetkaOperation.layout, .settings, .rescan,
                              .reloadLayout, .reloadSettings, .undo] {
                #expect(operation.risk == .reversible)
                #expect(operation.humanOnly == false)
            }
        }

        @Test("Слова классов риска — по словарю протокола")
        func riskRawValues() {
            #expect(RiskClass.observe.rawValue == "набл")
            #expect(RiskClass.reversible.rawValue == "обр")
            #expect(RiskClass.irreversible.rawValue == "необр")
        }

        @Test("Команда undo объявлена в протоколе")
        func undoCommandExists() throws {
            #expect(IPCCommand(rawValue: "undo") == .undo)
            let request = try JSONDecoder().decode(IPCRequest.self,
                                                   from: Data(#"{"command":"undo"}"#.utf8))
            #expect(request.command == .undo)
            #expect(request.entry == nil)
        }
    }
}
