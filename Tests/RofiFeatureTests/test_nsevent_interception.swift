import AppKit
import Foundation

// Test harness for AppKit NSEvent interception in SessionManager

@MainActor
func createKeyEvent(keyCode: UInt16, characters: String, flags: NSEvent.ModifierFlags) -> NSEvent {
    return NSEvent.keyEvent(
        with: .keyDown,
        location: .zero,
        modifierFlags: flags,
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
func runNSEventTests() {
    print("--- Starting NSEvent AppKit Event Interception Tests ---")
    let sm = SessionManager.shared
    sm.startSession(
        clientFd: 999,
        args: ["-dmenu"],
        env: [:],
        cwd: "/tmp",
        stdinText: "Row 0\nRow 1\nRow 2\nRow 3\nRow 4\nRow 5\nRow 6\nRow 7\nRow 8\nRow 9\n"
    )

    var passed = 0
    var total = 0

    func assertNil(_ event: NSEvent?, _ name: String) {
        total += 1
        if event == nil {
            passed += 1
            print("  [PASS] \(name) -> consumed (nil)")
        } else {
            print("  [FAIL] \(name) -> NOT consumed! Returned \(String(describing: event))")
            exit(1)
        }
    }

    func assertNotNil(_ event: NSEvent?, _ name: String) {
        total += 1
        if event != nil {
            passed += 1
            print("  [PASS] \(name) -> forwarded to NSTextField (non-nil)")
        } else {
            print("  [FAIL] \(name) -> incorrectly consumed as nil!")
            exit(1)
        }
    }

    // 1. Navigation down keys (must return nil)
    // Ctrl+j (keyCode 38)
    assertNil(sm.handleKeyEvent(createKeyEvent(keyCode: 38, characters: "\n", flags: [.control])), "Ctrl+j")
    assert(sm.viewModel.selectedIndex == 1, "Index must be 1")

    // Alt+j (keyCode 38)
    assertNil(sm.handleKeyEvent(createKeyEvent(keyCode: 38, characters: "∆", flags: [.option])), "Alt+j")
    assert(sm.viewModel.selectedIndex == 2, "Index must be 2")

    // Down Arrow (keyCode 125)
    assertNil(sm.handleKeyEvent(createKeyEvent(keyCode: 125, characters: "", flags: [])), "Down Arrow")
    assert(sm.viewModel.selectedIndex == 3, "Index must be 3")

    // 2. Navigation up keys (must return nil)
    // Ctrl+k (keyCode 40)
    assertNil(sm.handleKeyEvent(createKeyEvent(keyCode: 40, characters: "\u{0B}", flags: [.control])), "Ctrl+k")
    assert(sm.viewModel.selectedIndex == 2, "Index must be 2")

    // Alt+k (keyCode 40)
    assertNil(sm.handleKeyEvent(createKeyEvent(keyCode: 40, characters: "˚", flags: [.option])), "Alt+k")
    assert(sm.viewModel.selectedIndex == 1, "Index must be 1")

    // Up Arrow (keyCode 126)
    assertNil(sm.handleKeyEvent(createKeyEvent(keyCode: 126, characters: "", flags: [])), "Up Arrow")
    assert(sm.viewModel.selectedIndex == 0, "Index must be 0")

    // Wrapping Up at top
    assertNil(sm.handleKeyEvent(createKeyEvent(keyCode: 126, characters: "", flags: [])), "Up Arrow at Top (wrapping)")
    assert(sm.viewModel.selectedIndex == 9, "Index must wrap to 9")

    // Wrapping Down at bottom
    assertNil(sm.handleKeyEvent(createKeyEvent(keyCode: 125, characters: "", flags: [])), "Down Arrow at Bottom (wrapping)")
    assert(sm.viewModel.selectedIndex == 0, "Index must wrap to 0")

    // 3. Paging
    // Ctrl+e (keyCode 14) -> +5
    assertNil(sm.handleKeyEvent(createKeyEvent(keyCode: 14, characters: "\u{05}", flags: [.control])), "Ctrl+e")
    assert(sm.viewModel.selectedIndex == 5, "Index must be 5")

    // Alt+e (keyCode 14) -> +5
    assertNil(sm.handleKeyEvent(createKeyEvent(keyCode: 14, characters: "´", flags: [.option])), "Alt+e")
    assert(sm.viewModel.selectedIndex == 9, "Index must clamp to 9")

    // Ctrl+y (keyCode 16) -> -5
    assertNil(sm.handleKeyEvent(createKeyEvent(keyCode: 16, characters: "\u{19}", flags: [.control])), "Ctrl+y")
    assert(sm.viewModel.selectedIndex == 4, "Index must be 4")

    // Alt+y (keyCode 16) -> -5
    assertNil(sm.handleKeyEvent(createKeyEvent(keyCode: 16, characters: "¥", flags: [.option])), "Alt+y")
    assert(sm.viewModel.selectedIndex == 0, "Index must clamp to 0")

    // PageDown (keyCode 121)
    assertNil(sm.handleKeyEvent(createKeyEvent(keyCode: 121, characters: "", flags: [])), "PageDown")
    assert(sm.viewModel.selectedIndex == 5, "Index must be 5")

    // PageUp (keyCode 116)
    assertNil(sm.handleKeyEvent(createKeyEvent(keyCode: 116, characters: "", flags: [])), "PageUp")
    assert(sm.viewModel.selectedIndex == 0, "Index must be 0")

    // 4. Horizontal navigation
    // Ctrl+l (keyCode 37)
    assertNil(sm.handleKeyEvent(createKeyEvent(keyCode: 37, characters: "\u{0C}", flags: [.control])), "Ctrl+l")
    assert(sm.viewModel.selectedIndex == 1, "Index must be 1")

    // Alt+l (keyCode 37)
    assertNil(sm.handleKeyEvent(createKeyEvent(keyCode: 37, characters: "¬", flags: [.option])), "Alt+l")
    assert(sm.viewModel.selectedIndex == 2, "Index must be 2")

    // Ctrl+h (keyCode 4)
    assertNil(sm.handleKeyEvent(createKeyEvent(keyCode: 4, characters: "\u{08}", flags: [.control])), "Ctrl+h")
    assert(sm.viewModel.selectedIndex == 1, "Index must be 1")

    // Alt+h (keyCode 4)
    assertNil(sm.handleKeyEvent(createKeyEvent(keyCode: 4, characters: "˙", flags: [.option])), "Alt+h")
    assert(sm.viewModel.selectedIndex == 0, "Index must be 0")

    // In list mode, Plain Left/Right arrow must be FORWARDED to text field for cursor movement
    assertNotNil(sm.handleKeyEvent(createKeyEvent(keyCode: 124, characters: "", flags: [])), "Right Arrow in List mode (cursor)")
    assertNotNil(sm.handleKeyEvent(createKeyEvent(keyCode: 123, characters: "", flags: [])), "Left Arrow in List mode (cursor)")

    // Switch to Grid mode (columns: 4)
    sm.viewModel.columns = 4
    assertNil(sm.handleKeyEvent(createKeyEvent(keyCode: 124, characters: "", flags: [])), "Right Arrow in Grid mode")
    assert(sm.viewModel.selectedIndex == 1, "Grid index must be 1")
    assertNil(sm.handleKeyEvent(createKeyEvent(keyCode: 123, characters: "", flags: [])), "Left Arrow in Grid mode")
    assert(sm.viewModel.selectedIndex == 0, "Grid index must be 0")
    sm.viewModel.columns = 1

    // 5. Text input and Backspace (must return event)
    assertNotNil(sm.handleKeyEvent(createKeyEvent(keyCode: 0, characters: "a", flags: [])), "Typing 'a'")
    assertNotNil(sm.handleKeyEvent(createKeyEvent(keyCode: 51, characters: "\u{7F}", flags: [])), "Backspace")
    assertNotNil(sm.handleKeyEvent(createKeyEvent(keyCode: 51, characters: "\u{7F}", flags: [.shift])), "Shift+Backspace")

    // 6. Return and Escape
    assertNil(sm.handleKeyEvent(createKeyEvent(keyCode: 36, characters: "\r", flags: [])), "Return (Accept)")
    assert(!sm.viewModel.isVisible, "Session must be closed on accept")

    // Reopen and test Escape
    sm.startSession(clientFd: 999, args: ["-dmenu"], env: [:], cwd: "/tmp", stdinText: "A\nB\n")
    assertNil(sm.handleKeyEvent(createKeyEvent(keyCode: 53, characters: "\u{1B}", flags: [])), "Escape (Cancel)")
    assert(!sm.viewModel.isVisible, "Session must be closed on cancel")

    print("--- ALL \(total) AppKit NSEvent Interception Tests PASSED SUCCESSFULLY ---")
}

@main
struct TestRunner {
    @MainActor
    static func main() async {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        runNSEventTests()
    }
}

