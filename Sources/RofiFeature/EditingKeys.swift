import AppKit

/// What Ctrl does in the input field: the same as Command, as on Linux, where macOS has the keys of
/// Emacs. Only what moves the selection comes first, see `SessionManager.handleKeyEvent`.
///
/// Hotkey daemons that make Command of Ctrl do so by the app in front. They may leave the picker out,
/// because it needs the real Ctrl for its own keys, or not have noticed yet that it is open.
enum EditingKeys {
    /// The event the field still has to get, or nil if there is nothing left to do.
    static func handle(_ event: NSEvent, in editor: NSResponder?, isPassword: Bool) -> NSEvent? {
        // The keys belong to the input method while it composes a character
        if (editor as? NSTextInputClient)?.hasMarkedText() == true { return event }

        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if key == "w", flags == .control || flags == .command {
            return perform(#selector(NSResponder.deleteWordBackward(_:)), in: editor)
        }
        if key == "z", !flags.contains(.option), flags.contains(.control) != flags.contains(.command) {
            _ = perform(Selector((flags.contains(.shift) ? "redo:" : "undo:")), in: editor)
            // Undoing tells nobody, and the picker would go on searching for the old text
            (editor as? NSTextView)?.didChangeText()
            return nil
        }
        guard flags.contains(.control), flags.isDisjoint(with: [.command, .option]) else { return event }

        // By word, as Option does: left, right, backspace and delete
        if flags == .control, [123, 124, 51, 117].contains(event.keyCode) {
            return NSEvent.keyEvent(
                with: event.type, location: event.locationInWindow,
                modifierFlags: event.modifierFlags.subtracting(.control).union(.option),
                timestamp: event.timestamp, windowNumber: event.windowNumber, context: nil,
                characters: key, charactersIgnoringModifiers: key,
                isARepeat: event.isARepeat, keyCode: event.keyCode
            )
        }

        guard key.count == 1, "a"..."z" ~= key else { return event }
        switch (key, flags) {
        // Deletes forward, as macOS has it
        case ("d", .control): return event
        case ("a", .control): return perform(#selector(NSText.selectAll(_:)), in: editor)
        case ("v", .control): return perform(#selector(NSText.paste(_:)), in: editor)
        // The menu would refuse these for a password, but it isn't asked
        case ("c", .control): return isPassword ? nil : perform(#selector(NSText.copy(_:)), in: editor)
        case ("x", .control): return isPassword ? nil : perform(#selector(NSText.cut(_:)), in: editor)
        default: return nil
        }
    }

    private static func perform(_ action: Selector, in editor: NSResponder?) -> NSEvent? {
        // Else undoing a deletion takes back what was typed before it as well
        (editor as? NSTextView)?.breakUndoCoalescing()
        editor?.tryToPerform(action, with: nil)
        return nil
    }
}
