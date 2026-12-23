import Foundation

nonisolated public struct RofiItem: Identifiable, Equatable, Sendable {
    public let id: Int
    public let originalIndex: Int
    public let rawLine: String
    public let rawText: String
    public var displayText: String
    public var subtitle: String?
    public var iconPath: String?
    /// Of the tile behind a launcher entry's symbol
    public var iconColor: IconColor
    public var info: String?
    public var meta: String?
    public var metadata: [String: String]
    public var isApplication: Bool
    public var appBundlePath: String?
    public var isScriptEntry: Bool
    public var scriptExec: [String]?
    public var isNonSelectable: Bool
    public var clipboardEntryId: String?
    public var pinKey: String?
    public var isPinned: Bool
    public var menuItemId: String?

    public init(
        id: Int,
        originalIndex: Int,
        rawLine: String,
        displayColumns: Int? = nil,
        isApplication: Bool = false,
        appBundlePath: String? = nil,
        isScriptEntry: Bool = false,
        scriptExec: [String]? = nil,
        subtitle: String? = nil,
        iconPath: String? = nil,
        iconColor: IconColor = .graphite,
        meta: String? = nil,
        isNonSelectable: Bool = false,
        clipboardEntryId: String? = nil,
        pinKey: String? = nil,
        isPinned: Bool = false,
        menuItemId: String? = nil
    ) {
        self.id = id
        self.originalIndex = originalIndex
        self.rawLine = rawLine
        self.isApplication = isApplication
        self.appBundlePath = appBundlePath
        self.isScriptEntry = isScriptEntry
        self.scriptExec = scriptExec
        self.clipboardEntryId = clipboardEntryId
        self.pinKey = pinKey
        self.isPinned = isPinned
        self.menuItemId = menuItemId

        var extractedRawText = rawLine
        var extractedMeta: [String: String] = [:]

        // Check for rofi null-byte metadata: line\0key\x1fvalue...
        if let nullIndex = rawLine.firstIndex(of: "\0") {
            extractedRawText = String(rawLine[..<nullIndex])
            let metaString = String(rawLine[rawLine.index(after: nullIndex)...])

            // Meta string can be partitioned by \x1f or \0
            let tokens = metaString.components(separatedBy: CharacterSet(charactersIn: "\u{1F}\0"))
            var i = 0
            while i + 1 < tokens.count {
                let key = tokens[i].trimmingCharacters(in: .whitespacesAndNewlines)
                let val = tokens[i + 1]
                if !key.isEmpty {
                    extractedMeta[key] = val
                }
                i += 2
            }
        }

        self.rawText = extractedRawText
        self.metadata = extractedMeta
        self.subtitle = subtitle
        self.iconPath = iconPath ?? extractedMeta["icon"]
        self.iconColor = iconColor
        self.info = extractedMeta["info"]
        self.meta = meta ?? extractedMeta["meta"]
        self.isNonSelectable = isNonSelectable || (extractedMeta["nonselectable"]?.lowercased() == "true")

        // Project display column if specified (1-based index, tab-separated)
        let projectedText: String
        if let col = displayColumns, col > 0 {
            let cols = extractedRawText.components(separatedBy: "\t")
            if col <= cols.count {
                projectedText = cols[col - 1]
            } else {
                projectedText = extractedRawText
            }
        } else {
            projectedText = extractedRawText
        }

        self.displayText = RofiItem.stripMarkupAndIsolates(projectedText)
    }

    public func withIndex(_ newIndex: Int) -> RofiItem {
        var copy = RofiItem(
            id: newIndex,
            originalIndex: newIndex,
            rawLine: rawLine,
            displayColumns: nil,
            isApplication: isApplication,
            appBundlePath: appBundlePath,
            isScriptEntry: isScriptEntry,
            scriptExec: scriptExec,
            subtitle: subtitle,
            iconPath: iconPath,
            iconColor: iconColor,
            meta: meta,
            isNonSelectable: isNonSelectable,
            clipboardEntryId: clipboardEntryId,
            pinKey: pinKey,
            isPinned: isPinned,
            menuItemId: menuItemId
        )
        copy.displayText = displayText
        copy.info = info
        copy.metadata = metadata
        return copy
    }

    public static func stripMarkupAndIsolates(_ str: String) -> String {
        var s = str
        // Strip XML / Pango tags like <span ...> or </span>
        if let tagRegex = try? NSRegularExpression(pattern: "<[^>]+>", options: []) {
            s = tagRegex.stringByReplacingMatches(
                in: s,
                options: [],
                range: NSRange(s.startIndex..., in: s),
                withTemplate: ""
            )
        }
        // Strip Unicode directional isolates and zero-width markers: \u200e, \u2068, \u2069, \u200b
        if let isolateRegex = try? NSRegularExpression(pattern: "[\u{200E}\u{2068}\u{2069}\u{200B}]", options: []) {
            s = isolateRegex.stringByReplacingMatches(
                in: s,
                options: [],
                range: NSRange(s.startIndex..., in: s),
                withTemplate: ""
            )
        }
        return s
    }
}
