import Testing
@testable import darwin_shims

@Suite struct CommandTests {
    @Test func rofiTakesEverythingAsItsOwn() {
        #expect(Command(arguments: ["/usr/local/bin/rofi", "menubar", "status"]) == .rofi(["menubar", "status"]))
        #expect(Command(arguments: ["rofi"]) == .rofi([]))
        #expect(Command(arguments: ["darwin-shims", "rofi", "-dmenu", "-i"]) == .rofi(["-dmenu", "-i"]))
    }

    @Test func subcommands() {
        func parse(_ arguments: String...) -> Command { Command(arguments: ["darwin-shims"] + arguments) }
        #expect(parse("menubar", "signal", "8") == .menubar(["signal", "8"]))
        #expect(parse("notify", "-u", "low", "Hi") == .notify(["-u", "low", "Hi"]))
        #expect(parse("pick-color") == .pickColor)
        #expect(parse("lock-screen") == .lockScreen(checkOnly: false))
        #expect(parse("lock-screen", "--check") == .lockScreen(checkOnly: true))
        #expect(parse("toggle-display-preset", "A (1)", "B") == .toggleDisplayPreset("A (1)", "B"))
        #expect(parse("screen-insets") == .screenInsets)
        #expect(parse("set-wallpaper", "/a b.png") == .setWallpaper("/a b.png"))
        #expect(parse("--help") == .help)
    }

    @Test(arguments: [
        [], ["nope"], ["set-wallpaper"], ["toggle-display-preset", "A"], ["pick-color", "x"],
        // must not lock
        ["lock-screen", "--chekc"], ["lock-screen", "--check", "x"],
    ])
    func invalid(_ arguments: [String]) {
        guard case .invalid = Command(arguments: ["darwin-shims"] + arguments) else {
            Issue.record("\(arguments) was accepted")
            return
        }
    }

    @Test func menubarRequests() {
        #expect(MenubarClient.request(for: [])?["command"] as? String == "status")
        #expect(MenubarClient.request(for: ["signal", "10"])?["signal"] as? Int == 10)
        #expect(MenubarClient.request(for: ["refresh", "custom/x"])?["module"] as? String == "custom/x")
        #expect(MenubarClient.request(for: ["signal", "ten"]) == nil)
        #expect(MenubarClient.request(for: ["signal"]) == nil)
        #expect(MenubarClient.request(for: ["nope"]) == nil)
    }
}
