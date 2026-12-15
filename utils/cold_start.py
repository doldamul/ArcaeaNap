"""Cold-start testing from the command line, and the OS file-cache purge it uses.

    python main.py --cold             drop the OS file cache, relaunch the app as a fresh
                                      process and print its startup timeline
    python main.py --startup-report   print the startup timeline of this (warm) launch

Dropping the cache needs a one-time admin setup (done by the user):

- Windows: a scheduled task ``ArcaeaNapPurgeStandby`` running
  ``C:\\ProgramData\\ArcaeaNapPerf\\purge-standby.ps1`` with highest privileges. The script
  empties the standby list and writes its result to ``last.txt``.
- macOS: a sudoers entry allowing ``sudo -n /usr/sbin/purge`` without a password.

``tools/perf/cold.py`` (``tools.perf.run --cold``) uses the same purge.
Only the standard library is imported here: main.py runs this before anything else.
"""
from __future__ import annotations

import os
import subprocess
import sys
import time
from pathlib import Path

COLD_FLAG = "--cold"
REPORT_FLAG = "--startup-report"
REPORT_ENV = "ARCAEANAP_STARTUP_REPORT"
LAUNCH_ENV = "ARCAEANAP_PERF_LAUNCH_NS"

WIN_TASK = "ArcaeaNapPurgeStandby"
WIN_LOG = Path(r"C:\ProgramData\ArcaeaNapPerf\last.txt")
SETTLE_S = 2.0  # let the purge finish and background I/O calm down before launching

SETUP_HINT = {
    "win32": f"register the scheduled task '{WIN_TASK}' (see utils/cold_start.py)",
    "darwin": "allow 'sudo -n /usr/sbin/purge' in sudoers (see utils/cold_start.py)",
}


class ColdError(RuntimeError):
    pass


def _purge_windows(timeout: float = 30.0) -> str:
    before = WIN_LOG.stat().st_mtime_ns if WIN_LOG.exists() else 0
    try:
        r = subprocess.run(["schtasks", "/run", "/tn", WIN_TASK], capture_output=True, text=True, timeout=30)
    except (OSError, subprocess.TimeoutExpired) as exc:
        raise ColdError(f"schtasks failed: {exc}") from exc
    if r.returncode != 0:
        raise ColdError(f"schtasks /run failed: {r.stdout.strip()} {r.stderr.strip()}")
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if WIN_LOG.exists() and WIN_LOG.stat().st_mtime_ns != before:
            time.sleep(0.2)  # the script may still be writing
            line = WIN_LOG.read_text(encoding="utf-8-sig").strip()
            if "purge=0x00000000" not in line:
                raise ColdError(f"standby purge failed: {line}")
            return line
        time.sleep(0.2)
    raise ColdError(f"{WIN_TASK} did not report within {timeout:.0f}s")


def _purge_macos() -> str:
    try:
        r = subprocess.run(["sudo", "-n", "/usr/sbin/purge"], capture_output=True, text=True, timeout=120)
    except (OSError, subprocess.TimeoutExpired) as exc:
        raise ColdError(f"purge failed: {exc}") from exc
    if r.returncode != 0:
        raise ColdError(f"sudo -n purge failed ({r.returncode}): {r.stderr.strip()}")
    return "purge ok"


def drop_caches() -> str:
    """Empty the OS file cache. Raises ColdError when it did not happen."""
    if sys.platform == "win32":
        result = _purge_windows()
    elif sys.platform == "darwin":
        result = _purge_macos()
    else:
        raise ColdError(f"cold start is not supported on {sys.platform}")
    time.sleep(SETTLE_S)
    return result


# --- command line --------------------------------------------------------------

def strip_flags(argv: list[str]) -> tuple[list[str], bool, bool]:
    """(argv without our flags, cold requested, report requested)."""
    rest = [a for a in argv if a not in (COLD_FLAG, REPORT_FLAG)]
    return rest, COLD_FLAG in argv, REPORT_FLAG in argv


def relaunch_command(argv: list[str]) -> list[str]:
    """The command that starts this app again with ``argv`` (our flags already removed)."""
    if getattr(sys, "frozen", False):
        return [sys.executable, *argv[1:]]
    return [sys.executable, os.path.abspath(argv[0]), *argv[1:]]


def run_cold(argv: list[str]) -> int:
    """Drop the cache, start the app as a new process with the startup report on, wait for it."""
    print("[cold] dropping the OS file cache...", flush=True)
    try:
        print(f"[cold] {drop_caches()}", flush=True)
    except ColdError as exc:
        hint = SETUP_HINT.get(sys.platform, "")
        print(f"[cold] {exc}" + (f"\n[cold] setup: {hint}" if hint else ""), file=sys.stderr, flush=True)
        return 1
    env = dict(os.environ)
    env[REPORT_ENV] = "1"
    env[LAUNCH_ENV] = str(time.time_ns())
    return subprocess.call(relaunch_command(argv), env=env)
