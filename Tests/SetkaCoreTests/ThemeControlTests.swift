import Foundation
import Testing
import SetkaCore

@Suite("Theme CLI and IPC")
struct ThemeControlTests {
    @Test func explicitOperationsAndArgumentsRoundTrip() throws {
        let options = ["--base", "orchestra", "--background", "#101010", "--surface", "#202020",
                       "--text", "#ffffff", "--accent", "#f0ca78", "--shadow", "0"]
        let cases: [([String], IPCThemeAction)] = [
            (["status"], .status),
            (["preview"] + options, .preview),
            (["apply", "--reason", " Brand "] + options, .apply),
            (["reset", "--base", "graphite", "--reason", "Brand"], .reset)
        ]
        for (arguments, action) in cases {
            let request = try ThemeArguments.request(arguments)
            let json = try JSONEncoder().encode(request)
            let decoded = try JSONDecoder().decode(IPCRequest.self, from: json)
            #expect(decoded.command == .theme)
            #expect(decoded.theme == request.theme)
            #expect(decoded.theme?.action == action)
            #expect(decoded.reason == (action.writes ? "Brand" : nil))
            if action == .preview || action == .apply {
                let proposed = try #require(decoded.theme?.proposal(for: Settings()))
                #expect(proposed.appearance == .orchestra)
                #expect(proposed.themeStyle.accent == "#F0CA78")
                #expect(proposed.themeStyle.background == "#101010")
                #expect(proposed.themeStyle.surface == "#202020")
                #expect(proposed.themeStyle.text == "#FFFFFF")
                #expect(proposed.themeStyle.shadow == 0)
            }
        }
    }

    @Test func incompleteOrMixedCommandsRejectedBeforeIPC() {
        let invalid: [[String]] = [
            [], ["status", "--reason", "Why"], ["status", "--base", "graphite"],
            ["preview"], ["preview", "--shadow", "0", "--reason", "Save"],
            ["preview", "--base", "custom"], ["preview", "--shadow", "101"],
            ["preview", "--shadow", "-1"], ["preview", "--shadow", "0.5"],
            ["preview", "--accent", "C0FFEE"], ["preview", "--accent", "#abcdef88"],
            ["preview", "--text", "#123abz"], ["preview", "--text", "#abcdef", "--text", "#fedcba"],
            ["preview", "--actor", "human"], ["preview", "--controlMode", "true"],
            ["apply", "--accent", "#FFFFFF"], ["apply", "--reason", "Why"],
            ["apply", "--shadow", "25", "--reason", "Why", "--dry-run"],
            ["reset"], ["reset", "--reason", "--force"], ["reset", "--reason", "\u{0}"],
            ["reset", "--reason", "1", "--reason", "2"], ["reset", "--reason", "   "],
            ["reset", "--reason", String(repeating: "a", count: 201)],
            ["reset", "--reason", "Why", "--shadow", "0"]
        ]
        for arguments in invalid {
            #expect(throws: IPCRequest.UnknownArgument.self) { try ThemeArguments.request(arguments) }
        }
    }

    @Test func directRequestsAreAlsoClosed() {
        let invalid = [
            #"{"command":"theme"}"#,
            #"{"command":"theme","theme":{"action":"preview"}}"#,
            #"{"command":"theme","theme":{"action":"toggle"}}"#,
            #"{"command":"theme","theme":{"action":"status"},"reason":null}"#,
            #"{"command":"theme","theme":{"action":"reset"},"workshop":null}"#,
            #"{"command":"theme","theme":{"action":"reset"},"path":null}"#,
            #"{"command":"theme","theme":{"action":"reset"},"page":1}"#,
            #"{"command":"theme","theme":{"action":"reset"},"entry":null}"#,
            #"{"command":"theme","theme":{"action":"reset","dryRun":"true"}}"#,
            #"{"command":"theme","theme":{"action":"apply","shadow":"101"}}"#,
            #"{"command":"theme","theme":{"action":"apply","base":"graphite","actor":"human"}}"#,
            #"{"command":"theme","theme":{"action":"apply","controlMode":true}}"#,
            ##"{"command":"theme","theme":{"action":"apply","accent":"#ff00gg"}}"##,
            #"{"command":"workshop","workshop":"off","theme":null}"#,
            #"{"command":"status","theme":{"action":"status"}}"#
        ]
        for json in invalid {
            #expect(throws: IPCRequest.UnknownArgument.self) {
                try JSONDecoder().decode(IPCRequest.self, from: Data(json.utf8))
            }
        }
    }

    @Test func responseOnlyDisclosesThemeFields() throws {
        let original = Settings(background: .image(path: "/private/Wallpaper.png"))
        let receipt = IPCThemeReceipt(action: .status, before: original, after: original,
                                      proposal: nil, accessRefusal: .noPermission,
                                      refusal: nil, validationError: nil)
        let bytes = try JSONEncoder().encode(IPCResponse(ok: true, theme: receipt))
        #expect(!String(decoding: bytes, as: UTF8.self).contains("Wallpaper"))
        let decoded = try JSONDecoder().decode(IPCResponse.self, from: bytes)
        #expect(decoded.theme == receipt)
        #expect(receipt.ok && !receipt.canChange && !receipt.changed)
        #expect(receipt.presets?["orchestra"] == .preset(.orchestra))
        #expect(receipt.help?.contains("preview") == true)
        let old = try JSONDecoder().decode(IPCResponse.self, from: Data(#"{"ok":true}"#.utf8))
        #expect(old.theme == nil)
    }
}
