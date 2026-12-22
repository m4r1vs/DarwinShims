import Foundation
import AppKit
import Darwin

@main
struct NewFeatureUnitTests {
    static var testCount = 0
    static var passCount = 0
    static var failCount = 0

    static func assertTrue(_ condition: Bool, _ name: String, file: String = #file, line: Int = #line) {
        testCount += 1
        if condition {
            passCount += 1
            print("  [PASS] \(name)")
        } else {
            failCount += 1
            print("  [FAIL] \(name) at \(file):\(line)")
        }
    }

    static func assertEqual<T: Equatable>(_ actual: T, _ expected: T, _ name: String, file: String = #file, line: Int = #line) {
        testCount += 1
        if actual == expected {
            passCount += 1
            print("  [PASS] \(name)")
        } else {
            failCount += 1
            print("  [FAIL] \(name) at \(file):\(line) — Expected '\(expected)', got '\(actual)'")
        }
    }

    @MainActor
    static func main() {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("rofi-unit-\(UUID().uuidString)", isDirectory: true)
        try! fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        // =====================================================================
        // SUITE 1: ClipboardManager capture, dedup, concealed exclusion, restore
        // =====================================================================
        print("\n--- SUITE 1: ClipboardManager ---")
        let clipDir = tempRoot.appendingPathComponent("clipboard", isDirectory: true)
        let pb = NSPasteboard(name: NSPasteboard.Name("rofi-darwin-test-\(UUID().uuidString)"))
        let cm = ClipboardManager(storageDir: clipDir, pasteboard: pb, maxEntries: 5)

        // 1.1 Capture text
        pb.clearContents()
        pb.setString("First copied line\nwith newline", forType: .string)
        cm.pollPasteboard()
        assertEqual(cm.entries.count, 1, "Captured first text entry")
        assertEqual(cm.entries[0].text, "First copied line\nwith newline", "Stored exact multiline text")

        // Check permissions (0700 dir, 0600 history.json)
        if let dirAttrs = try? fm.attributesOfItem(atPath: clipDir.path),
           let dirPosix = dirAttrs[.posixPermissions] as? NSNumber {
            assertEqual(dirPosix.intValue & 0o777, 0o700, "Clipboard dir has 0700 permissions")
        }
        if let fileAttrs = try? fm.attributesOfItem(atPath: cm.historyFileURL.path),
           let filePosix = fileAttrs[.posixPermissions] as? NSNumber {
            assertEqual(filePosix.intValue & 0o777, 0o600, "history.json has 0600 permissions")
        }

        // 1.2 Capture second text and verify newest-first order
        pb.clearContents()
        pb.setString("Second entry", forType: .string)
        cm.pollPasteboard()
        assertEqual(cm.entries.count, 2, "Captured second text entry")
        assertEqual(cm.entries[0].text, "Second entry", "Newest entry is at index 0")

        // 1.3 Deduplication promotes existing text entry to top
        pb.clearContents()
        pb.setString("First copied line\nwith newline", forType: .string)
        cm.pollPasteboard()
        assertEqual(cm.entries.count, 2, "Duplicate text did not increase entry count")
        assertEqual(cm.entries[0].text, "First copied line\nwith newline", "Re-copied entry promoted to top")

        // 1.4 Concealed / transient pasteboard types are excluded
        for excludedType in ClipboardManager.excludedPasteboardTypes {
            pb.clearContents()
            let item = NSPasteboardItem()
            item.setString("SUPER_SECRET_PASSWORD_\(excludedType)", forType: .string)
            item.setData(Data([1]), forType: NSPasteboard.PasteboardType(excludedType))
            pb.writeObjects([item])
            cm.pollPasteboard()
        }
        assertEqual(cm.entries.count, 2, "All concealed/transient entries were excluded")
        assertTrue(!cm.entries.contains(where: { ($0.text ?? "").contains("SUPER_SECRET") }), "No secret leaked into history")

        // 1.5 Image capture (1x1 PNG) + SHA-256 dedup
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 8,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!
        let pngData = rep.representation(using: .png, properties: [:])!
        pb.clearContents()
        pb.setData(pngData, forType: .png)
        cm.pollPasteboard()
        assertEqual(cm.entries.count, 3, "Captured PNG image entry")
        assertEqual(cm.entries[0].kind, .image, "Top entry is image")
        assertEqual(cm.entries[0].imageWidth, 16, "Image width is 16")
        assertEqual(cm.entries[0].imageHeight, 8, "Image height is 8")
        let savedImgPath = cm.imagesDir.appendingPathComponent(cm.entries[0].imageFileName!).path
        assertTrue(fm.fileExists(atPath: savedImgPath), "Image PNG saved on disk")

        // Re-copy same image -> deduplicated by SHA-256
        pb.clearContents()
        pb.setData(pngData, forType: .png)
        cm.pollPasteboard()
        assertEqual(cm.entries.count, 3, "Duplicate image deduplicated by SHA-256")

        // 1.6 toRofiItems formatting
        let rofiItems = cm.toRofiItems()
        assertEqual(rofiItems.count, 3, "toRofiItems returns 3 items")
        assertEqual(rofiItems[0].displayText, "Image 16×8", "Image item title formatted as Image W×H")
        assertEqual(rofiItems[0].iconPath, savedImgPath, "Image item iconPath points to saved PNG")
        assertEqual(rofiItems[1].displayText, "First copied line with newline", "Multiline text flattened to single-line preview")
        assertEqual(rofiItems[1].subtitle, "just now", "Relative age subtitle populated")

        // 1.7 Multi-select text restore & self-write suppression
        let id1 = cm.entries[1].id
        let id2 = cm.entries[2].id
        let restoredMulti = cm.restoreEntries(ids: [id1, id2])
        assertEqual(restoredMulti, "First copied line\nwith newline\nSecond entry", "Multi-select restore joins text with newline")
        assertEqual(pb.string(forType: .string), "First copied line\nwith newline\nSecond entry", "NSPasteboard updated with joined text")
        cm.pollPasteboard()
        assertEqual(cm.entries.count, 3, "Self-write suppressed on pollPasteboard()")

        // 1.8 Image restore
        let imgId = cm.entries[0].id
        _ = cm.restoreEntries(ids: [imgId])
        assertTrue(pb.data(forType: .png) == pngData, "Image restored onto NSPasteboard as PNG")
        cm.pollPasteboard()
        assertEqual(cm.entries.count, 3, "Self-write of restored image suppressed")

        // 1.9 Max entries eviction prunes old image file
        for i in 0..<6 {
            cm.captureText("Evictor text #\(i)")
        }
        assertEqual(cm.entries.count, 5, "History capped at maxEntries (5)")
        assertTrue(!fm.fileExists(atPath: savedImgPath), "Evicted image PNG pruned from disk")

        // 1.10 Reload from disk preserves history
        let cm2 = ClipboardManager(storageDir: clipDir, pasteboard: pb, maxEntries: 5)
        assertEqual(cm2.entries.count, 5, "Reloaded 5 entries from persisted history.json")
        assertEqual(cm2.entries[0].text, "Evictor text #5", "Persisted newest entry matches")

        // =====================================================================
        // SUITE 2: ScriptRunner Pipe Deadlock & Directives (>100KB stdout+stderr)
        // =====================================================================
        print("\n--- SUITE 2: ScriptRunner Pipe Deadlock & Directives ---")
        let bigScript = tempRoot.appendingPathComponent("big_output.sh")
        let bigScriptContent = """
        #!/bin/sh
        printf '\\0prompt\\037Big Script\\n'
        printf '\\0data\\037state:42\\n'
        printf '\\0message\\037Status OK\\n'
        printf '\\0theme\\037entry { placeholder: "Filter big..."; }\\n'
        printf '\\0keep-selection\\037true\\n'
        printf 'Header Row\\0nonselectable\\037true\\n'
        i=0
        while [ "$i" -lt 2500 ]; do
          printf 'Row %04d — %s\\0info\\037id:%d\\n' "$i" "0123456789abcdef0123456789abcdef0123456789abcdef" "$i"
          if [ $((i % 20)) -eq 0 ]; then
            printf 'stderr log chunk %04d 0123456789abcdef0123456789abcdef\\n' "$i" >&2
          fi
          i=$((i + 1))
        done
        """
        try! bigScriptContent.write(to: bigScript, atomically: true, encoding: .utf8)
        chmod(bigScript.path, 0o755)

        let bigRes = ScriptRunner.run(scriptPath: bigScript.path, rofiRetv: 0)
        assertEqual(bigRes.exitCode, 0, "Big >100KB script exited 0 without pipe deadlock")
        assertTrue(bigRes.stdout.utf8.count > 100_000, "Captured >100KB stdout (\(bigRes.stdout.utf8.count) bytes)")
        assertEqual(bigRes.promptDirective, "Big Script", "Parsed \\0prompt directive")
        assertEqual(bigRes.dataDirective, "state:42", "Parsed \\0data directive")
        assertEqual(bigRes.messageDirective, "Status OK", "Parsed \\0message directive")
        assertEqual(bigRes.keepSelectionDirective, true, "Parsed \\0keep-selection directive")
        assertEqual(bigRes.themeDirectives.count, 1, "Parsed \\0theme directive")
        assertEqual(bigRes.items.count, 2501, "Parsed all 2501 items without losing lines")
        assertTrue(bigRes.items[0].isNonSelectable, "Parsed per-item \\0nonselectable\\x1ftrue")
        assertEqual(bigRes.items[1].info, "id:0", "Parsed per-item \\0info")

        // =====================================================================
        // SUITE 3: ThemeStrParser element-text font size
        // =====================================================================
        print("\n--- SUITE 3: ThemeStrParser Emoji Theme ---")
        let emojiTheme = """
        listview { columns: 10; lines: 7; }
        element-icon { enabled: false; }
        element-text { enabled: true; font: "Apple Color Emoji 26"; horizontal-align: 0.5; }
        """
        let parsedEmoji = ThemeStrParser.parse(themeStr: emojiTheme)
        assertEqual(parsedEmoji.columns, 10, "Emoji theme columns == 10")
        assertEqual(parsedEmoji.iconEnabled, false, "Emoji theme iconEnabled == false")
        assertEqual(parsedEmoji.elementTextEnabled, true, "Emoji theme elementTextEnabled == true")
        assertEqual(parsedEmoji.elementTextFontSize, 26, "Emoji theme elementTextFontSize == 26")

        // =====================================================================
        // SUITE 4: AppDiscovery (LSUIElement filtering + nested ~/Applications)
        // =====================================================================
        print("\n--- SUITE 4: AppDiscovery Filtering & Nested Discovery ---")
        let apps = AppDiscovery.shared.discoverApplications(forceRefresh: true)
        let appNamesLower = Set(apps.map { $0.displayText.lowercased() })
        assertTrue(!appNamesLower.contains("rofidarwin"), "LSUIElement RofiDarwin.app is excluded")
        assertTrue(!appNamesLower.contains("menubarcompat"), "LSUIElement MenubarCompat.app is excluded")
        assertTrue(!appNamesLower.contains("claude code url handler"), "LSBackgroundOnly app is excluded")
        let finderApp = apps.first { $0.displayText.lowercased() == "finder" }
        assertTrue(finderApp != nil, "Discovered Finder.app from /System/Library/CoreServices/Finder.app")
        assertEqual(finderApp?.appBundlePath, "/System/Library/CoreServices/Finder.app", "Finder bundle path points to CoreServices/Finder.app")
        if let finderPath = finderApp?.appBundlePath {
            let finderIcon = AppDiscovery.shared.icon(forBundlePath: finderPath)
            assertTrue(finderIcon.size.width > 0 && finderIcon.size.height > 0, "Loaded native NSWorkspace icon for Finder")
        }
        if fm.fileExists(atPath: "/System/Library/CoreServices/Applications/Keychain Access.app") {
            assertTrue(appNamesLower.contains("keychain access"), "Found /System/Library/CoreServices/Applications/Keychain Access.app")
        }
        let homeManagerApps = NSHomeDirectory() + "/Applications/Home Manager Apps"
        if fm.fileExists(atPath: homeManagerApps + "/Obsidian.app") {
            assertTrue(appNamesLower.contains("obsidian"), "Found ~/Applications/Home Manager Apps/Obsidian.app")
        }
        if fm.fileExists(atPath: homeManagerApps + "/Ghostty.app") {
            assertTrue(appNamesLower.contains("ghostty"), "Found ~/Applications/Home Manager Apps/Ghostty.app")
        }
        if let firstApp = apps.first, let bundlePath = firstApp.appBundlePath {
            let icon = AppDiscovery.shared.icon(forBundlePath: bundlePath)
            assertTrue(icon.size.width > 0 && icon.size.height > 0, "Loaded native NSWorkspace icon for \(firstApp.displayText)")
        }

        // =====================================================================
        // SUITE 5: ScriptEntryDiscovery & PickerViewModel Ranking + Nonselectable
        // =====================================================================
        print("\n--- SUITE 5: ScriptEntryDiscovery & PickerViewModel ---")
        let entriesFile = tempRoot.appendingPathComponent("entries.json")
        let entriesJSON = """
        {
          "entries": [
            {
              "id": "toggle-netbird",
              "name": "Toggle Netbird",
              "subtitle": "Work VPN",
              "keywords": ["vpn", "meetovo"],
              "icon": "network",
              "exec": ["/bin/echo", "netbird"]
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
        try! entriesJSON.write(to: entriesFile, atomically: true, encoding: .utf8)
        let discovery = ScriptEntryDiscovery(manifestPath: entriesFile.path)
        let scriptItems = discovery.discoverEntries()
        assertEqual(scriptItems.count, 2, "Loaded 2 entries from entries.json")
        assertEqual(scriptItems[0].subtitle, "Work VPN", "Parsed subtitle")
        assertEqual(scriptItems[0].iconPath, "network", "Parsed icon")
        assertEqual(scriptItems[0].scriptExec, ["/bin/echo", "netbird"], "Parsed exec argv")

        // PickerViewModel ranking: prefix > substring > subtitle > meta
        let vm = PickerViewModel()
        vm.configure(args: ["-mesg", "Initial banner", "-kb-custom-1", "Alt+r"])
        assertEqual(vm.message, "Initial banner", "Parsed -mesg flag")

        let rankItems = [
            RofiItem(id: 0, originalIndex: 0, rawLine: "My Tool", subtitle: "other", meta: "zen browser"),
            RofiItem(id: 1, originalIndex: 1, rawLine: "Another", subtitle: "zen helper"),
            RofiItem(id: 2, originalIndex: 2, rawLine: "Cozen App"),
            RofiItem(id: 3, originalIndex: 3, rawLine: "Zen Browser")
        ]
        vm.setItems(rankItems)
        vm.searchText = "zen"
        assertEqual(vm.filteredItems.map(\.displayText), ["Zen Browser", "Cozen App", "Another", "My Tool"], "Ranking puts prefix > substring > subtitle > meta")

        // Nonselectable skipping
        let nonSelItems = [
            RofiItem(id: 0, originalIndex: 0, rawLine: "Section Header\0nonselectable\u{1F}true"),
            RofiItem(id: 1, originalIndex: 1, rawLine: "Action One"),
            RofiItem(id: 2, originalIndex: 2, rawLine: "Divider\0nonselectable\u{1F}true"),
            RofiItem(id: 3, originalIndex: 3, rawLine: "Action Two")
        ]
        vm.searchText = ""
        vm.setItems(nonSelItems)
        assertEqual(vm.selectedIndex, 1, "Initial selection skips nonselectable row 0")
        vm.moveSelection(delta: 1)
        assertEqual(vm.selectedIndex, 3, "Moving down skips nonselectable row 2")
        vm.moveSelection(delta: 1)
        assertEqual(vm.selectedIndex, 1, "Wrapping down skips nonselectable row 0")
        vm.moveSelection(delta: -1)
        assertEqual(vm.selectedIndex, 3, "Wrapping up skips nonselectable row 2 and 0")

        print("\n=======================================================")
        print("New Feature Unit Tests Complete: \(testCount) tests, \(passCount) passed, \(failCount) failed")
        print("=======================================================")
        if failCount > 0 {
            exit(1)
        }
        exit(0)
    }
}
