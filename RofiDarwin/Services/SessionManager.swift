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
    private var previousApp: NSRunningApplication?

    public private(set) var sessionArgs: [String] = []
    public private(set) var sessionEnv: [String: String] = [:]
    public private(set) var sessionCwd: String = ""

    private init() {
        setupPanel()
        setupKeyMonitor()
    }

    public func setupPanel() {
        let contentRect = NSRect(x: 0, y: 0, width: 640, height: 420)
        panel = RofiPanel(contentRect: contentRect)
        let hostingView = NSHostingView(rootView: PickerRootView(viewModel: viewModel))
        hostingView.sizingOptions = []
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
        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApp = front
        }
        NSApp.unhide(nil)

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
        self.sessionArgs = args
        self.sessionEnv = env
        self.sessionCwd = cwd

        let rawLines: [String]
        if !stdinText.isEmpty {
            rawLines = stdinText.components(separatedBy: "\n")
        } else {
            rawLines = []
        }

        viewModel.configure(prompt: "rofi", args: args, rawLines: rawLines)

        // Mode dispatching
        if viewModel.isSSHMode {
            let hosts = SSHManager.shared.loadHosts()
            viewModel.setItems(hosts)
        } else if viewModel.isCombiMode && viewModel.activeScriptPath == nil {
            let apps = AppDiscovery.shared.discoverApplications()
            viewModel.setItems(apps)
        } else if let script = viewModel.activeScriptPath {
            let initial = ScriptRunner.run(
                scriptPath: script,
                argument: nil,
                rofiInfo: nil,
                clientEnv: env,
                cwd: cwd
            )
            if initial.exitCode != 0 {
                sendResponse([
                    "type": "session_result",
                    "status": "cancelled",
                    "exit_code": initial.exitCode,
                    "stdout": "",
                    "stderr": initial.stderr
                ], to: clientFd)
                dismissPanel()
                return
            }
            if let pd = initial.promptDirective {
                viewModel.prompt = pd
            }
            if let ncd = initial.noCustomDirective {
                viewModel.noCustom = ncd
            }
            if let mrd = initial.markupRowsDirective {
                viewModel.markupRows = mrd
            }
            viewModel.setItems(initial.items)
        }

        updatePanelGeometry()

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
                if line.hasPrefix("\0prompt\u{1F}") {
                    let parts = line.components(separatedBy: "\u{1F}")
                    if parts.count >= 2 {
                        viewModel.prompt = parts[1]
                    }
                    continue
                }
                if line.hasPrefix("\0no-custom\u{1F}") {
                    let parts = line.components(separatedBy: "\u{1F}")
                    if parts.count >= 2 {
                        viewModel.noCustom = (parts[1].lowercased() == "true")
                    }
                    continue
                }
                if line.hasPrefix("\0markup-rows\u{1F}") {
                    let parts = line.components(separatedBy: "\u{1F}")
                    if parts.count >= 2 {
                        viewModel.markupRows = (parts[1].lowercased() == "true")
                    }
                    continue
                }
                currentItems.append(RofiItem(
                    id: startIdx + i,
                    originalIndex: startIdx + i,
                    rawLine: line,
                    displayColumns: viewModel.displayColumns
                ))
            }
        }
        viewModel.allItems = currentItems
        viewModel.filterItems()
    }

    private func updatePanelGeometry() {
        let size = viewModel.panelSize
        panel.setContentSize(size)

        let mouseLoc = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first { NSMouseInRect(mouseLoc, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first

        if let screen = targetScreen {
            let screenRect = screen.visibleFrame
            let x = screenRect.origin.x + (screenRect.width - size.width) / 2.0
            let y = screenRect.origin.y + (screenRect.height - size.height) * 0.65
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        }
    }

    public func acceptCurrentSession() {
        guard let clientFd = activeClientFd else {
            dismissPanel()
            return
        }

        // 1. Multi-Select output
        if viewModel.multiSelect && !viewModel.multiSelectedIndices.isEmpty {
            let output = viewModel.selectedOutput()
            sendResponse([
                "type": "session_result",
                "status": "completed",
                "exit_code": 0,
                "stdout": output,
                "stderr": ""
            ], to: clientFd)
            dismissPanel()
            return
        }

        let hasSelected = (viewModel.selectedIndex >= 0 && viewModel.selectedIndex < viewModel.filteredItems.count)

        // 2. Script Mode Execution Loop
        if let script = viewModel.activeScriptPath {
            let rawTarget: String
            let info: String?
            if hasSelected {
                let item = viewModel.filteredItems[viewModel.selectedIndex]
                rawTarget = item.rawText
                info = item.info
            } else if !viewModel.searchText.isEmpty {
                rawTarget = viewModel.searchText
                info = nil
            } else {
                rawTarget = ""
                info = nil
            }

            if !rawTarget.isEmpty {
                let result = ScriptRunner.run(
                    scriptPath: script,
                    argument: rawTarget,
                    rofiInfo: info,
                    clientEnv: sessionEnv,
                    cwd: sessionCwd
                )
                if !result.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    // In-place row update!
                    if let pd = result.promptDirective {
                        viewModel.prompt = pd
                    }
                    if let ncd = result.noCustomDirective {
                        viewModel.noCustom = ncd
                    }
                    if let mrd = result.markupRowsDirective {
                        viewModel.markupRows = mrd
                    }
                    viewModel.setItems(result.items)
                    viewModel.searchText = ""
                    return
                } else {
                    // Script completed action (empty stdout)
                    sendResponse([
                        "type": "session_result",
                        "status": result.exitCode == 0 ? "completed" : "cancelled",
                        "exit_code": result.exitCode,
                        "stdout": "",
                        "stderr": result.stderr
                    ], to: clientFd)
                    dismissPanel()
                    return
                }
            } else {
                sendResponse([
                    "type": "session_result",
                    "status": "cancelled",
                    "exit_code": 1,
                    "stdout": "",
                    "stderr": ""
                ], to: clientFd)
                dismissPanel()
                return
            }
        }

        // 3. Combi Mode with Application Launch or Search Script Fallback
        if viewModel.isCombiMode {
            if hasSelected {
                let item = viewModel.filteredItems[viewModel.selectedIndex]
                if item.isApplication, let appPath = item.appBundlePath {
                    AppDiscovery.shared.launchApplication(bundlePath: appPath)
                    sendResponse([
                        "type": "session_result",
                        "status": "completed",
                        "exit_code": 0,
                        "stdout": "\(item.displayText)\n",
                        "stderr": ""
                    ], to: clientFd)
                    dismissPanel(restoreFocus: false)
                    return
                }
            }
            if !viewModel.searchText.isEmpty {
                if let searchScript = viewModel.combiSearchScript {
                    _ = ScriptRunner.run(
                        scriptPath: searchScript,
                        argument: viewModel.searchText,
                        rofiInfo: nil,
                        clientEnv: sessionEnv,
                        cwd: sessionCwd
                    )
                    sendResponse([
                        "type": "session_result",
                        "status": "completed",
                        "exit_code": 0,
                        "stdout": "\(viewModel.searchText)\n",
                        "stderr": ""
                    ], to: clientFd)
                    dismissPanel()
                    return
                }
                if !viewModel.noCustom {
                    sendResponse([
                        "type": "session_result",
                        "status": "completed",
                        "exit_code": 0,
                        "stdout": "\(viewModel.searchText)\n",
                        "stderr": ""
                    ], to: clientFd)
                    dismissPanel()
                    return
                }
            }
        }

        // 4. SSH Mode
        if viewModel.isSSHMode && hasSelected {
            let item = viewModel.filteredItems[viewModel.selectedIndex]
            SSHManager.shared.launchSSH(host: item.displayText, env: sessionEnv)
            sendResponse([
                "type": "session_result",
                "status": "completed",
                "exit_code": 0,
                "stdout": "\(item.displayText)\n",
                "stderr": ""
            ], to: clientFd)
            dismissPanel(restoreFocus: false)
            return
        }

        // 5. Standard Item Selection
        if hasSelected {
            let item = viewModel.filteredItems[viewModel.selectedIndex]
            let output: String
            if viewModel.formatIndex {
                output = "\(item.originalIndex)\n"
            } else if viewModel.displayColumns != nil {
                let full = item.rawLine.components(separatedBy: "\0").first ?? item.rawLine
                output = full.trimmingCharacters(in: .newlines) + "\n"
            } else {
                output = item.rawText + "\n"
            }
            sendResponse([
                "type": "session_result",
                "status": "completed",
                "exit_code": 0,
                "stdout": output,
                "stderr": ""
            ], to: clientFd)
            dismissPanel()
            return
        }

        // 6. Custom Text Query Submission Fallback
        if !viewModel.searchText.isEmpty {
            if !viewModel.noCustom {
                sendResponse([
                    "type": "session_result",
                    "status": "completed",
                    "exit_code": 0,
                    "stdout": "\(viewModel.searchText)\n",
                    "stderr": ""
                ], to: clientFd)
                dismissPanel()
                return
            }
        }

        // 7. Nothing selected and custom submission disallowed
        sendResponse([
            "type": "session_result",
            "status": "cancelled",
            "exit_code": 1,
            "stdout": "",
            "stderr": ""
        ], to: clientFd)
        dismissPanel()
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
        dismissPanel()
    }

    private func dismissPanel(restoreFocus: Bool = true) {
        panel.orderOut(nil)
        viewModel.isVisible = false
        activeClientFd = nil

        if restoreFocus {
            if let app = previousApp, !app.isTerminated, app.activate() {
                // Restored focus to previous application
            } else {
                NSApp.hide(nil)
            }
        }
        previousApp = nil
    }

    public func handleClientDisconnect(clientFd: Int32) {
        if activeClientFd == clientFd {
            dismissPanel()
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
            if let editor = panel.firstResponder as? NSTextView, editor.hasMarkedText() {
                return event
            }
            if !viewModel.searchText.isEmpty {
                viewModel.searchText = ""
            } else {
                cancelCurrentSession()
            }
            return nil
        }

        // Accept Entry: Return (36), KP_Enter (76)
        if (noModifiers || isShift) && (keyCode == 36 || keyCode == 76) {
            acceptCurrentSession()
            return nil
        }

        // Multi-select toggle: Tab (48)
        if keyCode == 48 && viewModel.multiSelect {
            let targetIdx = (viewModel.selectedIndex >= 0 && viewModel.selectedIndex < viewModel.filteredItems.count)
                ? viewModel.filteredItems[viewModel.selectedIndex].originalIndex
                : viewModel.selectedIndex
            viewModel.toggleMultiSelect(index: targetIdx)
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

        // kb-remove-char-back: BackSpace (51)
        if keyCode == 51 {
            return event
        }

        return event
    }

    // MARK: - Test Control Actions

    public func getState() -> [String: Any] {
        let open = viewModel.isVisible
        var cleanItems: [String] = []
        var rawItems: [String] = []
        for it in viewModel.allItems {
            cleanItems.append(it.displayText)
            rawItems.append(it.rawText)
        }

        var layoutConfig: [String: Any] = [:]
        layoutConfig["columns"] = viewModel.themeConfig.columns
        if let lines = viewModel.themeConfig.lines {
            layoutConfig["lines"] = lines
        }
        if !viewModel.themeConfig.listviewEnabled {
            layoutConfig["listview_enabled"] = false
        }
        if viewModel.themeConfig.orientation != "horizontal" {
            layoutConfig["orientation"] = viewModel.themeConfig.orientation
        }
        if viewModel.themeConfig.iconSize != 24 {
            layoutConfig["icon_size"] = viewModel.themeConfig.iconSize
        }
        if !viewModel.themeConfig.elementTextEnabled {
            layoutConfig["element_text_enabled"] = false
        }
        if let ph = viewModel.themeConfig.placeholder {
            layoutConfig["placeholder"] = ph
        }
        if viewModel.isPassword {
            layoutConfig["password"] = true
        }
        if viewModel.formatIndex {
            layoutConfig["format"] = "i"
        }
        if let dc = viewModel.displayColumns {
            layoutConfig["display_columns"] = dc
        }
        if let bs = viewModel.ballotSelected {
            layoutConfig["ballot_selected"] = bs
        }
        if let bu = viewModel.ballotUnselected {
            layoutConfig["ballot_unselected"] = bu
        }
        if viewModel.multiSelect {
            layoutConfig["multi_select"] = true
        }
        if viewModel.noCustom {
            layoutConfig["no_custom"] = true
        }
        if viewModel.markupRows {
            layoutConfig["markup_rows"] = true
        }

        let layoutStr: String
        if !viewModel.themeConfig.listviewEnabled {
            layoutStr = "compact"
        } else if viewModel.themeConfig.columns > 1 {
            layoutStr = "grid"
        } else {
            layoutStr = "list"
        }

        let selIdx = viewModel.selectedIndex
        let selText: String
        if selIdx >= 0 && selIdx < viewModel.filteredItems.count {
            selText = viewModel.filteredItems[selIdx].displayText
        } else {
            selText = viewModel.searchText
        }

        return [
            "status": "ok",
            "visible": open,
            "is_open": open,
            "prompt": viewModel.prompt,
            "row_count": viewModel.filteredItems.count,
            "items_count": viewModel.allItems.count,
            "filtered_count": viewModel.filteredItems.count,
            "panel_height": panel.frame.height,
            "items": cleanItems,
            "raw_items": rawItems,
            "selected_index": open ? viewModel.selectedIndex : -1,
            "selected_text": open ? selText : "",
            "custom_query": viewModel.searchText,
            "input_text": viewModel.searchText,
            "layout": layoutStr,
            "layout_config": layoutConfig
        ]
    }

    public func typeText(_ text: String) -> [String: Any] {
        viewModel.searchText = text
        viewModel.filterItems()
        return [
            "status": "ok",
            "custom_query": text,
            "selected_index": viewModel.selectedIndex
        ]
    }

    public func sendKey(key: String, modifiers: [String] = []) -> [String: Any] {
        let lower = key.lowercased()
        if lower == "return" || lower == "enter" || lower == "kp_enter" {
            acceptCurrentSession()
            return getState()
        }
        if lower == "escape" || lower == "esc" {
            if !viewModel.searchText.isEmpty {
                viewModel.searchText = ""
            } else {
                cancelCurrentSession()
            }
            return getState()
        }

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
        return [
            "status": "ok",
            "selected_index": viewModel.selectedIndex
        ]
    }

    public func selectIndex(_ index: Int) -> [String: Any] {
        if index >= 0 && index < viewModel.filteredItems.count {
            viewModel.selectedIndex = index
        }
        return [
            "status": "ok",
            "selected_index": viewModel.selectedIndex
        ]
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
