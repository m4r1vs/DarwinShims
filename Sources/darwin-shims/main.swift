import Foundation

let usage = """
Usage: darwin-shims <command>

  rofi [options]                    Open the picker; takes rofi's options (also installed as `rofi`)
  menubar status                    Show the menu bar items and their state
  menubar signal <N>                Refresh the items listening to signal N
  menubar refresh [id]              Refresh one item, or all of them
  menubar reload                    Read menubar.json again
  notify <summary> [body]           Show a notification; takes notify-send's options
  pick-color                        Pick a color on the screen and copy it as #rrggbb
  lock-screen [--check]             Lock the session; --check only looks for the system call
  toggle-display-preset <a> <b>     Switch the built-in display to preset b, or back to a
  screen-insets                     Print what the menu bar and the Dock cover, as JSON
  set-wallpaper <image>             Set the wallpaper on every Space and display

"""

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

signal(SIGPIPE, SIG_IGN)

switch Command(arguments: CommandLine.arguments) {
case .rofi(let arguments): RofiClient.run(arguments)
case .menubar(let arguments): MenubarClient.run(arguments)
case .notify(let arguments): NotifyClient.run(arguments)
case .pickColor: PickColor.run()
case .lockScreen(let checkOnly): LockScreen.run(checkOnly: checkOnly)
case .toggleDisplayPreset(let first, let second): DisplayPreset.toggle(first, second)
case .screenInsets: ScreenInsets.run()
case .setWallpaper(let path): Wallpaper.run(path: path)
case .help:
    print(usage, terminator: "")
case .invalid(let reason):
    fail("darwin-shims: \(reason)\n\n\(usage)", code: 2)
}
