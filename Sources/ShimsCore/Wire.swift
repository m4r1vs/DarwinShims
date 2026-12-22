import Foundation

public typealias Message = [String: Any]

/// The wire format: a 4-byte big-endian length, then that many bytes of JSON.
/// See docs/protocol.md.
public enum Wire {
    public static let maxFrameLength = 32 * 1024 * 1024

    public static func encode(_ message: Message) -> Data? {
        guard JSONSerialization.isValidJSONObject(message),
              let json = try? JSONSerialization.data(withJSONObject: message) else { return nil }
        var length = UInt32(json.count).bigEndian
        var frame = Data(bytes: &length, count: 4)
        frame.append(json)
        return frame
    }

    static func length(of header: Data) -> Int {
        header.prefix(4).reduce(0) { $0 << 8 | Int($1) }
    }
}

/// Collects bytes from a stream and cuts them into messages.
struct FrameDecoder {
    struct FrameTooLarge: Error {}

    private var buffer = Data()

    /// Adds bytes and returns the messages they complete. Frames that are not
    /// JSON objects are skipped.
    mutating func append(_ bytes: Data) throws -> [Message] {
        buffer.append(bytes)
        var messages: [Message] = []
        while buffer.count >= 4 {
            let length = Wire.length(of: buffer)
            guard length <= Wire.maxFrameLength else { throw FrameTooLarge() }
            guard buffer.count >= 4 + length else { break }
            let payload = Data(buffer.dropFirst(4).prefix(length))
            buffer = Data(buffer.dropFirst(4 + length))
            if let message = try? JSONSerialization.jsonObject(with: payload) as? Message {
                messages.append(message)
            }
        }
        return messages
    }
}

enum UnixSocket {
    /// Calls `body` with the socket address for `path`; nil if the path is too long.
    static func withAddress<T>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = path.utf8CString
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { target in
            bytes.withUnsafeBytes { target.copyMemory(from: $0) }
        }
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }

    /// Makes writes to a closed peer fail with EPIPE instead of raising SIGPIPE.
    static func disableSigpipe(_ fd: Int32) {
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }
}
