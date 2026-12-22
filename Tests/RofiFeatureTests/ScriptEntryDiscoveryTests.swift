import Foundation
import Testing
@testable import RofiFeature

@Suite final class ScriptEntryDiscoveryTests {
    private let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("shims-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    @Test func readsLauncherJSON() throws {
        let entriesFile = root.appendingPathComponent("launcher.json")
        let entriesJSON = """
        {
          "entries": [
            {
              "id": "toggle-vpn",
              "name": "Toggle VPN",
              "subtitle": "Work VPN",
              "keywords": ["vpn", "office"],
              "icon": "network",
              "exec": ["/bin/echo", "vpn"]
            },
            {
              "id": "manage-lights",
              "name": "Manage Lights",
              "subtitle": "Philips Hue",
              "keywords": ["hue", "brightness"],
              "icon": "lightbulb",
              "exec": ["/bin/echo", "lights"]
            }
          ]
        }
        """
        try entriesJSON.write(to: entriesFile, atomically: true, encoding: .utf8)
        let discovery = ScriptEntryDiscovery(manifestPath: entriesFile.path)
        let scriptItems = discovery.discoverEntries()
        #expect(scriptItems.count == 2, "Loaded 2 entries from launcher.json")
        #expect(scriptItems[0].subtitle == "Work VPN", "Parsed subtitle")
        #expect(scriptItems[0].iconPath == "network", "Parsed icon")
        #expect(scriptItems[0].scriptExec == ["/bin/echo", "vpn"], "Parsed exec argv")
    }
}
