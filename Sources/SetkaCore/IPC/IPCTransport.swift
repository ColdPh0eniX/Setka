import Foundation
import Darwin

struct IPCDeadline: Sendable {
    let end: UInt64
    init(seconds: TimeInterval) {
        let bounded = seconds.isFinite ? min(max(seconds, 0.001), 30) : 2
        end = DispatchTime.now().uptimeNanoseconds + UInt64(bounded * 1_000_000_000)
    }
    var remainingMilliseconds: Int32 {
        let now = DispatchTime.now().uptimeNanoseconds
        guard end > now else { return 0 }
        return Int32(min((end - now + 999_999) / 1_000_000, UInt64(Int32.max)))
    }
}

enum IPCTransport {
    enum Failure: Error { case timeout, closed, limit }
    static let frameLimit = 64 * 1024

    static func configureNonBlocking(_ fd: Int32) throws {
        let flags = fcntl(fd, F_GETFL)
        guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else { throw Failure.closed }
        var noSigpipe: Int32 = 1
        guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigpipe,
                         socklen_t(MemoryLayout<Int32>.size)) == 0 else { throw Failure.closed }
    }

    static func connect(fd: Int32, address: UnsafePointer<sockaddr>, size: socklen_t,
                        until deadline: IPCDeadline) throws {
        try configureNonBlocking(fd)
        while true {
            guard deadline.remainingMilliseconds > 0 else { throw Failure.timeout }
            if Darwin.connect(fd, address, size) == 0 || errno == EISCONN { return }
            let failure = errno
            if failure == EINTR { continue }
            if failure == EAGAIN || failure == EWOULDBLOCK {
                // Unix backlog может не принять запрос вообще. Повторяем только
                // connect (payload ещё не отправлялся), без busy-spin.
                _ = poll(nil, 0, min(deadline.remainingMilliseconds, 10))
                continue
            }
            guard failure == EINPROGRESS || failure == EALREADY else { throw Failure.closed }
            try wait(fd, for: Int16(POLLOUT), until: deadline)
            var socketError: Int32 = 0
            var count = socklen_t(MemoryLayout<Int32>.size)
            guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &socketError, &count) == 0 else {
                throw Failure.closed
            }
            if socketError == 0 { return }
            if socketError != EINPROGRESS && socketError != EALREADY { throw Failure.closed }
        }
    }

    private static func wait(_ fd: Int32, for event: Int16, until deadline: IPCDeadline) throws {
        while true {
            let remaining = deadline.remainingMilliseconds
            guard remaining > 0 else { throw Failure.timeout }
            var descriptor = pollfd(fd: fd, events: event, revents: 0)
            let result = poll(&descriptor, 1, remaining)
            if result > 0 {
                guard descriptor.revents & Int16(POLLNVAL) == 0 else { throw Failure.closed }
                return
            }
            if result == 0 { throw Failure.timeout }
            if errno != EINTR { throw Failure.closed }
        }
    }

    static func readFrame(fd: Int32, until deadline: IPCDeadline) throws -> Data {
        try configureNonBlocking(fd)
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            try wait(fd, for: Int16(POLLIN), until: deadline)
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count < 0, errno == EINTR || errno == EAGAIN { continue }
            guard count > 0 else { throw Failure.closed }
            let bytes = buffer.prefix(count)
            if let newline = bytes.firstIndex(of: 0x0A) {
                guard result.count + newline <= frameLimit else { throw Failure.limit }
                result.append(contentsOf: bytes.prefix(newline))
                return result
            }
            guard result.count + count <= frameLimit else { throw Failure.limit }
            result.append(contentsOf: bytes)
        }
    }

    static func writeFrame(_ frame: Data, fd: Int32, until deadline: IPCDeadline) throws {
        try configureNonBlocking(fd)
        guard frame.count <= frameLimit else { throw Failure.limit }
        var payload = frame
        payload.append(0x0A)
        var offset = 0
        while offset < payload.count {
            try wait(fd, for: Int16(POLLOUT), until: deadline)
            let written = payload.withUnsafeBytes { raw in
                Darwin.write(fd, raw.baseAddress!.advanced(by: offset), raw.count - offset)
            }
            if written < 0, errno == EINTR || errno == EAGAIN { continue }
            guard written > 0 else { throw Failure.closed }
            offset += written
        }
    }
}

/// Запрос из очереди после отмены никогда не начинает обработку. Все состояния
/// и ответ защищены одним lock; завершившийся timeout не читает racing box.
final class IPCExecutionGate: @unchecked Sendable {
    private enum State { case pending, running, finished, cancelled }
    private let lock = NSLock()
    private var state = State.pending
    private var response: IPCResponse?
    private let deadline: IPCDeadline
    private let semaphore = DispatchSemaphore(value: 0)

    init(timeout: TimeInterval) { deadline = IPCDeadline(seconds: timeout) }
    func begin() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard state == .pending, deadline.remainingMilliseconds > 0 else {
            if state == .pending { state = .cancelled }
            return false
        }
        state = .running
        return true
    }
    func finish(_ value: IPCResponse) {
        lock.lock()
        response = value
        state = .finished
        lock.unlock()
        semaphore.signal()
    }
    func wait() -> IPCResponse {
        let milliseconds = deadline.remainingMilliseconds
        _ = semaphore.wait(timeout: .now() + .milliseconds(Int(milliseconds)))
        lock.lock()
        if state == .pending || state == .cancelled {
            state = .cancelled
            lock.unlock()
            return .refused(.timeout)
        }
        if state == .finished {
            let value = response!
            lock.unlock()
            return value
        }
        lock.unlock()
        // Синхронное изменение уже началось: его нельзя объявлять отменённым
        // посередине записи. Дожидаемся подтверждённого результата.
        semaphore.wait()
        lock.lock(); defer { lock.unlock() }
        return response!
    }
}
