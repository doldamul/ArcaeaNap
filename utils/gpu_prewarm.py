"""Load the GPU driver on a background thread at startup (Windows only).

Creating the first window, Qt's Windows platform plugin calls Direct3DCreate9 to describe the
GPU. That loads the display driver's Direct3D 9 user-mode DLL and verifies its signature
(WinTrust), on the main thread. Showing the window, Qt Quick then creates its Direct3D 11 device,
which loads the driver's separate Direct3D 11 user-mode DLL, again on the main thread (the
threaded render loop blocks it until the first frame is synced).

Doing the same two calls earlier on a ctypes thread (GIL released) loads both DLLs while Python
imports run; Qt's calls then find them loaded. Cold home_complete p50 (6 runs each, 2026-12-10):
Direct3D 9 2.56 -> 2.40 s; adding Direct3D 11 3.12 -> 2.88 s on a busier machine.

The objects only keep the DLLs loaded until Qt has its own device: main.py calls release() after
the first frame. Started from the top of main.py. Any failure just ends the thread.
"""
from __future__ import annotations

import sys
import threading

_D3D_SDK_VERSION = 32
_D3D11_SDK_VERSION = 7
_D3D_DRIVER_TYPE_HARDWARE = 1
_D3D11_CREATE_DEVICE_BGRA_SUPPORT = 0x20  # as Qt creates its device

_started = False
_lock = threading.Lock()
_released = False
_keep_alive: list = []  # COM objects (c_void_p) that hold the driver DLLs until release()


def _release_com(obj) -> None:
    import ctypes

    vtable = ctypes.cast(obj, ctypes.POINTER(ctypes.POINTER(ctypes.c_void_p))).contents
    release = ctypes.WINFUNCTYPE(ctypes.c_ulong, ctypes.c_void_p)(vtable[2])  # IUnknown::Release
    release(obj)


def _keep(*objects) -> None:
    with _lock:
        if not _released:
            _keep_alive.extend(objects)
            return
    for obj in objects:  # release() already ran: Qt has its own device
        _release_com(obj)


def _create_d3d9() -> bool:
    import ctypes

    d3d = ctypes.c_void_p()
    if ctypes.WinDLL("d3d9").Direct3DCreate9Ex(_D3D_SDK_VERSION, ctypes.byref(d3d)) != 0 or not d3d:
        return False
    _keep(d3d)
    return True


def _create_d3d11() -> bool:
    import ctypes

    device = ctypes.c_void_p()
    context = ctypes.c_void_p()
    level = ctypes.c_int()
    hr = ctypes.WinDLL("d3d11").D3D11CreateDevice(
        None,
        _D3D_DRIVER_TYPE_HARDWARE,
        None,
        _D3D11_CREATE_DEVICE_BGRA_SUPPORT,
        None,
        0,
        _D3D11_SDK_VERSION,
        ctypes.byref(device),
        ctypes.byref(level),
        ctypes.byref(context),
    )
    objects = [obj for obj in (context, device) if obj]
    if hr != 0 or not device:
        for obj in objects:
            _release_com(obj)
        return False
    _keep(*objects)
    return True


def _run() -> bool:
    ok = _create_d3d9()  # Qt's first window
    return _create_d3d11() and ok  # Qt Quick's device when the window is shown


def _thread_main() -> None:
    try:
        _run()
    except Exception:  # noqa: BLE001 - best effort; Qt loads the driver itself
        pass
    finally:
        perf_trace = sys.modules.get("utils.perf_trace")
        if perf_trace is not None:
            perf_trace.mark("gpu_prewarm_done")


def start() -> bool:
    """Start the thread once. Returns False when it does not apply (not Windows)."""
    global _started
    if sys.platform != "win32" or _started:
        return False
    _started = True
    threading.Thread(target=_thread_main, name="gpu-prewarm", daemon=True).start()
    return True


def release() -> None:
    """Drop the warm-up objects once Qt has created its own device (after the first frame)."""
    global _released
    with _lock:
        _released = True
        objects = list(_keep_alive)
        _keep_alive.clear()
    for obj in objects:
        try:
            _release_com(obj)
        except Exception:  # noqa: BLE001 - best effort
            pass
    perf_trace = sys.modules.get("utils.perf_trace")
    if perf_trace is not None:
        perf_trace.mark("gpu_prewarm_released", objects=len(objects))


def release_after_first_frame(window) -> None:
    """Call release() once `window` (a QQuickWindow) has swapped its first frame."""
    if not _started:
        return
    from PyQt6.QtCore import Qt

    def on_frame_swapped() -> None:
        try:
            window.frameSwapped.disconnect(on_frame_swapped)
        except (TypeError, RuntimeError):
            pass
        release()

    # frameSwapped comes from the render thread; queue it to the main thread.
    window.frameSwapped.connect(on_frame_swapped, Qt.ConnectionType.QueuedConnection)
