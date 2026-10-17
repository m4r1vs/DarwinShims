import Foundation
import AppKit

public final class AppDiscovery {
    public static let shared = AppDiscovery()

    private var cachedApps: [RofiItem]? = nil
    private let searchPaths = [
        "/Applications",
        "/System/Applications",
        "/System/Applications/Utilities",
        NSHomeDirectory() + "/Applications",
        "/Applications/Nix Apps"
    ]

    private init() {}

    public func discoverApplications(forceRefresh: Bool = false) -> [RofiItem] {
        if !forceRefresh, let cached = cachedApps {
            return cached
        }

        var results: [RofiItem] = []
        var seenBundlePaths = Set<String>()
        var seenAppNames = Set<String>()
        let fileManager = FileManager.default

        var currentId = 0
        for basePath in searchPaths {
            guard fileManager.fileExists(atPath: basePath) else { continue }
            guard let contents = try? fileManager.contentsOfDirectory(atPath: basePath) else { continue }

            for item in contents {
                if item.hasSuffix(".app") {
                    let fullPath = (basePath as NSString).appendingPathComponent(item)
                    if seenBundlePaths.insert(fullPath).inserted {
                        let name = extractAppName(bundlePath: fullPath, fileName: item)
                        if seenAppNames.insert(name.lowercased()).inserted {
                            let rofiItem = RofiItem(
                                id: currentId,
                                originalIndex: currentId,
                                rawLine: name,
                                isApplication: true,
                                appBundlePath: fullPath
                            )
                            results.append(rofiItem)
                            currentId += 1
                        }
                    }
                }
            }
        }

        results.sort { $0.displayText.localizedCaseInsensitiveCompare($1.displayText) == .orderedAscending }
        cachedApps = results
        return results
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
