import Foundation
import Darwin

var activeSocketFd: Int32 = -1

func setupSignalHandlers() {
    signal(SIGTERM) { _ in
        if activeSocketFd >= 0 {
            close(activeSocketFd)
            activeSocketFd = -1
        }
        exit(143)
    }
    signal(SIGINT) { _ in
        if activeSocketFd >= 0 {
            close(activeSocketFd)
            activeSocketFd = -1
        }
        exit(130)
    }
    signal(SIGHUP) { _ in
        if activeSocketFd >= 0 {
            close(activeSocketFd)
            activeSocketFd = -1
        }
        exit(129)
    }
    signal(SIGPIPE, SIG_IGN)
}

func connectToSocket(path: String) -> Int32? {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }

    var nosigpipe: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &nosigpipe, socklen_t(MemoryLayout<Int32>.size))

    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)

    let pathBytes = path.utf8CString
    guard pathBytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else {
        close(fd)
        return nil
    }

    withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
        let raw = UnsafeMutableRawPointer(ptr).assumingMemoryBound(to: CChar.self)
        for (i, b) in pathBytes.enumerated() {
            raw[i] = b
        }
    }

    let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
    let res = withUnsafePointer(to: &addr) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
            connect(fd, sa, addrLen)
        }
    }

    if res == 0 {
        return fd
    } else {
        close(fd)
        return nil
    }
}

func autoSpawnDaemon() {
    var candidatePaths: [String] = []

    if let envApp = ProcessInfo.processInfo.environment["ROFI_DARWIN_APP"] {
        candidatePaths.append(envApp)
    }

    let binUrl = URL(fileURLWithPath: CommandLine.arguments[0]).standardized
    let dir = binUrl.deletingLastPathComponent()
    candidatePaths.append(dir.appendingPathComponent("RofiDarwin.app").path)
    candidatePaths.append(dir.deletingLastPathComponent().appendingPathComponent("Applications/RofiDarwin.app").path)
    candidatePaths.append(dir.deletingLastPathComponent().appendingPathComponent("build/RofiDarwin.app").path)
    candidatePaths.append("/Users/mn/Projects/RofiDarwin/build/RofiDarwin.app")
    candidatePaths.append("/Applications/RofiDarwin.app")
    candidatePaths.append(NSHomeDirectory() + "/Applications/RofiDarwin.app")

    var foundPath: String?
    for path in candidatePaths {
        if FileManager.default.fileExists(atPath: path) {
            foundPath = path
            break
        }
    }

    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    if let target = foundPath {
        p.arguments = ["-g", target]
    } else {
        p.arguments = ["-g", "-a", "RofiDarwin"]
    }
    try? p.run()
}

func writeAll(fd: Int32, data: Data) -> Bool {
    return data.withUnsafeBytes { rawBuffer in
        var sent = 0
        let total = rawBuffer.count
        guard let base = rawBuffer.baseAddress else { return false }
        while sent < total {
            let n = write(fd, base.advanced(by: sent), total - sent)
            if n <= 0 { return false }
            sent += n
        }
        return true
    }
}

func readExact(fd: Int32, count: Int) -> Data? {
    var data = Data(count: count)
    var received = 0
    while received < count {
        let n = data.withUnsafeMutableBytes { raw in
            read(fd, raw.baseAddress!.advanced(by: received), count - received)
        }
        if n <= 0 { return nil }
        received += n
    }
    return data
}

func extractCompleteLines(from pending: inout Data) -> String? {
    guard let lastNewlineIdx = pending.lastIndex(of: 0x0A) else {
        return nil
    }
    let slice = pending[pending.startIndex ... lastNewlineIdx]
    let decoded = String(data: slice, encoding: .utf8) ?? String(decoding: slice, as: UTF8.self)
    pending.removeSubrange(pending.startIndex ... lastNewlineIdx)
    return decoded
}

func flushAllPending(from pending: inout Data) -> String? {
    guard !pending.isEmpty else { return nil }
    let decoded = String(data: pending, encoding: .utf8) ?? String(decoding: pending, as: UTF8.self)
    pending.removeAll(keepingCapacity: false)
    return decoded
}

func sendJSONFrame(fd: Int32, payload: [String: Any]) -> Bool {
    guard let jsonData = try? JSONSerialization.data(withJSONObject: payload) else {
        return false
    }
    var lengthBigEndian = UInt32(jsonData.count).bigEndian
    var frameData = Data(bytes: &lengthBigEndian, count: 4)
    frameData.append(jsonData)
    return writeAll(fd: fd, data: frameData)
}

func main() {
    setupSignalHandlers()

    let args = Array(CommandLine.arguments.dropFirst())

    // Built-in help and version handling
    if args.contains("-version") || args.contains("--version") || args.contains("-v") {
        print("Version: 1.7.5 (RofiDarwin 0.1.0)")
        exit(0)
    }
    if args.contains("-help") || args.contains("--help") || args.contains("-h") {
        print("RofiDarwin - macOS Native drop-in rofi replacement")
        print("Usage: rofi [-dmenu] [-p prompt] [-i] [-format i] [-password] ...")
        exit(0)
    }

    let uid = getuid()
    let socketPath = "/tmp/rofi-\(uid).sock"

    var clientFd = connectToSocket(path: socketPath)
    if clientFd == nil {
        // Fast micro-retries before assuming daemon is dead (avoids false cold-starts during momentary socket backlog)
        for _ in 0..<3 {
            usleep(3_000) // 3ms pause
            if let fd = connectToSocket(path: socketPath) {
                clientFd = fd
                break
            }
        }
    }

    if clientFd == nil {
        autoSpawnDaemon()
        let startTime = Date()
        while Date().timeIntervalSince(startTime) < 3.0 {
            usleep(5_000) // 5ms polling interval
            if let fd = connectToSocket(path: socketPath) {
                clientFd = fd
                break
            }
        }
    }

    guard let fd = clientFd else {
        FileHandle.standardError.write(Data("Error: Could not connect to RofiDarwin daemon at \(socketPath)\n".utf8))
        exit(1)
    }

    activeSocketFd = fd

    // Gather environment
    let env = ProcessInfo.processInfo.environment
    let cwd = FileManager.default.currentDirectoryPath

    // Gather stdin if available using raw byte accumulation (split only on 0x0A boundaries)
    var stdinText = ""
    var isStdinEOF = false
    var pendingBytes = Data()
    if isatty(STDIN_FILENO) == 0 {
        let flags = fcntl(STDIN_FILENO, F_GETFL, 0)
        _ = fcntl(STDIN_FILENO, F_SETFL, flags | O_NONBLOCK)

        var pfd = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        _ = poll(&pfd, 1, 25)

        let readDeadline = Date().addingTimeInterval(0.05)
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = read(STDIN_FILENO, &buffer, buffer.count)
            if n > 0 {
                pendingBytes.append(buffer, count: n)
            } else if n == 0 {
                isStdinEOF = true
                break
            } else {
                if (errno == EAGAIN || errno == EWOULDBLOCK) && !pendingBytes.isEmpty && Date() < readDeadline {
                    var followPfd = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
                    let ret = poll(&followPfd, 1, 3)
                    if ret > 0 {
                        continue
                    }
                }
                break
            }
        }

        if isStdinEOF {
            stdinText = flushAllPending(from: &pendingBytes) ?? ""
        } else {
            stdinText = extractCompleteLines(from: &pendingBytes) ?? ""
        }
    }

    let requestPayload: [String: Any] = [
        "command": "session_start",
        "protocol_version": 1,
        "client_pid": getpid(),
        "args": args,
        "env": env,
        "cwd": cwd,
        "stdin": stdinText,
        "stdin_eof": isStdinEOF
    ]

    guard sendJSONFrame(fd: fd, payload: requestPayload) else {
        FileHandle.standardError.write(Data("Error: Failed to send request to daemon\n".utf8))
        close(fd)
        exit(1)
    }

    // If stdin is not yet at EOF, stream subsequent line-aligned UTF-8 chunks in a background queue
    if isatty(STDIN_FILENO) == 0 && !isStdinEOF {
        let initialPending = pendingBytes
        DispatchQueue.global(qos: .userInitiated).async {
            var streamPending = initialPending
            var streamBuffer = [UInt8](repeating: 0, count: 65536)
            while activeSocketFd >= 0 {
                var streamPfd = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
                let pollRet = poll(&streamPfd, 1, 50)
                if pollRet > 0 {
                    var reachedEOF = false
                    var hitError = false
                    while true {
                        let n = read(STDIN_FILENO, &streamBuffer, streamBuffer.count)
                        if n > 0 {
                            streamPending.append(streamBuffer, count: n)
                            if streamPending.count >= 65536,
                               let chunk = extractCompleteLines(from: &streamPending) {
                                if !sendJSONFrame(fd: fd, payload: ["type": "stdin_chunk", "data": chunk]) {
                                    hitError = true
                                    break
                                }
                            }
                        } else if n == 0 {
                            reachedEOF = true
                            break
                        } else {
                            if errno == EAGAIN || errno == EWOULDBLOCK {
                                break
                            }
                            hitError = true
                            break
                        }
                    }

                    if hitError {
                        break
                    }

                    if reachedEOF {
                        if let remaining = flushAllPending(from: &streamPending), !remaining.isEmpty {
                            _ = sendJSONFrame(fd: fd, payload: ["type": "stdin_chunk", "data": remaining])
                        }
                        _ = sendJSONFrame(fd: fd, payload: ["type": "stdin_eof"])
                        break
                    }

                    if let chunk = extractCompleteLines(from: &streamPending), !chunk.isEmpty {
                        if !sendJSONFrame(fd: fd, payload: ["type": "stdin_chunk", "data": chunk]) {
                            break
                        }
                    }
                } else if pollRet < 0 && errno != EINTR {
                    break
                }
            }
        }
    }

    // Read response frame
    guard let lenData = readExact(fd: fd, count: 4) else {
        // EOF from daemon or socket closed
        close(fd)
        exit(1)
    }

    let payloadLen = UInt32(bigEndian: lenData.withUnsafeBytes { $0.load(as: UInt32.self) })
    guard let payloadData = readExact(fd: fd, count: Int(payloadLen)) else {
        close(fd)
        exit(1)
    }

    close(fd)
    activeSocketFd = -1

    if let response = try? JSONSerialization.jsonObject(with: payloadData) as? [String: Any] {
        if let out = response["stdout"] as? String, !out.isEmpty {
            FileHandle.standardOutput.write(Data(out.utf8))
        }
        if let err = response["stderr"] as? String, !err.isEmpty {
            FileHandle.standardError.write(Data(err.utf8))
        }
        let exitCode = response["exit_code"] as? Int32 ?? response["exitCode"] as? Int32 ?? 0
        exit(exitCode)
    } else {
        exit(0)
    }
}

main()
