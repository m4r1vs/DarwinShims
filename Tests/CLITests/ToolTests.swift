import AppKit
import Testing
@testable import darwin_shims

@Suite struct ToolTests {
    @Test func colorsAreLowercaseHex() {
        #expect(PickColor.hex(NSColor(srgbRed: 1, green: 0.5, blue: 0, alpha: 1)) == "#ff8000")
        #expect(PickColor.hex(NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)) == "#000000")
    }

    @Test func insetsRoundUp() {
        let insets = ScreenInsets.Insets(
            frame: NSRect(x: -1800, y: 40, width: 1800, height: 1169),
            visible: NSRect(x: -1800, y: 110.5, width: 1800, height: 1061)
        )
        #expect(insets.x == -1800)
        #expect(insets.w == 1800)
        #expect(insets.top == 38)
        #expect(insets.bottom == 71)
        #expect(insets.left == 0)
        #expect(insets.right == 0)
    }
}
