import Foundation
import Testing
@testable import darwin_shims

@Suite struct WallpaperStoreTests {
    private let image = "/tmp/ä b (1)&#%.png"

    private func plist(_ value: Any) -> Data {
        try! PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
    }

    private func section(image: String, options: Data? = nil, idle: String? = nil) -> [String: Any] {
        var content: [String: Any] = ["Choices": [[
            "Configuration": plist(["type": "imageFile", "url": ["relative": image]]),
            "Files": [Any](),
            "Provider": WallpaperStore.imageProvider,
        ] as [String: Any]]]
        if let options { content["EncodedOptionValues"] = options }
        var section: [String: Any] = ["Desktop": ["Content": content], "Type": "individual"]
        if let idle { section["Idle"] = ["Name": idle] }
        return section
    }

    /// One Space overrides the picture, so "Show on all Spaces" is off.
    private func perSpaceStore(options: Data) -> WallpaperStore {
        WallpaperStore(root: [
            "AllSpacesAndDisplays": section(image: "file:///old.png", options: options, idle: "aerial"),
            "SystemDefault": ["Type": "individual"],
            "Displays": [String: Any](),
            "Spaces": ["SPACE": ["Default": section(image: "file:///other.png"), "Displays": [String: Any]()]],
            "Unknown": "kept",
        ])
    }

    @Test func showsTheImageEverywhere() throws {
        let options = plist(["values": ["placement": "fill"]])
        let old = perSpaceStore(options: options)
        #expect(!old.shows("/old.png"))

        let written = try old.showingEverywhere(image, now: Date()).encoded()
        let new = try #require(WallpaperStore(data: written))
        #expect(new.shows(image))
        #expect(!new.shows("/tmp/other.png"))
        #expect((new.root["Spaces"] as? [String: Any])?.isEmpty == true)
        #expect((new.root["Displays"] as? [String: Any])?.isEmpty == true)
        #expect(new.root["Unknown"] as? String == "kept")

        let everywhere = try #require(new.root["AllSpacesAndDisplays"] as? [String: Any])
        let content = (everywhere["Desktop"] as? [String: Any])?["Content"] as? [String: Any]
        #expect(content?["EncodedOptionValues"] as? Data == options)
        #expect((everywhere["Idle"] as? [String: Any])?["Name"] as? String == "aerial")
    }

    @Test func escapesPathsLikeAFileURL() {
        #expect(WallpaperStore.fileURL(image) == "file:///tmp/%C3%A4%20b%20%281%29%26%23%25.png")
    }

    @Test func rejectsWhatIsNotAPropertyList() {
        #expect(WallpaperStore(data: Data("nope".utf8)) == nil)
    }
}
