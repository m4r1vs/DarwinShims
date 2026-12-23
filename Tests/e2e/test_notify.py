#!/usr/bin/env python3
"""`darwin-shims notify` against the real Notification Center.

Shows a few banners for some seconds but takes no focus. Needs the notification
permission for Nix, which the first run asks for. Nobody can click for
the test, so the answer of a clicked button is covered by the unit tests only.
"""

import json
import signal
import socket
import struct
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor

import harness


def status():
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
        s.settimeout(5)
        s.connect(harness.SOCK_PATH)
        request = json.dumps({"service": "notify", "command": "status"}).encode()
        s.sendall(struct.pack(">I", len(request)) + request)
        stream = s.makefile("rb")
        return json.loads(stream.read(struct.unpack(">I", stream.read(4))[0]))


def delivered(number):
    return number in status()["delivered"]


def wait_until(condition, timeout=4.0):
    deadline = time.time() + timeout
    while time.time() < deadline:
        if condition():
            return True
        time.sleep(0.1)
    return False


def notify(*args):
    return [harness.CLI, "notify", *map(str, args)]


def run(*args):
    result = subprocess.run(notify(*args), capture_output=True, text=True, timeout=20)
    assert result.returncode == 0, result.stderr
    return result.stdout


def replaces_and_stays():
    first = int(run("-p", "-h", "string:synchronous:e2e", "-t", 1000, "Replaced", "one").strip())
    second = int(run("-p", "-h", "string:synchronous:e2e", "-t", 1000, "Replaced", "two").strip())
    assert first == second
    assert wait_until(lambda: status()["delivered"].count(first) == 1)
    time.sleep(2)
    assert delivered(first), "left Notification Center although it is not transient"
    # Clean up: a transient one with the same number takes it along
    run("-r", first, "-e", "-t", 100, "Cleaning up")
    assert wait_until(lambda: not delivered(first))


def transient_expires():
    number = int(run("-p", "-e", "-t", 2000, "Transient").strip())
    assert wait_until(lambda: delivered(number), 1.5)
    assert wait_until(lambda: not delivered(number))


def waits_until_expiry():
    started = time.time()
    assert run("-e", "-A", "a=One", "-A", "b=Two", "-t", 3000, "Buttons", "expire") == ""
    assert 2.9 < time.time() - started < 5


def replacement_answers_the_first():
    waiting = subprocess.Popen(notify("-r", 4711, "-t", 0, "-A", "a=One", "Waits"), stdout=subprocess.PIPE, text=True)
    assert wait_until(lambda: delivered(4711))
    started = time.time()
    run("-r", 4711, "-e", "-t", 500, "Replaces the waiting one")
    assert waiting.communicate(timeout=3)[0] == "" and waiting.returncode == 0
    assert time.time() - started < 3
    assert wait_until(lambda: not delivered(4711))


def killed_client_takes_it_along():
    for number, stop in ((4712, signal.SIGTERM), (4713, signal.SIGKILL)):
        waiting = subprocess.Popen(notify("-r", number, "-t", 0, "-A", "a=One", "Client is killed"))
        assert wait_until(lambda: delivered(number))
        waiting.send_signal(stop)
        waiting.wait(timeout=2)
        assert wait_until(lambda: not delivered(number)), f"still there after {stop.name}"


def the_last_of_many_wins():
    commands = [subprocess.Popen(notify("-r", 4714, "-e", "-t", 1500, f"Burst {n}")) for n in range(8)]
    assert all(command.wait(timeout=10) == 0 for command in commands)
    assert wait_until(lambda: delivered(4714), 1.2)
    assert wait_until(lambda: not delivered(4714))


def senders_replace_each_other():
    """Each icon has its own app, and only that app can remove what it showed."""
    show = ["-r", 4715, "-t", 1000]
    for icon in ("nix-mascot-turbo", "nix-mascot-sleepy", "nix-mascot-default", "nix-mascot-turbo"):
        run(*show, "-n", icon, "Senders", icon)
        assert wait_until(lambda: status()["delivered"].count(4715) == 1), f"not alone after {icon}"
    run(*show, "-e", "-n", "nix-mascot-sleepy", "Senders", "the last one")
    assert wait_until(lambda: not delivered(4715))


def killed_client_takes_the_senders_along():
    waiting = subprocess.Popen(notify("-r", 4716, "-t", 0, "-n", "nix-mascot-gaming", "-A", "a=One", "Client is killed"))
    assert wait_until(lambda: delivered(4716))
    waiting.kill()
    waiting.wait(timeout=2)
    assert wait_until(lambda: not delivered(4716))


def the_last_of_many_senders_wins():
    icons = ["nix-mascot-turbo", "nix-mascot-sleepy", "nix-mascot-gaming", "nix-mascot-default"] * 2
    commands = [subprocess.Popen(notify("-r", 4717, "-e", "-t", 1500, "-n", icon, f"Burst {n}"))
                for n, icon in enumerate(icons)]
    assert all(command.wait(timeout=10) == 0 for command in commands)
    assert wait_until(lambda: status()["delivered"].count(4717) == 1, 1.2)
    assert wait_until(lambda: not delivered(4717))


def main():
    harness.start_daemon()
    permission = status()["permission"]
    if permission != "granted":
        subprocess.run(notify("Permission"), capture_output=True)
        print(f"SKIPPED: permission is {permission}, allow notifications for Nix and run again")
        return 0
    tests = [replaces_and_stays, transient_expires, waits_until_expiry, replacement_answers_the_first,
             killed_client_takes_it_along, the_last_of_many_wins, senders_replace_each_other,
             killed_client_takes_the_senders_along, the_last_of_many_senders_wins]
    failed = 0
    with ThreadPoolExecutor(len(tests)) as pool:
        for test, future in [(test, pool.submit(test)) for test in tests]:
            error = future.exception()
            failed += error is not None
            print(f"{'FAIL' if error else 'ok  '} {test.__name__}{f': {error!r}' if error else ''}")
    if status()["waiting"] != 0:
        failed += 1
        print("FAIL a client is still waiting")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
