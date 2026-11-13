import Testing
import Foundation
@testable import SetkaCore

@Suite("IPC-протокол: закрытый словарь отказов")
struct IPCProtocolTests {
    @Test("IPCResponse с refusal кодируется и восстанавливается")
    func responseWithRefusalRoundtrip() throws {
        let response = IPCResponse.refused(.corrupted)
        let data = try JSONEncoder().encode(response)
        let decoded = try JSONDecoder().decode(IPCResponse.self, from: data)
        #expect(decoded.ok == false)
        #expect(decoded.refusal == .corrupted)
        #expect(decoded.message == nil)

        let json = String(data: data, encoding: .utf8)!
        #expect(json.contains(#""refusal":"порча""#))
    }

    @Test("IPCResponse без refusal кодируется и восстанавливается")
    func responseWithoutRefusalRoundtrip() throws {
        let response = IPCResponse.success("показано")
        let data = try JSONEncoder().encode(response)
        let decoded = try JSONDecoder().decode(IPCResponse.self, from: data)
        #expect(decoded.ok == true)
        #expect(decoded.refusal == nil)
        #expect(decoded.message == "показано")
    }

    @Test("Старый JSON без поля refusal читается как раньше")
    func legacyJSONWithoutRefusalDecodes() throws {
        let legacy = #"{"ok":true,"message":"пересканирование запущено"}"#
        let decoded = try JSONDecoder().decode(IPCResponse.self, from: Data(legacy.utf8))
        #expect(decoded.ok == true)
        #expect(decoded.message == "пересканирование запущено")
        #expect(decoded.refusal == nil)
        #expect(decoded.status == nil)
    }

    @Test("Все значения словаря отказов кодируются словами протокола")
    func allRefusalRawValues() {
        let expected: [IPCRefusal: String] = [
            .noPermission: "нет_права",
            .limit: "предел",
            .required: "нужно",
            .expired: "срок",
            .corrupted: "порча",
            .busy: "занято",
            .noAuthority: "нет_органа",
            .timeout: "таймаут",
        ]
        for (refusal, raw) in expected {
            #expect(refusal.rawValue == raw)
        }
    }
}
