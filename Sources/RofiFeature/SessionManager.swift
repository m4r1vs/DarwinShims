import AppKit
import ShimsCore
import SwiftUI
import QuartzCore
import ApplicationServices

@MainActor
public final class SessionManager {
    public static let shared = SessionManager()
    /// Device-dependent modifier flag for Right Command (`NX_DEVICERCMDKEYMASK` in `<IOKit/hidsystem/IOLLEvent.h>`).
    public static let rightCommandDeviceMask: UInt = 0x00000010

    public let viewModel = PickerViewModel()
    public var pinStore: PinStore = .shared
    public private(set) var panel: RofiPanel!
    public private(set) var activeClient: ClientID?
    public var sendResponseCallback: ((ClientID, Message) -> Void)?
    private var keyEventMonitor: Any?
    private var previousApp: NSRunningApplication?
    private weak var openMenu: NSMenu?

    private var activeMenuBarEntries: [MenuBarEntry] = []
    private var activeMenuBarEntriesById: [String: MenuBarEntry] = [:]
    private var activeMenuBarTargetApp: NSRunningApplication?

    public private(set) var sessionArgs: [String] = []
    public private(set) var sessionEnv: [String: String] = [:]
    public private(set) var sessionCwd: String = ""

    private var stdinLineBuffer: String = ""
    private var nextStdinItemIndex: Int = 0
    private var isRunningScript: Bool = false

    /// Whether losing the keyboard focus closes the picker: only while it is on
    /// the screen, not while it opens or closes.
    private var closesOnFocusLoss = false
    private var presentedAt = Date.distantPast
    /// Tells a delayed check that the picker it was meant for is gone. Client IDs get reused
    private var presentation = 0
    private var tookFocusBack = false
    /// The user left while a script ran. It may finish, but shows nothing more.
    private var wasLeftDuringScript = false

    private init() {
        setupPanel()
        setupKeyMonitor()
        trackOpenMenus()
        watchFocus()
    }

    /// Status menus belong to this process too, and an open one takes every key
    /// press. Remember it, so the picker can close it before it appears.
    private func trackOpenMenus() {
        let center = NotificationCenter.default
        center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { [weak self] note in
            let menu = note.object as? NSMenu
            MainActor.assumeIsolated { self?.openMenu = menu }
        }
        center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.openMenu = nil }
        }
    }

    private func watchFocus() {
        NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: panel, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.closesOnFocusLoss else { return }
                let presentation = self.presentation
                // The focus can move twice within one event, so look where it ended up
                DispatchQueue.main.async { self.closeIfUnfocused(presentation) }
            }
        }
    }

    /// A panel that takes the keyboard without activating its app, like Hey Computer's prompt or
    /// Spotlight, leaves this one the key window of the active app, and no notification tells.
    /// Accessibility knows where the keyboard is. Without that permission the picker stays open.
    private func watchForPanelsOfOtherApps() {
        let presentation = presentation
        Task { [weak self] in
            // Until the activation is through, the keyboard is still where it was
            var hadKeyboard = false
            while true {
                try? await Task.sleep(for: .milliseconds(150))
                guard let self, self.closesOnFocusLoss, presentation == self.presentation else { return }
                let owner = await Self.keyboardOwner()
                guard self.closesOnFocusLoss, presentation == self.presentation else { return }
                if owner == ProcessInfo.processInfo.processIdentifier {
                    hadKeyboard = true
                } else if owner != nil, hadKeyboard {
                    self.focusLost(sincePresented: Date().timeIntervalSince(self.presentedAt))
                }
            }
        }
    }

    /// Not on the main thread, because the answer comes from another process.
    @concurrent
    private nonisolated static func keyboardOwner() async -> pid_t? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.5)
        var app: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedApplicationAttribute as CFString, &app) == .success,
              let app, CFGetTypeID(app) == AXUIElementGetTypeID() else { return nil }
        var pid: pid_t = 0
        return AXUIElementGetPid(app as! AXUIElement, &pid) == .success ? pid : nil
    }

    private func closeIfUnfocused(_ presentation: Int) {
        guard closesOnFocusLoss, presentation == self.presentation, !panel.isKeyWindow else { return }
        focusLost(sincePresented: Date().timeIntervalSince(presentedAt))
    }

    func focusLost(sincePresented age: TimeInterval) {
        // When one picker follows another, the first one's return to the previous
        // app can take effect only now. Nobody leaves a picker this quickly, so
        // take the focus back and look again a little later.
        let settling = 0.3
        if age < settling {
            if !tookFocusBack {
                tookFocusBack = true
                NSApp.activate(ignoringOtherApps: true)
                panel.makeKeyAndOrderFront(nil)
                focusFirstTextField()
            }
            let presentation = presentation
            DispatchQueue.main.asyncAfter(deadline: .now() + settling) { [weak self] in
                self?.closeIfUnfocused(presentation)
            }
            return
        }

        // The script may have caused this itself, by opening an app
        if isRunningScript {
            wasLeftDuringScript = true
            closesOnFocusLoss = false
            panel.orderOut(nil)
            viewModel.isVisible = false
            return
        }

        cancelAfterFocusLoss()
    }

    /// Leaves the focus where the user put it.
    private func cancelAfterFocusLoss() {
        reportCancelled()
        // Hiding the app would also close a status menu that just opened
        dismissPanel(restoreFocus: false, hideIfFrontmost: openMenu == nil)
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
        client: ClientID,
        args: [String],
        env: [String: String],
        cwd: String,
        stdinText: String,
        stdinEOF: Bool = true
    ) {
        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApp = front
        }
        NSApp.unhide(nil)

        if let previous = activeClient, previous != client {
            sendResponse([
                "type": "session_result",
                "status": "cancelled",
                "exit_code": 1,
                "stdout": "",
                "stderr": "Session superseded by new client\n"
            ], to: previous)
        }

        self.activeClient = client
        self.sessionArgs = args
        self.sessionEnv = env
        self.sessionCwd = cwd
        self.stdinLineBuffer = ""
        self.nextStdinItemIndex = 0
        self.isRunningScript = false
        self.wasLeftDuringScript = false

        let rawLines: [String]
        if !stdinText.isEmpty {
            if stdinEOF {
                rawLines = stdinText.components(separatedBy: "\n")
            } else if let lastNL = stdinText.lastIndex(of: "\n") {
                let complete = String(stdinText[..<lastNL])
                rawLines = complete.components(separatedBy: "\n")
                self.stdinLineBuffer = String(stdinText[stdinText.index(after: lastNL)...])
            } else {
                rawLines = []
                self.stdinLineBuffer = stdinText
            }
        } else {
            rawLines = []
        }

        viewModel.configure(args: args, rawLines: rawLines)
        self.nextStdinItemIndex = viewModel.allItems.count

        // Mode dispatching
        if viewModel.isSSHMode {
            let hosts = SSHManager.shared.loadHosts()
            viewModel.setItems(hosts)
            presentPanel()
        } else if viewModel.isCliphistMode {
            let clipItems = ClipboardManager.shared.toRofiItems()
            viewModel.setItems(clipItems)
            presentPanel()
        } else if viewModel.isMenuBarMode {
            activeMenuBarEntries = []
            activeMenuBarEntriesById = [:]
            activeMenuBarTargetApp = nil

            let targetApp = previousApp
            if !viewModel.hasExplicitPrompt {
                viewModel.prompt = targetApp?.localizedName ?? "Menu Bar"
            }

            guard AXIsProcessTrusted() else {
                viewModel.setItems([
                    RofiItem(
                        id: 0,
                        originalIndex: 0,
                        rawLine: "Allow \"\(ShimPaths.appName)\" to control this Mac in System Settings",
                        subtitle: "Privacy & Security › Device Control and Data Access (or Accessibility)",
                        iconPath: "lock.shield",
                        isNonSelectable: true
                    )
                ])
                presentPanel()
                return
            }

            guard let app = targetApp else {
                viewModel.setItems([
                    RofiItem(
                        id: 0,
                        originalIndex: 0,
                        rawLine: "No active application found",
                        isNonSelectable: true
                    )
                ])
                presentPanel()
                return
            }

            let pid = app.processIdentifier
            let appName = app.localizedName ?? "Menu Bar"
            let scope = MenuBarManager.pinScope(for: app)

            // Crawl menu bar off MainActor BEFORE activating DarwinShims so context-sensitive
            // menus (e.g. Adobe Lightroom "Edit In") stay enabled while reading.
            Task { @MainActor [weak self] in
                let entries = await Task.detached(priority: .userInitiated) {
                    MenuBarManager.crawlMenuBar(pid: pid)
                }.value

                guard let self = self, self.activeClient == client else { return }

                self.activeMenuBarEntries = entries
                self.activeMenuBarEntriesById = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                self.activeMenuBarTargetApp = app
                self.viewModel.pinScope = scope

                if entries.isEmpty {
                    self.viewModel.setItems([
                        RofiItem(
                            id: 0,
                            originalIndex: 0,
                            rawLine: "No menu bar items available for \(appName)",
                            isNonSelectable: true
                        )
                    ])
                } else {
                    let pinned = self.pinStore.pinnedKeys(for: scope)
                    let items = MenuBarManager.toRofiItems(entries: entries, pinnedKeys: pinned)
                    self.viewModel.setItems(items)
                }
                self.presentPanel()
            }
        } else if (viewModel.isCombiMode || viewModel.isDrunMode) && viewModel.activeScriptPath == nil {
            let apps = AppDiscovery.shared.discoverApplications()
            let scripts = ScriptEntryDiscovery.shared.discoverEntries(
                pathOverride: env["DARWIN_SHIMS_LAUNCHER_CONFIG"]
            )
            var merged = apps + scripts
            merged.sort { $0.displayText.localizedCaseInsensitiveCompare($1.displayText) == .orderedAscending }
            let reindexed = merged.enumerated().map { idx, item in
                item.withIndex(idx)
            }
            viewModel.setItems(reindexed)
            presentPanel()
        } else if let script = viewModel.activeScriptPath {
            self.isRunningScript = true
            Task { @MainActor [weak self] in
                let initial = await ScriptRunner.runAsync(
                    scriptPath: script,
                    argument: nil,
                    rofiRetv: 0,
                    rofiInfo: nil,
                    rofiData: nil,
                    clientEnv: env,
                    cwd: cwd
                )
                guard let self = self, self.activeClient == client else { return }
                self.isRunningScript = false

                if initial.exitCode != 0 {
                    self.sendResponse([
                        "type": "session_result",
                        "status": "cancelled",
                        "exit_code": initial.exitCode,
                        "stdout": "",
                        "stderr": initial.stderr
                    ], to: client)
                    self.dismissPanel(restoreFocus: false, hideIfFrontmost: true)
                    return
                }
                if self.wasLeftDuringScript {
                    self.cancelAfterFocusLoss()
                    return
                }
                self.viewModel.applyScriptResult(initial, clearSearch: false)
                self.presentPanel()
            }
        } else {
            presentPanel()
        }
    }

    private func presentPanel() {
        openMenu?.cancelTrackingWithoutAnimation()
        let wasVisible = panel.isVisible
        presentedAt = Date()
        presentation &+= 1
        tookFocusBack = false
        closesOnFocusLoss = true
        watchForPanelsOfOtherApps()

        if wasVisible {
            // Hot-switching from an already-open picker (e.g. lcmd-d -> lcmd-m):
            // keep animations enabled and smoothly morph both NSPanel and SwiftUI glass card.
            viewModel.animationsEnabled = true
            updatePanelGeometry(animated: true)
            NSApp.activate(ignoringOtherApps: true)
            panel.orderFrontRegardless()
            panel.makeKeyAndOrderFront(nil)
            viewModel.isVisible = true
            viewModel.focusTrigger &+= 1
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.viewModel.isVisible else { return }
                self.focusFirstTextField()
            }
        } else {
            // Fresh open from hidden state: snap layout cleanly before showing
            // so there is zero stale content flash or unintended closing animation.
            viewModel.animationsEnabled = false
            updatePanelGeometry(animated: false)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            panel.contentView?.layoutSubtreeIfNeeded()
            panel.displayIfNeeded()
            CATransaction.commit()

            NSApp.activate(ignoringOtherApps: true)
            panel.orderFrontRegardless()
            panel.makeKeyAndOrderFront(nil)
            viewModel.isVisible = true
            viewModel.focusTrigger &+= 1
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.viewModel.isVisible else { return }
                self.focusFirstTextField()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                guard let self = self, self.viewModel.isVisible else { return }
                self.viewModel.animationsEnabled = true
            }
        }
    }

    private func focusFirstTextField() {
        guard let root = panel.contentView else { return }
        if let tf = findTextField(in: root) {
            panel.makeFirstResponder(tf)
        }
    }

    private func findTextField(in view: NSView) -> NSTextField? {
        if let tf = view as? NSTextField, tf.isEditable {
            return tf
        }
        for sub in view.subviews {
            if let found = findTextField(in: sub) {
                return found
            }
        }
        return nil
    }

    public func appendStdin(client: ClientID, chunk: String) {
        guard activeClient == client, !chunk.isEmpty else { return }
        stdinLineBuffer += chunk

        guard let lastNL = stdinLineBuffer.lastIndex(of: "\n") else {
            return
        }

        let completePart = String(stdinLineBuffer[..<lastNL])
        stdinLineBuffer = String(stdinLineBuffer[stdinLineBuffer.index(after: lastNL)...])
        appendParsedStdinLines(completePart.components(separatedBy: "\n"))
    }

    public func finishStdin(client: ClientID) {
        guard activeClient == client else { return }
        guard !stdinLineBuffer.isEmpty else { return }
        let trailing = stdinLineBuffer
        stdinLineBuffer = ""
        appendParsedStdinLines(trailing.components(separatedBy: "\n"))
    }

    private func appendParsedStdinLines(_ lines: [String]) {
        var currentItems = viewModel.allItems
        var didChangeTheme = false
        for raw in lines {
            let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
            if line.isEmpty { continue }
            if line.hasPrefix("\0") {
                if line.hasPrefix("\0theme\u{1F}") {
                    didChangeTheme = true
                }
                viewModel.applyDirective(line: line)
                continue
            }
            let idx = nextStdinItemIndex
            currentItems.append(RofiItem(
                id: idx,
                originalIndex: idx,
                rawLine: line,
                displayColumns: viewModel.displayColumns
            ))
            nextStdinItemIndex += 1
        }
        viewModel.allItems = currentItems
        viewModel.filterItems()
        if didChangeTheme {
            updatePanelGeometry()
        }
    }

    private func updatePanelGeometry(animated: Bool = false) {
        let size = viewModel.panelSize
        let margin = PickerRootView.margin

        let mouseLoc = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first { NSMouseInRect(mouseLoc, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first

        let targetFrame: NSRect
        if let screen = targetScreen {
            let screenRect = screen.visibleFrame
            let x = screenRect.origin.x + (screenRect.width - size.width) / 2.0
            let y = screenRect.origin.y + (screenRect.height - size.height) * 0.65
            targetFrame = NSRect(x: x, y: y, width: size.width, height: size.height)
                .insetBy(dx: -margin, dy: -margin)
        } else {
            targetFrame = NSRect(
                origin: panel.frame.origin,
                size: NSSize(width: size.width + 2 * margin, height: size.height + 2 * margin)
            )
        }

        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.28
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                panel.animator().setFrame(targetFrame, display: true)
            }
        } else {
            panel.setFrame(targetFrame, display: true)
        }
    }

    public func acceptCurrentSession() {
        guard let client = activeClient else {
            dismissPanel()
            return
        }
        guard !isRunningScript else { return }

        let hasSelected = (viewModel.selectedIndex >= 0 && viewModel.selectedIndex < viewModel.filteredItems.count)

        // 0. Native Clipboard History Mode (supports single and multi-select)
        if viewModel.isCliphistMode {
            var idsToRestore: [String] = []
            if viewModel.multiSelect && !viewModel.multiSelectedIndices.isEmpty {
                for idx in viewModel.multiSelectedIndices.sorted() {
                    if idx >= 0 && idx < viewModel.allItems.count,
                       let cid = viewModel.allItems[idx].clipboardEntryId {
                        idsToRestore.append(cid)
                    }
                }
            } else if hasSelected {
                let item = viewModel.filteredItems[viewModel.selectedIndex]
                if let cid = item.clipboardEntryId {
                    idsToRestore.append(cid)
                }
            }

            if !idsToRestore.isEmpty {
                let restored = ClipboardManager.shared.restoreEntries(ids: idsToRestore) ?? ""
                sendResponse([
                    "type": "session_result",
                    "status": "completed",
                    "exit_code": 0,
                    "stdout": restored.isEmpty ? "" : "\(restored)\n",
                    "stderr": ""
                ], to: client)
                dismissPanel(restoreFocus: true)
                PasteHelper.pasteIntoFrontmostApp()
                return
            }

            sendResponse([
                "type": "session_result",
                "status": "cancelled",
                "exit_code": 1,
                "stdout": "",
                "stderr": ""
            ], to: client)
            dismissPanel(restoreFocus: true)
            return
        }

        // 0b. Native Menu Bar Mode
        if viewModel.isMenuBarMode {
            if hasSelected {
                let item = viewModel.filteredItems[viewModel.selectedIndex]
                if item.isNonSelectable {
                    return
                }
                if let menuId = item.menuItemId, let entry = activeMenuBarEntriesById[menuId] {
                    let targetApp = activeMenuBarTargetApp
                    sendResponse([
                        "type": "session_result",
                        "status": "completed",
                        "exit_code": 0,
                        "stdout": "\(entry.id)\n",
                        "stderr": ""
                    ], to: client)
                    dismissPanel(restoreFocus: true)
                    MenuBarManager.trigger(entry: entry, targetApp: targetApp, delayMs: 50)
                    return
                }
            }

            sendResponse([
                "type": "session_result",
                "status": "cancelled",
                "exit_code": 1,
                "stdout": "",
                "stderr": ""
            ], to: client)
            dismissPanel(restoreFocus: true)
            return
        }

        // 1. Multi-Select output (non-cliphist)
        if viewModel.multiSelect && !viewModel.multiSelectedIndices.isEmpty {
            let output = viewModel.selectedOutput()
            sendResponse([
                "type": "session_result",
                "status": "completed",
                "exit_code": 0,
                "stdout": output,
                "stderr": ""
            ], to: client)
            dismissPanel()
            return
        }

        // Ignore accept on non-selectable rows
        if hasSelected && viewModel.filteredItems[viewModel.selectedIndex].isNonSelectable {
            return
        }

        // 2. Script Mode Execution Loop
        if let script = viewModel.activeScriptPath {
            let rawTarget: String
            let info: String?
            let retv: Int
            if hasSelected {
                let item = viewModel.filteredItems[viewModel.selectedIndex]
                rawTarget = item.rawText
                info = item.info
                retv = 1
            } else if !viewModel.searchText.isEmpty {
                if viewModel.noCustom {
                    return
                }
                rawTarget = viewModel.searchText
                info = nil
                retv = 2
            } else {
                rawTarget = ""
                info = nil
                retv = 1
            }

            if !rawTarget.isEmpty {
                let currentData = viewModel.scriptData
                let env = sessionEnv
                let cwd = sessionCwd
                isRunningScript = true

                Task { @MainActor [weak self] in
                    let result = await ScriptRunner.runAsync(
                        scriptPath: script,
                        argument: rawTarget,
                        rofiRetv: retv,
                        rofiInfo: info,
                        rofiData: currentData,
                        clientEnv: env,
                        cwd: cwd
                    )
                    guard let self = self, self.activeClient == client else { return }
                    self.isRunningScript = false

                    if !result.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        if self.wasLeftDuringScript {
                            self.cancelAfterFocusLoss()
                            return
                        }
                        // In-place row update!
                        self.viewModel.applyScriptResult(result, clearSearch: true)
                        self.updatePanelGeometry()
                    } else {
                        // Script completed action (empty stdout):
                        // Do not fight apps just opened via /usr/bin/open
                        self.sendResponse([
                            "type": "session_result",
                            "status": result.exitCode == 0 ? "completed" : "cancelled",
                            "exit_code": result.exitCode,
                            "stdout": "",
                            "stderr": result.stderr
                        ], to: client)
                        self.dismissPanel(restoreFocus: false, hideIfFrontmost: true)
                    }
                }
                return
            } else {
                sendResponse([
                    "type": "session_result",
                    "status": "cancelled",
                    "exit_code": 1,
                    "stdout": "",
                    "stderr": ""
                ], to: client)
                dismissPanel()
                return
            }
        }

        // 3. Combi / DRUN Mode with Application Launch, Script Entry Launch, or Search Script Fallback
        if viewModel.isCombiMode || viewModel.isDrunMode {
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
                    ], to: client)
                    dismissPanel(restoreFocus: false)
                    return
                }
                if item.isScriptEntry, let exec = item.scriptExec {
                    let env = sessionEnv
                    let cwd = sessionCwd
                    let label = item.displayText
                    // Send result and dismiss BEFORE spawning so child rofi sessions never race closing combi
                    sendResponse([
                        "type": "session_result",
                        "status": "completed",
                        "exit_code": 0,
                        "stdout": "\(label)\n",
                        "stderr": ""
                    ], to: client)
                    dismissPanel(restoreFocus: false)
                    ScriptEntryDiscovery.shared.launchEntry(exec: exec, env: env, cwd: cwd)
                    return
                }
            }
            if !viewModel.searchText.isEmpty {
                if let searchScript = viewModel.combiSearchScript {
                    let query = viewModel.searchText
                    let env = sessionEnv
                    let cwd = sessionCwd
                    isRunningScript = true
                    Task { @MainActor [weak self] in
                        _ = await ScriptRunner.runAsync(
                            scriptPath: searchScript,
                            argument: query,
                            rofiRetv: 2,
                            rofiInfo: nil,
                            rofiData: nil,
                            clientEnv: env,
                            cwd: cwd
                        )
                        guard let self = self, self.activeClient == client else { return }
                        self.isRunningScript = false
                        self.sendResponse([
                            "type": "session_result",
                            "status": "completed",
                            "exit_code": 0,
                            "stdout": "\(query)\n",
                            "stderr": ""
                        ], to: client)
                        self.dismissPanel(restoreFocus: false, hideIfFrontmost: true)
                    }
                    return
                }
                if !viewModel.noCustom {
                    sendResponse([
                        "type": "session_result",
                        "status": "completed",
                        "exit_code": 0,
                        "stdout": "\(viewModel.searchText)\n",
                        "stderr": ""
                    ], to: client)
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
            ], to: client)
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
            ], to: client)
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
                ], to: client)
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
        ], to: client)
        dismissPanel()
    }

    public func cancelCurrentSession() {
        reportCancelled()
        dismissPanel()
    }

    private func reportCancelled() {
        guard let client = activeClient else { return }
        sendResponse([
            "type": "session_result",
            "status": "cancelled",
            "exit_code": 1,
            "stdout": "",
            "stderr": ""
        ], to: client)
    }

    private func dismissPanel(restoreFocus: Bool = true, hideIfFrontmost: Bool = false) {
        // Ordering out takes the focus away too, which must not cancel again
        closesOnFocusLoss = false
        panel.orderOut(nil)
        activeClient = nil
        stdinLineBuffer = ""
        nextStdinItemIndex = 0
        isRunningScript = false
        wasLeftDuringScript = false
        activeMenuBarEntries = []
        activeMenuBarEntriesById = [:]
        activeMenuBarTargetApp = nil

        // Wipe previous session's view state (emojis / expanded results) while hidden
        // so the next invocation starts completely fresh on frame 0 with no stale flash.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        viewModel.resetForDismiss()
        panel.contentView?.layoutSubtreeIfNeeded()
        CATransaction.commit()

        if restoreFocus {
            if let app = previousApp, !app.isTerminated, app.activate() {
                // Restored focus to previous application
            } else {
                NSApp.hide(nil)
            }
        } else if hideIfFrontmost {
            if let front = NSWorkspace.shared.frontmostApplication,
               front.processIdentifier == ProcessInfo.processInfo.processIdentifier {
                NSApp.hide(nil)
            }
        }
        previousApp = nil
    }

    public func handleClientDisconnect(client: ClientID) {
        if activeClient == client {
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

    public func togglePinForSelectedItem() {
        guard viewModel.isMenuBarMode,
              let scope = viewModel.pinScope,
              viewModel.selectedIndex >= 0,
              viewModel.selectedIndex < viewModel.filteredItems.count else {
            return
        }

        let item = viewModel.filteredItems[viewModel.selectedIndex]
        guard !item.isNonSelectable, let key = item.pinKey, !key.isEmpty else {
            return
        }

        pinStore.togglePin(scope: scope, key: key)
        let pinned = pinStore.pinnedKeys(for: scope)
        let rebuilt = MenuBarManager.toRofiItems(entries: activeMenuBarEntries, pinnedKeys: pinned)
        viewModel.setItems(rebuilt, preservePinKey: key)
    }

    public func loadMenuBarEntriesForTesting(_ entries: [MenuBarEntry], scope: String, prompt: String = "TestApp") {
        viewModel.configure(prompt: prompt, args: ["-show", "menubar", "-p", prompt], rawLines: [])
        activeMenuBarEntries = entries
        activeMenuBarEntriesById = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        activeMenuBarTargetApp = nil
        viewModel.pinScope = scope
        let pinned = pinStore.pinnedKeys(for: scope)
        viewModel.setItems(MenuBarManager.toRofiItems(entries: entries, pinnedKeys: pinned))
    }

    public func handleKeyEvent(_ event: NSEvent) -> NSEvent? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let isCtrl = flags.contains(.control)
        let isAlt = flags.contains(.option)
        let isShift = flags.contains(.shift)
        let isRightCommand = flags.contains(.command)
            && (event.modifierFlags.rawValue & SessionManager.rightCommandDeviceMask) != 0
        let noModifiers = flags.isDisjoint(with: [.control, .option, .command])
        let keyCode = event.keyCode

        // Pin / unpin selected menubar item: Right Command + K (keyCode 40)
        if isRightCommand && !isCtrl && !isAlt && !isShift && keyCode == 40 {
            if viewModel.isMenuBarMode {
                togglePinForSelectedItem()
                return nil
            }
        }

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
        if !viewModel.themeConfig.iconEnabled {
            layoutConfig["icon_enabled"] = false
        }
        if !viewModel.themeConfig.elementTextEnabled {
            layoutConfig["element_text_enabled"] = false
        }
        if let fs = viewModel.themeConfig.elementTextFontSize {
            layoutConfig["element_text_font_size"] = fs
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
            "focused": panel.isKeyWindow,
            "prompt": viewModel.prompt,
            "message": viewModel.message ?? "",
            "script_data": viewModel.scriptData ?? "",
            "row_count": viewModel.filteredItems.count,
            "items_count": viewModel.allItems.count,
            "filtered_count": viewModel.filteredItems.count,
            "panel_height": panel.frame.height - 2 * PickerRootView.margin,
            "items": cleanItems,
            "raw_items": rawItems,
            "pinned_items": viewModel.allItems.filter(\.isPinned).map(\.displayText),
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

        if actualKey.lowercased() == "k"
            && actualModifiers.contains(where: { $0.lowercased() == "rcmd" })
            && viewModel.isMenuBarMode {
            togglePinForSelectedItem()
            return getState()
        }

        viewModel.handleKey(key: actualKey, modifiers: actualModifiers)
        return [
            "status": "ok",
            "selected_index": viewModel.selectedIndex
        ]
    }

    public func selectIndex(_ index: Int) -> [String: Any] {
        if index >= 0 && index < viewModel.filteredItems.count && !viewModel.filteredItems[index].isNonSelectable {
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

    private func sendResponse(_ response: [String: Any], to client: ClientID) {
        sendResponseCallback?(client, response)
    }
}
