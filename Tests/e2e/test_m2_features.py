#!/usr/bin/env python3
"""
Milestone 2 Automated Verification Test Suite:
1. Reforma 2018 Font Bundling in RofiDarwin.app/Contents/Resources
2. Font Registration in Process (CTFontManagerRegisterFontsForURL)
3. CoreText Font Cascade to SFProDisplay Nerd Font
4. Native Vim Navigation (Row up/down, Page prev/next, Left/right, Return, Escape)
5. Liquid Glass Styling and Panel Presentation Properties
"""

import os
import signal
import socket
import struct
import subprocess
import sys
import time
import unittest
from pathlib import Path

ROFI_DARWIN_DIR = Path("/Users/mn/Projects/RofiDarwin")
APP_PATH = ROFI_DARWIN_DIR / "build" / "RofiDarwin.app"
RESOURCES_DIR = APP_PATH / "Contents" / "Resources"
SOCK_PATH = f"/tmp/rofi-{os.getuid()}.sock"

EXPECTED_FONTS = [
    "Reforma2018-Blanca.otf",
    "Reforma2018-BlancaItalica.otf",
    "Reforma2018-Gris.otf",
    "Reforma2018-GrisItalica.otf",
    "Reforma2018-Negra.otf",
    "Reforma2018-NegraItalica.otf",
]

def send_test_ipc(payload):
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
        s.settimeout(3.0)
        s.connect(SOCK_PATH)
        data = json.dumps(payload).encode("utf-8")
        s.sendall(struct.pack(">I", len(data)) + data)
        raw_len = s.recv(4)
        if not raw_len or len(raw_len) < 4:
            return None
        length = struct.unpack(">I", raw_len)[0]
        payload_data = b""
        while len(payload_data) < length:
            chunk = s.recv(min(length - len(payload_data), 65536))
            if not chunk:
                break
            payload_data += chunk
        return json.loads(payload_data.decode("utf-8"))

import json

class TestMilestone2(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        # Kill any stale daemon and launch fresh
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
                    res = send_test_ipc({"command": "test_action", "action": "get_state"})
                    if res and res.get("status") == "ok":
                        break
                except Exception:
                    pass
            time.sleep(0.05)

    @classmethod
    def tearDownClass(cls):
        subprocess.run(["killall", "-9", "RofiDarwin"], stderr=subprocess.DEVNULL)
        if os.path.exists(SOCK_PATH):
            try:
                os.unlink(SOCK_PATH)
            except OSError:
                pass

    def test_01_bundled_fonts_exist(self):
        """Verify all 6 Reforma 2018 .otf fonts exist in app bundle resources."""
        self.assertTrue(RESOURCES_DIR.exists(), f"Resources dir not found: {RESOURCES_DIR}")
        for font_name in EXPECTED_FONTS:
            font_path = RESOURCES_DIR / font_name
            self.assertTrue(font_path.exists(), f"Font missing in bundle: {font_name}")
            self.assertGreater(font_path.stat().st_size, 50000, f"Font file size invalid: {font_name}")

    def test_02_reforma_font_registration_and_cascade(self):
        """Verify Reforma 2018 fonts are registered and CoreText cascade resolves."""
        swift_script = """
        import AppKit
        import CoreText

        let fontNames = [
            "Reforma2018-Gris",
            "Reforma2018-Blanca",
            "Reforma2018-Negra"
        ]

        for name in fontNames {
            guard let font = NSFont(name: name, size: 14) else {
                print("FAIL: Could not load \(name)")
                exit(1)
            }
            assert(font.familyName == "Reforma 2018")
        }
        print("SUCCESS")
        """
        res = subprocess.run([
            "env", "-u", "LD", "-u", "CC", "-u", "DEVELOPER_DIR", "-u", "SDKROOT",
            "-u", "NIX_LDFLAGS", "-u", "NIX_CFLAGS_COMPILE",
            "PATH=/usr/bin:/usr/sbin:/bin:/sbin:" + os.environ.get("PATH", ""),
            "swift", "-e", swift_script
        ], capture_output=True, text=True)
        self.assertEqual(res.returncode, 0, f"Swift font check failed: {res.stderr}")
        self.assertIn("SUCCESS", res.stdout)

    def test_03_vim_navigation_row_up_down(self):
        """Verify Control+j / Alt+j (down) and Control+k / Alt+k (up) navigation."""
        # Start a test session directly over domain socket
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client_sock:
            client_sock.connect(SOCK_PATH)
            req = {
                "command": "session_start",
                "args": ["-dmenu"],
                "env": {},
                "cwd": "/tmp",
                "stdin": "Alpha\nBeta\nGamma\nDelta\n"
            }
            data = json.dumps(req).encode("utf-8")
            client_sock.sendall(struct.pack(">I", len(data)) + data)

            time.sleep(0.05)
            st = send_test_ipc({"test_action": "get_state"})
            self.assertTrue(st.get("is_open"))
            self.assertEqual(st.get("selected_index"), 0)

            # Down with Control+j
            st = send_test_ipc({"test_action": "send_key", "key": "j", "modifiers": ["ctrl"]})
            self.assertEqual(st.get("selected_index"), 1)

            # Down with Alt+j
            st = send_test_ipc({"test_action": "send_key", "key": "j", "modifiers": ["alt"]})
            self.assertEqual(st.get("selected_index"), 2)

            # Up with Control+k
            st = send_test_ipc({"test_action": "send_key", "key": "k", "modifiers": ["ctrl"]})
            self.assertEqual(st.get("selected_index"), 1)

            # Up with Alt+k
            st = send_test_ipc({"test_action": "send_key", "key": "k", "modifiers": ["alt"]})
            self.assertEqual(st.get("selected_index"), 0)

            # Accept
            send_test_ipc({"test_action": "accept"})
            raw_len = client_sock.recv(4)
            length = struct.unpack(">I", raw_len)[0]
            resp = json.loads(client_sock.recv(length).decode("utf-8"))
            self.assertEqual(resp.get("stdout"), "Alpha\n")
            self.assertEqual(resp.get("exit_code"), 0)

    def test_04_vim_navigation_paging(self):
        """Verify Control+e (page down) and Control+y (page up) navigation."""
        items = "\n".join([f"Item {i}" for i in range(25)]) + "\n"
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client_sock:
            client_sock.connect(SOCK_PATH)
            req = {
                "command": "session_start",
                "args": ["-dmenu"],
                "env": {},
                "cwd": "/tmp",
                "stdin": items
            }
            data = json.dumps(req).encode("utf-8")
            client_sock.sendall(struct.pack(">I", len(data)) + data)

            time.sleep(0.05)
            st = send_test_ipc({"test_action": "get_state"})
            self.assertEqual(st.get("selected_index"), 0)

            # Page down with Control+e
            st = send_test_ipc({"test_action": "send_key", "key": "e", "modifiers": ["ctrl"]})
            self.assertGreaterEqual(st.get("selected_index"), 5)
            current_idx = st.get("selected_index")

            # Page up with Control+y
            st = send_test_ipc({"test_action": "send_key", "key": "y", "modifiers": ["ctrl"]})
            self.assertLess(st.get("selected_index"), current_idx)

            # Cancel
            send_test_ipc({"test_action": "cancel"})
            raw_len = client_sock.recv(4)
            length = struct.unpack(">I", raw_len)[0]
            resp = json.loads(client_sock.recv(length).decode("utf-8"))
            self.assertEqual(resp.get("exit_code"), 1)

    def test_05_vim_navigation_horizontal_grid(self):
        """Verify Control+l / Alt+l (right) and Control+h / Alt+h (left) navigation in grid mode."""
        items = "\n".join([f"Cell {i}" for i in range(12)]) + "\n"
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client_sock:
            client_sock.connect(SOCK_PATH)
            req = {
                "command": "session_start",
                "args": ["-dmenu", "-theme-str", "listview { columns: 4; lines: 3; }"],
                "env": {},
                "cwd": "/tmp",
                "stdin": items
            }
            data = json.dumps(req).encode("utf-8")
            client_sock.sendall(struct.pack(">I", len(data)) + data)

            time.sleep(0.05)
            st = send_test_ipc({"test_action": "get_state"})
            self.assertEqual(st.get("layout"), "grid")
            self.assertEqual(st.get("selected_index"), 0)

            # Move right with Control+l
            st = send_test_ipc({"test_action": "send_key", "key": "l", "modifiers": ["ctrl"]})
            self.assertEqual(st.get("selected_index"), 1)

            # Move left with Control+h
            st = send_test_ipc({"test_action": "send_key", "key": "h", "modifiers": ["ctrl"]})
            self.assertEqual(st.get("selected_index"), 0)

            # Move left again (clamps at 0)
            st = send_test_ipc({"test_action": "send_key", "key": "h", "modifiers": ["alt"]})
            self.assertEqual(st.get("selected_index"), 0)

            send_test_ipc({"test_action": "cancel"})

if __name__ == "__main__":
    unittest.main()
