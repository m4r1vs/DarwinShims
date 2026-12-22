import Foundation

nonisolated public struct ThemeConfig: Equatable, Sendable {
    public var columns: Int = 1
    public var lines: Int? = nil
    public var listviewEnabled: Bool = true
    public var orientation: String = "horizontal"
    public var iconSize: Int = 24
    public var iconEnabled: Bool = true
    public var elementTextEnabled: Bool = true
    public var elementTextFontSize: Int? = nil
    public var placeholder: String? = nil
    public var windowWidth: String? = nil
    public var windowPadding: String? = nil

    public init() {}
}

nonisolated public enum ThemeStrParser {
    public static func parse(themeStr: String, existing: ThemeConfig = ThemeConfig()) -> ThemeConfig {
        var config = existing

        // 1. listview columns: columns:\s*(\d+)
        if let regex = try? NSRegularExpression(pattern: "columns:\\s*(\\d+)", options: .caseInsensitive),
           let match = regex.firstMatch(in: themeStr, options: [], range: NSRange(themeStr.startIndex..., in: themeStr)),
           let range = Range(match.range(at: 1), in: themeStr),
           let cols = Int(themeStr[range]) {
            config.columns = cols
        }

        // 2. listview lines: lines:\s*(\d+)
        if let regex = try? NSRegularExpression(pattern: "lines:\\s*(\\d+)", options: .caseInsensitive),
           let match = regex.firstMatch(in: themeStr, options: [], range: NSRange(themeStr.startIndex..., in: themeStr)),
           let range = Range(match.range(at: 1), in: themeStr),
           let lines = Int(themeStr[range]) {
            config.lines = lines
        }

        // 3. listview enabled: false/true
        if let regex = try? NSRegularExpression(pattern: "listview\\s*\\{[^}]*enabled:\\s*false", options: .caseInsensitive),
           regex.firstMatch(in: themeStr, options: [], range: NSRange(themeStr.startIndex..., in: themeStr)) != nil {
            config.listviewEnabled = false
        } else if let regex = try? NSRegularExpression(pattern: "listview\\s*\\{[^}]*enabled:\\s*true", options: .caseInsensitive),
                  regex.firstMatch(in: themeStr, options: [], range: NSRange(themeStr.startIndex..., in: themeStr)) != nil {
            config.listviewEnabled = true
        }

        // 4. element orientation: orientation:\s*(\w+)
        if let regex = try? NSRegularExpression(pattern: "orientation:\\s*(\\w+)", options: .caseInsensitive),
           let match = regex.firstMatch(in: themeStr, options: [], range: NSRange(themeStr.startIndex..., in: themeStr)),
           let range = Range(match.range(at: 1), in: themeStr) {
            config.orientation = String(themeStr[range]).lowercased()
        }

        // 5. element-icon size: element-icon\s*\{[^}]*size:\s*(\d+)px
        if let regex = try? NSRegularExpression(pattern: "element-icon\\s*\\{[^}]*size:\\s*(\\d+)px", options: .caseInsensitive),
           let match = regex.firstMatch(in: themeStr, options: [], range: NSRange(themeStr.startIndex..., in: themeStr)),
           let range = Range(match.range(at: 1), in: themeStr),
           let size = Int(themeStr[range]) {
            config.iconSize = size
        }

        // 6. element-icon enabled: false/true
        if let regex = try? NSRegularExpression(pattern: "element-icon\\s*\\{[^}]*enabled:\\s*false", options: .caseInsensitive),
           regex.firstMatch(in: themeStr, options: [], range: NSRange(themeStr.startIndex..., in: themeStr)) != nil {
            config.iconEnabled = false
        } else if let regex = try? NSRegularExpression(pattern: "element-icon\\s*\\{[^}]*enabled:\\s*true", options: .caseInsensitive),
                  regex.firstMatch(in: themeStr, options: [], range: NSRange(themeStr.startIndex..., in: themeStr)) != nil {
            config.iconEnabled = true
        }

        // 7. element-text enabled: false/true
        if let regex = try? NSRegularExpression(pattern: "element-text\\s*\\{[^}]*enabled:\\s*false", options: .caseInsensitive),
           regex.firstMatch(in: themeStr, options: [], range: NSRange(themeStr.startIndex..., in: themeStr)) != nil {
            config.elementTextEnabled = false
        } else if let regex = try? NSRegularExpression(pattern: "element-text\\s*\\{[^}]*enabled:\\s*true", options: .caseInsensitive),
                  regex.firstMatch(in: themeStr, options: [], range: NSRange(themeStr.startIndex..., in: themeStr)) != nil {
            config.elementTextEnabled = true
        }

        // 7b. element-text font size: element-text { ... font: "Apple Color Emoji 26"; ... }
        if let regex = try? NSRegularExpression(pattern: "element-text\\s*\\{[^}]*font:\\s*\"[^\"]*?(\\d+)\"", options: .caseInsensitive),
           let match = regex.firstMatch(in: themeStr, options: [], range: NSRange(themeStr.startIndex..., in: themeStr)),
           let range = Range(match.range(at: 1), in: themeStr),
           let fontSize = Int(themeStr[range]) {
            config.elementTextFontSize = fontSize
        }

        // 8. entry placeholder: placeholder:\s*"([^"]*)"
        if let regex = try? NSRegularExpression(pattern: "placeholder:\\s*\"([^\"]*)\"", options: .caseInsensitive),
           let match = regex.firstMatch(in: themeStr, options: [], range: NSRange(themeStr.startIndex..., in: themeStr)),
           let range = Range(match.range(at: 1), in: themeStr) {
            config.placeholder = String(themeStr[range])
        }

        // 9. window width: window\s*\{[^}]*width:\s*([^;]+);
        if let regex = try? NSRegularExpression(pattern: "window\\s*\\{[^}]*width:\\s*([^;]+);", options: .caseInsensitive),
           let match = regex.firstMatch(in: themeStr, options: [], range: NSRange(themeStr.startIndex..., in: themeStr)),
           let range = Range(match.range(at: 1), in: themeStr) {
            config.windowWidth = String(themeStr[range]).trimmingCharacters(in: .whitespaces)
        }

        // 10. window padding: window\s*\{[^}]*padding:\s*([^;]+);
        if let regex = try? NSRegularExpression(pattern: "window\\s*\\{[^}]*padding:\\s*([^;]+);", options: .caseInsensitive),
           let match = regex.firstMatch(in: themeStr, options: [], range: NSRange(themeStr.startIndex..., in: themeStr)),
           let range = Range(match.range(at: 1), in: themeStr) {
            config.windowPadding = String(themeStr[range]).trimmingCharacters(in: .whitespaces)
        }

        return config
    }
}
