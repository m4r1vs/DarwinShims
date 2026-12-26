# rofi compatibility

`rofi` here is not a port. It covers what scripts use, draws its own UI, and **ignores options it does not know**, including themes and key bindings.

## Modes

| Call | Shows |
|---|---|
| `-dmenu` | Rows from stdin. The picker opens at once and rows may keep arriving |
| `-show <name> -modi <name>:<script>` | A script mode, see below |
| `-show drun` | Applications and the entries of `launcher.json` |
| `-show combi [-combi-modi search:<script>,…]` | The same. If nothing matches, the text goes to the search script |
| `-show ssh` | Hosts from `~/.ssh/config` and `known_hosts`, opened in Ghostty |
| `-show cliphist` | Clipboard history (not in rofi). Accepting restores the entry and pastes it |
| `-show menubar` | Every menu item of the frontmost app (not in rofi). Right ⌘K pins one to the top |

## Options

| Option | |
|---|---|
| `-p <text>`, `-mesg <text>` | Prompt, message |
| `-i` | Accepted; the search always ignores case |
| `-format i` | Print the index instead of the row. Other formats print the row |
| `-no-custom` | Only accept rows, not typed text |
| `-password` | Hide what is typed |
| `-show-icons`, `-markup-rows` | Icons; markup is stripped, not drawn |
| `-display-columns <n>` | Show one tab-separated column, print the whole row |
| `-multi-select`, `-ballot-selected-str`, `-ballot-unselected-str` | Several rows, marked with Tab |
| `-theme-str <rasi>` | See below |

Without `-p` there is no prompt label.

Exit status: 0 with the choice on stdout, 1 if cancelled. Clicking elsewhere or switching to another app cancels too. A script that is running then still finishes.

## Script modes

The script runs without arguments first, then again with the chosen row, until it prints nothing. It gets `ROFI_RETV`, `ROFI_INFO` and `ROFI_DATA`.

- **Directives** (`\0name\x1fvalue`): `prompt`, `message`, `data`, `theme`, `no-custom`, `markup-rows`, `keep-selection`
- **Row options** (`row\0name\x1fvalue`): `icon`, `info`, `meta`, `nonselectable`

An icon is an SF Symbol, a path to an image, or a glyph.

## Theme strings

Only these properties are used; size, colors and fonts follow macOS.

| Property | Effect |
|---|---|
| `listview { columns; }` | More than one column makes a grid |
| `listview { enabled: false; }` | Just the input field |
| `element-icon { size; enabled; }` | Icon size in px |
| `element-text { enabled; font; }` | Of `font`, only the size counts |
| `entry { placeholder; }` | Placeholder text |

## Keys

| Key | |
|---|---|
| ↑ ↓, or Control/Option with K J | Move |
| Control/Option with H L; ← → in a grid | Move sideways |
| Page Up/Down, or Control/Option with Y E | Move a page |
| Return, Escape | Accept, cancel |
| Tab | Mark a row (`-multi-select`) |
| Right ⌘K | Pin (`-show menubar`) |
| Control with A C X V Z, Shift+Z | As with ⌘: select all, copy, cut, paste, undo, redo |
| Control with W; ← → Backspace Delete | Delete the word before; move and delete by word |
| Control+D | Delete the character after |
