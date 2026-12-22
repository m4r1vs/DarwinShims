import AppKit
import CoreText
import SwiftUI

public enum ReformaStyle: String, CaseIterable {
    case gris = "Reforma2018-Gris"                 // Primary: list rows, search input
    case grisItalica = "Reforma2018-GrisItalica"
    case blanca = "Reforma2018-Blanca"             // Secondary: subtitles, info, placeholders
    case blancaItalica = "Reforma2018-BlancaItalica"
    case negra = "Reforma2018-Negra"               // Bold: prompt, headers
    case negraItalica = "Reforma2018-NegraItalica"
}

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

    /// Returns an NSFont configured with Reforma 2018 and CoreText cascade list fallback
    /// to SFProDisplay Nerd Font (and other installed Nerd Fonts) for seamless icon rendering.
    public func nsFont(style: ReformaStyle, size: CGFloat) -> NSFont {
        let cacheKey = "\(style.rawValue)-\(size)"
        cacheLock.lock()
        if let cached = fontCache[cacheKey] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        // 1. Resolve base font
        let baseCT: CTFont
        if let customFont = NSFont(name: style.rawValue, size: size) {
            baseCT = customFont as CTFont
        } else {
            let weight: NSFont.Weight
            switch style {
            case .blanca, .blancaItalica: weight = .light
            case .gris, .grisItalica: weight = .regular
            case .negra, .negraItalica: weight = .bold
            }
            baseCT = NSFont.systemFont(ofSize: size, weight: weight) as CTFont
        }

        // 2. Build cascade list fallback descriptors prioritizing SFProDisplay Nerd Font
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

    /// Returns a SwiftUI Font configured with Reforma 2018 and Nerd Font cascade fallback.
    public func font(style: ReformaStyle, size: CGFloat) -> Font {
        Font(nsFont(style: style, size: size))
    }
}

// SwiftUI Font Extensions
extension Font {
    /// Primary list text, search input, active labels
    public static func reformaGris(size: CGFloat) -> Font {
        Typography.shared.font(style: .gris, size: size)
    }

    /// Secondary text, subtitles, info annotations
    public static func reformaBlanca(size: CGFloat) -> Font {
        Typography.shared.font(style: .blanca, size: size)
    }

    /// Bold text, headers, prompt labels
    public static func reformaNegra(size: CGFloat) -> Font {
        Typography.shared.font(style: .negra, size: size)
    }
}
