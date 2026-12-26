import AppKit
import Testing
@testable import RofiFeature

/// Off the screen, and without touching the clipboard.
struct EditingKeysTests {
    private final class Editor: NSTextView {
        var actions: [String] = []
        override func copy(_ sender: Any?) { actions.append("copy") }
        override func cut(_ sender: Any?) { actions.append("cut") }
        override func paste(_ sender: Any?) { actions.append("paste") }
        @objc func undo(_ sender: Any?) { actions.append("undo") }
        @objc func redo(_ sender: Any?) { actions.append("redo") }
        override func didChangeText() {
            super.didChangeText()
            if let last = actions.last, ["undo", "redo"].contains(last) { actions.append("changed") }
        }
    }

    private func editor(_ text: String = "one two three") -> Editor {
        let editor = Editor(frame: NSRect(x: 0, y: 0, width: 300, height: 30))
        editor.string = text
        editor.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        return editor
    }

    private func event(_ key: String, _ flags: NSEvent.ModifierFlags, code: UInt16 = 200) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
            characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code
        )!
    }

    @Test func selectsEverything() {
        let editor = editor()
        #expect(EditingKeys.handle(event("a", .control), in: editor, isPassword: false) == nil)
        #expect(editor.selectedRange() == NSRange(location: 0, length: 13))
    }

    @Test(arguments: [NSEvent.ModifierFlags.control.rawValue, NSEvent.ModifierFlags.command.rawValue])
    func deletesTheWordBefore(flags: UInt) {
        let editor = editor()
        #expect(EditingKeys.handle(event("w", .init(rawValue: flags)), in: editor, isPassword: false) == nil)
        #expect(editor.string == "one two ")
    }

    @Test func actsAsCommand() {
        let editor = editor()
        for key in ["c", "x", "v"] {
            #expect(EditingKeys.handle(event(key, .control), in: editor, isPassword: false) == nil)
        }
        #expect(editor.actions == ["copy", "cut", "paste"])
    }

    @Test(arguments: [NSEvent.ModifierFlags.control.rawValue, NSEvent.ModifierFlags.command.rawValue])
    func undoTellsTheField(flags: UInt) {
        let editor = editor()
        let flags = NSEvent.ModifierFlags(rawValue: flags)
        #expect(EditingKeys.handle(event("z", flags), in: editor, isPassword: false) == nil)
        #expect(EditingKeys.handle(event("Z", flags.union(.shift)), in: editor, isPassword: false) == nil)
        #expect(editor.actions == ["undo", "changed", "redo", "changed"])
    }

    @Test func neverCopiesAPassword() {
        let editor = editor()
        for key in ["c", "x", "v"] {
            #expect(EditingKeys.handle(event(key, .control), in: editor, isPassword: true) == nil)
        }
        #expect(editor.actions == ["paste"])
    }

    @Test(arguments: [123, 124, 51, 117] as [UInt16])
    func goesByWord(code: UInt16) throws {
        let word = try #require(EditingKeys.handle(event("\u{7F}", .control, code: code), in: editor(), isPassword: false))
        #expect(word.keyCode == code)
        #expect(word.modifierFlags.contains(.option) && !word.modifierFlags.contains(.control))
    }

    @Test func dropsTheOtherEmacsKeys() {
        let editor = editor()
        for key in ["b", "f", "g", "i", "m", "n", "o", "p", "q", "r", "s", "t", "u"] {
            #expect(EditingKeys.handle(event(key, .control), in: editor, isPassword: false) == nil, "Ctrl+\(key)")
        }
        #expect(editor.string == "one two three" && editor.actions.isEmpty)
    }

    @Test func leavesTheRestToTheField() {
        let editor = editor()
        for (key, flags) in [("d", .control), ("a", []), ("A", .shift), ("a", .command), ("q", .command), ("a", .option)]
            as [(String, NSEvent.ModifierFlags)] {
            let event = event(key, flags)
            #expect(EditingKeys.handle(event, in: editor, isPassword: false) === event)
        }
    }

    @Test func leavesTheKeysToAnInputMethod() {
        let editor = editor()
        editor.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        let event = event("a", .control)
        #expect(EditingKeys.handle(event, in: editor, isPassword: false) === event)
    }
}
