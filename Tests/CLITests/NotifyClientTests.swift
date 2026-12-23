import Foundation
import Testing
@testable import darwin_shims

@Suite struct NotifyClientTests {
    private func parse(_ arguments: String...) throws -> NotifyOptions { try NotifyOptions(arguments: arguments) }

    @Test func theWayScriptsCallIt() throws {
        let options = try parse(
            "--app-name=host", "-u", "low", "-n", "nix-mascot-sleepy", "-e", "-t", "3500",
            "-h", "string:synchronous:caffeinate", "Uncaffeinated", "Now I can sleep"
        )
        #expect(options.appName == "host")
        #expect(options.urgency == "low")
        #expect(options.icon == "nix-mascot-sleepy")
        #expect(options.isTransient)
        #expect(options.expireMilliseconds == 3_500)
        #expect(options.id == NotifyOptions.number(for: "caffeinate"))
        #expect(options.summary == "Uncaffeinated")
        #expect(options.body == "Now I can sleep")
        #expect(!options.waits)
    }

    @Test func optionForms() throws {
        #expect(try parse("--urgency", "critical", "S").urgency == "critical")
        #expect(try parse("-ucritical", "S").urgency == "critical")
        #expect(try parse("S", "-e").isTransient)
        #expect(try parse("-ep", "S").printsID)
        #expect(try parse("-ew", "S").wait)
        #expect(try parse("--", "-S", "-b").body == "-b")
        #expect(try parse("-c", "device", "-h", "int:value:40", "S").summary == "S")
        #expect(try parse("-h", "string:image-path:/a:b.png", "S").icon == "/a:b.png")
        #expect(try parse("-a", "one", "-a", "two", "S").appName == "two")
    }

    @Test(arguments: [
        [], ["-u"], ["-u", "high", "S"], ["-t", "soon", "S"], ["-r", "x", "S"], ["-h", "x", "S"],
        ["--nope", "S"], ["-z", "S"], ["--wait=1", "S"], ["a", "b", "c"],
    ])
    func invalid(_ arguments: [String]) {
        #expect(throws: NotifyOptions.Invalid.self) { try NotifyOptions(arguments: arguments) }
    }

    @Test func expiry() throws {
        #expect(try parse("S").expireMilliseconds == 10_000)
        #expect(try parse("-u", "low", "S").expireMilliseconds == 5_000)
        #expect(try parse("-u", "critical", "S").expireMilliseconds == 0)
        #expect(try parse("-t", "0", "S").expireMilliseconds == 0)
        #expect(try parse("-t", "-1", "S").expireMilliseconds == 10_000)
    }

    @Test func ids() throws {
        #expect(try parse("-r", "42", "S").id == 42)
        #expect(try parse("-r", "0", "S").id != 0)
        #expect(NotifyOptions.number(for: "a") == 0xE40C_292C)
        #expect(NotifyOptions.number(for: "a") != NotifyOptions.number(for: "b"))
    }

    @Test func actions() throws {
        let options = try parse("-A", "ask=Ask = Computer", "--action=Second", "S")
        #expect(options.actions == [.init(id: "ask", label: "Ask = Computer"), .init(id: "1", label: "Second")])
        #expect(options.waits)
        #expect(options.request(image: nil)["wait"] as? Bool == true)
        #expect(options.request(image: nil)["image"] == nil)
    }

    @Test func onlyIconNamesAreSent() throws {
        #expect(try parse("-n", "nix-mascot-turbo", "S").request(image: "/tmp/a.png")["icon"] as? String == "nix-mascot-turbo")
        #expect(try parse("-i", "/a/b.png", "S").request(image: "/tmp/a.png")["icon"] == nil)
        #expect(try parse("S").request(image: nil)["icon"] == nil)
    }

    @Test func text() throws {
        #expect(try parse("S", #"<b>1 &lt; 2</b>\n<a href="x">link</a> &amp;lt;"#).body == "1 < 2\nlink &lt;")
        #expect(try parse("S", "a < b > c").body == "a < b > c")
        #expect(try parse("<b>S</b>").summary == "<b>S</b>")
        // Nerd Font icons
        #expect(try parse("\u{F0EA} Copied:").summary == "Copied:")
        #expect(try parse("Lights \u{F0335} on").summary == "Lights on")
        #expect(try parse("Muted  \u{F075F}").summary == "Muted")
        #expect(try parse("S", "\u{F0EA} one\n\u{F0EA}  two").body == "one\ntwo")
        #expect(try parse("Gr\u{FC}\u{DF}e \u{1F389}").summary == "Gr\u{FC}\u{DF}e \u{1F389}")
        // Only an icon as the summary
        let icon = try parse("\u{F092D} ", "Not connected")
        #expect(icon.summary == "Not connected")
        #expect(icon.body.isEmpty)
        #expect(try parse("-a", "host", "\u{F092D}").summary == "host")
    }

    @Test func icons() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("icons-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let pixel = try #require(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="))
        for size in ["64x64", "512x512"] {
            let apps = root.appendingPathComponent("icons/hicolor/\(size)/apps")
            try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
            try pixel.write(to: apps.appendingPathComponent("mascot.png"))
        }
        let found = try #require(NotifyIcon.find("mascot", dataDirectories: ["", "/nowhere", root.path]))
        #expect(found.path.contains("512x512"))
        #expect(NotifyIcon.find(found.path, dataDirectories: []) == URL(fileURLWithPath: found.path))
        #expect(NotifyIcon.find(found.absoluteString, dataDirectories: [])?.path == found.path)
        #expect(NotifyIcon.find("other", dataDirectories: [root.path]) == nil)
        #expect(NotifyIcon.find("/nowhere.png", dataDirectories: []) == nil)

        let copy = try #require(NotifyIcon.temporaryCopy(of: found))
        defer { try? FileManager.default.removeItem(at: copy) }
        #expect(copy != found)
        #expect(FileManager.default.fileExists(atPath: copy.path))
        #expect(NotifyIcon.temporaryCopy(of: root) == nil)
    }
}
