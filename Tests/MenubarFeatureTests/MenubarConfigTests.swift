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
        #expect(full.sfSymbol == "bolt")

        let bare = ModuleConfig(id: "custom/y", dict: ["exec": "run"])
        #expect(bare.signal == nil)
        #expect(bare.interval == nil)
        #expect(bare.format == "{}")
        #expect(bare.tooltip)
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
