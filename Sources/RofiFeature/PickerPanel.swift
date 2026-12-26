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
        // The window server draws a dark line around its shadow. The picker has its own
        self.hasShadow = false
        self.titleVisibility = .hidden
        self.titlebarAppearsTransparent = true
        self.isMovableByWindowBackground = false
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
            if let forwardedEvent = SessionManager.shared.handleKeyEvent(event) {
                super.sendEvent(forwardedEvent)
            }
            return
        }
        super.sendEvent(event)
    }
}
