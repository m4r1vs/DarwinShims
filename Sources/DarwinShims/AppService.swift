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

    /// Whether macOS opened this copy although another one already runs. It does
    /// so on a click on a notification, if it knows the app under several paths.
    /// The CLI opens the app only when none answers, so nothing is lost by quitting.
    static var isSuperfluous: Bool {
        // launchd's own agents have their label here
        let service = ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] ?? ""
        guard service.hasPrefix("application."), let running = SocketClient() else { return false }
        running.close()
        return true
    }

    /// Asks an instance that already owns the socket to quit and waits for it.
    /// The newest one wins, so the launchd agent takes over from an instance
    /// that the CLI started.
    static func replaceRunningInstance() {
        guard let running = SocketClient() else { return }
        defer { running.close() }
        running.setReceiveTimeout(seconds: 3)
        guard running.send(["service": "app", "command": "quit"]) else { return }
        _ = running.receive()
    }
}
