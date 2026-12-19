"""Recap 서비스: 진입 판정 (Recap_Spec 1절)과 슬라이드 데이터 (5절)."""
import os
import sqlite3
from collections import defaultdict
from contextlib import closing
from datetime import datetime, timedelta
from pathlib import Path

from models.potential import calculate_potential_from_score
from services.pack_service import PackService
from services.recap_types import classify, stats_from_db, type_scores

RECAP_RECENT_DAYS = 30
TOP_LEVELS_LIMIT = 5


def is_recap_available(now: datetime, connected: bool,
                       completions: dict[int, dict[int, int]]) -> bool:
    """연동됨 ∧ 로컬 월이 12월 ∧ 올해 완료 중 하나라도 (12월 완료 또는 30일 이내)."""
    if not connected or now.month != 12:
        return False
    window = timedelta(days=RECAP_RECENT_DAYS)
    for completed_ms in completions.get(now.year, {}).values():
        try:
            completed = datetime.fromtimestamp(completed_ms / 1000)
        except (OSError, ValueError, OverflowError):
            continue
        if completed.year == now.year and completed.month == 12:
            return True
        if timedelta(0) <= now - completed <= window:
            return True
    return False


DEFAULT_LENGTH_SEC = 140
# 동률 타이브레이커 순서: PST, PRS, FTR, ETR, BYD (내부 코드 0, 1, 2, 4, 3)
DIFFICULTY_ORDER = (0, 1, 2, 4, 3)
_DIFF_TIE_RANK = {d: i for i, d in enumerate(DIFFICULTY_ORDER)}
_CLEARED = (1, 2, 3, 4, 5)
_PM = 3
# 소화제 부문의 차선 후보: (목표 점수, 이름, 현재 점수 하한)
_GRADE_MISSES = ((9_900_000, "EX+", 9_800_000), (9_800_000, "EX", 9_500_000))


def _open_connection(scores_db: str, songs_db: str | None):
    """scores_db를 열고 songs_db를 ATTACH한다. (conn, attached) 반환."""
    uri = Path(scores_db).resolve().as_uri() + "?mode=ro"
    conn = sqlite3.connect(uri, uri=True)
    attached = False
    if songs_db and os.path.exists(songs_db):
        try:
            conn.execute("ATTACH DATABASE ? AS songs_db", (songs_db,))
            attached = True
        except sqlite3.Error as e:
            print(f"Warning: failed to attach songs.db for recap: {e}")
    return conn, attached


def _table_columns(conn, schema: str, table: str) -> set[str]:
    try:
        return {row[1] for row in conn.execute(f"PRAGMA {schema}.table_info({table})").fetchall()}
    except sqlite3.Error:
        return set()


def _level_sort_value(level_str: str) -> float:
    """레벨 문자열('9+', '10', '11+')을 정렬용 숫자로 변환한다."""
    s = (level_str or "").strip()
    if not s:
        return -1.0
    plus = s.endswith("+")
    base = s[:-1] if plus else s
    try:
        return float(base) + (0.5 if plus else 0.0)
    except ValueError:
        return -1.0


def _load_chart_info(conn, attached: bool) -> dict:
    """(arcaea_id, difficulty) -> {title, length, pack, conceptualPack, packColor, level, cc, noteCount, cut200, inscribed}.
    공유 arcaea_id는 가장 작은 songs.id가 이긴다.
    """
    if not attached:
        return {}
    try:
        song_cols = _table_columns(conn, "songs_db", "songs")
        chart_cols = _table_columns(conn, "songs_db", "charts")
        pack_abbr_expr = "s.pack_abbr" if "pack_abbr" in song_cols else "''"
        pack_color_expr = "s.pack_color" if "pack_color" in song_cols else "''"
        level_expr = "c.level" if "level" in chart_cols else "''"
        inscribed_expr = "c.is_inscribed" if "is_inscribed" in chart_cols else "0"
        notes_expr = "c.note_count" if "note_count" in chart_cols else "0"
        cut_expr = "c.cut_200" if "cut_200" in chart_cols else "NULL"

        pack_rows = conn.execute(
            f"SELECT s.pack, {pack_abbr_expr}, {pack_color_expr} "
            "FROM songs_db.songs s ORDER BY s.id ASC"
        ).fetchall()
        song_pack_dicts = [
            {"pack": p or "", "pack_abbr": a or ""}
            for p, a, _ in pack_rows
        ]
        main_pack_index = PackService.build_main_pack_index(song_pack_dicts)

        # 개념적 팩별 대표 색상: 본편(raw_pack == conceptual_pack) 색상 우선
        conceptual_colors: dict[str, str] = {}
        fallback_colors: dict[str, str] = {}
        for raw_pack, raw_abbr, raw_color in pack_rows:
            p = (raw_pack or "").strip()
            col = (raw_color or "").strip()
            if not p or not col:
                continue
            c_pack, _ = PackService.parse_pack_info(
                p, raw_abbr or "", "conceptual", main_pack_index=main_pack_index
            )
            if p == c_pack and c_pack not in conceptual_colors:
                conceptual_colors[c_pack] = col
            elif c_pack not in fallback_colors:
                fallback_colors[c_pack] = col

        rows = conn.execute(
            f"SELECT s.arcaea_id, c.difficulty, s.title_en, s.title_jp, s.canonical_title, "
            f"s.length, s.pack, {pack_abbr_expr}, {pack_color_expr}, {level_expr}, c.bp, {inscribed_expr}, {notes_expr}, {cut_expr} "
            "FROM songs_db.songs s JOIN songs_db.charts c ON c.song_id = s.id "
            "ORDER BY s.id ASC"
        ).fetchall()
    except sqlite3.Error as e:
        print(f"Warning: failed to read songs_db for recap: {e}")
        return {}

    info = {}
    for (
        arcaea_id, diff, title_en, title_jp, canonical,
        length, pack, pack_abbr, pack_color, level, cc, inscribed, note_count, cut200,
    ) in rows:
        raw_pack = (pack or "").strip()
        if raw_pack:
            c_pack, _ = PackService.parse_pack_info(
                raw_pack, pack_abbr or "", "conceptual", main_pack_index=main_pack_index
            )
        else:
            c_pack = ""
        resolved_color = (
            conceptual_colors.get(c_pack)
            or fallback_colors.get(c_pack)
            or (pack_color or "").strip()
        )
        info.setdefault((arcaea_id, diff), {
            "title": title_en or title_jp or canonical,
            "length": length,
            "pack": raw_pack or None,
            "conceptualPack": c_pack or None,
            "packColor": resolved_color,
            "level": (level or "").strip(),
            "cc": cc if cc and cc > 0 else None,
            "noteCount": note_count if note_count and note_count > 0 else None,
            "cut200": cut200,
            # INS는 BYD와 내부 코드 3을 공유한다.
            "inscribed": bool(inscribed) and diff == 3,
        })
    return info


def _length_of(info: dict, key) -> int:
    length = (info.get(key) or {}).get("length")
    return length if length and length > 0 else DEFAULT_LENGTH_SEC


def _title_of(info: dict, fallback: dict, key) -> str:
    return (info.get(key) or {}).get("title") or fallback.get(key) or key[0]


def _level_of(info: dict, key) -> str:
    return (info.get(key) or {}).get("level") or ""


def _is_inscribed(info: dict, key) -> bool:
    return bool((info.get(key) or {}).get("inscribed"))


def _chart_slide(key_name: str, key, info, fallback, **fields) -> dict:
    return {
        "key": key_name,
        "arcaeaId": key[0],
        "difficulty": key[1],
        "level": _level_of(info, key),
        "isInscribed": _is_inscribed(info, key),
        "title": _title_of(info, fallback, key),
        **fields,
    }


def _type_slide(conn, year, b50_floor):
    """플레이어 유형 슬라이드. 판정 불가(모든 점수 0)면 None."""
    stats = stats_from_db(conn.cursor(), year, b50_floor)
    type_key = classify(stats)
    if type_key is None:
        return None
    return {"key": "type", "typeKey": type_key, "scores": type_scores(stats)}


def build_recap(scores_db: str, songs_db: str | None, year: int, profile: dict,
                b50_floor: float | None = None, *, include_type: bool = False) -> list[dict]:
    """해당 연도 Recap 슬라이드 목록. 데이터 없는 슬라이드는 뺀다 (cover, summary 제외)."""
    profile = profile or {}
    start_ms = int(datetime(year, 1, 1).timestamp() * 1000)
    end_ms = int(datetime(year + 1, 1, 1).timestamp() * 1000)

    plays = {}   # (arcaea_id, difficulty) -> 올해 플레이 수
    scores = []  # 올해 scores 행 dict, time_played 순
    fallback_titles = {}
    prior_cleared = set()
    pm_charts = set()
    try:
        conn, attached = _open_connection(scores_db, songs_db)
    except sqlite3.Error:
        conn, attached = sqlite3.connect(":memory:"), False  # 읽기 전용 열기 실패: 빈 결과
    with closing(conn):
        try:
            for aid, diff, cnt in conn.execute(
                    "SELECT arcaea_id, difficulty, SUM(yearly_play_count) FROM play_count "
                    "WHERE year = ? GROUP BY arcaea_id, difficulty", (year,)):
                if cnt and cnt > 0:
                    plays[(aid, diff)] = int(cnt)
            # 그 기록을 동기화한 시점의 올해 누적 플레이 횟수 (없는 DB면 0).
            index_expr = ("yearly_play_index"
                          if "yearly_play_index" in _table_columns(conn, "main", "scores") else "0")
            for aid, diff, score, near, miss, tp, ct, title, index in conn.execute(
                    "SELECT arcaea_id, difficulty, score, near_count, miss_count, "
                    f"time_played, clear_type, title_en, {index_expr} FROM scores "
                    "WHERE time_played >= ? AND time_played < ? ORDER BY time_played ASC",
                    (start_ms, end_ms)):
                scores.append({"key": (aid, diff), "score": score or 0,
                               "near": near or 0, "miss": miss or 0, "time": tp,
                               "clear": ct, "title": title, "playIndex": index or 0})
            for aid, diff, title in conn.execute(
                    "SELECT arcaea_id, difficulty, MAX(title_en) FROM scores "
                    "GROUP BY arcaea_id, difficulty"):
                if title:
                    fallback_titles[(aid, diff)] = title
            for aid, diff in conn.execute(
                    "SELECT DISTINCT arcaea_id, difficulty FROM scores "
                    "WHERE time_played < ? AND clear_type IN (1,2,3,4,5)", (start_ms,)):
                prior_cleared.add((aid, diff))
            for aid, diff in conn.execute(
                    "SELECT DISTINCT arcaea_id, difficulty FROM scores "
                    "WHERE time_played < ? AND (clear_type = 3 OR score >= 10000000)", (end_ms,)):
                pm_charts.add((aid, diff))
        except sqlite3.Error as e:
            print(f"Warning: failed to read scores for recap: {e}")
        info = _load_chart_info(conn, attached)
        type_slide = _type_slide(conn, year, b50_floor) if include_type else None

    total_plays = sum(plays.values())
    est_seconds = sum(c * _length_of(info, k) for k, c in plays.items())
    slides = [{
        "key": "cover",
        "year": year,
        "name": profile.get("name") or "",
        "rating": profile.get("rating"),
        "totalPlays": total_plays,
        "chartsPlayed": len(plays),
        "estSeconds": est_seconds,
    }]

    near_miss = _near_miss_slide(scores, plays, info, fallback_titles)
    near_key = (near_miss["arcaeaId"], near_miss["difficulty"]) if near_miss else None
    candidates = [
        _hour_slide(scores),
        type_slide,
        _numbers_slide(plays, total_plays),
        _top_levels_slide(plays, info, total_plays),
        _top_pack_slide(plays, info, total_plays),
        _top_chart_slide(plays, info, fallback_titles),
        _top_potential_slide(scores, info, fallback_titles),
        _most_updated_slide(scores, info, fallback_titles),
        _most_improved_slide(scores, info, fallback_titles),
        _longest_wait_slide(scores, info, fallback_titles),
        _unbeaten_slide(scores, plays, pm_charts, near_key, info, fallback_titles),
        # 소화제 부문에 해당하는 기록이 없으면 가장 어려운 첫 클리어가 그 자리를 대신한다.
        near_miss or _hardest_clear_slide(scores, prior_cleared, info, fallback_titles),
    ]
    slides.extend(s for s in candidates if s)
    slides.append({"key": "summary", "totalPlays": total_plays,
                   "chartsPlayed": len(plays), "updates": len(scores),
                   "estSeconds": est_seconds, "rating": profile.get("rating"),
                   **_calendar(scores, year)})
    return slides


def _calendar(scores, year) -> dict:
    """한 해 일자별 기록 갱신 수와 연속 일수, 가장 몰린 날(동률이면 앞선 날)."""
    first = datetime(year, 1, 1).date()
    days = [0] * (datetime(year + 1, 1, 1).date() - first).days
    for row in scores:
        try:
            index = (datetime.fromtimestamp(row["time"] / 1000).date() - first).days
        except (OSError, ValueError, OverflowError):
            continue
        if 0 <= index < len(days):
            days[index] += 1
    streak = longest = 0
    for count in days:
        streak = streak + 1 if count else 0
        longest = max(longest, streak)
    best_count = max(days)
    best = first + timedelta(days=days.index(best_count)) if best_count else None
    return {
        "days": days,
        "activeDays": sum(1 for c in days if c),
        "longestStreak": longest,
        "bestMonth": best.month if best else 0,
        "bestDay": best.day if best else 0,
        "bestCount": best_count,
    }


def _numbers_slide(plays, total):
    if not total:
        return None
    by_diff = defaultdict(int)
    for (_, diff), cnt in plays.items():
        by_diff[diff] += cnt
    ordered = sorted(
        ((d, cnt) for d, cnt in by_diff.items() if cnt > 0),
        key=lambda item: (-item[1], _DIFF_TIE_RANK.get(item[0], 99), item[0]),
    )
    return {
        "key": "numbers",
        "totalPlays": total,
        "byDifficulty": [
            {"difficulty": d, "count": cnt, "share": cnt / total}
            for d, cnt in ordered
        ],
    }


def _top_levels_slide(plays, info, total):
    if not total:
        return None
    by_level = defaultdict(int)
    for key, cnt in plays.items():
        level = (info.get(key) or {}).get("level")
        if level:
            by_level[level] += cnt
    if not by_level:
        return None
    ordered = sorted(
        by_level.items(),
        key=lambda item: (-item[1], -_level_sort_value(item[0]), item[0]),
    )[:TOP_LEVELS_LIMIT]
    levels = [
        {"level": lvl, "count": cnt, "share": cnt / total}
        for lvl, cnt in ordered
    ]
    return {
        "key": "topLevels",
        "totalPlays": total,
        "topLevel": levels[0]["level"],
        "topCount": levels[0]["count"],
        "levels": levels,
    }


def _top_chart_slide(plays, info, fallback):
    """올해의 곡: 한 곡의 모든 난이도 플레이 수·시간을 합산한다."""
    if not plays:
        return None
    by_song = defaultdict(dict)
    for (aid, diff), cnt in plays.items():
        by_song[aid][diff] = cnt
    aid = min(by_song, key=lambda a: (-sum(by_song[a].values()), a))
    per_diff = by_song[aid]
    # 제목·재킷은 가장 많이 플레이한 난이도를 따른다.
    main = min(per_diff, key=lambda d: (-per_diff[d], _DIFF_TIE_RANK.get(d, 99)))
    ordered = sorted(per_diff, key=lambda d: _DIFF_TIE_RANK.get(d, 99))
    return _chart_slide(
        "topChart", (aid, main), info, fallback,
        count=sum(per_diff.values()),
        estSeconds=sum(c * _length_of(info, (aid, d)) for d, c in per_diff.items()),
        difficulties=[
            {"difficulty": d, "level": _level_of(info, (aid, d)), "count": per_diff[d],
             "isInscribed": _is_inscribed(info, (aid, d))}
            for d in ordered
        ],
    )


def _top_pack_slide(plays, info, total):
    """팩별 플레이 순위 전체. 제외 옵션(Memory Archive, Arcaea)은 슬라이드 화면이 적용한다."""
    if not total:
        return None
    by_pack = defaultdict(int)
    pack_charts: dict[str, set] = defaultdict(set)
    pack_colors: dict[str, str] = {}
    for key, cnt in plays.items():
        entry = info.get(key) or {}
        pack = entry.get("conceptualPack") or entry.get("pack")
        if not pack or pack == PackService.UNCATEGORIZED_PACK_NAME:
            continue
        by_pack[pack] += cnt
        pack_charts[pack].add(key)
        if pack not in pack_colors and entry.get("packColor"):
            pack_colors[pack] = entry["packColor"]
    if not by_pack:
        return None
    ordered = sorted(by_pack.items(), key=lambda item: (-item[1], item[0]))
    return {
        "key": "topPack",
        "packs": [
            {
                "pack": pack,
                "count": cnt,
                "share": cnt / total,
                "chartsPlayed": len(pack_charts[pack]),
                "packColor": pack_colors.get(pack, ""),
            }
            for pack, cnt in ordered
        ],
    }


def _most_updated_slide(scores, info, fallback):
    counts = defaultdict(int)
    for row in scores:
        counts[row["key"]] += 1
    if not counts:
        return None
    key = min(counts, key=lambda k: (-counts[k], k))
    history = [{"score": r["score"], "time": r["time"]} for r in scores if r["key"] == key]
    # 이 채보의 MAX·FRAME 점수 (등급선용). 노트 수를 모르면 0.
    chart = info.get(key) or {}
    notes, cut = chart.get("noteCount"), chart.get("cut200")
    max_score = 10_000_000 + notes if notes else 0
    frame_score = max_score + cut if notes and cut is not None and cut < 0 else 0
    return _chart_slide("mostUpdated", key, info, fallback, updates=counts[key], history=history,
                        maxScore=max_score, frameScore=frame_score)


def _hour_slide(scores):
    hist = [0] * 24
    for row in scores:
        try:
            hist[datetime.fromtimestamp(row["time"] / 1000).hour] += 1
        except (OSError, ValueError, OverflowError):
            continue
    if not any(hist):
        return None
    return {"key": "hourOfDay", "peakHour": hist.index(max(hist)), "hist": hist}


def _most_improved_slide(scores, info, fallback):
    per_chart = defaultdict(list)
    for row in scores:
        if row["score"] > 0:
            per_chart[row["key"]].append((row["score"], row["time"]))
    best = None
    for key, vals in per_chart.items():
        if len(vals) < 2:
            continue
        first, top = vals[0], max(vals, key=lambda v: v[0])  # 최고점을 처음 낸 시점
        gain = top[0] - first[0]
        if gain > 0 and (best is None or (-gain, key) < (-best[0], best[1])):
            best = (gain, key, first, top)
    if not best:
        return None
    gain, key, first, top = best
    return _chart_slide("mostImproved", key, info, fallback,
                        firstScore=first[0], firstAt=first[1], bestScore=top[0], bestAt=top[1],
                        gain=gain)


def _top_potential_slide(scores, info, fallback):
    """올해 갱신한 기록 중 곡 포텐셜이 가장 높은 것."""
    best = None
    for row in scores:
        cc = (info.get(row["key"]) or {}).get("cc")
        if cc is None:
            continue
        cleared = row["clear"] not in (0, None)
        potential = calculate_potential_from_score(cc, row["score"], is_cleared=cleared)
        order = (-potential, -row["score"], row["key"])
        if potential > 0 and (best is None or order < best[0]):
            best = (order, row, cc, potential)
    if not best:
        return None
    _, row, cc, potential = best
    return _chart_slide("topPotential", row["key"], info, fallback,
                        potential=potential, score=row["score"], cc=cc, recordedAt=row["time"])


def _near_miss_slide(scores, plays, info, fallback):
    """소화제 부문. 채보마다 올해의 마지막 기록만 보고, 보면 상수가 가장 높은 것을 고른다.
    1순위 PM까지 Far+Lost 2개 이하, 2순위 Far 하나만 적었으면 EX+였을 EX, 3순위 같은 조건의 AA→EX.
    """
    latest = {row["key"]: row for row in scores}  # scores는 time_played 순
    rows = [r for r in latest.values() if r["clear"] not in (0, _PM, None)]
    row, grade = _near_pm(rows, info), None
    for target, name, floor in _GRADE_MISSES:
        if row:
            break
        row, grade = _near_grade(rows, info, target, floor), name
    if not row:
        return None
    return _chart_slide("nearMiss", row["key"], info, fallback, score=row["score"],
                        near=row["near"], lost=row["miss"],
                        cc=(info.get(row["key"]) or {}).get("cc"),
                        missedGrade=grade or "", recordedAt=row["time"],
                        moreTries=_tries_after(row, plays))


def _tries_after(row, plays) -> int:
    """그 기록 뒤에도 갱신 없이 더 플레이한 횟수(최소치). 2회 미만이면 0."""
    if not row["playIndex"]:
        return 0
    extra = plays.get(row["key"], 0) - row["playIndex"]
    return extra if extra >= 2 else 0


def _longest_wait_slide(scores, info, fallback):
    """집념 부문: 직전 갱신과의 누적 플레이 횟수 차가 가장 큰 점수 갱신."""
    previous = {}  # key -> (직전 기록의 누적 플레이 횟수, 그때까지의 최고점, 그 시점)
    best = None
    for row in scores:
        key, index = row["key"], row["playIndex"]
        if key in previous:
            last_index, top, top_time = previous[key]
            tries = index - last_index
            if last_index and row["score"] > top and tries >= 2:
                order = (-tries, -((info.get(key) or {}).get("cc") or 0), key)
                if best is None or order < best[0]:
                    best = (order, key, tries, (top, top_time), (row["score"], row["time"]))
        _, top, top_time = previous.get(key, (0, -1, None))
        if row["score"] > top:
            top, top_time = row["score"], row["time"]
        previous[key] = (index, top, top_time)
    if not best:
        return None
    _, key, tries, top, new = best
    return _chart_slide("longestWait", key, info, fallback, tries=tries,
                        fromScore=top[0], fromAt=top[1], score=new[0], recordedAt=new[1])


def _unbeaten_slide(scores, plays, pm_charts, skip_key, info, fallback):
    """숙제 부문: 마지막 갱신 뒤 가장 많이 더 플레이한 채보. PM 채보와 소화제 부문 채보는 뺀다."""
    latest, top = {}, {}  # top: 올해 최고점을 마지막으로 낸 기록
    for row in scores:
        key = row["key"]
        latest[key] = row
        if key not in top or row["score"] >= top[key]["score"]:
            top[key] = row
    candidates = [(-_tries_after(row, plays), -((info.get(key) or {}).get("cc") or 0), key)
                  for key, row in latest.items()
                  if key not in pm_charts and key != skip_key and _tries_after(row, plays)]
    if not candidates:
        return None
    tries, _, key = min(candidates)
    return _chart_slide("unbeaten", key, info, fallback, tries=-tries, score=top[key]["score"],
                        recordedAt=top[key]["time"])


def _hardest_first(row, info):
    """정렬 키: 보면 상수 높은 순, Far+Lost 적은 순, 점수 높은 순."""
    cc = (info.get(row["key"]) or {}).get("cc")
    return (-(cc if cc is not None else -1), row["near"] + row["miss"], -row["score"], row["key"])


def _near_pm(rows, info):
    near = [r for r in rows if r["near"] + r["miss"] <= 2]
    return min(near, key=lambda r: _hardest_first(r, info), default=None)


def _near_grade(rows, info, target, floor):
    """Far 하나가 Pure였다면(+5,000,000/노트 수) target에 닿았을 [floor, target) 기록."""
    near = []
    for r in rows:
        notes = (info.get(r["key"]) or {}).get("noteCount")
        if (notes and r["near"] > 0 and floor <= r["score"] < target
                and r["score"] + 5_000_000 // notes >= target):
            near.append(r)
    return min(near, key=lambda r: _hardest_first(r, info), default=None)


def _hardest_clear_slide(scores, prior_cleared, info, fallback):
    best = None
    for key in {r["key"] for r in scores if r["clear"] in _CLEARED}:
        cc = (info.get(key) or {}).get("cc")
        if key in prior_cleared or cc is None:
            continue
        if best is None or (-cc, key) < (-best[0], best[1]):
            best = (cc, key)
    if not best:
        return None
    return _chart_slide("hardestClear", best[1], info, fallback, cc=best[0])
