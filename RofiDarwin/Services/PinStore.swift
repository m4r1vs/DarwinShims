import Foundation
import Darwin

@MainActor
public final class PinStore {
    public static let shared = PinStore()

    public let storageDir: URL
    public let pinsFileURL: URL

    /// Maps `scope` (e.g. `"menubar:com.adobe.LightroomClassicCC7"`) -> ordered pinned item keys (most recently pinned first).
    private var pinsByScope: [String: [String]] = [:]

    public init(storageDir: URL? = nil) {
        let baseDir: URL
        if let custom = storageDir {
            baseDir = custom
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support")
            baseDir = appSupport.appendingPathComponent("RofiDarwin", isDirectory: true)
        }
        self.storageDir = baseDir
        self.pinsFileURL = baseDir.appendingPathComponent("pins.json", isDirectory: false)
        loadFromDisk()
    }

    public func pinnedKeys(for scope: String) -> [String] {
        return pinsByScope[scope] ?? []
    }

    public func isPinned(scope: String, key: String) -> Bool {
        return pinsByScope[scope]?.contains(key) ?? false
    }

    /// Toggles pin state for `key` within `scope`. Returns `true` if the item is now pinned, `false` if unpinned.
    @discardableResult
    public func togglePin(scope: String, key: String) -> Bool {
        guard !scope.isEmpty, !key.isEmpty else { return false }

        var list = pinsByScope[scope] ?? []
        if let idx = list.firstIndex(of: key) {
            list.remove(at: idx)
            if list.isEmpty {
                pinsByScope.removeValue(forKey: scope)
            } else {
                pinsByScope[scope] = list
            }
            saveToDisk()
            return false
        } else {
            list.insert(key, at: 0)
            pinsByScope[scope] = list
            saveToDisk()
            return true
        }
    }

    public func reloadFromDisk() {
        loadFromDisk()
    }

    // MARK: - Persistence

    private func ensureStorageDirectory() {
        let fm = FileManager.default
        try? fm.createDirectory(at: storageDir, withIntermediateDirectories: true)
        chmod(storageDir.path, 0o700)
    }

    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: pinsFileURL) else {
            pinsByScope = [:]
            return
        }
        if let decoded = try? JSONDecoder().decode([String: [String]].self, from: data) {
            pinsByScope = decoded
        } else {
            pinsByScope = [:]
        }
    }

    private func saveToDisk() {
        ensureStorageDirectory()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(pinsByScope) else { return }
        try? writeDataAtomically(data, to: pinsFileURL, permissions: 0o600)
    }

    private func writeDataAtomically(_ data: Data, to destination: URL, permissions: mode_t) throws {
        let tmpURL = destination.deletingLastPathComponent()
            .appendingPathComponent(".\(destination.lastPathComponent).tmp.\(UUID().uuidString)")
        try data.write(to: tmpURL, options: [])
        chmod(tmpURL.path, permissions)
        if rename(tmpURL.path, destination.path) != 0 {
            let err = NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            try? FileManager.default.removeItem(at: tmpURL)
            throw err
        }
    }
}
