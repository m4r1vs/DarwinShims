import Foundation
import Testing
@testable import RofiFeature

let sampleMenuEntries = [
    MenuBarEntry(title: "Photo Merge", parentPath: ["Photo"], shortcut: nil),
    MenuBarEntry(title: "Export…", parentPath: ["File"], shortcut: "⇧⌘E"),
    MenuBarEntry(title: "Edit in Adobe Photoshop…", parentPath: ["Photo", "Edit In"], shortcut: "⌘E"),
    MenuBarEntry(title: "New Folder", parentPath: ["File"], shortcut: "⇧⌘N")
]

@Suite struct MenuBarManagerTests {
    @Test func formatsShortcuts() throws {
        #expect(MenuBarManager.formatShortcut(cmdChar: "e", cmdGlyph: nil, virtualKey: nil, modifiers: 0) == "⌘E", "Default modifier adds Command")
        #expect(MenuBarManager.formatShortcut(cmdChar: "s", cmdGlyph: nil, virtualKey: nil, modifiers: 1) == "⇧⌘S", "Shift + Command")
        #expect(MenuBarManager.formatShortcut(cmdChar: "p", cmdGlyph: nil, virtualKey: nil, modifiers: 7) == "⌃⌥⇧⌘P", "Control + Option + Shift + Command order")
        #expect(MenuBarManager.formatShortcut(cmdChar: "a", cmdGlyph: nil, virtualKey: nil, modifiers: 8) == "A", "NoCommand omits Command symbol")
        #expect(MenuBarManager.formatShortcut(cmdChar: nil, cmdGlyph: 0x0B, virtualKey: nil, modifiers: 12) == "⌃↩", "Control + NoCommand + Return glyph")
        #expect(MenuBarManager.formatShortcut(cmdChar: nil, cmdGlyph: 0x68, virtualKey: nil, modifiers: 0) == "⌘↑", "Up arrow glyph")
        #expect(MenuBarManager.formatShortcut(cmdChar: nil, cmdGlyph: 0x70, virtualKey: nil, modifiers: 0) == "⌘F2", "Function key glyph F2")
        #expect(MenuBarManager.formatShortcut(cmdChar: nil, cmdGlyph: nil, virtualKey: 53, modifiers: 8) == "⎋", "Virtual key fallback for Escape")
        #expect(MenuBarManager.formatShortcut(cmdChar: nil, cmdGlyph: nil, virtualKey: nil, modifiers: 0) == nil, "Nil when no key info")
    }

    @Test func listsPinnedEntriesFirst() throws {
        let converted = MenuBarManager.toRofiItems(
            entries: sampleMenuEntries,
            pinnedKeys: ["Photo › Edit In › Edit in Adobe Photoshop…"]
        )
        #expect(converted.count == 4, "Converted 4 menu entries")
        #expect(converted[0].displayText == "Edit in Adobe Photoshop…", "Pinned entry moved to index 0")
        #expect(converted[0].isPinned, "Index 0 marked isPinned")
        #expect(converted[0].subtitle == "Photo › Edit In  ·  ⌘E", "Breadcrumb + shortcut subtitle")
        #expect(converted[1].displayText == "Photo Merge", "Unpinned items preserve original menu order")
        #expect(converted[1].subtitle == "Photo", "Breadcrumb without shortcut omits separator")
    }
}
