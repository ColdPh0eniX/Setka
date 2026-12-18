import Foundation
import SetkaCore

// setka — управление Сеткой из терминала и скриптов.

let usage = """
setka — управление Сеткой из терминала.

Использование: setka <команда> [--reason "зачем"]

Команды:
  show              показать сетку
  hide              скрыть сетку
  toggle            показать/скрыть
  page <n>          открыть страницу n (с 1)
  rescan            пересканировать приложения
  reload-settings   перечитать settings.json
  reload-layout     перечитать layout.json (после внешнего редактирования)
  undo [id]         откатить последнюю изменяющую операцию
                    (id — идентификатор записи журнала, если она последняя)
  check-updates [--beta]  проверить релизы или бета-выпуски на GitHub без установки
  status            состояние (JSON)
  status --path <absolute.app>
                    загрузка и отбор карточки (selectedForShelf), имя, appID, familyID, stage и version
  validate-manifest <file.json>
                    проверить карточку вне DevApps без запуска и сокета
  help              эта справка

--reason "…" — объяснение (до 200 знаков). От руки не требуется; сторонним
процессам оно обязательно для изменяющих команд, иначе отказ «нужно».

Файлы: ~/Library/Application Support/Setka/{settings.json, layout.json,
journal.jsonl, snapshots/}
"""

func fail(_ message: String) -> Never {
    FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    exit(1)
}

var arguments = Array(CommandLine.arguments.dropFirst())
guard let first = arguments.first, first != "help", first != "--help", first != "-h" else {
    print(usage)
    exit(arguments.isEmpty ? 1 : 0)
}

if first == "check-updates" {
    let beta = arguments.count == 2 && arguments.last == "--beta"
    guard beta || arguments.count == 1 else { fail("Использование: setka check-updates [--beta]") }
    do {
        let latest: BetaRelease?
        do {
            latest = try await BetaRelease.fetchPublic(beta: beta)
        } catch BetaRelease.FeedError.notPublic where beta {
            latest = try BetaRelease.fetch()
        }
        if let latest {
            let channel = beta ? "Бета" : "Релиз"
            print("\(channel) · \(latest.tag) · \(latest.page.absoluteString)")
        } else {
            print(beta ? "В канале пока нет бета-сборок для этого Mac." : "Релизов для этого Mac пока нет.")
        }
        exit(0)
    } catch {
        fail(error.localizedDescription)
    }
}

// This branch is deliberately before IPC construction and launch fallback.
if first == "validate-manifest" {
    guard arguments.count == 2 else {
        fail("Нужен один файл: setka-cli validate-manifest /path/to/card.json")
    }
    struct ValidationReceipt: Encodable {
        let ok: Bool
        let manifest: DevAppManifest?
        let reason: DevAppRejectionReason?
    }
    let receipt: ValidationReceipt
    switch DevApps.validate(file: URL(fileURLWithPath: arguments[1])) {
    case .success(let manifest):
        receipt = ValidationReceipt(ok: true, manifest: manifest, reason: nil)
    case .failure(let reason):
        receipt = ValidationReceipt(ok: false, manifest: nil, reason: reason)
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    do {
        let bytes = try encoder.encode(receipt)
        FileHandle.standardOutput.write(bytes)
        FileHandle.standardOutput.write(Data([0x0a]))
    } catch {
        fail("Не удалось сформировать результат проверки")
    }
    exit(receipt.ok ? 0 : 1)
}

guard let command = IPCCommand(rawValue: first) else {
    fail("Неизвестная команда: \(first)\n\n\(usage)")
}

// Validate all addressed status arguments before constructing the client.
let statusPath: String?
if command == .status {
    do { statusPath = try StatusArguments.path(in: Array(arguments.dropFirst())) }
    catch { fail("Нужно: setka status [--path /absolute/path/App.app]; путь точный, без ./../ и ссылочных подстановок") }
} else {
    if arguments.contains("--path") { fail("--path поддерживает только status") }
    statusPath = nil
}

// --reason "текст" — необязательное объяснение; вырезаем его из аргументов,
// чтобы позиционные разбирались как раньше.
var reason: String?
if let flag = arguments.firstIndex(of: "--reason") {
    guard flag + 1 < arguments.count else {
        fail("После --reason нужен текст: setka undo --reason \"вернуть как было\"")
    }
    reason = arguments[flag + 1]
    arguments.removeSubrange(flag ... flag + 1)
}

var page: Int?
if command == .page {
    guard arguments.count > 1, let n = Int(arguments[1]), n >= 1 else {
        fail("Команде page нужен номер страницы: setka page 2")
    }
    page = n
}

// undo принимает необязательный идентификатор записи журнала.
var entry: String?
if command == .undo, arguments.count > 1 {
    entry = arguments[1]
}

let request = IPCRequest(command: command, page: page, reason: reason, entry: entry, path: statusPath)
let client = IPCClient()

func send() throws -> IPCResponse {
    try client.send(request)
}

/// Приложение не запущено: для show/toggle запускаем и ждём сокет.
func launchAppAndRetry() -> IPCResponse? {
    let open = Process()
    open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    open.arguments = ["-b", "ru.setka.app"]
    try? open.run()
    open.waitUntilExit()
    guard open.terminationStatus == 0 else { return nil }

    for _ in 0 ..< 30 { // до 3 секунд
        usleep(100_000)
        do {
            return try send()
        } catch IPCClient.ClientError.notRunning {
            continue
        } catch IPCClient.ClientError.timeout {
            fail("Ответ Сетки не получен вовремя. Операция могла начаться; проверь состояние и журнал перед повтором.")
        } catch {
            fail("Соединение завершилось без достоверного ответа. Операция могла начаться; проверь состояние и журнал перед повтором.")
        }
    }
    return nil
}

do {
    let response = try send()
    report(response)
} catch IPCClient.ClientError.timeout {
    fail("Ответ Сетки не получен вовремя. Операция могла начаться; проверь состояние и журнал перед повтором.")
} catch IPCClient.ClientError.notRunning {
    if command == .show || command == .toggle {
        if let response = launchAppAndRetry() {
            report(response)
        } else {
            fail("Не удалось запустить Сетку (open -b ru.setka.app)")
        }
    } else {
        fail("Сетка не запущена")
    }
} catch {
    fail("Соединение завершилось без достоверного ответа. Операция могла начаться; проверь состояние и журнал перед повтором.")
}

func report(_ response: IPCResponse) {
    if let statusPath, response.ok {
        guard let card = response.workshopCard, card.path == statusPath else {
            fail("Эта Сетка не вернула адресный статус карточки; принятие не подтверждено")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do { FileHandle.standardOutput.write(try encoder.encode(card)); FileHandle.standardOutput.write(Data([0x0a])) }
        catch { fail("Не удалось сформировать адресный статус") }
        exit(0)
    }
    if let status = response.status {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(status), let text = String(data: data, encoding: .utf8) {
            print(text)
        }
    } else if let refusal = response.refusal {
        print(refusal.rawValue)
    } else if let message = response.message {
        print(message)
    } else {
        print(response.ok ? "ok" : "ошибка")
    }
    exit(response.ok ? 0 : 1)
}
