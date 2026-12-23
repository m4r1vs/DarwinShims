import Foundation

/// What a command line asks for.
enum Command: Equatable {
    case rofi([String])
    case menubar([String])
    case notify([String])
    case pickColor
    case lockScreen(checkOnly: Bool)
    case toggleDisplayPreset(String, String)
    case screenInsets
    case setWallpaper(String)
    case help
    case invalid(String)

    init(arguments: [String]) {
        let program = arguments.first.map { ($0 as NSString).lastPathComponent }
        var rest = Array(arguments.dropFirst())
        // rofi's callers know nothing of subcommands
        if program == "rofi" {
            self = .rofi(rest)
            return
        }
        guard !rest.isEmpty else {
            self = .invalid("missing command")
            return
        }
        let name = rest.removeFirst()
        switch (name, rest.count) {
        case ("rofi", _): self = .rofi(rest)
        case ("menubar", _): self = .menubar(rest)
        case ("notify", _): self = .notify(rest)
        case ("pick-color", 0): self = .pickColor
        case ("lock-screen", 0): self = .lockScreen(checkOnly: false)
        case ("lock-screen", 1) where rest[0] == "--check": self = .lockScreen(checkOnly: true)
        case ("toggle-display-preset", 2): self = .toggleDisplayPreset(rest[0], rest[1])
        case ("screen-insets", 0): self = .screenInsets
        case ("set-wallpaper", 1): self = .setWallpaper(rest[0])
        case ("help", _), ("-h", _), ("--help", _): self = .help
        case ("pick-color", _), ("lock-screen", _), ("toggle-display-preset", _),
             ("screen-insets", _), ("set-wallpaper", _):
            self = .invalid("wrong arguments for \(name)")
        default: self = .invalid("unknown command '\(name)'")
        }
    }
}
