"""Intel PresentMon 2.x wrapper (Windows): what DWM actually put on screen.

The executable is not in the repo. Default location (outside Dropbox):
``C:\\Users\\<user>\\src\\tools\\PresentMon\\PresentMon-2.6.0-x64.exe``; override with
``ARCAEANAP_PRESENTMON``. Recording needs the ``Performance Log Users`` group or
elevation; targeting a process started by the same user works without elevation.

Times use ``--qpc_time_ms`` so they share the clock with ``time.perf_counter``.
"""
from __future__ import annotations

import csv
import time
import os
from pathlib import Path
import subprocess

DEFAULT_EXE = Path.home() / "src" / "tools" / "PresentMon" / "PresentMon-2.6.0-x64.exe"


def executable() -> Path | None:
    p = Path(os.environ.get("ARCAEANAP_PRESENTMON") or DEFAULT_EXE)
    return p if p.is_file() else None


def start(pid: int, csv_path: Path, session: str = "ArcaeaNapPerf") -> subprocess.Popen | None:
    exe = executable()
    if exe is None:
        return None
    return subprocess.Popen(
        [
            str(exe),
            "--process_id", str(pid),
            "--output_file", str(csv_path),
            "--qpc_time_ms",
            "--no_console_stats",
            "--terminate_on_proc_exit",
            "--stop_existing_session",
            "--session_name", session,
        ],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
    )


def _first(row: dict, *names):
    for n in names:
        v = row.get(n)
        if v not in (None, "", "NA"):
            try:
                return float(v)
            except ValueError:
                return None
    return None


def read_frames(csv_path: Path) -> list[dict]:
    """Rows as ``{"cpu_start_ms", "displayed_ms" or None}`` in absolute QPC ms.

    ``displayed_ms`` = CPU start + time until displayed; None for dropped frames.
    """
    path = Path(csv_path)
    if not path.is_file():
        return []
    frames = []
    # PresentMon can still hold the file for a moment after it was asked to stop.
    for attempt in range(50):
        try:
            fh = path.open(newline="", encoding="utf-8", errors="replace")
            break
        except PermissionError:
            if attempt == 49:
                raise
            time.sleep(0.1)
    with fh:
        for row in csv.DictReader(fh):
            # 2.6 with --qpc_time_ms writes CPUStartQPCTimeInMs (+ v1-style Ms* columns).
            start = _first(row, "CPUStartQPCTimeInMs", "CPUStartTime")
            if start is None:
                continue
            until = _first(row, "MsUntilDisplayed", "DisplayLatency")
            frames.append({"cpu_start_ms": start, "displayed_ms": None if until is None else start + until})
    return frames


def to_segment_frames(frames: list[dict], start_abs_ms: float, end_abs_ms: float, anchor_abs_ms: float) -> list[dict]:
    """Displayed frames inside [start, end] as app-relative ``swap_ms`` entries."""
    out = []
    for f in frames:
        t = f["displayed_ms"]
        if t is not None and start_abs_ms <= t <= end_abs_ms:
            rel = t - anchor_abs_ms
            out.append({"sync_ms": rel, "swap_ms": rel})
    out.sort(key=lambda f: f["swap_ms"])
    return out
