# Socket protocol

The CLI and the app talk over a Unix stream socket, by default `/tmp/darwin-shims-$UID.sock`, readable only by its user.

## Frames

Each message is a 4-byte big-endian length followed by that many bytes of UTF-8 JSON, always an object. The limit is 32 MiB; a longer frame closes the connection. Frames that are not JSON objects are ignored.

Every request names its receiver in `service`: `rofi`, `menubar` or `app`. Errors look like this:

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

## `app`

`{"command": "quit"}` ends the app. There is no reply; the connection closes once the socket is free. A starting instance sends this to the one before it.
