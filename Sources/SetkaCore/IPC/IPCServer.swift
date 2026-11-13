import Foundation

/// Сервер unix-сокета внутри приложения: выделенный поток с блокирующим accept.
/// Однострочные запросы, ответ, закрытие соединения.
public final class IPCServer: @unchecked Sendable {
    /// Актор приходит вторым аргументом и берётся из точки входа (peer-cred
    /// сокета либо токен коннектора), а не из тела запроса.
    public typealias Handler = @MainActor (IPCRequest, SetkaActor) -> IPCResponse

    private let socketURL: URL
    private let handler: Handler
    private let secureSocket: @Sendable (String) -> Bool
    private var listenFD: Int32 = -1
    private let lifecycleLock = NSLock()
    private let handlerTimeout: TimeInterval

    public convenience init(socketURL: URL = SetkaPaths.socketFile, handler: @escaping Handler) {
        self.init(socketURL: socketURL, secureSocket: { chmod($0, 0o700) == 0 }, handler: handler)
    }

    // Адресная подмена для проверки отказа chmod без изменения полномочий ОС.
    init(socketURL: URL, secureSocket: @escaping @Sendable (String) -> Bool,
         handlerTimeout: TimeInterval = 1.5, handler: @escaping Handler) {
        self.socketURL = socketURL
        self.secureSocket = secureSocket
        self.handlerTimeout = handlerTimeout
        self.handler = handler
    }

    @discardableResult
    public func start() -> Bool {
        lifecycleLock.lock(); defer { lifecycleLock.unlock() }
        guard listenFD < 0 else { return false }
        let path = socketURL.path
        try? FileManager.default.createDirectory(at: socketURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        unlink(path)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            NSLog("Сетка IPC: socket() не удался, errno=%d", errno)
            return false
        }
        var noSigpipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE,
                   &noSigpipe, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = path.utf8CString
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else {
            NSLog("Сетка IPC: путь сокета слишком длинный")
            close(fd)
            return false
        }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            bytes.withUnsafeBytes { src in
                raw.copyMemory(from: UnsafeRawBufferPointer(rebasing: src.prefix(raw.count)))
            }
        }

        let size = socklen_t(MemoryLayout<sockaddr_un>.size)
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, size)
            }
        }
        guard bound == 0 else {
            NSLog("Сетка IPC: bind не удался, errno=%d", errno)
            close(fd)
            return false
        }
        // Режим файла сокета иначе достаётся из umask (обычно srwxr-xr-x) —
        // сокет управляет приложением, читать/писать в него должен только владелец.
        guard secureSocket(path) else {
            NSLog("Сетка IPC: защита сокета 0700 не удалась, errno=%d", errno)
            close(fd)
            unlink(path)
            return false
        }
        guard listen(fd, 8) == 0 else {
            NSLog("Сетка IPC: listen не удался, errno=%d", errno)
            close(fd)
            return false
        }

        listenFD = fd
        let thread = Thread { [weak self] in
            self?.acceptLoop(listeningFD: fd)
        }
        thread.name = "ru.setka.ipc"
        thread.qualityOfService = .utility
        thread.start()
        return true
    }

    public func stop() {
        lifecycleLock.lock()
        let fd = listenFD
        listenFD = -1
        lifecycleLock.unlock()
        if fd >= 0 {
            shutdown(fd, SHUT_RDWR)
            close(fd)
            unlink(socketURL.path)
        }
    }

    private func acceptLoop(listeningFD: Int32) {
        while true {
            let fd = accept(listeningFD, nil, nil)
            guard fd >= 0 else { return }
            serve(fd: fd)
        }
    }

    private func serve(fd: Int32) {
        defer { close(fd) }
        guard EntryPoint.acceptsPeer(uid: EntryPoint.peerUID(ofSocket: fd)) else {
            NSLog("Сетка IPC: неподтверждённая или чужая учётная запись соединения")
            return
        }

        // Обрыв клиента не должен ронять приложение сигналом SIGPIPE.
        var noSigpipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE,
                   &noSigpipe, socklen_t(MemoryLayout<Int32>.size))
        let response: IPCResponse
        do {
            let data = try IPCTransport.readFrame(fd: fd, until: IPCDeadline(seconds: 2))
            let request = try JSONDecoder().decode(IPCRequest.self, from: data)
            let actor = EntryPoint.actorForSocket(fd: fd, token: request.token)
            let gate = IPCExecutionGate(timeout: handlerTimeout)
            let handler = self.handler
            DispatchQueue.main.async {
                guard gate.begin() else { return }
                MainActor.assumeIsolated { gate.finish(handler(request, actor)) }
            }
            response = gate.wait()
        } catch is IPCRequest.UnknownArgument {
            response = .refused(.noAuthority)
        } catch IPCTransport.Failure.timeout {
            response = .refused(.timeout)
        } catch IPCTransport.Failure.limit {
            response = .refused(.limit)
        } catch {
            response = .refused(.corrupted)
        }
        if let data = try? JSONEncoder().encode(response) {
            do { try IPCTransport.writeFrame(data, fd: fd, until: IPCDeadline(seconds: 1)) }
            catch { NSLog("Сетка IPC: ответ не доставлен: %@", String(describing: error)) }
        }
    }
}
