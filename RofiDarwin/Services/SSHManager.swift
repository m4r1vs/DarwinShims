import Foundation
import AppKit

public final class SSHManager {
    public static let shared = SSHManager()

    private init() {}

    public func loadHosts() -> [RofiItem] {
        var hosts: [String] = []
        var seen = Set<String>()

        // 1. Parse ~/.ssh/config
        let configPath = NSHomeDirectory() + "/.ssh/config"
        if let configContent = try? String(contentsOfFile: configPath, encoding: .utf8) {
            let lines = configContent.components(separatedBy: "\n")
            for line in lines {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.lowercased().hasPrefix("host ") {
                    let parts = trimmed.components(separatedBy: .whitespaces)
                    for token in parts.dropFirst() {
                        let h = token.trimmingCharacters(in: .whitespaces)
                        if !h.isEmpty && !h.contains("*") && !h.contains("?") && !h.hasPrefix("#") {
                            if seen.insert(h).inserted {
                                hosts.append(h)
                            }
                        }
                    }
                }
            }
        }

        // 2. Parse ~/.ssh/known_hosts
        let knownHostsPath = NSHomeDirectory() + "/.ssh/known_hosts"
        if let knownContent = try? String(contentsOfFile: knownHostsPath, encoding: .utf8) {
            let lines = knownContent.components(separatedBy: "\n")
            for line in lines {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty, !trimmed.hasPrefix("#"), !trimmed.hasPrefix("|1|") else { continue }
                if let hostPart = trimmed.components(separatedBy: .whitespaces).first {
                    let entries = hostPart.components(separatedBy: ",")
                    for entry in entries {
                        var cleaned = entry.trimmingCharacters(in: .whitespaces)
                        if cleaned.hasPrefix("[") && cleaned.contains("]") {
                            if let closingBracket = cleaned.firstIndex(of: "]") {
                                cleaned = String(cleaned[cleaned.index(after: cleaned.startIndex)..<closingBracket])
                            }
                        }
                        if !cleaned.isEmpty && !cleaned.contains("*") && !cleaned.contains("?") {
                            if seen.insert(cleaned).inserted {
                                hosts.append(cleaned)
                            }
                        }
                    }
                }
            }
        }

        return hosts.enumerated().map { index, host in
            RofiItem(
                id: index,
                originalIndex: index,
                rawLine: host
            )
        }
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
