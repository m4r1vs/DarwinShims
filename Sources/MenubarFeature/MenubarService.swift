import Foundation
import ShimsCore

/// Waybar modules as macOS menu bar items.
public final class MenubarService: ShimService {
    public let name = "menubar"
    private let server: SocketServer
    private var items: StatusBarManager { .shared }

    public init(server: SocketServer) {
        self.server = server
    }

    public func start() {
        items.start()
    }

    public func stop() {
        items.stop()
    }

    public func handle(_ message: Message, from client: ClientID) {
        server.send(reply(to: message), to: client, close: true)
    }

    private func reply(to message: Message) -> Message {
        switch message["command"] as? String ?? "status" {
        case "signal":
            guard let signal = message["signal"] as? Int else {
                return ["status": "error", "message": "Missing signal number"]
            }
            return ["status": "ok", "refreshed": items.handleSignal(signal)]
        case "refresh":
            return ["status": "ok", "refreshed": items.refresh(moduleId: message["module"] as? String)]
        case "reload":
            items.reloadConfig()
            return items.getStatus()
        case "status":
            return items.getStatus()
        case let command:
            return ["status": "error", "message": "Unknown command: \(command)"]
        }
    }
}
