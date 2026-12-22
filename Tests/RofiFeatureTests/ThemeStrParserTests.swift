import Foundation
import Testing
@testable import RofiFeature

@Suite struct ThemeStrParserTests {
    @Test func parsesTheThemesInUse() throws {
        // 1.1: 1-Column List Layout
        let theme1 = "listview { columns: 1; }"
        let config1 = ThemeStrParser.parse(themeStr: theme1)
        #expect(config1.columns == 1, "Theme 1: columns == 1")
        #expect(config1.listviewEnabled, "Theme 1: listviewEnabled == true")

        // 1.2: 3x4 Wallpaper Grid with 200px icons
        let themeWallpaper = "window { padding: 15% 25%; } listview { dynamic: true; columns: 3; lines: 4; spacing: 20px; } element { orientation: vertical; } element-icon { size: 200px; }"
        let configWallpaper = ThemeStrParser.parse(themeStr: themeWallpaper)
        #expect(configWallpaper.columns == 3, "Wallpaper: columns == 3")
        #expect(configWallpaper.lines == 4, "Wallpaper: lines == 4")
        #expect(configWallpaper.orientation == "vertical", "Wallpaper: orientation == vertical")
        #expect(configWallpaper.iconSize == 200, "Wallpaper: iconSize == 200")
        #expect(configWallpaper.listviewEnabled, "Wallpaper: listviewEnabled == true")

        // 1.3: 12x8 Emoji Grid with 50px icons and hidden text
        let themeEmoji = "listview { dynamic: true; columns: 12; lines: 8; } element-text { enabled: false; } element-icon { size: 50px; }"
        let configEmoji = ThemeStrParser.parse(themeStr: themeEmoji)
        #expect(configEmoji.columns == 12, "Emoji: columns == 12")
        #expect(configEmoji.lines == 8, "Emoji: lines == 8")
        #expect(configEmoji.iconSize == 50, "Emoji: iconSize == 50")
        #expect(!configEmoji.elementTextEnabled, "Emoji: elementTextEnabled == false")
        #expect(configEmoji.listviewEnabled, "Emoji: listviewEnabled == true")

        // 1.4: Compact Input-Only Bar (56pt bar)
        let themeCompact = "window { width: 500px; padding: 20px; } listview { enabled: false; }"
        let configCompact = ThemeStrParser.parse(themeStr: themeCompact)
        #expect(!configCompact.listviewEnabled, "Compact: listviewEnabled == false")

        // 1.5: Merged Theme Strings
        var configMerged = ThemeConfig()
        configMerged = ThemeStrParser.parse(themeStr: "listview { columns: 5; }", existing: configMerged)
        configMerged = ThemeStrParser.parse(themeStr: "element-icon { size: 48px; }", existing: configMerged)
        configMerged = ThemeStrParser.parse(themeStr: "entry { placeholder: \"Type here...\"; }", existing: configMerged)
        #expect(configMerged.columns == 5, "Merged: columns == 5")
        #expect(configMerged.iconSize == 48, "Merged: iconSize == 48")
        #expect(configMerged.placeholder == "Type here...", "Merged: placeholder preserved")

        // 1.6: Case Insensitivity & Extra Whitespace
        let themeMessy = "   LISTVIEW   {   COLUMNS:   7   ;   LINES:   9   ;   }   ELEMENT-ICON   {   SIZE:   96px   ;   }   "
        let configMessy = ThemeStrParser.parse(themeStr: themeMessy)
        #expect(configMessy.columns == 7, "Messy: columns == 7 (case & whitespace insensitive)")
        #expect(configMessy.lines == 9, "Messy: lines == 9")
        #expect(configMessy.iconSize == 96, "Messy: iconSize == 96")

        // 1.7: Malformed / Garbage Input Falls Back to Defaults
        let themeGarbage = "random text { not: valid; columns: invalid; } unclosed"
        let configGarbage = ThemeStrParser.parse(themeStr: themeGarbage)
        #expect(configGarbage.columns == 1, "Garbage: defaults to columns == 1")
        #expect(configGarbage.listviewEnabled, "Garbage: defaults to listviewEnabled == true")
    }

    @Test func parsesFontSizes() throws {
        let emojiTheme = """
        listview { columns: 10; lines: 7; }
        element-icon { enabled: false; }
        element-text { enabled: true; font: "Apple Color Emoji 26"; horizontal-align: 0.5; }
        """
        let parsedEmoji = ThemeStrParser.parse(themeStr: emojiTheme)
        #expect(parsedEmoji.columns == 10, "Emoji theme columns == 10")
        #expect(!parsedEmoji.iconEnabled, "Emoji theme iconEnabled == false")
        #expect(parsedEmoji.elementTextEnabled, "Emoji theme elementTextEnabled == true")
        #expect(parsedEmoji.elementTextFontSize == 26, "Emoji theme elementTextFontSize == 26")
    }
}
