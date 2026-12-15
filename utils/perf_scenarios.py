"""In-app perf scenarios. Imported only when ``ARCAEANAP_PERF=1``.

Selected with ``ARCAEANAP_PERF_SCENARIO``:
- ``startup``     wait for the startup timeline to finish (prewarm), then quit
- ``external``    record frames continuously from readiness until quit; an external
                  driver (tools/perf/run.py) moves/resizes the window and slices
                  the frames afterwards
- ``transition``  drive Statistics mode/view/sort/filter changes through the same
                  ``statisticsHandler`` slots QML calls
- ``scroll``      scroll Statistics lists at a constant speed. ``ARCAEANAP_PERF_SCROLL_MODE=sweep``
                  instead sweeps the whole list down and up (a fast scroll-bar drag, which
                  jumps many rows per frame); see ``SWEEP_*``
- ``geometry``    move/resize the window in-app with ``setGeometry`` (macOS path;
                  ``ARCAEANAP_PERF_ACTION`` = resize|move, view from ``ARCAEANAP_PERF_VIEW``)
- ``capture``     grab PNGs of fixed views for visual regression (``capture-<tag>/``)
- ``idle``        only write the ready file and keep running (manual use)

Every scenario writes ``ready-<pid>.json`` into ``ARCAEANAP_PERF_OUT`` once the
app is idle and the startup prewarm finished, and dumps the trace on quit.
"""
from __future__ import annotations

import json
import os
import time

from PyQt6 import sip
from PyQt6.QtCore import Q_ARG, QMetaObject, QObject, QTimer, QVariant, Qt
from PyQt6.QtGui import QGuiApplication

from utils import perf_trace as pt

QUIET_MS = 150          # transition settled after this long without a frame
STEP_TIMEOUT_MS = 4000  # give up waiting for a transition to settle
STEP_GAP_MS = 400       # idle time between transition steps
PREWARM_TIMEOUT_MS = 10000  # after idle
IDLE_TIMEOUT_MS = 45000     # after engine.load

# (name, [(slot, args), ...]) — names become "transition/<name>" segments.
# Pack-mode steps: pack_sort_*/pack_filter_*/pack_detail_* go through requestHandlerCalls (the UI path);
# pack_open/pack_close invoke statisticsRoot.openPack/closePack (the header click bodies) with the id of
# the first pack shown; pack_sort_restore puts back the sort mode captured at pack_sort_level (the
# None placeholder is resolved at step time) so later steps see the state they saw before these steps.
# QML_FUNCTION_STEPS: steps whose single call (name, args) invokes that function on statisticsRoot
# (the UI entry points) instead of a handler slot; pack_open's id is filled in at step time.
QML_FUNCTION_STEPS = {
    "pack_open", "pack_close",
    "mode_song_to_pack", "mode_pack_to_chart", "mode_chart_to_song",
    "grid_mode_to_pack", "grid_mode_to_chart", "grid_mode_to_song",
    "view_list_to_grid", "view_grid_to_list",
    "grid_pill_song_to_pack", "grid_pill_back_chart", "grid_pill_chart_to_pack", "grid_pill_back_song",
}
PACK_DETAIL_STEPS = {"pack_detail_sort_order", "pack_detail_sort_order_back", "pack_close"}
TRANSITION_STEPS = [
    ("mode_song_to_pack", [("switchDisplayMode", ("pack",))]),
    ("pack_sort_level", [("setSortMode", ("level",))]),
    ("pack_sort_order", [("toggleSortOrder", ())]),
    ("pack_sort_order_back", [("toggleSortOrder", ())]),
    ("pack_filter_clear_fr", [("setFilter", ("clear_types", [4]))]),
    ("pack_filter_clear_all", [("setFilter", ("clear_types", [0, 1, 2, 3, 4, 5]))]),
    ("pack_open", [("openPack", ())]),
    ("pack_detail_sort_order", [("toggleSortOrder", ())]),
    ("pack_detail_sort_order_back", [("toggleSortOrder", ())]),
    ("pack_close", [("closePack", ())]),
    ("pack_sort_restore", [("setSortMode", (None,))]),
    ("mode_pack_to_chart", [("switchDisplayMode", ("chart",))]),
    ("mode_chart_to_song", [("switchDisplayMode", ("song",))]),
    ("view_list_to_grid", [("switchViewStyle", ("grid",))]),
    ("grid_sort_level", [("setSortMode", ("level",))]),
    ("grid_sort_order", [("toggleSortOrder", ())]),
    ("grid_sort_order_back", [("toggleSortOrder", ())]),
    ("grid_mode_to_pack", [("switchDisplayMode", ("pack",))]),
    ("grid_mode_to_chart", [("switchDisplayMode", ("chart",))]),
    ("grid_mode_to_song", [("switchDisplayMode", ("song",))]),
    # Pack pill on a Grid card (selectPackByName): a mode switch plus a large scroll jump to the pack group.
    # The pack name is filled in at step time; the back steps return to chart / song Grid.
    ("grid_pill_song_to_pack", [("selectPackByName", (None,))]),
    ("grid_pill_back_chart", [("switchDisplayMode", ("chart",))]),
    ("grid_pill_chart_to_pack", [("selectPackByName", (None,))]),
    ("grid_pill_back_song", [("switchDisplayMode", ("song",))]),
    ("view_grid_to_list", [("switchViewStyle", ("list",))]),
    ("sort_score", [("setSortMode", ("score",))]),
    ("sort_level", [("setSortMode", ("level",))]),
    ("sort_order", [("toggleSortOrder", ())]),
    ("sort_order_back", [("toggleSortOrder", ())]),
    ("filter_ftr_only", [("setFilter", ("difficulties", [2])), ("setFilter", ("include_inscribed", True))]),
    ("filter_all", [("setFilter", ("difficulties", [0, 1, 2, 3, 4])), ("setFilter", ("include_inscribed", True))]),
    ("filter_clear_fr", [("setFilter", ("clear_types", [4]))]),
    ("filter_clear_all", [("setFilter", ("clear_types", [0, 1, 2, 3, 4, 5]))]),
]

GEOMETRY_SECONDS = 6.0
GEOMETRY_STEP_MS = 8
GEOMETRY_PERIOD_S = 1.5
GEOMETRY_MARGIN = 10


def geometry_plan(action: str, avail: tuple, base: tuple) -> dict:
    """Start rect and amplitudes for an in-app geometry sweep inside ``avail`` (x, y, w, h).

    resize grows from ``base`` and returns (the app has a minimum size); move slides
    horizontally around the centre. Requests never exceed the available area
    (macOS clamps them and then stops sending frames)."""
    ax, ay, aw, ah = avail
    bw, bh = base
    if action == "resize":
        x, y = ax + GEOMETRY_MARGIN, ay + GEOMETRY_MARGIN
        amp_w = max(0, min(400, aw - bw - 2 * GEOMETRY_MARGIN))
        amp_h = max(0, min(int(0.4 * amp_w), ah - bh - 2 * GEOMETRY_MARGIN))
        return {"action": action, "x": x, "y": y, "w": bw, "h": bh,
                "amp_w": amp_w, "amp_h": amp_h, "period_s": GEOMETRY_PERIOD_S}
    if action == "move":
        room = max(0, aw - bw)
        x = ax + room // 2
        y = ay + max(0, min(GEOMETRY_MARGIN, ah - bh))
        return {"action": action, "x": x, "y": y, "w": bw, "h": bh,
                "amp_x": min(300, room // 2), "period_s": GEOMETRY_PERIOD_S}
    raise ValueError(f"unknown geometry action {action!r}")


def geometry_at(plan: dict, t_s: float) -> tuple[int, int, int, int]:
    import math

    phase = 2 * math.pi * t_s / plan["period_s"]
    if plan["action"] == "resize":
        k = 0.5 - 0.5 * math.cos(phase)
        return (plan["x"], plan["y"], plan["w"] + round(plan["amp_w"] * k), plan["h"] + round(plan["amp_h"] * k))
    return (plan["x"] + round(plan["amp_x"] * math.sin(phase)), plan["y"], plan["w"], plan["h"])


SCROLL_TARGETS = [
    # (segment name, display mode, view style, objectName)
    ("song_list", "song", "list", "songListView"),
    ("pack_list", "pack", "list", "packListView"),
    ("chart_grid", "chart", "grid", "detailGridFlickable"),
    ("song_grid", "song", "grid", "detailGridFlickable"),
]
SCROLL_SPEED_PX_S = 2000.0
SCROLL_MAX_PX = 12000.0  # cap each run at ~6 s
SWEEP_PASS_S = 0.8  # sweep mode: one top-to-bottom pass (a fast scroll-bar drag); ARCAEANAP_PERF_SWEEP_PASS_S overrides
SWEEP_PASSES = 6  # down, up, down, ...


def _out_dir() -> str:
    d = os.environ.get("ARCAEANAP_PERF_OUT") or os.path.join(os.getcwd(), "perf-out")
    os.makedirs(d, exist_ok=True)
    return d


def _marks_between(t0: float, t1: float) -> list[dict]:
    with pt._store.lock:
        return [m for m in pt._store.marks if t0 <= m["t_ms"] <= t1]


def _refresh_hz(window) -> float | None:
    try:
        return float(window.screen().refreshRate())
    except Exception:
        return None


class PerfScenarioRunner(QObject):
    def __init__(self, app, engine, window, handlers: dict, scenario: str):
        super().__init__(window)
        self.app = app
        self.engine = engine
        self.window = window
        self.handlers = handlers
        self.scenario = scenario
        self._ready = False
        self._idle = False
        self._prewarm_done = False
        self._last_swap_ms = 0.0
        self._first_frame_seen = False

        pt.set_meta("scenario", scenario)
        self._pin_to_primary_screen()
        pt.frames.attach(window)
        window.frameSwapped.connect(self._on_frame_gui, Qt.ConnectionType.QueuedConnection)
        app.aboutToQuit.connect(self._on_quit)

        startup = handlers.get("startup")
        if startup is not None:
            startup.appBecameIdle.connect(self._on_idle)
        # Fallback if idle never arrives (idle waits for the browser check thread).
        QTimer.singleShot(IDLE_TIMEOUT_MS, self._on_prewarm_timeout)

    def _pin_to_primary_screen(self):
        """Windows opens new windows on the monitor of the foreground app, which makes
        runs depend on where the terminal is. Move to the primary screen before the first
        frame (no image is loaded yet). Set ARCAEANAP_PERF_KEEP_POSITION=1 to skip."""
        if os.environ.get("ARCAEANAP_PERF_KEEP_POSITION") == "1":
            return
        primary = self.app.primaryScreen()
        current = self.window.screen()
        if primary is None or current is primary:
            return
        geo = primary.availableGeometry()
        self.window.setScreen(primary)
        self.window.setPosition(geo.x() + 120, geo.y() + 80)
        # Moving across DPRs keeps the physical size; restore the app's default logical size.
        self.window.resize(1280, 900)
        pt.mark("perf_moved_to_primary", from_screen=current.name() if current else None)

    # --- startup timeline ---------------------------------------------------------
    def _on_frame_gui(self):
        self._last_swap_ms = pt.now_ms()
        if not self._first_frame_seen:
            self._first_frame_seen = True
            pt.mark("first_frame")

    def _on_idle(self):
        if not self._idle:
            self._idle = True
            pt.mark("idle")
            # The 3-stage prewarm (settings → statistics → analyze) starts at idle.
            QTimer.singleShot(PREWARM_TIMEOUT_MS, self._on_prewarm_timeout)

    def on_qml_mark(self, name: str):
        """Called through perf_trace marks that matter for sequencing."""
        if name == "prewarm_done" and not self._prewarm_done:
            self._prewarm_done = True
            QTimer.singleShot(300, self._become_ready)

    def _on_prewarm_timeout(self):
        if not self._ready:
            pt.mark("prewarm_timeout")
            self._become_ready()

    def _become_ready(self):
        if self._ready:
            return
        self._ready = True
        self._record_data_counts()
        path = os.path.join(_out_dir(), f"ready-{os.getpid()}.json")
        with open(path, "w", encoding="utf-8") as fh:
            json.dump({"pid": os.getpid(), "scenario": self.scenario, "t_ms": pt.now_ms(),
                       "anchor_perf_ns": pt._ANCHOR_NS}, fh)
        pt.mark("ready")
        start = getattr(self, f"_run_{self.scenario}", None)
        if start is None:
            pt.mark("unknown_scenario", name=self.scenario)
            return
        start()

    def _record_data_counts(self):
        stats = self.handlers.get("statistics")
        counts = {}
        try:
            service = stats._service
            for attr in ("all_songs", "songs", "_songs", "charts", "_charts"):
                val = getattr(service, attr, None)
                if isinstance(val, (list, dict)):
                    counts[attr] = len(val)
        except Exception:
            pass
        try:
            counts["list_rows"] = stats._list_model.rowCount()
        except Exception:
            pass
        pt.set_meta("data_counts", counts)

    # --- scenarios ------------------------------------------------------------------
    def _run_startup(self):
        QTimer.singleShot(200, self.app.quit)

    def _run_idle(self):
        pass

    # Frames rendered while nothing changes. A static screen should render ~0 frames.
    IDLE_FRAME_VIEWS = [("home", 0, None, None), ("stats_song", 2, "song", "list"),
                        ("stats_pack", 2, "pack", "list"), ("stats_grid", 2, "chart", "grid")]
    IDLE_FRAME_SECONDS = 3.0

    def _running_animations(self) -> list[dict]:
        """Running animations / repeating timers anywhere under the window (diagnostics:
        a static screen that keeps rendering usually has one of these running)."""
        found = []
        for obj in self.window.findChildren(QObject):
            cls = obj.metaObject().className()
            try:
                if "Animation" in cls or cls.startswith("QQuickBehavior"):
                    if obj.property("running"):
                        found.append(self._describe(obj, cls))
                elif cls.startswith("QQmlTimer"):
                    if obj.property("running") and obj.property("repeat"):
                        found.append(self._describe(obj, cls, interval=obj.property("interval")))
                elif cls.startswith("QQuickAnimatedImage") and obj.property("playing"):
                    found.append(self._describe(obj, cls))
            except Exception:
                continue
        return found

    @staticmethod
    def _describe(obj, cls, **extra) -> dict:
        chain = []
        cur = obj
        for _ in range(6):
            cur = cur.parent()
            if cur is None:
                break
            name = cur.objectName() or cur.metaObject().className()
            chain.append(name)
        info = {"class": cls, "objectName": obj.objectName(), "parents": chain}
        for prop in ("property", "duration", "loops"):
            try:
                val = obj.property(prop)
                if val not in (None, ""):
                    info[prop] = val if isinstance(val, (int, float, str, bool)) else str(val)
            except Exception:
                pass
        info.update(extra)
        return info

    def _run_idle_frames(self):
        self._idle_views = list(self.IDLE_FRAME_VIEWS)
        self._next_idle_view()

    def _next_idle_view(self):
        if not self._idle_views:
            QTimer.singleShot(300, self.app.quit)
            return
        name, tab, mode, style = self._idle_views.pop(0)
        self.window.setProperty("currentTab", tab)
        stats = self.handlers.get("statistics")
        if tab == 2 and stats is not None:
            stats.setViewStyle(style)
            stats.setDisplayMode(mode)

        def record():
            pt.frames.start(f"idle/{name}", refresh_hz=_refresh_hz(self.window))
            QTimer.singleShot(int(self.IDLE_FRAME_SECONDS * 1000), finish)

        def finish():
            seg = pt.frames.stop()
            if seg is not None:
                seg["data"]["frames_per_s"] = len(seg["frames"]) / self.IDLE_FRAME_SECONDS
                seg["data"]["running"] = self._running_animations()
            self._next_idle_view()

        QTimer.singleShot(2500, record)  # let transitions and thumbnails settle first

    # ARCAEANAP_PERF_VIEW for external scenarios: which screen is shown while the
    # driver moves/resizes the window.  value -> (tab, display mode, view style, select first row)
    EXTERNAL_VIEWS = {
        "home": (0, None, None, False),
        "stats_song": (2, "song", "list", True),
        "stats_pack": (2, "pack", "list", True),
        "stats_grid": (2, "chart", "grid", False),
        "stats_chart": (2, "chart", "list", True),
        "stats_song_grid": (2, "song", "grid", False),
        "stats_pack_grid": (2, "pack", "grid", False),
    }

    def _run_external_view_only(self) -> int:
        view = os.environ.get("ARCAEANAP_PERF_VIEW", "home")
        tab, mode, style, select = self.EXTERNAL_VIEWS.get(view, self.EXTERNAL_VIEWS["home"])
        pt.set_meta("view", view)
        self.window.setProperty("currentTab", tab)
        stats = self.handlers.get("statistics")
        if tab == 2 and stats is not None:
            stats.setViewStyle(style)
            stats.setDisplayMode(mode)
            if select:
                QTimer.singleShot(800, lambda: stats.selectItem(0))
            # ARCAEANAP_PERF_GRID_PACK=<pack name>: scroll the Grid to that pack group (the pack pill path).
            gp = os.environ.get("ARCAEANAP_PERF_GRID_PACK")
            if gp:
                def jump():
                    QMetaObject.invokeMethod(self._find("statisticsRoot"), "selectPackByName", Q_ARG(QVariant, gp))
                QTimer.singleShot(1200, jump)
        return tab

    def _run_external(self):
        view = os.environ.get("ARCAEANAP_PERF_VIEW", "home")
        tab = self._run_external_view_only()

        def begin():
            pt.frames.start("external/all", refresh_hz=_refresh_hz(self.window))
            if os.environ.get("ARCAEANAP_PERF_PROFILE") == "1":  # cProfile the Python calls made while the driver acts
                import cProfile

                self._external_prof = cProfile.Profile()
                self._external_prof.enable()
            path = os.path.join(_out_dir(), f"recording-{os.getpid()}.json")
            with open(path, "w", encoding="utf-8") as fh:
                json.dump({"pid": os.getpid(), "view": view}, fh)

        QTimer.singleShot(2000 if tab else 300, begin)
        if os.environ.get("ARCAEANAP_PERF_CROSS_INTERACT") == "1":
            self.window.screenChanged.connect(lambda _s: QTimer.singleShot(150, lambda: self._cross_interact(view)))

    def _cross_interact(self, view: str):
        """Right after a DPR change, while images reload: switch the selection or the tab
        (작업 1 단위 4 — structural changes during the reload were the crash window)."""
        stats = self.handlers.get("statistics")
        self._cross_count = getattr(self, "_cross_count", 0) + 1
        if view in ("stats_song", "stats_pack") and stats is not None:
            stats.selectItem(self._cross_count % 2)
            return
        tab = self.window.property("currentTab")
        self.window.setProperty("currentTab", 2 if tab == 0 else 0)
        QTimer.singleShot(400, lambda: self.window.setProperty("currentTab", tab))

    def _run_content_resize(self):
        """Resize only the page content area (anchors detached), window untouched: the QML
        relayout cost of a resize step without the platform window, title bar and DWM.

        Driven by ``frameSwapped`` (the next step is set as soon as a frame is out), not by a
        timer: a fixed-rate timer caps a view without running animations at the timer rate,
        while a view with one runs at vsync, so their intervals would not be comparable.
        Triangle wave, so every frame moves the width by about the same amount."""
        from PyQt6.QtQml import QQmlProperty

        self._run_external_view_only()
        area = self._find("contentArea")
        if area is None:
            pt.mark("content_area_missing")
            QTimer.singleShot(300, self.app.quit)
            return
        w0, h0 = float(area.property("width")), float(area.property("height"))
        for side in ("anchors.right", "anchors.bottom"):
            QQmlProperty(area, side).reset()
        area.setProperty("width", w0)
        area.setProperty("height", h0)
        state = {"t0": None, "done": False, "set_ms": []}

        def tick():
            if state["done"]:
                return
            t = time.perf_counter() - state["t0"]
            if t >= GEOMETRY_SECONDS:
                state["done"] = True
                self.window.frameSwapped.disconnect(tick)
                pt.frames.stop()
                # Synchronous binding/relayout cost of each width+height step on the GUI thread
                # (polish and render come later and show in QSG_RENDER_TIMING).
                pt.set_meta("content_set_ms", [round(x, 3) for x in state["set_ms"]])
                QTimer.singleShot(500, self.app.quit)
                return
            ph = (t / GEOMETRY_PERIOD_S) % 1.0
            k = 2 * ph if ph < 0.5 else 2 - 2 * ph
            axes = os.environ.get("ARCAEANAP_PERF_CONTENT_AXES", "wh")
            w = w0 + (round(300 * k) if "w" in axes else 0)
            h = h0 + (round(120 * k) if "h" in axes else 0)
            if w == area.property("width") and h == area.property("height"):
                self.window.update()  # keep the frame chain going
            ts = time.perf_counter()
            area.setProperty("width", w)
            area.setProperty("height", h)
            state["set_ms"].append((time.perf_counter() - ts) * 1000)

        def start():
            pt.frames.start(f"content_resize/{os.environ.get('ARCAEANAP_PERF_VIEW', 'home')}",
                            refresh_hz=_refresh_hz(self.window))
            state["t0"] = time.perf_counter()
            self.window.frameSwapped.connect(tick, Qt.ConnectionType.QueuedConnection)
            tick()

        # ARCAEANAP_PERF_CONTENT_GRAB=1: no vsync, no frame pacing. Each step sets the size and
        # grabs the window, which polishes, syncs and renders synchronously (plus a readback that
        # costs the same for every view), so the step time is the whole per-step cost and does not
        # depend on where the step lands between two vsyncs.
        from PyQt6 import sip
        from PyQt6.QtQuick import QQuickWindow

        qwin = sip.cast(self.window, QQuickWindow)
        grab = {"i": 0, "ms": [], "last": None, "set": [], "rend": []}

        # ARCAEANAP_PERF_CONTENT_STEPS sets the step count (0: no resize). ARCAEANAP_PERF_CONTENT_SHOT=<png>
        # saves the window once the size is back at the start and has settled, to compare a resized-and-
        # settled view with one that was never resized (STEPS=0).
        def finish_grab():
            pt.set_meta("content_grab_ms", [round(x, 3) for x in grab["ms"]])
            # Split of each step: binding/layout cost of the size change vs the synchronous grab (polish, sync, render).
            pt.set_meta("content_grab_set_ms", [round(x, 3) for x in grab["set"]])
            pt.set_meta("content_grab_rend_ms", [round(x, 3) for x in grab["rend"]])
            shot = os.environ.get("ARCAEANAP_PERF_CONTENT_SHOT")
            if shot:
                area.setProperty("width", w0)
                area.setProperty("height", h0)
                QTimer.singleShot(1500, lambda: (qwin.grabWindow().save(shot), QTimer.singleShot(300, self.app.quit)))
            else:
                QTimer.singleShot(300, self.app.quit)

        def grab_step():
            n = int(os.environ.get("ARCAEANAP_PERF_CONTENT_STEPS", "400"))
            if grab["i"] >= n:
                finish_grab()
                return
            ph = (grab["i"] / 100.0) % 1.0
            k = 2 * ph if ph < 0.5 else 2 - 2 * ph
            axes = os.environ.get("ARCAEANAP_PERF_CONTENT_AXES", "wh")
            ts = time.perf_counter()
            # Step-to-step time: also counts work the step queued (Qt.callLater, timers) that ran
            # in the event loop before this step.
            if grab["last"] is not None:
                grab["ms"].append((ts - grab["last"]) * 1000)
            grab["last"] = ts
            area.setProperty("width", w0 + (round(300 * k) if "w" in axes else 0))
            area.setProperty("height", h0 + (round(120 * k) if "h" in axes else 0))
            t_set = time.perf_counter()
            qwin.grabWindow()
            grab["set"].append((t_set - ts) * 1000)
            grab["rend"].append((time.perf_counter() - t_set) * 1000)
            grab["i"] += 1
            QTimer.singleShot(0, grab_step)

        QTimer.singleShot(3000, grab_step if os.environ.get("ARCAEANAP_PERF_CONTENT_GRAB") else start)

    def _run_geometry(self):
        """Same view setup as ``external``, then an in-app setGeometry sweep."""
        action = os.environ.get("ARCAEANAP_PERF_ACTION", "resize")
        self._run_external_view_only()
        win = self.window
        screen = win.screen()
        ag = screen.availableGeometry()
        plan = geometry_plan(action, (ag.x(), ag.y(), ag.width(), ag.height()), (win.width(), win.height()))
        start_geo = (win.x(), win.y(), win.width(), win.height())
        pt.set_meta("geometry_plan", plan)
        timer = QTimer(self)
        timer.setTimerType(Qt.TimerType.PreciseTimer)
        state = {"t0": None, "calls": 0}

        def tick():
            t = (time.perf_counter() - state["t0"])
            if t >= GEOMETRY_SECONDS:
                timer.stop()
                seg = pt.frames.stop()
                if seg is not None:
                    seg["data"]["calls"] = state["calls"]
                win.setGeometry(*start_geo)
                QTimer.singleShot(500, self.app.quit)
                return
            win.setGeometry(*geometry_at(plan, t))
            state["calls"] += 1

        def begin():
            win.setGeometry(*geometry_at(plan, 0))
            QTimer.singleShot(500, start)

        def start():
            kind = "resize" if action == "resize" else "move"
            pt.frames.start(f"{kind}/{os.environ.get('ARCAEANAP_PERF_VIEW', 'home')}",
                            refresh_hz=_refresh_hz(win), method="setGeometry")
            state["t0"] = time.perf_counter()
            timer.timeout.connect(tick)
            timer.start(GEOMETRY_STEP_MS)

        QTimer.singleShot(2500, begin)


    # --- visual regression capture (작업 1, design 6.8) -----------------------------
    # (name, tab, display mode, view style, select first row)
    CAPTURE_VIEWS = [
        ("home", 0, None, None, False),
        ("stats_song_detail", 2, "song", "list", True),
        ("stats_pack_dashboard", 2, "pack", "list", True),
        ("stats_grid", 2, "chart", "grid", False),
    ]
    CAPTURE_SETTLE_MS = 3500   # thumbnails + 140ms crossfades + prewarmed views
    CAPTURE_QUIET_MS = 400     # and no frame for this long before grabbing

    # ARCAEANAP_PERF_CAPTURE_SET=list_rows: the List rows in several sort modes, scroll positions and
    # both themes (row-delegate changes must not move a pixel). (name, mode, sort, contentY, theme)
    LIST_ROW_CAPTURES = [
        (f"rows_{theme}_{mode}_{sort}_{y}", mode, sort, y, theme)
        for theme in ("light", "dark")
        for mode, sort in (("song", "title"), ("song", "score"), ("song", "level"), ("song", "potential"),
                           ("chart", "title"), ("chart", "level"))
        for y in (0, 9000, 21000)
    ]

    # ARCAEANAP_PERF_CAPTURE_SET=grid_rows: the Grid card pool at rest and right after a long jump.
    # (name, mode, start contentY, jump contentY or None, theme). A jump also grabs "<name>_mid" at once,
    # while the jump's thumbnail deferral is still on, after a further 250px scroll.
    GRID_ROW_CAPTURES = [
        (f"grid_{theme}_{mode}_{kind}", mode, y0, y1, theme)
        for theme in ("light", "dark")
        for mode in ("chart", "song")
        for kind, y0, y1 in (("top", 0, None), ("mid", 6000, None), ("jump", 0, 20000))
    ]

    def _run_capture(self):
        if os.environ.get("ARCAEANAP_PERF_CAPTURE_SET") == "list_rows":
            self._capture_queue = [("rows",) + c for c in self.LIST_ROW_CAPTURES]
        elif os.environ.get("ARCAEANAP_PERF_CAPTURE_SET") == "grid_rows":
            self._capture_queue = [("grid",) + c for c in self.GRID_ROW_CAPTURES]
        else:
            self._capture_queue = list(self.CAPTURE_VIEWS) + [("settings", None, None, None, False)]
        self._capture_dir = os.path.join(_out_dir(), "capture-" + os.environ.get("ARCAEANAP_PERF_TAG", "capture"))
        os.makedirs(self._capture_dir, exist_ok=True)
        # ARCAEANAP_PERF_CAPTURE_SCREEN=secondary: capture on the non-primary monitor (another DPR).
        if os.environ.get("ARCAEANAP_PERF_CAPTURE_SCREEN") == "secondary":
            primary = QGuiApplication.primaryScreen()
            others = [s for s in QGuiApplication.screens() if s is not primary]
            if others:
                ag = others[0].availableGeometry()
                w, h = self.window.width(), self.window.height()
                self.window.setPosition(ag.x() + max(0, (ag.width() - w) // 2), ag.y() + max(0, (ag.height() - h) // 2))
                QTimer.singleShot(1500, self._next_capture)
                return
        self._next_capture()

    def _next_capture(self):
        if not self._capture_queue:
            QTimer.singleShot(300, self.app.quit)
            return
        entry = self._capture_queue.pop(0)
        target = self.window
        if entry[0] == "rows":
            _, name, mode, sort, y, theme = entry
            self.window.setProperty("currentTab", 2)
            if "theme" in self.handlers:
                self.handlers["theme"].setThemeMode(theme)
            stats = self.handlers["statistics"]
            stats.setViewStyle("list")
            stats.setDisplayMode(mode)
            stats.setSortMode(sort)

            def place():
                stats.selectItem(1)  # a selected row (index 1 stays inside the first screen)
                view = self._find("songListView")
                if view is not None:
                    top = max(0.0, float(view.property("contentHeight") or 0) - float(view.property("height") or 0))
                    view.setProperty("contentY", min(float(y), top))
                    QTimer.singleShot(300, lambda: hover(view))

            def hover(view):
                # The row ~3 rows below the top shows its hover state (hearts) without a mouse.
                from PyQt6.QtQuick import QQuickItem

                content = view.property("contentItem")
                target_y = float(view.property("contentY") or 0) + 3 * 78 + 10
                rows = [c for c in content.childItems() if c.property("isChildHovered") is not None and c.isVisible()]
                row = min(rows, key=lambda c: abs(c.y() - target_y), default=None)
                if isinstance(row, QQuickItem):
                    row.setProperty("isChildHovered", True)

            QTimer.singleShot(800, place)
        elif entry[0] == "grid":
            _, name, mode, y0, y1, theme = entry
            self.window.setProperty("currentTab", 2)
            if "theme" in self.handlers:
                self.handlers["theme"].setThemeMode(theme)
            stats = self.handlers["statistics"]
            stats.setViewStyle("grid")
            stats.setDisplayMode(mode)

            def clamp(view, y):
                top = max(0.0, float(view.property("contentHeight") or 0) - float(view.property("height") or 0))
                return min(float(y), top)

            def place_grid():
                view = self._find("detailGridFlickable")
                if view is not None:
                    view.setProperty("contentY", clamp(view, y0))
                    if y1 is not None:
                        QTimer.singleShot(1200, lambda: jump(view))

            def jump(view):
                from PyQt6 import sip
                from PyQt6.QtQuick import QQuickWindow

                view.setProperty("contentY", clamp(view, y1))
                view.setProperty("contentY", clamp(view, y1 + 250))
                sip.cast(self.window, QQuickWindow).grabWindow().save(os.path.join(self._capture_dir, f"{name}_mid.png"))

            QTimer.singleShot(1500, place_grid)
        elif entry[0] == "settings":
            name = "settings"
            from PyQt6.QtCore import QMetaObject, Q_ARG, QVariant

            QMetaObject.invokeMethod(self.window, "openSettingsWindow", Q_ARG(QVariant, ""))
        else:
            name, tab, mode, style, select = entry
            self.window.setProperty("currentTab", tab)
            stats = self.handlers.get("statistics")
            if tab == 2 and stats is not None:
                stats.setViewStyle(style)
                stats.setDisplayMode(mode)
                if select:
                    QTimer.singleShot(600, lambda: stats.selectItem(0))
        start = time.perf_counter()

        def poll():
            win = target
            if name == "settings":
                others = [w for w in QGuiApplication.topLevelWindows() if w is not self.window and w.isVisible()]
                if not others:
                    QTimer.singleShot(100, poll)
                    return
                win = others[0]
                if not getattr(self, "_settings_placed", False):
                    # The OS picks where a new window opens; capture it on the main window's monitor.
                    self._settings_placed = True
                    ag = self.window.screen().availableGeometry()
                    win.setPosition(ag.x() + max(0, (ag.width() - win.width()) // 2),
                                    ag.y() + max(0, (ag.height() - win.height()) // 2))
                    QTimer.singleShot(1000, poll)
                    return
            elapsed_ms = (time.perf_counter() - start) * 1000
            quiet_ms = pt.now_ms() - self._last_swap_ms if self._last_swap_ms is not None else 1e9
            if elapsed_ms < self.CAPTURE_SETTLE_MS or quiet_ms < self.CAPTURE_QUIET_MS:
                QTimer.singleShot(100, poll)
                return
            from PyQt6 import sip
            from PyQt6.QtQuick import QQuickWindow

            img = sip.cast(win, QQuickWindow).grabWindow()
            path = os.path.join(self._capture_dir, f"{name}.png")
            img.save(path)
            # What the screen shows, system caption buttons included (grabWindow has scene content only).
            fg, sg = win.frameGeometry(), win.screen().geometry()  # grab coordinates are screen-relative
            win.screen().grabWindow(0, fg.x() - sg.x(), fg.y() - sg.y(), fg.width(), fg.height()).save(
                os.path.join(self._capture_dir, f"{name}-screen.png"))
            pt.mark("captured", view=name, width=img.width(), height=img.height(),
                    dpr=win.devicePixelRatio())
            if name == "settings":
                win.close()
            self._next_capture()

        QTimer.singleShot(200, poll)

    def _open_statistics(self, then):
        self.window.setProperty("currentTab", 2)
        QTimer.singleShot(1500, then)

    def _run_transition(self):
        steps = list(TRANSITION_STEPS)
        only = os.environ.get("ARCAEANAP_PERF_STEPS")  # comma-separated names (diagnostics)
        if only:
            wanted = {s.strip() for s in only.split(",")}
            steps = [s for s in steps if s[0] in wanted]
        self._step_timeout_ms = int(os.environ.get("ARCAEANAP_PERF_STEP_TIMEOUT_MS", STEP_TIMEOUT_MS))
        self._steps = steps * int(os.environ.get("ARCAEANAP_PERF_REPEAT", "3"))
        self._open_statistics(self._next_step)

    def _next_step(self):
        if not self._steps:
            QTimer.singleShot(300, self.app.quit)
            return
        name, calls = self._steps.pop(0)
        stats = self.handlers["statistics"]
        pack_arg = None
        if name == "pack_sort_level":
            self._pack_prev_sort = stats.sortMode
            self._pack_opened = False
        elif name == "pack_sort_restore":
            prev = getattr(self, "_pack_prev_sort", None)
            calls = [("setSortMode", (prev if prev is not None else stats.sortMode,))]
        elif name == "pack_open":
            pack_arg = self._first_pack_id(stats)
            if pack_arg is None:
                pt.mark("pack_step_skipped", name=name, reason="no pack in the list")
                QTimer.singleShot(0, self._next_step)
                return
            self._pack_opened = True
        elif name in PACK_DETAIL_STEPS and not getattr(self, "_pack_opened", False):
            pt.mark("pack_step_skipped", name=name, reason="no pack open")
            QTimer.singleShot(0, self._next_step)
            return
        if name == "pack_close":
            self._pack_opened = False
        pt.frames.start(f"transition/{name}", refresh_hz=_refresh_hz(self.window))
        t_input = pt.now_ms()
        prof = None
        if os.environ.get("ARCAEANAP_PERF_PROFILE") == "1":  # cProfile the slot calls (작업 2 분석)
            import cProfile
            prof = cProfile.Profile()
            prof.enable()
        root = self._find("statisticsRoot") if (
            name in QML_FUNCTION_STEPS or name.startswith(("sort_", "filter_", "grid_sort_", "pack_"))
        ) else None
        if root is not None and name in QML_FUNCTION_STEPS:
            # UI entry points on statisticsRoot: openPack / closePack (pack header clicks),
            # switchDisplayMode (mode buttons), switchViewStyle (List <-> Grid toggle).
            fn, args = calls[0]
            if name == "pack_open":
                args = (pack_arg,)
            elif args == (None,):
                args = (self._first_grid_pack_name(stats),)
            QMetaObject.invokeMethod(root, fn, *[Q_ARG(QVariant, a) for a in args])
        elif root is not None:
            # Same path as the sort/filter controls: through the list transition controller.
            QMetaObject.invokeMethod(root, "requestHandlerCalls",
                                     Q_ARG(QVariant, [[slot, list(args)] for slot, args in calls]))
        else:
            for slot, args in calls:
                getattr(stats, slot)(*args)
        if prof is not None:
            prof.disable()
            self._profile_seq = getattr(self, "_profile_seq", 0) + 1
            prof.dump_stats(os.path.join(_out_dir(), f"profile-{os.getpid()}-{self._profile_seq:03d}-{name}.prof"))
        t_return = pt.now_ms()
        self._step = {"name": name, "t_input": t_input, "t_return": t_return}
        if os.environ.get("ARCAEANAP_PERF_PROFILE_AFTER") == "1":  # Python run after the slot (작업 2 단계 C)
            import cProfile
            self._after_prof = cProfile.Profile()
            self._after_prof.enable()
        self._last_swap_ms = t_return
        self._poll_settle()

    @staticmethod
    def _first_grid_pack_name(stats):
        """Pack name of the first Grid card that has one (the pill target of grid_pill_* steps)."""
        try:
            for tier in json.loads(stats.gridTiersJson or "[]"):
                for chart in tier.get("charts") or []:
                    if isinstance(chart, dict) and chart.get("packName"):
                        return chart["packName"]
        except Exception:
            pass
        return ""

    @staticmethod
    def _first_pack_id(stats):
        """Id of the first pack in the list the QML pack list shows (packItemsJson), or None."""
        try:
            items = json.loads(stats.packItemsJson)
            return items[0]["id"] if items else None
        except Exception:
            return None

    def _transition_busy(self):
        """True while a QML view transition controller is capturing or fading."""
        objs = getattr(self, "_vt_objs", None)
        # detailTransition lives in the detail page, which the narrow layout recreates: look again
        # once a cached controller has been destroyed.
        if objs is None or any(sip.isdeleted(o) for o in objs):
            names = ("listTransition", "pageTransition", "detailTransition")
            objs = self._vt_objs = [o for o in (self._find(n) for n in names) if o is not None]
        return any(o.property("phase") not in (None, "idle") for o in objs)

    def _poll_settle(self):
        now = pt.now_ms()
        step = self._step
        # Quiet time counts from the last frame or the last applied transition, whichever is later:
        # actions run under a snapshot can block the GUI thread longer than QUIET_MS, and without this
        # the first poll after them would close the segment before the fade frames are drawn.
        applied_marks = [m["t_ms"] for m in _marks_between(step["t_input"], now) if m["name"] == "vt_applied"]
        quiet_from = max([self._last_swap_ms] + applied_marks)
        settled = now - quiet_from >= QUIET_MS and not self._transition_busy()
        if settled or now - step["t_input"] >= self._step_timeout_ms:
            seg = pt.frames.stop()
            prof = getattr(self, "_after_prof", None)
            if prof is not None:
                prof.disable()
                self._after_prof = None
                self._after_seq = getattr(self, "_after_seq", 0) + 1
                prof.dump_stats(os.path.join(_out_dir(), f"profile-{os.getpid()}-{self._after_seq:03d}-{step['name']}-after.prof"))
            frames = seg["frames"] if seg else []
            marks = _marks_between(step["t_input"], now)
            # A request through the QML transition controller runs the slots a frame later.
            applied = [m["t_ms"] for m in marks if m["name"] == "vt_applied"]
            t_applied = applied[-1] if applied else step["t_return"]
            if applied and seg:
                # Frames before the slots run show the frozen snapshot (unchanged screen); like the
                # direct path, judge frame pacing from the first frame after the slots.
                seg["data"]["pre_apply_frames"] = sum(1 for f in frames if f["swap_ms"] < t_applied)
                frames = seg["frames"] = [f for f in frames if f["swap_ms"] >= t_applied]
            after = [f["swap_ms"] for f in frames if f["swap_ms"] >= t_applied]
            # The new list content starts to show (fade start) — see statsRoot._pm("list_content").
            content = [m["t_ms"] for m in marks if m["name"] == "list_content"]
            shown = [f["swap_ms"] for f in frames if content and f["swap_ms"] >= content[-1]]
            seg["data"].update(
                {
                    "input_ms": step["t_input"],
                    "slot_ms": t_applied - step["t_input"],
                    "response_ms": (after[0] - step["t_input"]) if after else None,
                    "content_ms": (shown[0] - step["t_input"]) if shown else None,
                    "settle_ms": (after[-1] - step["t_input"]) if after else None,
                    "timed_out": now - step["t_input"] >= self._step_timeout_ms,
                }
            )
            QTimer.singleShot(STEP_GAP_MS, self._next_step)
            return
        QTimer.singleShot(10, self._poll_settle)

    def _run_scroll(self):
        only = os.environ.get("ARCAEANAP_PERF_SCROLL_ONLY")  # comma-separated segment names (diagnostics)
        names = set(only.split(",")) if only else None
        self._targets = [t for t in SCROLL_TARGETS if names is None or t[0] in names]
        self._open_statistics(self._next_scroll)

    def _find(self, object_name):
        return self.window.findChild(QObject, object_name)

    def _next_scroll(self):
        if not self._targets:
            QTimer.singleShot(300, self.app.quit)
            return
        name, mode, style, object_name = self._targets.pop(0)
        stats = self.handlers["statistics"]
        stats.setViewStyle(style)
        stats.setDisplayMode(mode)
        QTimer.singleShot(1500, lambda: self._scroll(name, object_name))

    def _scroll(self, name, object_name):
        view = self._find(object_name)
        if view is None:
            pt.mark("scroll_target_missing", name=name, objectName=object_name)
            QTimer.singleShot(0, self._next_scroll)
            return
        content_h = float(view.property("contentHeight") or 0)
        view_h = float(view.property("height") or 0)
        sweep = os.environ.get("ARCAEANAP_PERF_SCROLL_MODE") == "sweep"
        distance = max(0.0, content_h - view_h)
        if not sweep:
            distance = min(distance, SCROLL_MAX_PX)
        if distance <= 0:
            pt.mark("scroll_target_empty", name=name)
            QTimer.singleShot(0, self._next_scroll)
            return
        view.setProperty("contentY", 0)
        self._scroll_state = {"view": view, "name": name, "distance": distance, "t0": None, "sweep": sweep}
        label = f"scroll/{name}_sweep" if sweep else f"scroll/{name}"
        pt.frames.start(label, refresh_hz=_refresh_hz(self.window), distance_px=distance)
        if os.environ.get("ARCAEANAP_PERF_PROFILE") == "1":  # cProfile the Python calls made while scrolling
            import cProfile

            self._scroll_prof = cProfile.Profile()
            self._scroll_prof.enable()
        self._scroll_timer = QTimer(self)
        self._scroll_timer.setTimerType(Qt.TimerType.PreciseTimer)
        self._scroll_timer.setInterval(1)
        self._scroll_timer.timeout.connect(self._scroll_tick)
        self._scroll_timer.start()

    def _stop_scroll_segment(self):
        pt.frames.stop()
        prof = getattr(self, "_scroll_prof", None)
        if prof is not None:
            prof.disable()
            self._scroll_prof = None
            prof.dump_stats(os.path.join(_out_dir(), f"profile-{os.getpid()}-{self._scroll_state['name']}-scroll.prof"))

    def _scroll_tick(self):
        st = self._scroll_state
        now = time.perf_counter()
        if st["t0"] is None:
            st["t0"] = now
        if st["sweep"]:
            # Triangle wave over the whole list: each pass covers it in SWEEP_PASS_S.
            passes = (now - st["t0"]) / float(os.environ.get("ARCAEANAP_PERF_SWEEP_PASS_S", SWEEP_PASS_S))
            if passes >= SWEEP_PASSES:
                st["view"].setProperty("contentY", st["distance"] if SWEEP_PASSES % 2 else 0)
                self._scroll_timer.stop()
                self._stop_scroll_segment()
                QTimer.singleShot(500, self._next_scroll)
                return
            frac = passes % 1.0
            st["view"].setProperty("contentY", st["distance"] * (frac if int(passes) % 2 == 0 else 1.0 - frac))
            return
        y = (now - st["t0"]) * SCROLL_SPEED_PX_S
        if y >= st["distance"]:
            st["view"].setProperty("contentY", st["distance"])
            self._scroll_timer.stop()
            self._stop_scroll_segment()
            QTimer.singleShot(500, self._next_scroll)
            return
        st["view"].setProperty("contentY", y)

    # --- shutdown -------------------------------------------------------------------
    def _on_quit(self):
        if pt.frames.recording:
            pt.frames.stop()
        prof = getattr(self, "_external_prof", None)
        if prof is not None:
            prof.disable()
            self._external_prof = None
            prof.dump_stats(os.path.join(_out_dir(), f"profile-{os.getpid()}-external.prof"))
        pt.dump()


_runner: PerfScenarioRunner | None = None


def install(app, engine, window, handlers: dict) -> PerfScenarioRunner:
    """Called from main.py right after engine.load when perf is enabled."""
    global _runner
    scenario = os.environ.get("ARCAEANAP_PERF_SCENARIO", "idle")
    _runner = PerfScenarioRunner(app, engine, window, handlers, scenario)
    return _runner


def notify_mark(name: str) -> None:
    if _runner is not None:
        _runner.on_qml_mark(name)
