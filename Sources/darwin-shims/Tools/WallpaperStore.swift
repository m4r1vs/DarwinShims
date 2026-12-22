import Foundation

/// The content of WallpaperAgent's Index.plist. The format is undocumented.
///
/// "Show on all Spaces" is on when the image lives in `AllSpacesAndDisplays`
/// (and `SystemDefault`) while `Spaces` and `Displays` are empty.
struct WallpaperStore {
    typealias Section = [String: Any]

    static let imageProvider = "com.apple.wallpaper.choice.image"

    let root: [String: Any]

    init?(data: Data) {
        guard let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return nil
        }
        self.root = root
    }

    init(root: [String: Any]) {
        self.root = root
    }

    func encoded() throws -> Data {
        try Self.binaryPlist(root)
    }

    /// `URL` would decompose umlauts and keep some reserved characters, but the
    /// store is compared with this string later, so keep the bytes of the path.
    static func fileURL(_ path: String) -> String {
        "file://" + path.utf8.map { byte in
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
                 UInt8(ascii: "0")...UInt8(ascii: "9"),
                 UInt8(ascii: "/"), UInt8(ascii: "_"), UInt8(ascii: "."), UInt8(ascii: "-"), UInt8(ascii: "~"):
                return String(UnicodeScalar(byte))
            default:
                return String(format: "%%%02X", byte)
            }
        }.joined()
    }

    /// The same store with `image` on every Space and display. Placement, color
    /// and screen saver settings are kept.
    func showingEverywhere(_ image: String, now: Date) throws -> WallpaperStore {
        let configuration: [String: Any] = ["type": "imageFile", "url": ["relative": Self.fileURL(image)]]
        let choice: [String: Any] = [
            "Configuration": try Self.binaryPlist(configuration),
            "Files": [Any](),
            "Provider": Self.imageProvider,
        ]
        let content: [String: Any] = [
            "Choices": [choice],
            "EncodedOptionValues": try existingOptionValues ?? Self.binaryPlist(["values": [String: Any]()]),
            "Shuffle": "$null",
        ]
        var section: Section = [
            "Desktop": ["Content": content, "LastSet": now, "LastUse": now] as [String: Any],
            "Type": "individual",
        ]
        if let idle = existingIdle { section["Idle"] = idle }

        var new = root
        new["AllSpacesAndDisplays"] = section
        new["SystemDefault"] = section
        new["Displays"] = [String: Any]()
        new["Spaces"] = [String: Any]()
        return WallpaperStore(root: new)
    }

    /// Whether `image` is set for all Spaces and nothing overrides it.
    func shows(_ image: String) -> Bool {
        Self.imageURL(of: Self.desktopChoice(root["AllSpacesAndDisplays"])) == Self.fileURL(image)
            && !hasPerSpaceDesktop
    }

    private static func binaryPlist(_ value: Any) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
    }

    private static func desktopChoice(_ section: Any?) -> [String: Any]? {
        let desktop = (section as? Section)?["Desktop"] as? [String: Any]
        let content = desktop?["Content"] as? [String: Any]
        return (content?["Choices"] as? [Any])?.first as? [String: Any]
    }

    private static func imageURL(of choice: [String: Any]?) -> String? {
        guard let choice, choice["Provider"] as? String == imageProvider else { return nil }
        if let data = choice["Configuration"] as? Data,
           let configuration = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
           let relative = (configuration["url"] as? [String: Any])?["relative"] as? String, !relative.isEmpty {
            return relative
        }
        return ((choice["Files"] as? [Any])?.first as? [String: Any])?["relative"] as? String
    }

    private static func values(_ dictionary: Any?) -> [Any] {
        (dictionary as? [String: Any]).map { all in all.keys.sorted().compactMap { all[$0] } } ?? []
    }

    /// Every section of the store, most general first.
    private var sections: [Section] {
        var all: [Any?] = [root["SystemDefault"], root["AllSpacesAndDisplays"]]
        all += Self.values(root["Displays"])
        for space in Self.values(root["Spaces"]) {
            all.append((space as? Section)?["Default"])
            all += Self.values((space as? Section)?["Displays"])
        }
        return all.compactMap { $0 as? Section }
    }

    private var existingOptionValues: Data? {
        for section in sections where Self.imageURL(of: Self.desktopChoice(section)) != nil {
            let content = (section["Desktop"] as? [String: Any])?["Content"] as? [String: Any]
            if let values = content?["EncodedOptionValues"] as? Data { return values }
        }
        return nil
    }

    private var existingIdle: [String: Any]? {
        sections.lazy.compactMap { $0["Idle"] as? [String: Any] }.first
    }

    private var hasPerSpaceDesktop: Bool {
        var overrides = Self.values(root["Displays"])
        for case let space as Section in Self.values(root["Spaces"]) {
            if let own = space["Default"] { overrides.append(own) }
            overrides += Self.values(space["Displays"])
        }
        return overrides.contains { Self.desktopChoice($0) != nil }
    }
}
