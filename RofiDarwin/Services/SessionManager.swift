import AppKit
import SwiftUI

@MainActor
public final class SessionManager {
    public static let shared = SessionManager()

    public let viewModel = PickerViewModel()
    public private(set) var panel: RofiPanel!
    public private(set) var activeClientFd: Int32?
    public var sendResponseCallback: ((Int32, [String: Any]) -> Void)?
    private var keyEventMonitor: Any?

    private init() {
        setupPanel()
        setupKeyMonitor()
    }

    public func setupPanel() {
        let contentRect = NSRect(x: 0, y: 0, width: 640, height: 420)
        panel = RofiPanel(contentRect: contentRect)
        let hostingView = NSHostingView(rootView: PickerRootView(viewModel: viewModel))
        panel.contentView = hostingView

        panel.onAccept = { [weak self] in
            Task { @MainActor in
                self?.acceptCurrentSession()
            }
        }

        panel.onCancel = { [weak self] in
            Task { @MainActor in
                self?.cancelCurrentSession()
            }
        }

        panel.onNavigate = { [weak self] delta in
            Task { @MainActor in
                self?.viewModel.moveSelection(delta: delta)
            }
        }

        panel.onPage = { [weak self] delta in
            Task { @MainActor in
                self?.viewModel.pageSelection(delta: delta)
            }
        }

        // Pre-warm the panel in memory
        panel.layoutIfNeeded()
        panel.orderOut(nil)
    }

    public func startSession(
        clientFd: Int32,
        args: [String],
        env: [String: String],
        cwd: String,
        stdinText: String
    ) {
        // If a previous session is still active on another client, cancel it
        if let prevFd = activeClientFd, prevFd != clientFd {
            sendResponse([
                "type": "session_result",
                "status": "cancelled",
                "exit_code": 1,
                "stdout": "",
                "stderr": "Session superseded by new client\n"
            ], to: prevFd)
        }

        self.activeClientFd = clientFd

        // Split stdin into raw lines
        let rawLines: [String]
        if !stdinText.isEmpty {
            rawLines = stdinText.components(separatedBy: "\n")
        } else {
            rawLines = []
        }

        viewModel.configure(prompt: "rofi", args: args, rawLines: rawLines)

        // Center on active screen
        let mouseLoc = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first { NSMouseInRect(mouseLoc, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first

        if let screen = targetScreen {
            let screenRect = screen.visibleFrame
            let panelSize = panel.frame.size
            let x = screenRect.origin.x + (screenRect.width - panelSize.width) / 2.0
            let y = screenRect.origin.y + (screenRect.height - panelSize.height) * 0.65
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        }

        panel.orderFrontRegardless()
        panel.makeKey()
        NSApp.activate(ignoringOtherApps: true)
        viewModel.isVisible = true
    }

    public func appendStdin(clientFd: Int32, chunk: String) {
        guard activeClientFd == clientFd else { return }
        let newLines = chunk.components(separatedBy: "\n")
        var currentItems = viewModel.allItems
        let startIdx = currentItems.count
        for (i, line) in newLines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .newlines)
            if !trimmed.isEmpty || !line.isEmpty {
                currentItems.append(RofiItem(id: startIdx + i, originalIndex: startIdx + i, rawLine: line, displayColumns: viewModel.displayColumns))
            }
        }
        viewModel.allItems = currentItems
        viewModel.filterItems()
    }

    public func acceptCurrentSession() {
        guard let clientFd = activeClientFd else {
            panel.orderOut(nil)
            viewModel.isVisible = false
            return
        }

        let output = viewModel.selectedOutput()
        sendResponse([
            "type": "session_result",
            "status": "completed",
            "exit_code": 0,
            "stdout": output,
            "stderr": ""
        ], to: clientFd)

        panel.orderOut(nil)
        viewModel.isVisible = false
        activeClientFd = nil
    }

    public func cancelCurrentSession() {
        if let clientFd = activeClientFd {
            sendResponse([
                "type": "session_result",
                "status": "cancelled",
                "exit_code": 1,
                "stdout": "",
                "stderr": ""
            ], to: clientFd)
        }

        panel.orderOut(nil)
        viewModel.isVisible = false
        activeClientFd = nil
    }

    public func handleClientDisconnect(clientFd: Int32) {
        if activeClientFd == clientFd {
            panel.orderOut(nil)
            viewModel.isVisible = false
            activeClientFd = nil
        }
    }

    // MARK: - Native Key Event Interception (NSEvent local monitor)

    private func setupKeyMonitor() {
        guard keyEventMonitor == nil else { return }
        keyEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, self.isPickerActive else {
                return event
            }
            return self.handleKeyEvent(event)
        }
    }

    public var isPickerActive: Bool {
        return viewModel.isVisible && panel != nil && panel.isVisible
    }

    public func handleKeyEvent(_ event: NSEvent) -> NSEvent? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let isCtrl = flags.contains(.control)
        let isAlt = flags.contains(.option)
        let isShift = flags.contains(.shift)
        let noModifiers = flags.isDisjoint(with: [.control, .option, .command])
        let keyCode = event.keyCode

        // Cancel: Escape (53)
        if keyCode == 53 {
            cancelCurrentSession()
            return nil
        }

        // Accept Entry: Return (36), KP_Enter (76)
        if (noModifiers || isShift) && (keyCode == 36 || keyCode == 76) {
            acceptCurrentSession()
            return nil
        }

        // kb-row-up: Control+k, Alt+k, Up Arrow (126)
        if ((isCtrl || isAlt) && keyCode == 40) || (noModifiers && keyCode == 126) {
            viewModel.moveSelection(delta: -1, wrap: true)
            return nil
        }

        // kb-row-down: Control+j, Alt+j, Down Arrow (125)
        if ((isCtrl || isAlt) && keyCode == 38) || (noModifiers && keyCode == 125) {
            viewModel.moveSelection(delta: 1, wrap: true)
            return nil
        }

        // kb-row-right: Control+l, Alt+l
        if (isCtrl || isAlt) && keyCode == 37 {
            viewModel.moveHorizontal(delta: 1)
            return nil
        }

        // kb-row-left: Control+h, Alt+h
        if (isCtrl || isAlt) && keyCode == 4 {
            viewModel.moveHorizontal(delta: -1)
            return nil
        }

        // Plain Left/Right arrows in multi-column grid
        if noModifiers && keyCode == 124 && (viewModel.columns > 1 || viewModel.isGridMode) {
            viewModel.moveHorizontal(delta: 1)
            return nil
        }
        if noModifiers && keyCode == 123 && (viewModel.columns > 1 || viewModel.isGridMode) {
            viewModel.moveHorizontal(delta: -1)
            return nil
        }

        // kb-page-prev: Control+y, Alt+y, PageUp (116)
        if ((isCtrl || isAlt) && keyCode == 16) || (noModifiers && keyCode == 116) {
            viewModel.pageSelection(delta: -5)
            return nil
        }

        // kb-page-next: Control+e, Alt+e, PageDown (121)
        if ((isCtrl || isAlt) && keyCode == 14) || (noModifiers && keyCode == 121) {
            viewModel.pageSelection(delta: 5)
            return nil
        }

        // kb-remove-char-back: BackSpace (51) with or without Shift
        if keyCode == 51 {
            // Forward event to search field
            return event
        }

        // Forward normal text input to search field
        return event
    }

    // MARK: - Test Control Actions

    public func getState() -> [String: Any] {
        let open = viewModel.isVisible
        return [
            "status": "ok",
            "visible": open,
            "is_open": open,
            "selected_index": open ? viewModel.selectedIndex : -1,
            "row_count": open ? viewModel.filteredItems.count : 0,
            "prompt": viewModel.prompt,
            "layout": viewModel.columns > 1 ? "grid" : "list",
            "layout_config": [
                "columns": viewModel.columns
            ],
            "selected_text": open ? viewModel.getSelectedText() : "",
            "input_text": viewModel.searchText,
            "custom_query": viewModel.searchText
        ]
    }

    public func typeText(_ text: String) -> [String: Any] {
        viewModel.searchText = text
        viewModel.filterItems()
        return getState()
    }

    public func sendKey(key: String, modifiers: [String] = []) -> [String: Any] {
        let lower = key.lowercased()
        if lower == "return" || lower == "enter" || lower == "kp_enter" {
            acceptCurrentSession()
            return getState()
        }
        if lower == "escape" || lower == "esc" {
            cancelCurrentSession()
            return getState()
        }

        // Support composite key strings like "Control+j" or "ctrl+j"
        var actualKey = key
        var actualModifiers = modifiers
        if key.contains("+") {
            let parts = key.components(separatedBy: "+")
            if parts.count >= 2 {
                actualKey = parts.last!
                actualModifiers.append(contentsOf: parts.dropLast())
            }
        }

        viewModel.handleKey(key: actualKey, modifiers: actualModifiers)
        return getState()
    }

    public func selectIndex(_ index: Int) -> [String: Any] {
        if viewModel.filteredItems.indices.contains(index) {
            viewModel.selectedIndex = index
            acceptCurrentSession()
        }
        return getState()
    }

    public func testAccept() -> [String: Any] {
        acceptCurrentSession()
        return ["status": "ok", "visible": false, "is_open": false]
    }

    public func testCancel() -> [String: Any] {
        cancelCurrentSession()
        return ["status": "ok", "visible": false, "is_open": false]
    }

    private func sendResponse(_ response: [String: Any], to clientFd: Int32) {
        sendResponseCallback?(clientFd, response)
    }
}
