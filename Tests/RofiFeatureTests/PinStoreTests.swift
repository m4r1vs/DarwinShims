import Foundation
import Testing
@testable import RofiFeature

@Suite final class PinStoreTests {
    private let root: URL
    private let fm = FileManager.default

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("shims-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    @Test func persistsPinsPerScope() throws {
        let pinDir = root.appendingPathComponent("pins", isDirectory: true)
        let store = PinStore(storageDir: pinDir)

        #expect(store.pinnedKeys(for: "menubar:com.adobe.Lightroom") == [], "Empty initial pins")
        #expect(store.togglePin(scope: "menubar:com.adobe.Lightroom", key: "Photo › Edit In › Photoshop"), "First pin returns true")
        #expect(store.togglePin(scope: "menubar:com.adobe.Lightroom", key: "File › Export…"), "Second pin returns true")
        #expect(store.pinnedKeys(for: "menubar:com.adobe.Lightroom") == ["File › Export…", "Photo › Edit In › Photoshop"], "Most recently pinned item is first")
        #expect(store.pinnedKeys(for: "menubar:com.apple.finder") == [], "Scopes are isolated per app")

        if let dirAttrs = try? fm.attributesOfItem(atPath: pinDir.path),
           let dirPosix = dirAttrs[.posixPermissions] as? NSNumber {
            #expect(dirPosix.intValue & 0o777 == 0o700, "PinStore directory has 0700 permissions")
        }
        if let fileAttrs = try? fm.attributesOfItem(atPath: store.pinsFileURL.path),
           let filePosix = fileAttrs[.posixPermissions] as? NSNumber {
            #expect(filePosix.intValue & 0o777 == 0o600, "pins.json has 0600 permissions")
        }

        // Reload from disk in a fresh PinStore instance
        let reloaded = PinStore(storageDir: pinDir)
        #expect(reloaded.pinnedKeys(for: "menubar:com.adobe.Lightroom") == ["File › Export…", "Photo › Edit In › Photoshop"], "Pins persist across disk reload")

        // Toggle off removes entry cleanly
        #expect(!reloaded.togglePin(scope: "menubar:com.adobe.Lightroom", key: "File › Export…"), "Unpin returns false")
        #expect(reloaded.pinnedKeys(for: "menubar:com.adobe.Lightroom") == ["Photo › Edit In › Photoshop"], "Remaining pin preserved after unpin")
    }
}
