import Foundation
import ApplicationServices
import CoreGraphics

public enum PasteHelper {
    public static func pasteIntoFrontmostApp(delayMs: Int = 60) {
        guard AXIsProcessTrusted() else {
            // Accessibility not granted: item stays on NSPasteboard for manual Cmd+V
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delayMs)) {
            guard let source = CGEventSource(stateID: .hidSystemState) else { return }
            let vKeyCode: CGKeyCode = 9 // 'v' virtual key code
            guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: true),
                  let keyUp = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: false) else {
                return
            }
            keyDown.flags = .maskCommand
            keyUp.flags = .maskCommand
            keyDown.post(tap: .cgAnnotatedSessionEventTap)
            keyUp.post(tap: .cgAnnotatedSessionEventTap)
        }
    }
}
