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
    @Published public var isVisible: Bool = false
    @Published public var columns: Int = 1

    public var isGridMode: Bool {
        columns > 1
    }

    public var isCaseInsensitive: Bool = true
    public var formatIndex: Bool = false
    public var isPassword: Bool = false
    public var displayColumns: Int? = nil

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
        self.displayColumns = nil
        self.columns = 1

        var p = prompt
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
            } else if arg == "-display-columns" && i + 1 < args.count {
                self.displayColumns = Int(args[i + 1])
                i += 1
            } else if arg == "-theme-str" && i + 1 < args.count {
                let themeStr = args[i + 1]
                if let regex = try? NSRegularExpression(pattern: "columns:\\s*(\\d+)", options: .caseInsensitive),
                   let match = regex.firstMatch(in: themeStr, options: [], range: NSRange(themeStr.startIndex..., in: themeStr)),
                   let range = Range(match.range(at: 1), in: themeStr),
                   let parsedCols = Int(themeStr[range]) {
                    self.columns = parsedCols
                }
                i += 1
            }
            i += 1
        }
        self.prompt = p

        var items: [RofiItem] = []
        for (idx, line) in rawLines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .newlines)
            if !trimmed.isEmpty || !line.isEmpty {
                items.append(RofiItem(id: idx, originalIndex: idx, rawLine: line, displayColumns: self.displayColumns))
            }
        }
        self.allItems = items
        self.filterItems()
        self.selectedIndex = 0
        self.isVisible = true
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
            selectedIndex = 0
        } else if selectedIndex >= filteredItems.count {
            selectedIndex = max(0, filteredItems.count - 1)
        } else if selectedIndex < 0 {
            selectedIndex = 0
        }
    }

    public func moveSelection(delta: Int, wrap: Bool = true) {
        guard !filteredItems.isEmpty else {
            selectedIndex = 0
            return
        }
        let count = filteredItems.count
        if wrap {
            selectedIndex = (selectedIndex + delta % count + count) % count
        } else {
            selectedIndex = max(0, min(count - 1, selectedIndex + delta))
        }
    }

    public func moveHorizontal(delta: Int) {
        moveSelection(delta: delta, wrap: false)
    }

    public func pageSelection(delta: Int) {
        guard !filteredItems.isEmpty else {
            selectedIndex = 0
            return
        }
        let count = filteredItems.count
        selectedIndex = max(0, min(count - 1, selectedIndex + delta))
    }

    public func selectedOutput() -> String {
        if filteredItems.indices.contains(selectedIndex) {
            let item = filteredItems[selectedIndex]
            if formatIndex {
                return "\(item.originalIndex)\n"
            } else {
                let line = item.rawLine
                if let nullIdx = line.firstIndex(of: "\0") {
                    return String(line[..<nullIdx]) + "\n"
                }
                return line.trimmingCharacters(in: .newlines) + "\n"
            }
        } else if !searchText.isEmpty {
            return searchText.trimmingCharacters(in: .newlines) + "\n"
        }
        return ""
    }

    public func getSelectedText() -> String {
        if filteredItems.indices.contains(selectedIndex) {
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
        } else if lowerKey == "backspace" {
            if !searchText.isEmpty {
                searchText.removeLast()
            }
        } else if key.count == 1 && !hasCtrl && !hasAlt {
            searchText.append(key)
        }
    }
}
