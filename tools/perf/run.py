"""Perf measurement driver: launches the app with instrumentation and collects results.

Examples (run from the repo, Python of the arcaea env):

    # copy the working tree to the measurement checkout outside Dropbox
    python -m tools.perf.run sync --dest C:/Users/me/src/ArcaeaNap-perf

    # startup timeline, 10 runs, dev launch
    python -m tools.perf.run run --app C:/Users/me/src/ArcaeaNap-perf \
        --data C:/Users/me/src/perf-data/2026-12-07 --out results/startup-dev \
        --scenario startup --repeat 10

    # resize via SetWindowPos on the statistics grid, with PresentMon
    python -m tools.perf.run run ... --scenario external --action resize-swp --view stats_grid --presentmon

Mouse-occupying actions (``*-drag``) refuse to run without ``--mouse-ok``; the
agent must get the user's explicit permission (with the expected duration from
``--estimate``) before every such run.
"""
from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import time

REPO = Path(__file__).resolve().parents[2]
EXTERNAL_ACTIONS = [
    "resize-swp", "move-swp", "cross-swp",
    "resize-drag", "move-drag", "cross-drag",
]
MOUSE_ACTIONS = {a for a in EXTERNAL_ACTIONS if a.endswith("-drag")}

# Durations (seconds) used both for running and for --estimate.
ACTION_SECONDS = 6.0
CROSS_DWELL_S = 1.5
CROSS_ROUNDTRIPS = 3
STARTUP_EXPECTED_S = 12.0      # launch → prewarm → quit, per run (dev)
EXTERNAL_OVERHEAD_S = 15.0     # launch, settle, close


# --- helpers -----------------------------------------------------------------------

def _commit_id(repo: Path) -> str:
    try:
        head = subprocess.run(["git", "rev-parse", "--short", "HEAD"], cwd=repo, capture_output=True, text=True).stdout.strip()
        diff = subprocess.run(["git", "diff", "HEAD"], cwd=repo, capture_output=True).stdout
        # New, not-yet-committed files (e.g. the perf modules themselves) change behaviour too.
        untracked = subprocess.run(["git", "ls-files", "--others", "--exclude-standard", "-z"],
                                   cwd=repo, capture_output=True).stdout.split(bytes(1))
        for name in sorted(n for n in untracked if n):
            f = repo / name.decode("utf-8", "replace")
            if f.is_file():
                diff += bytes(1) + name + bytes(1) + f.read_bytes()
        if diff:
            import hashlib

            return f"{head}+dirty.{hashlib.sha1(diff).hexdigest()[:8]}"
        return head
    except Exception:
        return "unknown"


def sync(dest: Path) -> None:
    """Mirror the working tree (incl. untracked tests/, native dlls) to ``dest``."""
    dest.mkdir(parents=True, exist_ok=True)
    excludes_dirs = [".git", "build", ".worktrees", "__pycache__", "perf-out", "arcaea_nap_data",
                     ".tmp_venv", ".pytest_cache", "docs", "ArcaeaNap.egg-info", ".superpowers"]
    excludes_files = ["config.ini", "config (*.ini", "native_crash.log", "client_secret.json"]
    if sys.platform == "win32":
        cmd = ["robocopy", str(REPO), str(dest), "/MIR", "/NFL", "/NDL", "/NJH", "/NP",
               "/XD", *excludes_dirs, "/XF", *excludes_files, "perf-commit.txt"]
        rc = subprocess.run(cmd).returncode
        if rc >= 8:
            raise RuntimeError(f"robocopy failed ({rc})")
    else:
        cmd = ["rsync", "-a", "--delete"]
        for d in excludes_dirs:
            cmd += ["--exclude", f"{d}/"]
        for f in excludes_files + ["perf-commit.txt"]:
            cmd += ["--exclude", f]
        subprocess.run(cmd + [f"{REPO}/", f"{dest}/"], check=True)
    (dest / "perf-commit.txt").write_text(_commit_id(REPO), encoding="utf-8")
    print(f"synced {REPO} -> {dest} ({(dest / 'perf-commit.txt').read_text()})")


def prepare_data(data_root: Path, out: Path) -> Path:
    """Fresh copy of the pristine data set for this batch."""
    src = data_root / "arcaea_nap_data"
    dst = out / "_data" / "arcaea_nap_data"
    if dst.exists():
        shutil.rmtree(dst)
    shutil.copytree(src, dst)
    return dst


def apply_config_overrides(text: str, overrides) -> str:
    """Apply ``section.key=value`` overrides to INI text (e.g. ``general.theme_mode=dark``)."""
    import configparser
    import io

    cp = configparser.ConfigParser(interpolation=None)
    cp.optionxform = str
    cp.read_string(text)
    for spec in overrides or []:
        lhs, sep, value = spec.partition("=")
        section, dot, key = lhs.strip().partition(".")
        if not sep or not dot or not section or not key:
            raise ValueError(f"config override must be section.key=value, got {spec!r}")
        if not cp.has_section(section):
            cp.add_section(section)
        cp.set(section, key, value.strip())
    buf = io.StringIO()
    cp.write(buf)
    return buf.getvalue()


def write_config(app_dir: Path, data_root: Path, data_dir: Path, backup: bool = True, overrides=None) -> None:
    template = (data_root / "config.template.ini").read_text(encoding="utf-8")
    target = app_dir / "config.ini"
    marker = "; perf-config\n"
    if backup and target.exists() and not target.read_text(encoding="utf-8").startswith(marker):
        backup = app_dir / "config.ini.perf-bak"
        if not backup.exists():
            shutil.copy2(target, backup)
    text = template.replace("{DATA}", data_dir.as_posix())
    if overrides:
        text = apply_config_overrides(text, overrides)
    target.write_text(marker + text, encoding="utf-8")


def config_target(app: Path, cwd: Path, out: Path, platform: str = sys.platform) -> tuple[Path, dict]:
    """Where the launched app reads config.ini, plus env overrides.

    The frozen macOS app reads ~/Library/Application Support/ArcaeaNap/config.ini
    (utils/user_paths.py). Point HOME at a throwaway folder so the user's real
    config and data are never touched."""
    if platform == "darwin" and app.is_file():
        home = out / "_home"
        cfg = home / "Library" / "Application Support" / "ArcaeaNap"
        cfg.mkdir(parents=True, exist_ok=True)
        return cfg, {"HOME": str(home)}
    return cwd, {}


def launch_cmd(app: Path) -> tuple[list[str], Path]:
    # The window is pinned to the primary monitor in-app (perf_scenarios); -qwindowgeometry
    # had no effect on this QML window.
    if app.is_file():
        return [str(app)], app.parent
    return [sys.executable, "main.py"], app


def wait_for(path_glob: str, folder: Path, pid: int, timeout_s: float, proc) -> Path | None:
    deadline = time.monotonic() + timeout_s
    target = folder / path_glob.format(pid=pid)
    while time.monotonic() < deadline:
        if target.exists():
            return target
        if proc.poll() is not None:
            return None
        time.sleep(0.05)
    return None


def find_app_json(out: Path, pid: int) -> Path | None:
    hits = sorted(out.glob(f"*-{pid}.json"))
    hits = [h for h in hits if not h.name.startswith(("ready-", "recording-", "crash-", "driver-"))]
    return hits[-1] if hits else None


def write_crash(out: Path, tag: str, scenario_label: str, exit_code) -> None:
    rec = {"schema": 1, "crashed": True, "exit_code": exit_code,
           "meta": {"tag": tag, "scenario": scenario_label, "time": time.strftime("%Y-%m-%d %H:%M:%S")}}
    (out / f"crash-{scenario_label.replace('/', '_')}-{int(time.time() * 1000)}.json").write_text(
        json.dumps(rec), encoding="utf-8")


# --- external actions (Windows) ----------------------------------------------------------

def _drag_lag(samples: list[dict], kind: str) -> dict:
    """How far the window trails the cursor during a drag (physical px).

    move: expected left = start left + cursor dx. resize: expected right/bottom edge
    follows the grip. Large values mean the app's GUI thread lags the modal loop."""
    if not samples:
        return {}
    c0x, c0y = samples[0]["cursor"]
    l0, t0, r0, b0 = samples[0]["rect"]
    lags = []
    for s in samples:
        cx, cy = s["cursor"]
        l, t, r, b = s["rect"]
        if kind == "move":
            lags.append(abs((l0 + (cx - c0x)) - l))
        else:
            lags.append(max(abs((r0 + (cx - c0x)) - r), abs((b0 + (cy - c0y)) - b)))
    from tools.perf.report import summarize

    stats = summarize(lags)
    return {"lag_px_p50": stats["p50"], "lag_px_p95": stats["p95"], "lag_px_max": stats["max"]}


def run_external_action(action: str, hwnd: int, view: str, resize_step_s: float = 0.008) -> list[dict]:
    """Run one window action; returns driver segments (perf_counter_ns based).

    ``data.call_done_ns`` (move-swp) becomes an extra ``@calls`` segment in merge."""
    from tools.perf import win_window as ww

    segs: list[dict] = []

    def seg(label, fn, **data):
        start = time.perf_counter_ns()
        result = None
        try:
            result = fn()
        finally:
            segs.append({"label": label, "start_ns": start, "end_ns": time.perf_counter_ns(), "data": data})
        return result

    mons = ww.monitors()
    mon = ww.monitor_of(hwnd)
    hz = ww.refresh_hz(mon)
    if action == "resize-swp":
        took = seg(f"resize/{view}", lambda: ww.resize_by_setwindowpos(hwnd, ACTION_SECONDS, resize_step_s, 300),
                   method="swp")
        segs[-1]["data"]["swp_call_ms"] = took or []
    elif action == "move-swp":
        done = seg(f"move/{view}", lambda: ww.move_by_setwindowpos(hwnd, ACTION_SECONDS, 1.0 / hz, 300),
                   method="swp", refresh_hz=hz)
        segs[-1]["data"]["call_done_ns"] = done or []
    elif action == "resize-drag":
        x, y = ww.bottom_right_grip(hwnd)
        path = ww.oscillating_path(x, y, -300, -120, ACTION_SECONDS, 0.004)  # outward: grow
        samples = seg(f"resize/{view}", lambda: ww.drag(path, hwnd=hwnd), method="drag")
        segs[-1]["data"].update(_drag_lag(samples, "resize"))
    elif action == "move-drag":
        point = ww.find_caption_point(hwnd, int(48 * (mon["scale"] if mon else 1)))
        if point is None:
            raise RuntimeError("no draggable caption point found")
        path = ww.oscillating_path(point[0], point[1], -300, 0, ACTION_SECONDS, 0.004)
        samples = seg(f"move/{view}", lambda: ww.drag(path, hwnd=hwnd), method="drag")
        segs[-1]["data"].update(_drag_lag(samples, "move"))
    elif action in ("cross-swp", "cross-drag"):
        if len(mons) < 2:
            raise RuntimeError("cross-monitor needs two monitors")
        a = next(m for m in mons if m["primary"])
        b = next(m for m in mons if not m["primary"])
        ww.center_on_monitor(hwnd, a)
        time.sleep(CROSS_DWELL_S)
        for i in range(CROSS_ROUNDTRIPS):
            for src, dst in ((a, b), (b, a)):
                label = f"cross_monitor/{view}"
                data = {"from_scale": src["scale"], "to_scale": dst["scale"], "round": i, "method": action,
                        "refresh_hz": ww.refresh_hz(dst)}
                if action == "cross-swp":
                    seg(label, lambda d=dst: (ww.center_on_monitor(hwnd, d), time.sleep(1.0)), **data)
                else:
                    cur = ww.monitor_of(hwnd)
                    point = ww.find_caption_point(hwnd, int(48 * (cur["scale"] if cur else 1)))
                    if point is None:
                        raise RuntimeError("no draggable caption point found")
                    dl, dt, dr, db = dst["work"]
                    target = ((dl + dr) // 2, dt + 200)
                    n = 60
                    path = [(point[0] + (target[0] - point[0]) * k // n, point[1] + (target[1] - point[1]) * k // n)
                            for k in range(n + 1)]
                    seg(label, lambda p=path: (ww.drag(p, step_s=0.008), time.sleep(1.0)), **data)
                time.sleep(CROSS_DWELL_S - 1.0)
    else:
        raise ValueError(action)
    return segs

def merge_external(app_json: Path, driver_segs: list[dict], pm_csv: Path | None) -> None:
    from tools.perf import presentmon

    data = json.loads(app_json.read_text(encoding="utf-8"))
    anchor_abs_ms = data["meta"]["anchor_perf_ns"] / 1e6
    all_frames = []
    base = None
    for s in data.get("segments", []):
        if s["label"] == "external/all":
            all_frames = s["frames"]
            base = s
    pm_frames = presentmon.read_frames(pm_csv) if pm_csv else []
    new_segments = [s for s in data.get("segments", []) if s["label"] != "external/all"]
    for d in driver_segs:
        start_rel = d["start_ns"] / 1e6 - anchor_abs_ms
        end_rel = d["end_ns"] / 1e6 - anchor_abs_ms
        frames = [f for f in all_frames if start_rel <= f["swap_ms"] <= end_rel]
        seg_data = dict(base["data"]) if base else {}
        seg_data.update(d["data"])
        if d["label"].startswith("cross_monitor/") and frames:
            # time from the move to the first frame rendered for the new DPR
            seg_data["response_ms"] = frames[0]["swap_ms"] - start_rel
        calls = seg_data.pop("call_done_ns", None)
        new_segments.append({"label": d["label"], "start_ms": start_rel, "end_ms": end_rel, "data": seg_data, "frames": frames})
        if calls:
            kind, _, name = d["label"].partition("/")
            rel = [c / 1e6 - anchor_abs_ms for c in calls]
            new_segments.append({"label": f"{kind}/{name}@calls", "start_ms": start_rel, "end_ms": end_rel,
                                 "data": seg_data, "frames": [{"sync_ms": r, "swap_ms": r} for r in rel]})
        if pm_frames:
            kind, _, name = d["label"].partition("/")
            new_segments.append({
                "label": f"{kind}/{name}@presentmon", "start_ms": start_rel, "end_ms": end_rel, "data": seg_data,
                "frames": presentmon.to_segment_frames(pm_frames, start_rel + anchor_abs_ms, end_rel + anchor_abs_ms, anchor_abs_ms),
            })
    data["segments"] = new_segments
    data["driver"] = {
        "segments": driver_segs,
        "presentmon_csv": str(pm_csv) if pm_csv else None,
        "external_all_frames": len(all_frames),
        "presentmon_frames": len(pm_frames),
    }
    app_json.write_text(json.dumps(data, ensure_ascii=False, indent=1), encoding="utf-8")


# --- main run loop ------------------------------------------------------------------------

def estimate_seconds(args) -> float:
    if args.scenario == "startup":
        return args.repeat * STARTUP_EXPECTED_S
    if args.scenario == "external":
        if args.action.startswith("cross"):
            body = CROSS_DWELL_S + CROSS_ROUNDTRIPS * 2 * CROSS_DWELL_S
        else:
            body = ACTION_SECONDS
        return args.repeat * (body + EXTERNAL_OVERHEAD_S)
    if args.scenario == "geometry":
        return args.repeat * (ACTION_SECONDS + EXTERNAL_OVERHEAD_S)
    if args.scenario == "transition":
        return 25 + args.repeat * 16 * 1.2
    if args.scenario == "scroll":
        return 30 + 3 * 8
    return 30


def run(args) -> int:
    app = Path(args.app).resolve()
    out = Path(args.out).resolve()
    out.mkdir(parents=True, exist_ok=True)
    data_root = Path(args.data).resolve()
    if args.scenario == "external" and args.action in MOUSE_ACTIONS and not args.mouse_ok:
        print(f"'{args.action}' occupies the mouse: rerun with --mouse-ok after the user explicitly allowed it "
              f"(estimated {estimate_seconds(args):.0f}s).")
        return 2
    data_dir = prepare_data(data_root, out)
    cmd, cwd = launch_cmd(app)
    cfg_dir, env_extra = config_target(app, cwd, out)
    write_config(cfg_dir, data_root, data_dir, overrides=args.set)  # backs up a non-perf config.ini once
    commit = (cwd / "perf-commit.txt").read_text(encoding="utf-8").strip() if (cwd / "perf-commit.txt").exists() else _commit_id(REPO)

    if sys.platform == "win32":
        from tools.perf import win_window as ww

        ww.set_dpi_aware()

    if args.scenario == "geometry":
        # In-app setGeometry sweep (macOS path); --action resize-*/move-* picks the kind.
        geometry_action = args.action.split("-")[0]
        if geometry_action not in ("resize", "move"):
            print("--scenario geometry takes a resize-* or move-* --action")
            return 2
    tag = args.tag or (f"{args.scenario}-{args.action.split('-')[0]}-{args.view}" if args.scenario == "geometry"
                       else f"{args.scenario}-{args.action}-{args.view}" if args.scenario == "external" else args.scenario)
    failures = 0
    for i in range(args.repeat):
        # The app saves settings while it runs (sort mode, view style...): reset them so
        # every repeat starts from the same config, not the previous run's.
        write_config(cfg_dir, data_root, data_dir, backup=False, overrides=args.set)
        if args.cold:
            from tools.perf import cold

            try:
                print(f"run {i}: cold -> {cold.drop_caches()}")
            except cold.ColdError as exc:
                print(f"run {i}: {exc}; stopping (a warm run would be mislabelled as cold)")
                return 1
        env = dict(os.environ)
        env.update({
            "ARCAEANAP_PERF": "1",
            "ARCAEANAP_PERF_OUT": str(out),
            "ARCAEANAP_PERF_SCENARIO": args.scenario,
            "ARCAEANAP_PERF_TAG": tag,
            "ARCAEANAP_PERF_COMMIT": commit,
            "ARCAEANAP_PERF_VIEW": args.view,
            "ARCAEANAP_PERF_ACTION": args.action.split("-")[0],
            "ARCAEANAP_PERF_REPEAT": str(args.transition_repeat),
            "ARCAEANAP_PERF_LAUNCH_NS": str(time.time_ns()),
        })
        env.update(env_extra)
        if args.msaa is not None:
            env["ARCAEANAP_PERF_MSAA"] = str(args.msaa)
        if args.cross_interact:
            env["ARCAEANAP_PERF_CROSS_INTERACT"] = "1"
        if args.profile:
            env["ARCAEANAP_PERF_PROFILE"] = "1"
        if args.profile_after:
            env["ARCAEANAP_PERF_PROFILE_AFTER"] = "1"
        if args.capture_screen:
            env["ARCAEANAP_PERF_CAPTURE_SCREEN"] = args.capture_screen
        log = open(out / f"log-{tag}-{i}.txt", "w", encoding="utf-8")
        proc = subprocess.Popen(cmd, cwd=cwd, env=env, stdout=log, stderr=subprocess.STDOUT)
        pm_proc = pm_csv = None
        label = tag
        driver_segs: list[dict] = []
        try:
            if args.presentmon and sys.platform == "win32":
                from tools.perf import presentmon

                pm_csv = out / f"presentmon-{tag}-{proc.pid}.csv"
                pm_proc = presentmon.start(proc.pid, pm_csv)
                if pm_proc is None:
                    print("PresentMon executable not found; continuing without it")
                    pm_csv = None
            if args.scenario == "external":
                if wait_for("recording-{pid}.json", out, proc.pid, 90, proc) is None:
                    raise RuntimeError("app did not become ready")
                hwnd = ww.find_main_window(proc.pid)
                if hwnd is None:
                    raise RuntimeError("main window not found")
                time.sleep(1.0)
                kind = {"resize": "resize", "move": "move", "cross": "cross_monitor"}[args.action.split("-")[0]]
                label = f"{kind}/{args.view}"
                driver_segs = run_external_action(args.action, hwnd, args.view)
                time.sleep(0.5)
                if proc.poll() is not None:
                    raise RuntimeError("app exited during the action")
                ww.close(hwnd)
            rc = proc.wait(timeout=args.timeout)
        except Exception as exc:  # noqa: BLE001
            print(f"run {i}: {exc}")
            rc = proc.poll()
            if rc is None:
                proc.kill()
                rc = proc.wait()
        finally:
            log.close()
            if pm_proc is not None:
                try:
                    pm_proc.wait(timeout=15)
                except subprocess.TimeoutExpired:
                    pm_proc.kill()
        app_json = find_app_json(out, proc.pid)
        if rc != 0 and app_json is not None:
            # Data was dumped before the failure: a crash while quitting, not a failed run.
            rec = json.loads(app_json.read_text(encoding="utf-8"))
            rec["exit_code"] = rc
            app_json.write_text(json.dumps(rec), encoding="utf-8")
            print(f"run {i}: exit {rc} after dumping data (crash on exit)")
            rc = 0
        if rc != 0 or app_json is None:
            failures += 1
            write_crash(out, tag, label, rc)
            print(f"run {i}: exit {rc}, recorded as crash")
            continue
        if args.scenario == "external":
            merge_external(app_json, driver_segs, pm_csv)
        print(f"run {i}: ok -> {app_json.name}")
    return 1 if failures else 0


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="ArcaeaNap perf driver")
    sub = parser.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("sync")
    s.add_argument("--dest", required=True)
    r = sub.add_parser("run")
    r.add_argument("--app", required=True, help="dir with main.py (dev) or ArcaeaNap.exe")
    r.add_argument("--data", required=True, help="perf-data/<date> dir with arcaea_nap_data and config.template.ini")
    r.add_argument("--out", required=True)
    r.add_argument("--scenario", required=True, choices=["startup", "external", "geometry", "transition", "scroll", "idle_frames", "capture",
                                                         "content_resize"])
    r.add_argument("--action", choices=EXTERNAL_ACTIONS, default="resize-swp")
    r.add_argument("--view", default="home", choices=["home", "stats_song", "stats_pack", "stats_grid",
                                                     "stats_chart", "stats_song_grid", "stats_pack_grid"])
    r.add_argument("--repeat", type=int, default=1)
    r.add_argument("--transition-repeat", type=int, default=3)
    r.add_argument("--presentmon", action="store_true")
    r.add_argument("--mouse-ok", action="store_true")
    r.add_argument("--msaa", type=int, default=None, help="override MSAA samples (perf experiments)")
    r.add_argument("--cross-interact", action="store_true",
                   help="external: switch selection/tab right after each DPR change")
    r.add_argument("--profile", action="store_true",
                   help="transition: cProfile each step's slot calls into profile-<pid>-<n>-<step>.prof")
    r.add_argument("--profile-after", action="store_true",
                   help="transition: cProfile from slot return until the step settles (Python called back "
                        "from QML during the fade) into profile-<pid>-<n>-<step>-after.prof")
    r.add_argument("--capture-screen", choices=["secondary"], default=None,
                   help="capture: move the window to the non-primary monitor first")
    r.add_argument("--set", action="append", default=[], metavar="SECTION.KEY=VALUE",
                   help="override a config.template.ini value (repeatable), e.g. general.theme_mode=dark")
    r.add_argument("--cold", action="store_true",
                   help="drop the OS file cache before every launch (needs the one-time admin setup in tools/perf/cold.py)")
    r.add_argument("--tag", default=None)
    r.add_argument("--timeout", type=float, default=120)
    r.add_argument("--estimate", action="store_true", help="print the expected duration and exit")
    args = parser.parse_args(argv)
    if args.cmd == "sync":
        sync(Path(args.dest))
        return 0
    if args.estimate:
        print(f"{estimate_seconds(args):.0f}")
        return 0
    return run(args)


if __name__ == "__main__":
    raise SystemExit(main())
