import AppKit
import ShimsCore

/// Commands for the app itself.
final class AppService: ShimService {
    let name = "app"
    private let server: SocketServer

    init(server: SocketServer) {
        self.server = server
    }

    func start() {}
    func stop() {}

    func handle(_ message: Message, from client: ClientID) {
        guard message["command"] as? String == "quit" else {
            server.send(["status": "error", "message": "Unknown command"], to: client, close: true)
            return
        }
        // No reply: the connection closes once the socket is free
        NSApp.terminate(nil)
    }

    /// Asks an instance that already owns the socket to quit and waits for it.
    /// The newest one wins, so the launchd agent takes over from an instance
    /// that the CLI started.
    static func replaceRunningInstance() {
        guard let running = SocketClient() else { return }
        defer { running.close() }
        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(running.fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        guard running.send(["service": "app", "command": "quit"]) else { return }
        _ = running.receive()
    }
}
