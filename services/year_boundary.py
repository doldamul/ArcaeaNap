"""Which year does a "plays this year" value from Arcaea Online belong to?

The server resets its yearly counter at an unknown moment around Jan 1st and never says which year a
value belongs to. Inside a window around New Year a value is therefore assigned to a year only when a
page proves it; otherwise it waits in ``year_boundary_pending``. Nothing here guesses.

All times are epoch milliseconds (UTC). The caller passes the clock in, except ``current_count_year``.
"""
from __future__ import annotations

import sqlite3
import time
from dataclasses import dataclass
from datetime import datetime, timezone
from enum import Enum

# Evidence thresholds. One odd chart (a transient server error) must never decide a page.
AFTER_MIN_CHARTS = 2
BEFORE_MIN_PREV_COUNT = 3
BEFORE_MIN_CHARTS = 3
BEFORE_MIN_COUNT_SUM = 20


def _utc_ms(*args: int) -> int:
    return int(datetime(*args, tzinfo=timezone.utc).timestamp() * 1000)


def utc_year(ms: int) -> int:
    return datetime.fromtimestamp(ms / 1000, tz=timezone.utc).year


@dataclass(frozen=True)
class BoundaryWindow:
    """``watch_start <= t < hold_end`` surrounds the reset that begins ``year``."""
    year: int
    watch_start: int   # evidence of a reset is accepted from here; without it the old year still holds
    hold_start: int    # from here on nothing is assigned without evidence
    hold_end: int      # from here on it is the new year for everyone


@dataclass(frozen=True)
class Bounds:
    """What is known about the reset moment itself."""
    lower: int | None = None      # up to here: before the reset
    upper: int | None = None      # from here on: after the reset
    contradicted: bool = False


class Verdict(Enum):
    BEFORE = "before"
    AFTER = "after"
    UNKNOWN = "unknown"


@dataclass(frozen=True)
class ChartEvidence:
    time_played: int
    server_count: int | None
    has_count_field: bool
    prev_count: int      # count stored for the previous year, 0 if none
    comparable: bool     # prev_count belongs to the same account and is known to be that year's


def window_of_year(year: int) -> BoundaryWindow:
    return BoundaryWindow(
        year=year,
        watch_start=_utc_ms(year - 1, 12, 31, 10, 0),
        hold_start=_utc_ms(year - 1, 12, 31, 14, 50),
        hold_end=_utc_ms(year, 1, 1, 12, 0),
    )


def window_at(ms: int) -> BoundaryWindow | None:
    year = utc_year(ms)
    for candidate in (year, year + 1):
        window = window_of_year(candidate)
        if window.watch_start <= ms < window.hold_end:
            return window
    return None


def classify_page(charts: list[ChartEvidence], window: BoundaryWindow) -> Verdict:
    """Decide from one server response whether it was produced before or after the reset."""
    previous_year_start = window_of_year(window.year - 1).hold_end
    after = before = before_sum = 0
    for chart in charts:
        if not chart.has_count_field:
            continue
        count = chart.server_count or 0
        shrank = chart.comparable and count < chart.prev_count
        # Played during the previous year, yet "0 plays this year".
        emptied = count == 0 and previous_year_start <= chart.time_played < window.watch_start
        if shrank or emptied:
            after += 1
        elif chart.comparable and chart.prev_count >= BEFORE_MIN_PREV_COUNT:
            before += 1
            before_sum += count
    if after >= AFTER_MIN_CHARTS:
        return Verdict.AFTER
    if after == 0 and before >= BEFORE_MIN_CHARTS and before_sum >= BEFORE_MIN_COUNT_SUM:
        return Verdict.BEFORE
    return Verdict.UNKNOWN


def narrow(bounds: Bounds, verdict: Verdict, at: int, exact: bool) -> Bounds:
    """Tighten the bounds with one judged response. They never widen; a contradiction is permanent."""
    if bounds.contradicted:
        return bounds
    lower, upper = bounds.lower, bounds.upper
    if verdict is Verdict.AFTER:
        upper = at if upper is None else min(upper, at)
    elif verdict is Verdict.BEFORE and exact:
        # An inexact time is later than the real one, so it cannot serve as a lower bound.
        lower = at if lower is None else max(lower, at)
    if lower is not None and upper is not None and lower >= upper:
        return Bounds(None, None, True)
    return Bounds(lower, upper, False)


def observation_year(window: BoundaryWindow, at: int, exact: bool,
                     verdict: Verdict, bounds: Bounds) -> int | None:
    """Year the server was counting when it produced the response, or None if unknown."""
    if at >= window.hold_end:
        return window.year
    if bounds.contradicted:
        return None
    if verdict is Verdict.AFTER:
        return window.year
    if verdict is Verdict.BEFORE:
        return window.year - 1
    if bounds.lower is not None and at <= bounds.lower:
        return window.year - 1
    if exact and bounds.upper is not None and at >= bounds.upper:
        return window.year
    if at < window.hold_start:
        return window.year - 1
    return None


def play_year(window: BoundaryWindow, time_played: int, bounds: Bounds) -> int | None:
    """Server year in which a score was played, or None if unknown."""
    if time_played < window.watch_start:
        return window.year - 1
    if time_played >= window.hold_end:
        return window.year
    if bounds.lower is not None and time_played <= bounds.lower:
        return window.year - 1
    if bounds.upper is not None and time_played >= bounds.upper:
        return window.year
    return None


def display_count_year(now_ms: int, bounds: Bounds) -> int:
    """The year shown as "this year": the previous one until the reset is confirmed."""
    window = window_at(now_ms)
    if window is None:
        return utc_year(now_ms)
    if bounds.upper is not None and now_ms >= bounds.upper:
        return window.year
    return window.year - 1


def current_count_year(cursor: sqlite3.Cursor, now_ms: int | None = None) -> int:
    """``display_count_year`` with the bounds stored in user_scores.db."""
    from repositories.year_boundary_repository import YearBoundaryRepository

    if now_ms is None:
        now_ms = int(time.time() * 1000)
    window = window_at(now_ms)
    bounds = YearBoundaryRepository().get_bounds(cursor, window.year) if window else Bounds()
    return display_count_year(now_ms, bounds)


def settle_pending(cursor: sqlite3.Cursor, verdicts: dict[int, Verdict]) -> None:
    """Move every pending value whose year is now known into ``play_count`` / ``scores``.

    ``verdicts`` maps the ``observed_at`` of the response being saved to its verdict. Runs inside the
    caller's transaction and can be repeated safely.
    """
    from repositories.score_repository import PlayCountRepository
    from repositories.year_boundary_repository import YearBoundaryRepository

    repo = YearBoundaryRepository()
    counts = PlayCountRepository()
    bounds_by_year: dict[int, Bounds] = {}
    unsettled: set[tuple[str, int, int]] = set()   # charts with an earlier row still waiting

    for row in repo.list_pending(cursor):
        year = row.boundary_year
        if year not in bounds_by_year:
            bounds_by_year[year] = repo.get_bounds(cursor, year)
        bounds = bounds_by_year[year]
        window = window_of_year(year)
        chart = (row.arcaea_id, row.difficulty, year)

        observed = observation_year(window, row.observed_at, row.observed_exact,
                                    verdicts.get(row.observed_at, Verdict.UNKNOWN), bounds)
        if observed is None:
            unsettled.add(chart)
            continue
        if row.observed_at >= window.hold_end:
            observed = utc_year(row.observed_at)   # may be years later (first sync of an old account)
        if row.server_count > 0:
            counts.upsert_max(cursor, row.arcaea_id, row.difficulty, observed, row.server_count)
        if row.score_time_played is None:
            repo.delete_pending(cursor, row)
            continue

        if observed < year:
            index = row.server_count
        else:
            played = play_year(window, row.score_time_played, bounds)
            if played is None:
                unsettled.add(chart)
                continue
            if played == observed:
                index = row.server_count
            else:
                # Seen only after that year's counter was reset: it is one more than the last known
                # value. That value is not final while an earlier observation is still waiting.
                if chart in unsettled:
                    continue
                index = counts.get_yearly_count(cursor, row.arcaea_id, row.difficulty, played) + 1
                counts.upsert_max(cursor, row.arcaea_id, row.difficulty, played, index)
        cursor.execute(
            'UPDATE scores SET yearly_play_index = ? WHERE arcaea_id = ? AND difficulty = ? AND time_played = ?',
            (index, row.arcaea_id, row.difficulty, row.score_time_played),
        )
        repo.delete_pending(cursor, row)
