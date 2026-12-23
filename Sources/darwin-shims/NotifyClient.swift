import Foundation
import ImageIO
import ShimsCore
import UniformTypeIdentifiers

/// What a notify-send command line asks for.
struct NotifyOptions: Equatable {
    struct Action: Equatable {
        var id: String
        var label: String
    }

    struct Invalid: Error {
        var reason: String
    }

    var summary = ""
    var body = ""
    var appName = ""
    var icon: String?
    var urgency = "normal"
    /// Milliseconds as given; nil or negative leaves the choice to us, 0 means never.
    var expireTime: Int?
    /// A notification with the same number replaces the one before it.
    var id = UInt32.random(in: 1...UInt32.max)
    var printsID = false
    var isTransient = false
    var wait = false
    var actions: [Action] = []

    /// notify-send waits for an answer as soon as there is a button.
    var waits: Bool { wait || !actions.isEmpty }

    var expireMilliseconds: Int {
        if let expireTime, expireTime >= 0 { return expireTime }
        switch urgency {
        case "low": return 5_000
        case "critical": return 0
        default: return 10_000
        }
    }

    private static let shortNames: [Character: String] = [
        "u": "urgency", "t": "expire-time", "a": "app-name", "i": "icon", "n": "app-icon",
        "c": "category", "h": "hint", "A": "action", "r": "replace-id",
        "e": "transient", "p": "print-id", "w": "wait",
    ]
    private static let flags: Set = ["transient", "print-id", "wait"]

    init(arguments: [String]) throws {
        var positional: [String] = []
        var rest = arguments[...]
        while let argument = rest.popFirst() {
            if argument == "--" {
                positional += rest
                break
            }
            guard argument.hasPrefix("-"), argument.count > 1 else {
                positional.append(argument)
                continue
            }
            let name: String
            var value: String?
            if argument.hasPrefix("--") {
                let parts = argument.dropFirst(2).split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                name = String(parts[0])
                value = parts.count > 1 ? String(parts[1]) : nil
            } else {
                let letters = argument.dropFirst()
                guard let long = Self.shortNames[letters.first!] else {
                    throw Invalid(reason: "unknown option \(argument)")
                }
                name = long
                let attached = String(letters.dropFirst())
                if Self.flags.contains(name) {
                    // -ep is -e -p
                    if !attached.isEmpty { rest = ["-" + attached] + rest }
                } else if !attached.isEmpty {
                    value = attached
                }
            }
            if Self.flags.contains(name) {
                guard value == nil else { throw Invalid(reason: "--\(name) takes no value") }
                switch name {
                case "transient": isTransient = true
                case "print-id": printsID = true
                default: wait = true
                }
                continue
            }
            guard Self.shortNames.values.contains(name) else { throw Invalid(reason: "unknown option --\(name)") }
            guard let value = value ?? rest.popFirst() else { throw Invalid(reason: "--\(name) needs a value") }
            try set(name, to: value)
        }

        guard (1...2).contains(positional.count) else {
            throw Invalid(reason: positional.isEmpty ? "missing summary" : "too many arguments")
        }
        summary = NotifyText.plain(positional[0])
        body = positional.count > 1 ? NotifyText.plain(NotifyText.withoutMarkup(positional[1])) : ""
        // Nothing but an icon glyph: macOS shows no notification without text
        if summary.isEmpty { (summary, body) = (body, "") }
        if summary.isEmpty { summary = appName.isEmpty ? "Notification" : appName }
    }

    private mutating func set(_ name: String, to value: String) throws {
        switch name {
        case "urgency":
            guard ["low", "normal", "critical"].contains(value) else {
                throw Invalid(reason: "unknown urgency '\(value)'")
            }
            urgency = value
        case "expire-time":
            guard let time = Int(value) else { throw Invalid(reason: "invalid time '\(value)'") }
            expireTime = time
        case "replace-id":
            guard let number = UInt32(value) else { throw Invalid(reason: "invalid id '\(value)'") }
            // 0 is "replaces nothing"
            if number != 0 { id = number }
        case "app-name": appName = value
        case "icon", "app-icon": icon = value
        case "action":
            // NAME=Text, or only the text, which is then known by its position
            if let equals = value.firstIndex(of: "=") {
                actions.append(Action(
                    id: String(value[..<equals]),
                    label: NotifyText.plain(String(value[value.index(after: equals)...]))
                ))
            } else {
                actions.append(Action(id: String(actions.count), label: NotifyText.plain(value)))
            }
        case "hint":
            // TYPE:NAME:VALUE; only the hints that macOS has something for
            let parts = value.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 3 else { throw Invalid(reason: "invalid hint '\(value)'") }
            switch parts[1] {
            case "synchronous", "x-canonical-private-synchronous": id = Self.number(for: parts[2])
            case "image-path": icon = parts[2]
            case "transient": isTransient = ["true", "1"].contains(parts[2].lowercased())
            default: break
            }
        default: break
        }
    }

    /// The same number for the same tag in every process (FNV-1a), unlike `hashValue`.
    static func number(for tag: String) -> UInt32 {
        let hash = tag.utf8.reduce(UInt32(2_166_136_261)) { ($0 ^ UInt32($1)) &* 16_777_619 }
        return max(hash, 1)
    }

    func request(image: String?) -> Message {
        var message: Message = [
            "service": "notify",
            "command": "show",
            "id": Int(id),
            "title": summary,
            "body": body,
            "group": appName,
            "expire_ms": expireMilliseconds,
            "transient": isTransient,
            "wait": waits,
            "actions": actions.map { ["id": $0.id, "label": $0.label] },
        ]
        // A name, not a file: the app may have a sender with this icon
        if let icon, !icon.contains("/") { message["icon"] = icon }
        if let image { message["image"] = image }
        return message
    }
}

/// Turns text meant for a Linux notification daemon into what macOS can show.
enum NotifyText {
    /// The body may hold Pango markup and, as notify-send allows, `\n` for a new line.
    static func withoutMarkup(_ text: String) -> String {
        var text = text
            .replacingOccurrences(of: #"\n"#, with: "\n")
            .replacingOccurrences(of: #"</?(b|i|u|a|img)(\s[^<>]*)?/?>"#, with: "", options: [.regularExpression, .caseInsensitive])
        // &amp; last, or "&amp;lt;" would be decoded twice
        for (entity, character) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&#39;", "'"), ("&amp;", "&")] {
            text = text.replacingOccurrences(of: entity, with: character)
        }
        return text
    }

    /// Drops Nerd Font icons with the space around them. They live in the private
    /// use areas, and Notification Center draws a box for each.
    static func plain(_ text: String) -> String {
        text.replacingOccurrences(
            of: #"[ \t]*[\x{E000}-\x{F8FF}\x{F0000}-\x{FFFFD}\x{100000}-\x{10FFFD}]+[ \t]*"#,
            with: " ",
            options: .regularExpression
        )
        .replacingOccurrences(of: #"(?m)^ | $"#, with: "", options: .regularExpression)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum NotifyIcon {
    /// Resolves what notify-send takes as an icon: a path, a file URL, or the
    /// name of an icon in the hicolor theme below one of `XDG_DATA_DIRS`.
    static func find(_ icon: String, dataDirectories: [String]) -> URL? {
        let files = FileManager.default
        if icon.contains("/") {
            let url = icon.hasPrefix("file://") ? URL(string: icon) : URL(fileURLWithPath: (icon as NSString).expandingTildeInPath)
            return url.flatMap { files.fileExists(atPath: $0.path) ? $0 : nil }
        }
        for directory in dataDirectories where !directory.isEmpty {
            let theme = URL(fileURLWithPath: directory).appendingPathComponent("icons/hicolor")
            let sizes = (try? files.contentsOfDirectory(atPath: theme.path)) ?? []
            // "512x512" → 512, the largest first
            for size in sizes.sorted(by: { width($0) > width($1) }) {
                let url = theme.appendingPathComponent("\(size)/apps/\(icon).png")
                if files.fileExists(atPath: url.path) { return url }
            }
        }
        return nil
    }

    private static func width(_ size: String) -> Int {
        Int(size.prefix { $0.isNumber }) ?? 0
    }

    /// A small PNG copy, because macOS takes the attached file away and knows few
    /// formats. nil if the file is not an image.
    static func temporaryCopy(of url: URL) -> URL? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 512,
        ]
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("darwin-shims-\(UUID().uuidString).png")
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let target = CGImageDestinationCreateWithURL(copy as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(target, image, nil)
        return CGImageDestinationFinalize(target) ? copy : nil
    }
}

/// notify-send for macOS: the app shows the notification, this waits for the answer.
enum NotifyClient {
    static let usage = "usage: darwin-shims notify [notify-send options] <summary> [body]"

    static func run(_ arguments: [String]) -> Never {
        let options: NotifyOptions
        do {
            options = try NotifyOptions(arguments: arguments)
        } catch {
            let reason = (error as? NotifyOptions.Invalid)?.reason ?? "\(error)"
            fail("darwin-shims notify: \(reason)\n\(usage)", code: 2)
        }

        let directories = (ProcessInfo.processInfo.environment["XDG_DATA_DIRS"] ?? "").components(separatedBy: ":")
        let image = options.icon
            .flatMap { NotifyIcon.find($0, dataDirectories: directories) }
            .flatMap(NotifyIcon.temporaryCopy)

        let daemon = Daemon.connect()
        // Scripts must not hang if macOS never answers the app
        daemon.setReceiveTimeout(seconds: 5)
        let reply = daemon.send(options.request(image: image?.path)) ? daemon.receive() : nil
        // Gone already if macOS took it
        if let image { try? FileManager.default.removeItem(at: image) }
        guard reply?["status"] as? String == "delivered" else {
            fail("darwin-shims notify: \(reply?["message"] as? String ?? "DarwinShims did not answer")")
        }

        // Shown: from here on nothing is a failure, or callers would show it again
        if options.printsID {
            print(options.id)
            fflush(stdout)
        }
        if options.waits {
            daemon.setReceiveTimeout(seconds: 0)
            if let action = daemon.receive()?["action"] as? String { print(action) }
        }
        exit(0)
    }
}
