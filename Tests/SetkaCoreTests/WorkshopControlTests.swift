import Foundation
import Testing
@testable import SetkaCore

@Suite("Workshop CLI and IPC")
struct WorkshopControlTests {
    @Test func explicitTargetsAndPreviewsRoundTrip() throws {
        let cases: [([String], IPCWorkshopAction)] = [
            (["status"], .status),
            (["on", "--reason", " Show "], .on),
            (["off", "--reason", " Show "], .off),
            (["on", "--dry-run", "--reason", " Show "], .previewOn),
            (["off", "--reason", " Show ", "--dry-run"], .previewOff)
        ]
        for (arguments, action) in cases {
            let request = try WorkshopArguments.request(arguments)
            let data = try JSONEncoder().encode(request)
            let decoded = try JSONDecoder().decode(IPCRequest.self, from: data)
            #expect(decoded.command == .workshop)
            #expect(decoded.workshop == action)
            #expect(decoded.reason == (action == .status ? nil : "Show"))
            #expect(decoded.workshop?.dryRun == arguments.contains("--dry-run"))
        }
    }

    @Test func ambiguousOrIncompleteCommandsFailBeforeIPC() {
        let rejected: [[String]] = [
            [], ["status", "--dry-run"], ["status", "--reason", "Test"], ["toggle"],
            ["on"], ["off", "--dry-run"], ["off", "--reason", "--dry-run"],
            ["on", "--dry-run", "--reason", "Show", "--dry-run"],
            ["on", "--reason", "Show", "--reason", "Show"],
            ["on", "--reason", "  \t\n"], ["off", "--reason", "\u{0}"],
            ["on", "--reason", String(repeating: "a", count: 201)],
            ["on", "--reason", "Show", "--force"], ["on", "--reason", "--force"]
        ]
        for arguments in rejected {
            #expect(throws: WorkshopArguments.Invalid.self) { try WorkshopArguments.request(arguments) }
        }
    }

    @Test func wireProtocolRejectsMixedOrUndeclaredFields() {
        let rejected = [
            #"{"command":"workshop"}"#,
            #"{"command":"workshop","workshop":"toggle"}"#,
            #"{"command":"workshop","workshop":"on","reason":"Show","dryRun":true}"#,
            #"{"command":"workshop","workshop":"off","actor":"human"}"#,
            #"{"command":"workshop","workshop":"on","path":null}"#,
            #"{"command":"workshop","workshop":"off","page":1}"#,
            #"{"command":"workshop","workshop":"preview-on","entry":null}"#,
            #"{"command":"workshop","workshop":"status","reason":"Show"}"#,
            #"{"command":"status","workshop":"on"}"#,
            #"{"command":"undo","workshop":null}"#
        ]
        for json in rejected {
            #expect(throws: IPCRequest.UnknownArgument.self) {
                try JSONDecoder().decode(IPCRequest.self, from: Data(json.utf8))
            }
        }
    }

    @Test func disabledControlDoesNotHideTheActualState() throws {
        let receipt = IPCWorkshopReceipt(action: .status, before: true, after: true,
                                         selectedCount: 2, accessRefusal: .noPermission, operationRefusal: nil)
        let bytes = try JSONEncoder().encode(IPCResponse(ok: true, workshop: receipt))
        let status = try JSONDecoder().decode(IPCResponse.self, from: bytes)
        #expect(status.workshop == receipt)
        #expect(receipt.ok && receipt.workshopEnabled && !receipt.canChange)
        #expect(receipt.selectedCount == 2 && receipt.refusal == .noPermission)
        #expect(!receipt.changed && !receipt.wouldChange && !receipt.dryRun)
    }
}
