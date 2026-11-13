import Foundation

/// Синхронный клиент unix-сокета для CLI.
public struct IPCClient: Sendable {
    public enum ClientError: Error {
        case notRunning
        case timeout
        case badResponse
    }

    private let socketURL: URL

    public init(socketURL: URL = SetkaPaths.socketFile) {
        self.socketURL = socketURL
    }

    public func send(_ request: IPCRequest, timeout: TimeInterval = 2.0) throws -> IPCResponse {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ClientError.notRunning }
        defer { close(fd) }

        let deadline = IPCDeadline(seconds: timeout)
        var noSigpipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE,
                   &noSigpipe, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = socketURL.path.utf8CString
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else {
            throw ClientError.notRunning
        }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            bytes.withUnsafeBytes { src in
                raw.copyMemory(from: UnsafeRawBufferPointer(rebasing: src.prefix(raw.count)))
            }
        }

        let size = socklen_t(MemoryLayout<sockaddr_un>.size)
        do {
            try withUnsafePointer(to: &address) { pointer in
                try pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    try IPCTransport.connect(fd: fd, address: $0, size: size, until: deadline)
                }
            }
        } catch IPCTransport.Failure.timeout {
            throw ClientError.timeout
        } catch { throw ClientError.notRunning }
        return try Self.exchange(request, fd: fd, until: deadline)
    }

    static func exchange(_ request: IPCRequest, fd: Int32,
                         until deadline: IPCDeadline) throws -> IPCResponse {
        do {
            let payload = try JSONEncoder().encode(request)
            try IPCTransport.writeFrame(payload, fd: fd, until: deadline)
            let data = try IPCTransport.readFrame(fd: fd, until: deadline)
            guard let response = try? JSONDecoder().decode(IPCResponse.self, from: data) else {
                throw ClientError.badResponse
            }
            return response
        } catch IPCTransport.Failure.timeout {
            throw ClientError.timeout
        } catch IPCTransport.Failure.closed {
            // После connect запрос мог уже выполниться. Повторять его нельзя.
            throw ClientError.badResponse
        } catch {
            throw ClientError.badResponse
        }
    }
}
