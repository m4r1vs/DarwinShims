#!/usr/bin/env python3
"""
Empirical Challenge Harness — Challenger 2 (Milestone 3)
=========================================================
Adversarially challenge:
1. Adaptive Layouts from -theme-str:
   - 1-column list vs 3x4 wallpaper grid with 200px async downsampled thumbnails vs 12x8 emoji grid vs compact 56pt bar
2. Combi mode application discovery & search fallback invocation
3. SSH mode host extraction & wildcard filtering
"""

import json
import os
import signal
import socket
import struct
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

ROFI_BIN = Path("/Users/mn/Projects/RofiDarwin/build/rofi")
APP_PATH = Path("/Users/mn/Projects/RofiDarwin/build/RofiDarwin.app")
SOCK_PATH = f"/tmp/rofi-{os.getuid()}.sock"

os.environ["ROFI_DARWIN_APP"] = str(APP_PATH)

def send_ipc_frame(sock, payload):
    data = json.dumps(payload).encode("utf-8")
    sock.sendall(struct.pack(">I", len(data)) + data)

def recv_ipc_frame(sock, timeout=3.0):
    sock.settimeout(timeout)
    try:
        raw_len = sock.recv(4)
        if not raw_len or len(raw_len) < 4:
            return None
        length = struct.unpack(">I", raw_len)[0]
        buf = b""
        while len(buf) < length:
            chunk = sock.recv(min(length - len(buf), 65536))
            if not chunk:
                break
            buf += chunk
        return json.loads(buf.decode("utf-8"))
    except Exception:
        return None

def send_test_ipc(payload, timeout=3.0):
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
        s.settimeout(timeout)
        s.connect(SOCK_PATH)
        send_ipc_frame(s, payload)
        return recv_ipc_frame(s, timeout=timeout)

def ensure_daemon_running():
    # If daemon is running and responds to get_state, return
    if os.path.exists(SOCK_PATH):
        try:
            resp = send_test_ipc({"command": "test_action", "action": "get_state"}, timeout=1.0)
            if resp and resp.get("status") == "ok":
                return
        except Exception:
            pass

    # Otherwise kill stale and launch
    subprocess.run(["killall", "-9", "RofiDarwin"], stderr=subprocess.DEVNULL)
    if os.path.exists(SOCK_PATH):
        try:
            os.unlink(SOCK_PATH)
        except OSError:
            pass
    time.sleep(0.3)
    subprocess.run(["open", "-g", str(APP_PATH)])

    t0 = time.time()
    while time.time() - t0 < 5.0:
        if os.path.exists(SOCK_PATH):
            try:
                resp = send_test_ipc({"command": "test_action", "action": "get_state"}, timeout=1.0)
                if resp and resp.get("status") == "ok":
                    return
            except Exception:
                pass
        time.sleep(0.05)
    raise RuntimeError("Failed to start and verify RofiDarwin daemon")


class TestEmpiricalM3Challenger2(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        ensure_daemon_running()

    def setUp(self):
        ensure_daemon_running()
        # Cancel any leftover active session
        try:
            send_test_ipc({"command": "test_action", "action": "cancel"}, timeout=0.5)
        except Exception:
            pass
        time.sleep(0.05)

    def tearDown(self):
        try:
            send_test_ipc({"command": "test_action", "action": "cancel"}, timeout=0.5)
        except Exception:
            pass

    # =========================================================================
    # AREA 1: Adaptive Layouts from -theme-str
    # =========================================================================

    def test_01_layout_1_column_list(self):
        """Verify 1-column list layout configuration and dimensions."""
        items = "First\nSecond\nThird\n"
        proc = subprocess.Popen(
            [str(ROFI_BIN), "-dmenu", "-theme-str", "listview { columns: 1; }"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True
        )
        proc.stdin.write(items)
        proc.stdin.flush()

        time.sleep(0.1)
        state = send_test_ipc({"command": "test_action", "action": "get_state"})
        self.assertTrue(state.get("is_open"))
        self.assertEqual(state.get("layout"), "list")
        self.assertEqual(state.get("layout_config", {}).get("columns"), 1)
        self.assertNotIn("listview_enabled", state.get("layout_config", {}))

        # Test selection navigation
        send_test_ipc({"command": "test_action", "action": "send_key", "key": "j", "modifiers": ["ctrl"]})
        state_nav = send_test_ipc({"command": "test_action", "action": "get_state"})
        self.assertEqual(state_nav.get("selected_index"), 1)

        # Accept
        send_test_ipc({"command": "test_action", "action": "accept"})
        out, _ = proc.communicate(timeout=2.0)
        self.assertEqual(proc.returncode, 0)
        self.assertEqual(out.strip(), "Second")

    def test_02_layout_3x4_wallpaper_grid_200px_thumbnails(self):
        """Verify 3x4 wallpaper grid with 200px async downsampled thumbnails and -format i."""
        theme = (
            "window { padding: 15% 25%; } "
            "listview { dynamic: true; columns: 3; lines: 4; spacing: 20px; } "
            "element { orientation: vertical; } "
            "element-icon { size: 200px; }"
        )
        # Input items with image icons
        input_data = (
            "Wallpaper 0\0icon\x1f/System/Library/Desktop Pictures/Ventura Graphic.heic\n"
            "Wallpaper 1\0icon\x1f/System/Library/Desktop Pictures/Sonoma.heic\n"
            "Wallpaper 2\0icon\x1f/System/Library/Desktop Pictures/Sequoia.heic\n"
            "Wallpaper 3\0icon\x1f/System/Library/Desktop Pictures/Solar Grad.heic\n"
            "Wallpaper 4\0icon\x1f/System/Library/Desktop Pictures/Monterey Graphic.heic\n"
            "Wallpaper 5\0icon\x1f/System/Library/Desktop Pictures/Big Sur Graphic.heic\n"
        )
        proc = subprocess.Popen(
            [str(ROFI_BIN), "-dmenu", "-format", "i", "-show-icons", "-theme-str", theme],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True
        )
        proc.stdin.write(input_data)
        proc.stdin.flush()

        time.sleep(0.15)
        state = send_test_ipc({"command": "test_action", "action": "get_state"})
        self.assertTrue(state.get("is_open"))
        self.assertEqual(state.get("layout"), "grid")
        cfg = state.get("layout_config", {})
        self.assertEqual(cfg.get("columns"), 3)
        self.assertEqual(cfg.get("lines"), 4)
        self.assertEqual(cfg.get("icon_size"), 200)
        self.assertEqual(cfg.get("orientation"), "vertical")
        self.assertEqual(cfg.get("format"), "i")

        # 2D grid navigation: Right arrow / 'l' moves column (+1), Down arrow / 'j' moves row (+1 or +3 depending on implementation)
        send_test_ipc({"command": "test_action", "action": "send_key", "key": "l", "modifiers": ["ctrl"]})
        st1 = send_test_ipc({"command": "test_action", "action": "get_state"})
        self.assertEqual(st1.get("selected_index"), 1)

        # Move to index 4 via select_index
        send_test_ipc({"command": "test_action", "action": "select_index", "index": 4})
        st2 = send_test_ipc({"command": "test_action", "action": "get_state"})
        self.assertEqual(st2.get("selected_index"), 4)

        # Accept entry
        send_test_ipc({"command": "test_action", "action": "accept"})
        out, _ = proc.communicate(timeout=2.0)
        self.assertEqual(proc.returncode, 0)
        # Format i must return index 4
        self.assertEqual(out.strip(), "4")

    def test_03_layout_12x8_emoji_grid(self):
        """Verify 12x8 emoji grid with 50px icons and hidden text."""
        theme = (
            "listview { dynamic: true; columns: 12; lines: 8; } "
            "element-text { enabled: false; } "
            "element-icon { size: 50px; }"
        )
        emojis = ["😀", "😃", "😄", "😁", "😆", "😅", "😂", "🤣", "😊", "😇", "🙂", "🙃",
                  "😉", "😌", "😍", "🥰", "😘", "😗", "😙", "😚", "😋", "😛", "😝", "😜"]
        input_data = "\n".join(emojis) + "\n"

        proc = subprocess.Popen(
            [str(ROFI_BIN), "-dmenu", "-theme-str", theme],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True
        )
        proc.stdin.write(input_data)
        proc.stdin.flush()

        time.sleep(0.1)
        state = send_test_ipc({"command": "test_action", "action": "get_state"})
        self.assertTrue(state.get("is_open"))
        self.assertEqual(state.get("layout"), "grid")
        cfg = state.get("layout_config", {})
        self.assertEqual(cfg.get("columns"), 12)
        self.assertEqual(cfg.get("lines"), 8)
        self.assertEqual(cfg.get("icon_size"), 50)
        self.assertFalse(cfg.get("element_text_enabled", True))

        # Select index 6 (😂)
        send_test_ipc({"command": "test_action", "action": "select_index", "index": 6})
        send_test_ipc({"command": "test_action", "action": "accept"})
        out, _ = proc.communicate(timeout=2.0)
        self.assertEqual(proc.returncode, 0)
        self.assertEqual(out.strip(), "😂")

    def test_04_layout_compact_56pt_bar(self):
        """Verify compact single bar when listview is disabled (e.g. Wi-Fi password prompt)."""
        theme = "window { width: 500px; padding: 20px; } listview { enabled: false; }"
        proc = subprocess.Popen(
            [str(ROFI_BIN), "-dmenu", "-password", "-p", "Password:", "-theme-str", theme],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True
        )
        proc.stdin.write("")
        proc.stdin.flush()

        time.sleep(0.1)
        state = send_test_ipc({"command": "test_action", "action": "get_state"})
        self.assertTrue(state.get("is_open"))
        self.assertEqual(state.get("layout"), "compact")
        cfg = state.get("layout_config", {})
        self.assertFalse(cfg.get("listview_enabled", True))
        self.assertTrue(cfg.get("password", False))
        self.assertEqual(state.get("prompt"), "Password:")

        # Type password
        secret = "WiFiPass2026!#"
        send_test_ipc({"command": "test_action", "action": "type_text", "text": secret})
        send_test_ipc({"command": "test_action", "action": "accept"})
        out, _ = proc.communicate(timeout=2.0)
        self.assertEqual(proc.returncode, 0)
        self.assertEqual(out.strip(), secret)

    # =========================================================================
    # AREA 2: Combi Mode Application Discovery & Search Fallback
    # =========================================================================

    def test_05_combi_mode_app_discovery_and_selection(self):
        """Verify combi mode discovers real macOS apps and launches upon selection."""
        mock_search = tempfile.NamedTemporaryFile("w", delete=False, suffix=".sh")
        mock_search.write("#!/bin/sh\nexit 0\n")
        mock_search.close()
        os.chmod(mock_search.name, 0o755)

        try:
            proc = subprocess.Popen(
                [str(ROFI_BIN), "-combi-modi", f"search:{mock_search.name},drun", "-show", "combi"],
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True
            )

            time.sleep(0.2)
            state = send_test_ipc({"command": "test_action", "action": "get_state"})
            self.assertTrue(state.get("is_open"))
            self.assertGreater(state.get("row_count", 0), 10, "Combi mode must discover >10 applications")

            items = state.get("items", [])
            # Verify no .app extensions in displayed names
            for it in items[:15]:
                self.assertFalse(it.endswith(".app"), f"App item '{it}' must not have .app suffix")

            # Select first item and accept
            sel_text = state.get("selected_text")
            send_test_ipc({"command": "test_action", "action": "accept"})
            out, _ = proc.communicate(timeout=2.0)
            self.assertEqual(proc.returncode, 0)
            self.assertEqual(out.strip(), sel_text)
        finally:
            os.unlink(mock_search.name)

    def test_06_combi_mode_search_fallback_invocation(self):
        """Verify combi mode invokes search script with typed query when no app is chosen."""
        log_file = tempfile.NamedTemporaryFile("w", delete=False, suffix=".log")
        log_file.close()

        mock_search = tempfile.NamedTemporaryFile("w", delete=False, suffix=".sh")
        mock_search.write(f"#!/bin/sh\necho \"SEARCH_ARG:$1\" > {log_file.name}\nexit 0\n")
        mock_search.close()
        os.chmod(mock_search.name, 0o755)

        try:
            proc = subprocess.Popen(
                [str(ROFI_BIN), "-combi-modi", f"search:{mock_search.name},drun", "-show", "combi"],
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True
            )

            time.sleep(0.2)
            state = send_test_ipc({"command": "test_action", "action": "get_state"})
            self.assertTrue(state.get("is_open"))

            # Type search query
            test_query = "nix-darwin flake template"
            send_test_ipc({"command": "test_action", "action": "type_text", "text": test_query})
            send_test_ipc({"command": "test_action", "action": "accept"})

            out, _ = proc.communicate(timeout=2.0)
            self.assertEqual(proc.returncode, 0)
            self.assertEqual(out.strip(), test_query)

            # Verify the fallback script was called with the exact query
            time.sleep(0.1)
            with open(log_file.name, "r") as f:
                captured = f.read()
            self.assertIn(f"SEARCH_ARG:{test_query}", captured)
        finally:
            os.unlink(mock_search.name)
            os.unlink(log_file.name)

    def test_07_combi_mode_search_fallback_special_characters(self):
        """Verify search script receives complex arguments (URL, quotes, spaces)."""
        log_file = tempfile.NamedTemporaryFile("w", delete=False, suffix=".log")
        log_file.close()

        mock_search = tempfile.NamedTemporaryFile("w", delete=False, suffix=".sh")
        mock_search.write(f"#!/bin/sh\necho \"CAPTURED:$1\" > {log_file.name}\nexit 0\n")
        mock_search.close()
        os.chmod(mock_search.name, 0o755)

        try:
            proc = subprocess.Popen(
                [str(ROFI_BIN), "-combi-modi", f"search:{mock_search.name},drun", "-show", "combi"],
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True
            )

            time.sleep(0.2)
            query = "site:github.com 'liquid glass' https://apple.com/test?a=1&b=2"
            send_test_ipc({"command": "test_action", "action": "type_text", "text": query})
            send_test_ipc({"command": "test_action", "action": "accept"})

            out, _ = proc.communicate(timeout=2.0)
            self.assertEqual(proc.returncode, 0)
            self.assertEqual(out.strip(), query)

            time.sleep(0.1)
            with open(log_file.name, "r") as f:
                captured = f.read()
            self.assertIn(f"CAPTURED:{query}", captured)
        finally:
            os.unlink(mock_search.name)
            os.unlink(log_file.name)

    # =========================================================================
    # AREA 3: SSH Mode Host Extraction & Wildcard Filtering
    # =========================================================================

    def test_08_ssh_mode_host_presentation(self):
        """Verify -show ssh loads hosts and presents them without wildcards."""
        proc = subprocess.Popen(
            [str(ROFI_BIN), "-show", "ssh"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True
        )

        time.sleep(0.2)
        state = send_test_ipc({"command": "test_action", "action": "get_state"})
        self.assertTrue(state.get("is_open"))
        self.assertGreater(state.get("row_count", 0), 0, "SSH mode must load at least 1 host")

        items = state.get("items", [])
        # Check that wildcards like '*' or '?' are NEVER present
        for host in items:
            self.assertNotIn("*", host, f"Host '{host}' contains illegal wildcard '*'")
            self.assertNotIn("?", host, f"Host '{host}' contains illegal wildcard '?'")
            self.assertFalse(host.startswith("#"), f"Host '{host}' is a comment")
            self.assertFalse(host.startswith("|1|"), f"Host '{host}' is a hashed known_host entry")

        # Select first host
        sel_host = state.get("selected_text")
        send_test_ipc({"command": "test_action", "action": "accept"})
        out, _ = proc.communicate(timeout=2.0)
        self.assertEqual(proc.returncode, 0)
        self.assertEqual(out.strip(), sel_host)


if __name__ == "__main__":
    unittest.main()
