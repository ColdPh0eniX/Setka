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
  tour              прочитать подсказки из обучения без запуска Сетки
  about             прочитать сведения о Сетке и мастерской без запуска Сетки
  agent-prompt      инструкция для агента без запуска Сетки
  storage help      папки и перенос профиля без запуска Сетки
  storage status    активная папка, папка проектов и доступ агента (JSON)
  storage open      с --reason запросить панель хранения в видимой Сетке
  storage export    с --reason создать переносимый JSON в Transfers
  storage preview   с --name проверить JSON из Transfers без импорта
  theme help        параметры темы с примерами форматов без запуска Сетки
  theme status      сохранённая тема, заводские палитры и доступ агента (JSON)
  theme preview     рассчитать цвета и тени без записи (JSON)
  theme apply|reset с --reason сохранить или сбросить тему (JSON)
  workshop status   состояние полки, число выбранных карточек и доступ агента (JSON)
  workshop on|off [--dry-run] --reason "зачем"
                    показать или скрыть полку. С --dry-run только проверить
                    доступ и предполагаемое изменение. Сетка должна быть запущена,
                    в настройках включён режим «Лана за пультом»
  status            состояние (JSON)
  status --path /path/to/App.app
  status --path "$HOME/Developer/Setka/Project/index.html"
                    загрузка и отбор карточки (selectedForShelf), имя, appID, familyID, stage и version
  validate-manifest <file.json>
                    проверить карточку вне DevApps без запуска и сокета
  help              эта справка

--reason "…" обязательно для workshop on и off, включая --dry-run,
и изменяющих команд сторонних процессов. Укажи причину до 200 знаков.
Если ответ потерялся, перед повтором проверь workshop status и журнал.

По умолчанию файлы хранятся в ~/Library/Application Support/Setka/.
Папку settings.json и layout.json показывает storage status. Журнал и снимки
остаются в стандартной папке.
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

// Local text only. Reject extra arguments before processing shared IPC flags.
let localText: String? = switch first {
case "tour": SetkaIntroduction.tourText
case "about": SetkaIntroduction.aboutText
case "agent-prompt": WorkshopGuide.agentPrompt
default: nil
}
if let localText {
    guard arguments.count == 1 else { fail("Использование: setka \(first)") }
    print(localText)
    exit(0)
}

if arguments == ["storage", "help"] || arguments == ["storage", "--help"] {
    print(StorageArguments.usage)
    exit(0)
}

if arguments == ["theme", "help"] || arguments == ["theme", "--help"] {
    print(ThemeArguments.usage)
    exit(0)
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

// Parse the full operation before consuming any shared flags. A malformed
// preview must never be treated as an ordinary write.
let operationRequest: IPCRequest?
if command == .storage {
    do { operationRequest = try StorageArguments.request(Array(arguments.dropFirst())) }
    catch { fail("Проверь параметры хранения.\n" + StorageArguments.usage) }
} else if command == .theme {
    do { operationRequest = try ThemeArguments.request(Array(arguments.dropFirst())) }
    catch { fail("Проверь параметры темы.\n" + ThemeArguments.usage) }
} else if command == .workshop {
    do { operationRequest = try WorkshopArguments.request(Array(arguments.dropFirst())) }
    catch { fail("Нужно: setka workshop status или setka workshop on|off [--dry-run] --reason \"зачем\" (1–200 знаков)") }
} else {
    operationRequest = nil
}

// Validate all addressed status arguments before constructing the client.
let statusPath: String?
if command == .status {
    do { statusPath = try StatusArguments.path(in: Array(arguments.dropFirst())) }
    catch { fail("Нужно: setka status [--path /path/to/App.app] или setka status --path \"$HOME/Developer/Setka/Project/index.html\". Нужен точный путь без ./../ и ссылочных подстановок") }
} else {
    if arguments.contains("--path") { fail("--path поддерживает только status") }
    statusPath = nil
}

// --reason "текст" — необязательное объяснение; вырезаем его из аргументов,
// чтобы позиционные разбирались как раньше.
var reason: String?
if operationRequest == nil, let flag = arguments.firstIndex(of: "--reason") {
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

let request = operationRequest ?? IPCRequest(command: command, page: page, reason: reason,
                                            entry: entry, path: statusPath)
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
    if let operation = request.storage {
        guard let receipt = response.storage, receipt.action == operation.action,
              receipt.ok == response.ok, receipt.refusal == response.refusal,
              receipt.ok == (receipt.refusal == nil) else {
            fail(response.refusal?.rawValue ?? "Сетка не подтвердила действие. Проверь storage status и папку Transfers.")
        }
        if receipt.ok && operation.action == .export {
            guard let path = receipt.exportedPath,
                  path.hasPrefix(receipt.storageHome + "/Transfers/"),
                  IPCStorageRequest.validName(String(path.dropFirst((receipt.storageHome + "/Transfers/").count)))
            else { fail("Не удалось подтвердить путь экспорта. Проверь папку Transfers.") }
        }
        if receipt.ok && operation.action == .preview {
            guard let matched = receipt.matched, matched >= 0,
                  let missing = receipt.missing, missing >= 0,
                  let added = receipt.added, added >= 0 else {
                fail("Сетка не подтвердила результат сверки.")
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do {
            FileHandle.standardOutput.write(try encoder.encode(receipt))
            FileHandle.standardOutput.write(Data([0x0a]))
        } catch {
            fail("Не удалось вывести результат. Проверь storage status и папку Transfers перед повтором.")
        }
        exit(receipt.ok ? 0 : 1)
    }
    if let operation = request.theme {
        guard let receipt = response.theme, receipt.action == operation.action,
              receipt.ok == response.ok, receipt.refusal == response.refusal else {
            fail(response.refusal?.rawValue ?? "Сетка не подтвердила тему. Проверь theme status перед повтором.")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            FileHandle.standardOutput.write(try encoder.encode(receipt))
            FileHandle.standardOutput.write(Data([0x0a]))
        } catch {
            fail("Не удалось вывести результат. Проверь theme status перед повтором.")
        }
        exit(receipt.ok ? 0 : 1)
    }
    if let action = request.workshop {
        guard let receipt = response.workshop, receipt.action == action, receipt.ok == response.ok else {
            fail(response.refusal?.rawValue ?? "Сетка не подтвердила состояние полки. Проверь workshop status и журнал перед повтором.")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            FileHandle.standardOutput.write(try encoder.encode(receipt))
            FileHandle.standardOutput.write(Data([0x0a]))
        } catch {
            fail("Не удалось вывести состояние полки. Проверь workshop status и журнал перед повтором.")
        }
        exit(receipt.ok ? 0 : 1)
    }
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
