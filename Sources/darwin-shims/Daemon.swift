import Foundation
import ShimsCore

/// Reaches the resident app, starting it if it is not running.
enum Daemon {
    static func connect() -> SocketClient {
        // A few quick tries first: a busy daemon can refuse a connection for a moment
        if let client = SocketClient.connect(timeout: 0.01, interval: 3_000) { return client }
        launch()
        guard let client = SocketClient.connect(timeout: 3) else {
            fail("Error: Could not connect to DarwinShims at \(ShimPaths.socket)")
        }
        return client
    }

    private static func launch() {
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        // `open` starts the app without our environment. With an override set,
        // a new instance has to run beside one that uses the default paths
        let overrides = ProcessInfo.processInfo.environment.filter { $0.key.hasPrefix("DARWIN_SHIMS_") }
        var arguments = ["-g"]
        if !overrides.isEmpty { arguments.append("-n") }
        for (name, value) in overrides { arguments += ["--env", "\(name)=\(value)"] }
        if let app = appCandidates.first(where: { FileManager.default.fileExists(atPath: $0) }) {
            arguments.append(app)
        } else {
            arguments += ["-a", ShimPaths.appName]
        }
        open.arguments = arguments
        try? open.run()
    }

    private static var appCandidates: [String] {
        let app = "\(ShimPaths.appName).app"
        var candidates: [String] = []
        if let path = ProcessInfo.processInfo.environment["DARWIN_SHIMS_APP"] { candidates.append(path) }
        // Next to this binary's own prefix, whatever symlink it was called through
        if let binary = Bundle.main.executableURL?.resolvingSymlinksInPath() {
            let prefix = binary.deletingLastPathComponent().deletingLastPathComponent()
            candidates.append(prefix.appendingPathComponent("Applications/\(app)").path)
        }
        return candidates + ["/Applications/\(app)", NSHomeDirectory() + "/Applications/\(app)"]
    }
}
