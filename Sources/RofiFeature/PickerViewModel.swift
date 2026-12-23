import Foundation
import Combine

@MainActor
public final class PickerViewModel: ObservableObject {
    @Published public var searchText: String = "" {
        didSet {
            filterItems()
        }
    }
    /// Shown as a label in front of the input. Empty shows none
    @Published public var prompt: String = ""
    @Published public var message: String? = nil
    @Published public var allItems: [RofiItem] = []
    @Published public var filteredItems: [RofiItem] = []
    @Published public var selectedIndex: Int = 0
    @Published public var multiSelectedIndices: Set<Int> = []
    @Published public var isVisible: Bool = false
    @Published public var animationsEnabled: Bool = false
    @Published public var focusTrigger: Int = 0
    @Published public var themeConfig: ThemeConfig = ThemeConfig()

    public var columns: Int {
        themeConfig.columns
    }

    public var isGridMode: Bool {
        themeConfig.columns > 1
    }

    /// In `combi` mode (`rofi-search` / lcmd-d), keep results hidden until the first keystroke.
    public var hidesResultsWhenEmpty: Bool {
        isCombiMode
    }

    public var isEmojiGridMode: Bool {
        columns >= 6 && (
            !themeConfig.iconEnabled ||
            (themeConfig.elementTextFontSize ?? 0) >= 20 ||
            !themeConfig.elementTextEnabled
        )
    }

    public var panelSize: CGSize {
        if !themeConfig.listviewEnabled {
            // Compact input bar mode
            return CGSize(width: 600, height: 56)
        } else if columns > 1 {
            if themeConfig.iconSize >= 100 {
                // 3x4 Wallpaper Grid
                return CGSize(width: 840, height: 580)
            } else if isEmojiGridMode || columns >= 10 {
                // Emoji Grid
                return CGSize(width: 740, height: 500)
            } else {
                return CGSize(width: 720, height: 460)
            }
        } else {
            // Standard 1-column list
            return CGSize(width: 640, height: 420)
        }
    }

    public var isCaseInsensitive: Bool = true
    public var formatIndex: Bool = false
    public var isPassword: Bool = false
    public var showIcons: Bool = false
    public var displayColumns: Int? = nil
    public var multiSelect: Bool = false
    public var ballotSelected: String? = nil
    public var ballotUnselected: String? = nil
    public var noCustom: Bool = false
    public var markupRows: Bool = false

    public var activeScriptPath: String? = nil
    public var scriptData: String? = nil
    public var combiSearchScript: String? = nil
    public var isSSHMode: Bool = false
    public var isCombiMode: Bool = false
    public var isDrunMode: Bool = false
    public var isCliphistMode: Bool = false
    public var isMenuBarMode: Bool = false
    public var pinScope: String? = nil
    public var hasExplicitPrompt: Bool = false

    public init() {}

    public func configure(
        prompt: String = "",
        args: [String] = [],
        rawLines: [String] = []
    ) {
        self.prompt = prompt
        self.message = nil
        if !self.isVisible {
            self.animationsEnabled = false
        }
        self.searchText = ""
        self.isCaseInsensitive = true
        self.formatIndex = false
        self.isPassword = false
        self.showIcons = false
        self.displayColumns = nil
        self.multiSelect = false
        self.ballotSelected = nil
        self.ballotUnselected = nil
        self.noCustom = false
        self.markupRows = false
        self.activeScriptPath = nil
        self.scriptData = nil
        self.combiSearchScript = nil
        self.isSSHMode = false
        self.isCombiMode = false
        self.isDrunMode = false
        self.isCliphistMode = false
        self.isMenuBarMode = false
        self.pinScope = nil
        self.hasExplicitPrompt = false
        self.multiSelectedIndices.removeAll()
        self.themeConfig = ThemeConfig()

        var p = prompt
        var showMode: String? = nil

        // Pre-scan for -show mode
        for (i, arg) in args.enumerated() {
            if arg == "-show" && i + 1 < args.count {
                showMode = args[i + 1]
            }
        }

        var i = 0
        while i < args.count {
            let arg = args[i]
            if arg == "-p" && i + 1 < args.count {
                p = args[i + 1]
                self.hasExplicitPrompt = true
                i += 1
            } else if arg == "-mesg" && i + 1 < args.count {
                let msg = args[i + 1]
                self.message = msg.isEmpty ? nil : msg
                i += 1
            } else if arg.hasPrefix("-kb-custom-") && i + 1 < args.count {
                // Consume custom keybinding value cleanly
                i += 1
            } else if arg == "-drun-display-format" && i + 1 < args.count {
                i += 1
            } else if arg == "-i" {
                self.isCaseInsensitive = true
            } else if arg == "-format" && i + 1 < args.count {
                if args[i + 1] == "i" {
                    self.formatIndex = true
                }
                i += 1
            } else if arg == "-password" {
                self.isPassword = true
            } else if arg == "-show-icons" {
                self.showIcons = true
            } else if arg == "-display-columns" && i + 1 < args.count {
                self.displayColumns = Int(args[i + 1])
                i += 1
            } else if arg == "-multi-select" {
                self.multiSelect = true
            } else if arg == "-ballot-selected-str" && i + 1 < args.count {
                self.ballotSelected = args[i + 1]
                i += 1
            } else if arg == "-ballot-unselected-str" && i + 1 < args.count {
                self.ballotUnselected = args[i + 1]
                i += 1
            } else if arg == "-no-custom" {
                self.noCustom = true
            } else if arg == "-markup-rows" {
                self.markupRows = true
            } else if arg == "-theme-str" && i + 1 < args.count {
                self.themeConfig = ThemeStrParser.parse(themeStr: args[i + 1], existing: self.themeConfig)
                i += 1
            } else if arg == "-modi" && i + 1 < args.count {
                let spec = args[i + 1]
                let tokens = spec.components(separatedBy: ",")
                for token in tokens {
                    if token.contains(":") {
                        let parts = token.components(separatedBy: ":")
                        let mName = parts[0]
                        let mScript = parts.dropFirst().joined(separator: ":")
                        if showMode == nil || mName == showMode {
                            self.activeScriptPath = mScript
                        }
                    } else if showMode != nil && token == showMode {
                        self.activeScriptPath = token
                    }
                }
                i += 1
            } else if arg == "-combi-modi" && i + 1 < args.count {
                let combiSpec = args[i + 1]
                self.isCombiMode = true
                let tokens = combiSpec.components(separatedBy: ",")
                for token in tokens {
                    if token.hasPrefix("search:") {
                        self.combiSearchScript = String(token.dropFirst("search:".count))
                    }
                }
                i += 1
            }
            i += 1
        }

        if showMode == "ssh" {
            self.isSSHMode = true
        } else if showMode == "combi" {
            self.isCombiMode = true
        } else if showMode == "drun" {
            self.isDrunMode = true
        } else if showMode == "cliphist" {
            self.isCliphistMode = true
        } else if showMode == "menubar" {
            self.isMenuBarMode = true
        }

        self.prompt = p

        var items: [RofiItem] = []
        var itemIdx = 0
        for raw in rawLines {
            let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
            if line.isEmpty { continue }
            if applyDirective(line: line) {
                continue
            }
            items.append(RofiItem(
                id: itemIdx,
                originalIndex: itemIdx,
                rawLine: line,
                displayColumns: self.displayColumns
            ))
            itemIdx += 1
        }
        self.allItems = items
        self.filterItems()
        self.selectedIndex = firstSelectableIndex()
        self.isVisible = true
    }

    public func resetForDismiss() {
        self.animationsEnabled = false
        self.isVisible = false
        self.searchText = ""
        self.message = nil
        self.allItems = []
        self.filteredItems = []
        self.selectedIndex = -1
        self.multiSelectedIndices.removeAll()
        self.themeConfig = ThemeConfig()
        self.isCombiMode = false
        self.isDrunMode = false
        self.isSSHMode = false
        self.isCliphistMode = false
        self.isMenuBarMode = false
        self.pinScope = nil
        self.hasExplicitPrompt = false
    }

    @discardableResult
    public func applyDirective(line: String) -> Bool {
        guard line.hasPrefix("\0") else { return false }

        if let val = ScriptRunner.extractDirectiveValue(from: line, name: "prompt") {
            self.prompt = val
        } else if let val = ScriptRunner.extractDirectiveValue(from: line, name: "no-custom") {
            self.noCustom = (val.trimmingCharacters(in: .whitespaces).lowercased() == "true")
        } else if let val = ScriptRunner.extractDirectiveValue(from: line, name: "markup-rows") {
            self.markupRows = (val.trimmingCharacters(in: .whitespaces).lowercased() == "true")
        } else if let val = ScriptRunner.extractDirectiveValue(from: line, name: "data") {
            self.scriptData = val
        } else if let val = ScriptRunner.extractDirectiveValue(from: line, name: "message") {
            self.message = val.isEmpty ? nil : val
        } else if let val = ScriptRunner.extractDirectiveValue(from: line, name: "theme") {
            self.themeConfig = ThemeStrParser.parse(themeStr: val, existing: self.themeConfig)
        }
        return true
    }

    public func applyScriptResult(_ result: ScriptExecutionResult, clearSearch: Bool = false) {
        if let pd = result.promptDirective {
            self.prompt = pd
        }
        if let ncd = result.noCustomDirective {
            self.noCustom = ncd
        }
        if let mrd = result.markupRowsDirective {
            self.markupRows = mrd
        }
        if let dd = result.dataDirective {
            self.scriptData = dd
        }
        if let md = result.messageDirective {
            self.message = md.isEmpty ? nil : md
        }
        for td in result.themeDirectives {
            self.themeConfig = ThemeStrParser.parse(themeStr: td, existing: self.themeConfig)
        }

        let keepSelection = result.keepSelectionDirective ?? false
        let previousIndex = self.selectedIndex

        self.allItems = result.items
        if clearSearch {
            self.searchText = ""
        } else {
            self.filterItems()
        }

        if keepSelection && !self.filteredItems.isEmpty {
            let clamped = max(0, min(self.filteredItems.count - 1, previousIndex))
            if !self.filteredItems[clamped].isNonSelectable {
                self.selectedIndex = clamped
            } else {
                self.selectedIndex = nearestSelectableIndex(from: clamped, direction: 1)
            }
        } else {
            self.selectedIndex = firstSelectableIndex()
        }
    }

    public func setItems(_ items: [RofiItem], keepSelection: Bool = false, preservePinKey: String? = nil) {
        let previousIndex = self.selectedIndex
        self.allItems = items
        self.filterItems()
        if let targetKey = preservePinKey,
           let matchedIdx = self.filteredItems.firstIndex(where: { $0.pinKey == targetKey && !$0.isNonSelectable }) {
            self.selectedIndex = matchedIdx
        } else if keepSelection && !self.filteredItems.isEmpty {
            let clamped = max(0, min(self.filteredItems.count - 1, previousIndex))
            if !self.filteredItems[clamped].isNonSelectable {
                self.selectedIndex = clamped
            } else {
                self.selectedIndex = nearestSelectableIndex(from: clamped, direction: 1)
            }
        } else {
            self.selectedIndex = firstSelectableIndex()
        }
    }

    public func firstSelectableIndex() -> Int {
        if filteredItems.isEmpty {
            return (searchText.isEmpty && !hidesResultsWhenEmpty) ? 0 : -1
        }
        for (idx, item) in filteredItems.enumerated() {
            if !item.isNonSelectable {
                return idx
            }
        }
        return -1
    }

    private func nearestSelectableIndex(from start: Int, direction: Int) -> Int {
        guard !filteredItems.isEmpty else { return -1 }
        let count = filteredItems.count
        let clamped = max(0, min(count - 1, start))
        if !filteredItems[clamped].isNonSelectable {
            return clamped
        }
        let step = direction >= 0 ? 1 : -1
        var idx = clamped + step
        while idx >= 0 && idx < count {
            if !filteredItems[idx].isNonSelectable {
                return idx
            }
            idx += step
        }
        idx = clamped - step
        while idx >= 0 && idx < count {
            if !filteredItems[idx].isNonSelectable {
                return idx
            }
            idx -= step
        }
        return -1
    }

    public func filterItems() {
        if searchText.isEmpty {
            if hidesResultsWhenEmpty {
                filteredItems = []
                selectedIndex = -1
                return
            }
            filteredItems = allItems
        } else {
            let query = isCaseInsensitive ? searchText.lowercased() : searchText
            let queryTokens = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            var scored: [(tier: Int, order: Int, item: RofiItem)] = []
            scored.reserveCapacity(allItems.count)

            for (idx, item) in allItems.enumerated() {
                let displayTarget = isCaseInsensitive ? item.displayText.lowercased() : item.displayText
                let subtitleTarget = item.subtitle.map { isCaseInsensitive ? $0.lowercased() : $0 }
                let metaTarget = item.meta.map { isCaseInsensitive ? $0.lowercased() : $0 }

                if displayTarget.hasPrefix(query) {
                    scored.append((0, idx, item))
                } else if displayTarget.contains(query) {
                    scored.append((1, idx, item))
                } else if let sub = subtitleTarget, sub.contains(query) {
                    scored.append((2, idx, item))
                } else if let m = metaTarget, m.contains(query) {
                    scored.append((3, idx, item))
                } else if queryTokens.count > 1 {
                    let combined = [displayTarget, subtitleTarget ?? "", metaTarget ?? ""].joined(separator: " ")
                    if queryTokens.allSatisfy({ combined.contains($0) }) {
                        scored.append((4, idx, item))
                    }
                }
            }

            scored.sort { a, b in
                if a.item.isPinned != b.item.isPinned { return a.item.isPinned }
                if a.tier != b.tier { return a.tier < b.tier }
                return a.order < b.order
            }
            filteredItems = scored.map(\.item)
        }

        if filteredItems.isEmpty {
            selectedIndex = searchText.isEmpty ? 0 : -1
        } else if selectedIndex < 0 || selectedIndex >= filteredItems.count || filteredItems[selectedIndex].isNonSelectable {
            selectedIndex = firstSelectableIndex()
        }
    }

    public func moveSelection(delta: Int, wrap: Bool = true) {
        guard !filteredItems.isEmpty else {
            return
        }
        let count = filteredItems.count
        if !filteredItems.contains(where: { !$0.isNonSelectable }) {
            selectedIndex = -1
            return
        }

        if selectedIndex < 0 {
            let start = (delta > 0) ? 0 : count - 1
            selectedIndex = nearestSelectableIndex(from: start, direction: delta > 0 ? 1 : -1)
            return
        }

        if isGridMode {
            let cols = max(1, columns)
            var candidate = selectedIndex
            for _ in 0..<count {
                if delta > 0 {
                    let next = candidate + cols
                    if next < count {
                        candidate = next
                    } else if wrap {
                        candidate = candidate % cols
                    } else {
                        candidate = count - 1
                    }
                } else if delta < 0 {
                    let prev = candidate - cols
                    if prev >= 0 {
                        candidate = prev
                    } else if wrap {
                        var bottom = candidate
                        while bottom + cols < count { bottom += cols }
                        candidate = bottom
                    } else {
                        candidate = 0
                    }
                } else {
                    break
                }
                if !filteredItems[candidate].isNonSelectable {
                    selectedIndex = candidate
                    return
                }
            }
        } else {
            let step = delta >= 0 ? 1 : -1
            var candidate = selectedIndex
            var remaining = abs(delta)
            if remaining == 0 { return }

            // Move by delta, then skip any non-selectable rows
            for _ in 0..<count {
                if wrap {
                    candidate = (candidate + step + count) % count
                } else {
                    let next = max(0, min(count - 1, candidate + step))
                    if next == candidate { break }
                    candidate = next
                }
                if !filteredItems[candidate].isNonSelectable {
                    remaining -= 1
                    if remaining <= 0 {
                        selectedIndex = candidate
                        return
                    }
                }
            }
            if !filteredItems[candidate].isNonSelectable {
                selectedIndex = candidate
            }
        }
    }

    public func moveHorizontal(delta: Int) {
        guard !filteredItems.isEmpty else {
            return
        }
        let count = filteredItems.count
        if selectedIndex < 0 {
            selectedIndex = firstSelectableIndex()
            return
        }
        let target = max(0, min(count - 1, selectedIndex + delta))
        selectedIndex = nearestSelectableIndex(from: target, direction: delta >= 0 ? 1 : -1)
    }

    public func pageSelection(delta: Int) {
        guard !filteredItems.isEmpty else {
            return
        }
        let count = filteredItems.count
        if selectedIndex < 0 {
            selectedIndex = firstSelectableIndex()
            return
        }
        let target = max(0, min(count - 1, selectedIndex + delta))
        selectedIndex = nearestSelectableIndex(from: target, direction: delta >= 0 ? 1 : -1)
    }

    public func toggleMultiSelect(index: Int) {
        guard index >= 0 && index < allItems.count else { return }
        if allItems[index].isNonSelectable { return }
        if multiSelectedIndices.contains(index) {
            multiSelectedIndices.remove(index)
        } else {
            multiSelectedIndices.insert(index)
        }
    }

    public func selectedOutput() -> String {
        // 1. If multi-select is active and items were toggled
        if multiSelect && !multiSelectedIndices.isEmpty {
            let sortedIndices = multiSelectedIndices.sorted()
            var lines: [String] = []
            for idx in sortedIndices {
                if idx < allItems.count {
                    if formatIndex {
                        lines.append("\(idx)")
                    } else {
                        lines.append(allItems[idx].rawText)
                    }
                }
            }
            return lines.joined(separator: "\n") + "\n"
        }

        // 2. Standard selected item
        if selectedIndex >= 0 && selectedIndex < filteredItems.count {
            let item = filteredItems[selectedIndex]
            if item.isNonSelectable {
                return ""
            }
            if formatIndex {
                return "\(item.originalIndex)\n"
            } else if displayColumns != nil {
                // -display-columns returns the full raw line received on stdin
                let full = item.rawLine.components(separatedBy: "\0").first ?? item.rawLine
                return full.trimmingCharacters(in: .newlines) + "\n"
            } else {
                return item.rawText + "\n"
            }
        }

        // 3. Custom text query fallback
        if !searchText.isEmpty {
            if !noCustom {
                return searchText.trimmingCharacters(in: .newlines) + "\n"
            }
        }

        return ""
    }

    public func getSelectedText() -> String {
        if selectedIndex >= 0 && selectedIndex < filteredItems.count {
            return filteredItems[selectedIndex].displayText
        } else if !searchText.isEmpty {
            return searchText
        }
        return ""
    }

    public func handleKey(key: String, modifiers: [String] = []) {
        let lowerKey = key.lowercased()
        let hasCtrl = modifiers.contains {
            let m = $0.lowercased()
            return m.contains("ctrl") || m.contains("control")
        }
        let hasAlt = modifiers.contains {
            let m = $0.lowercased()
            return m.contains("alt") || m.contains("opt")
        }

        if ((hasCtrl || hasAlt) && lowerKey == "j") || lowerKey == "down" || lowerKey == "arrowdown" {
            moveSelection(delta: 1, wrap: true)
        } else if ((hasCtrl || hasAlt) && lowerKey == "k") || lowerKey == "up" || lowerKey == "arrowup" {
            moveSelection(delta: -1, wrap: true)
        } else if ((hasCtrl || hasAlt) && lowerKey == "l") || lowerKey == "right" || lowerKey == "arrowright" {
            moveHorizontal(delta: 1)
        } else if ((hasCtrl || hasAlt) && lowerKey == "h") || lowerKey == "left" || lowerKey == "arrowleft" {
            moveHorizontal(delta: -1)
        } else if ((hasCtrl || hasAlt) && lowerKey == "y") || lowerKey == "pageup" {
            pageSelection(delta: -5)
        } else if ((hasCtrl || hasAlt) && lowerKey == "e") || lowerKey == "pagedown" {
            pageSelection(delta: 5)
        } else if lowerKey == "tab" {
            let targetIdx = (selectedIndex >= 0 && selectedIndex < filteredItems.count)
                ? filteredItems[selectedIndex].originalIndex
                : selectedIndex
            toggleMultiSelect(index: targetIdx)
        } else if lowerKey == "backspace" {
            if !searchText.isEmpty {
                searchText.removeLast()
            }
        } else if key.count == 1 && !hasCtrl && !hasAlt {
            searchText.append(key)
        }
    }
}
