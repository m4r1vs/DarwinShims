import Foundation
import AppKit
import ApplicationServices

nonisolated public struct MenuBarEntry: @unchecked Sendable {
    public let id: String
    public let title: String
    public let parentPath: [String]
    public let shortcut: String?
    public let element: AXUIElement?

    public init(
        title: String,
        parentPath: [String],
        shortcut: String? = nil,
        element: AXUIElement? = nil
    ) {
        self.title = title
        self.parentPath = parentPath
        self.shortcut = shortcut
        self.element = element
        self.id = (parentPath + [title]).joined(separator: " › ")
    }
}

public enum MenuBarManager {
    private nonisolated static let maxDepth = 5
    private nonisolated static let maxChildrenPerMenu = 200
    private nonisolated static let maxTotalItems = 2000
    private nonisolated static let axTimeoutSeconds: Float = 0.5
    private nonisolated static let skippedSubmenus: Set<String> = ["Services"]

    // MARK: - Scope Helpers

    nonisolated public static func pinScope(for app: NSRunningApplication) -> String {
        if let bundleID = app.bundleIdentifier, !bundleID.isEmpty {
            return "menubar:\(bundleID)"
        }
        let name = app.localizedName ?? "pid-\(app.processIdentifier)"
        return "menubar:\(name)"
    }

    // MARK: - AX Menu Bar Traversal (Safe to call off MainActor)

    nonisolated public static func crawlMenuBar(pid: pid_t) -> [MenuBarEntry] {
        guard AXIsProcessTrusted() else { return [] }

        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, axTimeoutSeconds)

        var menuBarRef: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(appElement, kAXMenuBarAttribute as CFString, &menuBarRef)
        guard err == .success, let menuBarObj = menuBarRef else {
            return []
        }
        let menuBar = menuBarObj as! AXUIElement

        let topItems = copyChildren(of: menuBar)
        var results: [MenuBarEntry] = []
        results.reserveCapacity(128)

        // Skip index 0 (the Apple menu)
        for (idx, barItem) in topItems.enumerated() {
            if idx == 0 { continue }
            guard results.count < maxTotalItems else { break }

            let topTitle = copyStringAttribute(barItem, kAXTitleAttribute) ?? ""
            if topTitle.isEmpty { continue }

            let barChildren = copyChildren(of: barItem)
            for child in barChildren {
                if copyStringAttribute(child, kAXRoleAttribute) == (kAXMenuRole as String) {
                    walkMenu(child, parentPath: [topTitle], depth: 1, into: &results)
                }
            }
        }

        return results
    }

    private nonisolated static func walkMenu(
        _ menu: AXUIElement,
        parentPath: [String],
        depth: Int,
        into results: inout [MenuBarEntry]
    ) {
        guard depth <= maxDepth, results.count < maxTotalItems else { return }

        let children = copyChildren(of: menu)
        let limit = min(children.count, maxChildrenPerMenu)

        for i in 0..<limit {
            guard results.count < maxTotalItems else { break }
            let item = children[i]

            let title = (copyStringAttribute(item, kAXTitleAttribute) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if title.isEmpty { continue }

            // Check if this menu item owns a submenu
            let subChildren = copyChildren(of: item)
            let submenu = subChildren.first { copyStringAttribute($0, kAXRoleAttribute) == (kAXMenuRole as String) }

            if let submenu = submenu {
                if skippedSubmenus.contains(title) { continue }
                // Skip disabled submenu headers
                if copyBoolAttribute(item, kAXEnabledAttribute) == false { continue }
                walkMenu(submenu, parentPath: parentPath + [title], depth: depth + 1, into: &results)
                continue
            }

            // Leaf menu item: skip disabled items
            if copyBoolAttribute(item, kAXEnabledAttribute) == false { continue }

            let shortcut = extractShortcut(from: item)
            results.append(MenuBarEntry(
                title: title,
                parentPath: parentPath,
                shortcut: shortcut,
                element: item
            ))
        }
    }

    // MARK: - Triggering Menu Items

    public static func trigger(entry: MenuBarEntry, targetApp: NSRunningApplication?, delayMs: Int = 50) {
        guard AXIsProcessTrusted() else { return }
        let targetPid = targetApp?.processIdentifier
        let fullPath = entry.parentPath + [entry.title]
        let cachedElement = entry.element

        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + .milliseconds(delayMs)) {
            if let el = cachedElement {
                let status = AXUIElementPerformAction(el, kAXPressAction as CFString)
                if status == .success {
                    return
                }
            }

            // Fallback: re-resolve the menu path in case the app rebuilt its menu on activation
            guard let pid = targetPid,
                  let resolved = resolveMenuItem(pid: pid, path: fullPath) else {
                return
            }
            _ = AXUIElementPerformAction(resolved, kAXPressAction as CFString)
        }
    }

    private nonisolated static func resolveMenuItem(pid: pid_t, path: [String]) -> AXUIElement? {
        guard path.count >= 2 else { return nil }

        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, axTimeoutSeconds)

        var menuBarRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXMenuBarAttribute as CFString, &menuBarRef) == .success,
              let menuBarObj = menuBarRef else {
            return nil
        }
        let menuBar = menuBarObj as! AXUIElement

        let topItems = copyChildren(of: menuBar)
        guard let topItem = topItems.dropFirst().first(where: {
            copyStringAttribute($0, kAXTitleAttribute) == path[0]
        }) else {
            return nil
        }

        var currentMenu = copyChildren(of: topItem).first {
            copyStringAttribute($0, kAXRoleAttribute) == (kAXMenuRole as String)
        }

        for segmentIndex in 1..<path.count {
            guard let menu = currentMenu else { return nil }
            let targetTitle = path[segmentIndex]
            let menuItems = copyChildren(of: menu)
            guard let matched = menuItems.first(where: {
                (copyStringAttribute($0, kAXTitleAttribute) ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines) == targetTitle
            }) else {
                return nil
            }

            if segmentIndex == path.count - 1 {
                return matched
            }

            currentMenu = copyChildren(of: matched).first {
                copyStringAttribute($0, kAXRoleAttribute) == (kAXMenuRole as String)
            }
        }

        return nil
    }

    // MARK: - RofiItem Conversion

    nonisolated public static func toRofiItems(entries: [MenuBarEntry], pinnedKeys: [String] = []) -> [RofiItem] {
        let pinnedSet = Set(pinnedKeys)
        let pinOrder = Dictionary(uniqueKeysWithValues: pinnedKeys.enumerated().map { ($1, $0) })

        // Partition: pinned items first (in pin order), then unpinned items (in original menu order)
        let sorted = entries.enumerated().sorted { lhs, rhs in
            let lPinned = pinOrder[lhs.element.id]
            let rPinned = pinOrder[rhs.element.id]
            switch (lPinned, rPinned) {
            case let (l?, r?):
                return l < r
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                return lhs.offset < rhs.offset
            }
        }

        return sorted.enumerated().map { idx, pair in
            let entry = pair.element
            let breadcrumb = entry.parentPath.joined(separator: " › ")
            let subtitle: String?
            switch (breadcrumb.isEmpty, entry.shortcut) {
            case (false, let sc?) where !sc.isEmpty:
                subtitle = "\(breadcrumb)  ·  \(sc)"
            case (false, _):
                subtitle = breadcrumb
            case (true, let sc?) where !sc.isEmpty:
                subtitle = sc
            default:
                subtitle = nil
            }

            var metaParts = entry.parentPath
            metaParts.append(entry.title)
            if let sc = entry.shortcut, !sc.isEmpty {
                metaParts.append(sc)
            }

            return RofiItem(
                id: idx,
                originalIndex: idx,
                rawLine: entry.title,
                subtitle: subtitle,
                meta: metaParts.joined(separator: " "),
                pinKey: entry.id,
                isPinned: pinnedSet.contains(entry.id),
                menuItemId: entry.id
            )
        }
    }

    // MARK: - Shortcut Formatting

    private nonisolated static func extractShortcut(from element: AXUIElement) -> String? {
        let cmdChar = copyStringAttribute(element, kAXMenuItemCmdCharAttribute)
        let cmdGlyph = copyIntAttribute(element, kAXMenuItemCmdGlyphAttribute)
        let virtualKey = copyIntAttribute(element, kAXMenuItemCmdVirtualKeyAttribute)
        let modifiers = copyIntAttribute(element, kAXMenuItemCmdModifiersAttribute)

        return formatShortcut(
            cmdChar: cmdChar,
            cmdGlyph: cmdGlyph,
            virtualKey: virtualKey,
            modifiers: modifiers
        )
    }

    nonisolated public static func formatShortcut(
        cmdChar: String?,
        cmdGlyph: Int?,
        virtualKey: Int?,
        modifiers: Int?
    ) -> String? {
        let keySymbol: String?
        if let glyph = cmdGlyph, glyph > 0, let mapped = glyphSymbol(for: glyph) {
            keySymbol = mapped
        } else if let ch = cmdChar, !ch.isEmpty {
            keySymbol = normalizedCharSymbol(ch)
        } else if let vk = virtualKey, vk >= 0, let mapped = virtualKeySymbol(for: vk) {
            keySymbol = mapped
        } else {
            keySymbol = nil
        }

        guard let key = keySymbol, !key.isEmpty else { return nil }

        let mods = modifiers ?? 0
        var prefix = ""
        if (mods & (1 << 2)) != 0 { prefix += "⌃" } // kAXMenuItemModifierControl
        if (mods & (1 << 1)) != 0 { prefix += "⌥" } // kAXMenuItemModifierOption
        if (mods & (1 << 0)) != 0 { prefix += "⇧" } // kAXMenuItemModifierShift
        if (mods & (1 << 3)) == 0 { prefix += "⌘" } // Command present unless kAXMenuItemModifierNoCommand

        return prefix + key
    }

    private nonisolated static func normalizedCharSymbol(_ ch: String) -> String? {
        switch ch {
        case "\r", "\n": return "↩"
        case "\t": return "⇥"
        case "\u{08}", "\u{7F}": return "⌫"
        case "\u{1B}": return "⎋"
        case " ": return "Space"
        default:
            // Ignore non-printable control characters
            if let scalar = ch.unicodeScalars.first, scalar.value < 0x20 {
                return nil
            }
            return ch.uppercased()
        }
    }

    private nonisolated static func glyphSymbol(for glyph: Int) -> String? {
        switch glyph {
        case 0x02: return "⇥"
        case 0x03: return "⇤"
        case 0x04: return "⌤"
        case 0x09: return "Space"
        case 0x0A: return "⌦"
        case 0x0B, 0x0C, 0x0D: return "↩"
        case 0x17: return "⌫"
        case 0x1B: return "⎋"
        case 0x1C: return "⌧"
        case 0x62: return "⇞"
        case 0x63: return "⇪"
        case 0x64: return "←"
        case 0x65: return "→"
        case 0x66: return "↖"
        case 0x68: return "↑"
        case 0x69: return "↘"
        case 0x6A: return "↓"
        case 0x6B: return "⇟"
        case 0x6F...0x7A: return "F\(glyph - 0x6F + 1)" // F1..F12
        case 0x87...0x89: return "F\(glyph - 0x87 + 13)" // F13..F15
        default: return nil
        }
    }

    private nonisolated static func virtualKeySymbol(for vk: Int) -> String? {
        switch vk {
        case 36: return "↩"
        case 48: return "⇥"
        case 49: return "Space"
        case 51: return "⌫"
        case 53: return "⎋"
        case 115: return "↖"
        case 116: return "⇞"
        case 117: return "⌦"
        case 119: return "↘"
        case 121: return "⇟"
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        case 122: return "F1"
        case 120: return "F2"
        case 99: return "F3"
        case 118: return "F4"
        case 96: return "F5"
        case 97: return "F6"
        case 98: return "F7"
        case 100: return "F8"
        case 101: return "F9"
        case 109: return "F10"
        case 103: return "F11"
        case 111: return "F12"
        default: return nil
        }
    }

    // MARK: - AX Attribute Helpers

    private nonisolated static func copyChildren(of element: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value)
        guard err == .success, let array = value as? [AXUIElement] else {
            return []
        }
        return array
    }

    private nonisolated static func copyStringAttribute(_ element: AXUIElement, _ attr: String) -> String? {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, attr as CFString, &value)
        guard err == .success else { return nil }
        return value as? String
    }

    private nonisolated static func copyBoolAttribute(_ element: AXUIElement, _ attr: String) -> Bool? {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, attr as CFString, &value)
        guard err == .success else { return nil }
        if let b = value as? Bool { return b }
        if let n = value as? NSNumber { return n.boolValue }
        return nil
    }

    private nonisolated static func copyIntAttribute(_ element: AXUIElement, _ attr: String) -> Int? {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, attr as CFString, &value)
        guard err == .success else { return nil }
        if let n = value as? NSNumber { return n.intValue }
        return nil
    }
}
