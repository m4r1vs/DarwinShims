import AppKit
import Foundation
import Testing
@testable import RofiFeature

/// Reads the applications of this Mac.
@Suite(.serialized) struct AppDiscoveryTests {
    @Test func findsApplicationsOnce() throws {
        let apps = AppDiscovery.shared.discoverApplications(forceRefresh: true)
        #expect(!apps.isEmpty, "AppDiscovery finds installed applications on macOS (count: \(apps.count))")

        var appNames = Set<String>()
        var duplicateCount = 0
        for app in apps {
            #expect(app.isApplication, "App item '\(app.displayText)' has isApplication == true")
            #expect(app.appBundlePath != nil, "App item '\(app.displayText)' has non-nil bundle path")
            #expect(!app.displayText.hasSuffix(".app"), "App item '\(app.displayText)' display name does not have .app suffix")

            let lowerName = app.displayText.lowercased()
            if !appNames.insert(lowerName).inserted {
                duplicateCount += 1
            }
        }
        #expect(duplicateCount == 0, "AppDiscovery produces ZERO duplicate application entries")

        // Verify standard system applications are discovered
        let allAppNames = apps.map { $0.displayText.lowercased() }
        #expect(allAppNames.contains("finder"), "AppDiscovery discovers Finder.app")
        let hasSystemApps = allAppNames.contains("terminal") || allAppNames.contains("safari") || allAppNames.contains("calculator")
        #expect(hasSystemApps, "AppDiscovery successfully extracted core macOS applications (Terminal/Safari/Calculator)")
    }

    @Test func looksInCoreServices() throws {
        let apps = AppDiscovery.shared.discoverApplications(forceRefresh: true)
        let appNamesLower = Set(apps.map { $0.displayText.lowercased() })
        let finderApp = apps.first { $0.displayText.lowercased() == "finder" }
        #expect(finderApp != nil, "Discovered Finder.app from /System/Library/CoreServices/Finder.app")
        #expect(finderApp?.appBundlePath == "/System/Library/CoreServices/Finder.app", "Finder bundle path points to CoreServices/Finder.app")
        if let finderPath = finderApp?.appBundlePath {
            let finderIcon = AppDiscovery.shared.icon(forBundlePath: finderPath)
            #expect(finderIcon.size.width > 0 && finderIcon.size.height > 0, "Loaded native NSWorkspace icon for Finder")
        }
        if FileManager.default.fileExists(atPath: "/System/Library/CoreServices/Applications/Keychain Access.app") {
            #expect(appNamesLower.contains("keychain access"), "Found /System/Library/CoreServices/Applications/Keychain Access.app")
        }
        if let firstApp = apps.first, let bundlePath = firstApp.appBundlePath {
            let icon = AppDiscovery.shared.icon(forBundlePath: bundlePath)
            #expect(icon.size.width > 0 && icon.size.height > 0, "Loaded native NSWorkspace icon for \(firstApp.displayText)")
        }
    }
}
