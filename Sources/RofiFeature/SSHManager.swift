import Foundation
import AppKit

public final class SSHManager {
    public static let shared = SSHManager()

    private init() {}

    public func loadHosts() -> [RofiItem] {
        let directory = NSHomeDirectory() + "/.ssh/"
        let hosts = Self.hosts(
            config: (try? String(contentsOfFile: directory + "config", encoding: .utf8)) ?? "",
            knownHosts: (try? String(contentsOfFile: directory + "known_hosts", encoding: .utf8)) ?? ""
        )
        return hosts.enumerated().map { index, host in
            RofiItem(id: index, originalIndex: index, rawLine: host)
        }
    }

    /// Host names from ssh's `config` and `known_hosts`, in that order and
    /// without duplicates. Patterns and hashed entries are left out.
    static func hosts(config: String, knownHosts: String) -> [String] {
        var names: [String] = []
        for line in config.components(separatedBy: "\n") {
            let words = line.trimmingCharacters(in: .whitespaces).components(separatedBy: .whitespaces)
            guard words[0].lowercased() == "host" else { continue }
            names += words.dropFirst().filter { !$0.hasPrefix("#") }
        }
        for line in knownHosts.components(separatedBy: "\n") {
            let line = line.trimmingCharacters(in: .whitespaces)
            guard !line.hasPrefix("#"), !line.hasPrefix("|1|"),
                  let field = line.components(separatedBy: .whitespaces).first else { continue }
            for name in field.components(separatedBy: ",") {
                // [host]:port
                if name.hasPrefix("["), let end = name.firstIndex(of: "]") {
                    names.append(String(name[name.index(after: name.startIndex)..<end]))
                } else {
                    names.append(name)
                }
            }
        }
        var seen = Set<String>()
        return names.filter { !$0.isEmpty && !$0.contains("*") && !$0.contains("?") && seen.insert($0).inserted }
    }

    public func launchSSH(host: String, env: [String: String]) {
        var processEnv = ProcessInfo.processInfo.environment
        for (k, v) in env {
            processEnv[k] = v
        }

        let user = processEnv["USER"] ?? NSUserName()
        let extraPathDirs = [
            "/etc/profiles/per-user/\(user)/bin",
            "/run/current-system/sw/bin",
            "/nix/var/nix/profiles/default/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin"
        ]
        var pathParts = (processEnv["PATH"] ?? "").split(separator: ":").map(String.init)
        for dir in extraPathDirs where !pathParts.contains(dir) {
            pathParts.append(dir)
        }
        processEnv["PATH"] = pathParts.joined(separator: ":")

        let ghosttyPath = resolveGhosttyPath(pathParts: pathParts, user: user)

        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            if let binPath = ghosttyPath {
                p.executableURL = URL(fileURLWithPath: binPath)
                p.arguments = ["-e", "ssh", host]
            } else {
                p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                p.arguments = ["-a", "Ghostty", "--args", "-e", "ssh", host]
            }
            p.environment = processEnv
            p.standardInput = FileHandle.nullDevice
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            do {
                try p.run()
            } catch {
                let fallback = Process()
                fallback.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                fallback.arguments = ["-a", "Ghostty", "--args", "-e", "ssh", host]
                fallback.standardInput = FileHandle.nullDevice
                fallback.standardOutput = FileHandle.nullDevice
                fallback.standardError = FileHandle.nullDevice
                try? fallback.run()
            }
        }
    }

    private func resolveGhosttyPath(pathParts: [String], user: String) -> String? {
        let fileManager = FileManager.default
        var candidates: [String] = []
        for dir in pathParts where !dir.isEmpty {
            candidates.append((dir as NSString).appendingPathComponent("ghostty"))
        }
        candidates.append("/etc/profiles/per-user/\(user)/bin/ghostty")
        candidates.append(NSHomeDirectory() + "/Applications/Home Manager Apps/Ghostty.app/Contents/MacOS/ghostty")
        candidates.append("/Applications/Ghostty.app/Contents/MacOS/ghostty")

        for candidate in candidates {
            if fileManager.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }
}
