import Foundation

public struct RofiItem: Identifiable, Equatable {
    public let id: Int
    public let originalIndex: Int
    public let rawLine: String
    public var displayText: String
    public var subtitle: String?
    public var iconPath: String?
    public var info: String?
    public var meta: String?

    public init(id: Int, originalIndex: Int, rawLine: String, displayColumns: Int? = nil) {
        self.id = id
        self.originalIndex = originalIndex
        self.rawLine = rawLine

        var text = rawLine
        var icon: String?
        var inf: String?
        var met: String?

        // Check for rofi null-byte metadata: line\0key\x1fvalue...
        if let nullIndex = rawLine.firstIndex(of: "\0") {
            text = String(rawLine[..<nullIndex])
            let metaString = String(rawLine[rawLine.index(after: nullIndex)...])
            
            // Meta string can be partitioned by \x1f or by \0
            let tokens = metaString.components(separatedBy: "\u{1F}")
            var i = 0
            while i < tokens.count {
                let token = tokens[i]
                if i + 1 < tokens.count {
                    let key = token.trimmingCharacters(in: .whitespacesAndNewlines)
                    let val = tokens[i + 1]
                    if key == "icon" {
                        icon = val
                    } else if key == "info" {
                        inf = val
                    } else if key == "meta" {
                        met = val
                    }
                    i += 2
                } else {
                    break
                }
            }
        }

        // Apply display-columns if specified (1-based index, tab-separated)
        if let col = displayColumns, col > 0 {
            let cols = text.components(separatedBy: "\t")
            if col <= cols.count {
                self.displayText = cols[col - 1]
            } else {
                self.displayText = text
            }
        } else {
            self.displayText = text
        }

        self.iconPath = icon
        self.info = inf
        self.meta = met
    }
}
