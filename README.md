# DarwinShims

Native macOS stand-ins for the desktop tools of a Linux setup, so the same scripts and config work on both.

- **A picker that speaks rofi.** `rofi -dmenu`, script modes, `drun`, `combi` and `ssh`, drawn in Liquid Glass. It also has modes that rofi lacks: clipboard history and a search through the menus of the current app.
- **Waybar modules in the menu bar.** Status items driven by the same scripts, signals and JSON.
- **`notify-send` for Notification Center**, with replacing, expiry, icons, pictures and buttons.
- **Small tools** that macOS has no command for: pick a color, lock at once, switch the display's reference mode, read screen insets, set the wallpaper on every Space.

It is one resident app, `Nix.app`, and one command, `darwin-shims`. It was written for [my Nix config](https://github.com/m4r1vs/NixConfig), but only needs two JSON files.

![The picker showing launcher entries](docs/picker.png)

## Install

You need macOS 27 on Apple silicon and Xcode 27.

**With Nix**, as a flake input:

```nix
inputs.darwin-shims.url = "github:m4r1vs/DarwinShims";
# darwin-shims.packages.aarch64-darwin.default has
#   Applications/Nix.app, bin/darwin-shims, bin/rofi and
#   share/darwin-shims/notifications.mobileconfig
```

Run `Applications/Nix.app/Contents/MacOS/DarwinShims` as a launchd agent with `KeepAlive`. [This module](https://github.com/m4r1vs/NixConfig/blob/main/home-manager/modules/darwin-shims.nix) does that for home-manager.

**Without Nix**, `scripts/bundle.sh` builds the same tree into `build/`.

If the app is not running, the commands that need it start it.

### Permissions

macOS lists the app as **Nix** in System Settings.

| Permission | Needed for | Without it |
|---|---|---|
| Device Control and Data Access ("Accessibility" in other macOS versions) | Pasting from the clipboard history, `rofi -show menubar` | The entry is only copied; the menu search shows a hint |
| Notifications | `darwin-shims notify`. macOS asks at the first one | The command exits with 1 |
| The profile `notifications.mobileconfig` | [Mascot icons](#notifications) on notifications. Open the file, then install it in System Settings › General › Device Management | The mascot is a picture on the right |
| Automation | Launcher entries and scripts that control other apps | macOS asks the first time |

The app is signed ad hoc, so macOS ties the first grant to the exact build. After an update that changes the app, remove Nix from that list in System Settings › Privacy & Security with "−" and add it again. To keep the grant, sign the app with a certificate of your own and install it as `/Applications/Nix.app`. Updates that only change the command line tools keep the grant. The one for notifications and the profile survive every update.

## Commands

| Command | What it does |
|---|---|
| `rofi …`, `darwin-shims rofi …` | Opens the picker. See [rofi compatibility](docs/rofi-compatibility.md) |
| `darwin-shims menubar status` | Prints the menu bar items and their state as JSON |
| `darwin-shims menubar signal <N>` | Refreshes the items with `"signal": N`, like `pkill -RTMIN+N waybar` |
| `darwin-shims menubar refresh [id]` | Refreshes one item, or all |
| `darwin-shims menubar reload` | Reads `menubar.json` again. The app also does so when the file changes |
| `darwin-shims notify <summary> [body]` | Shows a notification. See [Notifications](#notifications) |
| `darwin-shims pick-color` | Shows the system loupe, copies and prints the color as `#rrggbb`. Escape exits with 1 |
| `darwin-shims lock-screen` | Locks at once, like ⌃⌘Q. `--check` only tests whether it can |
| `darwin-shims toggle-display-preset <a> <b>` | Switches the built-in XDR display to preset `b`, or back to `a`, and prints the new one |
| `darwin-shims screen-insets` | Prints what the menu bar and the Dock cover on each screen, as JSON |
| `darwin-shims set-wallpaper <image>` | Sets the wallpaper on every Space and display, and keeps "Show on all Spaces" on |

Exit status: 0 for success, 1 for failure, 2 for wrong usage. `lock-screen`, `toggle-display-preset` and `set-wallpaper` rely on private macOS interfaces that an update can break. They then exit with 1 and change nothing, so scripts can fall back to something else.

### Notifications

`darwin-shims notify` takes the options of `notify-send`:

| Option | On macOS |
|---|---|
| `-n`, `-i`, `-h string:image-path:…` | `nix-mascot-<pose>`: the icon on the left, one of [these](Resources/Senders). Otherwise a picture on the right: a path, or the name of a PNG in `icons/hicolor/*/apps` below one of `XDG_DATA_DIRS` |
| `-h string:synchronous:<tag>`, `-r <id>` | Replaces the notification with the same tag or ID. `-p` prints the ID |
| `-t <ms>`, `-u` | When it expires. By default after 5 s for `low`, 10 s for `normal`, never for `critical` |
| `-e` | Removes it when it expires. Others stay in Notification Center |
| `-A <id>=<label>` | Adds a button, waits, and prints the ID of the one clicked. Prints nothing if it was dismissed or expired. `default` is a click on the notification itself |
| `-w` | Waits until it is closed or expires |
| `-a` | Groups notifications |

macOS always draws the icon of the app that sends a notification. So `Nix.app` contains a small sender app for each mascot, and System Settings, Focus and Notification Center treat each as an app of its own, such as "Nix turbo". The profile allows all of them at once. macOS would have to ask for each otherwise, so without it Nix shows the notification itself.

Everything else is accepted and ignored. macOS takes a banner off the screen after about 5 seconds, so a longer `-t` keeps it in Notification Center only. Choose "Persistent" for Nix in System Settings › Notifications to keep banners up; for the mascots, the profile sets that (`AlertType` 2 instead of 1). Notifications are silent and respect Focus. Nerd Font icons are left out of the text, because Notification Center cannot draw them.

## Configuration

Both files live in `~/.config/darwin-shims/`. Each one switches its part on, and without it that part stays off.

### `launcher.json`

Extra entries for `rofi -show drun` and `-show combi`. **The clipboard history is recorded only while this file exists**, so use `{"entries": []}` if you want just that.

```json
{
  "entries": [
    {
      "id": "lights",
      "name": "Manage Lights",
      "subtitle": "Rooms & Scenes",
      "keywords": ["hue", "lamp"],
      "icon": "lightbulb.fill",
      "color": "yellow",
      "exec": ["/path/to/script", "lights"]
    }
  ]
}
```

`name` and `exec` are required. `icon` is an SF Symbol or an image path, drawn as a tile like an app icon. `color` is the tile's: `red`, `orange`, `yellow`, `green`, `mint`, `teal`, `cyan`, `blue`, `indigo`, `purple`, `pink`, `brown`, `gray` or `graphite` (the default). `keywords` are found by the search but not shown. `exec` is run directly, not through a shell.

### `menubar.json`

Waybar's format for custom modules, plus `modules` for the order:

```json
{
  "modules": ["custom/vpn"],
  "custom/vpn": {
    "exec": "vpn-status --json",
    "return-type": "json",
    "interval": 60,
    "signal": 10,
    "on-click": "vpn-toggle",
    "on-click-label": "Disconnect",
    "sf-symbol": "network.badge.shield.half.filled"
  }
}
```

| Key | Meaning |
|---|---|
| `exec` | Shell command that prints the state. Empty text hides the item |
| `return-type` | `json` for `{"text", "tooltip", "class", "alt"}`; otherwise the first line is the text and the rest the tooltip |
| `interval`, `signal` | When to run `exec` again: every N seconds, on `menubar signal N` |
| `format` | Text with `{}` or `{text}`, and `{alt}` |
| `tooltip` | `false` hides the tooltip. It is shown as the item's menu |
| `on-click`, `on-click-right` | Commands offered in the menu |
| `on-click-label`, `on-click-right-label` | Their titles (not in Waybar) |
| `sf-symbol` | Icon shown instead of the text (not in Waybar). Either one name, or one for each `alt` and optionally a `default`: `{"up": "lock.fill", "down": "lock.open"}`. An `alt` without a symbol shows the text |
| `image` | Image file shown instead of the text, 18 points high; only its shape counts (not in Waybar). Falls back to `sf-symbol` |

### Environment variables

| Variable | Default |
|---|---|
| `DARWIN_SHIMS_SOCKET` | `/tmp/darwin-shims-$UID.sock` |
| `DARWIN_SHIMS_LAUNCHER_CONFIG` | `~/.config/darwin-shims/launcher.json` |
| `DARWIN_SHIMS_MENUBAR_CONFIG` | `~/.config/darwin-shims/menubar.json` |
| `DARWIN_SHIMS_STATE_DIR` | `~/Library/Application Support/DarwinShims` (clipboard history and pins, readable only by you) |
| `DARWIN_SHIMS_APP` | `/Applications/Nix.app`, then the app beside the command and `~/Applications`. With any of these variables set, the one beside the command comes first |

## Troubleshooting

- **Pasting or the menu search stopped after an update.** Renew the grant, see [Permissions](#permissions).
- **A menu bar item is missing.** `darwin-shims menubar status` shows its last output. Empty `text` hides it. Commands run with a short `PATH`, so use absolute paths if a tool is not found.
- **No notifications.** `darwin-shims notify Test` says why. Check System Settings › Notifications › Nix, and whether a Focus is on.
- **"Could not connect to DarwinShims".** The app did not start. Run its binary in a terminal to see why.
- **Is it running twice?** It cannot be: a new instance asks the old one to quit.

## Development

See [AGENTS.md](AGENTS.md) for the structure, the commands and the rules, and [docs/protocol.md](docs/protocol.md) for the socket protocol.

## License

The code is under the [MIT license](LICENSE). The bundled typeface [Reforma](https://pampatype.com) is © 2018 Universidad Nacional de Córdoba, designed by Alejandro Lo Celso (PampaType), and distributed unmodified under [CC BY-ND 4.0](Resources/Fonts/LICENSE.md).
