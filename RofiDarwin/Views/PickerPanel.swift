import AppKit

public final class RofiPanel: NSPanel {
    public var onAccept: (() -> Void)?
    public var onCancel: (() -> Void)?
    public var onNavigate: ((Int) -> Void)?
    public var onPage: ((Int) -> Void)?

    public init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.isFloatingPanel = true
        self.level = .floating
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
        self.titleVisibility = .hidden
        self.titlebarAppearsTransparent = true
        self.isMovableByWindowBackground = true
        self.hidesOnDeactivate = false
    }

    public override var canBecomeKey: Bool {
        return true
    }

    public override var canBecomeMain: Bool {
        return true
    }

    public override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let isCtrl = flags.contains(.control)
            let isAlt = flags.contains(.option)
            let keyCode = event.keyCode

            // Ctrl/Alt + j or Down Arrow
            if ((isCtrl || isAlt) && keyCode == 38) || (flags.isEmpty && keyCode == 125) {
                onNavigate?(1)
                return
            }

            // Ctrl/Alt + k or Up Arrow
            if ((isCtrl || isAlt) && keyCode == 40) || (flags.isEmpty && keyCode == 126) {
                onNavigate?(-1)
                return
            }

            // Ctrl/Alt + y or PageUp
            if ((isCtrl || isAlt) && keyCode == 16) || (flags.isEmpty && keyCode == 116) {
                onPage?(-10)
                return
            }

            // Ctrl/Alt + e or PageDown
            if ((isCtrl || isAlt) && keyCode == 14) || (flags.isEmpty && keyCode == 121) {
                onPage?(10)
                return
            }

            // Return / KP_Enter
            if keyCode == 36 || keyCode == 76 {
                onAccept?()
                return
            }

            // Escape
            if keyCode == 53 {
                onCancel?()
                return
            }
        }
        super.sendEvent(event)
    }
}
