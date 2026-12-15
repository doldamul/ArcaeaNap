"""Measure the driver's own floor on an empty QML window (Windows).

The same SetWindowPos move/resize loops as tools.perf.run, aimed at a bare
QQuickWindow, show what the measurement method itself costs. Compare app results
against this before attributing intervals to ArcaeaNap.

    python -m tools.perf.calibrate
"""
from __future__ import annotations

import subprocess
import sys
import textwrap
import time

CHILD = textwrap.dedent(
    """
    import sys
    from PyQt6.QtGui import QGuiApplication, QSurfaceFormat
    from PyQt6.QtQml import QQmlApplicationEngine
    fmt = QSurfaceFormat(); fmt.setSamples(8); QSurfaceFormat.setDefaultFormat(fmt)
    app = QGuiApplication(sys.argv)
    eng = QQmlApplicationEngine()
    eng.loadData(b'''
    import QtQuick
    import QtQuick.Window
    Window { width: 1280; height: 900; visible: true; title: "perf-calibrate"
             minimumWidth: 1280; minimumHeight: 900; x: 120; y: 80
             Rectangle { anchors.fill: parent; anchors.margins: 40; radius: 12; color: "#3a6ea5" } }
    ''')
    sys.exit(app.exec())
    """
)


def main() -> int:
    from tools.perf import win_window as ww
    from tools.perf.report import summarize

    ww.set_dpi_aware()
    proc = subprocess.Popen([sys.executable, "-c", CHILD])
    try:
        hwnd = ww.find_main_window(proc.pid, timeout_s=20)
        if hwnd is None:
            print("calibration window not found")
            return 1
        time.sleep(1.0)
        hz = ww.refresh_hz(ww.monitor_of(hwnd))
        done = ww.move_by_setwindowpos(hwnd, 6.0, 1.0 / hz, 300)
        iv = [(b - a) / 1e6 for a, b in zip(done, done[1:])]
        s = summarize(iv)
        print(f"refresh {hz:.0f} Hz (period {1000 / hz:.2f} ms)")
        print(f"move@calls floor: p50 {s['p50']:.2f}  p95 {s['p95']:.2f}  p99 {s['p99']:.2f}  max {s['max']:.2f} ms (n={s['n']})")
        t0 = time.perf_counter()
        ww.resize_by_setwindowpos(hwnd, 3.0, 0.008, 300)
        print(f"resize loop wall time {time.perf_counter() - t0:.2f}s for 3.00s requested")
    finally:
        proc.kill()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
