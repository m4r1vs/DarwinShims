#!/usr/bin/env python3
import json
import os
import signal
import socket
import struct
import subprocess
import sys
import time

SOCK_PATH = f"/tmp/rofi-{os.getuid()}.sock"
ROFI_BIN = "/Users/mn/Projects/RofiDarwin/build/rofi"
APP_PATH = "/Users/mn/Projects/RofiDarwin/build/RofiDarwin.app"

os.environ["ROFI_DARWIN_APP"] = APP_PATH

def send_test_ipc(payload):
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
        s.settimeout(2.0)
        s.connect(SOCK_PATH)
        data = json.dumps(payload).encode('utf-8')
        s.sendall(struct.pack('>I', len(data)) + data)
        raw_len = s.recv(4)
        if not raw_len or len(raw_len) < 4:
            return None
        length = struct.unpack('>I', raw_len)[0]
        payload_data = b""
        while len(payload_data) < length:
            chunk = s.recv(length - len(payload_data))
            if not chunk:
                break
            payload_data += chunk
        return json.loads(payload_data.decode('utf-8'))

def kill_daemon():
    subprocess.run(["killall", "-9", "RofiDarwin"], stderr=subprocess.DEVNULL)
    if os.path.exists(SOCK_PATH):
        try:
            os.unlink(SOCK_PATH)
        except OSError:
            pass
    time.sleep(0.5)

def get_output(p):
    stdout = p.stdout.read()
    p.wait(timeout=2)
    stderr = p.stderr.read() if p.stderr else ""
    return stdout, stderr

def test_1_autostart_and_daemon_lifecycle():
    print("--- Test 1: Auto-start & Daemon Lifecycle ---")
    kill_daemon()
    assert not os.path.exists(SOCK_PATH), "Socket should not exist before daemon starts"

    # Run rofi -dmenu with piped input
    input_data = "Item 1\nItem 2\nItem 3\n"
    p = subprocess.Popen(
        [ROFI_BIN, "-dmenu", "-p", "TestPrompt"],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True
    )
    p.stdin.write(input_data)
    p.stdin.close()

    # Poll until socket exists and state is open
    t0 = time.time()
    state = None
    while time.time() - t0 < 3.0:
        if os.path.exists(SOCK_PATH):
            try:
                state = send_test_ipc({"command": "test_action", "action": "get_state"})
                if state and state.get("is_open"):
                    break
            except Exception:
                pass
        time.sleep(0.05)

    assert state is not None, "Failed to get state from daemon"
    print("Daemon state:", state)
    assert state.get("visible") is True or state.get("is_open") is True, "Window should be open"
    assert state.get("prompt") == "TestPrompt", f"Prompt mismatch: {state.get('prompt')}"
    assert state.get("row_count") == 3, f"Row count mismatch: {state.get('row_count')}"
    assert state.get("selected_index") == 0, f"Selected index mismatch: {state.get('selected_index')}"

    # Accept selection via test IPC
    accept_res = send_test_ipc({"command": "test_action", "action": "accept"})
    print("Accept response:", accept_res)

    stdout, stderr = get_output(p)
    print("stdout:", repr(stdout), "exit_code:", p.returncode)
    assert p.returncode == 0, f"Expected returncode 0, got {p.returncode}"
    assert stdout.strip() == "Item 1", f"Expected 'Item 1', got {repr(stdout)}"
    print("Test 1 passed successfully!\n")

def test_2_send_key_and_format_i():
    print("--- Test 2: IPC send_key and -format i ---")
    input_data = "Apple\nBanana\nCherry\n"
    p = subprocess.Popen(
        [ROFI_BIN, "-dmenu", "-format", "i"],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True
    )
    p.stdin.write(input_data)
    p.stdin.close()

    time.sleep(0.1)
    state = send_test_ipc({"test_action": "get_state"})
    assert state and state.get("is_open"), "Session should be open"
    assert state.get("selected_index") == 0

    # Move down using send_key "j"
    res1 = send_test_ipc({"command": "test_action", "action": "send_key", "key": "j", "modifiers": ["ctrl"]})
    print("send_key ctrl+j response:", res1)
    assert res1.get("selected_index") == 1, f"Expected index 1, got {res1.get('selected_index')}"

    # Move down again
    res2 = send_test_ipc({"test_action": "send_key", "key": "Control+j"})
    print("send_key Control+j response:", res2)
    assert res2.get("selected_index") == 2, f"Expected index 2, got {res2.get('selected_index')}"

    # Move up using "k"
    res3 = send_test_ipc({"test_action": "send_key", "key": "Control+k"})
    assert res3.get("selected_index") == 1, f"Expected index 1 (Banana), got {res3.get('selected_index')}"

    # Accept
    send_test_ipc({"test_action": "accept"})
    stdout, stderr = get_output(p)
    print("stdout:", repr(stdout), "exit_code:", p.returncode)
    assert p.returncode == 0, f"Expected returncode 0, got {p.returncode}"
    assert stdout.strip() == "1", f"Expected index '1' for Banana, got {repr(stdout)}"
    print("Test 2 passed successfully!\n")

def test_3_cancel_action():
    print("--- Test 3: Cancel Action ---")
    input_data = "One\nTwo\n"
    p = subprocess.Popen(
        [ROFI_BIN, "-dmenu"],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True
    )
    p.stdin.write(input_data)
    p.stdin.close()

    time.sleep(0.1)
    state = send_test_ipc({"test_action": "get_state"})
    assert state and state.get("is_open")

    # Send cancel
    send_test_ipc({"command": "test_action", "action": "cancel"})
    stdout, stderr = get_output(p)
    print("stdout:", repr(stdout), "exit_code:", p.returncode)
    assert p.returncode == 1, f"Expected exit code 1 on cancel, got {p.returncode}"
    assert stdout == "", f"Expected empty stdout on cancel, got {repr(stdout)}"
    print("Test 3 passed successfully!\n")

def test_4_sigterm_caller_dismissal():
    print("--- Test 4: Client Termination / SIGTERM Dismissal ---")
    input_data = "Alpha\nBeta\nGamma\n"
    p = subprocess.Popen(
        [ROFI_BIN, "-dmenu"],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True
    )
    p.stdin.write(input_data)
    p.stdin.close()

    time.sleep(0.15)
    state = send_test_ipc({"test_action": "get_state"})
    assert state and state.get("is_open"), "Session should be open"

    # Send SIGTERM to the rofi client process (simulating killall rofi)
    print("Sending SIGTERM to client PID:", p.pid)
    p.send_signal(signal.SIGTERM)
    p.wait(timeout=2)
    print("Client terminated with returncode:", p.returncode)

    # Wait briefly for daemon to process EOF
    time.sleep(0.15)
    state_after = send_test_ipc({"test_action": "get_state"})
    print("Daemon state after client SIGTERM:", state_after)
    assert state_after is not None, "Daemon should still be alive!"
    assert state_after.get("is_open") is False, "Window should be dismissed after client dies"
    assert state_after.get("visible") is False, "Window should not be visible"

    # Verify daemon is STILL receptive to new sessions immediately
    p2 = subprocess.Popen(
        [ROFI_BIN, "-dmenu"],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True
    )
    p2.stdin.write("Alive\n")
    p2.stdin.close()
    time.sleep(0.1)
    state2 = send_test_ipc({"test_action": "get_state"})
    assert state2 and state2.get("is_open"), "Daemon should accept new session"
    send_test_ipc({"test_action": "accept"})
    stdout2, _ = get_output(p2)
    assert stdout2.strip() == "Alive"
    print("Test 4 passed successfully!\n")

def test_5_presentation_latency():
    print("--- Test 5: Presentation Latency Benchmark ---")
    latencies = []
    for i in range(5):
        t0 = time.perf_counter()
        p = subprocess.Popen(
            [ROFI_BIN, "-dmenu", "-p", f"Bench{i}"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True
        )
        p.stdin.write("Bench\n")
        p.stdin.close()

        while True:
            st = send_test_ipc({"test_action": "get_state"})
            if st and st.get("is_open"):
                break
            if time.perf_counter() - t0 > 0.1:
                break
        elapsed_ms = (time.perf_counter() - t0) * 1000.0
        latencies.append(elapsed_ms)
        send_test_ipc({"test_action": "accept"})
        get_output(p)

    avg_ms = sum(latencies) / len(latencies)
    print(f"Latencies: {[f'{x:.2f}ms' for x in latencies]}")
    print(f"Average latency: {avg_ms:.2f}ms")
    assert avg_ms < 50.0, f"Average presentation latency {avg_ms:.2f}ms exceeds 50ms requirement"
    print("Test 5 passed successfully!\n")

if __name__ == "__main__":
    try:
        test_1_autostart_and_daemon_lifecycle()
        test_2_send_key_and_format_i()
        test_3_cancel_action()
        test_4_sigterm_caller_dismissal()
        test_5_presentation_latency()
        print("ALL MILESTONE 1 SMOKE TESTS PASSED!")
    finally:
        kill_daemon()
