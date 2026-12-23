import AppKit
import Foundation
import Testing
@testable import RofiFeature

/// Key events against the real session. These open the picker on the screen, so
/// they only run with DARWIN_SHIMS_UI_TESTS=1.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["DARWIN_SHIMS_UI_TESTS"] == "1"))
final class KeyHandlingTests {
    private let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("shims-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    private func keyEvent(keyCode: UInt16, characters: String, rawFlags: UInt) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: rawFlags),
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode
        )!
    }

    @Test func navigatesAndForwardsTyping() throws {
        let sm = SessionManager.shared
        sm.startSession(
            client: 999, args: ["-dmenu"], env: [:], cwd: "/tmp",
            stdinText: (0..<10).map { "Row \($0)\n" }.joined()
        )

        // 1. Navigation down keys (must return nil)
        // Ctrl+j (keyCode 38)
        #expect(sm.handleKeyEvent(keyEvent(keyCode: 38, characters: "\n", rawFlags: NSEvent.ModifierFlags.control.rawValue)) == nil, "Ctrl+j")
        #expect(sm.viewModel.selectedIndex == 1, "Index must be 1")

        // Alt+j (keyCode 38)
        #expect(sm.handleKeyEvent(keyEvent(keyCode: 38, characters: "∆", rawFlags: NSEvent.ModifierFlags.option.rawValue)) == nil, "Alt+j")
        #expect(sm.viewModel.selectedIndex == 2, "Index must be 2")

        // Down Arrow (keyCode 125)
        #expect(sm.handleKeyEvent(keyEvent(keyCode: 125, characters: "", rawFlags: 0)) == nil, "Down Arrow")
        #expect(sm.viewModel.selectedIndex == 3, "Index must be 3")

        // 2. Navigation up keys (must return nil)
        // Ctrl+k (keyCode 40)
        #expect(sm.handleKeyEvent(keyEvent(keyCode: 40, characters: "\u{0B}", rawFlags: NSEvent.ModifierFlags.control.rawValue)) == nil, "Ctrl+k")
        #expect(sm.viewModel.selectedIndex == 2, "Index must be 2")

        // Alt+k (keyCode 40)
        #expect(sm.handleKeyEvent(keyEvent(keyCode: 40, characters: "˚", rawFlags: NSEvent.ModifierFlags.option.rawValue)) == nil, "Alt+k")
        #expect(sm.viewModel.selectedIndex == 1, "Index must be 1")

        // Up Arrow (keyCode 126)
        #expect(sm.handleKeyEvent(keyEvent(keyCode: 126, characters: "", rawFlags: 0)) == nil, "Up Arrow")
        #expect(sm.viewModel.selectedIndex == 0, "Index must be 0")

        // Wrapping Up at top
        #expect(sm.handleKeyEvent(keyEvent(keyCode: 126, characters: "", rawFlags: 0)) == nil, "Up Arrow at Top (wrapping)")
        #expect(sm.viewModel.selectedIndex == 9, "Index must wrap to 9")

        // Wrapping Down at bottom
        #expect(sm.handleKeyEvent(keyEvent(keyCode: 125, characters: "", rawFlags: 0)) == nil, "Down Arrow at Bottom (wrapping)")
        #expect(sm.viewModel.selectedIndex == 0, "Index must wrap to 0")

        // 3. Paging
        // Ctrl+e (keyCode 14) -> +5
        #expect(sm.handleKeyEvent(keyEvent(keyCode: 14, characters: "\u{05}", rawFlags: NSEvent.ModifierFlags.control.rawValue)) == nil, "Ctrl+e")
        #expect(sm.viewModel.selectedIndex == 5, "Index must be 5")

        // Alt+e (keyCode 14) -> +5
        #expect(sm.handleKeyEvent(keyEvent(keyCode: 14, characters: "´", rawFlags: NSEvent.ModifierFlags.option.rawValue)) == nil, "Alt+e")
        #expect(sm.viewModel.selectedIndex == 9, "Index must clamp to 9")

        // Ctrl+y (keyCode 16) -> -5
        #expect(sm.handleKeyEvent(keyEvent(keyCode: 16, characters: "\u{19}", rawFlags: NSEvent.ModifierFlags.control.rawValue)) == nil, "Ctrl+y")
        #expect(sm.viewModel.selectedIndex == 4, "Index must be 4")

        // Alt+y (keyCode 16) -> -5
        #expect(sm.handleKeyEvent(keyEvent(keyCode: 16, characters: "¥", rawFlags: NSEvent.ModifierFlags.option.rawValue)) == nil, "Alt+y")
        #expect(sm.viewModel.selectedIndex == 0, "Index must clamp to 0")

        // PageDown (keyCode 121)
        #expect(sm.handleKeyEvent(keyEvent(keyCode: 121, characters: "", rawFlags: 0)) == nil, "PageDown")
        #expect(sm.viewModel.selectedIndex == 5, "Index must be 5")

        // PageUp (keyCode 116)
        #expect(sm.handleKeyEvent(keyEvent(keyCode: 116, characters: "", rawFlags: 0)) == nil, "PageUp")
        #expect(sm.viewModel.selectedIndex == 0, "Index must be 0")

        // 4. Horizontal navigation
        // Ctrl+l (keyCode 37)
        #expect(sm.handleKeyEvent(keyEvent(keyCode: 37, characters: "\u{0C}", rawFlags: NSEvent.ModifierFlags.control.rawValue)) == nil, "Ctrl+l")
        #expect(sm.viewModel.selectedIndex == 1, "Index must be 1")

        // Alt+l (keyCode 37)
        #expect(sm.handleKeyEvent(keyEvent(keyCode: 37, characters: "¬", rawFlags: NSEvent.ModifierFlags.option.rawValue)) == nil, "Alt+l")
        #expect(sm.viewModel.selectedIndex == 2, "Index must be 2")

        // Ctrl+h (keyCode 4)
        #expect(sm.handleKeyEvent(keyEvent(keyCode: 4, characters: "\u{08}", rawFlags: NSEvent.ModifierFlags.control.rawValue)) == nil, "Ctrl+h")
        #expect(sm.viewModel.selectedIndex == 1, "Index must be 1")

        // Alt+h (keyCode 4)
        #expect(sm.handleKeyEvent(keyEvent(keyCode: 4, characters: "˙", rawFlags: NSEvent.ModifierFlags.option.rawValue)) == nil, "Alt+h")
        #expect(sm.viewModel.selectedIndex == 0, "Index must be 0")

        // In list mode, Plain Left/Right arrow must be FORWARDED to text field for cursor movement
        #expect(sm.handleKeyEvent(keyEvent(keyCode: 124, characters: "", rawFlags: 0)) != nil, "Right Arrow in List mode (cursor)")
        #expect(sm.handleKeyEvent(keyEvent(keyCode: 123, characters: "", rawFlags: 0)) != nil, "Left Arrow in List mode (cursor)")

        // Switch to Grid mode (columns: 4)
        sm.viewModel.themeConfig.columns = 4
        #expect(sm.handleKeyEvent(keyEvent(keyCode: 124, characters: "", rawFlags: 0)) == nil, "Right Arrow in Grid mode")
        #expect(sm.viewModel.selectedIndex == 1, "Grid index must be 1")
        #expect(sm.handleKeyEvent(keyEvent(keyCode: 123, characters: "", rawFlags: 0)) == nil, "Left Arrow in Grid mode")
        #expect(sm.viewModel.selectedIndex == 0, "Grid index must be 0")
        sm.viewModel.themeConfig.columns = 1

        // 5. Text input and Backspace (must return event)
        #expect(sm.handleKeyEvent(keyEvent(keyCode: 0, characters: "a", rawFlags: 0)) != nil, "Typing 'a'")
        #expect(sm.handleKeyEvent(keyEvent(keyCode: 51, characters: "\u{7F}", rawFlags: 0)) != nil, "Backspace")
        #expect(sm.handleKeyEvent(keyEvent(keyCode: 51, characters: "\u{7F}", rawFlags: NSEvent.ModifierFlags.shift.rawValue)) != nil, "Shift+Backspace")

        // 6. Return and Escape
        #expect(sm.handleKeyEvent(keyEvent(keyCode: 36, characters: "\r", rawFlags: 0)) == nil, "Return (Accept)")
        #expect(!sm.viewModel.isVisible, "Session must be closed on accept")

        // Reopen and test Escape
        sm.startSession(client: 999, args: ["-dmenu"], env: [:], cwd: "/tmp", stdinText: "A\nB\n")
        #expect(sm.handleKeyEvent(keyEvent(keyCode: 53, characters: "\u{1B}", rawFlags: 0)) == nil, "Escape (Cancel)")
        #expect(!sm.viewModel.isVisible, "Session must be closed on cancel")
    }

    @Test func losingFocusCancelsOnce() async throws {
        let sm = SessionManager.shared
        let previousCallback = sm.sendResponseCallback
        defer { sm.sendResponseCallback = previousCallback }
        var results: [String] = []
        sm.sendResponseCallback = { _, message in results.append(message["status"] as? String ?? "") }

        sm.startSession(client: 999, args: ["-dmenu"], env: [:], cwd: "/tmp", stdinText: "A\nB\n")
        sm.focusLost(sincePresented: 0.1)
        sm.focusLost(sincePresented: 0.2)
        #expect(sm.isPickerActive, "Right after opening it takes the focus back")
        sm.focusLost(sincePresented: 1)
        #expect(!sm.isPickerActive)
        try await Task.sleep(for: .milliseconds(400))
        #expect(results == ["cancelled"])

        // Accepting takes the panel off the screen, which must not count as leaving
        results = []
        sm.startSession(client: 999, args: ["-dmenu"], env: [:], cwd: "/tmp", stdinText: "A\nB\n")
        sm.acceptCurrentSession()
        try await Task.sleep(for: .milliseconds(400))
        #expect(results == ["completed"])
    }

    /// A script that opens an app makes the picker lose the focus itself.
    @Test(arguments: [("", "completed"), ("echo more", "cancelled")])
    func scriptFinishesAfterLosingFocus(lastStep: String, expected: String) async throws {
        let sm = SessionManager.shared
        let previousCallback = sm.sendResponseCallback
        defer { sm.sendResponseCallback = previousCallback }
        var results: [String] = []
        sm.sendResponseCallback = { _, message in results.append(message["status"] as? String ?? "") }

        let script = root.appendingPathComponent("slow.sh")
        try "#!/bin/sh\n[ $# -eq 0 ] && { echo row; exit; }\nsleep 0.5\n\(lastStep)\n"
            .write(to: script, atomically: true, encoding: .utf8)
        chmod(script.path, 0o755)

        sm.startSession(client: 999, args: ["-show", "x", "-modi", "x:\(script.path)"], env: [:], cwd: "/tmp", stdinText: "")
        for _ in 0..<100 where !sm.isPickerActive { try await Task.sleep(for: .milliseconds(20)) }
        sm.acceptCurrentSession()
        sm.focusLost(sincePresented: 1)
        #expect(!sm.isPickerActive, "Hidden at once")
        #expect(results.isEmpty, "But the script still runs")
        for _ in 0..<100 where results.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(results == [expected])
    }

    @Test func rightCommandKPinsMenuEntries() throws {
        let sm = SessionManager.shared
        let smPinDir = root.appendingPathComponent("sm-pins", isDirectory: true)
        sm.pinStore = PinStore(storageDir: smPinDir)
        sm.loadMenuBarEntriesForTesting(sampleMenuEntries, scope: "menubar:com.adobe.Lightroom", prompt: "Lightroom")

        // Select "Edit in Adobe Photoshop…" (currently index 2)
        sm.viewModel.selectedIndex = 2
        #expect(sm.viewModel.filteredItems[sm.viewModel.selectedIndex].displayText == "Edit in Adobe Photoshop…", "Initial selection at index 2")

        // LCMD-K (NX_DEVICELCMDKEYMASK = 0x00000008) must NOT trigger pin
        let lcmdRaw = NSEvent.ModifierFlags.command.rawValue | 0x00000008
        let lcmdResult = sm.handleKeyEvent(keyEvent(keyCode: 40, characters: "k", rawFlags: lcmdRaw))
        #expect(lcmdResult != nil, "LCMD-K is NOT consumed by menubar pin shortcut")
        #expect(sm.pinStore.pinnedKeys(for: "menubar:com.adobe.Lightroom") == [], "LCMD-K did not pin item")

        // RCMD-K (NX_DEVICERCMDKEYMASK = 0x00000010) MUST pin and move item to top while keeping selection on it
        let rcmdRaw = NSEvent.ModifierFlags.command.rawValue | SessionManager.rightCommandDeviceMask
        let rcmdPinResult = sm.handleKeyEvent(keyEvent(keyCode: 40, characters: "k", rawFlags: rcmdRaw))
        #expect(rcmdPinResult == nil, "RCMD-K is consumed in menubar mode")
        #expect(sm.viewModel.filteredItems[0].displayText == "Edit in Adobe Photoshop…", "Pinned item moved to top")
        #expect(sm.viewModel.filteredItems[0].isPinned, "Item marked isPinned after RCMD-K")
        #expect(sm.viewModel.selectedIndex == 0, "Selection follows pinned item to top")
        #expect(sm.pinStore.pinnedKeys(for: "menubar:com.adobe.Lightroom") == ["Photo › Edit In › Edit in Adobe Photoshop…"], "Pin persisted in PinStore")

        // Pressing RCMD-K again unpins and restores original menu position (index 2) while keeping selection on it
        let rcmdUnpinResult = sm.handleKeyEvent(keyEvent(keyCode: 40, characters: "k", rawFlags: rcmdRaw))
        #expect(rcmdUnpinResult == nil, "Second RCMD-K is consumed")
        #expect(sm.viewModel.filteredItems[2].displayText == "Edit in Adobe Photoshop…", "Unpinned item returned to original menu order")
        #expect(!sm.viewModel.filteredItems[2].isPinned, "Item unmarked after unpin")
        #expect(sm.viewModel.selectedIndex == 2, "Selection follows unpinned item back to index 2")
        #expect(sm.pinStore.pinnedKeys(for: "menubar:com.adobe.Lightroom") == [], "Pin removed from PinStore")

        // RCMD-K in non-menubar mode (-dmenu) must NOT be consumed or pin anything
        sm.startSession(client: 999, args: ["-dmenu"], env: [:], cwd: "/tmp", stdinText: "Alpha\nBeta\n")
        sm.viewModel.selectedIndex = 1
        let dmenuRcmdResult = sm.handleKeyEvent(keyEvent(keyCode: 40, characters: "k", rawFlags: rcmdRaw))
        #expect(dmenuRcmdResult != nil, "RCMD-K is ignored outside menubar mode")
        #expect(sm.viewModel.filteredItems[0].displayText == "Alpha", "Non-menubar order unchanged")
    }
}
