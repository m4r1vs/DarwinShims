import Foundation
import ShimsCore

nonisolated public struct ScriptManifest: Codable, Sendable {
    public let entries: [ScriptEntry]
}

nonisolated public struct ScriptEntry: Codable, Sendable {
    public let id: String
    public let name: String
    public let subtitle: String?
    public let keywords: [String]?
    public let icon: String?
    public let color: String?
    public let exec: [String]
}

public final class ScriptEntryDiscovery {
    public static let shared = ScriptEntryDiscovery()

    private let defaultManifestPath: String
    private var cachedPath: String? = nil
    private var cachedMtime: TimeInterval? = nil
    private var cachedItems: [RofiItem] = []

    public init(manifestPath: String? = nil) {
        self.defaultManifestPath = manifestPath ?? ShimPaths.launcherConfig
    }

    public func discoverEntries(pathOverride: String? = nil, forceRefresh: Bool = false) -> [RofiItem] {
        let targetPath = (pathOverride?.isEmpty == false) ? pathOverride! : defaultManifestPath
        let fileManager = FileManager.default

        guard fileManager.fileExists(atPath: targetPath) else {
            cachedPath = targetPath
            cachedMtime = nil
            cachedItems = []
            return []
        }

        let currentMtime: TimeInterval
        if let attrs = try? fileManager.attributesOfItem(atPath: targetPath),
           let modDate = attrs[.modificationDate] as? Date {
            currentMtime = modDate.timeIntervalSince1970
        } else {
            currentMtime = 0
        }

        if !forceRefresh, cachedPath == targetPath, cachedMtime == currentMtime {
            return cachedItems
        }

        guard let data = try? Data(contentsOf: URL(fileURLWithPath: targetPath)),
              let manifest = try? JSONDecoder().decode(ScriptManifest.self, from: data) else {
            cachedPath = targetPath
            cachedMtime = currentMtime
            cachedItems = []
            return []
        }

        let items: [RofiItem] = manifest.entries.enumerated().compactMap { idx, entry in
            guard !entry.name.isEmpty, !entry.exec.isEmpty else { return nil }
            let metaText = entry.keywords?.joined(separator: " ")
            return RofiItem(
                id: idx,
                originalIndex: idx,
                rawLine: entry.name,
                isScriptEntry: true,
                scriptExec: entry.exec,
                subtitle: entry.subtitle,
                iconPath: entry.icon,
                iconColor: IconColor(name: entry.color),
                meta: metaText
            )
        }

        cachedPath = targetPath
        cachedMtime = currentMtime
        cachedItems = items
        return items
    }

    public func launchEntry(exec: [String], env: [String: String], cwd: String) {
        guard let first = exec.first, !first.isEmpty else { return }

        var processEnv = ProcessInfo.processInfo.environment
        for (k, v) in env {
            processEnv[k] = v
        }

        let user = processEnv["USER"] ?? NSUserName()
        let extraPaths = [
            "/etc/profiles/per-user/\(user)/bin",
            "/run/current-system/sw/bin",
            "/nix/var/nix/profiles/default/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin"
        ]
        var currentPathParts = (processEnv["PATH"] ?? "").split(separator: ":").map(String.init)
        for p in extraPaths where !currentPathParts.contains(p) {
            currentPathParts.append(p)
        }
        processEnv["PATH"] = currentPathParts.joined(separator: ":")

        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            if first.hasPrefix("/") {
                p.executableURL = URL(fileURLWithPath: first)
                p.arguments = Array(exec.dropFirst())
            } else {
                p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
                p.arguments = exec
            }
            p.environment = processEnv

            if !cwd.isEmpty, FileManager.default.fileExists(atPath: cwd) {
                p.currentDirectoryURL = URL(fileURLWithPath: cwd)
            }

            p.standardInput = FileHandle.nullDevice
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice

            do {
                try p.run()
            } catch {
                print("ScriptEntryDiscovery: Failed to launch \(exec): \(error)")
            }
        }
    }
}
