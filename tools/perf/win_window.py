"""Windows window manipulation for perf scenarios (driver side, not imported by the app).

Coordinates are physical pixels: the driver process is made per-monitor DPI aware.

Two input paths:
- ``SetWindowPos``: programmatic geometry changes, no mouse involved.
- ``SendInput`` drags: real mouse drags on the caption/border so Windows runs its
  modal move/size loop like a user drag. **These occupy the user's mouse**; callers
  must get explicit permission before each run (see Perf_Measurement_Tools).
"""
from __future__ import annotations

import ctypes
from ctypes import wintypes
import math
import time

user32 = ctypes.WinDLL("user32", use_last_error=True)
shcore = ctypes.WinDLL("shcore", use_last_error=True)

SWP_NOZORDER = 0x0004
SWP_NOACTIVATE = 0x0010
SWP_NOSIZE = 0x0001
SWP_NOMOVE = 0x0002
WM_CLOSE = 0x0010
WM_NCHITTEST = 0x0084
HTCAPTION = 2
HTBOTTOMRIGHT = 17
MONITORINFOF_PRIMARY = 1
SM_XVIRTUALSCREEN, SM_YVIRTUALSCREEN, SM_CXVIRTUALSCREEN, SM_CYVIRTUALSCREEN = 76, 77, 78, 79
INPUT_MOUSE = 0
MOUSEEVENTF_MOVE = 0x0001
MOUSEEVENTF_LEFTDOWN = 0x0002
MOUSEEVENTF_LEFTUP = 0x0004
MOUSEEVENTF_ABSOLUTE = 0x8000
MOUSEEVENTF_VIRTUALDESK = 0x4000

WNDENUMPROC = ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.HWND, wintypes.LPARAM)
MONITORENUMPROC = ctypes.WINFUNCTYPE(
    wintypes.BOOL, wintypes.HMONITOR, wintypes.HDC, ctypes.POINTER(wintypes.RECT), wintypes.LPARAM
)


class MONITORINFOEXW(ctypes.Structure):
    _fields_ = [
        ("cbSize", wintypes.DWORD),
        ("rcMonitor", wintypes.RECT),
        ("rcWork", wintypes.RECT),
        ("dwFlags", wintypes.DWORD),
        ("szDevice", wintypes.WCHAR * 32),
    ]


class MOUSEINPUT(ctypes.Structure):
    _fields_ = [
        ("dx", wintypes.LONG),
        ("dy", wintypes.LONG),
        ("mouseData", wintypes.DWORD),
        ("dwFlags", wintypes.DWORD),
        ("time", wintypes.DWORD),
        ("dwExtraInfo", ctypes.c_size_t),
    ]


class _INPUTUNION(ctypes.Union):
    _fields_ = [("mi", MOUSEINPUT), ("_pad", ctypes.c_byte * 32)]


class INPUT(ctypes.Structure):
    _fields_ = [("type", wintypes.DWORD), ("u", _INPUTUNION)]


user32.SetWindowPos.argtypes = [wintypes.HWND, wintypes.HWND, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_int, wintypes.UINT]
user32.GetWindowRect.argtypes = [wintypes.HWND, ctypes.POINTER(wintypes.RECT)]
user32.GetWindowThreadProcessId.argtypes = [wintypes.HWND, ctypes.POINTER(wintypes.DWORD)]
user32.IsWindowVisible.argtypes = [wintypes.HWND]
user32.SendMessageW.argtypes = [wintypes.HWND, wintypes.UINT, wintypes.WPARAM, wintypes.LPARAM]
user32.SendMessageW.restype = ctypes.c_ssize_t
user32.PostMessageW.argtypes = [wintypes.HWND, wintypes.UINT, wintypes.WPARAM, wintypes.LPARAM]
user32.GetMonitorInfoW.argtypes = [wintypes.HMONITOR, ctypes.POINTER(MONITORINFOEXW)]
user32.MonitorFromWindow.argtypes = [wintypes.HWND, wintypes.DWORD]
user32.MonitorFromWindow.restype = wintypes.HMONITOR
user32.SendInput.argtypes = [wintypes.UINT, ctypes.POINTER(INPUT), ctypes.c_int]
user32.GetCursorPos.argtypes = [ctypes.POINTER(wintypes.POINT)]
shcore.GetDpiForMonitor.argtypes = [wintypes.HMONITOR, ctypes.c_int, ctypes.POINTER(wintypes.UINT), ctypes.POINTER(wintypes.UINT)]


def set_dpi_aware() -> None:
    try:
        user32.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))  # PER_MONITOR_AWARE_V2
    except Exception:
        pass


# --- discovery ------------------------------------------------------------------

def find_main_window(pid: int, timeout_s: float = 30.0) -> int | None:
    """Largest visible top-level window owned by ``pid``."""
    deadline = time.monotonic() + timeout_s
    while time.monotonic() < deadline:
        found: list[tuple[int, int]] = []

        def cb(hwnd, _lparam):
            owner = wintypes.DWORD()
            user32.GetWindowThreadProcessId(hwnd, ctypes.byref(owner))
            if owner.value == pid and user32.IsWindowVisible(hwnd):
                l, t, r, b = get_rect(hwnd)
                found.append(((r - l) * (b - t), hwnd))
            return True

        user32.EnumWindows(WNDENUMPROC(cb), 0)
        if found:
            return max(found)[1]
        time.sleep(0.1)
    return None


def get_rect(hwnd) -> tuple[int, int, int, int]:
    rc = wintypes.RECT()
    user32.GetWindowRect(hwnd, ctypes.byref(rc))
    return rc.left, rc.top, rc.right, rc.bottom


def monitors() -> list[dict]:
    result: list[dict] = []

    def cb(hmon, _hdc, _rect, _lparam):
        info = MONITORINFOEXW()
        info.cbSize = ctypes.sizeof(MONITORINFOEXW)
        user32.GetMonitorInfoW(hmon, ctypes.byref(info))
        dx, dy = wintypes.UINT(), wintypes.UINT()
        shcore.GetDpiForMonitor(hmon, 0, ctypes.byref(dx), ctypes.byref(dy))
        m, w = info.rcMonitor, info.rcWork
        result.append(
            {
                "handle": hmon,
                "device": info.szDevice,
                "rect": (m.left, m.top, m.right, m.bottom),
                "work": (w.left, w.top, w.right, w.bottom),
                "scale": dx.value / 96.0,
                "primary": bool(info.dwFlags & MONITORINFOF_PRIMARY),
            }
        )
        return True

    user32.EnumDisplayMonitors(None, None, MONITORENUMPROC(cb), 0)
    return result


def monitor_of(hwnd) -> dict | None:
    hmon = user32.MonitorFromWindow(hwnd, 2)  # MONITOR_DEFAULTTONEAREST
    for m in monitors():
        if m["handle"] == hmon:
            return m
    return None


def hit_test(hwnd, x: int, y: int) -> int:
    lparam = ((y & 0xFFFF) << 16) | (x & 0xFFFF)
    return int(user32.SendMessageW(hwnd, WM_NCHITTEST, 0, lparam))


def close(hwnd) -> None:
    user32.PostMessageW(hwnd, WM_CLOSE, 0, 0)


# --- SetWindowPos ---------------------------------------------------------------------

def set_rect(hwnd, left: int, top: int, width: int, height: int) -> None:
    user32.SetWindowPos(hwnd, None, int(left), int(top), int(width), int(height), SWP_NOZORDER | SWP_NOACTIVATE)


def _paced(duration_s: float, step_s: float):
    """Yield phase in [0, 1) at a fixed cadence for ``duration_s``."""
    start = time.perf_counter()
    next_t = start
    while True:
        now = time.perf_counter()
        elapsed = now - start
        if elapsed >= duration_s:
            return
        yield elapsed / duration_s
        next_t += step_s
        delay = next_t - time.perf_counter()
        if delay > 0:
            time.sleep(delay)


WM_ENTERSIZEMOVE = 0x0231
WM_EXITSIZEMOVE = 0x0232


def resize_by_setwindowpos(hwnd, duration_s: float, step_s: float, amplitude: int, cycles: float = 2.0,
                           size_move: bool = True) -> list[float]:
    """Grow and shrink back (the app's minimum size equals its default size, so
    shrinking below the start size is ignored by Windows).

    Returns how long each SetWindowPos took (ms). A cross-thread call waits until the
    app's GUI thread has handled the size change, so this is the app's cost per resize step.

    size_move: bracket the steps with WM_ENTERSIZEMOVE / WM_EXITSIZEMOVE, as the modal loop of a real
    drag does. The title bar bridge (native/appwindow_titlebar_bridge.cpp) coalesces its WinAppSDK
    notifications only inside that loop, so without it this measures the un-coalesced path."""
    l, t, r, b = get_rect(hwnd)
    w0, h0 = r - l, b - t
    took: list[float] = []
    if size_move:
        user32.SendMessageW(hwnd, WM_ENTERSIZEMOVE, 0, 0)
    try:
        for phase in _paced(duration_s, step_s):
            k = 0.5 - 0.5 * math.cos(2 * math.pi * cycles * phase)  # 0 → 1 → 0
            c0 = time.perf_counter()
            set_rect(hwnd, l, t, w0 + int(amplitude * k), h0 + int(amplitude * 0.4 * k))
            took.append((time.perf_counter() - c0) * 1000.0)
        set_rect(hwnd, l, t, w0, h0)
    finally:
        if size_move:
            user32.SendMessageW(hwnd, WM_EXITSIZEMOVE, 0, 0)
    return took


def move_by_setwindowpos(hwnd, duration_s: float, step_s: float, amplitude: int, cycles: float = 2.0) -> list[int]:
    """Move back and forth; returns perf_counter_ns when each SetWindowPos returned.

    A cross-thread SetWindowPos waits until the app's GUI thread has handled the
    move messages, so the completion cadence shows how promptly the app follows
    window moves (a moved window needs no new frame from the app)."""
    l, t, r, b = get_rect(hwnd)
    done: list[int] = []
    for phase in _paced(duration_s, step_s):
        k = math.sin(2 * math.pi * cycles * phase)
        user32.SetWindowPos(hwnd, None, l + int(amplitude * k), t, 0, 0, SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOSIZE)
        done.append(time.perf_counter_ns())
    user32.SetWindowPos(hwnd, None, l, t, 0, 0, SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOSIZE)
    return done


class DEVMODEW(ctypes.Structure):
    _fields_ = [
        ("dmDeviceName", wintypes.WCHAR * 32), ("dmSpecVersion", wintypes.WORD), ("dmDriverVersion", wintypes.WORD),
        ("dmSize", wintypes.WORD), ("dmDriverExtra", wintypes.WORD), ("dmFields", wintypes.DWORD),
        ("dmPositionX", wintypes.LONG), ("dmPositionY", wintypes.LONG), ("dmDisplayOrientation", wintypes.DWORD),
        ("dmDisplayFixedOutput", wintypes.DWORD), ("dmColor", ctypes.c_short), ("dmDuplex", ctypes.c_short),
        ("dmYResolution", ctypes.c_short), ("dmTTOption", ctypes.c_short), ("dmCollate", ctypes.c_short),
        ("dmFormName", wintypes.WCHAR * 32), ("dmLogPixels", wintypes.WORD), ("dmBitsPerPel", wintypes.DWORD),
        ("dmPelsWidth", wintypes.DWORD), ("dmPelsHeight", wintypes.DWORD), ("dmDisplayFlags", wintypes.DWORD),
        ("dmDisplayFrequency", wintypes.DWORD), ("_rest", ctypes.c_byte * 64),
    ]


def refresh_hz(monitor: dict | None) -> float:
    """Current refresh rate of a monitor from monitors(); 60 if unknown."""
    if not monitor:
        return 60.0
    dm = DEVMODEW()
    dm.dmSize = ctypes.sizeof(DEVMODEW) - 64
    if user32.EnumDisplaySettingsW(monitor["device"], -1, ctypes.byref(dm)) and dm.dmDisplayFrequency > 1:
        return float(dm.dmDisplayFrequency)
    return 60.0


def center_on_monitor(hwnd, monitor: dict) -> None:
    l, t, r, b = get_rect(hwnd)
    wl, wt, wr, wb = monitor["work"]
    w, h = r - l, b - t
    user32.SetWindowPos(
        hwnd, None, wl + (wr - wl - w) // 2, wt + (wb - wt - h) // 2, 0, 0, SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOSIZE
    )


# --- SendInput drags (occupy the mouse) ----------------------------------------------

def _virtual_desk() -> tuple[int, int, int, int]:
    gm = user32.GetSystemMetrics
    return gm(SM_XVIRTUALSCREEN), gm(SM_YVIRTUALSCREEN), gm(SM_CXVIRTUALSCREEN), gm(SM_CYVIRTUALSCREEN)


def _send_mouse(flags: int, x: int | None = None, y: int | None = None) -> None:
    inp = INPUT(type=INPUT_MOUSE)
    if x is not None:
        vx, vy, vw, vh = _virtual_desk()
        inp.u.mi.dx = int(round((x - vx) * 65535 / max(vw - 1, 1)))
        inp.u.mi.dy = int(round((y - vy) * 65535 / max(vh - 1, 1)))
        flags |= MOUSEEVENTF_MOVE | MOUSEEVENTF_ABSOLUTE | MOUSEEVENTF_VIRTUALDESK
    inp.u.mi.dwFlags = flags
    user32.SendInput(1, ctypes.byref(inp), ctypes.sizeof(INPUT))


def cursor_pos() -> tuple[int, int]:
    p = wintypes.POINT()
    user32.GetCursorPos(ctypes.byref(p))
    return p.x, p.y


def drag(path, step_s: float = 0.004, settle_s: float = 0.15, hwnd=None) -> list[dict]:
    """Press at path[0], move through path, release at path[-1]; restore the cursor.

    With ``hwnd``, samples the window rect after every input step so the caller can
    see how far the window lags behind the cursor (move) or the grip (resize)."""
    samples: list[dict] = []
    original = cursor_pos()
    x0, y0 = path[0]
    _send_mouse(0, x0, y0)
    time.sleep(settle_s)
    _send_mouse(MOUSEEVENTF_LEFTDOWN)
    time.sleep(settle_s)
    next_t = time.perf_counter()
    try:
        for x, y in path[1:]:
            _send_mouse(0, x, y)
            if hwnd is not None:
                samples.append({"t_ns": time.perf_counter_ns(), "cursor": (x, y), "rect": get_rect(hwnd)})
            next_t += step_s
            delay = next_t - time.perf_counter()
            if delay > 0:
                time.sleep(delay)
    finally:
        _send_mouse(MOUSEEVENTF_LEFTUP)
        time.sleep(settle_s)
        _send_mouse(0, *original)
    return samples


def oscillating_path(x0: int, y0: int, dx: int, dy: int, duration_s: float, step_s: float, cycles: float = 2.0):
    n = max(2, int(duration_s / step_s))
    pts = []
    for i in range(n + 1):
        k = 0.5 - 0.5 * math.cos(2 * math.pi * cycles * i / n)
        pts.append((x0 - int(dx * k), y0 - int(dy * k)))
    return pts


def find_caption_point(hwnd, title_bar_px: int) -> tuple[int, int] | None:
    """Scan the title bar strip for a point that hit-tests as caption (draggable)."""
    l, t, r, _b = get_rect(hwnd)
    y = t + max(4, title_bar_px // 2)
    for x in range(r - 260, l + 40, -8):
        if hit_test(hwnd, x, y) == HTCAPTION:
            return x, y
    return None


def bottom_right_grip(hwnd) -> tuple[int, int]:
    _l, _t, r, b = get_rect(hwnd)
    return r - 3, b - 3
