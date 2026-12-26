import AppKit
import Foundation

public final class StatusItemController: NSObject, NSMenuDelegate {
    public private(set) var config: ModuleConfig
    private var statusItem: NSStatusItem?
    private var timer: Timer?
    private let menu = NSMenu()
    private var isRefreshing = false
    private var icon: NSImage?
    static let iconHeight: CGFloat = 18

    public private(set) var lastOutput = WaybarScriptOutput(text: "")
    public private(set) var lastUpdated: Date?

    public init(config: ModuleConfig) {
        self.config = config
        self.icon = Self.loadIcon(config, alt: nil)
        super.init()
        setupStatusItem()
        startPolling()
    }

    public func updateConfig(_ newConfig: ModuleConfig) {
        let needsTimerReset = (config.interval != newConfig.interval) || (config.exec != newConfig.exec)
        self.config = newConfig
        icon = Self.loadIcon(newConfig, alt: lastOutput.alt)
        if needsTimerReset {
            startPolling()
        } else {
            applyOutputToStatusItem(lastOutput)
        }
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
        if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.isVisible = false
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        self.statusItem = item
    }

    private func startPolling() {
        timer?.invalidate()
        timer = nil

        refresh()

        if let interval = config.interval, interval > 0 {
            timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.refresh()
                }
            }
        }
    }

    public func refresh() {
        guard !config.exec.isEmpty, !isRefreshing else { return }
        isRefreshing = true
        let execCommand = config.exec
        let returnType = config.returnType

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let raw = Self.runShellCommand(execCommand, timeout: 10.0)
            let parsed = WaybarScriptOutput.parse(rawOutput: raw, returnType: returnType)

            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.isRefreshing = false
                if parsed.alt != self.lastOutput.alt {
                    self.icon = Self.loadIcon(self.config, alt: parsed.alt)
                }
                self.lastOutput = parsed
                self.lastUpdated = Date()
                self.applyOutputToStatusItem(parsed)
            }
        }
    }

    private func applyOutputToStatusItem(_ output: WaybarScriptOutput) {
        guard let item = statusItem, let button = item.button else { return }

        let formattedText = formatDisplayText(output)
        if formattedText.isEmpty {
            item.isVisible = false
            return
        }

        item.isVisible = true

        if let icon {
            button.image = icon
            button.title = ""
            button.attributedTitle = NSAttributedString(string: "")
        } else {
            button.image = nil
            let font = Typography.shared.statusFont(size: 14, weight: .medium)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .baselineOffset: -0.5
            ]
            button.attributedTitle = NSAttributedString(string: formattedText, attributes: attrs)
        }

        rebuildMenu(with: output)
    }

    /// Only the shape of the image counts: macOS colours it to suit the menu bar.
    static func loadIcon(_ config: ModuleConfig, alt: String?) -> NSImage? {
        let icon: NSImage
        if let path = config.image, let image = NSImage(contentsOfFile: path), image.size.height > 0 {
            image.size = NSSize(width: image.size.width / image.size.height * iconHeight, height: iconHeight)
            image.accessibilityDescription = config.id
            icon = image
        } else if let name = config.sfSymbol(for: alt), !name.isEmpty,
                  let symbol = NSImage(systemSymbolName: name, accessibilityDescription: config.id) {
            icon = symbol
        } else {
            return nil
        }
        icon.isTemplate = true
        return icon
    }

    private func formatDisplayText(_ output: WaybarScriptOutput) -> String {
        guard !output.text.isEmpty else { return "" }
        if config.format.isEmpty || config.format == "{}" {
            return output.text
        }
        return config.format
            .replacingOccurrences(of: "{}", with: output.text)
            .replacingOccurrences(of: "{text}", with: output.text)
            .replacingOccurrences(of: "{alt}", with: output.alt ?? "")
    }

    private func rebuildMenu(with output: WaybarScriptOutput) {
        menu.removeAllItems()

        var lines: [String] = []
        if config.tooltip, let rawTooltip = output.tooltip, !rawTooltip.isEmpty {
            lines = rawTooltip.components(separatedBy: "\n")
        }

        var actionTitleFromTooltip: String?
        if config.onClick != nil, let lastIdx = lines.lastIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            let candidate = Self.stripMarkup(lines[lastIdx]).trimmingCharacters(in: .whitespaces)
            if candidate.lowercased().hasPrefix("click to ") {
                actionTitleFromTooltip = candidate
                lines.remove(at: lastIdx)
                // Trim trailing blank lines left before the action line
                while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
                    lines.removeLast()
                }
            }
        }

        var previousWasSeparator = true
        for (index, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                if !previousWasSeparator {
                    menu.addItem(.separator())
                    previousWasSeparator = true
                }
                continue
            }

            let isBoldHeader = line.contains("<b>") || (index == 0 && lines.count > 1)
            let cleanText = Self.stripMarkup(line)
            let menuItem = NSMenuItem(title: cleanText, action: nil, keyEquivalent: "")
            menuItem.isEnabled = false

            let font: NSFont = isBoldHeader
                ? NSFont.systemFont(ofSize: 13, weight: .semibold)
                : NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
            let color: NSColor = isBoldHeader ? .labelColor : .secondaryLabelColor
            menuItem.attributedTitle = NSAttributedString(
                string: cleanText,
                attributes: [
                    .font: font,
                    .foregroundColor: color
                ]
            )
            menu.addItem(menuItem)
            previousWasSeparator = false
        }

        if let onClick = config.onClick, !onClick.isEmpty {
            if !menu.items.isEmpty && !(menu.items.last?.isSeparatorItem ?? true) {
                menu.addItem(.separator())
            }
            let title = config.onClickLabel ?? actionTitleFromTooltip ?? "Run Action"
            let clickItem = NSMenuItem(title: title, action: #selector(handlePrimaryAction), keyEquivalent: "")
            clickItem.target = self
            clickItem.isEnabled = true
            menu.addItem(clickItem)
        }

        if let onClickRight = config.onClickRight, !onClickRight.isEmpty {
            if !menu.items.isEmpty && config.onClick == nil && !(menu.items.last?.isSeparatorItem ?? true) {
                menu.addItem(.separator())
            }
            let title = config.onClickRightLabel ?? "Secondary Action"
            let rightClickItem = NSMenuItem(title: title, action: #selector(handleSecondaryAction), keyEquivalent: "")
            rightClickItem.target = self
            rightClickItem.isEnabled = true
            menu.addItem(rightClickItem)
        }
    }

    public func menuWillOpen(_ menu: NSMenu) {
        refresh()
    }

    @objc private func handlePrimaryAction() {
        guard let cmd = config.onClick, !cmd.isEmpty else { return }
        executeActionCommand(cmd)
    }

    @objc private func handleSecondaryAction() {
        guard let cmd = config.onClickRight, !cmd.isEmpty else { return }
        executeActionCommand(cmd)
    }

    private func executeActionCommand(_ command: String) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = Self.runShellCommand(command, timeout: 30.0)
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
    }

    private static func stripMarkup(_ input: String) -> String {
        guard input.contains("<") else { return input }
        let withoutTags = input.replacingOccurrences(
            of: "<[^>]+>",
            with: "",
            options: .regularExpression
        )
        return withoutTags
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
    }

    nonisolated private static func runShellCommand(_ command: String, timeout: TimeInterval) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]

        var env = ProcessInfo.processInfo.environment
        let defaultPaths = [
            "/run/current-system/sw/bin",
            "/etc/profiles/per-user/\(NSUserName())/bin",
            "\(NSHomeDirectory())/.nix-profile/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin"
        ]
        if let existingPath = env["PATH"], !existingPath.isEmpty {
            env["PATH"] = (defaultPaths + [existingPath]).joined(separator: ":")
        } else {
            env["PATH"] = defaultPaths.joined(separator: ":")
        }
        process.environment = env

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
        } catch {
            return ""
        }

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            usleep(10_000)
        }
        if process.isRunning {
            process.terminate()
        }

        let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8) ?? ""
    }

    public func statusDictionary() -> [String: Any] {
        return [
            "id": config.id,
            "visible": statusItem?.isVisible ?? false,
            "text": lastOutput.text,
            "tooltip": lastOutput.tooltip ?? "",
            "class": lastOutput.cssClass ?? "",
            "alt": lastOutput.alt ?? "",
            "signal": config.signal as Any,
            "interval": config.interval as Any
        ]
    }
}
