"""Recap 플레이어 유형 판정 (Recap_Spec 6절). 기준값은 잠정 상수다."""
import sqlite3
from collections import Counter
from dataclasses import dataclass
from datetime import datetime

TYPE_ORDER = ("devotee", "explorer", "challenger", "polisher", "nightowl", "burst")
MIN_UPDATES = 10
CHALLENGE_OFFSET = 1.5
POLISH_SCORE = 9_900_000
_PM = 3

# 값 -> (lo, hi). score = clamp((v - lo) / (hi - lo), 0, 1)
BOUNDS = {
    "top10_share": (0.20, 0.60),
    "charts_played": (50, 400),
    "one_play_ratio": (0.10, 0.50),
    "challenge_share": (0.10, 0.60),
    "polish_count": (5, 60),
    "night_share": (0.05, 0.40),
    "burst_share": (0.02, 0.15),
}


@dataclass
class TypeStats:
    top10_share: float
    charts_played: int
    one_play_ratio: float
    challenge_share: float
    polish_count: int
    night_share: float
    burst_share: float
    update_count: int


def _norm(name: str, value: float) -> float:
    lo, hi = BOUNDS[name]
    return min(1.0, max(0.0, (value - lo) / (hi - lo)))


def type_scores(stats: TypeStats) -> dict[str, float]:
    has_updates = stats.update_count >= MIN_UPDATES
    scores = {
        "devotee": _norm("top10_share", stats.top10_share),
        "explorer": (_norm("charts_played", stats.charts_played)
                     + _norm("one_play_ratio", stats.one_play_ratio)) / 2,
        "challenger": _norm("challenge_share", stats.challenge_share),
        "polisher": _norm("polish_count", stats.polish_count) if has_updates else 0.0,
        "nightowl": _norm("night_share", stats.night_share) if has_updates else 0.0,
        "burst": _norm("burst_share", stats.burst_share),
    }
    return {k: scores[k] for k in TYPE_ORDER}


def classify(stats: TypeStats) -> str | None:
    scores = type_scores(stats)
    best = max(scores.values())
    if best <= 0:
        return None
    return next(k for k in TYPE_ORDER if scores[k] == best)


def _chart_constants(cursor) -> dict:
    """(arcaea_id, difficulty) -> 상수. songs_db가 없으면 빈 dict. 공유 arcaea_id는 가장 작은 songs.id."""
    try:
        rows = cursor.execute(
            "SELECT s.arcaea_id, c.difficulty, c.bp FROM songs_db.songs s "
            "JOIN songs_db.charts c ON c.song_id = s.id ORDER BY s.id ASC").fetchall()
    except sqlite3.Error:
        return {}
    cc = {}
    for aid, diff, bp in rows:
        if bp and bp > 0:
            cc.setdefault((aid, diff), bp)
    return cc


def stats_from_db(cursor, year: int, b50_floor: float | None) -> TypeStats:
    """cursor는 user_scores 연결(songs_db는 ATTACH되어 있으면 사용). 읽기만 한다."""
    start_ms = int(datetime(year, 1, 1).timestamp() * 1000)
    end_ms = int(datetime(year + 1, 1, 1).timestamp() * 1000)
    plays = {}
    updates = []
    try:
        for aid, diff, cnt in cursor.execute(
                "SELECT arcaea_id, difficulty, SUM(yearly_play_count) FROM play_count "
                "WHERE year = ? GROUP BY arcaea_id, difficulty", (year,)):
            if cnt and cnt > 0:
                plays[(aid, diff)] = int(cnt)
        updates = cursor.execute(
            "SELECT arcaea_id, difficulty, score, time_played, clear_type FROM scores "
            "WHERE time_played >= ? AND time_played < ?", (start_ms, end_ms)).fetchall()
    except sqlite3.Error as e:
        print(f"Warning: failed to read data for recap types: {e}")

    total = sum(plays.values())
    top10 = sum(sorted(plays.values(), reverse=True)[:10])
    top10_share = top10 / total if total else 0.0
    one_play = sum(1 for c in plays.values() if c == 1)
    one_play_ratio = one_play / len(plays) if plays else 0.0

    line = b50_floor - CHALLENGE_OFFSET if b50_floor else None
    challenge_share, polish_count = 0.0, 0
    if line is not None:
        cc = _chart_constants(cursor)
        known = {k: c for k, c in plays.items() if cc.get(k) is not None}
        known_total = sum(known.values())
        if known_total:
            challenge_share = sum(c for k, c in known.items() if cc[k] >= line) / known_total
        for aid, diff, score, _, clear in updates:
            val = cc.get((aid, diff))
            if val is not None and val < line and ((score or 0) >= POLISH_SCORE or clear == _PM):
                polish_count += 1

    night = 0
    days = Counter()
    counted = 0
    for _, _, _, tp, _ in updates:
        try:
            t = datetime.fromtimestamp(tp / 1000)
        except (OSError, ValueError, OverflowError, TypeError):
            continue
        counted += 1
        days[t.date()] += 1
        if t.hour < 5:
            night += 1
    return TypeStats(
        top10_share=top10_share, charts_played=len(plays), one_play_ratio=one_play_ratio,
        challenge_share=challenge_share, polish_count=polish_count,
        night_share=night / counted if counted else 0.0,
        burst_share=max(days.values()) / counted if counted else 0.0,
        update_count=len(updates))
