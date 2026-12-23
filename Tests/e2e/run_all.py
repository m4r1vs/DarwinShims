#!/usr/bin/env python3
"""Runs every e2e test against the build in build/, one file after the other.

Opens pickers and takes the keyboard focus for a few minutes. Don't type meanwhile.
"""

import subprocess
import sys
import time
from pathlib import Path

DIRECTORY = Path(__file__).resolve().parent
ARGUMENTS = {"test_rofi.py": ["--live"]}
TIMEOUT = 300


def main():
    names = sys.argv[1:] or sorted(p.name for p in DIRECTORY.glob("test_*.py")) + ["benchmark.py"]
    failed = []
    for name in names:
        started = time.time()
        try:
            result = subprocess.run(
                [sys.executable, str(DIRECTORY / name), *ARGUMENTS.get(name, [])],
                capture_output=True, text=True, cwd=DIRECTORY, timeout=TIMEOUT,
            )
        except subprocess.TimeoutExpired:
            print(f"FAIL {name} (no result after {TIMEOUT} s)", flush=True)
            failed.append(name)
            continue
        passed = result.returncode == 0
        print(f"{'ok  ' if passed else 'FAIL'} {name} ({time.time() - started:.0f} s)", flush=True)
        if not passed:
            failed.append(name)
            print(result.stdout[-6000:], result.stderr[-6000:], sep="\n", flush=True)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
