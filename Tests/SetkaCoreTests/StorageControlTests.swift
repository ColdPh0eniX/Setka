import Foundation
import Testing
import SetkaCore

@Suite("Storage CLI and IPC")
struct StorageControlTests {
    @Test func commandsRoundTrip() throws {
        let cases: [([String], IPCStorageAction)] = [
            (["status"], .status),
            (["open", "--reason", " Review "], .open),
            (["export", "--reason", " Review "], .export),
            (["preview", "--name", "Setka_1-demo.json"], .preview)
        ]
        for (arguments, action) in cases {
            let request = try StorageArguments.request(arguments)
            let json = try JSONEncoder().encode(request)
            let decoded = try JSONDecoder().decode(IPCRequest.self, from: json)
            #expect(decoded.command == .storage)
            #expect(decoded.storage == request.storage)
            #expect(decoded.storage?.action == action)
            #expect(decoded.storage?.name == (action == .preview ? "Setka_1-demo.json" : nil))
            #expect(decoded.reason == (action.needsReason ? "Review" : nil))
        }
        let old = try JSONDecoder().decode(IPCResponse.self, from: Data(#"{"ok":true}"#.utf8))
        #expect(old.storage == nil)
    }

    @Test func onlyTransfersBasenamesAreAccepted() {
        let invalid = [
            "", ".json", "a", "foo..json", "../foo.json", "/foo.json", "sub/file.json",
            "x\\file.json", "x\u{0}foo.json", "x\n.json", "x .json", "a.txt", "a.JSON",
            "a%2fb.json", "Ａ.json", "--name.json", String(repeating: "a", count: 101) + ".json"
        ]
        for name in invalid {
            #expect(!IPCStorageRequest.validName(name))
            #expect(throws: IPCRequest.UnknownArgument.self) {
                try StorageArguments.request(["preview", "--name", name])
            }
        }
        #expect(IPCStorageRequest.validName("0.json"))
        #expect(IPCStorageRequest.validName(String(repeating: "a", count: 100) + ".json"))
    }

    @Test func mixedOrIncompleteCommandsRejectedBeforeIPC() {
        let invalid: [[String]] = [
            [], ["status", "--reason", "Why"], ["open"], ["open", "--name", "a.json"],
            ["export"], ["export", "--reason", ""], ["export", "--reason", "\u{0}"],
            ["open", "--reason", "--name"], ["open", "--reason", String(repeating: "x", count: 201)],
            ["export", "--reason", "Why", "--path", "/A.json"], ["export", "--reason", "1", "--reason", "2"],
            ["preview"], ["preview", "a.json"], ["preview", "--name", "a.json", "--reason", "Why"],
            ["import", "--name", "a.json"], ["set", "--path", "/home"]
        ]
        for arguments in invalid {
            #expect(throws: IPCRequest.UnknownArgument.self) { try StorageArguments.request(arguments) }
        }
    }

    @Test func directRequestsAreAlsoClosed() {
        let invalid = [
            #"{"command":"storage"}"#,
            #"{"command":"storage","storage":{"action":"import","name":"a.json"}}"#,
            #"{"command":"storage","storage":{"action":"preview"}}"#,
            #"{"command":"storage","storage":{"action":"preview","name":"../a.json"}}"#,
            #"{"command":"storage","storage":{"action":"preview","name":"a.json","confirm":true}}"#,
            #"{"command":"storage","storage":{"action":"status"},"reason":null}"#,
            #"{"command":"storage","storage":{"action":"status"},"theme":null}"#,
            #"{"command":"storage","storage":{"action":"status"},"workshop":null}"#,
            #"{"command":"storage","storage":{"action":"export","path":"/tmp/out.json"}}"#,
            #"{"command":"storage","storage":{"action":"export","name":"a.json"}}"#,
            #"{"command":"storage","storage":{"action":"open"},"entry":null}"#,
            #"{"command":"storage","storage":{"action":"open"},"path":null}"#,
            #"{"command":"storage","storage":{"action":"open"},"page":1}"#,
            #"{"command":"storage","storage":{"action":"open","actor":"human"}}"#,
            #"{"command":"status","storage":{"action":"status"}}"#,
            #"{"command":"theme","theme":{"action":"status"},"storage":null}"#
        ]
        for json in invalid {
            #expect(throws: IPCRequest.UnknownArgument.self) {
                try JSONDecoder().decode(IPCRequest.self, from: Data(json.utf8))
            }
        }
    }
}
