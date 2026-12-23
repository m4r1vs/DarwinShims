import Foundation

/// A blocking connection to the daemon, used by the CLI.
public final class SocketClient: @unchecked Sendable {
    public let fd: Int32

    public init?(path: String = ShimPaths.socket) {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        UnixSocket.disableSigpipe(fd)
        guard UnixSocket.withAddress(path, { Darwin.connect(fd, $0, $1) }) == 0 else {
            Darwin.close(fd)
            return nil
        }
        self.fd = fd
    }

    /// Retries until the daemon answers or `timeout` seconds have passed.
    public static func connect(timeout: TimeInterval, interval: useconds_t = 5_000) -> SocketClient? {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if let client = SocketClient() { return client }
            guard Date() < deadline else { return nil }
            usleep(interval)
        }
    }

    public func close() {
        Darwin.close(fd)
    }

    /// Makes `receive` give up after that many seconds; 0 waits forever.
    public func setReceiveTimeout(seconds: Int) {
        var timeout = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    }

    public func send(_ message: Message) -> Bool {
        guard let frame = Wire.encode(message) else { return false }
        return frame.withUnsafeBytes { raw in
            var sent = 0
            while sent < raw.count {
                let n = write(fd, raw.baseAddress! + sent, raw.count - sent)
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { return false }
                sent += n
            }
            return true
        }
    }

    /// Waits for one message; nil if the daemon closed the connection.
    public func receive() -> Message? {
        guard let header = read(count: 4) else { return nil }
        let length = Wire.length(of: header)
        guard length <= Wire.maxFrameLength, let payload = read(count: length) else { return nil }
        return try? JSONSerialization.jsonObject(with: payload) as? Message
    }

    private func read(count: Int) -> Data? {
        var data = Data(count: count)
        var received = 0
        while received < count {
            let n = data.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress! + received, count - received) }
            if n < 0 && errno == EINTR { continue }
            if n <= 0 { return nil }
            received += n
        }
        return data
    }
}
