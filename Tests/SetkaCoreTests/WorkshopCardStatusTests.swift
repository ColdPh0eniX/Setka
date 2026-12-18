import Foundation
import Testing
@testable import SetkaCore

@Suite("Addressed shelf status: read-only and compatible")
struct WorkshopCardStatusTests {
    let path = "/never/read/Учебное.app"
    @Test func exactLoadedCardDoesNotExposeOtherItems() throws {
        let items = [AppItem(path: path, name: "Учебное", bundleID: nil, isDev: true, appID: "org.demo", stage: "alpha"),
                     AppItem(path: "/private/Other.app", name: "Other Secret", bundleID: nil, isDev: true)]
        let result = WorkshopCardQuery.lookup(path: path, in: items, workshopEnabled: false)
        #expect(result.loaded && !result.workshopEnabled)
        #expect(result.name == "Учебное" && result.appID == "org.demo" && result.stage == "alpha")
        let data = try JSONEncoder().encode(result)
        let json = String(decoding: data, as: UTF8.self)
        #expect(!json.contains("Other") && !json.contains("visible") && !json.contains("launch"))
        #expect(try JSONDecoder().decode(IPCWorkshopCardStatus.self, from: data) == result)
    }
    @Test func unknownAndOrdinaryAppAreNeutral() throws {
        let normal = AppItem(path: path, name: "Not shelf", bundleID: nil)
        for items in [[], [normal]] {
            let result = WorkshopCardQuery.lookup(path: path, in: items, workshopEnabled: true)
            #expect(!result.loaded && result.name == nil && result.appID == nil && result.stage == nil)
            let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(result)) as! [String: Any]
            #expect(Set(object.keys) == ["path", "loaded", "workshopEnabled"])
        }
    }
    @Test func strictCLIGrammarRejectsBeforeIPC() throws {
        #expect(try StatusArguments.path(in: []) == nil)
        #expect(try StatusArguments.path(in: ["--path", path]) == path)
        for invalid in [["--path"], ["--path", ""], ["extra"], ["--path", path, "extra"],
                        ["--path", path, "--path", path], ["--reason", "x"], [path]] {
            #expect(throws: StatusArguments.Invalid.self) { try StatusArguments.path(in: invalid) }
        }
        for invalid in ["relative.app", "~/App.app", "/x/../App.app", "/x/./App.app", "/x//App.app", "/x/App.app/", "/x/a.json", "/x/\nApp.app", String(repeating: "x", count: 4097) + ".app"] {
            #expect(!WorkshopCardQuery.accepts(path: invalid))
            #expect(throws: StatusArguments.Invalid.self) { try StatusArguments.path(in: ["--path", invalid]) }
        }
    }
    @Test func pathIsAStatusOnlyProtocolArgument() throws {
        let request = IPCRequest(command: .status, path: path)
        #expect(try JSONDecoder().decode(IPCRequest.self, from: JSONEncoder().encode(request)).path == path)
        for command in IPCCommand.allCases where command != .status {
            let bytes = try JSONEncoder().encode(IPCRequest(command: command, path: path))
            #expect(throws: IPCRequest.UnknownArgument.self) { try JSONDecoder().decode(IPCRequest.self, from: bytes) }
        }
    }
    @Test func legacyStatusHasExactlyFiveFieldsAndOldJSONDecodes() throws {
        let status = IPCStatus(visible: false, apps: 12, pages: 2, currentPage: 1, version: "test")
        let response = IPCResponse(ok: true, status: status)
        let data = try JSONEncoder().encode(response)
        let object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        #expect(Set(object.keys) == ["ok", "status"])
        #expect(Set((object["status"] as! [String: Any]).keys) == ["visible", "apps", "pages", "currentPage", "version"])
        let legacy = Data(#"{"ok":true,"status":{"visible":false,"apps":12,"pages":2,"currentPage":1,"version":"old"}}"#.utf8)
        #expect(try JSONDecoder().decode(IPCResponse.self, from: legacy).workshopCard == nil)
        #expect(try JSONDecoder().decode(IPCRequest.self, from: Data(#"{"command":"status"}"#.utf8)).path == nil)
    }
}
