import Darwin
import Foundation
import ShimsCore

/// Global because signal handlers cannot capture anything.
nonisolated(unsafe) private var activeSocketFd: Int32 = -1

/// Runs one rofi session: sends arguments, environment and stdin, waits for the choice.
enum RofiClient {
    private static func setupSignalHandlers() {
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

    private static func extractCompleteLines(from pending: inout Data) -> String? {
        guard let lastNewlineIdx = pending.lastIndex(of: 0x0A) else {
            return nil
        }
        let slice = pending[pending.startIndex ... lastNewlineIdx]
        let decoded = String(data: slice, encoding: .utf8) ?? String(decoding: slice, as: UTF8.self)
        pending.removeSubrange(pending.startIndex ... lastNewlineIdx)
        return decoded
    }

    private static func flushAllPending(from pending: inout Data) -> String? {
        guard !pending.isEmpty else { return nil }
        let decoded = String(data: pending, encoding: .utf8) ?? String(decoding: pending, as: UTF8.self)
        pending.removeAll(keepingCapacity: false)
        return decoded
    }

    static func run(_ args: [String]) -> Never {
        setupSignalHandlers()

        // Built-in help and version handling
        if args.contains("-version") || args.contains("--version") || args.contains("-v") {
            print("Version: 1.7.5 (DarwinShims 1.0)")
            exit(0)
        }
        if args.contains("-help") || args.contains("--help") || args.contains("-h") {
            print("DarwinShims - native macOS drop-in for rofi")
            print("Usage: rofi [-dmenu] [-p prompt] [-i] [-format i] [-password] ...")
            exit(0)
        }

        let daemon = Daemon.connect()
        let fd = daemon.fd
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
            "service": "rofi",
            "command": "session_start",
            "protocol_version": 1,
            "client_pid": getpid(),
            "args": args,
            "env": env,
            "cwd": cwd,
            "stdin": stdinText,
            "stdin_eof": isStdinEOF
        ]

        guard daemon.send(requestPayload) else {
            fail("Error: Failed to send request to DarwinShims")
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
                                    if !daemon.send(["service": "rofi", "type": "stdin_chunk", "data": chunk]) {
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
                                _ = daemon.send(["service": "rofi", "type": "stdin_chunk", "data": remaining])
                            }
                            _ = daemon.send(["service": "rofi", "type": "stdin_eof"])
                            break
                        }

                        if let chunk = extractCompleteLines(from: &streamPending), !chunk.isEmpty {
                            if !daemon.send(["service": "rofi", "type": "stdin_chunk", "data": chunk]) {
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
        guard let response = daemon.receive() else {
            // The daemon went away or a newer session took over the connection
            exit(1)
        }
        close(fd)
        activeSocketFd = -1

        if let out = response["stdout"] as? String, !out.isEmpty {
            FileHandle.standardOutput.write(Data(out.utf8))
        }
        if let err = response["stderr"] as? String, !err.isEmpty {
            FileHandle.standardError.write(Data(err.utf8))
        }
        exit(response["exit_code"] as? Int32 ?? response["exitCode"] as? Int32 ?? 0)
    }
}
