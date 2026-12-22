#!/usr/bin/env python3
"""
Empirical Challenge Test Suite for Milestone 3 (challenger_m3_1):
Adversarial verification of:
1. -format i (original list index under filtering, multi-item match, multi-select, display-columns)
2. -display-columns (project tabbed column, output full raw line, metadata handling, out-of-range fallback)
3. -password (masked secure input and custom submission)
4. -multi-select (custom ballot strings, Tab toggling, toggle/untoggle deselection, multi-select with -format i)
5. Script mode multi-step workflows with real subshell scripts:
   - Dynamic prompt mutation (\0prompt\x1f...)
   - In-place row updates across interactive multi-step choices
   - ROFI_INFO environment variable passing from row metadata
   - Clean dismissal on exit 0 with empty stdout
   - Custom exit code propagation (exit 10)
   - Graceful error recovery on non-existent scripts
6. Edge cases:
   - Malformed null-byte metadata
   - Pango markup tags & Unicode directional isolate stripping
   - Blank lines in input list
   - Empty input list cancel / exit code 1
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
from pathlib import Path

ROFI_BIN = Path("/Users/mn/Projects/RofiDarwin/build/rofi")
APP_PATH = Path("/Users/mn/Projects/RofiDarwin/build/RofiDarwin.app")
SOCK_PATH = f"/tmp/rofi-{os.getuid()}.sock"

os.environ["ROFI_DARWIN_APP"] = str(APP_PATH)

def send_ipc(msg, timeout=2.0):
    data = json.dumps(msg).encode("utf-8")
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
        s.settimeout(timeout)
        s.connect(SOCK_PATH)
        s.sendall(struct.pack(">I", len(data)) + data)
        raw_len = s.recv(4)
        if not raw_len or len(raw_len) < 4:
            return None
        length = struct.unpack(">I", raw_len)[0]
        buf = b""
        while len(buf) < length:
            c = s.recv(min(length - len(buf), 4096))
            if not c:
                break
            buf += c
        return json.loads(buf.decode("utf-8"))

def ensure_daemon():
    for _ in range(5):
        if os.path.exists(SOCK_PATH):
            try:
                st = send_ipc({"command": "test_action", "action": "get_state"}, timeout=1.0)
                if st and st.get("status") == "ok":
                    return
            except Exception:
                pass
        time.sleep(0.1)

    subprocess.run(["/usr/bin/open", "-g", str(APP_PATH)])
    t0 = time.time()
    while time.time() - t0 < 5.0:
        if os.path.exists(SOCK_PATH):
            try:
                st = send_ipc({"command": "test_action", "action": "get_state"}, timeout=1.0)
                if st and st.get("status") == "ok":
                    return
            except Exception:
                pass
        time.sleep(0.1)
    raise RuntimeError("Failed to connect to RofiDarwin daemon at " + SOCK_PATH)

def dismiss_session():
    try:
        st = send_ipc({"command": "test_action", "action": "get_state"}, timeout=1.0)
        if st and st.get("is_open"):
            send_ipc({"command": "test_action", "action": "cancel"}, timeout=1.0)
            time.sleep(0.05)
    except Exception:
        pass

def wait_for_state(predicate, timeout=3.0, desc="condition"):
    t0 = time.time()
    while time.time() - t0 < timeout:
        try:
            st = send_ipc({"command": "test_action", "action": "get_state"}, timeout=1.0)
            if st and predicate(st):
                return st
        except Exception:
            pass
        time.sleep(0.03)
    raise TimeoutError(f"Timed out waiting for {desc}")

def run_test(name, fn):
    print(f"[TEST] {name} ... ", end="", flush=True)
    dismiss_session()
    try:
        fn()
        print("PASS")
    except Exception as e:
        print(f"FAIL: {e}")
        dismiss_session()
        raise

# =============================================================================
# 1. -format i Tests (Original List Index)
# =============================================================================

def test_format_index_basic():
    """Verify -format i outputs 0-based original index of selected row."""
    items = "Item 0\nItem 1\nItem 2\nItem 3\n"
    p = subprocess.Popen([str(ROFI_BIN), "-dmenu", "-format", "i"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    p.stdin.write(items)
    p.stdin.flush()

    wait_for_state(lambda s: s.get("is_open") and s.get("row_count") == 4, desc="picker open with 4 items")
    # Move to index 2
    send_ipc({"command": "test_action", "action": "send_key", "key": "j", "modifiers": ["ctrl"]})
    send_ipc({"command": "test_action", "action": "send_key", "key": "j", "modifiers": ["ctrl"]})
    send_ipc({"command": "test_action", "action": "accept"})

    out, _ = p.communicate(timeout=2.0)
    assert p.returncode == 0, f"Expected exit code 0, got {p.returncode}"
    assert out == "2\n", f"Expected '2\\n', got {repr(out)}"

def test_format_index_under_filtering():
    """ADVERSARIAL: When filtering down to 1 item, -format i MUST return its ORIGINAL list index, not filtered index 0."""
    items = "Alpha\nBeta\nGamma\nDelta\nEpsilon\n"
    p = subprocess.Popen([str(ROFI_BIN), "-dmenu", "-format", "i"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    p.stdin.write(items)
    p.stdin.flush()

    wait_for_state(lambda s: s.get("is_open") and s.get("row_count") == 5, desc="picker open with 5 items")
    # Filter by "Del" -> matches Delta (original index 3)
    send_ipc({"command": "test_action", "action": "type_text", "text": "Del"})
    wait_for_state(lambda s: s.get("custom_query") == "Del", desc="query set to Del")

    send_ipc({"command": "test_action", "action": "accept"})
    out, _ = p.communicate(timeout=2.0)
    assert p.returncode == 0
    assert out == "3\n", f"Expected original index '3\\n' for Delta, got {repr(out)}"

def test_format_index_multi_match_navigation():
    """Verify navigating among multiple filtered matches returns each item's true original index."""
    items = "Banana split\nApple pie\nBanana bread\nCherry tart\nBanana shake\n"
    p = subprocess.Popen([str(ROFI_BIN), "-dmenu", "-format", "i"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    p.stdin.write(items)
    p.stdin.flush()

    wait_for_state(lambda s: s.get("is_open") and s.get("row_count") == 5, desc="picker open")
    # Filter by "Banana" -> matches: Banana split (orig 0), Banana bread (orig 2), Banana shake (orig 4)
    send_ipc({"command": "test_action", "action": "type_text", "text": "Banana"})
    wait_for_state(lambda s: s.get("custom_query") == "Banana", desc="query set to Banana")

    # Move down to second match: Banana bread (original index 2)
    send_ipc({"command": "test_action", "action": "send_key", "key": "j", "modifiers": ["ctrl"]})
    send_ipc({"command": "test_action", "action": "accept"})

    out, _ = p.communicate(timeout=2.0)
    assert p.returncode == 0
    assert out == "2\n", f"Expected original index '2\\n' for Banana bread, got {repr(out)}"

def test_format_index_with_display_columns():
    """Verify -format i combined with -display-columns returns original index."""
    items = "ID101\tAlpha Fruit\nID102\tBeta Fruit\nID103\tGamma Fruit\n"
    p = subprocess.Popen([str(ROFI_BIN), "-dmenu", "-format", "i", "-display-columns", "2"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    p.stdin.write(items)
    p.stdin.flush()

    wait_for_state(lambda s: s.get("is_open") and s.get("row_count") == 3, desc="picker open")
    # Move to Beta Fruit (orig index 1)
    send_ipc({"command": "test_action", "action": "send_key", "key": "j", "modifiers": ["ctrl"]})
    send_ipc({"command": "test_action", "action": "accept"})

    out, _ = p.communicate(timeout=2.0)
    assert p.returncode == 0
    assert out == "1\n", f"Expected '1\\n', got {repr(out)}"

# =============================================================================
# 2. -display-columns Tests
# =============================================================================

def test_display_columns_projection_and_raw_stdout():
    """Verify -display-columns projects column in UI while stdout prints the FULL raw line."""
    items = "101\tFirst Entry\tActive\n102\tSecond Entry\tPending\n103\tThird Entry\tCompleted\n"
    p = subprocess.Popen([str(ROFI_BIN), "-dmenu", "-display-columns", "2"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    p.stdin.write(items)
    p.stdin.flush()

    st = wait_for_state(lambda s: s.get("is_open") and len(s.get("items", [])) == 3, desc="columns projected")
    assert st["items"] == ["First Entry", "Second Entry", "Third Entry"], f"UI should display column 2, got {st['items']}"

    # Move to Second Entry and accept
    send_ipc({"command": "test_action", "action": "send_key", "key": "j", "modifiers": ["ctrl"]})
    send_ipc({"command": "test_action", "action": "accept"})

    out, _ = p.communicate(timeout=2.0)
    assert p.returncode == 0
    assert out == "102\tSecond Entry\tPending\n", f"Expected full raw line returned, got {repr(out)}"

def test_display_columns_with_metadata():
    """Verify -display-columns extracts column correctly when metadata (\\0) is present."""
    items = (
        "clip1\tCopied Password\0icon\x1flock\x1finfo\x1fsecret\n"
        "clip2\tCopied URL\0icon\x1flink\n"
    )
    p = subprocess.Popen([str(ROFI_BIN), "-dmenu", "-display-columns", "2"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    p.stdin.write(items)
    p.stdin.flush()

    st = wait_for_state(lambda s: s.get("is_open") and len(s.get("items", [])) == 2, desc="items parsed")
    assert st["items"] == ["Copied Password", "Copied URL"], f"Projected text mismatch: {st['items']}"

    # Accept item 0
    send_ipc({"command": "test_action", "action": "accept"})
    out, _ = p.communicate(timeout=2.0)
    assert p.returncode == 0
    assert out == "clip1\tCopied Password\n", f"Expected raw line before \\0, got {repr(out)}"

def test_display_columns_out_of_bounds():
    """Verify out-of-bounds column index falls back to raw line without crashing."""
    items = "SingleColumnLine\nTwo\tColumns\n"
    p = subprocess.Popen([str(ROFI_BIN), "-dmenu", "-display-columns", "5"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    p.stdin.write(items)
    p.stdin.flush()

    st = wait_for_state(lambda s: s.get("is_open") and len(s.get("items", [])) == 2, desc="items loaded")
    assert st["items"][0] == "SingleColumnLine"

    send_ipc({"command": "test_action", "action": "accept"})
    out, _ = p.communicate(timeout=2.0)
    assert p.returncode == 0
    assert out == "SingleColumnLine\n"

# =============================================================================
# 3. -password Tests
# =============================================================================

def test_password_mode_and_submission():
    """Verify -password configures secure input and allows submitting typed password."""
    p = subprocess.Popen([str(ROFI_BIN), "-dmenu", "-password", "-p", "Enter Password:"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    p.stdin.write("")
    p.stdin.flush()

    st = wait_for_state(lambda s: s.get("is_open"), desc="password prompt open")
    assert st.get("layout_config", {}).get("password") == True
    assert st.get("prompt") == "Enter Password:"

    secret = "TopSecret!2026#Vim"
    send_ipc({"command": "test_action", "action": "type_text", "text": secret})
    st = send_ipc({"command": "test_action", "action": "get_state"})
    assert st.get("custom_query") == secret

    send_ipc({"command": "test_action", "action": "accept"})
    out, _ = p.communicate(timeout=2.0)
    assert p.returncode == 0
    assert out == secret + "\n", f"Expected '{secret}\\n', got {repr(out)}"

# =============================================================================
# 4. -multi-select & Custom Ballot Strings
# =============================================================================

def test_multi_select_tab_toggling_and_custom_ballots():
    """Verify -multi-select with custom ballot strings, Tab toggling, and multi-line output."""
    items = "Option Alpha\nOption Beta\nOption Gamma\nOption Delta\n"
    p = subprocess.Popen([
        str(ROFI_BIN), "-dmenu", "-multi-select",
        "-ballot-selected-str", "[*]",
        "-ballot-unselected-str", "[ ]"
    ], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    p.stdin.write(items)
    p.stdin.flush()

    st = wait_for_state(lambda s: s.get("is_open") and len(s.get("items", [])) == 4, desc="multi-select open")
    cfg = st.get("layout_config", {})
    assert cfg.get("multi_select") == True
    assert cfg.get("ballot_selected") == "[*]"
    assert cfg.get("ballot_unselected") == "[ ]"

    # Toggle Option Alpha (index 0) with Tab
    send_ipc({"command": "test_action", "action": "send_key", "key": "tab", "modifiers": []})

    # Move down to Option Gamma (index 2) and toggle with Tab
    send_ipc({"command": "test_action", "action": "send_key", "key": "j", "modifiers": ["ctrl"]})
    send_ipc({"command": "test_action", "action": "send_key", "key": "j", "modifiers": ["ctrl"]})
    send_ipc({"command": "test_action", "action": "send_key", "key": "tab", "modifiers": []})

    # Accept
    send_ipc({"command": "test_action", "action": "accept"})
    out, _ = p.communicate(timeout=2.0)
    assert p.returncode == 0
    assert out == "Option Alpha\nOption Gamma\n", f"Expected multi-line output, got {repr(out)}"

def test_multi_select_toggle_and_untoggle():
    """Verify toggling an item twice deselects it."""
    items = "One\nTwo\nThree\n"
    p = subprocess.Popen([str(ROFI_BIN), "-dmenu", "-multi-select"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    p.stdin.write(items)
    p.stdin.flush()

    wait_for_state(lambda s: s.get("is_open") and len(s.get("items", [])) == 3, desc="items open")

    # Toggle One with Tab, then untoggle One with Tab
    send_ipc({"command": "test_action", "action": "send_key", "key": "tab", "modifiers": []})
    send_ipc({"command": "test_action", "action": "send_key", "key": "tab", "modifiers": []})

    # Move down to Two and toggle
    send_ipc({"command": "test_action", "action": "send_key", "key": "j", "modifiers": ["ctrl"]})
    send_ipc({"command": "test_action", "action": "send_key", "key": "tab", "modifiers": []})

    send_ipc({"command": "test_action", "action": "accept"})
    out, _ = p.communicate(timeout=2.0)
    assert p.returncode == 0
    assert out == "Two\n", f"Expected only Two, got {repr(out)}"

def test_multi_select_with_format_index():
    """Verify -multi-select combined with -format i outputs 0-based indices on separate lines."""
    items = "Item 0\nItem 1\nItem 2\nItem 3\n"
    p = subprocess.Popen([str(ROFI_BIN), "-dmenu", "-multi-select", "-format", "i"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    p.stdin.write(items)
    p.stdin.flush()

    wait_for_state(lambda s: s.get("is_open") and len(s.get("items", [])) == 4, desc="items open")

    # Move to Item 1 and toggle
    send_ipc({"command": "test_action", "action": "send_key", "key": "j", "modifiers": ["ctrl"]})
    send_ipc({"command": "test_action", "action": "send_key", "key": "tab", "modifiers": []})

    # Move to Item 3 and toggle
    send_ipc({"command": "test_action", "action": "send_key", "key": "j", "modifiers": ["ctrl"]})
    send_ipc({"command": "test_action", "action": "send_key", "key": "j", "modifiers": ["ctrl"]})
    send_ipc({"command": "test_action", "action": "send_key", "key": "tab", "modifiers": []})

    send_ipc({"command": "test_action", "action": "accept"})
    out, _ = p.communicate(timeout=2.0)
    assert p.returncode == 0
    assert out == "1\n3\n", f"Expected '1\\n3\\n', got {repr(out)}"

# =============================================================================
# 5. Script Mode Multi-Step Interactive Workflows & Subshells
# =============================================================================

def test_script_mode_interactive_multistep():
    """
    CRITICAL: Empirically verify multi-step workflow with real subshell script:
    Step 1: Choose category -> updates prompt and rows in-place.
    Step 2: Choose action -> executes and exits 0 on empty stdout, dismissing picker.
    """
    script_path = Path("/tmp/test_interactive_workflow.sh")
    script_content = r"""#!/bin/sh
if [ $# -eq 0 ]; then
  printf "\0prompt\x1fCategories\n"
  printf "Network\n"
  printf "System\n"
  exit 0
fi

if [ "$1" = "System" ]; then
  printf "\0prompt\x1fSystem Actions\n"
  printf "Reboot\n"
  printf "PowerOff\n"
  exit 0
fi

if [ "$1" = "Reboot" ]; then
  # Action completed: empty stdout and exit 0 dismisses session!
  exit 0
fi
"""
    script_path.write_text(script_content)
    script_path.chmod(0o755)

    try:
        p = subprocess.Popen([str(ROFI_BIN), "-modi", f"workflow:{script_path}", "-show", "workflow"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        st = wait_for_state(lambda s: s.get("is_open") and s.get("prompt") == "Categories", desc="step 1 Categories")
        assert st["items"] == ["Network", "System"], f"Expected initial items, got {st['items']}"

        # Move to System (index 1) and Accept
        send_ipc({"command": "test_action", "action": "send_key", "key": "j", "modifiers": ["ctrl"]})
        send_ipc({"command": "test_action", "action": "accept"})

        # Step 2: In-place row and prompt update!
        st2 = wait_for_state(lambda s: s.get("is_open") and s.get("prompt") == "System Actions", desc="step 2 System Actions")
        assert st2["items"] == ["Reboot", "PowerOff"], f"Expected step 2 items, got {st2['items']}"

        # Accept Reboot (index 0) -> triggers empty stdout completion
        send_ipc({"command": "test_action", "action": "accept"})

        out, _ = p.communicate(timeout=2.0)
        assert p.returncode == 0, f"Expected exit code 0, got {p.returncode}"
        assert out == "", f"Expected empty stdout on completion, got {repr(out)}"
    finally:
        if script_path.exists():
            script_path.unlink()

def test_script_mode_rofi_info_passing():
    """Verify that row metadata \\0info\\x1f<data> is passed to the script as ROFI_INFO env var."""
    log_file = Path("/tmp/rofi_info_check.log")
    if log_file.exists():
        log_file.unlink()

    script_path = Path("/tmp/test_rofi_info_script.sh")
    script_content = rf"""#!/bin/sh
if [ $# -eq 0 ]; then
  printf "Option Alpha\0info\x1fMETADATA_VALUE_12345\n"
  exit 0
fi

printf "LOGGED_INFO=$ROFI_INFO\n" > "{log_file}"
printf "LOGGED_ARG=$1\n" >> "{log_file}"
exit 0
"""
    script_path.write_text(script_content)
    script_path.chmod(0o755)

    try:
        p = subprocess.Popen([str(ROFI_BIN), "-modi", f"infotest:{script_path}", "-show", "infotest"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        wait_for_state(lambda s: s.get("is_open") and len(s.get("items", [])) == 1, desc="script option loaded")

        # Accept Option Alpha
        send_ipc({"command": "test_action", "action": "accept"})
        p.communicate(timeout=2.0)
        assert p.returncode == 0

        assert log_file.exists(), "Script was not executed on selection"
        content = log_file.read_text()
        assert "LOGGED_INFO=METADATA_VALUE_12345" in content, f"ROFI_INFO missing from env: {content}"
        assert "LOGGED_ARG=Option Alpha" in content, f"Argument missing: {content}"
    finally:
        if script_path.exists():
            script_path.unlink()
        if log_file.exists():
            log_file.unlink()

def test_script_mode_custom_exit_code():
    """Verify custom script non-zero exit code (e.g. 10) is propagated to rofi client."""
    script_path = Path("/tmp/test_exit10_script.sh")
    script_content = """#!/bin/sh
if [ $# -eq 0 ]; then
  printf "Trigger Exit 10\n"
  exit 0
fi

exit 10
"""
    script_path.write_text(script_content)
    script_path.chmod(0o755)

    try:
        p = subprocess.Popen([str(ROFI_BIN), "-modi", f"exit10:{script_path}", "-show", "exit10"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        wait_for_state(lambda s: s.get("is_open") and len(s.get("items", [])) == 1, desc="script option loaded")

        send_ipc({"command": "test_action", "action": "accept"})
        p.communicate(timeout=2.0)
        assert p.returncode == 10, f"Expected returncode 10, got {p.returncode}"
    finally:
        if script_path.exists():
            script_path.unlink()

def test_script_mode_nonexistent_script():
    """Verify invoking non-existent script exits 1 gracefully without hanging."""
    p = subprocess.Popen([str(ROFI_BIN), "-modi", "bad:/nonexistent_123456.sh", "-show", "bad"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    p.communicate(timeout=2.0)
    assert p.returncode == 1

# =============================================================================
# 6. Edge Cases & Robustness
# =============================================================================

def test_edge_case_malformed_metadata():
    """Stress-test parser with malformed null-byte metadata strings."""
    items = (
        "NoSeparator\0junkmetadatawithoutseparator\n"
        "DoubleNull\0\0\0\n"
        "OddTokens\0key\x1fval\x1forphan\n"
        "EmptyKey\0\x1femptykeyval\n"
        "ValidRow\0icon\x1ffoo.png\x1finfo\x1fbar\n"
    )
    p = subprocess.Popen([str(ROFI_BIN), "-dmenu"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    p.stdin.write(items)
    p.stdin.flush()

    st = wait_for_state(lambda s: s.get("is_open") and len(s.get("items", [])) == 5, desc="malformed items parsed safely")
    assert len(st["items"]) == 5

    # Navigate to ValidRow (index 4)
    for _ in range(4):
        send_ipc({"command": "test_action", "action": "send_key", "key": "j", "modifiers": ["ctrl"]})
    send_ipc({"command": "test_action", "action": "accept"})

    out, _ = p.communicate(timeout=2.0)
    assert p.returncode == 0
    assert out == "ValidRow\n"

def test_edge_case_pango_and_unicode_isolates():
    """Verify XML/Pango tags and Unicode isolates are cleanly stripped from displayText."""
    items = (
        "<span foreground=\"red\" weight=\"bold\">Critical Error</span>\u200e\u2068\n"
        "Normal <i>Italic</i> and <u>Underlined</u>\u200b\n"
    )
    p = subprocess.Popen([str(ROFI_BIN), "-dmenu"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    p.stdin.write(items)
    p.stdin.flush()

    st = wait_for_state(lambda s: s.get("is_open") and len(s.get("items", [])) == 2, desc="markup stripped")
    assert st["items"][0] == "Critical Error"
    assert st["items"][1] == "Normal Italic and Underlined"

    # Accept item 0 -> should output raw text
    send_ipc({"command": "test_action", "action": "accept"})
    out, _ = p.communicate(timeout=2.0)
    assert p.returncode == 0
    assert "Critical Error" in out

def test_edge_case_empty_stdin_cancel():
    """Verify rofi with empty stdin exits 1 on cancel."""
    p = subprocess.Popen([str(ROFI_BIN), "-dmenu"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    p.stdin.write("")
    p.stdin.flush()

    wait_for_state(lambda s: s.get("is_open"), desc="empty picker open")
    send_ipc({"command": "test_action", "action": "cancel"})

    out, _ = p.communicate(timeout=2.0)
    assert p.returncode == 1
    assert out == ""


def main():
    print("=" * 70)
    print("Milestone 3 Empirical Challenge Test Suite (Live Daemon & CLI)")
    print("=" * 70)
    ensure_daemon()

    tests = [
        # 1. -format i
        ("1.1 -format i: basic selection index", test_format_index_basic),
        ("1.2 -format i: original index preserved under filtering", test_format_index_under_filtering),
        ("1.3 -format i: multi-match search navigation index", test_format_index_multi_match_navigation),
        ("1.4 -format i: combined with -display-columns", test_format_index_with_display_columns),

        # 2. -display-columns
        ("2.1 -display-columns: column projection & raw full line stdout", test_display_columns_projection_and_raw_stdout),
        ("2.2 -display-columns: with null-byte row metadata", test_display_columns_with_metadata),
        ("2.3 -display-columns: out-of-bounds column fallback", test_display_columns_out_of_bounds),

        # 3. -password
        ("3.1 -password: masked mode & typed secret submission", test_password_mode_and_submission),

        # 4. -multi-select & Custom Ballot Strings
        ("4.1 -multi-select: custom ballot strings & Tab toggling", test_multi_select_tab_toggling_and_custom_ballots),
        ("4.2 -multi-select: toggle & untoggle deselection", test_multi_select_toggle_and_untoggle),
        ("4.3 -multi-select: combined with -format i", test_multi_select_with_format_index),

        # 5. Script mode multi-step workflows & subshells
        ("5.1 Script mode: multi-step in-place prompt/row update loop", test_script_mode_interactive_multistep),
        ("5.2 Script mode: ROFI_INFO environment passing from row metadata", test_script_mode_rofi_info_passing),
        ("5.3 Script mode: custom exit code 10 propagation", test_script_mode_custom_exit_code),
        ("5.4 Script mode: non-existent script graceful exit 1", test_script_mode_nonexistent_script),

        # 6. Edge cases & robustness
        ("6.1 Edge cases: malformed \\0 metadata strings", test_edge_case_malformed_metadata),
        ("6.2 Edge cases: Pango markup and Unicode isolate stripping", test_edge_case_pango_and_unicode_isolates),
        ("6.3 Edge cases: empty stdin cancel exit 1", test_edge_case_empty_stdin_cancel),
    ]

    passed = 0
    failed = 0
    for name, fn in tests:
        try:
            run_test(name, fn)
            passed += 1
        except Exception as e:
            failed += 1
            print(f"FAILED TEST: {name}")

    print("=" * 70)
    print(f"RESULTS: {passed} PASSED, {failed} FAILED (Total: {len(tests)})")
    print("=" * 70)

    if failed > 0:
        sys.exit(1)
    else:
        sys.exit(0)

if __name__ == "__main__":
    main()
