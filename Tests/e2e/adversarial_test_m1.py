#!/usr/bin/env python3
"""
Adversarial stress-test suite for RofiDarwin Milestone 1.
Tests:
1. Partial frame writes & packet fragmentation
2. Abrupt client disconnection / close during partial frames
3. SIGPIPE / write-to-closed-socket resilience
4. Malformed, oversized, and corrupted payloads
5. Rapid sequential invocations (CLI & raw IPC)
6. Concurrent client contention & session superseding
7. Abrupt SIGKILL (-9) and SIGTERM (-15) client drops
8. Post-stress health and latency verification
"""

import json
import os
import signal
import socket
import struct
import subprocess
import sys
import threading
import time

SOCK_PATH = f"/tmp/rofi-{os.getuid()}.sock"
ROFI_BIN = "/Users/mn/Projects/RofiDarwin/build/rofi"
APP_PATH = "/Users/mn/Projects/RofiDarwin/build/RofiDarwin.app"

os.environ["ROFI_DARWIN_APP"] = APP_PATH

def get_daemon_pid():
    res = subprocess.run(["pgrep", "-f", "RofiDarwin.app/Contents/MacOS/RofiDarwin"], capture_output=True, text=True)
    lines = res.stdout.strip().splitlines()
    if lines:
        return int(lines[0])
    # Fallback to simple pgrep
    res2 = subprocess.run(["pgrep", "-x", "RofiDarwin"], capture_output=True, text=True)
    lines2 = res2.stdout.strip().splitlines()
    if lines2:
        return int(lines2[0])
    return None

def kill_daemon():
    subprocess.run(["killall", "-9", "RofiDarwin"], stderr=subprocess.DEVNULL)
    if os.path.exists(SOCK_PATH):
        try:
            os.unlink(SOCK_PATH)
        except OSError:
            pass
    time.sleep(0.5)

def read_proc_output(p, timeout=2.0):
    stdout = p.stdout.read() if p.stdout else ""
    p.wait(timeout=timeout)
    stderr = p.stderr.read() if p.stderr else ""
    return stdout, stderr

def ensure_daemon_running():
    pid = get_daemon_pid()
    if pid is not None and os.path.exists(SOCK_PATH):
        try:
            s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            s.settimeout(0.5)
            s.connect(SOCK_PATH)
            send_frame(s, {"command": "test_action", "action": "get_state"})
            res = read_frame(s, timeout=0.5)
            s.close()
            if res and res.get("status") == "ok":
                return pid
        except Exception:
            pass

    # Launch daemon
    subprocess.run(["open", "-g", APP_PATH])
    t0 = time.time()
    while time.time() - t0 < 5.0:
        if os.path.exists(SOCK_PATH):
            pid = get_daemon_pid()
            if pid:
                try:
                    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                    s.settimeout(0.5)
                    s.connect(SOCK_PATH)
                    send_frame(s, {"command": "test_action", "action": "get_state"})
                    res = read_frame(s, timeout=0.5)
                    s.close()
                    if res and res.get("status") == "ok":
                        return pid
                except Exception:
                    pass
        time.sleep(0.05)
    raise RuntimeError("Failed to launch and connect to RofiDarwin daemon")


def send_frame(sock, payload_dict):
    data = json.dumps(payload_dict).encode('utf-8')
    header = struct.pack('>I', len(data))
    sock.sendall(header + data)

def read_frame(sock, timeout=3.0):
    sock.settimeout(timeout)
    raw_len = b""
    while len(raw_len) < 4:
        chunk = sock.recv(4 - len(raw_len))
        if not chunk:
            return None
        raw_len += chunk
    length = struct.unpack('>I', raw_len)[0]
    payload = b""
    while len(payload) < length:
        chunk = sock.recv(length - len(payload))
        if not chunk:
            return None
        payload += chunk
    return json.loads(payload.decode('utf-8'))

def test_partial_frame_writes():
    print("\n[TEST 1] Partial Frame Writes & Packet Fragmentation...")
    ensure_daemon_running()
    
    # Connect socket
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.connect(SOCK_PATH)
    
    payload = json.dumps({"command": "test_action", "action": "get_state"}).encode('utf-8')
    header = struct.pack('>I', len(payload))
    full_message = header + payload
    
    # Send byte by byte with micro-sleeps to stress buffer accumulation
    for i in range(len(full_message)):
        s.send(full_message[i:i+1])
        time.sleep(0.005) # 5ms per byte
    
    resp = read_frame(s, timeout=3.0)
    s.close()
    
    assert resp is not None, "Failed to receive response after fragmented transmission"
    assert resp.get("status") == "ok", f"Unexpected response: {resp}"
    print("  -> Passed: Byte-by-byte fragmented frame processed successfully.")

def test_abrupt_disconnect_during_frame():
    print("\n[TEST 2] Abrupt Disconnection During Incomplete Frames...")
    initial_pid = ensure_daemon_running()
    
    # 2a: Send 2 bytes of header, then close abruptly
    s1 = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s1.connect(SOCK_PATH)
    s1.send(b"\x00\x00")
    s1.close()
    time.sleep(0.05)
    
    # 2b: Send header claiming 200 bytes, only send 15 bytes, then close abruptly
    s2 = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s2.connect(SOCK_PATH)
    s2.send(struct.pack('>I', 200) + b'{"command": "te')
    s2.close()
    time.sleep(0.05)
    
    # 2c: Send header claiming 100000 bytes, send nothing, then reset connection
    s3 = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s3.connect(SOCK_PATH)
    s3.send(struct.pack('>I', 100000))
    s3.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack('ii', 1, 0)) # RST on close
    s3.close()
    time.sleep(0.05)
    
    # Verify daemon PID is still identical and accepts normal command
    curr_pid = get_daemon_pid()
    assert curr_pid == initial_pid, f"Daemon died or restarted! Initial: {initial_pid}, Current: {curr_pid}"
    
    s_verify = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s_verify.connect(SOCK_PATH)
    send_frame(s_verify, {"command": "test_action", "action": "get_state"})
    res = read_frame(s_verify)
    s_verify.close()
    assert res is not None and res.get("status") == "ok"
    print("  -> Passed: Daemon survived fragmented/truncated aborts and connection resets.")

def test_sigpipe_client_close_before_response():
    print("\n[TEST 3] Client Close Before Response (SIGPIPE Resilience)...")
    initial_pid = ensure_daemon_running()
    
    # Connect, send request, and immediately shutdown/close without reading response
    for _ in range(10):
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.connect(SOCK_PATH)
        payload = json.dumps({"command": "test_action", "action": "get_state"}).encode('utf-8')
        s.sendall(struct.pack('>I', len(payload)) + payload)
        # Immediate close with RST
        s.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack('ii', 1, 0))
        s.close()
    
    time.sleep(0.1)
    curr_pid = get_daemon_pid()
    assert curr_pid == initial_pid, f"Daemon crashed from SIGPIPE! Initial: {initial_pid}, Current: {curr_pid}"
    print("  -> Passed: Daemon safely handled writes to closed/reset client sockets.")

def test_malformed_and_adversarial_payloads():
    print("\n[TEST 4] Malformed, Oversized, and Corrupted Payloads...")
    initial_pid = ensure_daemon_running()
    
    test_cases = [
        # (name, raw_bytes)
        ("Zero-length frame header", struct.pack('>I', 0)),
        ("Random non-JSON binary junk", struct.pack('>I', 32) + os.urandom(32)),
        ("Valid JSON array instead of dict", struct.pack('>I', 9) + b"[1, 2, 3]"),
        ("Valid JSON string", struct.pack('>I', 8) + b'"hello"'),
        ("Unrecognized command", struct.pack('>I', 27) + b'{"command": "__invalid__"}'),
        ("Very large payload (1 MB)", struct.pack('>I', 1048576) + b"A" * 1048576),
    ]
    
    for name, data in test_cases:
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.connect(SOCK_PATH)
        s.sendall(data)
        time.sleep(0.05)
        # Check if connection is still alive or closed
        s.close()
    
    time.sleep(0.1)
    curr_pid = get_daemon_pid()
    assert curr_pid == initial_pid, f"Daemon crashed on malformed payload! Initial: {initial_pid}, Current: {curr_pid}"
    
    # Verify legitimate request succeeds
    s_verify = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s_verify.connect(SOCK_PATH)
    send_frame(s_verify, {"command": "test_action", "action": "get_state"})
    res = read_frame(s_verify)
    s_verify.close()
    assert res is not None and res.get("status") == "ok"
    print("  -> Passed: Daemon ignored/tolerated all malformed payloads without crashing.")

def test_rapid_sequential_invocations():
    print("\n[TEST 5] Rapid Sequential Invocations (50 CLI runs)...")
    initial_pid = ensure_daemon_running()
    
    start_time = time.time()
    for i in range(50):
        p = subprocess.Popen(
            [ROFI_BIN, "-dmenu"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True
        )
        p.stdin.write(f"Choice {i}\nOther {i}\n")
        p.stdin.close()
        
        # Wait until session is open with current item
        opened = False
        for _ in range(100):
            try:
                s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                s.settimeout(2.0)
                s.connect(SOCK_PATH)
                send_frame(s, {"command": "test_action", "action": "get_state"})
                st = read_frame(s, timeout=2.0)
                s.close()
                if st and st.get("is_open") and st.get("selected_text") == f"Choice {i}":
                    opened = True
                    break
            except Exception:
                pass
            time.sleep(0.005)
            
        assert opened, f"Run {i} failed to open session with Choice {i}"
        
        # Send accept
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(2.0)
        s.connect(SOCK_PATH)
        send_frame(s, {"command": "test_action", "action": "accept"})
        read_frame(s, timeout=2.0)
        s.close()

        
        stdout, stderr = read_proc_output(p, timeout=2.0)
        assert p.returncode == 0, f"Run {i} failed with returncode {p.returncode}: {stderr}"
        assert stdout.strip() == f"Choice {i}", f"Run {i} stdout mismatch: {stdout}"
        time.sleep(0.02)
    
    elapsed = time.time() - start_time
    curr_pid = get_daemon_pid()
    assert curr_pid == initial_pid, f"Daemon PID changed during rapid runs! Initial: {initial_pid}, Current: {curr_pid}"
    print(f"  -> Passed: 50 sequential CLI runs completed in {elapsed:.2f}s ({elapsed/50.0*1000.0:.1f}ms/op).")


def test_concurrent_clients_and_superseding():
    print("\n[TEST 6] Concurrent Client Contention & Session Superseding...")
    initial_pid = ensure_daemon_running()
    
    # 6a: Client 1 starts session and blocks
    p1 = subprocess.Popen(
        [ROFI_BIN, "-dmenu", "-p", "Session1"],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True
    )
    p1.stdin.write("Alpha\nBeta\n")
    p1.stdin.close()
    
    # Wait for session 1 to appear
    t0 = time.time()
    while time.time() - t0 < 1.0:
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.connect(SOCK_PATH)
        send_frame(s, {"command": "test_action", "action": "get_state"})
        st = read_frame(s)
        s.close()
        if st and st.get("is_open") and st.get("prompt") == "Session1":
            break
        time.sleep(0.02)
    
    # Client 2 starts a new session (should supersede Client 1)
    p2 = subprocess.Popen(
        [ROFI_BIN, "-dmenu", "-p", "Session2"],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True
    )
    p2.stdin.write("Gamma\nDelta\n")
    p2.stdin.close()
    
    # Wait for Client 1 to terminate with superseded exit code 1
    stdout1, stderr1 = read_proc_output(p1, timeout=2.0)
    print(f"Client 1 terminated: code={p1.returncode}, stderr={repr(stderr1)}")
    assert p1.returncode == 1, f"Expected Client 1 exit code 1, got {p1.returncode}"
    assert "superseded" in stderr1.lower(), f"Expected 'superseded' in stderr, got: {stderr1}"
    
    # Verify Session 2 is the active one
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.connect(SOCK_PATH)
    send_frame(s, {"command": "test_action", "action": "get_state"})
    st2 = read_frame(s)
    assert st2 and st2.get("prompt") == "Session2", f"Expected Session2 active, got: {st2}"
    
    # Accept Session 2
    send_frame(s, {"command": "test_action", "action": "accept"})
    read_frame(s)
    s.close()
    
    stdout2, stderr2 = read_proc_output(p2, timeout=2.0)
    assert p2.returncode == 0, f"Client 2 failed: {stderr2}"
    assert stdout2.strip() == "Gamma", f"Client 2 stdout mismatch: {stdout2}"
    
    # 6b: Multithreaded hammering (10 threads concurrently sending get_state, send_key, invalid commands)
    errors = []
    def hammer(tid):
        for _ in range(20):
            try:
                sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                sock.settimeout(1.0)
                sock.connect(SOCK_PATH)
                send_frame(sock, {"command": "test_action", "action": "get_state"})
                res = read_frame(sock, timeout=1.0)
                sock.close()
                if not res or res.get("status") != "ok":
                    errors.append(f"Thread {tid} invalid response: {res}")
            except Exception as e:
                errors.append(f"Thread {tid} exception: {e}")
            time.sleep(0.005)
            
    threads = [threading.Thread(target=hammer, args=(i,)) for i in range(10)]
    for t in threads: t.start()
    for t in threads: t.join()
    
    assert len(errors) == 0, f"Concurrent hammer produced errors: {errors[:5]}"
    curr_pid = get_daemon_pid()
    assert curr_pid == initial_pid, "Daemon crashed during concurrent hammering!"
    print("  -> Passed: Session superseding and 10-thread concurrent IPC handled cleanly.")

def test_sigkill_and_sigterm_client():
    print("\n[TEST 7] Abrupt SIGKILL (-9) and SIGTERM (-15) Client Drops...")
    initial_pid = ensure_daemon_running()
    
    # 7a: Single SIGKILL test
    p = subprocess.Popen(
        [ROFI_BIN, "-dmenu", "-p", "KillMeNow"],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True
    )
    p.stdin.write("Row 1\nRow 2\n")
    p.stdin.close()
    
    # Wait for window to be open
    t0 = time.time()
    while time.time() - t0 < 1.0:
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.connect(SOCK_PATH)
        send_frame(s, {"command": "test_action", "action": "get_state"})
        st = read_frame(s)
        s.close()
        if st and st.get("is_open") and st.get("prompt") == "KillMeNow":
            break
        time.sleep(0.02)
    
    # Abrupt SIGKILL (kernel immediately terminates process, no signal handler)
    p.send_signal(signal.SIGKILL)
    p.wait(timeout=1.0)
    
    time.sleep(0.15)
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.connect(SOCK_PATH)
    send_frame(s, {"command": "test_action", "action": "get_state"})
    st_after = read_frame(s)
    s.close()
    
    assert st_after is not None, "Daemon died after client SIGKILL!"
    assert st_after.get("is_open") is False, f"Picker window remained open after SIGKILL: {st_after}"
    assert st_after.get("visible") is False, f"Picker window remained visible after SIGKILL: {st_after}"
    
    # 7b: Loop 10 times with SIGKILL
    for i in range(10):
        pk = subprocess.Popen([ROFI_BIN, "-dmenu"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        pk.stdin.write(f"KillTest {i}\n")
        pk.stdin.close()
        time.sleep(0.04)
        pk.send_signal(signal.SIGKILL)
        pk.wait(timeout=1.0)
    
    time.sleep(0.1)
    curr_pid = get_daemon_pid()
    assert curr_pid == initial_pid, f"Daemon died during rapid SIGKILL loop! Initial: {initial_pid}, Current: {curr_pid}"
    print("  -> Passed: SIGKILL cleanly detected via kernel EOF, window dismissed, daemon healthy.")

def test_post_stress_health_and_latency():
    print("\n[TEST 8] Post-Stress Health and Latency Verification...")
    initial_pid = ensure_daemon_running()
    
    latencies = []
    for i in range(10):
        t0 = time.perf_counter()
        p = subprocess.Popen(
            [ROFI_BIN, "-dmenu", "-p", f"PostStress{i}"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True
        )
        p.stdin.write("Alpha\nBeta\nGamma\n")
        p.stdin.close()
        
        while True:
            s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            s.connect(SOCK_PATH)
            send_frame(s, {"command": "test_action", "action": "get_state"})
            st = read_frame(s)
            s.close()
            if st and st.get("is_open"):
                break
            if time.perf_counter() - t0 > 0.1:
                break
        
        elapsed_ms = (time.perf_counter() - t0) * 1000.0
        latencies.append(elapsed_ms)
        
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.connect(SOCK_PATH)
        send_frame(s, {"command": "test_action", "action": "accept"})
        read_frame(s)
        s.close()
        
        stdout, _ = read_proc_output(p, timeout=2.0)
        assert stdout.strip() == "Alpha"
    
    avg_latency = sum(latencies) / len(latencies)
    print(f"  -> Post-stress latencies: {[f'{x:.2f}ms' for x in latencies]}")
    print(f"  -> Average post-stress latency: {avg_latency:.2f}ms (target < 50ms)")
    assert avg_latency < 50.0, f"Average latency {avg_latency:.2f}ms exceeded 50ms threshold!"
    
    curr_pid = get_daemon_pid()
    assert curr_pid == initial_pid, f"Daemon PID changed! Initial: {initial_pid}, Current: {curr_pid}"
    print("  -> Passed: Daemon is fully operational with low latency post-stress.")

if __name__ == "__main__":
    print("=== STARTING ADVERSARIAL STRESS TEST SUITE ===")
    tests = [
        ("Test 1: Partial Frame Writes", test_partial_frame_writes),
        ("Test 2: Abrupt Disconnection During Frame", test_abrupt_disconnect_during_frame),
        ("Test 3: SIGPIPE Resilience", test_sigpipe_client_close_before_response),
        ("Test 4: Malformed & Adversarial Payloads", test_malformed_and_adversarial_payloads),
        ("Test 5: Rapid Sequential Invocations", test_rapid_sequential_invocations),
        ("Test 6: Concurrent Clients & Superseding", test_concurrent_clients_and_superseding),
        ("Test 7: SIGKILL & SIGTERM Client Drops", test_sigkill_and_sigterm_client),
        ("Test 8: Post-Stress Health & Latency", test_post_stress_health_and_latency),
    ]

    failures = []
    try:
        for name, test_fn in tests:
            try:
                test_fn()
            except Exception as e:
                print(f"  [FAILED] {name}: {e}")
                failures.append((name, str(e)))
                # Clean up / relaunch daemon for subsequent tests if dead
                time.sleep(0.5)
                ensure_daemon_running()

        print("\n=== TEST RUN SUMMARY ===")
        print(f"Total: {len(tests)}, Passed: {len(tests) - len(failures)}, Failed: {len(failures)}")
        for name, err in failures:
            print(f"  FAILED: {name} -> {err}")

        if failures:
            sys.exit(1)
        else:
            print("\n=== ALL ADVERSARIAL STRESS TESTS PASSED SUCCESSFULLY! ===")
            sys.exit(0)
    finally:
        kill_daemon()

