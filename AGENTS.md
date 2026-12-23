# AGENTS.md

DarwinShims gives macOS the interfaces that Linux desktop scripts expect: rofi's command line, Waybar's module format, and small tools macOS has no command for. [README.md](README.md) describes what users see. This file is for whoever changes the code.

## Structure

One Swift package, two programs that share `ShimsCore` and talk over a Unix socket, and a small one that shows notifications for the app:

| Path | What it is |
|---|---|
| `Sources/ShimsCore/` | Paths, wire format, socket server and client, `ShimService`. Foundation only |
| `Sources/ShimsUI/` | The Nerd Font fallback both features use |
| `Sources/RofiFeature/` | The picker. `SessionManager` runs a session, `PickerViewModel` parses arguments, filters and selects, `ScriptRunner` speaks rofi's script protocol; one file per source of entries (`AppDiscovery`, `ClipboardManager`, `MenuBarManager`, `SSHManager`, `ScriptEntryDiscovery`) |
| `Sources/MenubarFeature/` | Waybar modules as `NSStatusItem`s |
| `Sources/NotifyFeature/` | Notifications. `NotifyRequest` is what the CLI sends, `NotifyService` decides who shows it: the app itself (`LocalSender`) or the sender app for an icon (`SenderProcess`) |
| `Sources/NotifySender/` | The program in every sender app, `Nix.app/Contents/Helpers/<icon>.app`. The code is `SenderProgram` in `NotifyFeature` |
| `Sources/DarwinShims/` | The resident app, bundled as `Nix.app`: starts the services, replaces an older instance |
| `Sources/darwin-shims/` | The CLI, also installed as `rofi`. `Command.swift` parses, `RofiClient`, `MenubarClient` and `NotifyClient` talk to the app, `Tools/` need no app |
| `Resources/` | `Info.plist`, the fonts and the app icon. After changing `AppIcon.icon`, run `scripts/icon.sh` and commit `Assets.car` and `AppIcon.icns`. Every `Senders/<icon>.icon` becomes a sender app; `scripts/sender-icons.sh` compiles them during the build |
| `scripts/bundle.sh` | Builds, assembles and signs. The flake runs the same script |
| `docs/` | [protocol.md](docs/protocol.md), [rofi-compatibility.md](docs/rofi-compatibility.md) |

A message goes CLI → `SocketServer` (background queue) → `ServiceRouter` (main thread) → the `ShimService` named in its `service` field. Features do not import each other.

## Commands

```sh
scripts/bundle.sh                               # build into build/
scripts/swift.sh test --disable-sandbox         # unit tests
scripts/swift.sh test --disable-sandbox --filter WireTests
nix build                                       # the package, into result/
nix flake check                                 # package and unit tests in Nix
nix develop                                     # python3, swiftlint
```

Use `scripts/swift.sh`, not `swift`: inside a Nix shell, variables such as `SDKROOT` point Swift at the wrong SDK. New files must be `git add`ed before Nix sees them.

### Tests that use the screen

These open pickers and take the keyboard focus. Ask before running them on a Mac that someone is using, and don't type meanwhile.

```sh
scripts/bundle.sh
python3 Tests/e2e/run_all.py                 # or only some: run_all.py test_layouts.py
DARWIN_SHIMS_UI_TESTS=1 DARWIN_SHIMS_STATE_DIR=$(mktemp -d) \
  scripts/swift.sh test --disable-sandbox --filter KeyHandlingTests
```

`test_notify.py` shows banners but takes no focus.

`test_rofi.py --self-test` tests the harness against a mock and stays off the screen.

### Running beside the installed app

The installed app may be in use. Never `killall DarwinShims`; give yours its own socket and state instead:

```sh
export DARWIN_SHIMS_SOCKET=/tmp/shims-dev.sock DARWIN_SHIMS_STATE_DIR=$(mktemp -d)
export DARWIN_SHIMS_LAUNCHER_CONFIG=$PWD/launcher.json DARWIN_SHIMS_MENUBAR_CONFIG=$PWD/menubar.json
build/Applications/Nix.app/Contents/MacOS/DarwinShims &
build/bin/darwin-shims menubar status
```

`Tests/e2e/harness.py` does this for the e2e tests.

## Adding a shim

**It does one thing and exits** (like `pick-color`): add `Sources/darwin-shims/Tools/<Name>.swift`, a case in `Command.swift` and `main.swift`, a line in the usage text and in the README table, and a test in `CommandTests`. Prefer this kind. It needs no resident code and cannot break the app.

**It has to stay in memory** (it shows UI or watches something): add a target `Sources/<Name>Feature/` with a class that implements `ShimService`, add it to the list in `DarwinShimsApp.swift`, and give it a client in the CLI. Keep it off unless its config file exists or a client asks for it, so nobody gets it unasked.

Port only what macOS cannot do in a line of `osascript`. Shell logic that both systems share stays in the scripts that call this.

## Rules

- **This repository is public.** No names, hosts, tokens or real clipboard and history data in code, tests or screenshots.
- **Callers depend on the interface.** The commands, their output and exit status, both config files and the rofi options are used by [NixConfig](https://github.com/m4r1vs/NixConfig). Keep them compatible, or change both repositories together.
- **Never block the main thread.** The picker, the menu bar and the message router share it. Run processes and crawl other apps in the background, then hop back.
- **Changing the app costs users a click.** Its ad-hoc signature is a hash of the binary, `Info.plist` and resources, and macOS ties the Accessibility grant to it, unless the user signs the app with a certificate of their own. So put tools in the CLI, and don't add versions, dates or paths to the app. `bundle.sh` links with `-S` for this reason.
- **A replacement can cancel both notifications.** macOS needs about 0.1 s for a new one, and drops it together with one of the same ID that arrives meanwhile. `NotifyService.settle` waits for that.
- **Only the sender of a notification can remove it.** A replacement with another icon comes from another app, so `NotifyService.owners` remembers who shows what.
- **The senders' bundle IDs and the profile's IDs are fixed.** `notifications.mobileconfig` allows notifications by bundle ID. A new or renamed sender works only after the user installs the profile again.
- **A click on a notification can open another copy of the app,** because macOS finds it under several paths. That copy has to quit at once (`AppService.isSuperfluous`), or it would replace the one launchd runs.
- **Only the socket server closes client descriptors,** and only in the cancel handler. Closing earlier lets a new client get the same number and be dropped.
- **Clipboard content is private.** Keep skipping concealed and transient types, and keep the state readable by the user only.
- **Private frameworks can vanish.** Look symbols up at runtime, exit with 1 and a message if one is missing, and leave the system unchanged.
- **The fonts stay unmodified** (CC BY-ND 4.0).

UI targets run on the main actor by default (see `Package.swift`), so mark background code `nonisolated`. The language mode is Swift 5; don't add new concurrency warnings.
