"""Opt-in performance instrumentation (rendering/perf roadmap, task 0).

Enabled only when ``ARCAEANAP_PERF=1``. When disabled every public function is a
no-op guarded by the module constant ``ENABLED``; ``traced`` returns the original
function and ``qml_bridge`` returns ``None`` so QML call sites read
``if (perfTrace) perfTrace.mark("...")``. Nothing perf-only is imported.

All timestamps are ``time.perf_counter_ns`` based and reported in milliseconds
relative to the moment this module was imported (the anchor, ``0.0``).

Environment variables:
- ``ARCAEANAP_PERF=1``            turn instrumentation on
- ``ARCAEANAP_PERF_OUT``          output directory for JSON (default ``./perf-out``)
- ``ARCAEANAP_PERF_LAUNCH_NS``    wall-clock ``time.time_ns()`` when the driver launched the app
- ``ARCAEANAP_PERF_COMMIT``       commit id override (frozen builds have no git)
- ``ARCAEANAP_PERF_TAG``          default tag for the output file
"""
from __future__ import annotations

from contextlib import contextmanager, nullcontext
import functools
import json
import os
import platform
import sys
import threading
import time

SCHEMA_VERSION = 1
ENABLED = os.environ.get("ARCAEANAP_PERF") == "1"
# `main.py --startup-report` / `--cold` (utils/cold_start.py): record marks only and print the
# startup timeline once home_complete arrives. Spans, frames and dumps stay off.
STARTUP_REPORT = os.environ.get("ARCAEANAP_STARTUP_REPORT") == "1" or "--startup-report" in sys.argv
_MARKS_ON = ENABLED or STARTUP_REPORT

_ANCHOR_NS = time.perf_counter_ns()
_ANCHOR_WALL_NS = time.time_ns()
_NULL_CONTEXT = nullcontext()


def _now_ms() -> float:
    return (time.perf_counter_ns() - _ANCHOR_NS) / 1e6


def now_ms() -> float:
    """Milliseconds since the anchor (valid even when disabled)."""
    return _now_ms()


def _wall_to_ms(wall_ns: int) -> float:
    return (wall_ns - _ANCHOR_WALL_NS) / 1e6


class _Store:
    def __init__(self) -> None:
        self.marks: list[dict] = []
        self.spans: list[dict] = []
        self.segments: list[dict] = []
        self.meta: dict = {}
        self.lock = threading.Lock()


_store = _Store()


def mark(name: str, **data) -> None:
    if not _MARKS_ON:
        return
    entry = {"name": name, "t_ms": _now_ms(), "data": data}
    with _store.lock:
        _store.marks.append(entry)
    if STARTUP_REPORT and name == "home_complete":
        print(startup_report(), flush=True)


_REPORT_STEPS = [
    ("imports_done", "Python imports"),
    ("qt_app_created", "QGuiApplication"),
    ("fonts_registered", "embedded fonts"),
    ("app_modules_imported", "app modules"),
    ("fonts_ready", "icons"),
    ("handlers_ready", "handlers"),
    ("main_qml_completed", "QML objects"),
    ("engine_loaded", "window"),
    ("home_complete", "home filled"),
]


def startup_report() -> str:
    """The startup timeline recorded so far, as terminal text."""
    with _store.lock:
        first = {}
        for m in _store.marks:
            first.setdefault(m["name"], m["t_ms"])
    launch_ns = os.environ.get("ARCAEANAP_PERF_LAUNCH_NS")
    offset = 0.0
    origin = "since main.py started"
    if launch_ns and launch_ns.isdigit():
        offset = (_ANCHOR_WALL_NS - int(launch_ns)) / 1e6
        origin = "since launch"
        if not 0 <= offset < 60_000:
            offset, origin = 0.0, "since main.py started"
    lines = [f"[startup] timeline ({origin}, ms)"]
    prev = 0.0
    for name, label in _REPORT_STEPS:
        if name not in first:
            continue
        t = first[name] + offset
        lines.append(f"[startup]   {label:<18} {t:8.0f}  (+{t - prev:.0f})")
        prev = t
    background = (
        ("dwrite_prewarm_done", "DirectWrite prewarm"),
        ("qt_font_db_populated", "Qt font population"),
        ("gpu_prewarm_done", "GPU driver prewarm"),
    )
    for name, label in background:
        if name in first:
            lines.append(f"[startup]   (background: {label} done at {first[name] + offset:.0f})")
    return "\n".join(lines)


@contextmanager
def _span(name: str, data: dict):
    start = _now_ms()
    try:
        yield
    finally:
        end = _now_ms()
        with _store.lock:
            _store.spans.append({"name": name, "start_ms": start, "end_ms": end, "data": data})


def span(name: str, **data):
    if not ENABLED:
        return _NULL_CONTEXT
    return _span(name, data)


def traced(name: str):
    """Decorator recording each call as a span. Identity when disabled."""

    def decorate(fn):
        if not ENABLED:
            return fn

        @functools.wraps(fn)
        def wrapper(*args, **kwargs):
            with _span(name, {}):
                return fn(*args, **kwargs)

        return wrapper

    return decorate


def instrument_methods(obj, prefix: str, names) -> None:
    """Wrap bound methods of ``obj`` as spans (``<prefix>.<name>``). No-op when disabled.

    Lets hot paths (compute vs. model reset) be split without editing their code.
    """
    if not ENABLED or obj is None:
        return
    for name in names:
        method = getattr(obj, name, None)
        if callable(method):
            setattr(obj, name, traced(f"{prefix}.{name}")(method))


def set_meta(key: str, value) -> None:
    if not ENABLED:
        return
    _store.meta[key] = value


# --- process timing ---------------------------------------------------------

def process_created_ms() -> float | None:
    """Process creation time relative to the anchor (negative), or None."""
    try:
        if sys.platform == "win32":
            import ctypes
            from ctypes import wintypes

            kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
            kernel32.GetCurrentProcess.restype = wintypes.HANDLE
            kernel32.GetProcessTimes.argtypes = [wintypes.HANDLE] + [ctypes.POINTER(wintypes.FILETIME)] * 4
            kernel32.GetProcessTimes.restype = wintypes.BOOL
            creation, exit_, kernel, user = (wintypes.FILETIME() for _ in range(4))
            handle = kernel32.GetCurrentProcess()
            ok = kernel32.GetProcessTimes(
                handle,
                ctypes.byref(creation),
                ctypes.byref(exit_),
                ctypes.byref(kernel),
                ctypes.byref(user),
            )
            if not ok:
                return None
            ft = (creation.dwHighDateTime << 32) | creation.dwLowDateTime
            unix_ns = (ft - 116444736000000000) * 100
            return _wall_to_ms(unix_ns)
        if sys.platform == "darwin":
            import ctypes
            import ctypes.util

            libc = ctypes.CDLL(ctypes.util.find_library("c"), use_errno=True)
            mib = (ctypes.c_int * 4)(1, 14, 1, os.getpid())  # CTL_KERN, KERN_PROC, KERN_PROC_PID
            buf = ctypes.create_string_buffer(1024)
            size = ctypes.c_size_t(len(buf))
            if libc.sysctl(mib, 4, buf, ctypes.byref(size), None, 0) != 0:
                return None
            # kinfo_proc.kp_proc.p_un.__p_starttime is the first field: timeval{int64 sec; int32 usec}
            sec = int.from_bytes(buf.raw[0:8], "little", signed=True)
            usec = int.from_bytes(buf.raw[8:12], "little", signed=True)
            return _wall_to_ms(sec * 1_000_000_000 + usec * 1_000)
    except Exception:
        return None
    return None


def launch_ms() -> float | None:
    raw = os.environ.get("ARCAEANAP_PERF_LAUNCH_NS")
    if not raw:
        return None
    try:
        return _wall_to_ms(int(raw))
    except ValueError:
        return None


# --- frames ------------------------------------------------------------------

class FrameRecorder:
    """Records (sync start, swap) per frame for labelled segments.

    Signals arrive on the render thread; callbacks only append under the GIL.
    Frames outside an active segment are dropped.
    """

    def __init__(self) -> None:
        self._active: list | None = None
        self._label = ""
        self._seg_start = 0.0
        self._seg_data: dict = {}
        self._pending_sync: float | None = None
        self._pending_anim: float | None = None
        self._windows: list = []

    def attach(self, window) -> None:
        if not ENABLED or window is None or any(w is window for w in self._windows):
            return
        from PyQt6 import sip
        from PyQt6.QtCore import Qt
        from PyQt6.QtQuick import QQuickWindow

        # engine.rootObjects() hands out the QML window typed as QWindow.
        if not isinstance(window, QQuickWindow):
            window = sip.cast(window, QQuickWindow)
        direct = Qt.ConnectionType.DirectConnection
        window.beforeSynchronizing.connect(self._on_sync, direct)
        # GUI thread, after animations advanced and before polish: splits GUI time into
        # events/JS (before) and polish/layout (after).
        window.afterAnimating.connect(self._on_anim, direct)
        window.frameSwapped.connect(self._on_swap, direct)
        self._windows.append(window)

    def _on_anim(self) -> None:
        if self._active is not None:
            self._pending_anim = _now_ms()

    def _on_sync(self) -> None:
        if self._active is not None:
            self._pending_sync = _now_ms()

    def _on_swap(self) -> None:
        frames = self._active
        if frames is None:
            return
        swap = _now_ms()
        sync = self._pending_sync if self._pending_sync is not None else swap
        self._pending_sync = None
        frame = {"sync_ms": sync, "swap_ms": swap}
        if self._pending_anim is not None:
            frame["anim_ms"] = self._pending_anim
            self._pending_anim = None
        frames.append(frame)

    def start(self, label: str, **data) -> None:
        """Begin a segment. Label convention: ``<kind>/<name>`` (kind: resize, move,
        cross_monitor, transition, scroll); ``data`` carries per-segment facts such as
        ``refresh_hz`` or transition phase times."""
        if not ENABLED:
            return
        self._seg_data = data
        self._label = label
        self._seg_start = _now_ms()
        self._pending_sync = None
        self._pending_anim = None
        self._active = []

    def stop(self) -> dict | None:
        if not ENABLED or self._active is None:
            return None
        frames, self._active = self._active, None
        seg = {
            "label": self._label,
            "start_ms": self._seg_start,
            "end_ms": _now_ms(),
            "data": dict(self._seg_data),
            "frames": frames,
        }
        with _store.lock:
            _store.segments.append(seg)
        return seg

    @property
    def recording(self) -> bool:
        return self._active is not None


frames = FrameRecorder()


# --- QML bridge --------------------------------------------------------------

_bridge = None


def qml_bridge():
    """QObject exposed to QML as ``perfTrace`` when marks are recorded, else None."""
    global _bridge
    if not _MARKS_ON:
        return None
    if _bridge is None:
        from PyQt6.QtCore import QObject, pyqtSlot

        class PerfTraceBridge(QObject):
            @pyqtSlot(str)
            def mark(self, name: str) -> None:
                mark(name)
                scenarios = sys.modules.get("utils.perf_scenarios")
                if scenarios is not None:
                    scenarios.notify_mark(name)

            @pyqtSlot(str, "QVariant")
            def markWith(self, name: str, data) -> None:
                mark(name, **(data if isinstance(data, dict) else {"value": data}))

        _bridge = PerfTraceBridge()
    return _bridge


# --- environment and output ----------------------------------------------------

def _git_commit() -> str | None:
    override = os.environ.get("ARCAEANAP_PERF_COMMIT")
    if override:
        return override
    if getattr(sys, "frozen", False):
        return None
    try:
        import subprocess

        root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        head = subprocess.run(
            ["git", "rev-parse", "HEAD"], cwd=root, capture_output=True, text=True, timeout=5
        ).stdout.strip()
        dirty = subprocess.run(
            ["git", "status", "--porcelain", "--untracked-files=no"],
            cwd=root, capture_output=True, text=True, timeout=10,
        ).stdout.strip()
        return f"{head}{'-dirty' if dirty else ''}" if head else None
    except Exception:
        return None


def _qt_meta() -> dict:
    info: dict = {}
    try:
        from PyQt6.QtCore import QT_VERSION_STR, PYQT_VERSION_STR

        info["qt"] = QT_VERSION_STR
        info["pyqt"] = PYQT_VERSION_STR
    except Exception:
        info["qt"] = info["pyqt"] = None
        return info
    try:
        from PyQt6.QtGui import QGuiApplication, QSurfaceFormat

        info["msaa_samples"] = QSurfaceFormat.defaultFormat().samples()
        app = QGuiApplication.instance()
        if app is not None:
            info["screens"] = [
                {
                    "name": s.name(),
                    "logical": [s.size().width(), s.size().height()],
                    "dpr": s.devicePixelRatio(),
                    "refresh_hz": s.refreshRate(),
                    "primary": s == app.primaryScreen(),
                }
                for s in app.screens()
            ]
        windows = []
        for w in frames._windows:
            try:
                api = w.rendererInterface().graphicsApi()
                windows.append(
                    {
                        "screen": w.screen().name() if w.screen() else None,
                        "size": [w.width(), w.height()],
                        "dpr": w.devicePixelRatio(),
                        "graphics_api": getattr(api, "name", str(api)),
                    }
                )
            except Exception as exc:  # keep the reason visible in the output
                windows.append({"error": repr(exc)})
        info["windows"] = windows
    except Exception:
        pass
    return info


def dump(path: str | None = None, tag: str | None = None) -> str | None:
    """Write everything recorded so far as JSON. Returns the file path."""
    if not ENABLED:
        return None
    tag = tag or os.environ.get("ARCAEANAP_PERF_TAG") or "run"
    if path is None:
        out_dir = os.environ.get("ARCAEANAP_PERF_OUT") or os.path.join(os.getcwd(), "perf-out")
        os.makedirs(out_dir, exist_ok=True)
        stamp = time.strftime("%Y%m%d-%H%M%S")
        path = os.path.join(out_dir, f"{tag}-{stamp}-{os.getpid()}.json")
    meta = {
        "tag": tag,
        "os": platform.platform(),
        "python": platform.python_version(),
        "frozen": bool(getattr(sys, "frozen", False)),
        "pid": os.getpid(),
        # Absolute perf_counter at the anchor. perf_counter is system-wide (QPC on
        # Windows, mach_absolute_time on macOS), so drivers and PresentMon
        # (--qpc_time_ms) can be aligned: absolute_ms = anchor_perf_ns / 1e6 + t_ms.
        "anchor_perf_ns": _ANCHOR_NS,
        "anchor_wall_ns": _ANCHOR_WALL_NS,
        "process_created_ms": process_created_ms(),
        "launch_ms": launch_ms(),
        "commit": _git_commit(),
        **_qt_meta(),
    }
    with _store.lock:
        meta.update(_store.meta)
        payload = {
            "schema": SCHEMA_VERSION,
            "meta": meta,
            "marks": list(_store.marks),
            "spans": list(_store.spans),
            "segments": list(_store.segments),
        }
    with open(path, "w", encoding="utf-8") as fh:
        json.dump(payload, fh, ensure_ascii=False, indent=1)
    return path
