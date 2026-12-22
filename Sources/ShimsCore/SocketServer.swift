import Foundation

/// Identifies one connection. Never reused, unlike a file descriptor.
public typealias ClientID = Int

/// Listens on a Unix socket and turns the bytes of each client into messages.
/// All state belongs to `queue`; the callbacks run on it too.
public final class SocketServer: @unchecked Sendable {
    public var onMessage: ((Message, ClientID) -> Void)?
    /// Called once for every client that is gone, whichever side closed it.
    public var onDisconnect: ((ClientID) -> Void)?

    private final class Client {
        let fd: Int32
        let source: DispatchSourceRead
        var decoder = FrameDecoder()

        init(fd: Int32, source: DispatchSourceRead) {
            self.fd = fd
            self.source = source
        }
    }

    private static let sendTimeoutMs: Int32 = 2_000

    private let path: String
    private let queue = DispatchQueue(label: "dev.niveri.DarwinShims.server", qos: .userInteractive)
    private var listener: DispatchSourceRead?
    private var clients: [ClientID: Client] = [:]
    private var nextID: ClientID = 1

    public init(path: String = ShimPaths.socket) {
        self.path = path
    }

    /// Replaces a socket file left at `path` and starts listening. Returns false on failure.
    @discardableResult
    public func start() -> Bool {
        queue.sync { listen() }
    }

    /// Removes the socket file first: a client that sees its connection close
    /// may bind a new socket at the same path right away.
    public func stop() {
        queue.sync {
            guard let listener else { return }
            unlink(path)
            listener.cancel()
            self.listener = nil
            for client in clients.values { client.source.cancel() }
            clients.removeAll()
        }
    }

    /// Sends a message, and closes the connection afterwards if `close` is set.
    public func send(_ message: Message, to id: ClientID, close: Bool = false) {
        let frame = Wire.encode(message)
        queue.async { [self] in
            guard let client = clients[id] else { return }
            let sent = frame.map { write($0, to: client.fd) } ?? false
            if close || !sent { disconnect(id) }
        }
    }

    private func listen() -> Bool {
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return fail("socket") }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL, 0) | O_NONBLOCK)
        guard UnixSocket.withAddress(path, { bind(fd, $0, $1) }) == 0 else {
            Darwin.close(fd)
            return fail("bind")
        }
        chmod(path, 0o600)
        guard Darwin.listen(fd, SOMAXCONN) == 0 else {
            Darwin.close(fd)
            return fail("listen")
        }
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.acceptClients(on: fd) }
        source.setCancelHandler { Darwin.close(fd) }
        source.resume()
        listener = source
        return true
    }

    private func fail(_ call: String) -> Bool {
        print("SocketServer: \(call) failed for \(path): \(String(cString: strerror(errno)))")
        return false
    }

    private func acceptClients(on listenerFd: Int32) {
        while true {
            let fd = accept(listenerFd, nil, nil)
            guard fd >= 0 else { return }
            UnixSocket.disableSigpipe(fd)
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL, 0) | O_NONBLOCK)

            let id = nextID
            nextID += 1
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            clients[id] = Client(fd: fd, source: source)
            source.setEventHandler { [weak self] in self?.readFrom(id) }
            // Only here: closing earlier would free the number while the source still uses it
            source.setCancelHandler { Darwin.close(fd) }
            source.resume()
        }
    }

    private func readFrom(_ id: ClientID) {
        guard let client = clients[id] else { return }
        var chunk = [UInt8](repeating: 0, count: 65_536)
        while true {
            let count = read(client.fd, &chunk, chunk.count)
            if count > 0 {
                guard let messages = try? client.decoder.append(Data(chunk[0..<count])) else {
                    return disconnect(id)
                }
                for message in messages { onMessage?(message, id) }
            } else if count < 0 && errno == EINTR {
                continue
            } else if count < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) {
                return
            } else {
                return disconnect(id)
            }
        }
    }

    private func write(_ frame: Data, to fd: Int32) -> Bool {
        frame.withUnsafeBytes { raw in
            var sent = 0
            while sent < raw.count {
                let n = Darwin.write(fd, raw.baseAddress! + sent, raw.count - sent)
                if n > 0 {
                    sent += n
                } else if errno == EAGAIN || errno == EWOULDBLOCK {
                    // A client that stopped reading must not block the others for long
                    var waiting = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                    guard poll(&waiting, 1, Self.sendTimeoutMs) > 0 else { return false }
                } else if errno != EINTR {
                    return false
                }
            }
            return true
        }
    }

    private func disconnect(_ id: ClientID) {
        guard let client = clients.removeValue(forKey: id) else { return }
        client.source.cancel()
        onDisconnect?(id)
    }
}
