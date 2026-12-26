import AppKit
import CoreText
import ShimsUI
import SwiftUI

public final class Typography {
    public static let shared = Typography()

    private var fontCache: [String: NSFont] = [:]
    private let cacheLock = NSLock()

    private init() {}

    /// Registers all bundled .otf fonts using CTFontManagerRegisterFontsForURL.
    public static func registerBundledFonts() {
        let fontNames = [
            "Reforma2018-Blanca",
            "Reforma2018-BlancaItalica",
            "Reforma2018-Gris",
            "Reforma2018-GrisItalica",
            "Reforma2018-Negra",
            "Reforma2018-NegraItalica"
        ]

        // 1. Explicit lookup by name in app bundle
        for name in fontNames {
            if let url = Bundle.main.url(forResource: name, withExtension: "otf") {
                var error: Unmanaged<CFError>?
                _ = CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)
            }
        }

        // 2. Discover any additional bundled .otf fonts in Resources root
        if let urls = Bundle.main.urls(forResourcesWithExtension: "otf", subdirectory: nil) {
            for url in urls {
                var error: Unmanaged<CFError>?
                _ = CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)
            }
        }

        // 3. Discover in "Fonts" subdirectory if present
        if let subUrls = Bundle.main.urls(forResourcesWithExtension: "otf", subdirectory: "Fonts") {
            for url in subUrls {
                var error: Unmanaged<CFError>?
                _ = CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)
            }
        }
    }

    /// The system's font, with the icons of installed Nerd Fonts.
    public func nsFont(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        let cacheKey = "\(weight.rawValue)-\(size)"
        cacheLock.lock()
        if let cached = fontCache[cacheKey] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        let base = NSFont.systemFont(ofSize: size, weight: weight)

        let fallbackFontNames = [
            "SFProDisplay Nerd Font",
            "SFProDisplayNerdFont-Regular",
            "SFProDisplayNerdFont-Medium",
            "SF Pro Display Nerd Font",
            "JetBrainsMono Nerd Font",
            "JetBrainsMonoNerdFont-Regular",
            "JetBrainsMono Nerd Font Propo",
            "Inter Nerd Font",
            "DepartureMono Nerd Font",
            "Symbols Nerd Font"
        ]

        let result = NerdFont.cascade(base, size: size, families: fallbackFontNames)

        cacheLock.lock()
        fontCache[cacheKey] = result
        cacheLock.unlock()

        return result
    }
}

extension Font {
    static func picker(size: CGFloat, weight: NSFont.Weight = .regular) -> Font {
        Font(Typography.shared.nsFont(size: size, weight: weight))
    }
}
