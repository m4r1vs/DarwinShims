#!/usr/bin/env python3
"""
Empirical Challenge Test Suite for Milestone 2:
Native Vim Navigation, Key Combinations, Text Input Isolation, and Boundary Conditions.
"""

import os
import signal
import socket
import struct
import subprocess
import sys
import time
import unittest
import json
from pathlib import Path

APP_PATH = Path("/Users/mn/Projects/RofiDarwin/build/RofiDarwin.app")
ROFI_BIN = Path("/Users/mn/Projects/RofiDarwin/build/rofi")
SOCK_PATH = f"/tmp/rofi-{os.getuid()}.sock"

def send_ipc_message(sock, payload):
    data = json.dumps(payload).encode("utf-8")
    sock.sendall(struct.pack(">I", len(data)) + data)

def recv_ipc_message(sock, timeout=3.0):
    sock.settimeout(timeout)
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

def send_test_ipc(payload):
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
        s.settimeout(3.0)
        s.connect(SOCK_PATH)
        send_ipc_message(s, payload)
        return recv_ipc_message(s)


class TestEmpiricalM2VimNavigation(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        # Kill any running instance and start fresh RofiDarwin daemon
        subprocess.run(["killall", "-9", "RofiDarwin"], stderr=subprocess.DEVNULL)
        if os.path.exists(SOCK_PATH):
            try:
                os.unlink(SOCK_PATH)
            except OSError:
                pass
        time.sleep(0.3)

        subprocess.run(["open", "-g", str(APP_PATH)])
        t0 = time.time()
        ready = False
        while time.time() - t0 < 5.0:
            if os.path.exists(SOCK_PATH):
                try:
                    res = send_test_ipc({"command": "test_action", "action": "get_state"})
                    if res and res.get("status") == "ok":
                        ready = True
                        break
                except Exception:
                    pass
            time.sleep(0.05)
        if not ready:
            raise RuntimeError("Failed to launch RofiDarwin daemon within 5 seconds")

    @classmethod
    def tearDownClass(cls):
        subprocess.run(["killall", "-9", "RofiDarwin"], stderr=subprocess.DEVNULL)
        if os.path.exists(SOCK_PATH):
            try:
                os.unlink(SOCK_PATH)
            except OSError:
                pass

    def setUp(self):
        # Dismiss any open session before each test
        send_test_ipc({"command": "test_action", "action": "cancel"})

    # -------------------------------------------------------------------------
    # 1. Verification of ALL Vim navigation key combinations
    # -------------------------------------------------------------------------

    def test_01_all_row_down_combinations(self):
        """Test Ctrl+j, Alt+j, Down Arrow all move selection down with wrapping."""
        items = ["Item 0", "Item 1", "Item 2", "Item 3"]
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
            client.connect(SOCK_PATH)
            send_ipc_message(client, {
                "command": "session_start",
                "args": ["-dmenu"],
                "env": {},
                "cwd": "/tmp",
                "stdin": "\n".join(items) + "\n"
            })
            time.sleep(0.05)

            # Start at index 0
            st = send_test_ipc({"command": "test_action", "action": "get_state"})
            self.assertEqual(st.get("selected_index"), 0)

            # 1. Ctrl+j -> index 1
            st = send_test_ipc({"command": "test_action", "action": "send_key", "key": "j", "modifiers": ["ctrl"]})
            self.assertEqual(st.get("selected_index"), 1)

            # 2. Alt+j -> index 2
            st = send_test_ipc({"command": "test_action", "action": "send_key", "key": "j", "modifiers": ["alt"]})
            self.assertEqual(st.get("selected_index"), 2)

            # 3. Down arrow -> index 3
            st = send_test_ipc({"command": "test_action", "action": "send_key", "key": "down", "modifiers": []})
            self.assertEqual(st.get("selected_index"), 3)

            # 4. Wrap around: Ctrl+j at bottom wraps to index 0
            st = send_test_ipc({"command": "test_action", "action": "send_key", "key": "j", "modifiers": ["ctrl"]})
            self.assertEqual(st.get("selected_index"), 0)

            send_test_ipc({"command": "test_action", "action": "cancel"})
            recv_ipc_message(client)

    def test_02_all_row_up_combinations(self):
        """Test Ctrl+k, Alt+k, Up Arrow all move selection up with wrapping."""
        items = ["Item 0", "Item 1", "Item 2", "Item 3"]
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
            client.connect(SOCK_PATH)
            send_ipc_message(client, {
                "command": "session_start",
                "args": ["-dmenu"],
                "env": {},
                "cwd": "/tmp",
                "stdin": "\n".join(items) + "\n"
            })
            time.sleep(0.05)

            # Start at index 0, wrap up -> index 3
            st = send_test_ipc({"command": "test_action", "action": "send_key", "key": "k", "modifiers": ["ctrl"]})
            self.assertEqual(st.get("selected_index"), 3)

            # Alt+k -> index 2
            st = send_test_ipc({"command": "test_action", "action": "send_key", "key": "k", "modifiers": ["alt"]})
            self.assertEqual(st.get("selected_index"), 2)

            # Up arrow -> index 1
            st = send_test_ipc({"command": "test_action", "action": "send_key", "key": "up", "modifiers": []})
            self.assertEqual(st.get("selected_index"), 1)

            # Ctrl+k -> index 0
            st = send_test_ipc({"command": "test_action", "action": "send_key", "key": "k", "modifiers": ["ctrl"]})
            self.assertEqual(st.get("selected_index"), 0)

            send_test_ipc({"command": "test_action", "action": "cancel"})
            recv_ipc_message(client)

    def test_03_all_paging_combinations(self):
        """Test Ctrl+e, Alt+e, PageDown (page next) and Ctrl+y, Alt+y, PageUp (page prev)."""
        items = [f"Item {i}" for i in range(30)]
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
            client.connect(SOCK_PATH)
            send_ipc_message(client, {
                "command": "session_start",
                "args": ["-dmenu"],
                "env": {},
                "cwd": "/tmp",
                "stdin": "\n".join(items) + "\n"
            })
            time.sleep(0.05)

            # 1. Ctrl+e -> +5 (index 5)
            st = send_test_ipc({"command": "test_action", "action": "send_key", "key": "e", "modifiers": ["ctrl"]})
            self.assertEqual(st.get("selected_index"), 5)

            # 2. Alt+e -> +5 (index 10)
            st = send_test_ipc({"command": "test_action", "action": "send_key", "key": "e", "modifiers": ["alt"]})
            self.assertEqual(st.get("selected_index"), 10)

            # 3. PageDown -> +5 (index 15)
            st = send_test_ipc({"command": "test_action", "action": "send_key", "key": "pagedown", "modifiers": []})
            self.assertEqual(st.get("selected_index"), 15)

            # 4. Ctrl+y -> -5 (index 10)
            st = send_test_ipc({"command": "test_action", "action": "send_key", "key": "y", "modifiers": ["ctrl"]})
            self.assertEqual(st.get("selected_index"), 10)

            # 5. Alt+y -> -5 (index 5)
            st = send_test_ipc({"command": "test_action", "action": "send_key", "key": "y", "modifiers": ["alt"]})
            self.assertEqual(st.get("selected_index"), 5)

            # 6. PageUp -> -5 (index 0)
            st = send_test_ipc({"command": "test_action", "action": "send_key", "key": "pageup", "modifiers": []})
            self.assertEqual(st.get("selected_index"), 0)

            # Clamping at 0: PageUp when at 0 stays at 0
            st = send_test_ipc({"command": "test_action", "action": "send_key", "key": "y", "modifiers": ["ctrl"]})
            self.assertEqual(st.get("selected_index"), 0)

            send_test_ipc({"command": "test_action", "action": "cancel"})
            recv_ipc_message(client)

    def test_04_grid_horizontal_navigation(self):
        """Test Ctrl+l, Alt+l, Right Arrow and Ctrl+h, Alt+h, Left Arrow."""
        items = [f"GridCell {i}" for i in range(16)]
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
            client.connect(SOCK_PATH)
            send_ipc_message(client, {
                "command": "session_start",
                "args": ["-dmenu", "-theme-str", "listview { columns: 4; lines: 4; }"],
                "env": {},
                "cwd": "/tmp",
                "stdin": "\n".join(items) + "\n"
            })
            time.sleep(0.05)

            # Right with Ctrl+l -> index 1
            st = send_test_ipc({"command": "test_action", "action": "send_key", "key": "l", "modifiers": ["ctrl"]})
            self.assertEqual(st.get("selected_index"), 1)

            # Right with Alt+l -> index 2
            st = send_test_ipc({"command": "test_action", "action": "send_key", "key": "l", "modifiers": ["alt"]})
            self.assertEqual(st.get("selected_index"), 2)

            # Right with Right Arrow -> index 3
            st = send_test_ipc({"command": "test_action", "action": "send_key", "key": "right", "modifiers": []})
            self.assertEqual(st.get("selected_index"), 3)

            # Left with Ctrl+h -> index 2
            st = send_test_ipc({"command": "test_action", "action": "send_key", "key": "h", "modifiers": ["ctrl"]})
            self.assertEqual(st.get("selected_index"), 2)

            # Left with Alt+h -> index 1
            st = send_test_ipc({"command": "test_action", "action": "send_key", "key": "h", "modifiers": ["alt"]})
            self.assertEqual(st.get("selected_index"), 1)

            # Left with Left Arrow -> index 0
            st = send_test_ipc({"command": "test_action", "action": "send_key", "key": "left", "modifiers": []})
            self.assertEqual(st.get("selected_index"), 0)

            # Left at 0 clamps to 0 (no negative index)
            st = send_test_ipc({"command": "test_action", "action": "send_key", "key": "h", "modifiers": ["ctrl"]})
            self.assertEqual(st.get("selected_index"), 0)

            send_test_ipc({"command": "test_action", "action": "cancel"})
            recv_ipc_message(client)

    def test_05_accept_and_cancel_key_actions(self):
        """Test Return, KP_Enter, Escape accept/cancel behavior."""
        # 1. Return
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
            client.connect(SOCK_PATH)
            send_ipc_message(client, {
                "command": "session_start",
                "args": ["-dmenu"],
                "env": {},
                "cwd": "/tmp",
                "stdin": "Option1\nOption2\n"
            })
            time.sleep(0.05)
            send_test_ipc({"command": "test_action", "action": "send_key", "key": "j", "modifiers": ["ctrl"]})
            send_test_ipc({"command": "test_action", "action": "send_key", "key": "return", "modifiers": []})
            resp = recv_ipc_message(client)
            self.assertEqual(resp.get("exit_code"), 0)
            self.assertEqual(resp.get("stdout"), "Option2\n")

        # 2. KP_Enter
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
            client.connect(SOCK_PATH)
            send_ipc_message(client, {
                "command": "session_start",
                "args": ["-dmenu"],
                "env": {},
                "cwd": "/tmp",
                "stdin": "OptionA\nOptionB\n"
            })
            time.sleep(0.05)
            send_test_ipc({"command": "test_action", "action": "send_key", "key": "kp_enter", "modifiers": []})
            resp = recv_ipc_message(client)
            self.assertEqual(resp.get("exit_code"), 0)
            self.assertEqual(resp.get("stdout"), "OptionA\n")

        # 3. Escape
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
            client.connect(SOCK_PATH)
            send_ipc_message(client, {
                "command": "session_start",
                "args": ["-dmenu"],
                "env": {},
                "cwd": "/tmp",
                "stdin": "OptionA\nOptionB\n"
            })
            time.sleep(0.05)
            send_test_ipc({"command": "test_action", "action": "send_key", "key": "escape", "modifiers": []})
            resp = recv_ipc_message(client)
            self.assertEqual(resp.get("exit_code"), 1)
            self.assertEqual(resp.get("stdout"), "")

    # -------------------------------------------------------------------------
    # 2. Text Input vs Navigation Isolation & Corruption Prevention
    # -------------------------------------------------------------------------

    def test_06_text_typing_with_interleaved_navigation(self):
        """Verify typing text filters rows while navigation moves selection without corrupting text."""
        items = [
            "apple pie",
            "apricot jam",
            "application launcher",
            "banana bread",
            "berry crisp"
        ]
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
            client.connect(SOCK_PATH)
            send_ipc_message(client, {
                "command": "session_start",
                "args": ["-dmenu"],
                "env": {},
                "cwd": "/tmp",
                "stdin": "\n".join(items) + "\n"
            })
            time.sleep(0.05)

            # Type 'a'
            send_test_ipc({"command": "test_action", "action": "send_key", "key": "a", "modifiers": []})
            st = send_test_ipc({"command": "test_action", "action": "get_state"})
            self.assertEqual(st.get("input_text"), "a")
            self.assertEqual(st.get("row_count"), 4) # apple pie, apricot jam, application launcher, banana bread

            # Type 'p'
            send_test_ipc({"command": "test_action", "action": "send_key", "key": "p", "modifiers": []})
            st = send_test_ipc({"command": "test_action", "action": "get_state"})
            self.assertEqual(st.get("input_text"), "ap")
            self.assertEqual(st.get("row_count"), 3) # apple pie, apricot jam, application launcher

            # Press Ctrl+j to move to 'apricot jam'
            send_test_ipc({"command": "test_action", "action": "send_key", "key": "j", "modifiers": ["ctrl"]})
            st = send_test_ipc({"command": "test_action", "action": "get_state"})
            self.assertEqual(st.get("selected_index"), 1)
            # CRITICAL CHECK: input_text must remain strictly "ap" (not corrupted by 'j' or control code)
            self.assertEqual(st.get("input_text"), "ap")

            # Press Alt+k to move back up to 'apple pie'
            send_test_ipc({"command": "test_action", "action": "send_key", "key": "k", "modifiers": ["alt"]})
            st = send_test_ipc({"command": "test_action", "action": "get_state"})
            self.assertEqual(st.get("selected_index"), 0)
            self.assertEqual(st.get("input_text"), "ap")

            # Type 'p' again -> "app"
            send_test_ipc({"command": "test_action", "action": "send_key", "key": "p", "modifiers": []})
            st = send_test_ipc({"command": "test_action", "action": "get_state"})
            self.assertEqual(st.get("input_text"), "app")
            self.assertEqual(st.get("row_count"), 2) # apple pie, application launcher

            # Press Ctrl+j -> selects application launcher (index 1)
            send_test_ipc({"command": "test_action", "action": "send_key", "key": "j", "modifiers": ["ctrl"]})
            st = send_test_ipc({"command": "test_action", "action": "get_state"})
            self.assertEqual(st.get("selected_index"), 1)
            self.assertEqual(st.get("input_text"), "app")

            # Press backspace -> "ap"
            send_test_ipc({"command": "test_action", "action": "send_key", "key": "backspace", "modifiers": []})
            st = send_test_ipc({"command": "test_action", "action": "get_state"})
            self.assertEqual(st.get("input_text"), "ap")
            self.assertEqual(st.get("row_count"), 3)

            # Accept current selection
            send_test_ipc({"command": "test_action", "action": "send_key", "key": "return", "modifiers": []})
            resp = recv_ipc_message(client)
            self.assertEqual(resp.get("exit_code"), 0)
            self.assertEqual(resp.get("stdout"), "apricot jam\n")

    def test_07_all_vim_navigation_keys_do_not_leak_into_search_text(self):
        """Stress-test: Send EVERY navigation key combination and verify input_text never changes."""
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
            client.connect(SOCK_PATH)
            send_ipc_message(client, {
                "command": "session_start",
                "args": ["-dmenu"],
                "env": {},
                "cwd": "/tmp",
                "stdin": "Entry 0\nEntry 1\nEntry 2\nEntry 3\nEntry 4\n"
            })
            time.sleep(0.05)

            # Set initial query "safe_text"
            send_test_ipc({"command": "test_action", "action": "type_text", "text": "Entry"})
            st = send_test_ipc({"command": "test_action", "action": "get_state"})
            self.assertEqual(st.get("input_text"), "Entry")

            # List of all navigation key commands
            nav_keys = [
                ("j", ["ctrl"]),
                ("j", ["alt"]),
                ("k", ["ctrl"]),
                ("k", ["alt"]),
                ("l", ["ctrl"]),
                ("l", ["alt"]),
                ("h", ["ctrl"]),
                ("h", ["alt"]),
                ("y", ["ctrl"]),
                ("y", ["alt"]),
                ("e", ["ctrl"]),
                ("e", ["alt"]),
                ("up", []),
                ("down", []),
                ("left", []),
                ("right", []),
                ("pageup", []),
                ("pagedown", []),
            ]

            for key, mods in nav_keys:
                send_test_ipc({"command": "test_action", "action": "send_key", "key": key, "modifiers": mods})
                current_st = send_test_ipc({"command": "test_action", "action": "get_state"})
                self.assertEqual(
                    current_st.get("input_text"),
                    "Entry",
                    f"Navigation key {mods}+{key} corrupted search input to: {current_st.get('input_text')}"
                )

            send_test_ipc({"command": "test_action", "action": "cancel"})
            recv_ipc_message(client)

    # -------------------------------------------------------------------------
    # 3. CLI Input E2E Integration Tests
    # -------------------------------------------------------------------------

    def test_08_cli_dmenu_vim_navigation_pipe_e2e(self):
        """Run rofi -dmenu CLI binary via subprocess and navigate selection via IPC."""
        proc = subprocess.Popen(
            [str(ROFI_BIN), "-dmenu"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True
        )
        proc.stdin.write("Alpha\nBeta\nGamma\nDelta\n")
        proc.stdin.flush()

        # Wait for daemon to receive session
        time.sleep(0.1)
        st = send_test_ipc({"command": "test_action", "action": "get_state"})
        self.assertTrue(st.get("is_open"))
        self.assertEqual(st.get("selected_index"), 0)

        # Move to Gamma: Ctrl+j twice
        send_test_ipc({"command": "test_action", "action": "send_key", "key": "j", "modifiers": ["ctrl"]})
        send_test_ipc({"command": "test_action", "action": "send_key", "key": "j", "modifiers": ["ctrl"]})
        st = send_test_ipc({"command": "test_action", "action": "get_state"})
        self.assertEqual(st.get("selected_index"), 2)

        # Accept
        send_test_ipc({"command": "test_action", "action": "accept"})
        stdout = proc.stdout.read()
        proc.wait(timeout=2.0)
        self.assertEqual(proc.returncode, 0)
        self.assertEqual(stdout.strip(), "Gamma")

    def test_09_cli_dmenu_cancel_escape_e2e(self):
        """Run rofi -dmenu CLI, press escape, verify return code 1 and empty output."""
        proc = subprocess.Popen(
            [str(ROFI_BIN), "-dmenu"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True
        )
        proc.stdin.write("One\nTwo\nThree\n")
        proc.stdin.flush()

        time.sleep(0.1)
        st = send_test_ipc({"command": "test_action", "action": "get_state"})
        self.assertTrue(st.get("is_open"))

        # Cancel with Escape
        send_test_ipc({"command": "test_action", "action": "send_key", "key": "escape", "modifiers": []})
        stdout = proc.stdout.read()
        proc.wait(timeout=2.0)
        self.assertEqual(proc.returncode, 1)
        self.assertEqual(stdout.strip(), "")

    def test_10_cli_format_index_e2e(self):
        """Verify rofi -format i outputs the 0-based index."""
        proc = subprocess.Popen(
            [str(ROFI_BIN), "-dmenu", "-format", "i"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True
        )
        proc.stdin.write("First\nSecond\nThird\n")
        proc.stdin.flush()

        time.sleep(0.1)
        # Move to index 1 with Alt+j
        send_test_ipc({"command": "test_action", "action": "send_key", "key": "j", "modifiers": ["alt"]})
        send_test_ipc({"command": "test_action", "action": "accept"})

        stdout = proc.stdout.read()
        proc.wait(timeout=2.0)
        self.assertEqual(proc.returncode, 0)
        self.assertEqual(stdout.strip(), "1")

    # -------------------------------------------------------------------------
    # 4. Adversarial Stress & Edge Cases
    # -------------------------------------------------------------------------

    def test_11_empty_input_navigation_stability(self):
        """Verify navigation keys on empty input list do not crash daemon."""
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
            client.connect(SOCK_PATH)
            send_ipc_message(client, {
                "command": "session_start",
                "args": ["-dmenu"],
                "env": {},
                "cwd": "/tmp",
                "stdin": ""
            })
            time.sleep(0.05)

            st = send_test_ipc({"command": "test_action", "action": "get_state"})
            self.assertEqual(st.get("row_count"), 0)

            # Rapidly send navigation commands
            for key, mods in [("j", ["ctrl"]), ("k", ["ctrl"]), ("e", ["ctrl"]), ("y", ["ctrl"]), ("down", [])]:
                send_test_ipc({"command": "test_action", "action": "send_key", "key": key, "modifiers": mods})

            st = send_test_ipc({"command": "test_action", "action": "get_state"})
            self.assertEqual(st.get("selected_index"), 0)

            send_test_ipc({"command": "test_action", "action": "cancel"})
            recv_ipc_message(client)

    def test_12_single_item_navigation_stability(self):
        """Verify single item list wraps / clamps to index 0 consistently."""
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
            client.connect(SOCK_PATH)
            send_ipc_message(client, {
                "command": "session_start",
                "args": ["-dmenu"],
                "env": {},
                "cwd": "/tmp",
                "stdin": "OnlyOneItem\n"
            })
            time.sleep(0.05)

            for key, mods in [("j", ["ctrl"]), ("k", ["ctrl"]), ("e", ["ctrl"]), ("y", ["ctrl"])]:
                send_test_ipc({"command": "test_action", "action": "send_key", "key": key, "modifiers": mods})
                st = send_test_ipc({"command": "test_action", "action": "get_state"})
                self.assertEqual(st.get("selected_index"), 0)

            send_test_ipc({"command": "test_action", "action": "accept"})
            resp = recv_ipc_message(client)
            self.assertEqual(resp.get("stdout"), "OnlyOneItem\n")

    def test_13_rapid_burst_key_hammering(self):
        """Stress-test: Send 50 rapid alternating navigation commands."""
        items = [f"Item {i}" for i in range(100)]
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
            client.connect(SOCK_PATH)
            send_ipc_message(client, {
                "command": "session_start",
                "args": ["-dmenu"],
                "env": {},
                "cwd": "/tmp",
                "stdin": "\n".join(items) + "\n"
            })
            time.sleep(0.05)

            for _ in range(25):
                send_test_ipc({"command": "test_action", "action": "send_key", "key": "j", "modifiers": ["ctrl"]})
                send_test_ipc({"command": "test_action", "action": "send_key", "key": "e", "modifiers": ["ctrl"]})
                send_test_ipc({"command": "test_action", "action": "send_key", "key": "k", "modifiers": ["ctrl"]})
                send_test_ipc({"command": "test_action", "action": "send_key", "key": "y", "modifiers": ["ctrl"]})

            st = send_test_ipc({"command": "test_action", "action": "get_state"})
            self.assertTrue(st.get("is_open"))
            self.assertGreaterEqual(st.get("selected_index"), 0)
            self.assertLess(st.get("selected_index"), 100)

            send_test_ipc({"command": "test_action", "action": "cancel"})
            recv_ipc_message(client)


if __name__ == "__main__":
    unittest.main()
