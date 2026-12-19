"""
user_scores.db 통계 쿼리 서비스.

플레이 통계, 최고 점수, 플레이 횟수 등의 집계 쿼리를 제공한다.
score_repository.py(개별 레코드 CRUD)와 구분되는 읽기 전용 집계 서비스이다.
"""
import os
import sqlite3

from models.constants import (
    DIFFICULTY_CODE_TO_INT, DIFFICULTY_NAMES,
    ALL_DIFFICULTIES
)
from repositories.song_repository import get_db_path
from services.year_boundary import current_count_year


def _get_scores_db_path(cache_path: str) -> str:
    """cache_path로부터 user_scores.db 경로를 반환."""
    return os.path.join(cache_path, 'user_scores.db')


def play_stats_difficulty(cache_path: str, difficulty: int):
    """
    Calculates Play Count and Play Time for a specific difficulty.

    Counts are aggregated from play_count alone. Play time uses the length of
    the songs.db row owning the (arcaea_id, difficulty) chart (first row if
    multiple exist), falling back to 140 seconds when missing or when songs.db
    is unavailable.

    Args:
        cache_path: 데이터 디렉토리 경로
        difficulty: Difficulty code (0=PST, 1=PRS, 2=FTR, 3=BYD, 4=ETR)

    Returns:
        tuple: (play_count, play_time_seconds)
    """
    scores_db_path = _get_scores_db_path(cache_path)
    if not os.path.exists(scores_db_path):
        return 0, 0

    songs_db_path = get_db_path()

    conn = sqlite3.connect(scores_db_path)
    try:
        cursor = conn.cursor()
        result = None

        attached = False
        if songs_db_path and os.path.exists(songs_db_path):
            try:
                conn.execute("ATTACH DATABASE ? AS songs_db", (songs_db_path,))
                attached = True
            except Exception as e:
                print(f"Warning: failed to attach songs.db for play_stats_difficulty: {e}")

        if attached:
            try:
                cursor.execute("""
                    SELECT
                        SUM(agg.total_count),
                        SUM(
                            agg.total_count * COALESCE(
                                (
                                    SELECT CASE WHEN s.length > 0 THEN s.length END
                                    FROM songs_db.songs s
                                    JOIN songs_db.charts c ON c.song_id = s.id
                                    WHERE s.arcaea_id = agg.arcaea_id
                                      AND c.difficulty = agg.difficulty
                                    ORDER BY s.id ASC
                                    LIMIT 1
                                ),
                                140
                            )
                        )
                    FROM (
                        SELECT arcaea_id, difficulty, SUM(yearly_play_count) AS total_count
                        FROM play_count
                        WHERE difficulty = ?
                        GROUP BY arcaea_id, difficulty
                    ) agg
                """, (difficulty,))
                result = cursor.fetchone()
            except Exception as e:
                print(f"Warning: failed to query songs_db for play_stats_difficulty: {e}")
                result = None

        if result is None:
            cursor.execute("""
                SELECT
                    SUM(yearly_play_count),
                    SUM(yearly_play_count * 140)
                FROM play_count
                WHERE difficulty = ?
            """, (difficulty,))
            result = cursor.fetchone()

        if result:
            total_count = result[0] if result[0] is not None else 0
            total_time = result[1] if result[1] is not None else 0
            return int(total_count), int(total_time)
        else:
            return 0, 0

    except Exception as e:
        print(f"Error calculating stats for difficulty {difficulty}: {e}")
        return 0, 0
    finally:
        conn.close()


def play_stats_total(cache_path: str):
    """
    Calculates Total Play Count and Total Play Time by summing all difficulties.

    Args:
        cache_path: 데이터 디렉토리 경로

    Returns:
        tuple: (total_play_count, total_play_time_seconds)
    """
    total_count = 0
    total_time = 0

    for diff in [0, 1, 2, 3, 4]:
        count, time_sec = play_stats_difficulty(cache_path, diff)
        total_count += count
        total_time += time_sec

    return total_count, total_time


def get_best_scores_per_chart(cache_path: str):
    """
    For each (arcaea_id, difficulty), fetches the record with the highest score.

    Args:
        cache_path: 데이터 디렉토리 경로

    Returns:
        dict: {(arcaea_id, difficulty): {
            'score', 'shiny_perfect', 'perfect', 'near', 'miss',
            'clear_type', 'best_clear_type', 'time_played', 'score_below_max'
        }}
    """
    scores_db_path = _get_scores_db_path(cache_path)
    if not os.path.exists(scores_db_path):
        return {}

    conn = sqlite3.connect(scores_db_path)
    try:
        cursor = conn.cursor()
        cursor.execute("PRAGMA table_info(scores)")
        cols = {c[1] for c in cursor.fetchall()}
        t_en_col = "title_en" if "title_en" in cols else "'' AS title_en"
        t_jp_col = "title_jp" if "title_jp" in cols else "'' AS title_jp"
        art_col = "artist" if "artist" in cols else "'' AS artist"

        cursor.execute(f"""
            WITH ranked AS (
                SELECT
                    arcaea_id, difficulty, score,
                    shiny_perfect_count, perfect_count, near_count, miss_count,
                    clear_type, best_clear_type, time_played, score_below_max,
                    {t_en_col}, {t_jp_col}, {art_col},
                    ROW_NUMBER() OVER (PARTITION BY arcaea_id, difficulty ORDER BY score DESC, time_played DESC) as rn
                FROM scores
            )
            SELECT arcaea_id, difficulty, score,
                   shiny_perfect_count, perfect_count, near_count, miss_count,
                   clear_type, best_clear_type, time_played, score_below_max,
                   title_en, title_jp, artist
            FROM ranked WHERE rn = 1
        """)

        result = {}
        for row in cursor.fetchall():
            key = (row[0], row[1])
            result[key] = {
                'score': row[2] or 0,
                'shiny_perfect': row[3] or 0,
                'perfect': row[4] or 0,
                'near': row[5] or 0,
                'miss': row[6] or 0,
                'clear_type': row[7] if row[7] is not None else 0,
                'best_clear_type': row[8] or 0,
                'time_played': row[9] or 0,
                'score_below_max': row[10] or 0,
                'title_en': row[11] or '',
                'title_jp': row[12] or '',
                'artist': row[13] or '',
            }

        return result
    except Exception as e:
        print(f"Error fetching best scores: {e}")
        return {}
    finally:
        conn.close()


def get_play_counts(cache_path: str):
    """
    Fetches total play count for each (arcaea_id, difficulty) directly from play_count.

    Args:
        cache_path: 데이터 디렉토리 경로

    Returns:
        dict: {(arcaea_id, difficulty): total_play_count}
    """
    scores_db_path = _get_scores_db_path(cache_path)

    if not os.path.exists(scores_db_path):
        return {}

    conn = sqlite3.connect(scores_db_path)
    try:
        cursor = conn.cursor()
        cursor.execute("""
            SELECT arcaea_id, difficulty, SUM(yearly_play_count) as total
            FROM play_count
            GROUP BY arcaea_id, difficulty
        """)

        result = {}
        for row in cursor.fetchall():
            key = (row[0], row[1])
            result[key] = row[2] or 0

        return result
    except Exception as e:
        print(f"Error fetching play counts: {e}")
        return {}
    finally:
        conn.close()


def get_this_year_play_counts(cache_path: str):
    """
    Fetches play count for the year the server is counting (see year_boundary) per (arcaea_id, difficulty).

    Args:
        cache_path: 데이터 디렉토리 경로

    Returns:
        dict: {(arcaea_id, difficulty): this_year_play_count}
    """
    scores_db_path = _get_scores_db_path(cache_path)
    if not os.path.exists(scores_db_path):
        return {}

    conn = sqlite3.connect(scores_db_path)
    try:
        cursor = conn.cursor()
        current_year = current_count_year(cursor)

        cursor.execute("""
            SELECT arcaea_id, difficulty, yearly_play_count
            FROM play_count
            WHERE year = ?
        """, (current_year,))

        result = {}
        for row in cursor.fetchall():
            key = (row[0], row[1])
            result[key] = row[2] or 0

        return result
    except Exception as e:
        print(f"Error fetching this year play counts: {e}")
        return {}
    finally:
        conn.close()


def _allowed_difficulties(difficulty_filter: str):
    """
    난이도 필터 문자열을 파싱하여 포함할 난이도 정수 집합을 반환한다.

    Args:
        difficulty_filter: 'all' 또는 'pst,prs,ftr' 형태의 쉼표 구분 문자열

    Returns:
        난이도 정수 집합 (예: {0, 1, 2})
    """
    if difficulty_filter == 'all':
        return ALL_DIFFICULTIES.copy()
    if not difficulty_filter:
        return set()
    return {
        DIFFICULTY_CODE_TO_INT.get(p.strip().lower())
        for p in difficulty_filter.split(',')
        if p.strip().lower() in DIFFICULTY_CODE_TO_INT
    }


def _pick_display_title(lang: str, title_en: str, title_jp: str, fallback: str = 'Unknown Title') -> str:
    """언어 설정에 따라 표시 제목을 선택한다."""
    if lang == 'jp':
        return title_jp or title_en or fallback or 'Unknown Title'
    return title_en or title_jp or fallback or 'Unknown Title'


def _load_songs_db_top10_meta(songs_db_path: str, lang: str):
    """songs.db에서 채보별((aid, diff)) 및 곡 단위(aid) 메타를 로드한다."""
    chart_meta = {}
    song_meta_chartless = {}
    song_meta_any = {}
    if not songs_db_path or not os.path.exists(songs_db_path):
        return chart_meta, song_meta_chartless, song_meta_any

    conn = sqlite3.connect(songs_db_path)
    try:
        cursor = conn.cursor()
        cursor.execute("PRAGMA table_info(charts)")
        has_ins_col = any(col[1] == 'is_inscribed' for col in cursor.fetchall())
        ins_select = "IFNULL(c.is_inscribed, 0)" if has_ins_col else "0"

        cursor.execute(f"""
            SELECT s.id, s.arcaea_id, c.difficulty, s.title_en, s.title_jp, s.canonical_title, s.artist,
                   {ins_select}
            FROM songs s
            LEFT JOIN charts c ON c.song_id = s.id
            WHERE s.arcaea_id IS NOT NULL AND s.arcaea_id != ''
            ORDER BY s.id ASC
        """)
        for sid, aid, diff, title_en, title_jp, canonical_title, artist, is_inscribed in cursor.fetchall():
            display_title = _pick_display_title(lang, title_en or '', title_jp or '', canonical_title or '')
            base_meta = {
                'song_id': sid,
                'arcaea_id': aid,
                'title': display_title,
                'artist': artist or 'Unknown Artist',
            }
            song_meta_any.setdefault(aid, {**base_meta, 'is_inscribed': False})
            if diff is None:
                song_meta_chartless.setdefault(aid, {**base_meta, 'is_inscribed': False})
            else:
                chart_meta[(aid, int(diff))] = {
                    **base_meta,
                    'is_inscribed': bool(is_inscribed),
                }
        return chart_meta, song_meta_chartless, song_meta_any
    finally:
        conn.close()


def _load_score_fallback_meta(scores_db_path: str):
    """user_scores.db scores 테이블에서 최신 title_en/title_jp/artist 폴백 메타를 로드한다."""
    score_meta_chart = {}
    score_meta_aid = {}
    conn = sqlite3.connect(scores_db_path)
    try:
        cursor = conn.cursor()
        cursor.execute("PRAGMA table_info(scores)")
        cols = {col[1] for col in cursor.fetchall()}
        if "arcaea_id" not in cols or "difficulty" not in cols:
            return score_meta_chart, score_meta_aid

        t_en_sel = "title_en" if "title_en" in cols else "''"
        t_jp_sel = "title_jp" if "title_jp" in cols else "''"
        art_sel = "artist" if "artist" in cols else "''"
        order_sel = "COALESCE(time_played, 0) DESC, rowid DESC" if "time_played" in cols else "rowid DESC"
        cursor.execute(f"""
            SELECT arcaea_id, difficulty, {t_en_sel}, {t_jp_sel}, {art_sel}
            FROM scores
            WHERE arcaea_id IS NOT NULL AND arcaea_id != '' AND difficulty IS NOT NULL
            ORDER BY {order_sel}
        """)
        for aid, diff, t_en, t_jp, artist in cursor.fetchall():
            d = int(diff)
            for container, key in ((score_meta_chart, (aid, d)), (score_meta_aid, aid)):
                entry = container.setdefault(key, {'title_en': '', 'title_jp': '', 'artist': ''})
                if not entry['title_en'] and t_en:
                    entry['title_en'] = t_en
                if not entry['title_jp'] and t_jp:
                    entry['title_jp'] = t_jp
                if not entry['artist'] and artist:
                    entry['artist'] = artist
        return score_meta_chart, score_meta_aid
    finally:
        conn.close()


def get_top_10_most_played(
    cache_path: str,
    difficulty_filter: str,
    grouping_criteria: str,
    most_played_scope: str,
    song_title_language: str = 'en'
):
    """
    Returns the top 10 most played songs or charts.

    Args:
        cache_path: 데이터 디렉토리 경로
        difficulty_filter: 'all' or comma-separated codes (e.g. 'pst,prs,ftr')
        grouping_criteria: 'song' (aggregate by song) or 'chart' (per difficulty)
        most_played_scope: 'total' (all years) or 'this_year'
        song_title_language: 'en' or 'jp'

    Returns:
        list of dict: by song: [{'title', 'artist', 'playCount', 'arcaeaId'}, ...]
                      by chart: same + 'difficulty' (int), 'difficultyName'
    """
    scores_db_path = _get_scores_db_path(cache_path)
    songs_db_path = get_db_path()
    if not os.path.exists(scores_db_path):
        return []

    allowed = _allowed_difficulties(difficulty_filter)

    if most_played_scope == 'this_year':
        raw_counts = get_this_year_play_counts(cache_path)
    else:
        raw_counts = get_play_counts(cache_path)

    # Filter by allowed difficulties
    filtered = {}
    for (aid, diff), count in raw_counts.items():
        d = int(diff) if diff is not None else 0
        if d in allowed and count:
            filtered[(aid, d)] = count

    if not filtered:
        return []

    try:
        lang = str(song_title_language or 'en').lower()
        chart_meta, song_meta_chartless, song_meta_any = _load_songs_db_top10_meta(
            songs_db_path, lang
        )

        needs_score_fallback = any(
            (aid, diff) not in chart_meta
            and aid not in song_meta_chartless
            and aid not in song_meta_any
            for aid, diff in filtered
        )
        score_meta_chart, score_meta_aid = (
            _load_score_fallback_meta(scores_db_path)
            if needs_score_fallback
            else ({}, {})
        )

        def _resolve_meta(aid: str, diff: int) -> dict:
            meta = chart_meta.get((aid, diff))
            if meta is not None:
                return meta
            meta = song_meta_chartless.get(aid) or song_meta_any.get(aid)
            if meta is not None:
                return meta
            s_raw = score_meta_chart.get((aid, diff)) or score_meta_aid.get(aid) or {}
            return {
                'song_id': -1,
                'arcaea_id': aid,
                'title': _pick_display_title(
                    lang,
                    s_raw.get('title_en', ''),
                    s_raw.get('title_jp', ''),
                    aid or 'Unknown Title',
                ),
                'artist': s_raw.get('artist') or 'Unknown Artist',
                'is_inscribed': False,
            }

        if grouping_criteria == 'chart':
            is_unlocked = is_deinos_inscribed_played(cache_path)
            resolved_entries = [
                ((arcaea_id, difficulty), play_count, _resolve_meta(arcaea_id, difficulty))
                for (arcaea_id, difficulty), play_count in filtered.items()
            ]
            sorted_charts = sorted(resolved_entries, key=lambda x: -x[1])[:10]
            results = []
            for (arcaea_id, difficulty), play_count, meta in sorted_charts:
                is_ins = meta.get('is_inscribed', False) and difficulty == 3
                if is_ins:
                    diff_name = 'INS' if is_unlocked else '???'
                    diff_color_tag = 'ins'
                else:
                    diff_name = DIFFICULTY_NAMES.get(difficulty, '')
                    diff_color_tag = DIFFICULTY_NAMES.get(difficulty, '').lower()

                results.append({
                    'title': meta['title'],
                    'artist': meta['artist'],
                    'playCount': play_count,
                    'songDbId': meta['song_id'],
                    'arcaeaId': meta['arcaea_id'] or '',
                    'difficulty': difficulty,
                    'thumbnailDifficulty': difficulty,
                    'difficultyName': diff_name,
                    'diffColorTag': diff_color_tag,
                    'isInscribed': is_ins,
                })
            return results

        # grouping == 'song': aggregate by song_id, or ('aid', arcaea_id) when missing from songs.db
        by_song = {}
        for (aid, diff), count in sorted(filtered.items(), key=lambda x: -x[1]):
            meta = _resolve_meta(aid, diff)
            sid = meta['song_id']
            group_key = sid if sid != -1 else ("aid", aid)
            if group_key not in by_song:
                by_song[group_key] = {
                    'song_id': sid,
                    'title': meta['title'],
                    'artist': meta['artist'],
                    'arcaeaId': meta['arcaea_id'] or '',
                    'playCount': 0,
                    'thumbnailDifficulty': diff,
                    'thumbnailCount': 0,
                }
            by_song[group_key]['playCount'] += count
            # Pick a representative thumbnail from the most-played chart of this song.
            if count >= by_song[group_key]['thumbnailCount']:
                by_song[group_key]['thumbnailCount'] = count
                by_song[group_key]['thumbnailDifficulty'] = diff

        if not by_song:
            return []

        sorted_songs = sorted(
            by_song.items(),
            key=lambda x: -x[1]['playCount']
        )[:10]

        results = []
        for _group_key, info in sorted_songs:
            results.append({
                'title': info['title'],
                'artist': info['artist'],
                'playCount': info['playCount'],
                'songDbId': info['song_id'],
                'arcaeaId': info['arcaeaId'],
                'difficulty': -1,
                'thumbnailDifficulty': info['thumbnailDifficulty'],
                'difficultyName': '',
                'diffColorTag': '',
                'isInscribed': False,
            })
        return results
    except Exception as e:
        print(f"Error fetching top 10: {e}")
        return []


def is_deinos_inscribed_played(cache_path: str) -> bool:
    """
    DEINOS PHAINEIN의 Inscribed(BYD, difficulty=3) 차트에 플레이 기록(score > 0)이 존재하는지 확인한다.

    Args:
        cache_path: user_scores.db가 위치한 캐시 디렉토리 경로

    Returns:
        bool: 플레이 기록 존재 여부
    """
    scores_db_path = _get_scores_db_path(cache_path)
    if not os.path.exists(scores_db_path):
        return False

    conn = sqlite3.connect(scores_db_path)
    try:
        cursor = conn.cursor()
        cursor.execute("""
            SELECT 1 FROM scores
            WHERE arcaea_id = 'deinosphainein' AND difficulty = 3 AND score > 0
            LIMIT 1
        """)
        return cursor.fetchone() is not None
    except Exception as e:
        print(f"Error checking deinos inscribed play record: {e}")
        return False
    finally:
        conn.close()
