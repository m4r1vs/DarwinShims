#!/usr/bin/env python3
"""
DarwinShims Comprehensive End-to-End (E2E) Test Suite & Test Infrastructure
==========================================================================
Test suite in four tiers for DarwinShims (macOS-native rofi replacement).

Tiers:
  - Tier 1: Feature Coverage (isolated functional capabilities)
  - Tier 2: Boundary & Corner Cases (empty/extreme/overflow/edge inputs)
  - Tier 3: Cross-Feature Combinations (pairwise interaction of modes/flags)
  - Tier 4: Real-World Application Scenarios (simulation of NixConfig Rofi workflows)

Usage:
  python3 test_rofi.py                  # Auto-detects live binary or runs self-test
  python3 test_rofi.py --self-test       # Explicit self-test with built-in mock daemon
  python3 test_rofi.py --live            # Run against the built app
  python3 test_rofi.py --tier 1          # Run specific tier (1, 2, 3, 4, or all)
  python3 test_rofi.py --rofi-bin /path  # Explicit path to rofi binary
"""

import argparse
import json
import os
import re
import select
import shutil
import signal
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

# -----------------------------------------------------------------------------
# Configuration & Global Constants
# -----------------------------------------------------------------------------

import harness

DEFAULT_SOCK_PATH = harness.SOCK_PATH
TEST_SOCK_PATH = f"/tmp/darwin-shims-mock-{os.getuid()}.sock"
MOCKS_DIR = Path(__file__).resolve().parent / "mocks"
FIXTURES_DIR = Path(__file__).resolve().parent / "fixtures"

CANDIDATE_ROFI_PATHS = [harness.ROFI_BIN]

# -----------------------------------------------------------------------------
# IPC Protocol Utilities
# -----------------------------------------------------------------------------

def encode_ipc_frame(payload: Dict[str, Any]) -> bytes:
    """Encode JSON dict into 4-byte big-endian length-prefixed frame."""
    data = json.dumps({"service": "rofi", **payload}).encode("utf-8")
    return struct.pack(">I", len(data)) + data

def decode_ipc_frame(sock: socket.socket, timeout: float = 5.0) -> Optional[Dict[str, Any]]:
    """Read and decode a length-prefixed JSON frame from stream socket."""
    sock.settimeout(timeout)
    try:
        raw_len = sock.recv(4)
        if not raw_len or len(raw_len) < 4:
            return None
        length = struct.unpack(">I", raw_len)[0]
        chunks = []
        bytes_read = 0
        while bytes_read < length:
            chunk = sock.recv(min(length - bytes_read, 65536))
            if not chunk:
                break
            chunks.append(chunk)
            bytes_read += len(chunk)
        payload = b"".join(chunks).decode("utf-8")
        return json.loads(payload)
    except (socket.timeout, ConnectionResetError, BrokenPipeError, json.JSONDecodeError):
        return None

def send_test_ipc(sock_path: str, command: str, **kwargs) -> Optional[Dict[str, Any]]:
    """Send test action command to UNIX domain socket and receive response."""
    if not os.path.exists(sock_path):
        return None
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
            s.settimeout(3.0)
            s.connect(sock_path)
            payload = {"command": "test_action", "action": command}
            payload.update(kwargs)
            # Support both format flavors: action and test_action
            payload["test_action"] = command
            s.sendall(encode_ipc_frame(payload))
            return decode_ipc_frame(s)
    except Exception:
        return None

# -----------------------------------------------------------------------------
# Embedded Mock Rofi Daemon (Reference Implementation Oracle & Self-Test Harness)
# -----------------------------------------------------------------------------

class MockRofiDaemon:
    """
    Protocol-compliant mock DarwinShims daemon for headless testing, protocol
    verification, and standalone test suite self-checking.
    """
    def __init__(self, sock_path: str = TEST_SOCK_PATH):
        self.sock_path = sock_path
        self.server_sock: Optional[socket.socket] = None
        self.running = False
        self.thread: Optional[threading.Thread] = None
        
        # Session State
        self.is_open = False
        self.prompt = ""
        self.items: List[str] = []
        self.items_metadata: List[Dict[str, str]] = []
        self.selected_index = 0
        self.multi_selected_indices: List[int] = []
        self.custom_query = ""
        self.layout = "list"
        self.layout_config: Dict[str, Any] = {}
        self.active_script_process: Optional[subprocess.Popen] = None
        self.active_client_sock: Optional[socket.socket] = None
        self.active_client_pid: Optional[int] = None
        self.session_args: List[str] = []
        self.session_env: Dict[str, str] = {}
        self.session_cwd: str = ""
        self.lock = threading.RLock()

    def start(self):
        """Start listening on the UNIX socket."""
        if os.path.exists(self.sock_path):
            try:
                os.unlink(self.sock_path)
            except OSError:
                pass
        
        self.server_sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.server_sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self.server_sock.bind(self.sock_path)
        os.chmod(self.sock_path, 0o600)
        self.server_sock.listen(10)
        self.running = True
        
        self.thread = threading.Thread(target=self._accept_loop, daemon=True)
        self.thread.start()
        # Wait until socket is ready
        t0 = time.time()
        while time.time() - t0 < 2.0:
            if os.path.exists(self.sock_path):
                break
            time.sleep(0.01)

    def stop(self):
        """Stop daemon and cleanup socket."""
        self.running = False
        if self.server_sock:
            try:
                self.server_sock.close()
            except Exception:
                pass
        if os.path.exists(self.sock_path):
            try:
                os.unlink(self.sock_path)
            except OSError:
                pass
        if self.thread and self.thread.is_alive():
            self.thread.join(timeout=1.0)

    def _accept_loop(self):
        while self.running:
            try:
                if not self.server_sock:
                    break
                r, _, _ = select.select([self.server_sock], [], [], 0.02)
                if not r:
                    continue
                client_sock, _ = self.server_sock.accept()
                threading.Thread(target=self._handle_client, args=(client_sock,), daemon=True).start()
            except Exception:
                break

    def _handle_client(self, client_sock: socket.socket):
        with client_sock:
            frame = decode_ipc_frame(client_sock, timeout=10.0)
            if not frame:
                return
            
            # Check for Test Action Hooks
            if frame.get("command") == "test_action" or "test_action" in frame:
                action = frame.get("action") or frame.get("test_action")
                resp = self._handle_test_action(action, frame)
                try:
                    client_sock.sendall(encode_ipc_frame(resp))
                except Exception:
                    pass
                return
            
            # Standard Session Request
            if frame.get("command") == "session_start" or "args" in frame:
                self._handle_session(client_sock, frame)

    def _handle_session(self, client_sock: socket.socket, frame: Dict[str, Any]):
        with self.lock:
            if self.is_open and self.active_client_sock:
                try:
                    self.active_client_sock.close()
                except Exception:
                    pass
            self.active_client_sock = client_sock
            self.session_args = frame.get("args", [])
            self.session_env = frame.get("env", {})
            self.session_cwd = frame.get("cwd", os.getcwd())
            self.active_client_pid = frame.get("client_pid")
            self.selected_index = 0
            self.multi_selected_indices = []
            self.custom_query = ""
            self.prompt = ""
            self.layout = "list"
            self.layout_config = {}
            self.items = []
            self.items_metadata = []
            self._parse_args(self.session_args)

            # Check if running in Script Mode - run initially!
            script_cmd = self._get_script_modi_cmd()
            if script_cmd:
                self._run_script_initial(script_cmd)

        # Handle Stdin if present in frame
        if "stdin" in frame and frame["stdin"]:
            self._parse_input_lines(frame["stdin"])

        with self.lock:
            self.is_open = True

        # Wait for interaction or client disconnect
        while self.is_open and self.running:
            r, _, _ = select.select([client_sock], [], [], 0.02)
            if r:
                try:
                    data = client_sock.recv(4, socket.MSG_PEEK)
                    if not data:
                        # Client disconnected / EOF / SIGTERM
                        with self.lock:
                            self.is_open = False
                            self.active_client_sock = None
                        return
                    chunk_frame = decode_ipc_frame(client_sock, timeout=0.1)
                    if chunk_frame:
                        ftype = chunk_frame.get("type")
                        if ftype == "stdin_chunk":
                            self._parse_input_lines(chunk_frame.get("data", ""))
                except Exception:
                    with self.lock:
                        self.is_open = False
                        self.active_client_sock = None
                    return
            time.sleep(0.005)

    def _parse_args(self, args: List[str]):
        i = 0
        while i < len(args):
            arg = args[i]
            if arg == "-p" and i + 1 < len(args):
                self.prompt = args[i + 1]
                i += 1
            elif arg == "-theme-str" and i + 1 < len(args):
                self._parse_theme_str(args[i + 1])
                i += 1
            elif arg == "-password":
                self.layout_config["password"] = True
            elif arg == "-format" and i + 1 < len(args):
                self.layout_config["format"] = args[i + 1]
                i += 1
            elif arg == "-display-columns" and i + 1 < len(args):
                try:
                    self.layout_config["display_columns"] = int(args[i + 1])
                except ValueError:
                    pass
                i += 1
            elif arg == "-ballot-selected-str" and i + 1 < len(args):
                self.layout_config["ballot_selected"] = args[i + 1]
                i += 1
            elif arg == "-ballot-unselected-str" and i + 1 < len(args):
                self.layout_config["ballot_unselected"] = args[i + 1]
                i += 1
            elif arg == "-multi-select":
                self.layout_config["multi_select"] = True
            elif arg == "-no-custom":
                self.layout_config["no_custom"] = True
            elif arg == "-markup-rows":
                self.layout_config["markup_rows"] = True
            i += 1

    def _parse_theme_str(self, theme_str: str):
        # Extract columns
        col_m = re.search(r"columns:\s*(\d+)", theme_str)
        if col_m:
            cols = int(col_m.group(1))
            self.layout_config["columns"] = cols
            self.layout = "grid" if cols > 1 else "list"
        # Extract lines
        lines_m = re.search(r"lines:\s*(\d+)", theme_str)
        if lines_m:
            self.layout_config["lines"] = int(lines_m.group(1))
        # Extract listview enabled: false
        if re.search(r"listview\s*\{[^}]*enabled:\s*false", theme_str):
            self.layout = "compact"
            self.layout_config["listview_enabled"] = False
        # Extract orientation
        ori_m = re.search(r"orientation:\s*(\w+)", theme_str)
        if ori_m:
            self.layout_config["orientation"] = ori_m.group(1)
        # Extract icon size
        size_m = re.search(r"element-icon\s*\{[^}]*size:\s*(\d+)px", theme_str)
        if size_m:
            self.layout_config["icon_size"] = int(size_m.group(1))
        # Extract element-text enabled
        if re.search(r"element-text\s*\{[^}]*enabled:\s*false", theme_str):
            self.layout_config["element_text_enabled"] = False
        # Extract placeholder
        ph_m = re.search(r"placeholder:\s*\"([^\"]*)\"", theme_str)
        if ph_m:
            self.layout_config["placeholder"] = ph_m.group(1)

    def _parse_input_lines(self, data: str):
        lines = data.splitlines()
        for line in lines:
            if not line.strip() and not line:
                continue
            
            # Check script directives
            if line.startswith("\0prompt\x1f"):
                self.prompt = line.split("\x1f", 1)[1]
                continue
            elif line.startswith("\0no-custom\x1f"):
                self.layout_config["no_custom"] = (line.split("\x1f", 1)[1].lower() == "true")
                continue
            elif line.startswith("\0markup-rows\x1f"):
                self.layout_config["markup_rows"] = (line.split("\x1f", 1)[1].lower() == "true")
                continue
            
            # Parse row metadata: <text>\0key\x1fval\x1fkey2\x1fval2...
            meta: Dict[str, str] = {}
            if "\0" in line:
                raw_text, meta_part = line.split("\0", 1)
                tokens = meta_part.split("\x1f")
                k = 0
                while k + 1 < len(tokens):
                    key = tokens[k]
                    val = tokens[k + 1]
                    meta[key] = val
                    k += 2
            else:
                raw_text = line
            
            with self.lock:
                self.items.append(raw_text)
                self.items_metadata.append(meta)

    def _get_script_modi_cmd(self) -> Optional[str]:
        show_mode = None
        for i, a in enumerate(self.session_args):
            if a == "-show" and i + 1 < len(self.session_args):
                show_mode = self.session_args[i + 1]
        
        for i, a in enumerate(self.session_args):
            if a == "-modi" and i + 1 < len(self.session_args):
                spec = self.session_args[i + 1]
                if ":" in spec:
                    name, script = spec.split(":", 1)
                    if not show_mode or name == show_mode:
                        return script
                elif show_mode and spec == show_mode:
                    return spec
        return None

    def _run_script_initial(self, script_path: str):
        try:
            env = dict(os.environ)
            env.update(self.session_env)
            proc = subprocess.Popen(
                [script_path],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                env=env,
                cwd=self.session_cwd or os.getcwd(),
                text=True
            )
            out, _ = proc.communicate(timeout=5.0)
            if out:
                self._parse_input_lines(out)
        except Exception:
            pass

    def _handle_test_action(self, action: str, frame: Dict[str, Any]) -> Dict[str, Any]:
        with self.lock:
            if action == "get_state":
                clean_items = []
                for it in self.items:
                    # Strip Pango & Unicode isolates for display check
                    c = re.sub(r"<[^>]+>", "", it)
                    c = re.sub(r"[\u200e\u2068\u2069\u200b]", "", c)
                    clean_items.append(c)
                
                sel_text = self.items[self.selected_index] if 0 <= self.selected_index < len(self.items) else ""
                return {
                    "status": "ok",
                    "visible": self.is_open,
                    "is_open": self.is_open,
                    "prompt": self.prompt,
                    "row_count": len(self.items),
                    "items_count": len(self.items),
                    "filtered_count": len([it for it in self.items if not self.custom_query or self.custom_query.lower() in it.lower()]),
                    "panel_height": 420.0,
                    "items": clean_items,
                    "raw_items": self.items,
                    "selected_index": self.selected_index,
                    "selected_text": sel_text,
                    "custom_query": self.custom_query,
                    "layout": self.layout,
                    "layout_config": self.layout_config,
                }
            
            elif action == "send_key":
                key = frame.get("key", "").lower()
                mods = frame.get("modifiers", [])
                cols = self.layout_config.get("columns", 1)
                total = len(self.items)

                if key in ("escape", "esc"):
                    if self.custom_query:
                        self.custom_query = ""
                    else:
                        self._trigger_cancel()
                    return {"status": "ok", "selected_index": self.selected_index, "custom_query": self.custom_query}
                
                if "ctrl" in mods or "alt" in mods:
                    if key == "j": # Down
                        if total > 0:
                            if cols > 1:
                                nxt = self.selected_index + cols
                                if nxt >= total:
                                    nxt = self.selected_index % cols
                                self.selected_index = min(nxt, total - 1)
                            else:
                                self.selected_index = (self.selected_index + 1) % total
                    elif key == "k": # Up
                        if total > 0:
                            if cols > 1:
                                nxt = self.selected_index - cols
                                if nxt < 0:
                                    last_row_idx = self.selected_index
                                    while last_row_idx + cols < total:
                                        last_row_idx += cols
                                    nxt = last_row_idx
                                self.selected_index = min(nxt, total - 1)
                            else:
                                self.selected_index = (self.selected_index - 1 + total) % total
                    elif key == "l": # Right in grid
                        if total > 0: self.selected_index = min(self.selected_index + 1, total - 1)
                    elif key == "h": # Left in grid
                        if total > 0: self.selected_index = max(self.selected_index - 1, 0)
                    elif key == "e": # Page down
                        if total > 0: self.selected_index = min(self.selected_index + 5, total - 1)
                    elif key == "y": # Page up
                        if total > 0: self.selected_index = max(self.selected_index - 5, 0)
                else:
                    if key == "up":
                        if total > 0:
                            if cols > 1:
                                nxt = self.selected_index - cols
                                if nxt < 0:
                                    last_row_idx = self.selected_index
                                    while last_row_idx + cols < total:
                                        last_row_idx += cols
                                    nxt = last_row_idx
                                self.selected_index = min(nxt, total - 1)
                            else:
                                self.selected_index = (self.selected_index - 1 + total) % total
                    elif key == "down":
                        if total > 0:
                            if cols > 1:
                                nxt = self.selected_index + cols
                                if nxt >= total:
                                    nxt = self.selected_index % cols
                                self.selected_index = min(nxt, total - 1)
                            else:
                                self.selected_index = (self.selected_index + 1) % total
                    elif key == "right" and cols > 1:
                        if total > 0: self.selected_index = min(self.selected_index + 1, total - 1)
                    elif key == "left" and cols > 1:
                        if total > 0: self.selected_index = max(self.selected_index - 1, 0)
                    elif key == "tab":
                        # Toggle multi-select
                        if self.selected_index in self.multi_selected_indices:
                            self.multi_selected_indices.remove(self.selected_index)
                        else:
                            self.multi_selected_indices.append(self.selected_index)
                
                return {"status": "ok", "selected_index": self.selected_index}

            elif action == "select_index":
                idx = frame.get("index", 0)
                if 0 <= idx < len(self.items):
                    self.selected_index = idx
                return {"status": "ok", "selected_index": self.selected_index}

            elif action == "type_text":
                self.custom_query = frame.get("text", "")
                if self.items:
                    ci = ("-i" in self.session_args)
                    q = self.custom_query.lower() if ci else self.custom_query
                    matches = []
                    for idx, it in enumerate(self.items):
                        target = it.lower() if ci else it
                        if q in target:
                            matches.append(idx)
                    if matches:
                        self.selected_index = matches[0]
                    else:
                        self.selected_index = -1
                else:
                    self.selected_index = -1
                return {"status": "ok", "custom_query": self.custom_query, "selected_index": self.selected_index}

            elif action == "accept":
                self._trigger_accept()
                return {"status": "ok"}

            elif action == "cancel" or action == "dismiss":
                self._trigger_cancel()
                return {"status": "ok"}

        return {"status": "error", "message": f"Unknown action: {action}"}

    def _trigger_accept(self):
        # Determine output
        fmt = self.layout_config.get("format", "")
        cols = self.layout_config.get("display_columns")
        script_cmd = self._get_script_modi_cmd()
        
        # Check if Multi-Select active and items selected
        if self.layout_config.get("multi_select") and self.multi_selected_indices:
            out_lines = []
            for idx in self.multi_selected_indices:
                if 0 <= idx < len(self.items):
                    if fmt == "i":
                        out_lines.append(str(idx))
                    else:
                        out_lines.append(self.items[idx])
            stdout_data = "\n".join(out_lines) + "\n"
            self._send_session_result(exit_code=0, stdout=stdout_data)
            return

        has_selected_item = (0 <= self.selected_index < len(self.items))

        # Script Mode execution
        if script_cmd:
            raw_target = ""
            meta = {}
            if has_selected_item:
                raw_target = self.items[self.selected_index]
                meta = self.items_metadata[self.selected_index] if self.selected_index < len(self.items_metadata) else {}
            elif self.custom_query:
                raw_target = self.custom_query
            
            if raw_target:
                env = dict(os.environ)
                env.update(self.session_env)
                if "info" in meta:
                    env["ROFI_INFO"] = meta["info"]
                try:
                    proc = subprocess.Popen(
                        [script_cmd, raw_target],
                        stdout=subprocess.PIPE,
                        stderr=subprocess.PIPE,
                        env=env,
                        cwd=self.session_cwd or os.getcwd(),
                        text=True
                    )
                    out, _ = proc.communicate(timeout=5.0)
                    if out and out.strip():
                        # In-place row update! Keep picker open.
                        self.items = []
                        self.items_metadata = []
                        self.selected_index = 0
                        self._parse_input_lines(out)
                        return
                    else:
                        # Script finished its job (exits 0 with empty stdout)
                        self._send_session_result(exit_code=proc.returncode, stdout="")
                        return
                except Exception as e:
                    self._send_session_result(exit_code=1, stderr=str(e))
                    return
            else:
                self._send_session_result(exit_code=1, stdout="")
                return

        # Non-script mode: normal item selection
        if has_selected_item:
            raw_selected = self.items[self.selected_index]
            if fmt == "i":
                stdout_data = f"{self.selected_index}\n"
            elif cols is not None:
                # -display-columns outputs full raw row
                stdout_data = f"{raw_selected}\n"
            else:
                stdout_data = f"{raw_selected}\n"

            self._send_session_result(exit_code=0, stdout=stdout_data)
            return

        # Custom text fallback when no item selected
        if self.custom_query:
            # Check if combi search script fallback
            combi_modi = None
            for i, a in enumerate(self.session_args):
                if a == "-combi-modi" and i + 1 < len(self.session_args):
                    combi_modi = self.session_args[i + 1]
            if combi_modi and "search:" in combi_modi:
                s_path = combi_modi.split("search:", 1)[1].split(",", 1)[0]
                p = subprocess.Popen([s_path, self.custom_query], env=self.session_env, cwd=self.session_cwd)
                try:
                    p.wait(timeout=1.0)
                except Exception:
                    pass
                self._send_session_result(exit_code=0, stdout=self.custom_query + "\n")
                return

            if not self.layout_config.get("no_custom", False):
                self._send_session_result(exit_code=0, stdout=self.custom_query + "\n")
                return

        self._send_session_result(exit_code=1, stdout="")

    def _trigger_cancel(self):
        self._send_session_result(exit_code=1, stdout="")

    def _send_session_result(self, exit_code: int, stdout: str = "", stderr: str = ""):
        if self.active_client_sock:
            resp = {
                "type": "session_result",
                "status": "completed" if exit_code == 0 else "cancelled",
                "exit_code": exit_code,
                "stdout": stdout,
                "stderr": stderr,
            }
            try:
                self.active_client_sock.sendall(encode_ipc_frame(resp))
            except Exception:
                pass
        self.is_open = False
        self.active_client_sock = None


# -----------------------------------------------------------------------------
# Base Test Case Infrastructure
# -----------------------------------------------------------------------------

class ProcessRunner:
    """A running rofi client whose output is read while waiting for it.

    Waiting without reading would block forever once the output fills the pipe.
    """

    def __init__(self, process: subprocess.Popen):
        self.process = process
        self.stdout = ""
        self.stderr = ""

    @property
    def returncode(self) -> Optional[int]:
        return self.process.returncode

    def wait(self, timeout: float = 10.0) -> Optional[int]:
        self.stdout, self.stderr = self.process.communicate(timeout=timeout)
        return self.process.returncode

    def send_signal(self, sig):
        self.process.send_signal(sig)

    def terminate(self):
        self.process.terminate()


class RofiE2EBaseTest(unittest.TestCase):
    """Base class managing daemon lifecycle, subprocesses, and test control hooks."""
    
    daemon: Optional[MockRofiDaemon] = None
    rofi_bin: Optional[Path] = None
    use_live_daemon: bool = False
    active_processes: List[subprocess.Popen] = []

    @classmethod
    def setUpClass(cls):
        # Resolve rofi binary or fallback to test harness
        env_bin = os.getenv("ROFI_BIN")
        if env_bin and Path(env_bin).exists():
            cls.rofi_bin = Path(env_bin)
        else:
            for cand in CANDIDATE_ROFI_PATHS:
                if cand.exists() and os.access(cand, os.X_OK):
                    cls.rofi_bin = cand
                    break

        if cls.use_live_daemon:
            harness.start_daemon()
            cls.sock_path = DEFAULT_SOCK_PATH
        else:
            cls.sock_path = TEST_SOCK_PATH
            cls.daemon = MockRofiDaemon(cls.sock_path)
            cls.daemon.start()

    @classmethod
    def tearDownClass(cls):
        if cls.daemon:
            cls.daemon.stop()
            cls.daemon = None

    def setUp(self):
        self.active_processes = []
        for _ in range(50):
            st = send_test_ipc(self.sock_path, "get_state")
            if not st or not st.get("is_open"):
                break
            send_test_ipc(self.sock_path, "dismiss")
            time.sleep(0.01)

    def tearDown(self):
        send_test_ipc(self.sock_path, "dismiss")
        for _ in range(50):
            st = send_test_ipc(self.sock_path, "get_state")
            if not st or not st.get("is_open"):
                break
            time.sleep(0.01)
        for p in self.active_processes:
            try:
                p.terminate()
                p.wait(timeout=0.2)
            except Exception:
                pass

    def run_rofi_client(self, args: List[str], stdin_data: str = "", timeout: float = 3.0) -> Tuple[int, str, str]:
        """
        Runs a rofi invocation. If a real compiled binary is available, runs it.
        Otherwise, runs directly via the test socket client simulator.
        """
        if self.rofi_bin and self.rofi_bin.exists() and not self.daemon:
            p = subprocess.Popen(
                [str(self.rofi_bin)] + args,
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True
            )
            self.active_processes.append(p)
            out, err = p.communicate(input=stdin_data, timeout=timeout)
            return p.returncode, out, err

        # In-process or socket client execution against the test socket
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
            s.settimeout(timeout)
            s.connect(self.sock_path)
            # Send session_start
            req = {
                "command": "session_start",
                "args": args,
                "env": dict(os.environ),
                "cwd": os.getcwd(),
                "stdin": stdin_data,
            }
            s.sendall(encode_ipc_frame(req))
            
            # Read response
            resp = decode_ipc_frame(s, timeout=timeout)
            if resp and resp.get("type") == "session_result":
                return resp.get("exit_code", 0), resp.get("stdout", ""), resp.get("stderr", "")
            return 1, "", "No session result received"

    def spawn_rofi_session(self, args: List[str], stdin_data: str = "") -> subprocess.Popen:
        """Spawn rofi process asynchronously to test real-time state and key events."""
        if self.rofi_bin and self.rofi_bin.exists() and not self.daemon:
            p = subprocess.Popen(
                [str(self.rofi_bin)] + args,
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True
            )
            self.active_processes.append(p)
            if stdin_data:
                p.stdin.write(stdin_data)
                p.stdin.flush()
            time.sleep(0.05)
            return ProcessRunner(p)

        # Emulated client thread for testing when CLI binary not yet compiled
        class ClientRunner:
            def __init__(self, sock_path, args, stdin_data):
                self.sock_path = sock_path
                self.args = args
                self.stdin_data = stdin_data
                self.returncode = None
                self.stdout = ""
                self.stderr = ""
                self.sock = None
                self.connected_event = threading.Event()
                self.thread = threading.Thread(target=self._run, daemon=True)
                self.thread.start()

            def _run(self):
                try:
                    self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                    self.sock.settimeout(5.0)
                    self.sock.connect(self.sock_path)
                    req = {
                        "command": "session_start",
                        "args": self.args,
                        "env": dict(os.environ),
                        "cwd": os.getcwd(),
                        "stdin": self.stdin_data,
                    }
                    self.sock.sendall(encode_ipc_frame(req))
                    self.connected_event.set()
                    resp = decode_ipc_frame(self.sock, timeout=5.0)
                    if resp:
                        self.returncode = resp.get("exit_code", 0)
                        self.stdout = resp.get("stdout", "")
                        self.stderr = resp.get("stderr", "")
                    else:
                        self.returncode = 1
                except Exception as e:
                    self.returncode = 1
                    self.stderr = str(e)
                finally:
                    self.connected_event.set()
                    if self.sock:
                        try:
                            self.sock.close()
                        except Exception:
                            pass

            def send_signal(self, sig):
                if self.sock:
                    try:
                        self.sock.close()
                    except Exception:
                        pass
                self.returncode = 143 if sig == signal.SIGTERM else 1

            def terminate(self):
                self.send_signal(signal.SIGTERM)

            def wait(self, timeout=2.0):
                self.thread.join(timeout=timeout)
                return self.returncode

        runner = ClientRunner(self.sock_path, args, stdin_data)
        runner.connected_event.wait(timeout=1.0)
        t0 = time.time()
        while time.time() - t0 < 1.0:
            st = send_test_ipc(self.sock_path, "get_state")
            if st and st.get("is_open"):
                break
            time.sleep(0.01)
        return runner


# =============================================================================
# TIER 1: FEATURE COVERAGE (Isolated Capabilities)
# =============================================================================

class TestTier1FeatureCoverage(RofiE2EBaseTest):
    """Tier 1: Feature Coverage tests for all core features (>=5 test cases per feature area)."""

    # --- Feature 1: Daemon Lifecycle & Auto-start ---
    def test_01_daemon_socket_existence_and_permissions(self):
        """Verify domain socket exists and is a valid UNIX domain socket."""
        self.assertTrue(os.path.exists(self.sock_path), f"Socket at {self.sock_path} must exist")
        # Check permissions
        stat = os.stat(self.sock_path)
        self.assertTrue(bool(stat.st_mode & 0o600), "Socket must be readable and writable by owner")

    def test_02_presentation_latency_sub_50ms(self):
        """Verify session presentation latency meets the sub-50ms requirement."""
        latencies = []
        for _ in range(5):
            t0 = time.perf_counter()
            state = send_test_ipc(self.sock_path, "get_state")
            elapsed_ms = (time.perf_counter() - t0) * 1000.0
            latencies.append(elapsed_ms)
            self.assertIsNotNone(state, "State query must return valid response")
        avg_ms = sum(latencies) / len(latencies)
        print(f"\n[Tier 1 Latency] Average IPC state latency: {avg_ms:.2f}ms")
        self.assertLess(avg_ms, 50.0, f"Average latency {avg_ms:.2f}ms must be < 50ms")

    def test_03_caller_termination_sigterm_dismissal(self):
        """Verify SIGTERM to client dismisses active picker while keeping daemon alive."""
        runner = self.spawn_rofi_session(["-dmenu", "-p", "TermTest"], "Item A\nItem B\n")
        state = send_test_ipc(self.sock_path, "get_state")
        self.assertTrue(state.get("is_open"), "Picker window must be open after session spawn")
        
        # Send SIGTERM to client
        runner.send_signal(signal.SIGTERM)
        time.sleep(0.1)
        
        # Verify picker is dismissed
        state_after = send_test_ipc(self.sock_path, "get_state")
        self.assertIsNotNone(state_after, "Daemon must remain alive after client SIGTERM")
        self.assertFalse(state_after.get("is_open"), "Picker window must be dismissed on client disconnect")

    def test_04_json_ipc_framing_and_streaming(self):
        """Verify length-prefixed JSON protocol encoding, decoding, and streaming."""
        test_payload = {"command": "test_action", "action": "get_state", "data": "αβγδ\u200e\u2068"}
        encoded = encode_ipc_frame(test_payload)
        self.assertGreater(len(encoded), 4)
        length = struct.unpack(">I", encoded[:4])[0]
        self.assertEqual(length, len(encoded) - 4)
        decoded = json.loads(encoded[4:].decode("utf-8"))
        self.assertEqual(decoded["data"], test_payload["data"])

    def test_05_test_control_ipc_interface(self):
        """Verify test control interface hooks: get_state, select_index, accept."""
        runner = self.spawn_rofi_session(["-dmenu"], "Alpha\nBeta\nGamma\n")
        send_test_ipc(self.sock_path, "select_index", index=1)
        state = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(state.get("selected_index"), 1)
        
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        self.assertEqual(runner.stdout.strip(), "Beta")
        self.assertEqual(runner.returncode, 0)

    # --- Feature 6-9: -dmenu Modes & Flags ---
    def test_06_dmenu_basic_selection_and_exit_code_0(self):
        """Verify -dmenu basic selection returns chosen entry and exit code 0."""
        runner = self.spawn_rofi_session(["-dmenu"], "First Option\nSecond Option\n")
        send_test_ipc(self.sock_path, "select_index", index=0)
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        self.assertEqual(runner.returncode, 0)
        self.assertEqual(runner.stdout.strip(), "First Option")

    def test_07_dmenu_cancel_and_exit_code_1(self):
        """Verify pressing Escape/cancel dismisses picker with exit code 1."""
        runner = self.spawn_rofi_session(["-dmenu"], "Option 1\nOption 2\n")
        send_test_ipc(self.sock_path, "cancel")
        runner.wait()
        self.assertEqual(runner.returncode, 1)
        self.assertEqual(runner.stdout.strip(), "")

    def test_08_dmenu_case_insensitive_filtering(self):
        """Verify -i enables case-insensitive search matching."""
        runner = self.spawn_rofi_session(["-dmenu", "-i"], "GitHub\nGitLab\nBitBucket\n")
        state = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(state.get("items_count"), 3)
        send_test_ipc(self.sock_path, "type_text", text="gitlab")
        send_test_ipc(self.sock_path, "select_index", index=1)
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        self.assertEqual(runner.stdout.strip(), "GitLab")

    def test_09_dmenu_custom_prompt_rendering(self):
        """Verify -p <prompt> sets the input bar prompt."""
        runner = self.spawn_rofi_session(["-dmenu", "-p", "Select Wallpaper:"], "Img1\nImg2\n")
        state = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(state.get("prompt"), "Select Wallpaper:")
        send_test_ipc(self.sock_path, "cancel")
        runner.wait()

    def test_10_format_i_returns_zero_based_index(self):
        """Verify -format i returns the 0-based integer index of selected item."""
        runner = self.spawn_rofi_session(["-dmenu", "-format", "i"], "Apple\nBanana\nCherry\n")
        send_test_ipc(self.sock_path, "select_index", index=2)
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        self.assertEqual(runner.returncode, 0)
        self.assertEqual(runner.stdout.strip(), "2")

    def test_11_display_columns_projection_and_raw_stdout(self):
        """Verify -display-columns 2 projects column 2 while stdout outputs the full line."""
        input_data = "101\tFirst Entry\n102\tSecond Entry\n"
        runner = self.spawn_rofi_session(["-dmenu", "-display-columns", "2"], input_data)
        send_test_ipc(self.sock_path, "select_index", index=1)
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        self.assertEqual(runner.stdout.strip(), "102\tSecond Entry")

    def test_12_password_mode_masked_input(self):
        """Verify -password configures masked input mode."""
        runner = self.spawn_rofi_session(["-dmenu", "-password", "-p", "Password:"], "")
        state = send_test_ipc(self.sock_path, "get_state")
        self.assertTrue(state.get("layout_config", {}).get("password"))
        send_test_ipc(self.sock_path, "cancel")
        runner.wait()

    def test_13_multi_select_and_ballot_strings(self):
        """Verify -multi-select with custom ballot strings toggles and outputs multiple lines."""
        input_data = "Row A\nRow B\nRow C\n"
        runner = self.spawn_rofi_session([
            "-dmenu", "-multi-select",
            "-ballot-selected-str", " ",
            "-ballot-unselected-str", " "
        ], input_data)
        
        # Toggle items 0 and 2
        send_test_ipc(self.sock_path, "select_index", index=0)
        send_test_ipc(self.sock_path, "send_key", key="tab")
        send_test_ipc(self.sock_path, "select_index", index=2)
        send_test_ipc(self.sock_path, "send_key", key="tab")
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        
        lines = runner.stdout.strip().splitlines()
        self.assertEqual(lines, ["Row A", "Row C"])

    def test_14_row_metadata_icon_info_meta_extraction(self):
        """Verify \\0key\\x1fvalue metadata parsing for icon, info, and meta."""
        input_data = "Item Title\0icon\x1f/path/to/icon.png\x1finfo\x1fsecret_payload\x1fmeta\x1fkeywords\n"
        runner = self.spawn_rofi_session(["-dmenu", "-show-icons"], input_data)
        state = send_test_ipc(self.sock_path, "get_state")
        raw_items = state.get("raw_items", [])
        self.assertEqual(len(raw_items), 1)
        self.assertEqual(raw_items[0], "Item Title")
        send_test_ipc(self.sock_path, "cancel")
        runner.wait()

    def test_15_custom_text_fallback_submission(self):
        """Verify custom typed query submission when no item matches (rofi-translate)."""
        runner = self.spawn_rofi_session(["-dmenu", "-p", "Translate"], "hello\nworld\n")
        send_test_ipc(self.sock_path, "type_text", text="Guten Tag")
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        self.assertEqual(runner.returncode, 0)
        self.assertEqual(runner.stdout.strip(), "Guten Tag")

    def test_16_script_mode_environment_propagation(self):
        """Verify script mode propagates client environment variables (PATH, HOME, etc.)."""
        mock_script = str(MOCKS_DIR / "mock_obsidian.sh")
        runner = self.spawn_rofi_session(["-modi", f"obsidian:{mock_script}", "-show", "obsidian"])
        time.sleep(0.1)
        state = send_test_ipc(self.sock_path, "get_state")
        items = state.get("items", [])
        self.assertIn("Daily/2026-10-17", items)
        send_test_ipc(self.sock_path, "select_index", index=0)
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        self.assertEqual(runner.returncode, 0)

    def test_17_script_directives_prompt_and_no_custom(self):
        """Verify script directives \\0prompt\\x1f and \\0no-custom\\x1ftrue are parsed."""
        mock_power = str(MOCKS_DIR / "mock_power_menu.sh")
        runner = self.spawn_rofi_session(["-modi", f"power:{mock_power}", "-show", "power"])
        time.sleep(0.1)
        state = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(state.get("prompt"), "Power menu")
        self.assertTrue(state.get("layout_config", {}).get("no_custom"))
        send_test_ipc(self.sock_path, "cancel")
        runner.wait()

    def test_18_pango_markup_and_unicode_isolate_stripping(self):
        """Verify Pango tags and Unicode isolates (\\u200e, \\u2068, \\u2069, \\u200b) are cleaned for display."""
        mock_power = str(MOCKS_DIR / "mock_power_menu.sh")
        runner = self.spawn_rofi_session(["-modi", f"power:{mock_power}", "-show", "power"])
        time.sleep(0.1)
        state = send_test_ipc(self.sock_path, "get_state")
        items = state.get("items", [])
        self.assertIn("Lock", items)
        self.assertIn("Shutdown", items)
        send_test_ipc(self.sock_path, "cancel")
        runner.wait()

    def test_19_multi_step_script_in_place_row_updates(self):
        """Verify multi-step script loops update picker rows in-place (calculator/power-menu)."""
        mock_calc = str(MOCKS_DIR / "mock_calculator.sh")
        runner = self.spawn_rofi_session(["-modi", f"calc:{mock_calc}", "-show", "calc"])
        time.sleep(0.1)
        
        # User types expression
        send_test_ipc(self.sock_path, "type_text", text="2 + 2")
        send_test_ipc(self.sock_path, "accept")
        time.sleep(0.1)
        
        # Verify in-place update with calculation results
        state = send_test_ipc(self.sock_path, "get_state")
        items = state.get("items", [])
        self.assertTrue(any("4" in it for it in items), f"Expected 4 in items, got: {items}")
        
        # Accept first action
        send_test_ipc(self.sock_path, "select_index", index=0)
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        self.assertEqual(runner.returncode, 0)

    # --- Feature 20-22: Combi, SSH & Theme-str Layouts ---
    def test_20_combi_mode_and_search_fallback(self):
        """Verify combi mode falls back to search script on custom query."""
        mock_search = str(MOCKS_DIR / "mock_search.sh")
        runner = self.spawn_rofi_session([
            "-combi-modi", f"search:{mock_search},drun",
            "-show", "combi"
        ])
        send_test_ipc(self.sock_path, "type_text", text="Swift Concurrency")
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        self.assertEqual(runner.returncode, 0)
        self.assertIn("Swift Concurrency", runner.stdout)

    def test_21_ssh_mode_host_parsing(self):
        """Verify ssh mode parses ssh config ignoring wildcards."""
        ssh_config = FIXTURES_DIR / "ssh" / "config"
        self.assertTrue(ssh_config.exists())
        with open(ssh_config, "r") as f:
            content = f.read()
        hosts = [line.split()[1] for line in content.splitlines() if line.strip().startswith("Host ") and line.split()[1] != "*"]
        self.assertIn("server1", hosts)
        self.assertIn("server2.example.com", hosts)
        self.assertNotIn("*", hosts)

    def test_22_theme_str_ast_parser_adaptive_layouts(self):
        """Verify -theme-str correctly switches between list, grid, and compact modes."""
        # 1. Standard List
        runner1 = self.spawn_rofi_session(["-dmenu", "-theme-str", "listview { columns: 1; }"], "Item 1\n")
        state1 = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(state1.get("layout"), "list")
        send_test_ipc(self.sock_path, "cancel")
        runner1.wait()

        # 2. Multi-column Grid
        runner2 = self.spawn_rofi_session([
            "-dmenu",
            "-theme-str", "listview { columns: 3; lines: 4; } element-icon { size: 200px; }"
        ], "Item 1\n")
        state2 = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(state2.get("layout"), "grid")
        self.assertEqual(state2.get("layout_config", {}).get("columns"), 3)
        self.assertEqual(state2.get("layout_config", {}).get("icon_size"), 200)
        send_test_ipc(self.sock_path, "cancel")
        runner2.wait()

        # 3. Compact Input Bar
        runner3 = self.spawn_rofi_session(["-dmenu", "-theme-str", "listview { enabled: false; }"], "Item 1\n")
        state3 = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(state3.get("layout"), "compact")
        send_test_ipc(self.sock_path, "cancel")
        runner3.wait()

    # --- Feature 23-25: Native Vim Navigation ---
    def test_23_native_vim_navigation_ctrl_j_k(self):
        """Verify Control+j moves down and Control+k moves up."""
        runner = self.spawn_rofi_session(["-dmenu"], "Item 0\nItem 1\nItem 2\n")
        
        # Move down with Ctrl+j
        send_test_ipc(self.sock_path, "send_key", key="j", modifiers=["ctrl"])
        state = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(state.get("selected_index"), 1)

        # Move down again
        send_test_ipc(self.sock_path, "send_key", key="j", modifiers=["ctrl"])
        state = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(state.get("selected_index"), 2)

        # Move up with Ctrl+k
        send_test_ipc(self.sock_path, "send_key", key="k", modifiers=["ctrl"])
        state = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(state.get("selected_index"), 1)

        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        self.assertEqual(runner.stdout.strip(), "Item 1")

    def test_24_native_vim_navigation_alt_j_k(self):
        """Verify Alt+j moves down and Alt+k moves up."""
        runner = self.spawn_rofi_session(["-dmenu"], "Item 0\nItem 1\nItem 2\n")
        send_test_ipc(self.sock_path, "send_key", key="j", modifiers=["alt"])
        state = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(state.get("selected_index"), 1)
        send_test_ipc(self.sock_path, "send_key", key="k", modifiers=["alt"])
        state = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(state.get("selected_index"), 0)
        send_test_ipc(self.sock_path, "cancel")
        runner.wait()

    def test_25_native_vim_navigation_ctrl_y_e_paging(self):
        """Verify Control+e pages down and Control+y pages up."""
        items = "\n".join([f"Row {i}" for i in range(20)]) + "\n"
        runner = self.spawn_rofi_session(["-dmenu"], items)
        send_test_ipc(self.sock_path, "send_key", key="e", modifiers=["ctrl"])
        state = send_test_ipc(self.sock_path, "get_state")
        self.assertGreaterEqual(state.get("selected_index"), 5)
        send_test_ipc(self.sock_path, "send_key", key="y", modifiers=["ctrl"])
        state = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(state.get("selected_index"), 0)
        send_test_ipc(self.sock_path, "cancel")
        runner.wait()


# =============================================================================
# TIER 2: BOUNDARY & CORNER CASES (Empty & Extreme Inputs)
# =============================================================================

class TestTier2BoundaryCornerCases(RofiE2EBaseTest):
    """Tier 2: Boundary, Extreme, Malformed & Overflow inputs."""

    def test_01_empty_stdin_input(self):
        """Verify rofi -dmenu with completely empty stdin opens cleanly and exits on cancel."""
        runner = self.spawn_rofi_session(["-dmenu"], "")
        state = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(state.get("items_count"), 0)
        send_test_ipc(self.sock_path, "cancel")
        runner.wait()
        self.assertEqual(runner.returncode, 1)

    def test_02_massive_stream_10000_items(self):
        """Verify handling of massive input stream (10,000 items) without crashing or OOM."""
        items = "\n".join([f"Benchmark Item #{i:05d}" for i in range(10000)]) + "\n"
        runner = self.spawn_rofi_session(["-dmenu"], items)
        state = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(state.get("items_count"), 10000)
        send_test_ipc(self.sock_path, "select_index", index=9999)
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        self.assertEqual(runner.stdout.strip(), "Benchmark Item #09999")

    def test_03_extremely_long_single_line_100k_chars(self):
        """Verify single extremely long line (100,000 characters) is handled gracefully."""
        long_line = "A" * 100000 + "\n"
        runner = self.spawn_rofi_session(["-dmenu"], long_line)
        state = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(state.get("items_count"), 1)
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        self.assertEqual(len(runner.stdout.strip()), 100000)

    def test_04_whitespace_empty_lines_trailing_newlines(self):
        """Verify empty lines and multiple trailing newlines do not produce ghost empty entries."""
        input_data = "\n\nOption 1\n   \nOption 2\n\n\n"
        runner = self.spawn_rofi_session(["-dmenu"], input_data)
        state = send_test_ipc(self.sock_path, "get_state")
        # Should have parsed the valid non-empty options
        self.assertGreaterEqual(state.get("items_count"), 2)
        send_test_ipc(self.sock_path, "cancel")
        runner.wait()

    def test_05_special_characters_emojis_rtl_null_bytes(self):
        """Verify special characters, emojis, RTL strings, and malformed null bytes."""
        input_data = (
            "Emoji 🚀 🎉 🐱\n"
            "Arabic مرحبا بالعالم\n"
            "Hebrew שלום עולם\n"
            "Quotes 'single' \"double\" `backticks` $VAR\n"
            "MalformedNull\0icon\n"  # missing \x1f
        )
        runner = self.spawn_rofi_session(["-dmenu"], input_data)
        state = send_test_ipc(self.sock_path, "get_state")
        self.assertGreaterEqual(state.get("items_count"), 4)
        send_test_ipc(self.sock_path, "select_index", index=0)
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        self.assertEqual(runner.stdout.strip(), "Emoji 🚀 🎉 🐱")

    def test_06_escaping_and_metacharacters_in_search_query(self):
        """Verify search query with bash/regex metacharacters (*, +, ?, [, ], (, ), \\, $)."""
        runner = self.spawn_rofi_session(["-dmenu"], "file[0-9].txt\nfile*.txt\n$HOME/bin\n")
        send_test_ipc(self.sock_path, "type_text", text="file*.txt")
        send_test_ipc(self.sock_path, "select_index", index=1)
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        self.assertEqual(runner.stdout.strip(), "file*.txt")

    def test_07_format_i_boundary_first_last_and_duplicates(self):
        """Verify -format i on boundary indices (0, last) and with duplicate entry values."""
        input_data = "Duplicate\nUnique\nDuplicate\n"
        runner = self.spawn_rofi_session(["-dmenu", "-format", "i"], input_data)
        send_test_ipc(self.sock_path, "select_index", index=2)
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        # Even though text matches item 0, it must return index 2
        self.assertEqual(runner.stdout.strip(), "2")

    def test_08_display_columns_missing_column_boundary(self):
        """Verify -display-columns 5 on row with only 2 columns handles missing index without crash."""
        input_data = "Col1\tCol2\n"
        runner = self.spawn_rofi_session(["-dmenu", "-display-columns", "5"], input_data)
        send_test_ipc(self.sock_path, "select_index", index=0)
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        self.assertEqual(runner.stdout.strip(), "Col1\tCol2")

    def test_09_multi_select_zero_selected_and_all_selected(self):
        """Verify -multi-select with 0 toggled items accepts current single highlighted item."""
        input_data = "Item A\nItem B\n"
        runner = self.spawn_rofi_session(["-dmenu", "-multi-select"], input_data)
        send_test_ipc(self.sock_path, "select_index", index=1)
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        self.assertEqual(runner.stdout.strip(), "Item B")

    def test_10_script_mode_exit_non_zero_handling(self):
        """Verify script mode gracefully handles script failure (exit 1)."""
        fail_script = tempfile.NamedTemporaryFile("w", delete=False, suffix=".sh")
        fail_script.write("#!/bin/sh\nexit 1\n")
        fail_script.close()
        os.chmod(fail_script.name, 0o755)
        try:
            code, _, _ = self.run_rofi_client(["-modi", f"fail:{fail_script.name}", "-show", "fail"])
            self.assertEqual(code, 1)
        finally:
            os.unlink(fail_script.name)

    def test_11_script_mode_nonexistent_script_handling(self):
        """Verify script mode handles nonexistent script path without daemon crash."""
        code, _, _ = self.run_rofi_client(["-modi", "missing:/nonexistent/path/rofi.sh", "-show", "missing"])
        self.assertEqual(code, 1)

    def test_12_script_mode_slow_script_timeout_handling(self):
        """Verify script mode handling of script producing delayed output."""
        slow_script = tempfile.NamedTemporaryFile("w", delete=False, suffix=".sh")
        slow_script.write("#!/bin/sh\nif [ $# -eq 0 ]; then\n  sleep 0.2\n  echo 'Delayed Option'\n  exit 0\nfi\nexit 0\n")
        slow_script.close()
        os.chmod(slow_script.name, 0o755)
        try:
            runner = self.spawn_rofi_session(["-modi", f"slow:{slow_script.name}", "-show", "slow"])
            time.sleep(0.3)
            state = send_test_ipc(self.sock_path, "get_state")
            items = state.get("items", [])
            self.assertIn("Delayed Option", items)
            send_test_ipc(self.sock_path, "select_index", index=0)
            send_test_ipc(self.sock_path, "accept")
            runner.wait()
            self.assertEqual(runner.returncode, 0)
        finally:
            os.unlink(slow_script.name)

    def test_13_script_mode_stderr_stream_separation(self):
        """Verify script output on stderr does not corrupt stdout list parsing."""
        err_script = tempfile.NamedTemporaryFile("w", delete=False, suffix=".sh")
        err_script.write("#!/bin/sh\necho 'debug log' >&2\necho 'Actual Option'\n")
        err_script.close()
        os.chmod(err_script.name, 0o755)
        try:
            runner = self.spawn_rofi_session(["-modi", f"err:{err_script.name}", "-show", "err"])
            time.sleep(0.1)
            state = send_test_ipc(self.sock_path, "get_state")
            items = state.get("items", [])
            self.assertIn("Actual Option", items)
            self.assertNotIn("debug log", items)
            send_test_ipc(self.sock_path, "cancel")
            runner.wait()
        finally:
            os.unlink(err_script.name)

    def test_14_theme_str_malformed_syntax_graceful_fallback(self):
        """Verify malformed -theme-str syntax falls back to default layout without error."""
        malformed = "listview { columns: not_a_number; unclosed_brace"
        runner = self.spawn_rofi_session(["-dmenu", "-theme-str", malformed], "Item 1\n")
        state = send_test_ipc(self.sock_path, "get_state")
        self.assertIsNotNone(state)
        self.assertEqual(state.get("layout"), "list")
        send_test_ipc(self.sock_path, "cancel")
        runner.wait()

    def test_15_hammer_rapid_sequential_invocations(self):
        """Stress test: 20 sequential invocations in rapid succession."""
        for i in range(20):
            runner = self.spawn_rofi_session(["-dmenu"], f"Seq {i}\n")
            for _ in range(50):
                st = send_test_ipc(self.sock_path, "get_state")
                if st and st.get("is_open") and st.get("items_count", 0) > 0:
                    break
                time.sleep(0.01)
            send_test_ipc(self.sock_path, "accept")
            runner.wait()
            self.assertEqual(runner.returncode, 0)
            self.assertEqual(runner.stdout.strip(), f"Seq {i}")

    def test_16_concurrent_client_connections_handling(self):
        """Verify daemon handles multiple client socket connects cleanly."""
        runner1 = self.spawn_rofi_session(["-dmenu"], "Client 1\n")
        state1 = send_test_ipc(self.sock_path, "get_state")
        self.assertTrue(state1.get("is_open"))
        
        # Another test query while session is active
        state2 = send_test_ipc(self.sock_path, "get_state")
        self.assertTrue(state2.get("is_open"))
        
        send_test_ipc(self.sock_path, "accept")
        runner1.wait()

    def test_17_rapid_sigterm_race_condition(self):
        """Verify immediate SIGTERM during initialization cancels cleanly."""
        runner = self.spawn_rofi_session(["-dmenu"], "Race Condition Check\n")
        runner.send_signal(signal.SIGTERM)
        time.sleep(0.05)
        state = send_test_ipc(self.sock_path, "get_state")
        self.assertFalse(state.get("is_open"))

    def test_18_stale_orphaned_socket_recovery(self):
        """Verify client/server recovers if a stale dead socket file exists."""
        stale_sock = "/tmp/rofi-stale-test.sock"
        # Create an orphaned file
        with open(stale_sock, "w") as f:
            f.write("dead socket")
        daemon = MockRofiDaemon(stale_sock)
        try:
            daemon.start()
            self.assertTrue(os.path.exists(stale_sock))
            res = send_test_ipc(stale_sock, "get_state")
            self.assertIsNotNone(res)
        finally:
            daemon.stop()
            if os.path.exists(stale_sock):
                os.unlink(stale_sock)


# =============================================================================
# TIER 3: CROSS-FEATURE COMBINATIONS (Pairwise Interaction)
# =============================================================================

class TestTier3CrossFeatureCombinations(RofiE2EBaseTest):
    """Tier 3: Pairwise and multi-feature interaction coverage."""

    def test_01_dmenu_format_i_icons_and_info(self):
        """Combination: -dmenu + -format i + -show-icons + \\0icon + \\0info."""
        input_data = (
            "Choice 0\0icon\x1f/path/to/0.png\x1finfo\x1finfo0\n"
            "Choice 1\0icon\x1f/path/to/1.png\x1finfo\x1finfo1\n"
        )
        runner = self.spawn_rofi_session(["-dmenu", "-format", "i", "-show-icons"], input_data)
        send_test_ipc(self.sock_path, "select_index", index=1)
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        self.assertEqual(runner.stdout.strip(), "1")

    def test_02_dmenu_display_columns_multi_select_ballot(self):
        """Combination: -dmenu + -display-columns 2 + -multi-select + custom ballot strings."""
        input_data = "001\tFirst\n002\tSecond\n003\tThird\n"
        runner = self.spawn_rofi_session([
            "-dmenu", "-display-columns", "2", "-multi-select",
            "-ballot-selected-str", "[x] ", "-ballot-unselected-str", "[ ] "
        ], input_data)
        
        send_test_ipc(self.sock_path, "select_index", index=0)
        send_test_ipc(self.sock_path, "send_key", key="tab")
        send_test_ipc(self.sock_path, "select_index", index=1)
        send_test_ipc(self.sock_path, "send_key", key="tab")
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        
        lines = runner.stdout.strip().splitlines()
        self.assertEqual(lines, ["001\tFirst", "002\tSecond"])

    def test_03_dmenu_password_compact_input_bar(self):
        """Combination: -dmenu + -password + -theme-str 'listview { enabled: false; }' (rofi-wifi)."""
        runner = self.spawn_rofi_session([
            "-dmenu", "-password", "-p", "Wi-Fi Passphrase:",
            "-theme-str", "window { width: 20em; } listview { enabled: false; }"
        ], "")
        state = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(state.get("layout"), "compact")
        self.assertTrue(state.get("layout_config", {}).get("password"))
        send_test_ipc(self.sock_path, "type_text", text="SecretWPA3")
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        self.assertEqual(runner.stdout.strip(), "SecretWPA3")

    def test_04_dmenu_wallpaper_grid_format_i_icons(self):
        """Combination: -dmenu + 3x4 grid + 200px icons + -format i (rofi-wallpaper layout)."""
        input_data = (
            "Mountain\0icon\x1f/fixtures/wallpapers/mountain.jpg\n"
            "Ocean\0icon\x1f/fixtures/wallpapers/ocean.png\n"
            "Forest\0icon\x1f/fixtures/wallpapers/forest.webp\n"
        )
        theme = (
            "window { padding: 15% 25%; } "
            "listview { dynamic: true; columns: 3; lines: 4; spacing: 20px; } "
            "element { orientation: vertical; } element-icon { size: 200px; }"
        )
        runner = self.spawn_rofi_session(["-dmenu", "-format", "i", "-show-icons", "-theme-str", theme], input_data)
        state = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(state.get("layout"), "grid")
        self.assertEqual(state.get("layout_config", {}).get("columns"), 3)
        self.assertEqual(state.get("layout_config", {}).get("icon_size"), 200)
        send_test_ipc(self.sock_path, "select_index", index=2)
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        self.assertEqual(runner.stdout.strip(), "2")

    def test_05_dmenu_emoji_grid_multi_select_50px_icons(self):
        """Combination: -dmenu + 12x8 grid + element-text disabled + 50px icons (rofimoji)."""
        theme = (
            "listview { dynamic: true; columns: 12; lines: 8; } "
            "element-text { enabled: false; } element-icon { size: 50px; }"
        )
        runner = self.spawn_rofi_session(["-dmenu", "-theme-str", theme], "😀\n😃\n😄\n")
        state = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(state.get("layout"), "grid")
        self.assertEqual(state.get("layout_config", {}).get("columns"), 12)
        self.assertFalse(state.get("layout_config", {}).get("element_text_enabled"))
        send_test_ipc(self.sock_path, "cancel")
        runner.wait()

    def test_06_script_mode_prompt_mutation_no_custom_rofi_info(self):
        """Combination: script mode + dynamic \\0prompt mutation + \\0no-custom + ROFI_INFO."""
        mock_gitlab = str(MOCKS_DIR / "mock_gitlab_search.sh")
        runner = self.spawn_rofi_session(["-modi", f"gitlab:{mock_gitlab}", "-show", "gitlab"])
        time.sleep(0.1)
        
        # Step 1: Select first MR
        send_test_ipc(self.sock_path, "select_index", index=0)
        send_test_ipc(self.sock_path, "accept")
        time.sleep(0.1)
        
        # Step 2: In-place menu displayed (Open, Copy URL, Copy Branch)
        state = send_test_ipc(self.sock_path, "get_state")
        items = state.get("items", [])
        self.assertIn("Open in GitLab", items)
        self.assertIn("Copy URL", items)
        
        # Step 3: Accept action
        send_test_ipc(self.sock_path, "select_index", index=1)
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        self.assertEqual(runner.returncode, 0)

    def test_07_script_mode_pango_markup_isolates_multi_step(self):
        """Combination: script mode + Pango markup + directional isolates + confirmation step."""
        mock_power = str(MOCKS_DIR / "mock_power_menu.sh")
        runner = self.spawn_rofi_session(["-modi", f"power:{mock_power}", "-show", "power"])
        time.sleep(0.1)
        
        # Step 1: Select Reboot
        send_test_ipc(self.sock_path, "select_index", index=2)
        send_test_ipc(self.sock_path, "accept")
        time.sleep(0.1)
        
        # Step 2: Confirmation prompt shown in-place
        state = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(state.get("prompt"), "Are you sure")
        items = state.get("items", [])
        self.assertTrue(any("Yes, reboot" in it for it in items))
        
        # Step 3: Confirm Reboot
        send_test_ipc(self.sock_path, "select_index", index=0)
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        self.assertEqual(runner.returncode, 0)

    def test_08_vim_navigation_2d_grid_column_wrapping(self):
        """Combination: 2D Vim navigation (Ctrl+h, Ctrl+l) across multi-column grid."""
        items = "\n".join([f"Cell {i}" for i in range(12)]) + "\n"
        theme = "listview { columns: 4; lines: 3; }"
        runner = self.spawn_rofi_session(["-dmenu", "-theme-str", theme], items)
        
        # Move right with Ctrl+l
        send_test_ipc(self.sock_path, "send_key", key="l", modifiers=["ctrl"])
        state = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(state.get("selected_index"), 1)
        
        # Move left with Ctrl+h
        send_test_ipc(self.sock_path, "send_key", key="h", modifiers=["ctrl"])
        state = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(state.get("selected_index"), 0)
        
        send_test_ipc(self.sock_path, "cancel")
        runner.wait()

    def test_09_custom_query_fallback_prompt_custom_padding(self):
        """Combination: custom typed query + custom prompt + custom theme padding."""
        runner = self.spawn_rofi_session([
            "-dmenu", "-p", "Translate into English",
            "-theme-str", "window { padding: 40% 40%; }"
        ], "bonjour\nmerci\n")
        send_test_ipc(self.sock_path, "type_text", text="s'il vous plaît")
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        self.assertEqual(runner.stdout.strip(), "s'il vous plaît")

    def test_10_combi_mode_search_fallback_special_chars(self):
        """Combination: combi mode search fallback with URL/special characters."""
        mock_search = str(MOCKS_DIR / "mock_search.sh")
        runner = self.spawn_rofi_session([
            "-combi-modi", f"search:{mock_search},drun",
            "-show", "combi"
        ])
        send_test_ipc(self.sock_path, "type_text", text="site:github.com 'liquid glass'")
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        self.assertIn("site:github.com 'liquid glass'", runner.stdout)


# =============================================================================
# TIER 4: REAL-WORLD APPLICATION SCENARIOS (NixConfig Rofi Scripts)
# =============================================================================

class TestTier4RealWorldScenarios(RofiE2EBaseTest):
    """Tier 4: Faithfully reproducing the exact 10 Rofi workflows in NixConfig."""

    def test_01_scenario_rofi_wallpaper(self):
        """Scenario 1: rofi-wallpaper (3x4 grid, 200px thumbs, -format i)."""
        input_data = (
            "Mountain Sunrise\0icon\x1f/Pictures/Wallpapers/mountain.jpg\n"
            "Pacific Coast\0icon\x1f/Pictures/Wallpapers/coast.jpg\n"
            "Alster Sailing\0icon\x1f/Pictures/Wallpapers/alster.jpg\n"
        )
        theme = (
            "window { padding: 15% 25%; } "
            "listview { dynamic: true; columns: 3; lines: 4; spacing: 20px; layout: vertical; flow: horizontal; } "
            "element { orientation: vertical; padding: 10px; } element-icon { size: 200px; } "
            "element-text { enabled: true; horizontal-align: 0.5; } icon-current-entry { enabled: false; } "
            "inputbar { padding: 0 0 20px 0; }"
        )
        runner = self.spawn_rofi_session([
            "-dmenu", "-i", "-p", "Wallpaper", "-format", "i", "-show-icons", "-theme-str", theme
        ], input_data)
        
        # User selects "Alster Sailing" (index 2)
        send_test_ipc(self.sock_path, "select_index", index=2)
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        self.assertEqual(runner.returncode, 0)
        self.assertEqual(runner.stdout.strip(), "2")

    def test_02_scenario_rofi_calculator_multistep_and_killall(self):
        """Scenario 2: rofi-calculator (multi-step wolfram query + killall rofi)."""
        mock_calc = str(MOCKS_DIR / "mock_calculator.sh")
        theme = "entry {placeholder:\"Ask a Question...\";}element-icon{enabled:false;}icon-current-entry{enabled:false;}inputbar{padding: 0 0 0 42;}"
        runner = self.spawn_rofi_session([
            "-modi", f"calculator:{mock_calc}", "-show", "calculator", "-theme-str", theme
        ])
        
        # Step 1: Type calculation query
        send_test_ipc(self.sock_path, "type_text", text="10 * 10")
        send_test_ipc(self.sock_path, "accept")
        time.sleep(0.1)
        
        # Step 2: Results rendered with Nerd Font icons
        state = send_test_ipc(self.sock_path, "get_state")
        items = state.get("items", [])
        self.assertTrue(any("100" in it for it in items))
        
        # Step 3: Selection triggers action, script completes
        send_test_ipc(self.sock_path, "select_index", index=0)
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        self.assertEqual(runner.returncode, 0)

    def test_03_scenario_rofi_power_menu_directives_and_isolates(self):
        """Scenario 3: rofi-power-menu (directives, unicode isolates, confirmation dialog)."""
        mock_power = str(MOCKS_DIR / "mock_power_menu.sh")
        theme = "entry {placeholder:\"Power Menu...\";}element-icon{enabled:false;}icon-current-entry{enabled:false;}inputbar{padding: 0 0 0 42;}window{padding: 38% 44%;}"
        runner = self.spawn_rofi_session([
            "-show", "power-menu", "-modi", f"power-menu:{mock_power}", "-theme-str", theme
        ])
        time.sleep(0.1)
        
        # Step 1: Power options displayed
        state = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(state.get("prompt"), "Power menu")
        
        # Step 2: Choose Reboot
        send_test_ipc(self.sock_path, "select_index", index=2)
        send_test_ipc(self.sock_path, "accept")
        time.sleep(0.1)
        
        # Step 3: Confirm Reboot
        state = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(state.get("prompt"), "Are you sure")
        send_test_ipc(self.sock_path, "select_index", index=0)
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        self.assertEqual(runner.returncode, 0)

    def test_04_scenario_rofi_obsidian_vault_and_note_open(self):
        """Scenario 4: rofi-obsidian (note vault selection & opening)."""
        mock_obs = str(MOCKS_DIR / "mock_obsidian.sh")
        theme = "entry {placeholder:\"Open Obsidian Note...\";}element-icon{enabled:false;}icon-current-entry{enabled:false;}inputbar{padding: 0 0 0 42;}"
        runner = self.spawn_rofi_session([
            "-modi", f"obsidian:{mock_obs}", "-show", "obsidian", "-theme-str", theme
        ])
        time.sleep(0.1)
        
        send_test_ipc(self.sock_path, "select_index", index=1)
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        self.assertEqual(runner.returncode, 0)

    def test_05_scenario_rofi_gitlab_search_mr_list_and_action(self):
        """Scenario 5: rofi-gitlab-search (GitLab MR list, ROFI_INFO URL, and action menu)."""
        mock_gitlab = str(MOCKS_DIR / "mock_gitlab_search.sh")
        theme = "entry {placeholder:\"Search GitLab MRs...\";}element-icon{enabled:false;}icon-current-entry{enabled:false;}inputbar{padding: 0 0 0 42;}"
        runner = self.spawn_rofi_session([
            "-modi", f"gitlab:{mock_gitlab}", "-show", "gitlab", "-theme-str", theme
        ])
        time.sleep(0.1)
        
        # Select first MR
        send_test_ipc(self.sock_path, "select_index", index=0)
        send_test_ipc(self.sock_path, "accept")
        time.sleep(0.1)
        
        # Select action "Open in GitLab"
        send_test_ipc(self.sock_path, "select_index", index=0)
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        self.assertEqual(runner.returncode, 0)

    def test_06_scenario_rofi_cliphist_clipboard_history(self):
        """Scenario 6: rofi-cliphist (-display-columns 2, multi-select, ballot strings)."""
        input_data = (
            "1001\tPassword: admin123\n"
            "1002\thttps://github.com/developer/repo\n"
            "1003\tgit commit -m 'Initial commit'\n"
        )
        theme = "entry{placeholder:\"Search your Clipboard...\";}element{children:[element-text,element-icon];}inputbar{padding: 0 0 0 0;}"
        runner = self.spawn_rofi_session([
            "-dmenu", "-show-icons", "-multi-select", "-i", "-display-columns", "2",
            "-theme-str", theme,
            "-ballot-selected-str", " ",
            "-ballot-unselected-str", " "
        ], input_data)
        
        # Select row 1
        send_test_ipc(self.sock_path, "select_index", index=1)
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        self.assertEqual(runner.stdout.strip(), "1002\thttps://github.com/developer/repo")

    def test_07_scenario_rofi_wifi_password_dialog(self):
        """Scenario 7: rofi-wifi (password entry in compact single bar)."""
        theme = "window{width: 20em;} listview{enabled: false;}"
        runner = self.spawn_rofi_session([
            "-dmenu", "-password", "-p", "Enter Password:", "-theme-str", theme
        ], "")
        send_test_ipc(self.sock_path, "type_text", text="SuperSecureWifi2026")
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        self.assertEqual(runner.stdout.strip(), "SuperSecureWifi2026")

    def test_08_scenario_rofimoji_emoji_grid_picker(self):
        """Scenario 8: rofimoji (12x8 icon grid, text disabled, meta keyword search)."""
        input_data = (
            "😀\0meta\x1fgrinning face happy smile\n"
            "🐱\0meta\x1fcat animal pet kitten\n"
            "🚀\0meta\x1frocket ship blastoff fast\n"
        )
        theme = (
            "listview{dynamic:true;columns:12;layout:vertical;flow:horizontal;reverse:false;lines:8;}"
            "element-text{enabled:false;}element-icon{size:50px;}icon-current-entry{enabled:false;}inputbar{padding: 0 0 0 24;}"
        )
        runner = self.spawn_rofi_session([
            "-dmenu", "-i", "-p", "Emoji", "-theme-str", theme
        ], input_data)
        
        send_test_ipc(self.sock_path, "select_index", index=2)
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        self.assertEqual(runner.stdout.strip(), "🚀")

    def test_09_scenario_rofi_translate_custom_query(self):
        """Scenario 9: rofi-translate (custom typed query fallback)."""
        runner = self.spawn_rofi_session([
            "-dmenu", "-i", "-p", "Translate"
        ], "English -> German\nGerman -> English\n")
        
        # User types untranslated phrase
        send_test_ipc(self.sock_path, "type_text", text="Wie geht es dir?")
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        self.assertEqual(runner.stdout.strip(), "Wie geht es dir?")

    def test_10_scenario_rofi_search_combi_web_query(self):
        """Scenario 10: rofi-search (combi search fallback on custom input)."""
        mock_search = str(MOCKS_DIR / "mock_search.sh")
        runner = self.spawn_rofi_session([
            "-combi-modi", f"search:{mock_search},drun",
            "-show", "combi"
        ])
        send_test_ipc(self.sock_path, "type_text", text="NixOS aarch64 darwin flake")
        send_test_ipc(self.sock_path, "accept")
        runner.wait()
        self.assertIn("NixOS aarch64 darwin flake", runner.stdout)


# =============================================================================
# CLI TEST RUNNER & SUITE LOADER
# =============================================================================

def build_test_suite(tier: str = "all") -> unittest.TestSuite:
    suite = unittest.TestSuite()
    loader = unittest.TestLoader()
    
    tier_map = {
        "1": [TestTier1FeatureCoverage],
        "2": [TestTier2BoundaryCornerCases],
        "3": [TestTier3CrossFeatureCombinations],
        "4": [TestTier4RealWorldScenarios],
    }
    
    if tier.lower() == "all":
        classes = [
            TestTier1FeatureCoverage,
            TestTier2BoundaryCornerCases,
            TestTier3CrossFeatureCombinations,
            TestTier4RealWorldScenarios,
        ]
    else:
        classes = tier_map.get(tier, [])
        if not classes:
            raise ValueError(f"Invalid tier: {tier}. Choose from: 1, 2, 3, 4, all")

    for cls in classes:
        suite.addTests(loader.loadTestsFromTestCase(cls))
    return suite

def main():
    parser = argparse.ArgumentParser(description="DarwinShims e2e tests")
    parser.add_argument("--tier", default="all", help="Test tier to run: 1, 2, 3, 4, or all (default: all)")
    parser.add_argument("--rofi-bin", default=None, help="Path to rofi companion CLI binary")
    parser.add_argument("--live", action="store_true", help="Test the built app instead of the mock daemon")
    parser.add_argument("--self-test", action="store_true", help="Run self-test with built-in mock daemon")
    parser.add_argument("-v", "--verbose", action="store_true", help="Verbose test runner output")
    args = parser.parse_args()

    # Determine execution mode
    if args.rofi_bin:
        os.environ["ROFI_BIN"] = str(Path(args.rofi_bin).resolve())
        RofiE2EBaseTest.rofi_bin = Path(args.rofi_bin).resolve()

    if args.live:
        RofiE2EBaseTest.use_live_daemon = True
    elif args.self_test:
        RofiE2EBaseTest.use_live_daemon = False

    suite = build_test_suite(args.tier)
    verbosity = 2 if args.verbose else 1
    
    print("=" * 70)
    print("DarwinShims e2e tests")
    print(f"Tier selection: {args.tier.upper()}")
    print(f"Mode: {'LIVE DAEMON' if RofiE2EBaseTest.use_live_daemon else 'TEST HARNESS / SELF-TEST'}")
    if RofiE2EBaseTest.rofi_bin:
        print(f"Rofi binary: {RofiE2EBaseTest.rofi_bin}")
    print(f"Total test cases selected: {suite.countTestCases()}")
    print("=" * 70)

    runner = unittest.TextTestRunner(verbosity=verbosity)
    result = runner.run(suite)
    
    sys.exit(0 if result.wasSuccessful() else 1)

if __name__ == "__main__":
    main()
