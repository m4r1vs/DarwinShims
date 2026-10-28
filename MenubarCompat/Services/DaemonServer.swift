import Foundation
import Darwin

public final class DaemonServer {
    public static let shared = DaemonServer()

    private let serverQueue = DispatchQueue(label: "dev.niveri.MenubarCompat.server", qos: .userInteractive)
    private var serverSource: DispatchSourceRead?
    private var serverFd: Int32 = -1
    private var clients: [Int32: ClientConnection] = [:]
    private let socketPath: String

    private class ClientConnection {
        let fd: Int32
        var source: DispatchSourceRead?
        var buffer = Data()

        init(fd: Int32) {
            self.fd = fd
        }
    }

    public init() {
        let uid = getuid()
        self.socketPath = "/tmp/menubar-compat-\(uid).sock"
    }

    public func start() {
        signal(SIGPIPE, SIG_IGN)
        serverQueue.async { [weak self] in
            self?.bindAndListen()
        }
    }

    public func stop() {
        serverQueue.sync {
            serverSource?.cancel()
            serverSource = nil
            if serverFd >= 0 {
                close(serverFd)
                serverFd = -1
            }
            for (fd, client) in clients {
                client.source?.cancel()
                close(fd)
            }
            clients.removeAll()
            unlink(socketPath)
        }
    }

    private func bindAndListen() {
        unlink(socketPath)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            print("DaemonServer: Failed to create socket")
            return
        }

        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)

        let pathBytes = socketPath.utf8CString
        guard pathBytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else {
            print("DaemonServer: Socket path too long")
            close(fd)
            return
        }

        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            let rawPtr = UnsafeMutableRawPointer(ptr).assumingMemoryBound(to: CChar.self)
            for (i, byte) in pathBytes.enumerated() {
                rawPtr[i] = byte
            }
        }

        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                bind(fd, saPtr, addrLen)
            }
        }

        guard bindResult == 0 else {
            print("DaemonServer: Failed to bind socket to \(socketPath): \(errno)")
            close(fd)
            return
        }

        chmod(socketPath, 0o600)

        guard listen(fd, SOMAXCONN) == 0 else {
            print("DaemonServer: Failed to listen on socket")
            close(fd)
            return
        }

        self.serverFd = fd
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: serverQueue)
        source.setEventHandler { [weak self] in
            self?.acceptIncomingConnections()
        }
        source.setCancelHandler {
            close(fd)
        }
        source.resume()
        self.serverSource = source
    }

    private func acceptIncomingConnections() {
        while true {
            let clientFd = accept(serverFd, nil, nil)
            if clientFd < 0 {
                break
            }

            var nosigpipe: Int32 = 1
            setsockopt(clientFd, SOL_SOCKET, SO_NOSIGPIPE, &nosigpipe, socklen_t(MemoryLayout<Int32>.size))

            let flags = fcntl(clientFd, F_GETFL, 0)
            _ = fcntl(clientFd, F_SETFL, flags | O_NONBLOCK)

            let client = ClientConnection(fd: clientFd)
            let clientSource = DispatchSource.makeReadSource(fileDescriptor: clientFd, queue: serverQueue)

            clientSource.setEventHandler { [weak self, weak client] in
                guard let self = self, let client = client else { return }
                self.readClientData(client)
            }

            clientSource.setCancelHandler { [weak self] in
                self?.removeClient(fd: clientFd)
            }

            client.source = clientSource
            clients[clientFd] = client
            clientSource.resume()
        }
    }

    private func readClientData(_ client: ClientConnection) {
        var temp = [UInt8](repeating: 0, count: 8192)
        while true {
            let bytesRead = read(client.fd, &temp, temp.count)
            if bytesRead > 0 {
                client.buffer.append(temp, count: bytesRead)
                processClientBuffer(client)
            } else if bytesRead == 0 {
                disconnectClient(client.fd)
                break
            } else {
                if errno == EAGAIN || errno == EWOULDBLOCK {
                    break
                }
                disconnectClient(client.fd)
                break
            }
        }
    }

    private func processClientBuffer(_ client: ClientConnection) {
        while client.buffer.count >= 4 {
            let length = UInt32(bigEndian: client.buffer.prefix(4).withUnsafeBytes { $0.load(as: UInt32.self) })
            if length > 8 * 1024 * 1024 {
                disconnectClient(client.fd)
                return
            }
            let totalNeeded = 4 + Int(length)
            if client.buffer.count >= totalNeeded {
                let payloadData = client.buffer.subdata(in: 4 ..< totalNeeded)
                client.buffer.removeSubrange(0 ..< totalNeeded)

                if let json = try? JSONSerialization.jsonObject(with: payloadData) as? [String: Any] {
                    handleMessage(json, from: client.fd)
                }
            } else {
                break
            }
        }
    }

    private func handleMessage(_ msg: [String: Any], from clientFd: Int32) {
        let command = msg["command"] as? String ?? "status"
        let signalNumber = msg["signal"] as? Int
        let moduleId = msg["module"] as? String

        Task { @MainActor in
            var response: [String: Any] = ["status": "ok"]

            switch command {
            case "signal":
                if let sig = signalNumber {
                    let refreshed = StatusBarManager.shared.handleSignal(sig)
                    response["refreshed"] = refreshed
                } else {
                    response = ["status": "error", "message": "Missing signal number"]
                }
            case "refresh":
                let refreshed = StatusBarManager.shared.refresh(moduleId: moduleId)
                response["refreshed"] = refreshed
            case "reload":
                StatusBarManager.shared.reloadConfig()
                response = StatusBarManager.shared.getStatus()
            case "status":
                response = StatusBarManager.shared.getStatus()
            default:
                response = ["status": "error", "message": "Unknown command: \(command)"]
            }

            self.sendResponse(response, to: clientFd)
        }
    }

    public func sendResponse(_ response: [String: Any], to clientFd: Int32) {
        guard let jsonData = try? JSONSerialization.data(withJSONObject: response) else { return }
        var lengthBigEndian = UInt32(jsonData.count).bigEndian
        var fullData = Data(bytes: &lengthBigEndian, count: 4)
        fullData.append(jsonData)

        serverQueue.async { [weak self] in
            guard let self = self, self.clients[clientFd] != nil else { return }
            fullData.withUnsafeBytes { rawBuffer in
                var sent = 0
                let total = rawBuffer.count
                guard let basePtr = rawBuffer.baseAddress else { return }
                while sent < total {
                    let n = write(clientFd, basePtr.advanced(by: sent), total - sent)
                    if n <= 0 {
                        if errno == EAGAIN || errno == EWOULDBLOCK {
                            usleep(1000)
                            continue
                        }
                        break
                    }
                    sent += n
                }
                self.disconnectClient(clientFd)
            }
        }
    }

    private func disconnectClient(_ clientFd: Int32) {
        if let client = clients[clientFd] {
            client.source?.cancel()
            close(clientFd)
            clients.removeValue(forKey: clientFd)
        }
    }

    private func removeClient(fd: Int32) {
        clients.removeValue(forKey: fd)
    }
}
