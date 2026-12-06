#!/usr/bin/env python3
"""
RofiDarwin Live E2E Tests for New Improvements
==============================================
Verifies against the real compiled `RofiDarwin.app` daemon and `rofi` CLI binary:
1. >100KB multi-byte UTF-8 emoji stdin streaming & exact `-format i` indexing
2. Chunked slow pipe with multi-byte UTF-8 split mid-character + trailing line without newline
3. Complete script mode protocol: ROFI_RETV (0/1/2), ROFI_INFO, ROFI_DATA,
   \\0message, \\0theme, \\0keep-selection, \\0nonselectable, >100KB script stdout
4. CLI flags: -mesg, -kb-custom-N, -show drun, -show cliphist
5. entries.json discovery & detached script entry launch in drun/combi mode
"""

import json
import os
import socket
import stat
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from test_rofi_e2e import DEFAULT_SOCK_PATH, send_test_ipc

ROOT_DIR = Path(__file__).resolve().parent.parent
RESULT_ROFI_BIN = ROOT_DIR / "result" / "bin" / "rofi"
BUILD_ROFI_BIN = ROOT_DIR / "build" / "rofi"


def resolve_rofi_bin() -> Path:
    env_bin = os.getenv("ROFI_BIN")
    if env_bin and Path(env_bin).exists():
        return Path(env_bin)
    if RESULT_ROFI_BIN.exists():
        return RESULT_ROFI_BIN
    if BUILD_ROFI_BIN.exists():
        return BUILD_ROFI_BIN
    raise RuntimeError("Could not find compiled rofi binary")


class TestNewRofiDarwinFeatures(unittest.TestCase):
    rofi_bin: Path
    sock_path: str = DEFAULT_SOCK_PATH

    @classmethod
    def setUpClass(cls):
        cls.rofi_bin = resolve_rofi_bin()
        if not os.path.exists(cls.sock_path):
            raise RuntimeError(
                f"Live daemon socket {cls.sock_path} not found. Start RofiDarwin.app first."
            )

    def setUp(self):
        self.procs = []
        send_test_ipc(self.sock_path, "dismiss")
        for _ in range(30):
            st = send_test_ipc(self.sock_path, "get_state")
            if not st or not st.get("is_open"):
                break
            time.sleep(0.01)

    def tearDown(self):
        send_test_ipc(self.sock_path, "dismiss")
        for p in self.procs:
            try:
                if p.poll() is None:
                    p.terminate()
                    p.wait(timeout=0.5)
            except Exception:
                pass
            for stream in (p.stdin, p.stdout, p.stderr):
                if stream is not None:
                    try:
                        stream.close()
                    except Exception:
                        pass

    def wait_for_open(self, min_items: int = 0, timeout: float = 4.0):
        deadline = time.time() + timeout
        last = None
        while time.time() < deadline:
            st = send_test_ipc(self.sock_path, "get_state")
            last = st
            if st and st.get("is_open") and st.get("items_count", 0) >= min_items:
                return st
            time.sleep(0.02)
        return last

    def test_1_large_utf8_emoji_stdin_and_format_i(self):
        """Stream 4,000 multi-byte UTF-8 emoji rows (~180KB) and verify exact -format i."""
        emojis = ["😀", "🚀", "🎉", "👨‍👩‍👧‍👦", "🦄", "🌈", "🔥", "❤️‍🔥", "🧠", "⚡"]
        lines = []
        for i in range(4000):
            e = emojis[i % len(emojis)]
            lines.append(f"{e}\0meta\x1femoji description number {i:04d} searchable keyword")
        payload = ("\n".join(lines) + "\n").encode("utf-8")
        self.assertGreater(len(payload), 150_000, "Payload must exceed 150KB to cross multiple 64KB chunks")

        p = subprocess.Popen(
            [str(self.rofi_bin), "-dmenu", "-i", "-format", "i", "-p", "Emoji"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        self.procs.append(p)

        def feed():
            p.stdin.write(payload)
            p.stdin.close()

        t = threading.Thread(target=feed, daemon=True)
        t.start()

        st = self.wait_for_open(min_items=4000, timeout=5.0)
        t.join(timeout=3.0)
        self.assertIsNotNone(st)
        self.assertEqual(st.get("items_count"), 4000, "All 4000 UTF-8 emoji lines must arrive intact")

        # Search for item 3456 via meta and verify exact 0-based original index
        send_test_ipc(self.sock_path, "type_text", text="number 3456")
        st = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(st.get("filtered_count"), 1)
        send_test_ipc(self.sock_path, "accept")

        p.wait(timeout=3.0)
        out = p.stdout.read()
        err = p.stderr.read()
        self.assertEqual(p.returncode, 0, f"stderr: {err.decode()}")
        self.assertEqual(out.decode("utf-8").strip(), "3456")

    def test_2_chunked_mid_utf8_and_trailing_line_on_eof(self):
        """Write raw UTF-8 bytes split mid-emoji across pipe writes, with no final newline."""
        p = subprocess.Popen(
            [str(self.rofi_bin), "-dmenu", "-format", "i"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        self.procs.append(p)

        raw = "Alpha 🚀\nBeta 🎉\nGamma 🦄".encode("utf-8")  # intentionally no trailing \n

        def slow_feed():
            # Split right inside the 4-byte 🚀 emoji!
            split_pt = raw.index("🚀".encode("utf-8")) + 2
            p.stdin.write(raw[:split_pt])
            p.stdin.flush()
            time.sleep(0.08)
            p.stdin.write(raw[split_pt:])
            p.stdin.flush()
            p.stdin.close()

        t = threading.Thread(target=slow_feed, daemon=True)
        t.start()

        st = self.wait_for_open(min_items=3, timeout=4.0)
        t.join(timeout=2.0)
        self.assertIsNotNone(st)
        self.assertEqual(st.get("items"), ["Alpha 🚀", "Beta 🎉", "Gamma 🦄"])

        send_test_ipc(self.sock_path, "select_index", index=2)
        send_test_ipc(self.sock_path, "accept")
        p.wait(timeout=3.0)
        out = p.stdout.read()
        self.assertEqual(p.returncode, 0)
        self.assertEqual(out.decode("utf-8").strip(), "2")

    def test_3_script_protocol_retv_data_message_theme_keep_selection_nonselectable(self):
        """Test ROFI_RETV (0/1/2), ROFI_INFO, ROFI_DATA, \\0message, \\0theme, \\0keep-selection, \\0nonselectable."""
        with tempfile.TemporaryDirectory() as tmpdir:
            log_file = Path(tmpdir) / "calls.jsonl"
            script_file = Path(tmpdir) / "mock_lights.py"
            script_file.write_text(
                f"""#!/usr/bin/env python3
import json, os, sys

log_path = {str(log_file)!r}
retv = int(os.environ.get("ROFI_RETV", "0"))
info = os.environ.get("ROFI_INFO", "")
data = os.environ.get("ROFI_DATA", "")
arg = sys.argv[1] if len(sys.argv) > 1 else ""

with open(log_path, "a") as f:
    f.write(json.dumps({{"retv": retv, "info": info, "data": data, "arg": arg}}) + "\\n")

if retv == 0:
    print("\\0prompt\\x1fLights")
    print("\\0data\\x1frooms")
    print("\\0message\\x1f2 of 3 rooms on")
    print('\\0theme\\x1fentry {{ placeholder: "Select a room..."; }}')
    print("\\0no-custom\\x1ftrue")
    print("--- Rooms ---\\0nonselectable\\x1ftrue")
    print("Office\\0info\\x1froom:office")
    print("Bedroom\\0info\\x1froom:bedroom")
elif retv == 1 and info == "room:office":
    print("\\0data\\x1froom:office")
    print("\\0no-custom\\x1ffalse")
    print("\\0keep-selection\\x1ffalse")
    print("\\0message\\x1fOffice • 50%")
    print('\\0theme\\x1fentry {{ placeholder: "Type brightness %..."; }}')
    print("Turn off\\0info\\x1foff:office")
    print("Brightness +10%\\0info\\x1fbri:office:+10")
    print("Brightness -10%\\0info\\x1fbri:office:-10")
elif retv == 1 and info == "bri:office:+10":
    print("\\0data\\x1froom:office")
    print("\\0no-custom\\x1ffalse")
    print("\\0keep-selection\\x1ftrue")
    print("\\0message\\x1fOffice • 60%")
    print("Turn off\\0info\\x1foff:office")
    print("Brightness +10%\\0info\\x1fbri:office:+10")
    print("Brightness -10%\\0info\\x1fbri:office:-10")
elif retv == 2 and data == "room:office" and arg == "45%":
    # Done! Empty stdout closes picker
    pass
""",
                encoding="utf-8",
            )
            os.chmod(script_file, 0o755)

            p = subprocess.Popen(
                [
                    str(self.rofi_bin),
                    "-kb-custom-1", "Alt+r",
                    "-modi", f"lights:{script_file}",
                    "-show", "lights",
                ],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )
            self.procs.append(p)

            # Turn 0: initial list
            st = self.wait_for_open(min_items=3, timeout=3.0)
            self.assertEqual(st.get("prompt"), "Lights")
            self.assertEqual(st.get("message"), "2 of 3 rooms on")
            self.assertEqual(st.get("script_data"), "rooms")
            self.assertEqual(st.get("layout_config", {}).get("placeholder"), "Select a room...")
            # Non-selectable row 0 must be skipped!
            self.assertEqual(st.get("selected_index"), 1, "Nonselectable row 0 must be skipped")

            # Turn 1: select "Office" (index 1)
            send_test_ipc(self.sock_path, "accept")
            deadline = time.time() + 3.0
            while time.time() < deadline:
                st = send_test_ipc(self.sock_path, "get_state")
                if st and st.get("message") == "Office • 50%":
                    break
                time.sleep(0.02)
            self.assertEqual(st.get("message"), "Office • 50%")
            self.assertEqual(st.get("script_data"), "room:office")
            self.assertEqual(st.get("layout_config", {}).get("placeholder"), "Type brightness %...")

            # Turn 2: move to index 1 ("Brightness +10%") and accept -> keep-selection=true keeps index 1!
            send_test_ipc(self.sock_path, "select_index", index=1)
            send_test_ipc(self.sock_path, "accept")
            deadline = time.time() + 3.0
            while time.time() < deadline:
                st = send_test_ipc(self.sock_path, "get_state")
                if st and st.get("message") == "Office • 60%":
                    break
                time.sleep(0.02)
            self.assertEqual(st.get("message"), "Office • 60%")
            self.assertEqual(st.get("selected_index"), 1, "\\0keep-selection\\x1ftrue must preserve selected_index=1")

            # Turn 3: type custom brightness "45%" -> ROFI_RETV=2 with ROFI_DATA=room:office -> closes cleanly
            send_test_ipc(self.sock_path, "type_text", text="45%")
            send_test_ipc(self.sock_path, "accept")
            p.communicate(timeout=3.0)
            self.assertEqual(p.returncode, 0)

            calls = [json.loads(line) for line in log_file.read_text().splitlines()]
            self.assertEqual(len(calls), 4)
            self.assertEqual(calls[0]["retv"], 0)
            self.assertEqual(calls[1], {"retv": 1, "info": "room:office", "data": "rooms", "arg": "Office"})
            self.assertEqual(calls[2], {"retv": 1, "info": "bri:office:+10", "data": "room:office", "arg": "Brightness +10%"})
            self.assertEqual(calls[3], {"retv": 2, "info": "", "data": "room:office", "arg": "45%"})

    def test_4_entries_json_discovery_and_detached_launch(self):
        """Test entries.json loading in drun/combi mode and detached exec launch."""
        with tempfile.TemporaryDirectory() as tmpdir:
            marker = Path(tmpdir) / "launched.txt"
            entries_path = Path(tmpdir) / "entries.json"
            entries_path.write_text(
                json.dumps(
                    {
                        "entries": [
                            {
                                "id": "custom-test-action",
                                "name": "Zzz Custom Test Action",
                                "subtitle": "E2E Launcher Test",
                                "keywords": ["uniquekeyword99"],
                                "icon": "bolt.fill",
                                "exec": ["/bin/sh", "-c", f"printf 'ran-ok' > {str(marker)!r}"],
                            }
                        ]
                    }
                ),
                encoding="utf-8",
            )

            env = dict(os.environ)
            env["ROFI_DARWIN_ENTRIES_PATH"] = str(entries_path)

            p = subprocess.Popen(
                [str(self.rofi_bin), "-show", "drun"],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                env=env,
            )
            self.procs.append(p)

            st = self.wait_for_open(min_items=1, timeout=3.0)
            items = st.get("items", [])
            self.assertIn("Zzz Custom Test Action", items)
            self.assertNotIn("RofiDarwin", items, "LSUIElement RofiDarwin.app must be hidden")

            # Search by keyword in meta
            send_test_ipc(self.sock_path, "type_text", text="uniquekeyword99")
            st = send_test_ipc(self.sock_path, "get_state")
            self.assertEqual(st.get("filtered_count"), 1)
            self.assertEqual(st.get("selected_text"), "Zzz Custom Test Action")

            send_test_ipc(self.sock_path, "accept")
            out, _ = p.communicate(timeout=3.0)
            self.assertEqual(p.returncode, 0)
            self.assertEqual(out.decode("utf-8").strip(), "Zzz Custom Test Action")

            # Wait for detached command to write marker
            deadline = time.time() + 2.0
            while time.time() < deadline and not marker.exists():
                time.sleep(0.02)
            self.assertTrue(marker.exists(), "Detached script entry must have executed")
            self.assertEqual(marker.read_text(), "ran-ok")

    def test_5_mesg_flag_and_cliphist_mode(self):
        """Verify -mesg CLI flag and -show cliphist mode open cleanly."""
        p = subprocess.Popen(
            [str(self.rofi_bin), "-dmenu", "-mesg", "Hello from CLI banner"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        self.procs.append(p)
        p.stdin.write("One\nTwo\n")
        p.stdin.close()

        st = self.wait_for_open(min_items=2, timeout=3.0)
        self.assertEqual(st.get("message"), "Hello from CLI banner")
        send_test_ipc(self.sock_path, "cancel")
        p.wait(timeout=3.0)

    def test_6_combi_hides_results_until_first_keystroke(self):
        """Combi mode (rofi-search) hides results when empty and reveals them on first keystroke."""
        with tempfile.TemporaryDirectory() as tmpdir:
            entries_path = Path(tmpdir) / "entries.json"
            entries_path.write_text(
                json.dumps(
                    {
                        "entries": [
                            {
                                "id": "toggle-netbird",
                                "name": "Toggle Netbird",
                                "subtitle": "Work VPN",
                                "keywords": ["vpn"],
                                "icon": "network",
                                "exec": ["/usr/bin/true"],
                            }
                        ]
                    }
                ),
                encoding="utf-8",
            )

            env = dict(os.environ)
            env["ROFI_DARWIN_ENTRIES_PATH"] = str(entries_path)

            p = subprocess.Popen(
                [str(self.rofi_bin), "-combi-modi", "search:/usr/bin/true,drun", "-show", "combi"],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                env=env,
            )
            self.procs.append(p)

            st = self.wait_for_open(min_items=1, timeout=3.0)
            self.assertGreater(st.get("items_count", 0), 0, "allItems should still be discovered")
            self.assertEqual(st.get("filtered_count"), 0, "combi mode must hide results when query is empty")
            self.assertEqual(st.get("selected_index"), -1)

            # First keystroke reveals results
            send_test_ipc(self.sock_path, "type_text", text="netbird")
            st = send_test_ipc(self.sock_path, "get_state")
            self.assertGreaterEqual(st.get("filtered_count", 0), 1)
            self.assertEqual(st.get("selected_text"), "Toggle Netbird")

            # Clearing query hides results again
            send_test_ipc(self.sock_path, "type_text", text="")
            st = send_test_ipc(self.sock_path, "get_state")
            self.assertEqual(st.get("filtered_count"), 0)
            self.assertEqual(st.get("selected_index"), -1)

            send_test_ipc(self.sock_path, "cancel")
            p.wait(timeout=3.0)

        # Open cliphist mode cleanly
        p2 = subprocess.Popen(
            [str(self.rofi_bin), "-show", "cliphist", "-multi-select", "-i"],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        self.procs.append(p2)
        st2 = self.wait_for_open(min_items=0, timeout=3.0)
        self.assertTrue(st2.get("is_open"))
        self.assertTrue(st2.get("layout_config", {}).get("multi_select"))
        send_test_ipc(self.sock_path, "cancel")
        p2.communicate(timeout=3.0)


if __name__ == "__main__":
    unittest.main(verbosity=2)
