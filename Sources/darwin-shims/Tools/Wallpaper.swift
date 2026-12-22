import Foundation

/// Sets one image on every Space and display and keeps "Show on all Spaces" on.
///
/// Every public way (NSWorkspace, System Events) sets the image on the active
/// Space only and turns that setting off. So this edits WallpaperAgent's store
/// and restarts the agent, which reads it only when it starts. If the agent
/// does not keep the change, the old store is restored and the exit status is
/// 1, so the caller can fall back to AppleScript.
enum Wallpaper {
    private static let store = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent("Library/Application Support/com.apple.wallpaper/Store/Index.plist")
    private static let backup = store.deletingLastPathComponent().appendingPathComponent("Index.plist.rofi-wallpaper.bak")
    private static let settleSeconds = 0.75
    private static let timeoutSeconds = 8.0

    static func run(path: String) -> Never {
        guard let resolved = realpath((path as NSString).expandingTildeInPath, nil) else {
            fail("set-wallpaper: no such file: \(path)", code: 2)
        }
        let image = String(cString: resolved)
        free(resolved)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: image, isDirectory: &isDirectory), !isDirectory.boolValue else {
            fail("set-wallpaper: not a file: \(image)", code: 2)
        }
        guard let original = try? Data(contentsOf: store) else {
            fail("set-wallpaper: missing store: \(store.path)")
        }
        guard let current = WallpaperStore(data: original) else {
            fail("set-wallpaper: cannot read store: \(store.path)")
        }

        do {
            let new = try current.showingEverywhere(image, now: Date()).encoded()
            try original.write(to: backup)
            try new.write(to: store, options: .atomic)
        } catch {
            fail("set-wallpaper: cannot write store: \(error)")
        }
        restartAgent()
        if let result = try? Data(contentsOf: store), WallpaperStore(data: result)?.shows(image) == true {
            exit(0)
        }

        try? original.write(to: store, options: .atomic)
        restartAgent()
        fail("set-wallpaper: WallpaperAgent rejected the store, restored the backup")
    }

    /// Restarts WallpaperAgent and waits until it stops changing the store.
    private static func restartAgent() {
        run("/usr/bin/killall", "WallpaperAgent")
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        var lastModified = modificationDate
        var lastChange = Date()
        while Date() < deadline {
            usleep(100_000)
            let modified = modificationDate
            if modified != lastModified {
                lastModified = modified
                lastChange = Date()
            } else if Date().timeIntervalSince(lastChange) >= settleSeconds,
                      run("/usr/bin/pgrep", "-x", "WallpaperAgent") == 0 {
                return
            }
        }
    }

    private static var modificationDate: Date? {
        try? FileManager.default.attributesOfItem(atPath: store.path)[.modificationDate] as? Date
    }

    @discardableResult
    private static func run(_ program: String, _ arguments: String...) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return -1 }
        process.waitUntilExit()
        return process.terminationStatus
    }
}
