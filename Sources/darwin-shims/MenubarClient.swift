import Foundation
import Darwin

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

    if let envApp = ProcessInfo.processInfo.environment["MENUBAR_COMPAT_APP"] {
        candidatePaths.append(envApp)
    }

    let binUrl = URL(fileURLWithPath: CommandLine.arguments[0]).standardized
    let dir = binUrl.deletingLastPathComponent()
    candidatePaths.append(dir.appendingPathComponent("MenubarCompat.app").path)
    candidatePaths.append(dir.deletingLastPathComponent().appendingPathComponent("Applications/MenubarCompat.app").path)
    candidatePaths.append(dir.deletingLastPathComponent().appendingPathComponent("build/MenubarCompat.app").path)
    candidatePaths.append("/Users/mn/Projects/MenubarCompat/build/MenubarCompat.app")
    candidatePaths.append("/Applications/MenubarCompat.app")
    candidatePaths.append(NSHomeDirectory() + "/Applications/MenubarCompat.app")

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
        p.arguments = ["-g", "-a", "MenubarCompat"]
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

func printUsage() {
    print("""
    MenubarCompat - macOS Waybar-compatible status bar daemon & CLI
    Usage:
      menubar-compat status              Show active menubar items and state
      menubar-compat signal <N>          Refresh items listening to signal N
      menubar-compat refresh [module]    Refresh a specific module or all modules
      menubar-compat reload              Reload ~/.config/menubar-compat/config.json
    """)
}

func main() {
    signal(SIGPIPE, SIG_IGN)
    let args = Array(CommandLine.arguments.dropFirst())

    if args.contains("-h") || args.contains("--help") || args.contains("help") {
        printUsage()
        exit(0)
    }
    if args.contains("-v") || args.contains("--version") || args.contains("version") {
        print("MenubarCompat 0.1.0")
        exit(0)
    }

    var requestPayload: [String: Any] = ["command": "status"]
    if let first = args.first {
        switch first {
        case "signal":
            guard args.count >= 2, let sig = Int(args[1]) else {
                FileHandle.standardError.write(Data("Error: 'signal' requires an integer signal number\n".utf8))
                exit(1)
            }
            requestPayload = ["command": "signal", "signal": sig]
        case "refresh":
            if args.count >= 2 {
                requestPayload = ["command": "refresh", "module": args[1]]
            } else {
                requestPayload = ["command": "refresh"]
            }
        case "reload":
            requestPayload = ["command": "reload"]
        case "status":
            requestPayload = ["command": "status"]
        default:
            FileHandle.standardError.write(Data("Error: Unknown command '\(first)'\n".utf8))
            printUsage()
            exit(1)
        }
    }

    let uid = getuid()
    let socketPath = "/tmp/menubar-compat-\(uid).sock"

    var clientFd = connectToSocket(path: socketPath)
    if clientFd == nil {
        autoSpawnDaemon()
        let startTime = Date()
        while Date().timeIntervalSince(startTime) < 3.0 {
            usleep(10_000)
            if let fd = connectToSocket(path: socketPath) {
                clientFd = fd
                break
            }
        }
    }

    guard let fd = clientFd else {
        FileHandle.standardError.write(Data("Error: Could not connect to MenubarCompat daemon at \(socketPath)\n".utf8))
        exit(1)
    }

    guard let jsonData = try? JSONSerialization.data(withJSONObject: requestPayload) else {
        close(fd)
        exit(1)
    }

    var lengthBigEndian = UInt32(jsonData.count).bigEndian
    var frameData = Data(bytes: &lengthBigEndian, count: 4)
    frameData.append(jsonData)

    guard writeAll(fd: fd, data: frameData),
          let lenData = readExact(fd: fd, count: 4) else {
        close(fd)
        exit(1)
    }

    let payloadLen = UInt32(bigEndian: lenData.withUnsafeBytes { $0.load(as: UInt32.self) })
    guard let payloadData = readExact(fd: fd, count: Int(payloadLen)) else {
        close(fd)
        exit(1)
    }

    close(fd)

    if let prettyObj = try? JSONSerialization.jsonObject(with: payloadData),
       let prettyData = try? JSONSerialization.data(withJSONObject: prettyObj, options: [.prettyPrinted, .sortedKeys]),
       let str = String(data: prettyData, encoding: .utf8) {
        print(str)
    }
}

main()
