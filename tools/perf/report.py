"""Summarize perf JSON runs and judge them against the roadmap targets.

Usage:
    python -m tools.perf.report <results_dir> [--baseline-startup-ms N] [--compare <before_dir>]

Targets (roadmap section 2). ``period`` is one refresh cycle of the monitor the
window was on, from the run's own screen metadata.

| kind          | ideal                                      | pass                                   |
|---------------|--------------------------------------------|----------------------------------------|
| resize        | p95 <= period                              | p95 <= 16.7 and max <= 50              |
| move          | p99 <= period                              | p95 <= period                          |
| cross_monitor | max <= 100, no crash                       | max <= 250, no crash                   |
| transition    | response <= 100 and max <= 2 * period      | response <= 200 and max <= 50          |
| startup       | home_complete p50 <= 1000                  | <= 70% of baseline                     |
| scroll        | p95 <= period                              | p95 <= 16.7                            |
"""
from __future__ import annotations

import argparse
import json
from pathlib import Path

PASS_FRAME_MS = 16.7
# Order of the startup timeline. Python start ≈ perf_trace import (t=0) — see
# meta.process_created_ms for the OS-level process creation before that.
STARTUP_MARKS = [
    "imports_done",
    "qt_app_created",
    "fonts_registered",
    "fonts_ready",
    "dwrite_prewarm_done",  # background thread (utils/font_prewarm.py)
    "qt_font_db_populated",  # background thread (utils/font_prewarm.py)
    "gpu_prewarm_done",  # background thread (utils/gpu_prewarm.py)
    "app_modules_imported",
    "context_base_ready",
    "h_analysis",
    "h_stats",
    "h_statistics",
    "h_profile",
    "h_settings",
    "handlers_ready",
    "home_qml_completed",
    "main_qml_completed",
    "bridge_attached",
    "engine_loaded",
    "first_frame",
    "home_complete",
    "event_loop_idle",
    "browser_check_done",  # idle waits for both this and event_loop_idle
    "idle",
    "prewarm_done",
]


# --- statistics ---------------------------------------------------------------

def _percentile(sorted_vals: list[float], q: float) -> float:
    if len(sorted_vals) == 1:
        return float(sorted_vals[0])
    pos = (len(sorted_vals) - 1) * q
    lo = int(pos)
    hi = min(lo + 1, len(sorted_vals) - 1)
    return sorted_vals[lo] + (sorted_vals[hi] - sorted_vals[lo]) * (pos - lo)


def summarize(values) -> dict:
    vals = sorted(float(v) for v in values)
    if not vals:
        return {"n": 0, "p50": None, "p95": None, "p99": None, "max": None}
    return {
        "n": len(vals),
        "p50": _percentile(vals, 0.50),
        "p95": _percentile(vals, 0.95),
        "p99": _percentile(vals, 0.99),
        "max": vals[-1],
    }


def frame_intervals(segment: dict) -> list[float]:
    swaps = [f["swap_ms"] for f in segment.get("frames", [])]
    return [b - a for a, b in zip(swaps, swaps[1:])]


def period_ms(refresh_hz: float) -> float:
    return 1000.0 / refresh_hz


# --- verdicts -----------------------------------------------------------------

def _le(value, limit) -> bool:
    return value is not None and value <= limit


def judge(kind: str, stats: dict, period: float, **extra) -> str:
    if kind == "resize":
        if _le(stats.get("p95"), period):
            return "ideal"
        return "pass" if _le(stats.get("p95"), PASS_FRAME_MS) and _le(stats.get("max"), 50) else "fail"
    if kind == "move":
        if _le(stats.get("p99"), period):
            return "ideal"
        return "pass" if _le(stats.get("p95"), period) else "fail"
    if kind == "cross_monitor":
        if extra.get("crashes", 0):
            return "fail"
        if _le(stats.get("max"), 100):
            return "ideal"
        return "pass" if _le(stats.get("max"), 250) else "fail"
    if kind == "transition":
        # The completed new screen starting to show; falls back to the first new frame.
        resp = extra.get("content_ms") if extra.get("content_ms") is not None else extra.get("response_ms")
        if _le(resp, 100) and _le(stats.get("max"), 2 * period):
            return "ideal"
        return "pass" if _le(resp, 200) and _le(stats.get("max"), 50) else "fail"
    if kind == "startup":
        if _le(stats.get("p50"), 1000):
            return "ideal"
        baseline = extra.get("baseline_ms")
        if baseline is None:
            return "n/a"
        return "pass" if _le(stats.get("p50"), 0.7 * baseline) else "fail"
    if kind == "scroll":
        if _le(stats.get("p95"), period):
            return "ideal"
        return "pass" if _le(stats.get("p95"), PASS_FRAME_MS) else "fail"
    return "n/a"


# --- loading ------------------------------------------------------------------

def load_runs(directory) -> list[dict]:
    runs = []
    for path in sorted(Path(directory).glob("*.json")):
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            continue
        if isinstance(data, dict) and data.get("schema"):
            data["_path"] = str(path)
            runs.append(data)
    return runs


def _segment_refresh(run: dict, segment: dict) -> float:
    hz = (segment.get("data") or {}).get("refresh_hz")
    if hz:
        return float(hz)
    meta = run.get("meta", {})
    screens = meta.get("screens") or []
    windows = meta.get("windows") or []
    name = windows[0].get("screen") if windows else None
    for s in screens:
        if s.get("name") == name and s.get("refresh_hz"):
            return float(s["refresh_hz"])
    for s in screens:
        if s.get("primary") and s.get("refresh_hz"):
            return float(s["refresh_hz"])
    return 60.0


def crash_counts(runs) -> dict[str, int]:
    counts: dict[str, int] = {}
    for run in runs:
        if run.get("crashed"):
            key = run.get("meta", {}).get("scenario") or run.get("meta", {}).get("tag", "?")
            counts[key] = counts.get(key, 0) + 1
    return counts


def startup_table(runs) -> dict[str, dict]:
    per_mark: dict[str, list[float]] = {m: [] for m in STARTUP_MARKS}
    for run in runs:
        if run.get("crashed"):
            continue
        origin = run.get("meta", {}).get("process_created_ms")
        if origin is None:
            continue
        for m in run.get("marks", []):
            if m["name"] in per_mark:
                per_mark[m["name"]].append(m["t_ms"] - origin)
    return {name: summarize(vals) for name, vals in per_mark.items() if vals}


def segment_rows(runs, baseline_startup_ms: float | None = None) -> list[dict]:
    grouped: dict[str, dict] = {}
    for run in runs:
        for seg in run.get("segments", []):
            g = grouped.setdefault(seg["label"], {"intervals": [], "periods": [], "responses": [], "contents": [], "lags": []})
            g["intervals"].extend(frame_intervals(seg))
            g["periods"].append(period_ms(_segment_refresh(run, seg)))
            resp = (seg.get("data") or {}).get("response_ms")
            if resp is not None:
                g["responses"].append(resp)
            content = (seg.get("data") or {}).get("content_ms")
            if content is not None:
                g["contents"].append(content)
            lag = (seg.get("data") or {}).get("lag_px_p95")
            if lag is not None:
                g["lags"].append(lag)
    crashes = crash_counts(runs)
    for label in crashes:
        # a crashed run leaves no segments; keep a row so the crash is visible
        grouped.setdefault(label, {"intervals": [], "periods": [], "responses": [], "contents": [], "lags": []})
    rows = []
    for label, g in grouped.items():
        kind, _, name = label.partition("/")
        stats = summarize(g["intervals"])
        period = min(g["periods"]) if g["periods"] else period_ms(60.0)
        extra = {"crashes": crashes.get(label, 0)}
        if g["responses"]:
            extra["response_ms"] = summarize(g["responses"])["p50"]
        if g["contents"]:
            extra["content_ms"] = summarize(g["contents"])["p50"]
        if g["lags"]:
            extra["drag_lag_px_p95"] = max(g["lags"])
        rows.append(
            {
                "label": label,
                "kind": kind,
                "name": name,
                "period_ms": period,
                "stats": stats,
                "extra": extra,
                # e.g. a moved window needs no new frame: nothing to judge.
                "verdict": (
                    judge(kind, stats, period, **extra) if stats["n"]
                    else "fail" if extra["crashes"] else "n/a (no frames)"
                ),
            }
        )
    return rows


# --- rendering ----------------------------------------------------------------

def _fmt(v) -> str:
    if v is None:
        return "-"
    return f"{v:.1f}" if isinstance(v, float) else str(v)


def _env_lines(runs) -> list[str]:
    real = [r for r in runs if not r.get("crashed")]
    if not real:
        return []
    meta = real[0].get("meta", {})
    screens = ", ".join(
        f"{s.get('name')} {s.get('logical')} x{s.get('dpr')} {_fmt(s.get('refresh_hz'))}Hz"
        + (" (primary)" if s.get("primary") else "")
        for s in meta.get("screens", [])
    )
    # data was recorded, then the process failed while quitting (exit code kept in the run file)
    exit_crashes = sum(1 for r in real if r.get("exit_code"))
    apis = {w.get("graphics_api") for r in real for w in r.get("meta", {}).get("windows", []) if w.get("graphics_api")}
    return [
        f"- OS: {meta.get('os')} · Python {meta.get('python')} · Qt {meta.get('qt')} / PyQt {meta.get('pyqt')}",
        f"- Commit: {meta.get('commit')} · frozen: {meta.get('frozen')} · MSAA: {meta.get('msaa_samples')}"
        f" · RHI: {', '.join(sorted(apis)) or '-'}",
        f"- Screens: {screens or '-'}",
        f"- Runs: {len(runs)} (crashed {len(runs) - len(real)}, crashed on exit {exit_crashes})",
    ]


def render_markdown(runs, baseline_startup_ms: float | None = None) -> str:
    lines = ["# Perf summary", "", *_env_lines(runs), ""]
    startup = startup_table(runs)
    if startup:
        lines += ["## Startup (ms from process creation)", "", "| mark | n | p50 | p95 | max |", "|---|---|---|---|---|"]
        for name in STARTUP_MARKS:
            if name in startup:
                s = startup[name]
                lines.append(f"| {name} | {s['n']} | {_fmt(s['p50'])} | {_fmt(s['p95'])} | {_fmt(s['max'])} |")
        home = startup.get("home_complete")
        if home:
            verdict = judge("startup", home, period=0, baseline_ms=baseline_startup_ms)
            lines += ["", f"home_complete verdict: **{verdict}**"]
        lines.append("")
    rows = segment_rows(runs)
    if rows:
        lines += [
            "## Frames (ms between swaps)",
            "",
            "| kind | name | period | n | p50 | p95 | p99 | max | response p50 | content p50 | drag lag p95 px | crashes | verdict |",
            "|---|---|---|---|---|---|---|---|---|---|---|---|",
        ]
        for r in sorted(rows, key=lambda r: r["label"]):
            s = r["stats"]
            lines.append(
                f"| {r['kind']} | {r['name']} | {_fmt(r['period_ms'])} | {s['n']} | {_fmt(s['p50'])} | {_fmt(s['p95'])}"
                f" | {_fmt(s['p99'])} | {_fmt(s['max'])} | {_fmt(r['extra'].get('response_ms'))}"
                f" | {_fmt(r['extra'].get('content_ms'))} | {_fmt(r['extra'].get('drag_lag_px_p95'))}"
                f" | {r['extra'].get('crashes', 0)} | {r['verdict']} |"
            )
        lines.append("")
    return "\n".join(lines)


def render_compare(before, after) -> str:
    b_rows = {r["label"]: r for r in segment_rows(before)}
    a_rows = {r["label"]: r for r in segment_rows(after)}
    lines = [
        "# Perf compare (before → after)",
        "",
        "| label | p95 | max | response p50 | verdict |",
        "|---|---|---|---|---|",
    ]
    for label in sorted(set(b_rows) | set(a_rows)):
        b, a = b_rows.get(label), a_rows.get(label)

        def pair(getter):
            return f"{_fmt(getter(b)) if b else '-'} → {_fmt(getter(a)) if a else '-'}"

        lines.append(
            f"| {label} | {pair(lambda r: r['stats']['p95'])} | {pair(lambda r: r['stats']['max'])}"
            f" | {pair(lambda r: r['extra'].get('response_ms'))} | {pair(lambda r: r['verdict'])} |"
        )
    bs, as_ = startup_table(before).get("home_complete"), startup_table(after).get("home_complete")
    if bs or as_:
        lines += ["", f"startup home_complete p50: {_fmt(bs and bs['p50'])} → {_fmt(as_ and as_['p50'])}"]
    return "\n".join(lines)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("results_dir")
    parser.add_argument("--baseline-startup-ms", type=float, default=None)
    parser.add_argument("--compare", help="results dir of the 'before' run set")
    args = parser.parse_args(argv)
    runs = load_runs(args.results_dir)
    if args.compare:
        text = render_compare(load_runs(args.compare), runs)
    else:
        text = render_markdown(runs, args.baseline_startup_ms)
    print(text)
    out = Path(args.results_dir) / ("compare.md" if args.compare else "summary.md")
    out.write_text(text + "\n", encoding="utf-8")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
