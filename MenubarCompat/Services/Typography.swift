import AppKit
import CoreText

public final class Typography {
    public static let shared = Typography()

    private var fontCache: [String: NSFont] = [:]
    private let cacheLock = NSLock()

    private init() {}

    /// Returns an NSFont with CoreText cascade list fallback to installed Nerd Fonts
    /// so Waybar Nerd Font glyphs (like 󰏒) render cleanly in the macOS menu bar.
    public func statusFont(size: CGFloat = 14, weight: NSFont.Weight = .medium) -> NSFont {
        let cacheKey = "status-\(size)-\(weight.rawValue)"
        cacheLock.lock()
        if let cached = fontCache[cacheKey] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        let baseCT = NSFont.systemFont(ofSize: size, weight: weight) as CTFont

        let fallbackFontNames = [
            "SFProDisplay Nerd Font",
            "SFProDisplayNerdFont-Regular",
            "SFProDisplayNerdFont-Medium",
            "SF Pro Display Nerd Font",
            "JetBrainsMono Nerd Font Propo",
            "JetBrainsMono Nerd Font",
            "JetBrainsMonoNerdFont-Regular",
            "Inter Nerd Font",
            "DepartureMono Nerd Font",
            "Symbols Nerd Font",
            "GoMono Nerd Font"
        ]

        var cascadeDescriptors: [CTFontDescriptor] = []
        for name in fallbackFontNames {
            let desc = CTFontDescriptorCreateWithNameAndSize(name as CFString, size)
            cascadeDescriptors.append(desc)
        }

        let attributes: [CFString: Any] = [
            kCTFontCascadeListAttribute: cascadeDescriptors
        ]
        let descriptorWithCascade = CTFontDescriptorCreateWithAttributes(attributes as CFDictionary)
        let cascadedCTFont = CTFontCreateCopyWithAttributes(baseCT, size, nil, descriptorWithCascade)
        let result = cascadedCTFont as NSFont

        cacheLock.lock()
        fontCache[cacheKey] = result
        cacheLock.unlock()

        return result
    }
}
