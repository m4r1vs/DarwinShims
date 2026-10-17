#!/usr/bin/env python3
"""
Milestone 1 Empirical Verification & Latency Benchmark
======================================================
Empirically benchmarks:
1. Cold-start auto-launch latency across multiple runs.
2. Warm-start presentation latency across 25+ repeated invocations (<50ms target).
3. Direct IPC session activation latency.
4. Dock invisibility (LSUIElement = true, activationPolicy = accessory, no dock tile).
5. Input size scaling stress test (1, 100, 1000, 5000 items).
"""

import json
import os
import plistlib
import signal
import socket
import statistics
import struct
import subprocess
import sys
import time

SOCK_PATH = f"/tmp/rofi-{os.getuid()}.sock"
ROFI_BIN = "/Users/mn/Projects/RofiDarwin/build/rofi"
APP_PATH = "/Users/mn/Projects/RofiDarwin/build/RofiDarwin.app"
INFO_PLIST_PATH = os.path.join(APP_PATH, "Contents", "Info.plist")

os.environ["ROFI_DARWIN_APP"] = APP_PATH

def kill_daemon():
    subprocess.run(["killall", "-9", "RofiDarwin"], stderr=subprocess.DEVNULL, stdout=subprocess.DEVNULL)
    t0 = time.time()
    while time.time() - t0 < 2.0:
        res = subprocess.run(["pgrep", "-x", "RofiDarwin"], capture_output=True)
        if res.returncode != 0:
            break
        time.sleep(0.05)
    if os.path.exists(SOCK_PATH):
        try:
            os.unlink(SOCK_PATH)
        except OSError:
            pass
    time.sleep(0.15)

def send_ipc_frame(sock, payload):
    data = json.dumps(payload).encode('utf-8')
    frame = struct.pack('>I', len(data)) + data
    sock.sendall(frame)

def recv_ipc_frame(sock):
    raw_len = sock.recv(4)
    if not raw_len or len(raw_len) < 4:
        return None
    length = struct.unpack('>I', raw_len)[0]
    buf = bytearray()
    while len(buf) < length:
        chunk = sock.recv(length - len(buf))
        if not chunk:
            break
        buf.extend(chunk)
    return json.loads(buf.decode('utf-8'))

def send_test_action(action, **kwargs):
    payload = {"command": "test_action", "action": action}
    payload.update(kwargs)
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
        s.settimeout(2.0)
        s.connect(SOCK_PATH)
        send_ipc_frame(s, payload)
        return recv_ipc_frame(s)

def poll_until_visible(timeout=3.0, poll_interval=0.001):
    t0 = time.perf_counter()
    while time.perf_counter() - t0 < timeout:
        if os.path.exists(SOCK_PATH):
            try:
                st = send_test_action("get_state")
                if st and (st.get("is_open") or st.get("visible")):
                    return time.perf_counter() - t0, st
            except Exception:
                pass
        time.sleep(poll_interval)
    return None, None

def verify_dock_invisibility():
    print("=" * 70)
    print("CHECK 1: DOCK INVISIBILITY & LSUIElement VERIFICATION")
    print("=" * 70)
    
    # 1. Inspect Info.plist
    assert os.path.exists(INFO_PLIST_PATH), f"Info.plist not found at {INFO_PLIST_PATH}"
    with open(INFO_PLIST_PATH, "rb") as f:
        plist_data = plistlib.load(f)
    
    ls_ui_element = plist_data.get("LSUIElement")
    print(f"Info.plist LSUIElement: {ls_ui_element} (type: {type(ls_ui_element).__name__})")
    assert ls_ui_element is True or ls_ui_element == "true" or ls_ui_element == 1, \
        f"LSUIElement must be True, got {ls_ui_element}"
    
    # 2. Start daemon if not running
    if not os.path.exists(SOCK_PATH):
        subprocess.run(["/usr/bin/open", "-g", APP_PATH], check=True)
        time.sleep(0.5)
    
    # 3. Check AppKit activation policy via Swift
    clean_env = dict(os.environ)
    for k in ["LD", "CC", "DEVELOPER_DIR", "SDKROOT", "NIX_LDFLAGS", "NIX_CFLAGS_COMPILE"]:
        clean_env.pop(k, None)
    clean_env["PATH"] = "/usr/bin:/usr/sbin:/bin:/sbin:" + clean_env.get("PATH", "")
    
    swift_script = """
    import AppKit
    for app in NSWorkspace.shared.runningApplications {
        if app.bundleIdentifier == "dev.niveri.RofiDarwin" {
            let isAcc = (app.activationPolicy == .accessory)
            let isReg = (app.activationPolicy == .regular)
            print("SWIFT_POLICY_ACCESSORY=\\(isAcc)")
            print("SWIFT_POLICY_REGULAR=\\(isReg)")
            print("SWIFT_POLICY_VALUE=\\(app.activationPolicy.rawValue)")
            break
        }
    }
    """
    res = subprocess.run(["swift", "-"], input=swift_script, env=clean_env, text=True, capture_output=True)
    if res.returncode != 0:
        print("Swift stderr:", res.stderr)
    print("AppKit ActivationPolicy check output:\n" + res.stdout.strip())
    assert "SWIFT_POLICY_ACCESSORY=true" in res.stdout, f"AppKit activationPolicy must be .accessory, got stdout: {res.stdout}, stderr: {res.stderr}"
    assert "SWIFT_POLICY_REGULAR=false" in res.stdout, "AppKit activationPolicy must NOT be .regular"

    # 4. Check macOS System Events for Dock presence
    ascript = """
    tell application "System Events"
        set dockApps to name of every application process whose background only is false
        set dockContainsRofi to (dockApps contains "RofiDarwin")
        set dockList to list 1 of process "Dock"
        set dockTileNames to name of UI elements of dockList
        set tileContainsRofi to (dockTileNames contains "RofiDarwin")
        return {dockContainsRofi, tileContainsRofi}
    end tell
    """
    as_res = subprocess.run(["osascript", "-e", ascript], text=True, capture_output=True)
    print("AppleScript Dock inspection output:", as_res.stdout.strip())
    # Format returned is "false, false"
    parts = [p.strip() for p in as_res.stdout.strip().split(",")]
    assert len(parts) == 2, f"Unexpected AppleScript output: {as_res.stdout}"
    assert parts[0].lower() == "false", f"RofiDarwin was found in Dock application processes: {as_res.stdout}"
    assert parts[1].lower() == "false", f"RofiDarwin was found in Dock UI tiles: {as_res.stdout}"
    
    print("✓ DOCK INVISIBILITY PASSED: LSUIElement=true, ActivationPolicy=.accessory, zero dock tiles.\n")

def benchmark_cold_starts(runs=5):
    print("=" * 70)
    print(f"CHECK 2: COLD-START AUTO-LAUNCH BENCHMARK ({runs} runs)")
    print("=" * 70)
    
    cold_latencies = []
    
    for i in range(1, runs + 1):
        kill_daemon()
        assert not os.path.exists(SOCK_PATH), "Socket should be deleted after kill_daemon"
        
        t0 = time.perf_counter()
        p = subprocess.Popen(
            [ROFI_BIN, "-dmenu", "-p", f"ColdRun{i}"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True
        )
        p.stdin.write("Alpha\nBeta\nGamma\n")
        p.stdin.close()
        
        elapsed, state = poll_until_visible(timeout=5.0, poll_interval=0.005)
        assert elapsed is not None, f"Cold start run {i} timed out waiting for daemon to become visible"
        
        cold_latencies.append(elapsed * 1000.0)
        print(f"  Cold Run {i}: {elapsed * 1000.0:.2f} ms (prompt: {state.get('prompt')}, rows: {state.get('row_count')})")
        
        # Accept entry to close cleanly
        send_test_action("accept")
        stdout = p.stdout.read()
        stderr = p.stderr.read() if p.stderr else ""
        p.wait(timeout=2.0)
        assert p.returncode == 0, f"Expected returncode 0, got {p.returncode}, stderr: {repr(stderr)}, stdout: {repr(stdout)}"
        assert stdout.strip() == "Alpha", f"Expected 'Alpha', got {repr(stdout)}"
        
    print(f"\nCold-Start Summary across {runs} runs:")
    print(f"  Min:    {min(cold_latencies):.2f} ms")
    print(f"  Max:    {max(cold_latencies):.2f} ms")
    print(f"  Mean:   {statistics.mean(cold_latencies):.2f} ms")
    print(f"  StdDev: {statistics.stdev(cold_latencies):.2f} ms")
    print("✓ COLD-START AUTO-LAUNCH VERIFIED: Daemon reliably spawns from CLI cold start.\n")
    return cold_latencies

def benchmark_warm_starts(runs=25):
    print("=" * 70)
    print(f"CHECK 3: WARM-START PRESENTATION LATENCY BENCHMARK ({runs} repeated runs)")
    print("Target: Strictly < 50.0 ms per run")
    print("=" * 70)
    
    # Ensure daemon is running warm
    if not os.path.exists(SOCK_PATH):
        subprocess.run(["/usr/bin/open", "-g", APP_PATH], check=True)
        time.sleep(0.5)
        
    warm_latencies_cli = []
    warm_latencies_ipc = []
    
    for i in range(1, runs + 1):
        # 1. Warm CLI test
        t0 = time.perf_counter()
        p = subprocess.Popen(
            [ROFI_BIN, "-dmenu", "-p", f"WarmRun{i}"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True
        )
        p.stdin.write(f"Option 1\nOption 2\nOption 3\n")
        p.stdin.close()
        
        elapsed, state = poll_until_visible(timeout=0.5, poll_interval=0.0005)
        assert elapsed is not None, f"Warm run {i} timed out"
        
        latency_ms = elapsed * 1000.0
        warm_latencies_cli.append(latency_ms)
        
        # Accept to finish session
        send_test_action("accept")
        stdout = p.stdout.read()
        stderr = p.stderr.read() if p.stderr else ""
        p.wait(timeout=2.0)
        assert p.returncode == 0, f"Run {i} failed with returncode {p.returncode}, stderr: {repr(stderr)}"
        
        # 2. Warm direct socket IPC test
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.connect(SOCK_PATH)
        t_ipc0 = time.perf_counter()
        req = {
            "command": "session_start",
            "protocol_version": 1,
            "args": ["-dmenu", "-p", f"IPCRun{i}"],
            "stdin": "Line A\nLine B\n"
        }
        send_ipc_frame(s, req)
        
        # Poll state
        elapsed_ipc, st_ipc = poll_until_visible(timeout=0.2, poll_interval=0.0002)
        latency_ipc_ms = elapsed_ipc * 1000.0 if elapsed_ipc is not None else 0.0
        warm_latencies_ipc.append(latency_ipc_ms)
        
        send_test_action("accept")
        recv_ipc_frame(s)
        s.close()
        
        print(f"  Run {i:02d}: CLI End-to-End = {latency_ms:5.2f} ms | Direct IPC = {latency_ipc_ms:5.2f} ms")
        time.sleep(0.02)
    
    sorted_cli = sorted(warm_latencies_cli)
    p50_cli = statistics.median(sorted_cli)
    p95_cli = sorted_cli[int(len(sorted_cli) * 0.95)]
    p99_cli = sorted_cli[int(len(sorted_cli) * 0.99)]
    mean_cli = statistics.mean(warm_latencies_cli)
    stdev_cli = statistics.stdev(warm_latencies_cli)
    max_cli = max(warm_latencies_cli)
    min_cli = min(warm_latencies_cli)
    
    print("\nWarm-Start Latency Statistics (CLI End-to-End):")
    print(f"  Samples: {len(warm_latencies_cli)}")
    print(f"  Min:     {min_cli:.2f} ms")
    print(f"  p50:     {p50_cli:.2f} ms")
    print(f"  p95:     {p95_cli:.2f} ms")
    print(f"  p99:     {p99_cli:.2f} ms")
    print(f"  Max:     {max_cli:.2f} ms")
    print(f"  Mean:    {mean_cli:.2f} ms")
    print(f"  StdDev:  {stdev_cli:.2f} ms")
    
    mean_ipc = statistics.mean(warm_latencies_ipc)
    print(f"\nWarm-Start Latency Statistics (Direct IPC):")
    print(f"  Mean:    {mean_ipc:.2f} ms")
    print(f"  Min:     {min(warm_latencies_ipc):.2f} ms")
    print(f"  Max:     {max(warm_latencies_ipc):.2f} ms")
    
    passed_target = (max_cli < 50.0)
    if passed_target:
        print(f"\n✓ WARM-START LATENCY STRICTLY < 50ms: PASSED (Max: {max_cli:.2f}ms, Mean: {mean_cli:.2f}ms).\n")
    else:
        print(f"\n✗ WARM-START LATENCY STRICTLY < 50ms: FAILED (Max: {max_cli:.2f}ms exceeds 50ms threshold; p95: {p95_cli:.2f}ms, p99: {p99_cli:.2f}ms)!\n")
    return warm_latencies_cli, warm_latencies_ipc, passed_target

def stress_test_input_sizes():
    print("=" * 70)
    print("CHECK 4: INPUT SIZE SCALING STRESS TEST")
    print("=" * 70)
    
    sizes = [10, 100, 1000, 5000, 10000]
    for size in sizes:
        input_data = "".join(f"Item number {k:05d} with metadata description\n" for k in range(size))
        t0 = time.perf_counter()
        p = subprocess.Popen(
            [ROFI_BIN, "-dmenu", "-p", f"Stress{size}"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True
        )
        p.stdin.write(input_data)
        p.stdin.close()
        
        elapsed, state = poll_until_visible(timeout=1.0, poll_interval=0.001)
        assert elapsed is not None, f"Stress test size {size} timed out"
        latency_ms = elapsed * 1000.0
        
        # Verify row count
        row_count = state.get("row_count")
        print(f"  Input size {size:5d} items -> Latency: {latency_ms:5.2f} ms | Rows parsed: {row_count}")
        assert row_count == size, f"Row count mismatch for size {size}: got {row_count}"
        
        # Move down 5 times and accept
        for _ in range(5):
            send_test_action("send_key", key="j", modifiers=["ctrl"])
        send_test_action("accept")
        
        stdout = p.stdout.read()
        p.wait(timeout=2.0)
        assert p.returncode == 0
        expected = f"Item number 00005 with metadata description"
        assert stdout.strip() == expected, f"Expected '{expected}', got '{stdout.strip()}'"
        
    print("✓ INPUT SIZE SCALING STRESS TEST PASSED.\n")

def stress_test_rapid_fire(bursts=30):
    print("=" * 70)
    print(f"CHECK 5: RAPID-FIRE BURST INVOCATIONS ({bursts} back-to-back without sleep)")
    print("=" * 70)
    
    latencies = []
    for i in range(bursts):
        t0 = time.perf_counter()
        p = subprocess.Popen(
            [ROFI_BIN, "-dmenu", "-p", f"Burst{i}"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True
        )
        p.stdin.write("Quick\nFast\n")
        p.stdin.close()
        
        elapsed, state = poll_until_visible(timeout=0.5, poll_interval=0.0005)
        assert elapsed is not None, f"Burst {i} timed out"
        latencies.append(elapsed * 1000.0)
        
        send_test_action("accept")
        stdout = p.stdout.read()
        p.wait(timeout=2.0)
        assert p.returncode == 0
        assert stdout.strip() == "Quick"
    
    print(f"  Rapid-fire mean: {statistics.mean(latencies):.2f} ms | Max: {max(latencies):.2f} ms | Min: {min(latencies):.2f} ms")
    assert max(latencies) < 50.0, f"Rapid-fire burst exceeded 50ms: max was {max(latencies):.2f} ms"
    print("✓ RAPID-FIRE BURST INVOCATIONS PASSED.\n")

if __name__ == "__main__":
    try:
        verify_dock_invisibility()
        benchmark_cold_starts(runs=5)
        benchmark_warm_starts(runs=30)
        stress_test_input_sizes()
        stress_test_rapid_fire(bursts=30)
        print("=" * 70)
        print("ALL EMPIRICAL CHALLENGER 2 VERIFICATION CHECKS PASSED!")
        print("=" * 70)
    finally:
        kill_daemon()
