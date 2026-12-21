import Foundation
import Testing
@testable import SetkaCore

@Suite("Language command and local protocol")
struct LanguageCommandTests {
    @Test func roundTripExplicitActions() throws {
        let cases: [([String], IPCLanguageRequest)] = [
            (["status"], .status),
            (["set", "system", "--reason", " Test "], .set(.system)),
            (["set", "en", "--reason", " Test "], .set(.en)),
            (["set", "ru", "--dry-run", "--reason", " Test "], .preview(.ru)),
            (["set", "en", "--reason", " Test ", "--dry-run"], .preview(.en))
        ]
        for (arguments, expected) in cases {
            let request = try LanguageArguments.request(arguments)
            let data = try JSONEncoder().encode(request)
            let decoded = try JSONDecoder().decode(IPCRequest.self, from: data)
            #expect(decoded.command == .language)
            #expect(decoded.language == expected)
            #expect(decoded.reason == (expected == .status ? nil : "Test"))
        }
    }

    @Test func invalidInputsRejectedBeforeIPC() {
        let rejected: [[String]] = [
            [], ["status", "ru"], ["status", "--reason", "Inspect"], ["status", "--dry-run"],
            ["set", "en"], ["set", "unknown", "--reason", "Test"], ["set", "ru", "--dry-run"],
            ["set", "system", "--reason", "\t"], ["set", "system", "--reason", "\u{0}"],
            ["set", "ru", "--reason", String(repeating: "a", count: 201)],
            ["set", "ru", "--reason", "--dry-run"], ["set", "ru", "--reason", " --force"],
            ["set", "en", "--dry-run", "--reason", "Test", "--dry-run"],
            ["set", "en", "--reason", "Test", "--reason", "Test"],
            ["set", "ru", "--reason", "Test", "--extra"]
        ]
        for args in rejected {
            #expect(throws: IPCRequest.UnknownArgument.self) { try LanguageArguments.request(args) }
        }
    }

    @Test func onlyLanguageCommandCanCarryALanguageAndPreviewIsDistinct() {
        let rejected = [
            #"{"command":"language"}"#,
            #"{"command":"language","language":{"action":"set"}}"#,
            #"{"command":"language","language":{"action":"set","target":"it"}}"#,
            #"{"command":"language","language":{"action":"preview","target":null}}"#,
            #"{"command":"language","language":{"action":"status","target":"ru"}}"#,
            #"{"command":"language","language":{"action":"status"},"reason":null}"#,
            #"{"command":"language","language":{"action":"status"},"page":1}"#,
            #"{"command":"language","language":{"action":"set","target":"en","dryRun":true}}"#,
            #"{"command":"language","language":{"action":"set","target":"en"},"workshop":"on"}"#,
            #"{"command":"language","language":{"action":"set","target":"en"},"actor":"human"}"#,
            #"{"command":"workshop","workshop":"on","language":null}"#,
            #"{"command":"status","language":{"action":"status"}}"#
        ]
        for json in rejected {
            #expect(throws: IPCRequest.UnknownArgument.self) {
                try JSONDecoder().decode(IPCRequest.self, from: Data(json.utf8))
            }
        }
    }

    @Test func localizedGuidanceKeepsTheSameFlags() {
        for language in [InterfaceLanguage.ru, .en] {
            L10n.$override.withValue(language) {
                let help = LanguageArguments.usage
                #expect(help.contains("language set system|ru|en --reason"))
                #expect(help.contains("language status"))
                #expect(help.contains("--dry-run"))
                #expect(help.contains(language == .ru ? "Лана за пультом" : "Lana in Control"))
                #expect(StorageArguments.usage.contains(language == .ru ? "Хранение данных" : "Data Storage"))
                #expect(ThemeArguments.usage.contains(language == .ru ? "заводской темы" : "built-in theme"))
            }
        }
    }
}
