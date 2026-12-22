import Foundation

/// Takes over the clipboard history and pins of RofiDarwin, the app this one replaced.
public enum StateMigration {
    public static func run() {
        guard ProcessInfo.processInfo.environment["DARWIN_SHIMS_STATE_DIR"] == nil else { return }
        copyIfNeeded(
            from: ShimPaths.applicationSupport.appendingPathComponent("RofiDarwin", isDirectory: true),
            to: ShimPaths.stateDirectory
        )
    }

    /// Copies `source` to `destination` unless `destination` exists. The source
    /// stays, so going back to the old app loses nothing.
    @discardableResult
    static func copyIfNeeded(from source: URL, to destination: URL) -> Bool {
        let files = FileManager.default
        guard files.fileExists(atPath: source.path), !files.fileExists(atPath: destination.path) else {
            return false
        }
        // Copy beside the destination and rename, so an interrupted copy is never taken for the real one
        let partial = destination.deletingLastPathComponent()
            .appendingPathComponent(".\(destination.lastPathComponent).migrating", isDirectory: true)
        do {
            try? files.removeItem(at: partial)
            try files.copyItem(at: source, to: partial)
            try files.moveItem(at: partial, to: destination)
            return true
        } catch {
            try? files.removeItem(at: partial)
            print("StateMigration: could not copy \(source.path): \(error)")
            return false
        }
    }
}
