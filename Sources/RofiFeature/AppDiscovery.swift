import Foundation
import AppKit

public final class AppDiscovery {
    public static let shared = AppDiscovery()

    private var cachedApps: [RofiItem]? = nil
    private var cachedFingerprint: String? = nil
    private let iconCache = NSCache<NSString, NSImage>()

    private let searchRoots: [(path: String, maxDepth: Int)] = [
        ("/Applications", 2),
        ("/System/Applications", 2),
        ("/System/Library/CoreServices/Applications", 2),
        (NSHomeDirectory() + "/Applications", 2),
        ("/Applications/Nix Apps", 2)
    ]

    private let explicitAppBundles: [String] = [
        "/System/Library/CoreServices/Finder.app"
    ]

    private init() {
        iconCache.countLimit = 256
    }

    public func discoverApplications(forceRefresh: Bool = false) -> [RofiItem] {
        let fingerprint = computeDirectoryFingerprint()
        if !forceRefresh, let cached = cachedApps, cachedFingerprint == fingerprint {
            return cached
        }

        var results: [RofiItem] = []
        var seenBundlePaths = Set<String>()
        var seenAppNames = Set<String>()
        let fileManager = FileManager.default

        for root in searchRoots {
            guard fileManager.fileExists(atPath: root.path) else { continue }
            scanDirectory(
                root.path,
                maxDepth: root.maxDepth,
                currentDepth: 1,
                fileManager: fileManager,
                seenBundlePaths: &seenBundlePaths,
                seenAppNames: &seenAppNames,
                results: &results
            )
        }

        for bundlePath in explicitAppBundles {
            guard fileManager.fileExists(atPath: bundlePath) else { continue }
            registerAppBundle(
                at: bundlePath,
                fileName: (bundlePath as NSString).lastPathComponent,
                seenBundlePaths: &seenBundlePaths,
                seenAppNames: &seenAppNames,
                results: &results
            )
        }

        results.sort { $0.displayText.localizedCaseInsensitiveCompare($1.displayText) == .orderedAscending }
        let reindexed = results.enumerated().map { idx, item in
            item.withIndex(idx)
        }

        cachedApps = reindexed
        cachedFingerprint = fingerprint
        return reindexed
    }

    public func icon(forBundlePath bundlePath: String) -> NSImage {
        let key = bundlePath as NSString
        if let cached = iconCache.object(forKey: key) {
            return cached
        }
        let img = NSWorkspace.shared.icon(forFile: bundlePath)
        iconCache.setObject(img, forKey: key)
        return img
    }

    public func launchApplication(bundlePath: String) {
        let url = URL(fileURLWithPath: bundlePath)
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, error in
            if let error = error {
                print("Failed to launch application at \(bundlePath): \(error)")
            }
        }
    }

    private func scanDirectory(
        _ dirPath: String,
        maxDepth: Int,
        currentDepth: Int,
        fileManager: FileManager,
        seenBundlePaths: inout Set<String>,
        seenAppNames: inout Set<String>,
        results: inout [RofiItem]
    ) {
        guard let contents = try? fileManager.contentsOfDirectory(atPath: dirPath) else { return }

        for entry in contents {
            if entry.hasPrefix(".") { continue }
            let fullPath = (dirPath as NSString).appendingPathComponent(entry)

            if entry.hasSuffix(".app") {
                // Never descend into .app bundles
                registerAppBundle(
                    at: fullPath,
                    fileName: entry,
                    seenBundlePaths: &seenBundlePaths,
                    seenAppNames: &seenAppNames,
                    results: &results
                )
            } else if currentDepth < maxDepth {
                var isDir: ObjCBool = false
                if fileManager.fileExists(atPath: fullPath, isDirectory: &isDir), isDir.boolValue {
                    scanDirectory(
                        fullPath,
                        maxDepth: maxDepth,
                        currentDepth: currentDepth + 1,
                        fileManager: fileManager,
                        seenBundlePaths: &seenBundlePaths,
                        seenAppNames: &seenAppNames,
                        results: &results
                    )
                }
            }
        }
    }

    private func registerAppBundle(
        at fullPath: String,
        fileName: String,
        seenBundlePaths: inout Set<String>,
        seenAppNames: inout Set<String>,
        results: inout [RofiItem]
    ) {
        let resolvedPath = URL(fileURLWithPath: fullPath).resolvingSymlinksInPath().path
        if seenBundlePaths.contains(fullPath) || seenBundlePaths.contains(resolvedPath) {
            return
        }
        if isBackgroundOrAccessoryApp(bundlePath: fullPath) {
            return
        }

        let name = extractAppName(bundlePath: fullPath, fileName: fileName)
        guard seenAppNames.insert(name.lowercased()).inserted else { return }
        seenBundlePaths.insert(fullPath)
        seenBundlePaths.insert(resolvedPath)

        let idx = results.count
        let rofiItem = RofiItem(
            id: idx,
            originalIndex: idx,
            rawLine: name,
            isApplication: true,
            appBundlePath: fullPath
        )
        results.append(rofiItem)
    }

    private func computeDirectoryFingerprint() -> String {
        let fileManager = FileManager.default
        var parts: [String] = []

        for root in searchRoots {
            guard fileManager.fileExists(atPath: root.path) else {
                parts.append("\(root.path):missing")
                continue
            }
            let rootMtime = modificationTimestamp(forPath: root.path, fileManager: fileManager)
            parts.append("\(root.path):\(rootMtime)")

            if root.maxDepth > 1, let contents = try? fileManager.contentsOfDirectory(atPath: root.path) {
                for entry in contents.sorted() where !entry.hasPrefix(".") && !entry.hasSuffix(".app") {
                    let subPath = (root.path as NSString).appendingPathComponent(entry)
                    var isDir: ObjCBool = false
                    if fileManager.fileExists(atPath: subPath, isDirectory: &isDir), isDir.boolValue {
                        let subMtime = modificationTimestamp(forPath: subPath, fileManager: fileManager)
                        parts.append("\(subPath):\(subMtime)")
                    }
                }
            }
        }

        for bundlePath in explicitAppBundles {
            guard fileManager.fileExists(atPath: bundlePath) else {
                parts.append("\(bundlePath):missing")
                continue
            }
            let bundleMtime = modificationTimestamp(forPath: bundlePath, fileManager: fileManager)
            parts.append("\(bundlePath):\(bundleMtime)")
        }

        return parts.joined(separator: "|")
    }

    private func modificationTimestamp(forPath path: String, fileManager: FileManager) -> TimeInterval {
        guard let attrs = try? fileManager.attributesOfItem(atPath: path),
              let date = attrs[.modificationDate] as? Date else {
            return 0
        }
        return date.timeIntervalSince1970
    }

    private func isBackgroundOrAccessoryApp(bundlePath: String) -> Bool {
        let infoPlistPath = (bundlePath as NSString).appendingPathComponent("Contents/Info.plist")
        guard let dict = NSDictionary(contentsOfFile: infoPlistPath) else {
            return false
        }
        if isTruthyPlistValue(dict["LSUIElement"]) || isTruthyPlistValue(dict["LSBackgroundOnly"]) {
            return true
        }
        return false
    }

    private func isTruthyPlistValue(_ value: Any?) -> Bool {
        if let boolVal = value as? Bool {
            return boolVal
        }
        if let numVal = value as? NSNumber {
            return numVal.boolValue
        }
        if let strVal = value as? String {
            let normalized = strVal.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return normalized == "true" || normalized == "1" || normalized == "yes"
        }
        return false
    }

    private func extractAppName(bundlePath: String, fileName: String) -> String {
        let infoPlistPath = (bundlePath as NSString).appendingPathComponent("Contents/Info.plist")
        if let dict = NSDictionary(contentsOfFile: infoPlistPath) {
            if let displayName = dict["CFBundleDisplayName"] as? String, !displayName.isEmpty {
                return displayName
            }
            if let bundleName = dict["CFBundleName"] as? String, !bundleName.isEmpty {
                return bundleName
            }
        }
        return (fileName as NSString).deletingPathExtension
    }
}
