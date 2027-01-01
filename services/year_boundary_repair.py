"""Settles what v1.6.0 left open around New Year, when the reset moment was still unknown.

v1.6.0 put counts it could not assign to a year into ``year_boundary_pending``. The reset is now known to
be 00:00 UTC on Jan 1st, so their years follow from their times. Runs at startup and does nothing once no
such rows are left. There is no "done" mark: another device that still runs v1.6.0 on the same data folder
can add rows later.
"""
from __future__ import annotations

import contextlib
import os
import sqlite3

from repositories.score_repository import CountModeCompletionRepository, PlayCountRepository
from repositories.year_boundary_repository import PendingCount, YearBoundaryRepository
from services.user_scores_backup import backup_user_scores
from services.write_conflict_guard import clear_write_activity, detect_recent_external_activity, mark_write_activity
from services.year_boundary import RESET_MARGIN_MS, reset_at, utc_year

BACKUP_TAG = "1.6.1"
# Without a matching response only the save time is known. This soon after the reset the page itself
# may still be from before it.
UNKNOWN_RECEIVE_MARGIN_MS = 10 * 60 * 1000


def _settleable(rows: list[PendingCount]) -> list[PendingCount]:
    """Rows whose years are known. ``rows`` is ordered by ``observed_at``."""
    unknown: set[tuple[str, int]] = set()
    result = []
    for row in rows:
        chart = (row.arcaea_id, row.difficulty)
        since_reset = row.observed_at - reset_at(utc_year(row.observed_at))
        if not row.observed_exact and since_reset < UNKNOWN_RECEIVE_MARGIN_MS:
            unknown.add(chart)
        elif _counts_one_more(row) and chart in unknown:
            pass    # one more than a count that is itself still unknown
        else:
            result.append(row)
    return result


def _counts_one_more(row: PendingCount) -> bool:
    """The play was seen only after that year's counter was gone: it is one more than the last known count."""
    return row.score_time_played is not None and utc_year(row.score_time_played) < utc_year(row.observed_at)


def _settle(cursor: sqlite3.Cursor, rows: list[PendingCount]) -> None:
    pending, counts = YearBoundaryRepository(), PlayCountRepository()
    for row in rows:
        if row.server_count > 0:
            counts.upsert_max(cursor, row.arcaea_id, row.difficulty, utc_year(row.observed_at), row.server_count)
        if row.score_time_played is not None:
            index = row.server_count
            if _counts_one_more(row):
                played = utc_year(row.score_time_played)
                index = (counts.get_yearly_count(cursor, row.arcaea_id, row.difficulty, played) or 0) + 1
                counts.upsert_max(cursor, row.arcaea_id, row.difficulty, played, index)
            cursor.execute(
                'UPDATE scores SET yearly_play_index = ? WHERE arcaea_id = ? AND difficulty = ? AND time_played = ?',
                (index, row.arcaea_id, row.difficulty, row.score_time_played),
            )
        pending.delete_pending(cursor, row)


def _misdated_completions(cursor: sqlite3.Cursor) -> list[tuple[int, int]]:
    """(difficulty, completed_at) of full count analyses finished in 2027 but recorded under 2026."""
    completions = CountModeCompletionRepository().get_all(cursor).get(2026, {})
    return [(d, at) for d, at in completions.items() if at >= reset_at(2027) + RESET_MARGIN_MS]


def _move_completions(cursor: sqlite3.Cursor, rows: list[tuple[int, int]]) -> None:
    repo = CountModeCompletionRepository()
    for difficulty, completed_at in rows:
        known = repo.get_all(cursor).get(2027, {}).get(difficulty, 0)
        repo.record(cursor, difficulty, max(completed_at, known), 2027)
        cursor.execute('DELETE FROM count_mode_completion WHERE difficulty = ? AND year = 2026', (difficulty,))


def repair_pending_counts(db_path: str) -> bool:
    """Settle the rows left by v1.6.0. True if anything changed. Never raises: a failure is retried next start."""
    if not os.path.isfile(db_path):
        return False
    try:
        with contextlib.closing(sqlite3.connect(db_path, timeout=2, isolation_level=None)) as conn:
            cursor = conn.cursor()
            repo = YearBoundaryRepository()
            if not _settleable(repo.list_pending(cursor)) and not _misdated_completions(cursor):
                return False
            if detect_recent_external_activity("user_scores_db"):
                print("[year_boundary] another device is writing user_scores.db, will settle on next start")
                return False
            mark_write_activity("user_scores_db", "year_boundary_repair")
            try:
                backup_user_scores(db_path, BACKUP_TAG)
                cursor.execute('BEGIN IMMEDIATE')
                try:
                    rows = _settleable(repo.list_pending(cursor))
                    _settle(cursor, rows)
                    completions = _misdated_completions(cursor)
                    _move_completions(cursor, completions)
                    cursor.execute('COMMIT')
                except BaseException:
                    if conn.in_transaction:
                        cursor.execute('ROLLBACK')
                    raise
            finally:
                clear_write_activity("user_scores_db")
        print(f"[year_boundary] settled {len(rows)} play counts and {len(completions)} completions left by v1.6.0")
        return True
    except Exception as e:
        print(f"[year_boundary] could not settle play counts, will retry on next start: {type(e).__name__}: {e}")
        return False
