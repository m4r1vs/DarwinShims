import AppKit
import CoreText

/// Falls back to installed Nerd Fonts, so the icon glyphs in script output render.
public enum NerdFont {
    public static func cascade(_ base: NSFont, size: CGFloat, families: [String]) -> NSFont {
        let fallbacks = families.map { CTFontDescriptorCreateWithNameAndSize($0 as CFString, size) }
        let descriptor = CTFontDescriptorCreateWithAttributes(
            [kCTFontCascadeListAttribute: fallbacks] as CFDictionary
        )
        return CTFontCreateCopyWithAttributes(base as CTFont, size, nil, descriptor) as NSFont
    }
}
