import Foundation
import ShimsCore

/// The picker: rofi sessions, clipboard history and menu bar search.
public final class RofiService: ShimService {
    public let name = "rofi"
    private let server: SocketServer
    private var sessions: SessionManager { .shared }

    public init(server: SocketServer) {
        self.server = server
    }

    public func start() {
        Typography.registerBundledFonts()
        // Touching the session manager builds the hidden panel, so the first picker opens at once
        sessions.sendResponseCallback = { [server] client, response in
            server.send(response, to: client)
        }
        startClipboardIfConfigured()
    }

    public func stop() {
        ClipboardManager.shared.stopMonitoring()
    }

    public func handle(_ message: Message, from client: ClientID) {
        if message["command"] as? String == "session_start" {
            startClipboardIfConfigured()
            sessions.startSession(
                client: client,
                args: message["args"] as? [String] ?? [],
                env: message["env"] as? [String: String] ?? [:],
                cwd: message["cwd"] as? String ?? "",
                stdinText: message["stdin"] as? String ?? "",
                stdinEOF: message["stdin_eof"] as? Bool ?? true
            )
        } else if message["type"] as? String == "stdin_chunk" {
            sessions.appendStdin(client: client, chunk: message["data"] as? String ?? "")
        } else if message["type"] as? String == "stdin_eof" {
            sessions.finishStdin(client: client)
        } else if message["command"] as? String == "test_action" || message["test_action"] != nil {
            server.send(testAction(message), to: client)
        }
    }

    public func clientDisconnected(_ client: ClientID) {
        sessions.handleClientDisconnect(client: client)
    }

    /// Recording the clipboard is opt-in: it runs only where a launcher config exists.
    private func startClipboardIfConfigured() {
        guard FileManager.default.fileExists(atPath: ShimPaths.launcherConfig) else { return }
        ClipboardManager.shared.startMonitoring()
    }

    /// Lets tests read and drive the picker without the keyboard.
    private func testAction(_ message: Message) -> Message {
        let action = message["action"] as? String ?? message["test_action"] as? String ?? ""
        switch action {
        case "get_state":
            return sessions.getState()
        case "send_key":
            return sessions.sendKey(
                key: message["key"] as? String ?? "",
                modifiers: message["modifiers"] as? [String] ?? []
            )
        case "select_index":
            return sessions.selectIndex(message["index"] as? Int ?? 0)
        case "accept":
            return sessions.testAccept()
        case "cancel", "dismiss":
            return sessions.testCancel()
        case "type_text":
            return sessions.typeText(message["text"] as? String ?? "")
        default:
            return ["status": "error", "message": "Unknown action: \(action)"]
        }
    }
}
