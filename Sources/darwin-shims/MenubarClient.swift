import Foundation
import ShimsCore

/// Sends one command to the menu bar items and prints the reply.
enum MenubarClient {
    static func run(_ arguments: [String]) -> Never {
        guard var request = request(for: arguments) else {
            fail("darwin-shims: usage: darwin-shims menubar status|signal <N>|refresh [id]|reload", code: 2)
        }
        request["service"] = "menubar"
        let daemon = Daemon.connect()
        guard daemon.send(request), let reply = daemon.receive() else {
            fail("Error: DarwinShims closed the connection")
        }
        if let json = try? JSONSerialization.data(withJSONObject: reply, options: [.prettyPrinted, .sortedKeys]) {
            print(String(decoding: json, as: UTF8.self))
        }
        exit(reply["status"] as? String == "error" ? 1 : 0)
    }

    static func request(for arguments: [String]) -> Message? {
        switch (arguments.first, arguments.count) {
        case (nil, _), ("status", 1): return ["command": "status"]
        case ("reload", 1): return ["command": "reload"]
        case ("refresh", 1): return ["command": "refresh"]
        case ("refresh", 2): return ["command": "refresh", "module": arguments[1]]
        case ("signal", 2): return Int(arguments[1]).map { ["command": "signal", "signal": $0] }
        default: return nil
        }
    }
}
