import Foundation
import Combine

@MainActor
public final class PickerViewModel: ObservableObject {
    @Published public var searchText: String = "" {
        didSet {
            filterItems()
        }
    }
    @Published public var prompt: String = "rofi"
    @Published public var allItems: [RofiItem] = []
    @Published public var filteredItems: [RofiItem] = []
    @Published public var selectedIndex: Int = 0
    @Published public var multiSelectedIndices: Set<Int> = []
    @Published public var isVisible: Bool = false
    @Published public var themeConfig: ThemeConfig = ThemeConfig()

    public var columns: Int {
        themeConfig.columns
    }

    public var isGridMode: Bool {
        themeConfig.columns > 1
    }

    public var panelSize: CGSize {
        if !themeConfig.listviewEnabled {
            // Compact input bar mode
            return CGSize(width: 600, height: 56)
        } else if columns > 1 {
            if themeConfig.iconSize >= 100 {
                // 3x4 Wallpaper Grid
                return CGSize(width: 840, height: 580)
            } else if columns >= 10 {
                // 12x8 Emoji Grid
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
    public var combiSearchScript: String? = nil
    public var isSSHMode: Bool = false
    public var isCombiMode: Bool = false

    public init() {}

    public func configure(
        prompt: String = "rofi",
        args: [String] = [],
        rawLines: [String] = []
    ) {
        self.prompt = prompt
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
        self.combiSearchScript = nil
        self.isSSHMode = false
        self.isCombiMode = false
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
        }

        self.prompt = p

        var items: [RofiItem] = []
        for (idx, line) in rawLines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .newlines)
            if !trimmed.isEmpty || !line.isEmpty {
                // Check for script directives if present
                if line.hasPrefix("\0prompt\u{1F}") {
                    let parts = line.components(separatedBy: "\u{1F}")
                    if parts.count >= 2 {
                        self.prompt = parts[1]
                    }
                    continue
                }
                if line.hasPrefix("\0no-custom\u{1F}") {
                    let parts = line.components(separatedBy: "\u{1F}")
                    if parts.count >= 2 {
                        self.noCustom = (parts[1].lowercased() == "true")
                    }
                    continue
                }
                if line.hasPrefix("\0markup-rows\u{1F}") {
                    let parts = line.components(separatedBy: "\u{1F}")
                    if parts.count >= 2 {
                        self.markupRows = (parts[1].lowercased() == "true")
                    }
                    continue
                }

                items.append(RofiItem(
                    id: idx,
                    originalIndex: idx,
                    rawLine: line,
                    displayColumns: self.displayColumns
                ))
            }
        }
        self.allItems = items
        self.filterItems()
        self.selectedIndex = 0
        self.isVisible = true
    }

    public func setItems(_ items: [RofiItem]) {
        self.allItems = items
        self.filterItems()
        self.selectedIndex = 0
    }

    public func filterItems() {
        if searchText.isEmpty {
            filteredItems = allItems
        } else {
            let query = isCaseInsensitive ? searchText.lowercased() : searchText
            filteredItems = allItems.filter { item in
                let target = isCaseInsensitive ? item.displayText.lowercased() : item.displayText
                if target.contains(query) {
                    return true
                }
                if let meta = item.meta {
                    let metaTarget = isCaseInsensitive ? meta.lowercased() : meta
                    if metaTarget.contains(query) {
                        return true
                    }
                }
                return false
            }
        }

        if filteredItems.isEmpty {
            selectedIndex = searchText.isEmpty ? 0 : -1
        } else if selectedIndex >= filteredItems.count {
            selectedIndex = max(0, filteredItems.count - 1)
        } else if selectedIndex < 0 {
            selectedIndex = 0
        }
    }

    public func moveSelection(delta: Int, wrap: Bool = true) {
        guard !filteredItems.isEmpty else {
            return
        }
        let count = filteredItems.count
        if selectedIndex < 0 {
            selectedIndex = (delta > 0) ? 0 : count - 1
            return
        }

        if isGridMode {
            let cols = max(1, columns)
            if delta > 0 {
                let next = selectedIndex + cols
                if next < count {
                    selectedIndex = next
                } else if wrap {
                    selectedIndex = selectedIndex % cols
                } else {
                    selectedIndex = count - 1
                }
            } else if delta < 0 {
                let prev = selectedIndex - cols
                if prev >= 0 {
                    selectedIndex = prev
                } else if wrap {
                    var bottom = selectedIndex
                    while bottom + cols < count { bottom += cols }
                    selectedIndex = bottom
                }
            }
        } else {
            if wrap {
                selectedIndex = (selectedIndex + delta % count + count) % count
            } else {
                selectedIndex = max(0, min(count - 1, selectedIndex + delta))
            }
        }
    }

    public func moveHorizontal(delta: Int) {
        guard !filteredItems.isEmpty else {
            return
        }
        let count = filteredItems.count
        if selectedIndex < 0 {
            selectedIndex = 0
            return
        }
        selectedIndex = max(0, min(count - 1, selectedIndex + delta))
    }

    public func pageSelection(delta: Int) {
        guard !filteredItems.isEmpty else {
            return
        }
        let count = filteredItems.count
        if selectedIndex < 0 {
            selectedIndex = 0
            return
        }
        selectedIndex = max(0, min(count - 1, selectedIndex + delta))
    }

    public func toggleMultiSelect(index: Int) {
        guard index >= 0 && index < allItems.count else { return }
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
