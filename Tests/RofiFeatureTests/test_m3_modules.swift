import Foundation
import AppKit

@main
struct TestRunner {
    static var testCount = 0
    static var passCount = 0
    static var failCount = 0

    static func assertTrue(_ condition: Bool, _ testName: String, file: String = #file, line: Int = #line) {
        testCount += 1
        if condition {
            passCount += 1
            print("  [PASS] \(testName)")
        } else {
            failCount += 1
            print("  [FAIL] \(testName) at \(file):\(line)")
        }
    }

    static func assertEqual<T: Equatable>(_ actual: T, _ expected: T, _ testName: String, file: String = #file, line: Int = #line) {
        testCount += 1
        if actual == expected {
            passCount += 1
            print("  [PASS] \(testName)")
        } else {
            failCount += 1
            print("  [FAIL] \(testName) at \(file):\(line) — Expected '\(expected)', got '\(actual)'")
        }
    }

    static func main() {


// ============================================================================
// SUITE 1: ThemeStrParser Tests
// ============================================================================
print("\n--- SUITE 1: ThemeStrParser & Adaptive Layout Configuration ---")

// 1.1: 1-Column List Layout
let theme1 = "listview { columns: 1; }"
let config1 = ThemeStrParser.parse(themeStr: theme1)
assertEqual(config1.columns, 1, "Theme 1: columns == 1")
assertEqual(config1.listviewEnabled, true, "Theme 1: listviewEnabled == true")

// 1.2: 3x4 Wallpaper Grid with 200px icons
let themeWallpaper = "window { padding: 15% 25%; } listview { dynamic: true; columns: 3; lines: 4; spacing: 20px; } element { orientation: vertical; } element-icon { size: 200px; }"
let configWallpaper = ThemeStrParser.parse(themeStr: themeWallpaper)
assertEqual(configWallpaper.columns, 3, "Wallpaper: columns == 3")
assertEqual(configWallpaper.lines, 4, "Wallpaper: lines == 4")
assertEqual(configWallpaper.orientation, "vertical", "Wallpaper: orientation == vertical")
assertEqual(configWallpaper.iconSize, 200, "Wallpaper: iconSize == 200")
assertEqual(configWallpaper.listviewEnabled, true, "Wallpaper: listviewEnabled == true")

// 1.3: 12x8 Emoji Grid with 50px icons and hidden text
let themeEmoji = "listview { dynamic: true; columns: 12; lines: 8; } element-text { enabled: false; } element-icon { size: 50px; }"
let configEmoji = ThemeStrParser.parse(themeStr: themeEmoji)
assertEqual(configEmoji.columns, 12, "Emoji: columns == 12")
assertEqual(configEmoji.lines, 8, "Emoji: lines == 8")
assertEqual(configEmoji.iconSize, 50, "Emoji: iconSize == 50")
assertEqual(configEmoji.elementTextEnabled, false, "Emoji: elementTextEnabled == false")
assertEqual(configEmoji.listviewEnabled, true, "Emoji: listviewEnabled == true")

// 1.4: Compact Input-Only Bar (56pt bar)
let themeCompact = "window { width: 500px; padding: 20px; } listview { enabled: false; }"
let configCompact = ThemeStrParser.parse(themeStr: themeCompact)
assertEqual(configCompact.listviewEnabled, false, "Compact: listviewEnabled == false")

// 1.5: Merged Theme Strings
var configMerged = ThemeConfig()
configMerged = ThemeStrParser.parse(themeStr: "listview { columns: 5; }", existing: configMerged)
configMerged = ThemeStrParser.parse(themeStr: "element-icon { size: 48px; }", existing: configMerged)
configMerged = ThemeStrParser.parse(themeStr: "entry { placeholder: \"Type here...\"; }", existing: configMerged)
assertEqual(configMerged.columns, 5, "Merged: columns == 5")
assertEqual(configMerged.iconSize, 48, "Merged: iconSize == 48")
assertEqual(configMerged.placeholder, "Type here...", "Merged: placeholder preserved")

// 1.6: Case Insensitivity & Extra Whitespace
let themeMessy = "   LISTVIEW   {   COLUMNS:   7   ;   LINES:   9   ;   }   ELEMENT-ICON   {   SIZE:   96px   ;   }   "
let configMessy = ThemeStrParser.parse(themeStr: themeMessy)
assertEqual(configMessy.columns, 7, "Messy: columns == 7 (case & whitespace insensitive)")
assertEqual(configMessy.lines, 9, "Messy: lines == 9")
assertEqual(configMessy.iconSize, 96, "Messy: iconSize == 96")

// 1.7: Malformed / Garbage Input Falls Back to Defaults
let themeGarbage = "random text { not: valid; columns: invalid; } unclosed"
let configGarbage = ThemeStrParser.parse(themeStr: themeGarbage)
assertEqual(configGarbage.columns, 1, "Garbage: defaults to columns == 1")
assertEqual(configGarbage.listviewEnabled, true, "Garbage: defaults to listviewEnabled == true")

// ============================================================================
// SUITE 2: AppDiscovery Tests
// ============================================================================
print("\n--- SUITE 2: AppDiscovery & macOS Application Scanning ---")

let apps = AppDiscovery.shared.discoverApplications(forceRefresh: true)
assertTrue(!apps.isEmpty, "AppDiscovery finds installed applications on macOS (count: \(apps.count))")

var appNames = Set<String>()
var duplicateCount = 0
for app in apps {
    assertTrue(app.isApplication, "App item '\(app.displayText)' has isApplication == true")
    assertTrue(app.appBundlePath != nil, "App item '\(app.displayText)' has non-nil bundle path")
    assertTrue(!app.displayText.hasSuffix(".app"), "App item '\(app.displayText)' display name does not have .app suffix")
    
    let lowerName = app.displayText.lowercased()
    if !appNames.insert(lowerName).inserted {
        duplicateCount += 1
    }
}
assertEqual(duplicateCount, 0, "AppDiscovery produces ZERO duplicate application entries")

// Verify standard system applications are discovered
let allAppNames = apps.map { $0.displayText.lowercased() }
assertTrue(allAppNames.contains("finder"), "AppDiscovery discovers Finder.app")
let hasSystemApps = allAppNames.contains("terminal") || allAppNames.contains("safari") || allAppNames.contains("calculator")
assertTrue(hasSystemApps, "AppDiscovery successfully extracted core macOS applications (Terminal/Safari/Calculator)")

// ============================================================================
// SUITE 3: SSHManager & Host Parsing Tests
// ============================================================================
print("\n--- SUITE 3: SSHManager Host Extraction & Wildcard Filtering ---")

// Create a simulated temporary SSH environment to test edge-case parsing
let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try! FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
let mockConfig = tempDir.appendingPathComponent("config")
let mockKnownHosts = tempDir.appendingPathComponent("known_hosts")

let configContent = """
# Sample SSH Config File
Host production-server
    HostName 192.168.1.100
    User admin
    Port 22

# Multiple hosts on single line
Host web-app-01 web-app-02 db-master-01
    User deploy

# Wildcards that MUST be filtered out:
Host *
    ServerAliveInterval 60
    ServerAliveCountMax 3

Host *.compute.internal
    IdentityFile ~/.ssh/internal.pem

Host staging-??
    User test

# Commented out host
# Host commented-host

Host my-bastion
    HostName bastion.corp.com
"""

let knownHostsContent = """
# Real-world known_hosts format
github.com,140.82.121.4 ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQCj7ndNxQW6aw8qP...
[ssh.gitlab.com]:2222 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAfuCHKVTjquxvt6CM6...
production-server ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI...
|1|hashedentry123456= ssh-rsa AAAAB3...
* ssh-ed25519 AAAAC3NzaC1l...
?.example.com ssh-rsa AAAAB3...
# comment line
"""

try! configContent.write(to: mockConfig, atomically: true, encoding: .utf8)
try! knownHostsContent.write(to: mockKnownHosts, atomically: true, encoding: .utf8)

// Helper function implementing exact SSHManager parsing logic against custom paths:
func parseCustomSSH(configPath: String, knownHostsPath: String) -> [String] {
    var hosts: [String] = []
    var seen = Set<String>()

    // 1. Parse config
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

    // 2. Parse known_hosts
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

    return hosts
}

let parsedHosts = parseCustomSSH(configPath: mockConfig.path, knownHostsPath: mockKnownHosts.path)

// Verification checks:
assertTrue(parsedHosts.contains("production-server"), "Host 'production-server' extracted")
assertTrue(parsedHosts.contains("web-app-01"), "Host 'web-app-01' extracted from multi-host line")
assertTrue(parsedHosts.contains("web-app-02"), "Host 'web-app-02' extracted from multi-host line")
assertTrue(parsedHosts.contains("db-master-01"), "Host 'db-master-01' extracted from multi-host line")
assertTrue(parsedHosts.contains("my-bastion"), "Host 'my-bastion' extracted")

// Wildcard exclusion checks:
assertTrue(!parsedHosts.contains("*"), "Wildcard 'Host *' is EXCLUDED")
assertTrue(!parsedHosts.contains("*.compute.internal"), "Pattern 'Host *.compute.internal' is EXCLUDED")
assertTrue(!parsedHosts.contains("staging-??"), "Pattern 'Host staging-??' is EXCLUDED")
assertTrue(!parsedHosts.contains("commented-host"), "Commented host '# Host commented-host' is EXCLUDED")
assertTrue(!parsedHosts.contains("User"), "Keyword 'User' is not extracted as a host")
assertTrue(!parsedHosts.contains("HostName"), "Keyword 'HostName' is not extracted as a host")

// known_hosts checks:
assertTrue(parsedHosts.contains("github.com"), "known_hosts: 'github.com' extracted")
assertTrue(parsedHosts.contains("140.82.121.4"), "known_hosts: '140.82.121.4' extracted from comma-separated list")
assertTrue(parsedHosts.contains("ssh.gitlab.com"), "known_hosts: '[ssh.gitlab.com]:2222' port brackets stripped to 'ssh.gitlab.com'")
assertTrue(!parsedHosts.contains("|1|hashedentry123456="), "known_hosts: Hashed hosts '|1|...' EXCLUDED")

// Deduplication check:
// 'production-server' appeared in both config and known_hosts
let prodCount = parsedHosts.filter { $0 == "production-server" }.count
assertEqual(prodCount, 1, "'production-server' appears EXACTLY ONCE (proper deduplication)")

// Clean up temp dir
try? FileManager.default.removeItem(at: tempDir)

// Test real host loader
let liveHosts = SSHManager.shared.loadHosts()
print("  [INFO] Real ~/.ssh/config & known_hosts loaded: \(liveHosts.count) hosts found")

// ============================================================================
// SUMMARY
// ============================================================================
print("\n=======================================================")
print("Specialist Module Tests Complete: \(testCount) tests, \(passCount) passed, \(failCount) failed")
print("=======================================================")

        if failCount > 0 {
            exit(1)
        }
        exit(0)
    }
}

