"""Paths and daemon control shared by the e2e tests.

The tests run their own daemon on their own socket with a temporary state
directory, so they leave the installed app, its clipboard history and its pins
alone. Pickers still appear on the screen and take the keyboard focus.

DARWIN_SHIMS_PREFIX selects the build to test (default: build/, which
scripts/bundle.sh fills; result/ works too).
"""

import atexit
import os
import shutil
import signal
import socket
import subprocess
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PREFIX = Path(os.environ.get("DARWIN_SHIMS_PREFIX", ROOT / "build")).resolve()
APP_PATH = PREFIX / "Applications" / "DarwinShims.app"
APP_BINARY = APP_PATH / "Contents" / "MacOS" / "DarwinShims"
CLI = PREFIX / "bin" / "darwin-shims"
ROFI_BIN = PREFIX / "bin" / "rofi"
SOCK_PATH = f"/tmp/darwin-shims-test-{os.getuid()}.sock"

_directory = Path(tempfile.mkdtemp(prefix="darwin-shims-test-"))
STATE_DIR = _directory / "state"
LAUNCHER_CONFIG = _directory / "launcher.json"
MENUBAR_CONFIG = _directory / "menubar.json"
LAUNCHER_CONFIG.write_text('{"entries": []}')

# Inherited by the CLI, and by the app when a test or the CLI starts it
os.environ.update(
    DARWIN_SHIMS_APP=str(APP_PATH),
    DARWIN_SHIMS_SOCKET=SOCK_PATH,
    DARWIN_SHIMS_STATE_DIR=str(STATE_DIR),
    DARWIN_SHIMS_LAUNCHER_CONFIG=str(LAUNCHER_CONFIG),
    DARWIN_SHIMS_MENUBAR_CONFIG=str(MENUBAR_CONFIG),
)

_SOL_LOCAL = 0
_LOCAL_PEERPID = 2


def daemon_pid():
    """The process that answers on the test socket, or None."""
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
        try:
            s.connect(SOCK_PATH)
            return s.getsockopt(_SOL_LOCAL, _LOCAL_PEERPID)
        except OSError:
            return None


def start_daemon(timeout=5.0):
    """Starts the test daemon unless it runs already. Returns its pid."""
    pid = daemon_pid()
    if pid:
        return pid
    subprocess.Popen([str(APP_BINARY)], stdout=subprocess.DEVNULL, start_new_session=True)
    deadline = time.time() + timeout
    while time.time() < deadline:
        pid = daemon_pid()
        if pid:
            return pid
        time.sleep(0.02)
    raise RuntimeError(f"{APP_BINARY} does not answer on {SOCK_PATH}")


def kill_daemon():
    """Kills the test daemon, and only that one, without letting it clean up."""
    pid = daemon_pid()
    if pid:
        os.kill(pid, signal.SIGKILL)
        deadline = time.time() + 2.0
        while daemon_pid() == pid and time.time() < deadline:
            time.sleep(0.02)
    Path(SOCK_PATH).unlink(missing_ok=True)


def _cleanup():
    kill_daemon()
    shutil.rmtree(_directory, ignore_errors=True)


atexit.register(_cleanup)
