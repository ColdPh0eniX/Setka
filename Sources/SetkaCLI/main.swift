import Foundation
import SetkaCore

// setka — управление Сеткой из терминала и скриптов.

// Local help must also work when Setka is closed. No access to its profile is needed.
let outputLanguage = ProcessInfo.processInfo.environment["SETKA_LANGUAGE"].flatMap(InterfaceLanguage.init(rawValue:))
L10n.activate(outputLanguage ?? .system)

let usage = L10n.text("""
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
  language help     выбор языка интерфейса без запуска Сетки
  language status   выбранный и фактический язык, доступ агента (JSON)
  language set system|ru|en --reason "зачем" [--dry-run]
                    проверить или сохранить язык в запущенной Сетке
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

--reason "…" обязательно для language set, workshop on и off,
включая --dry-run, и для изменяющих команд сторонних процессов.
Укажи причину до 200 знаков.
Если ответ потерялся, перед повтором проверь статус нужной команды и журнал.

По умолчанию файлы хранятся в ~/Library/Application Support/Setka/.
Папку settings.json и layout.json показывает storage status. Журнал и снимки
остаются в стандартной папке.
""", """
Control Setka from the command line

Usage: setka <command> [--reason "why"]

  show              show Setka
  hide              hide Setka
  toggle            show or hide Setka
  page <n>          open a page (starting at 1)
  rescan            look for installed apps
  reload-settings   reload settings.json
  reload-layout     reload layout.json after external changes
  undo [id]         undo the last change, optionally matching its journal ID
  check-updates [--beta]  check GitHub for releases or betas without installing
  tour              show the getting started guide without launching Setka
  about             show app and workshop details without launching Setka
  agent-prompt      print instructions for an agent without launching Setka
  storage help      explain storage and transfers without launching Setka
  storage status    current folders and agent access (JSON)
  storage open      open Data Storage in a visible Setka window (needs --reason)
  storage export    save portable JSON in Transfers (needs --reason)
  storage preview   check a file in Transfers using --name without importing
  language help     explain interface language settings without launching Setka
  language status   saved and current languages and agent access (JSON)
  language set system|ru|en --reason "why" [--dry-run]
                    preview or save the language in a running copy of Setka
  theme help        explain theme options without launching Setka
  theme status      saved theme, built-in palettes and agent access (JSON)
  theme preview     preview colors and shadows without saving (JSON)
  theme apply|reset save or reset the theme with --reason (JSON)
  workshop status   shelf visibility, selected card count and agent access (JSON)
  workshop on|off [--dry-run] --reason "why"
                    show or hide the shelf. Add --dry-run to check permission
                    and preview the change. Setka must be running with
                    “Lana in Control” enabled in Settings.
  status            current state (JSON)
  status --path /path/to/App.app
  status --path "$HOME/Developer/Setka/Project/index.html"
                    card details including selectedForShelf, name, appID,
                    familyID, stage and version
  validate-manifest <file.json>
                    check a card outside DevApps without using the local
                    socket or launching Setka
  help              show this help

Use --reason "…" for language set, workshop on and off, including --dry-run,
and changes requested by third-party processes. Use up to 200 characters.
If a reply is lost, check the relevant status and journal before retrying.

Files are stored in ~/Library/Application Support/Setka/ by default.
Run storage status to find settings.json and layout.json. The journal and
snapshots stay in the default folder.
""")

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
    guard arguments.count == 1 else { fail(L10n.text("Использование: setka \(first)", "Usage: setka \(first)")) }
    print(localText)
    exit(0)
}

if arguments == ["language", "help"] || arguments == ["language", "--help"] {
    print(LanguageArguments.usage)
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
    guard beta || arguments.count == 1 else {
        fail(L10n.text(
            "Использование: setka check-updates [--beta]",
            "Usage: setka check-updates [--beta]"))
    }
    do {
        let latest: BetaRelease?
        do {
            latest = try await BetaRelease.fetchPublic(beta: beta)
        } catch BetaRelease.FeedError.notPublic where beta {
            latest = try BetaRelease.fetch()
        }
        if let latest {
            let channel = beta ? L10n.text("Бета", "Beta") : L10n.text("Релиз", "Release")
            print("\(channel) · \(latest.tag) · \(latest.page.absoluteString)")
        } else {
            print(beta
                ? L10n.text("В канале пока нет бета-сборок для этого Mac.", "No beta builds are available for this Mac yet.")
                : L10n.text("Релизов для этого Mac пока нет.", "No stable releases are available for this Mac yet."))
        }
        exit(0)
    } catch {
        fail(error.localizedDescription)
    }
}

// This branch is deliberately before IPC construction and launch fallback.
if first == "validate-manifest" {
    guard arguments.count == 2 else {
        fail(L10n.text(
            "Нужен один файл: setka-cli validate-manifest /path/to/card.json",
            "Specify one file: setka-cli validate-manifest /path/to/card.json"))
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
        fail(L10n.text("Не удалось сформировать результат проверки", "Could not encode the validation result"))
    }
    exit(receipt.ok ? 0 : 1)
}

guard let command = IPCCommand(rawValue: first) else {
    fail(L10n.text("Неизвестная команда: \(first)\n\n\(usage)", "Unknown command: \(first)\n\n\(usage)"))
}

// Parse the full operation before consuming any shared flags. A malformed
// preview must never be treated as an ordinary write.
let operationRequest: IPCRequest?
if command == .language {
    do { operationRequest = try LanguageArguments.request(Array(arguments.dropFirst())) }
    catch { fail(L10n.text("Проверь параметры языка.\n", "Check the language options.\n") + LanguageArguments.usage) }
} else if command == .storage {
    do { operationRequest = try StorageArguments.request(Array(arguments.dropFirst())) }
    catch { fail(L10n.text("Проверь параметры хранения.\n", "Check the storage options.\n") + StorageArguments.usage) }
} else if command == .theme {
    do { operationRequest = try ThemeArguments.request(Array(arguments.dropFirst())) }
    catch { fail(L10n.text("Проверь параметры темы.\n", "Check the theme options.\n") + ThemeArguments.usage) }
} else if command == .workshop {
    do { operationRequest = try WorkshopArguments.request(Array(arguments.dropFirst())) }
    catch {
        fail(L10n.text(
            "Нужно: setka workshop status или setka workshop on|off [--dry-run] --reason \"зачем\" (1–200 знаков)",
            "Usage: setka workshop status or setka workshop on|off [--dry-run] --reason \"why\" (1–200 characters)"))
    }
} else {
    operationRequest = nil
}

// Validate all addressed status arguments before constructing the client.
let statusPath: String?
if command == .status {
    do { statusPath = try StatusArguments.path(in: Array(arguments.dropFirst())) }
    catch {
        fail(L10n.text(
            "Нужно: setka status [--path /path/to/App.app] или setka status --path \"$HOME/Developer/Setka/Project/index.html\". Нужен точный путь без ./../ и ссылочных подстановок",
            "Usage: setka status [--path /path/to/App.app] or setka status --path \"$HOME/Developer/Setka/Project/index.html\". Specify the exact path without ./../ or symbolic links."))
    }
} else {
    if arguments.contains("--path") {
        fail(L10n.text(
            "--path поддерживает только status",
            "Only status accepts --path"))
    }
    statusPath = nil
}

// --reason "текст" — необязательное объяснение; вырезаем его из аргументов,
// чтобы позиционные разбирались как раньше.
var reason: String?
if operationRequest == nil, let flag = arguments.firstIndex(of: "--reason") {
    guard flag + 1 < arguments.count else {
        fail(L10n.text(
            "После --reason нужен текст: setka undo --reason \"вернуть как было\"",
            "Provide an explanation: setka undo --reason \"restore the previous state\""))
    }
    reason = arguments[flag + 1]
    arguments.removeSubrange(flag ... flag + 1)
}

var page: Int?
if command == .page {
    guard arguments.count > 1, let n = Int(arguments[1]), n >= 1 else {
        fail(L10n.text("Команде page нужен номер страницы: setka page 2", "Specify the page number: setka page 2"))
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
            fail(L10n.text(
                "Ответ Сетки не получен вовремя. Операция могла начаться; проверь состояние и журнал перед повтором.",
                "Setka timed out. The operation may have started. Check the status and journal before retrying."))
        } catch {
            fail(L10n.text(
                "Соединение завершилось без достоверного ответа. Операция могла начаться; проверь состояние и журнал перед повтором.",
                "The connection ended without confirmation. The operation may have started. Check the status and journal before retrying."))
        }
    }
    return nil
}

do {
    let response = try send()
    report(response)
} catch IPCClient.ClientError.timeout {
    fail(L10n.text(
        "Ответ Сетки не получен вовремя. Операция могла начаться; проверь состояние и журнал перед повтором.",
        "Setka timed out. The operation may have started. Check the status and journal before retrying."))
} catch IPCClient.ClientError.notRunning {
    if command == .show || command == .toggle {
        if let response = launchAppAndRetry() {
            report(response)
        } else {
            fail(L10n.text(
                "Не удалось запустить Сетку (open -b ru.setka.app)",
                "Could not launch Setka (open -b ru.setka.app)"))
        }
    } else {
        fail(L10n.text("Сетка не запущена", "Setka is not running"))
    }
} catch {
    fail(L10n.text(
        "Соединение завершилось без достоверного ответа. Операция могла начаться; проверь состояние и журнал перед повтором.",
        "The connection ended without confirmation. The operation may have started. Check the status and journal before retrying."))
}

func report(_ response: IPCResponse) {
    if let operation = request.language {
        guard let receipt = response.language, receipt.action == operation.action,
              receipt.ok == (response.refusal == nil),
              receipt.language == .system || receipt.language == receipt.resolved,
              receipt.target == operation.target, receipt.ok == response.ok,
              receipt.dryRun == (operation.action == .preview), receipt.resolved != .system,
              receipt.action == .set || !receipt.changed,
              receipt.action == .status || receipt.refusal == response.refusal,
              !receipt.ok || receipt.action == .status || receipt.canChange,
              !receipt.ok || receipt.action != .set || receipt.language == operation.target else {
            fail(response.refusal?.rawValue ?? L10n.text(
                "Сетка не подтвердила язык. Проверь language status перед повтором.",
                "Setka did not confirm the language. Check language status before retrying."))
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            FileHandle.standardOutput.write(try encoder.encode(receipt))
            FileHandle.standardOutput.write(Data([0x0a]))
        } catch {
            fail(L10n.text("Не удалось вывести результат. Проверь language status.",
                           "Could not print the result. Check language status."))
        }
        exit(receipt.ok ? 0 : 1)
    }
    if let operation = request.storage {
        guard let receipt = response.storage, receipt.action == operation.action,
              receipt.ok == response.ok, receipt.refusal == response.refusal,
              receipt.ok == (receipt.refusal == nil) else {
            fail(response.refusal?.rawValue ?? L10n.text(
                "Сетка не подтвердила действие. Проверь storage status и папку Transfers.",
                "Setka did not confirm the action. Check storage status and the Transfers folder."))
        }
        if receipt.ok && operation.action == .export {
            guard let path = receipt.exportedPath,
                  path.hasPrefix(receipt.storageHome + "/Transfers/"),
                  IPCStorageRequest.validName(String(path.dropFirst((receipt.storageHome + "/Transfers/").count)))
            else {
                fail(L10n.text(
                    "Не удалось подтвердить путь экспорта. Проверь папку Transfers.",
                    "Could not confirm the export path. Check the Transfers folder."))
            }
        }
        if receipt.ok && operation.action == .preview {
            guard let matched = receipt.matched, matched >= 0,
                  let missing = receipt.missing, missing >= 0,
                  let added = receipt.added, added >= 0 else {
                fail(L10n.text("Сетка не подтвердила результат сверки.", "Setka did not confirm the comparison."))
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do {
            FileHandle.standardOutput.write(try encoder.encode(receipt))
            FileHandle.standardOutput.write(Data([0x0a]))
        } catch {
            fail(L10n.text(
                "Не удалось вывести результат. Проверь storage status и папку Transfers перед повтором.",
                "Could not print the result. Check storage status and the Transfers folder before retrying."))
        }
        exit(receipt.ok ? 0 : 1)
    }
    if let operation = request.theme {
        guard let receipt = response.theme, receipt.action == operation.action,
              receipt.ok == response.ok, receipt.refusal == response.refusal else {
            fail(response.refusal?.rawValue ?? L10n.text(
                "Сетка не подтвердила тему. Проверь theme status перед повтором.",
                "Setka did not confirm the theme. Check theme status before retrying."))
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            FileHandle.standardOutput.write(try encoder.encode(receipt))
            FileHandle.standardOutput.write(Data([0x0a]))
        } catch {
            fail(L10n.text(
                "Не удалось вывести результат. Проверь theme status перед повтором.",
                "Could not print the result. Check theme status before retrying."))
        }
        exit(receipt.ok ? 0 : 1)
    }
    if let action = request.workshop {
        guard let receipt = response.workshop, receipt.action == action, receipt.ok == response.ok else {
            fail(response.refusal?.rawValue ?? L10n.text(
                "Сетка не подтвердила состояние полки. Проверь workshop status и журнал перед повтором.",
                "Setka did not confirm the shelf status. Check workshop status and the journal before retrying."))
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            FileHandle.standardOutput.write(try encoder.encode(receipt))
            FileHandle.standardOutput.write(Data([0x0a]))
        } catch {
            fail(L10n.text(
                "Не удалось вывести состояние полки. Проверь workshop status и журнал перед повтором.",
                "Could not print the shelf status. Check workshop status and the journal before retrying."))
        }
        exit(receipt.ok ? 0 : 1)
    }
    if let statusPath, response.ok {
        guard let card = response.workshopCard, card.path == statusPath else {
            fail(L10n.text(
                "Эта Сетка не вернула адресный статус карточки; принятие не подтверждено",
                "Setka did not return the requested card status. Loading was not confirmed."))
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do { FileHandle.standardOutput.write(try encoder.encode(card)); FileHandle.standardOutput.write(Data([0x0a])) }
        catch { fail(L10n.text("Не удалось сформировать адресный статус", "Could not encode the card status")) }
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
        print(response.ok ? "ok" : L10n.text("ошибка", "error"))
    }
    exit(response.ok ? 0 : 1)
}
