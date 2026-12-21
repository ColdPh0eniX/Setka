import Testing
import Foundation
import Darwin
@testable import SetkaCore

@Suite("IPC: кадры и отмена ожидающего обработчика")
struct Phase2TransportTests {
    private func pair() -> [Int32] {
        var fds: [Int32] = [-1, -1]
        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
        for fd in fds {
            var flag: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &flag, socklen_t(MemoryLayout<Int32>.size))
        }
        return fds
    }

    // A synchronous socket read can block the only cooperative worker on a
    // busy runner. Give the peer its own thread, as the real IPC server does.
    // Always join it before closing descriptors, even when the assertion throws.
    private func startPeer(_ run: @escaping @Sendable () -> Void) -> DispatchGroup {
        let finished = DispatchGroup()
        finished.enter()
        Thread.detachNewThread {
            defer { finished.leave() }
            run()
        }
        return finished
    }

    @Test("Раздробленный JSON собирается до newline")
    func fragmentedFrame() throws {
        let fds = pair(); defer { close(fds[0]); close(fds[1]) }
        let writer = startPeer {
            for part in ["{\"command\":", "\"status\"}", "\n"] {
                _ = part.withCString { Darwin.write(fds[1], $0, strlen($0)) }
                usleep(15_000)
            }
        }
        defer { writer.wait() }
        let frame = try IPCTransport.readFrame(fd: fds[0], until: IPCDeadline(seconds: 1))
        #expect(try JSONDecoder().decode(IPCRequest.self, from: frame).command == .status)
    }

    @Test("Нет newline: deadline не продлевается входящими кусками")
    func absoluteReadDeadline() {
        let fds = pair(); defer { close(fds[0]); close(fds[1]) }
        let writer = startPeer {
            for _ in 0..<10 { _ = Darwin.write(fds[1], " ", 1); usleep(10_000) }
        }
        let began = Date()
        #expect(throws: IPCTransport.Failure.self) {
            try IPCTransport.readFrame(fd: fds[0], until: IPCDeadline(seconds: 0.035))
        }
        #expect(Date().timeIntervalSince(began) < 0.3)
        writer.wait()
    }

    @Test("Кадр выше 64КБ отвергается, маленький ответ доходит целиком")
    func frameLimitAndRoundtrip() throws {
        let fds = pair(); defer { close(fds[0]); close(fds[1]) }
        #expect(throws: IPCTransport.Failure.self) {
            try IPCTransport.writeFrame(Data(repeating: 65, count: IPCTransport.frameLimit + 1),
                fd: fds[0], until: IPCDeadline(seconds: 1))
        }
        let response = try JSONEncoder().encode(IPCResponse.refused(.timeout))
        try IPCTransport.writeFrame(response, fd: fds[0], until: IPCDeadline(seconds: 1))
        #expect(try IPCTransport.readFrame(fd: fds[1], until: IPCDeadline(seconds: 1)) == response)
    }

    @Test("Истёкший ожидающий запрос не запускается позднее")
    func cancelledBeforeBegin() {
        let gate = IPCExecutionGate(timeout: 0.02)
        let response = gate.wait()
        #expect(response.refusal == .timeout)
        #expect(!gate.begin())
    }

    @Test("Начатая операция возвращает свой результат, без racing timeout ответа")
    func startedOperationCompletes() {
        let gate = IPCExecutionGate(timeout: 0.02)
        #expect(gate.begin())
        let finisher = startPeer {
            usleep(40_000)
            gate.finish(.success("сохранено"))
        }
        let response = gate.wait()
        finisher.wait()
        #expect(response.ok)
        #expect(response.message == "сохранено")
        #expect(!gate.begin())
    }

    @Test("Ошибки записи mode/snapshot/journal не скрываются")
    func checkedPersistenceErrors() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("setka-checked-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let blocker = root.appendingPathComponent("not-directory")
        try Data([1]).write(to: blocker)
        #expect(!ControlModeStore.write(true, to: blocker.appendingPathComponent("mode")))
        let state = SetkaState(layout: Layout(), settings: Settings())
        #expect(throws: (any Error).self) { try SnapshotStore.takeChecked(state, in: blocker) }
        let entry = JournalEntry(time: Date(), actor: .human, operation: .layout,
            reasonSelfReported: nil, risk: .reversible, snapshotBefore: nil, stateAfter: nil, result: .success)
        #expect(throws: (any Error).self) {
            try Journal.appendChecked(entry, file: blocker.appendingPathComponent("journal"),
                                      archive: blocker.appendingPathComponent("archive"))
        }
    }
}

extension Phase2TransportTests {
    @Test("Нечитающий peer не блокирует write после poll: соблюдается deadline")
    func nonReadingPeerWriteDeadline() {
        let fds = pair(); defer { close(fds[0]); close(fds[1]) }
        var small: Int32 = 8192
        setsockopt(fds[0], SOL_SOCKET, SO_SNDBUF, &small, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fds[1], SOL_SOCKET, SO_RCVBUF, &small, socklen_t(MemoryLayout<Int32>.size))
        let began = Date()
        #expect(throws: IPCTransport.Failure.self) {
            try IPCTransport.writeFrame(Data(repeating: 65, count: IPCTransport.frameLimit),
                fd: fds[0], until: IPCDeadline(seconds: 0.05))
        }
        #expect(Date().timeIntervalSince(began) < 0.5)
        #expect(fcntl(fds[0], F_GETFL) & O_NONBLOCK != 0)
    }

    @Test("Оборванный ответ после отправки не означает notRunning и не даёт повтор")
    func closedAfterRequestIsUnknownOutcome() {
        let fds = pair(); defer { close(fds[0]) }
        let peer = startPeer {
            _ = try? IPCTransport.readFrame(fd: fds[1], until: IPCDeadline(seconds: 1))
            close(fds[1])
        }
        do {
            _ = try IPCClient.exchange(IPCRequest(command: .toggle), fd: fds[0], until: IPCDeadline(seconds: 1))
            Issue.record("Неполный ответ не должен быть успехом")
        } catch let error as IPCClient.ClientError {
            switch error {
            case .badResponse: break
            default: Issue.record("После отправки нужен отказ unknown outcome, не notRunning")
            }
        } catch { Issue.record("Непредусмотренный отказ: \(error)") }
        peer.wait()
    }
}
