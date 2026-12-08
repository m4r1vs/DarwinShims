import Foundation
import AppKit
import Darwin

@main
struct MenuBarAndPinUnitTests {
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
    static func createKeyEvent(keyCode: UInt16, characters: String, rawFlags: UInt) -> NSEvent {
        return NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: NSEvent.ModifierFlags(rawValue: rawFlags),
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: 0,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: keyCode
        )!
    }

    @MainActor
    static func main() {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("rofi-menubar-unit-\(UUID().uuidString)", isDirectory: true)
        try! fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        // =====================================================================
        // SUITE 1: PinStore persistence, ordering, scope isolation, permissions
        // =====================================================================
        print("\n--- SUITE 1: PinStore ---")
        let pinDir = tempRoot.appendingPathComponent("pins", isDirectory: true)
        let store = PinStore(storageDir: pinDir)

        assertEqual(store.pinnedKeys(for: "menubar:com.adobe.Lightroom"), [], "Empty initial pins")
        assertTrue(store.togglePin(scope: "menubar:com.adobe.Lightroom", key: "Photo › Edit In › Photoshop"), "First pin returns true")
        assertTrue(store.togglePin(scope: "menubar:com.adobe.Lightroom", key: "File › Export…"), "Second pin returns true")
        assertEqual(
            store.pinnedKeys(for: "menubar:com.adobe.Lightroom"),
            ["File › Export…", "Photo › Edit In › Photoshop"],
            "Most recently pinned item is first"
        )
        assertEqual(store.pinnedKeys(for: "menubar:com.apple.finder"), [], "Scopes are isolated per app")

        if let dirAttrs = try? fm.attributesOfItem(atPath: pinDir.path),
           let dirPosix = dirAttrs[.posixPermissions] as? NSNumber {
            assertEqual(dirPosix.intValue & 0o777, 0o700, "PinStore directory has 0700 permissions")
        }
        if let fileAttrs = try? fm.attributesOfItem(atPath: store.pinsFileURL.path),
           let filePosix = fileAttrs[.posixPermissions] as? NSNumber {
            assertEqual(filePosix.intValue & 0o777, 0o600, "pins.json has 0600 permissions")
        }

        // Reload from disk in a fresh PinStore instance
        let reloaded = PinStore(storageDir: pinDir)
        assertEqual(
            reloaded.pinnedKeys(for: "menubar:com.adobe.Lightroom"),
            ["File › Export…", "Photo › Edit In › Photoshop"],
            "Pins persist across disk reload"
        )

        // Toggle off removes entry cleanly
        assertEqual(reloaded.togglePin(scope: "menubar:com.adobe.Lightroom", key: "File › Export…"), false, "Unpin returns false")
        assertEqual(
            reloaded.pinnedKeys(for: "menubar:com.adobe.Lightroom"),
            ["Photo › Edit In › Photoshop"],
            "Remaining pin preserved after unpin"
        )

        // =====================================================================
        // SUITE 2: MenuBarManager shortcut formatting & RofiItem conversion
        // =====================================================================
        print("\n--- SUITE 2: MenuBarManager Formatting ---")
        assertEqual(MenuBarManager.formatShortcut(cmdChar: "e", cmdGlyph: nil, virtualKey: nil, modifiers: 0), "⌘E", "Default modifier adds Command")
        assertEqual(MenuBarManager.formatShortcut(cmdChar: "s", cmdGlyph: nil, virtualKey: nil, modifiers: 1), "⇧⌘S", "Shift + Command")
        assertEqual(MenuBarManager.formatShortcut(cmdChar: "p", cmdGlyph: nil, virtualKey: nil, modifiers: 7), "⌃⌥⇧⌘P", "Control + Option + Shift + Command order")
        assertEqual(MenuBarManager.formatShortcut(cmdChar: "a", cmdGlyph: nil, virtualKey: nil, modifiers: 8), "A", "NoCommand omits Command symbol")
        assertEqual(MenuBarManager.formatShortcut(cmdChar: nil, cmdGlyph: 0x0B, virtualKey: nil, modifiers: 12), "⌃↩", "Control + NoCommand + Return glyph")
        assertEqual(MenuBarManager.formatShortcut(cmdChar: nil, cmdGlyph: 0x68, virtualKey: nil, modifiers: 0), "⌘↑", "Up arrow glyph")
        assertEqual(MenuBarManager.formatShortcut(cmdChar: nil, cmdGlyph: 0x70, virtualKey: nil, modifiers: 0), "⌘F2", "Function key glyph F2")
        assertEqual(MenuBarManager.formatShortcut(cmdChar: nil, cmdGlyph: nil, virtualKey: 53, modifiers: 8), "⎋", "Virtual key fallback for Escape")
        assertEqual(MenuBarManager.formatShortcut(cmdChar: nil, cmdGlyph: nil, virtualKey: nil, modifiers: 0), nil, "Nil when no key info")

        let sampleEntries = [
            MenuBarEntry(title: "Photo Merge", parentPath: ["Photo"], shortcut: nil),
            MenuBarEntry(title: "Export…", parentPath: ["File"], shortcut: "⇧⌘E"),
            MenuBarEntry(title: "Edit in Adobe Photoshop…", parentPath: ["Photo", "Edit In"], shortcut: "⌘E"),
            MenuBarEntry(title: "New Folder", parentPath: ["File"], shortcut: "⇧⌘N")
        ]

        let converted = MenuBarManager.toRofiItems(
            entries: sampleEntries,
            pinnedKeys: ["Photo › Edit In › Edit in Adobe Photoshop…"]
        )
        assertEqual(converted.count, 4, "Converted 4 menu entries")
        assertEqual(converted[0].displayText, "Edit in Adobe Photoshop…", "Pinned entry moved to index 0")
        assertEqual(converted[0].isPinned, true, "Index 0 marked isPinned")
        assertEqual(converted[0].subtitle, "Photo › Edit In  ·  ⌘E", "Breadcrumb + shortcut subtitle")
        assertEqual(converted[1].displayText, "Photo Merge", "Unpinned items preserve original menu order")
        assertEqual(converted[1].subtitle, "Photo", "Breadcrumb without shortcut omits separator")

        // =====================================================================
        // SUITE 3: PickerViewModel pinned-first ranking during search
        // =====================================================================
        print("\n--- SUITE 3: PickerViewModel Search Ranking ---")
        let vm = PickerViewModel()
        vm.configure(prompt: "Lightroom", args: ["-show", "menubar", "-p", "Lightroom"], rawLines: [])
        vm.setItems(converted)

        // "photo" is a tier-0 prefix match on "Photo Merge" and tier-1 substring match on "Edit in Adobe Photoshop…"
        // Because "Edit in Adobe Photoshop…" is pinned, it MUST rank above "Photo Merge".
        vm.searchText = "photo"
        assertEqual(vm.filteredItems.count, 2, "Both photo-matching items returned")
        assertEqual(vm.filteredItems[0].displayText, "Edit in Adobe Photoshop…", "Pinned matching item ranks above unpinned prefix match")
        assertEqual(vm.filteredItems[1].displayText, "Photo Merge", "Unpinned prefix match follows pinned match")

        // Non-matching pinned item must NOT appear for unrelated queries
        vm.searchText = "export"
        assertEqual(vm.filteredItems.count, 1, "Only matching item returned")
        assertEqual(vm.filteredItems[0].displayText, "Export…", "Non-matching pinned item excluded")

        // Multi-token match across breadcrumb + title via meta
        vm.searchText = "file folder"
        assertEqual(vm.filteredItems.count, 1, "Multi-token search matches across breadcrumb and title")
        assertEqual(vm.filteredItems[0].displayText, "New Folder", "Matched New Folder via File + Folder")

        // =====================================================================
        // SUITE 4: SessionManager RCMD-K vs LCMD-K & menubar-only scoping
        // =====================================================================
        print("\n--- SUITE 4: SessionManager RCMD-K Pinning ---")
        let sm = SessionManager.shared
        let smPinDir = tempRoot.appendingPathComponent("sm-pins", isDirectory: true)
        sm.pinStore = PinStore(storageDir: smPinDir)
        sm.loadMenuBarEntriesForTesting(sampleEntries, scope: "menubar:com.adobe.Lightroom", prompt: "Lightroom")

        // Select "Edit in Adobe Photoshop…" (currently index 2)
        sm.viewModel.selectedIndex = 2
        assertEqual(sm.viewModel.filteredItems[sm.viewModel.selectedIndex].displayText, "Edit in Adobe Photoshop…", "Initial selection at index 2")

        // LCMD-K (NX_DEVICELCMDKEYMASK = 0x00000008) must NOT trigger pin
        let lcmdRaw = NSEvent.ModifierFlags.command.rawValue | 0x00000008
        let lcmdResult = sm.handleKeyEvent(createKeyEvent(keyCode: 40, characters: "k", rawFlags: lcmdRaw))
        assertTrue(lcmdResult != nil, "LCMD-K is NOT consumed by menubar pin shortcut")
        assertEqual(sm.pinStore.pinnedKeys(for: "menubar:com.adobe.Lightroom"), [], "LCMD-K did not pin item")

        // RCMD-K (NX_DEVICERCMDKEYMASK = 0x00000010) MUST pin and move item to top while keeping selection on it
        let rcmdRaw = NSEvent.ModifierFlags.command.rawValue | SessionManager.rightCommandDeviceMask
        let rcmdPinResult = sm.handleKeyEvent(createKeyEvent(keyCode: 40, characters: "k", rawFlags: rcmdRaw))
        assertTrue(rcmdPinResult == nil, "RCMD-K is consumed in menubar mode")
        assertEqual(sm.viewModel.filteredItems[0].displayText, "Edit in Adobe Photoshop…", "Pinned item moved to top")
        assertEqual(sm.viewModel.filteredItems[0].isPinned, true, "Item marked isPinned after RCMD-K")
        assertEqual(sm.viewModel.selectedIndex, 0, "Selection follows pinned item to top")
        assertEqual(sm.pinStore.pinnedKeys(for: "menubar:com.adobe.Lightroom"), ["Photo › Edit In › Edit in Adobe Photoshop…"], "Pin persisted in PinStore")

        // Pressing RCMD-K again unpins and restores original menu position (index 2) while keeping selection on it
        let rcmdUnpinResult = sm.handleKeyEvent(createKeyEvent(keyCode: 40, characters: "k", rawFlags: rcmdRaw))
        assertTrue(rcmdUnpinResult == nil, "Second RCMD-K is consumed")
        assertEqual(sm.viewModel.filteredItems[2].displayText, "Edit in Adobe Photoshop…", "Unpinned item returned to original menu order")
        assertEqual(sm.viewModel.filteredItems[2].isPinned, false, "Item unmarked after unpin")
        assertEqual(sm.viewModel.selectedIndex, 2, "Selection follows unpinned item back to index 2")
        assertEqual(sm.pinStore.pinnedKeys(for: "menubar:com.adobe.Lightroom"), [], "Pin removed from PinStore")

        // RCMD-K in non-menubar mode (-dmenu) must NOT be consumed or pin anything
        sm.startSession(clientFd: 999, args: ["-dmenu"], env: [:], cwd: "/tmp", stdinText: "Alpha\nBeta\n")
        sm.viewModel.selectedIndex = 1
        let dmenuRcmdResult = sm.handleKeyEvent(createKeyEvent(keyCode: 40, characters: "k", rawFlags: rcmdRaw))
        assertTrue(dmenuRcmdResult != nil, "RCMD-K is ignored outside menubar mode")
        assertEqual(sm.viewModel.filteredItems[0].displayText, "Alpha", "Non-menubar order unchanged")

        print("\n=== Results: \(passCount)/\(testCount) passed, \(failCount) failed ===")
        if failCount > 0 {
            exit(1)
        }
    }
}
