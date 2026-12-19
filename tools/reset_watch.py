"""Measure when Arcaea Online resets its yearly play counts. Developer tool, not part of the app build.

    python tools/reset_watch.py --page 1 --difficulty FTR --minutes 30
    python tools/reset_watch.py --page 1 --difficulty FTR --until 2027-01-01T21:00+09:00

Reads one score page over and over and appends what it saw to a JSONL file. It never opens
user_scores.db and records no account data. Do not play the charts on that page while it runs.
"""
from __future__ import annotations

import argparse
import ctypes
import json
import sys
import threading
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import services.browser_bootstrap  # noqa: F401  points Playwright at the browsers the app installed
from utils.score_response_log import Observation
from utils.web_arcaeaonline import VUE_COMPONENT_SELECTOR, ArcaeaOnline

KST = timezone(timedelta(hours=9))
CANDIDATE_HOURS_KST = (0, 1, 9)          # midnight in KST, in UTC+8 and in UTC
NEAR_CANDIDATE = timedelta(minutes=15)
MIN_TRACKED_CHARTS = 5
CONFIRM_IN_A_ROW = 3
ERRORS_BEFORE_ALERT = 3
ERRORS_BEFORE_STOP = 5       # do not keep reloading a site that is not answering
DIFFICULTIES = ("PST", "PRS", "FTR", "BYD", "ETR")
CHART_KEYS = ("song_id", "time_played", "yearly_play_count")
SCORES_URL = "https://arcaea.lowiro.com/en/profile/scores?page={page}"


def interval_seconds(now: datetime) -> int:
    """One minute around the likely reset times, five minutes otherwise."""
    local = now.astimezone(KST)
    for hour in CANDIDATE_HOURS_KST:
        for day in (-1, 0, 1):
            candidate = local.replace(hour=hour, minute=0, second=0, microsecond=0) + timedelta(days=day)
            if abs(local - candidate) <= NEAR_CANDIDATE:
                return 60
    return 300


def to_record(scores: list[dict], observation: Observation, requested_at: int,
              page: int, difficulty: str) -> dict:
    """Only what the measurement needs. A missing count stays missing: it differs from null and 0."""
    return {
        "requested_at": requested_at,
        "received_at": observation.at,
        "exact": observation.exact,
        "page": page,
        "difficulty": difficulty,
        "charts": [{k: s[k] for k in CHART_KEYS if k in s} for s in scores],
    }


def tracked_songs(record: dict) -> set[str]:
    return {c["song_id"] for c in record["charts"] if (c.get("yearly_play_count") or 0) >= 1}


def _is_empty(record: dict, tracked: set[str]) -> bool:
    """Every tracked chart is on the page and reads 0 or null."""
    seen = {c["song_id"]: c for c in record["charts"]}
    return all(
        song in seen and "yearly_play_count" in seen[song] and not seen[song]["yearly_play_count"]
        for song in tracked
    )


def is_reset_confirmed(records: list[dict]) -> bool:
    """``records``: reads of the watched page, oldest first. The first one defines what is tracked."""
    if len(records) <= CONFIRM_IN_A_ROW:
        return False
    tracked = tracked_songs(records[0])
    return bool(tracked) and all(_is_empty(r, tracked) for r in records[-CONFIRM_IN_A_ROW:])


def alert(message: str) -> None:
    print(f"!! {message}", flush=True)
    if sys.platform != "win32":
        return
    import winsound
    winsound.MessageBeep(winsound.MB_ICONHAND)
    threading.Thread(
        target=lambda: ctypes.windll.user32.MessageBoxW(None, message, "ArcaeaNap reset watch", 0x40030),
        daemon=True,
    ).start()


def keep_awake(on: bool) -> None:
    if sys.platform == "win32":
        ES_CONTINUOUS, ES_SYSTEM_REQUIRED = 0x80000000, 0x00000001
        ctypes.windll.kernel32.SetThreadExecutionState(
            ctypes.c_uint(ES_CONTINUOUS | (ES_SYSTEM_REQUIRED if on else 0)))


class ResetWatcher(ArcaeaOnline):
    """Reuses the app's browser and login. ``start()`` and ``save_data()`` are never called."""

    def _load_pin_updates_from_db(self):
        pass   # the only place __init__ would open user_scores.db

    def open_session(self, page: int) -> None:
        self.status.is_running = True      # login() polls while this is set
        self._browser_closed = False
        self.initialize_browser({"width": 600, "height": 1000})
        self.setup_browser_listeners()
        self.login(SCORES_URL.format(page=page))

    def _page_state(self) -> dict:
        return self.page.evaluate(
            """(selector) => {
                const el = document.querySelector(selector), vue = el && el.__vue__;
                return vue ? {scores: vue.userScores || [], difficulty: vue.selectedDifficulty} : {scores: []};
            }""", VUE_COMPONENT_SELECTOR)

    def _wait_for_scores(self, difficulty: int | None = None, timeout: float = 30) -> dict:
        deadline = time.time() + timeout
        while time.time() < deadline:
            state = self._page_state()
            # int(): the site has used both numbers and strings for the selected difficulty
            if state["scores"] and (difficulty is None or int(state["difficulty"]) == difficulty):
                return state
            self.page.wait_for_timeout(250)
        raise TimeoutError("the score list did not load (logged out?)")

    def read(self, page: int, difficulty: str) -> dict:
        requested_at = int(time.time() * 1000)
        wanted = DIFFICULTIES.index(difficulty)
        self.page.goto(SCORES_URL.format(page=page))
        state = self._wait_for_scores()
        if int(state["difficulty"]) != wanted:
            selector = self.page.locator(".difficulty-selector").filter(has_text=difficulty).first
            selector.click()
            state = self._wait_for_scores(wanted)
        self.page.wait_for_timeout(500)    # let the response handler finish reading the body
        scores = self._page_state()["scores"] or state["scores"]
        observation = self.score_responses.observe(scores, int(time.time() * 1000))
        return to_record(scores, observation, requested_at, page, difficulty)


def watch(watcher, page: int, difficulty: str, until: datetime, out_path: Path) -> int:
    records: list[dict] = []
    errors = 0
    with out_path.open("a", encoding="utf-8") as out:
        def read(diff: str) -> dict:
            record = watcher.read(page if diff == difficulty else 1, diff)
            out.write(json.dumps(record, ensure_ascii=False) + "\n")
            out.flush()
            return record

        while datetime.now(timezone.utc) < until:
            started = time.time()
            try:
                record = read(difficulty)
                errors = 0
                records.append(record)
                tracked = tracked_songs(records[0])
                if len(records) == 1 and len(tracked) < MIN_TRACKED_CHARTS:
                    print(f"Only {len(tracked)} charts on this page were played this year; "
                          f"at least {MIN_TRACKED_CHARTS} are needed. Choose another page.")
                    return 2
                left = sum(1 for c in record["charts"]
                           if c["song_id"] in tracked and (c.get("yearly_play_count") or 0) >= 1)
                at = datetime.fromtimestamp(record["received_at"] / 1000, KST)
                print(f"{at:%m-%d %H:%M:%S} KST  exact={record['exact']}  "
                      f"charts={len(record['charts'])}  still counted={left}/{len(tracked)}", flush=True)
                if is_reset_confirmed(records):
                    other = next(d for d in ("FTR", "PRS") if d != difficulty)
                    read(other)
                    print(f"Reset confirmed. The last line of the log is the {other} cross-check.")
                    return 0
            except Exception as e:
                errors += 1
                print(f"read failed ({errors} in a row): {type(e).__name__}: {e}", flush=True)
                if errors == ERRORS_BEFORE_ALERT:
                    alert("Arcaea Online could not be read 3 times in a row. "
                          "Check the browser window (login, network).")
                if errors >= ERRORS_BEFORE_STOP:
                    alert(f"Stopped after {errors} failed reads. Fix the cause, then start again.")
                    return 3
            wait = interval_seconds(datetime.now(timezone.utc)) if not errors else min(30 * 2 ** errors, 300)
            pause = max(0, wait - (time.time() - started))
            # No sleeping up to the end: an early wake-up there would read once more, right after the last one.
            if pause >= (until - datetime.now(timezone.utc)).total_seconds():
                break
            time.sleep(pause)
    print("Time is up.")
    return 0


def parse_args(argv=None):
    parser = argparse.ArgumentParser(description="Measure the Arcaea Online yearly reset time.")
    parser.add_argument("--page", type=int, required=True)
    parser.add_argument("--difficulty", choices=DIFFICULTIES, required=True)
    end = parser.add_mutually_exclusive_group()
    end.add_argument("--minutes", type=float, default=30)
    end.add_argument("--until", type=datetime.fromisoformat, help="ISO 8601 with offset")
    parser.add_argument("--out", type=Path, default=Path.home() / "arcaeanap_reset_watch")
    args = parser.parse_args(argv)
    if args.until and args.until.tzinfo is None:
        parser.error("--until needs a time zone offset, e.g. 2027-01-01T21:00+09:00")
    return args


def main(argv=None) -> int:
    args = parse_args(argv)
    until = args.until or datetime.now(timezone.utc) + timedelta(minutes=args.minutes)
    args.out.mkdir(parents=True, exist_ok=True)
    out_path = args.out / f"{datetime.now(KST):%Y%m%d-%H%M%S}.jsonl"
    print(f"Writing to {out_path}")

    from PyQt6.QtCore import QCoreApplication
    app = QCoreApplication.instance() or QCoreApplication([])   # noqa: F841  translate() needs it
    watcher = ResetWatcher()
    keep_awake(True)
    try:
        watcher.open_session(args.page)
        return watch(watcher, args.page, args.difficulty, until, out_path)
    except KeyboardInterrupt:
        return 130
    finally:
        keep_awake(False)
        watcher.stop()


if __name__ == "__main__":
    sys.exit(main())
