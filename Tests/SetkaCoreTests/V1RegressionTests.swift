import Testing
import Foundation
import Darwin
@testable import SetkaCore

@Suite("V1: границы IPC и точный откат")
struct V1RegressionTests {
    @Test("Недоверенные номера страниц проверяются до вычитания")
    func pageBounds() throws {
        for page in [Int.min, -1, 0] {
            let data = Data("{\"command\":\"page\",\"page\":\(page)}".utf8)
            let request = try JSONDecoder().decode(IPCRequest.self, from: data)
            #expect(IPCRequest.pageIndex(for: request.page!) == nil)
        }
        #expect(IPCRequest.pageIndex(for: 1) == 0)
        #expect(IPCRequest.pageIndex(for: Int.max) == Int.max - 1)
    }

    @Test("Возврат настроек снимка сохраняет именованные и пустые страницы")
    func exactSnapshotLayout() {
        let snapshot = SetkaState(layout: Layout(pages: [
            Page(name: "Главная", nodes: [.app(path: "/A.app")]),
            Page(name: "Пустая", nodes: []),
        ]), settings: Settings(columns: 7, rows: 5))
        let duringUndo = SetkaState(layout: snapshot.layout, settings: Settings(columns: 8, rows: 6))
        #expect(duringUndo.applyingSettings(snapshot.settings, reflowLayout: false) == snapshot)
        #expect(duringUndo.applyingSettings(snapshot.settings).layout != snapshot.layout)
    }

    @Test("Обычное изменение сетки продолжает перенарезать страницы")
    func normalGridChangeStillReflows() {
        let before = SetkaState(layout: Layout(pages: [Page(name: "A", nodes: [
            .app(path: "/A.app"), .app(path: "/B.app"),
        ])]), settings: Settings())
        let after = before.applyingSettings(Settings(columns: 3, rows: 2))
        #expect(after.layout.allAppPaths == before.layout.allAppPaths)
        #expect(after.layout.pages.first?.name == nil)
        #expect(after.settings.columns == 3)
    }

    @Test("Учётная запись: совпадение допускается, чужая и неизвестная закрыты")
    func uidGate() {
        #expect(EntryPoint.acceptsPeer(uid: 501, owner: 501))
        #expect(!EntryPoint.acceptsPeer(uid: 502, owner: 501))
        #expect(!EntryPoint.acceptsPeer(uid: nil, owner: 501))
        #expect(EntryPoint.peerUID(ofSocket: -1) == nil)
    }

    @Test("getpeereid подтверждает свой UID на реальной паре сокетов")
    func kernelSameUID() {
        var fds: [Int32] = [-1, -1]
        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
        defer { close(fds[0]); close(fds[1]) }
        #expect(EntryPoint.peerUID(ofSocket: fds[0]) == geteuid())
        #expect(EntryPoint.acceptsPeer(uid: EntryPoint.peerUID(ofSocket: fds[0])))
    }

    @Test("Отказ chmod после bind закрывает сервер до listen и обработчика")
    @MainActor func permissionFailureClosesServer() throws {
        let root = ProcessInfo.processInfo.environment["SETKA_IPC_TEST_DIRECTORY"]
            ?? NSTemporaryDirectory() + "setka-v1-ipc-tests"
        let directory = URL(fileURLWithPath: root, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let socketURL = directory.appendingPathComponent("\(UUID().uuidString).sock")
        final class Counter: @unchecked Sendable {
            let lock = NSLock()
            private var calls = 0
            func increment() { lock.lock(); defer { lock.unlock() }; calls += 1 }
            var value: Int { lock.lock(); defer { lock.unlock() }; return calls }
        }
        let permissionCalls = Counter()
        var handled = 0
        let server = IPCServer(socketURL: socketURL, secureSocket: { path in
            permissionCalls.increment()
            return false
        }, handler: { _, _ in handled += 1; return .success() })
        #expect(server.start() == false)
        #expect(permissionCalls.value == 1)
        #expect(handled == 0)
        #expect(!FileManager.default.fileExists(atPath: socketURL.path))
        #expect(throws: (any Error).self) { try IPCClient(socketURL: socketURL).send(IPCRequest(command: .status)) }
    }
}
