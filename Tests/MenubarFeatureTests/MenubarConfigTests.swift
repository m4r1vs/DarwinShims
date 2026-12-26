import AppKit
import Foundation
import ShimsCore
import Testing
@testable import MenubarFeature

@Suite struct MenubarConfigTests {
    @Test func readsWaybarModules() {
        let full = ModuleConfig(id: "custom/x", dict: [
            "exec": "run", "signal": 8, "interval": 30, "on-click": "a", "on-click-right": "b",
            "return-type": "json", "tooltip": false, "sf-symbol": "bolt", "format": "{} !",
        ])
        #expect(full.signal == 8)
        #expect(full.interval == 30)
        #expect(full.onClick == "a")
        #expect(full.onClickRight == "b")
        #expect(full.returnType == "json")
        #expect(!full.tooltip)
        #expect(full.sfSymbol(for: nil) == "bolt")
        #expect(full.sfSymbol(for: "any") == "bolt")

        let bare = ModuleConfig(id: "custom/y", dict: ["exec": "run"])
        #expect(bare.signal == nil)
        #expect(bare.interval == nil)
        #expect(bare.format == "{}")
        #expect(bare.tooltip)
    }

    @Test func imageReplacesTheSymbol() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).svg")
        try Data("""
        <svg xmlns="http://www.w3.org/2000/svg" width="72" height="36" viewBox="0 0 2 1">
          <path d="M0 0H2V1H0Z"/>
        </svg>
        """.utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        let icon = try #require(StatusItemController.loadIcon(
            ModuleConfig(id: "x", dict: ["image": file.path, "sf-symbol": "bolt"]), alt: nil
        ))
        #expect(icon.size == NSSize(width: 36, height: 18))
        #expect(icon.isTemplate)

        // A missing file must not leave the item without an icon.
        let missing = ModuleConfig(id: "x", dict: ["image": "/nonexistent.svg", "sf-symbol": "bolt"])
        #expect(StatusItemController.loadIcon(missing, alt: nil)?.isTemplate == true)
        #expect(StatusItemController.loadIcon(ModuleConfig(id: "x", dict: [:]), alt: nil) == nil)
    }

    @Test func picksTheSymbolByAlt() {
        let symbols = ["on": "bolt", "off": "moon"]
        let config = ModuleConfig(id: "x", dict: ["sf-symbol": symbols])
        #expect(config.sfSymbol(for: "on") == "bolt")
        #expect(config.sfSymbol(for: "off") == "moon")
        #expect(config.sfSymbol(for: "other") == nil)
        #expect(config.sfSymbol(for: nil) == nil)
        #expect(StatusItemController.loadIcon(config, alt: "on")?.isTemplate == true)
        // Without a symbol, the item shows its text
        #expect(StatusItemController.loadIcon(config, alt: "other") == nil)

        let fallback = ModuleConfig(id: "x", dict: ["sf-symbol": symbols.merging(["default": "star"]) { $1 }])
        #expect(fallback.sfSymbol(for: "on") == "bolt")
        #expect(fallback.sfSymbol(for: "other") == "star")
        #expect(fallback.sfSymbol(for: nil) == "star")
    }

    @Test func parsesJSONOutput() {
        let output = WaybarScriptOutput.parse(
            rawOutput: "noise\n{\"text\": \"up\", \"tooltip\": \"a\\nb\", \"class\": [\"on\", \"ok\"], \"alt\": \"x\"}\n",
            returnType: "json"
        )
        #expect(output == WaybarScriptOutput(text: "up", tooltip: "a\nb", cssClass: "on ok", alt: "x"))
        #expect(WaybarScriptOutput.parse(rawOutput: "not json", returnType: "json").text.isEmpty)
    }

    @Test func parsesPlainOutput() {
        #expect(WaybarScriptOutput.parse(rawOutput: "up\nmore\ninfo\n", returnType: "text")
            == WaybarScriptOutput(text: "up", tooltip: "more\ninfo"))
        #expect(WaybarScriptOutput.parse(rawOutput: " \n", returnType: "text").text.isEmpty)
    }

    /// An item without signal and interval must not make the whole reply unencodable.
    @Test func statusOfABareItemIsEncodable() {
        let status: Message = ["signal": Optional<Int>.none as Any, "interval": Optional<Double>.none as Any]
        #expect(Wire.encode(["items": [status]]) != nil)
    }
}
