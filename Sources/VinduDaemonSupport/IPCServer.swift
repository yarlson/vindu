import Darwin
import Dispatch
import Foundation
import VinduCore

public typealias IPCError = SecureSocketError

/// Shared queue-confined Unix domain socket listener used by both `IPCServer`
/// and `EventBroadcaster`.
private final class UnixSocketListener {
    private enum State {
        case stopped
        case listening(socket: BoundSocket, source: DispatchSourceRead)
    }

    let queue: DispatchQueue
    private let path: String
    private let peerValidator: PeerValidator
    private let queueKey = DispatchSpecificKey<UInt8>()
    private let usesMainQueue: Bool
    private var state: State = .stopped

    init(path: String,
         queue: DispatchQueue,
         peerValidator: @escaping PeerValidator) {
        self.path = path
        self.queue = queue
        self.peerValidator = peerValidator
        usesMainQueue = queue === DispatchQueue.main
        queue.setSpecific(key: queueKey, value: 1)
    }

    func start(canAccept: @escaping () -> Bool, onAccept: @escaping (Int32) -> Void) throws {
        try onQueue {
            guard case .stopped = state else {
                throw SecureSocketError.alreadyRunning(path)
            }
            let boundSocket = try bindAndListen(path: path)
            let src = DispatchSource.makeReadSource(fileDescriptor: boundSocket.fd, queue: queue)
            src.setEventHandler { [weak self] in
                self?.acceptConnections(canAccept: canAccept, onAccept: onAccept)
            }
            src.setCancelHandler {
                boundSocket.closeAndUnlink()
            }
            state = .listening(socket: boundSocket, source: src)
            src.resume()
        }
    }

    func stopOnQueue() {
        guard case .listening(let socket, let source) = state else { return }
        state = .stopped
        source.cancel()
        socket.unlinkIfOwned()
    }

    func onQueue<T>(_ operation: () throws -> T) rethrows -> T {
        if DispatchQueue.getSpecific(key: queueKey) == 1 ||
            (usesMainQueue && Thread.isMainThread) {
            return try operation()
        }
        return try queue.sync(execute: operation)
    }

    private func acceptConnections(canAccept: () -> Bool, onAccept: (Int32) -> Void) {
        guard case .listening(let socket, _) = state else { return }
        while true {
            let conn = accept(socket.fd, nil, nil)
            guard conn >= 0 else {
                if errno == EAGAIN || errno == EWOULDBLOCK { return }
                return
            }
            do {
                try setSocketNoSigPipe(conn)
                guard canAccept(), peerValidator(conn) else {
                    Darwin.close(conn)
                    continue
                }
                try setSocketNonBlocking(conn)
                onAccept(conn)
            } catch {
                Darwin.close(conn)
            }
        }
    }
}

/// Public request/response socket: one
/// plain-text command per connection, one reply, close. The handler runs on the
/// queue passed at initialization, the main queue in the daemon.
public final class IPCServer {
    public typealias Handler = (String) -> String

    private final class DescriptorLifetime {
        private enum State {
            case open(fd: Int32, activeSources: Int)
            case closed
        }

        let fd: Int32
        private var state: State

        init(fd: Int32) {
            self.fd = fd
            state = .open(fd: fd, activeSources: 0)
        }

        func sourceCreated() {
            guard case .open(let openFD, let activeSources) = state else { return }
            state = .open(fd: openFD, activeSources: activeSources + 1)
        }

        func sourceCancelled() {
            guard case .open(let openFD, let activeSources) = state, activeSources > 0 else {
                return
            }
            if activeSources == 1 {
                state = .closed
                Darwin.close(openFD)
            } else {
                state = .open(fd: openFD, activeSources: activeSources - 1)
            }
        }

        deinit {
            if case .open(let openFD, _) = state {
                state = .closed
                Darwin.close(openFD)
            }
        }
    }

    private final class Client {
        enum Phase {
            case reading(source: DispatchSourceRead, buffer: Data)
            case handling(readSource: DispatchSourceRead)
            case writing(source: DispatchSourceWrite, data: [UInt8], offset: Int)
            case closed
        }

        let descriptor: DescriptorLifetime
        let timer: DispatchSourceTimer
        var phase: Phase

        var fd: Int32 { descriptor.fd }

        init(descriptor: DescriptorLifetime,
             readSource: DispatchSourceRead,
             timer: DispatchSourceTimer) {
            self.descriptor = descriptor
            self.timer = timer
            phase = .reading(source: readSource, buffer: Data())
        }
    }

    private let listener: UnixSocketListener
    private let handler: Handler
    private let idleTimeout: DispatchTimeInterval
    private let maxClients: Int
    private var clients: [Int32: Client] = [:]

    public init(path: String,
                queue: DispatchQueue = .main,
                idleTimeout: DispatchTimeInterval = .seconds(2),
                maxClients: Int = 64,
                peerValidator: @escaping PeerValidator = SocketSecurity.sameUserPeer,
                handler: @escaping Handler) {
        listener = UnixSocketListener(path: path, queue: queue, peerValidator: peerValidator)
        self.idleTimeout = idleTimeout
        self.maxClients = maxClients
        self.handler = handler
    }

    deinit {
        stop()
    }

    public func start() throws {
        try listener.start(
            canAccept: { [weak self] in
                guard let self else { return false }
                return self.clients.count < self.maxClients
            },
            onAccept: { [weak self] conn in
                self?.track(conn)
            }
        )
    }

    public func stop() {
        listener.onQueue {
            for client in Array(clients.values) {
                close(client)
            }
            clients.removeAll()
            listener.stopOnQueue()
        }
    }

    private func track(_ conn: Int32) {
        let descriptor = DescriptorLifetime(fd: conn)
        descriptor.sourceCreated()
        let readSource = DispatchSource.makeReadSource(fileDescriptor: conn, queue: listener.queue)
        let timer = DispatchSource.makeTimerSource(queue: listener.queue)
        let client = Client(descriptor: descriptor, readSource: readSource, timer: timer)
        clients[conn] = client

        readSource.setEventHandler { [weak self, weak client] in
            guard let self, let client else { return }
            self.read(client)
        }
        readSource.setCancelHandler {
            descriptor.sourceCancelled()
        }

        timer.schedule(deadline: .now() + idleTimeout)
        timer.setEventHandler { [weak self, weak client] in
            guard let self, let client else { return }
            self.close(client)
        }

        readSource.resume()
        timer.resume()
    }

    private func read(_ client: Client) {
        guard clients[client.fd] === client,
              case .reading(let readSource, var buffer) = client.phase else { return }
        var buf = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = Darwin.read(client.fd, &buf, buf.count)
            if n > 0 {
                buffer.append(contentsOf: buf[0..<n])
                if buffer.count > SocketSecurity.requestLimit {
                    close(client)
                    return
                }
                continue
            }
            if n == 0 {
                finish(client, readSource: readSource, buffer: buffer)
                return
            }
            if errno == EAGAIN || errno == EWOULDBLOCK {
                client.phase = .reading(source: readSource, buffer: buffer)
                return
            }
            if errno == EINTR {
                continue
            }
            close(client)
            return
        }
    }

    private func finish(_ client: Client, readSource: DispatchSourceRead, buffer: Data) {
        client.phase = .handling(readSource: readSource)

        let request = String(decoding: buffer, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let reply = Array((handler(request) + "\n").utf8)

        guard clients[client.fd] === client,
              case .handling = client.phase else { return }

        client.descriptor.sourceCreated()
        let writeSource = DispatchSource.makeWriteSource(fileDescriptor: client.fd,
                                                         queue: listener.queue)
        let descriptor = client.descriptor
        client.phase = .writing(source: writeSource, data: reply, offset: 0)
        writeSource.setEventHandler { [weak self, weak client] in
            guard let self, let client else { return }
            self.write(client)
        }
        writeSource.setCancelHandler {
            descriptor.sourceCancelled()
        }
        writeSource.resume()
        readSource.cancel()
    }

    private func write(_ client: Client) {
        guard clients[client.fd] === client,
              case .writing(let writeSource, let data, var offset) = client.phase else { return }
        while offset < data.count {
            let n = data.withUnsafeBytes { ptr -> Int in
                guard let base = ptr.baseAddress else { return -1 }
                return Darwin.write(client.fd, base.advanced(by: offset), data.count - offset)
            }
            if n > 0 {
                offset += n
                continue
            }
            if n < 0 && errno == EINTR {
                continue
            }
            if n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) {
                client.phase = .writing(source: writeSource, data: data, offset: offset)
                return
            }
            close(client)
            return
        }
        close(client)
    }

    private func close(_ client: Client) {
        let previous = client.phase
        guard case .closed = previous else {
            client.phase = .closed
            if clients[client.fd] === client {
                clients.removeValue(forKey: client.fd)
            }
            client.timer.cancel()
            switch previous {
            case .reading(let readSource, _), .handling(let readSource):
                readSource.cancel()
            case .writing(let writeSource, _, _):
                writeSource.cancel()
            case .closed:
                break
            }
            return
        }
    }

    var clientCountForTesting: Int {
        listener.onQueue { clients.count }
    }
}

/// Public event stream socket:
/// `EVENT>>DATA\n` pushed to every connected same-UID client.
public final class EventBroadcaster {
    private let listener: UnixSocketListener
    private let writer: SocketWriter
    private let maxClients: Int
    private var clients: [Int32] = []

    public init(path: String,
                queue: DispatchQueue = .main,
                maxClients: Int = 64,
                peerValidator: @escaping PeerValidator = SocketSecurity.sameUserPeer,
                writer: @escaping SocketWriter = writeOnce) {
        listener = UnixSocketListener(path: path, queue: queue, peerValidator: peerValidator)
        self.maxClients = maxClients
        self.writer = writer
    }

    deinit {
        stop()
    }

    public func start() throws {
        try listener.start(
            canAccept: { [weak self] in
                guard let self else { return false }
                return self.clients.count < self.maxClients
            },
            onAccept: { [weak self] conn in
                self?.clients.append(conn)
            }
        )
    }

    public func stop() {
        listener.onQueue {
            listener.stopOnQueue()
            for client in clients {
                close(client)
            }
            clients.removeAll()
        }
    }

    public func broadcast(_ event: WMEvent) {
        listener.onQueue {
            guard !clients.isEmpty else { return }
            let data = Array((event.line + "\n").utf8)
            clients.removeAll { conn in
                if writer(conn, data) == data.count {
                    return false
                }
                close(conn)
                return true
            }
        }
    }

    var clientCountForTesting: Int {
        listener.onQueue { clients.count }
    }
}
