# Socket protocol

The CLI and the app talk over a Unix stream socket, by default `/tmp/darwin-shims-$UID.sock`, readable only by its user.

## Frames

Each message is a 4-byte big-endian length followed by that many bytes of UTF-8 JSON, always an object. The limit is 32 MiB; a longer frame closes the connection. Frames that are not JSON objects are ignored.

Every request names its receiver in `service`: `rofi`, `menubar`, `notify` or `app`. Errors look like this:

```json
{"status": "error", "message": "Unknown service: x"}
```

## `rofi`

One connection is one session. It stays open until the picker closes, and **closing it cancels the picker**. A new session replaces the current one.

The client starts with:

```json
{"service": "rofi", "command": "session_start", "protocol_version": 1, "client_pid": 123,
 "args": ["-dmenu", "-p", "Pick"], "env": {}, "cwd": "/tmp",
 "stdin": "one\ntwo\n", "stdin_eof": false}
```

`env` and `cwd` are used for the scripts and entries the session runs. If `stdin_eof` is false, more rows follow, in whole lines, until the end is announced:

```json
{"service": "rofi", "type": "stdin_chunk", "data": "three\n"}
{"service": "rofi", "type": "stdin_eof"}
```

The app answers once, when the user has chosen or cancelled:

```json
{"type": "session_result", "exit_code": 0, "stdout": "two\n", "stderr": ""}
```

### Test actions

`{"service": "rofi", "command": "test_action", "action": "…"}` drives an open picker from another connection. Actions: `get_state`, `send_key` (`key`, `modifiers`), `select_index` (`index`), `type_text` (`text`), `accept`, `cancel`.

## `menubar`

One request, one reply, then the app closes the connection.

| Request | Reply |
|---|---|
| `{"command": "status"}` | `{"status": "ok", "config_path": …, "items": [{"id", "visible", "text", "tooltip", "class", "signal", "interval"}]}` |
| `{"command": "signal", "signal": 10}` | `{"status": "ok", "refreshed": 1}` |
| `{"command": "refresh", "module": "custom/vpn"}` | The same. Without `module`, all items |
| `{"command": "reload"}` | As for `status` |

## `notify`

```json
{"service": "notify", "command": "show", "id": 42, "title": "Copied", "body": "", "group": "host",
 "icon": "nix-mascot-turbo", "image": "/tmp/icon.png", "expire_ms": 5000, "transient": true,
 "wait": true, "actions": [{"id": "open", "label": "Open"}]}
```

Only `id` and `title` are required. A notification with the same `id` replaces the one before it. `expire_ms` 0 means never. If the app has a sender for `icon`, that one shows the notification under its own icon and `image` is not used. Otherwise, or if the sender has no permission, `image` is the picture on the right, and macOS moves the file away.

The app answers `{"status": "delivered"}`, or an error if it may not show notifications, and closes the connection. With `wait` it stays open for a second message when the notification is closed, replaced or expired. `action` is there only if one was chosen:

```json
{"status": "closed", "action": "open"}
```

**Closing the connection earlier removes the notification.**

`{"command": "status"}` returns `{"status": "ok", "permission": "granted", "waiting": 0, "delivered": [42]}`. `permission` is `granted`, `denied` or `not-determined`, and is the app's own. `delivered` includes what the senders show.

The app talks to its senders through their standard input and output, see `SenderPipe`. That is internal and may change.

## `app`

`{"command": "quit"}` ends the app. There is no reply; the connection closes once the socket is free. A starting instance sends this to the one before it.
