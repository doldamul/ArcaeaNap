"""Which year does a "plays this year" value from Arcaea Online belong to?

The server resets its yearly counter at 00:00 UTC on Jan 1st (measured 2027-01-01: the old counts at
23:59:15, all 0 at 00:00:16). A value therefore belongs to the UTC year in which the response carrying it
was received. The first minute of a year is not trusted, because the server may zero the counts a little
late: pages are not saved then, and a session that began before its end is read again from page 1.

All times are epoch milliseconds (UTC).
"""
from __future__ import annotations

import time
from datetime import datetime, timezone
from enum import Enum

RESET_MARGIN_MS = 60_000


class SessionState(Enum):
    OK = "ok"          # save pages as usual
    WAIT = "wait"      # the counts are being reset: do not save
    STALE = "stale"    # the session began before the reset was over: read everything again


def utc_year(ms: int) -> int:
    return datetime.fromtimestamp(ms / 1000, tz=timezone.utc).year


def reset_at(year: int) -> int:
    """When the counts of ``year`` start from 0."""
    return int(datetime(year, 1, 1, tzinfo=timezone.utc).timestamp() * 1000)


def session_state(started_at: int, now: int) -> SessionState:
    """What to do with an analysis session whose first page was received at ``started_at``."""
    settled_at = reset_at(utc_year(now)) + RESET_MARGIN_MS
    if started_at >= settled_at:
        return SessionState.OK
    return SessionState.WAIT if now < settled_at else SessionState.STALE


def current_count_year(now_ms: int | None = None) -> int:
    """The year whose counts are shown as "this year"."""
    return utc_year(int(time.time() * 1000) if now_ms is None else now_ms)
