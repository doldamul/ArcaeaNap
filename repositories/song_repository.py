"""
songs.db 접근 Repository.

songs/charts 테이블의 스키마 관리, 레코드 CRUD, 타이틀 해석 기능을 제공한다.
"""
import json
import sqlite3
import os
import re
from pathlib import Path
from models.song_sources import LinkResult, SheetChart, SheetSong, WikiSong
from utils.configuration import get_cache_dir

# === 상수 ===

SONGS_DB_NAME = 'songs.db'
SONGS_DB_SCHEMA_VERSION = 2

# Maps Arcaea Online 'song_id' to the Canonical Title in songs.db
AO_ID_MAP = {
    'mu': 'μ',
}

# Standardizes Title differences between Wiki and DB
# (WikiTitle, WikiArtist) -> DBTitle
WIKI_EXCEPTION_MAP = {}


# === DB 연결 ===

def get_db_path():
    """songs.db의 절대 경로를 반환한다."""
    return os.path.join(get_cache_dir(), SONGS_DB_NAME)


def get_connection(db_path: str | None = None):
    """songs.db에 대한 SQLite 연결을 반환한다."""
    if db_path is None:
        db_path = get_db_path()
    conn = sqlite3.connect(db_path)
    conn.execute("PRAGMA foreign_keys = ON")
    return conn


def get_songs_db_schema_version(db_path: str) -> int:
    """songs.db의 PRAGMA user_version을 반환한다. 파일이 없거나 읽을 수 없으면 0."""
    if not db_path or not os.path.isfile(db_path):
        return 0
    conn = None
    try:
        uri = Path(db_path).resolve().as_uri() + "?mode=ro"
        conn = sqlite3.connect(uri, uri=True)
        row = conn.execute("PRAGMA user_version").fetchone()
        return int(row[0]) if row and row[0] is not None else 0
    except (sqlite3.Error, OSError):
        return 0
    finally:
        if conn is not None:
            conn.close()


# === 스키마 관리 ===

def init_songs_db(db_path: str | None = None):
    """songs/charts 및 v2 소스 테이블을 생성하고 필요 컬럼을 보완한다."""
    conn = get_connection(db_path)
    try:
        with conn:
            cursor = conn.cursor()

            cursor.execute("SELECT name FROM sqlite_master WHERE type='table' AND name='songs'")
            is_new_db = cursor.fetchone() is None

            cursor.execute('''
                CREATE TABLE IF NOT EXISTS songs (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    canonical_title TEXT UNIQUE,
                    title_en TEXT,
                    title_jp TEXT,
                    artist TEXT,
                    length INTEGER,
                    bpm TEXT,
                    arcaea_id TEXT,
                    pack TEXT,
                    pack_abbr TEXT,
                    version TEXT,
                    pack_color TEXT,
                    sheet_title TEXT,
                    wiki_title TEXT,
                    anchor_difficulty INTEGER,
                    link_status TEXT
                )
            ''')

            cursor.execute('''
                CREATE TABLE IF NOT EXISTS charts (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    song_id INTEGER,
                    difficulty INTEGER,
                    level TEXT,
                    bp REAL,
                    perceived_bp REAL,
                    s_bp REAL,
                    note_count INTEGER,
                    cut_200 INTEGER,
                    ignore_chart INTEGER,
                    skill_issues INTEGER,
                    hard_bpm INTEGER,
                    is_inscribed INTEGER DEFAULT 0,
                    version TEXT,
                    UNIQUE(song_id, difficulty),
                    FOREIGN KEY(song_id) REFERENCES songs(id)
                )
            ''')

            cursor.execute('''
                CREATE TABLE IF NOT EXISTS src_sheet_charts (
                    sheet_title TEXT NOT NULL,
                    difficulty INTEGER NOT NULL,
                    level TEXT,
                    bp REAL,
                    perceived_bp REAL,
                    s_bp REAL,
                    note_count INTEGER,
                    cut_200 INTEGER,
                    ignore_chart INTEGER,
                    skill_issues INTEGER,
                    hard_bpm INTEGER,
                    is_inscribed INTEGER DEFAULT 0,
                    UNIQUE(sheet_title, difficulty)
                )
            ''')

            cursor.execute('''
                CREATE TABLE IF NOT EXISTS src_wiki_songs (
                    wiki_title TEXT NOT NULL,
                    artist TEXT,
                    length INTEGER,
                    bpm TEXT,
                    pack TEXT,
                    pack_abbr TEXT,
                    version TEXT,
                    pack_color TEXT,
                    chart_versions_json TEXT,
                    is_inscribed_byd INTEGER DEFAULT 0
                )
            ''')

            # Simple migration for existing DBs
            cursor.execute("PRAGMA table_info(songs)")
            columns = [info[1] for info in cursor.fetchall()]
            if 'bpm' not in columns:
                cursor.execute("ALTER TABLE songs ADD COLUMN bpm TEXT")
            if 'title_en' not in columns:
                cursor.execute("ALTER TABLE songs ADD COLUMN title_en TEXT")
            if 'title_jp' not in columns:
                cursor.execute("ALTER TABLE songs ADD COLUMN title_jp TEXT")
            if 'pack' not in columns:
                cursor.execute("ALTER TABLE songs ADD COLUMN pack TEXT")
            if 'pack_abbr' not in columns:
                cursor.execute("ALTER TABLE songs ADD COLUMN pack_abbr TEXT")
            if 'version' not in columns:
                cursor.execute("ALTER TABLE songs ADD COLUMN version TEXT")
            if 'pack_color' not in columns:
                cursor.execute("ALTER TABLE songs ADD COLUMN pack_color TEXT")
            if 'sheet_title' not in columns:
                cursor.execute("ALTER TABLE songs ADD COLUMN sheet_title TEXT")
            if 'wiki_title' not in columns:
                cursor.execute("ALTER TABLE songs ADD COLUMN wiki_title TEXT")
            if 'anchor_difficulty' not in columns:
                cursor.execute("ALTER TABLE songs ADD COLUMN anchor_difficulty INTEGER")
            if 'link_status' not in columns:
                cursor.execute("ALTER TABLE songs ADD COLUMN link_status TEXT")

            cursor.execute("PRAGMA table_info(charts)")
            columns = [info[1] for info in cursor.fetchall()]

            if 'level' not in columns:
                cursor.execute("ALTER TABLE charts ADD COLUMN level TEXT")
            if 'ignore_chart' not in columns:
                cursor.execute("ALTER TABLE charts ADD COLUMN ignore_chart INTEGER")
            if 'skill_issues' not in columns:
                cursor.execute("ALTER TABLE charts ADD COLUMN skill_issues INTEGER")
            if 'hard_bpm' not in columns:
                cursor.execute("ALTER TABLE charts ADD COLUMN hard_bpm INTEGER")
            if 'is_inscribed' not in columns:
                cursor.execute("ALTER TABLE charts ADD COLUMN is_inscribed INTEGER DEFAULT 0")
            if 'version' not in columns:
                cursor.execute("ALTER TABLE charts ADD COLUMN version TEXT")

            if is_new_db:
                cursor.execute(f"PRAGMA user_version = {SONGS_DB_SCHEMA_VERSION}")
    finally:
        conn.close()


# === v2 소스 저장 / 로드 / 연결 결과 기록 ===

def replace_sheet_source(conn: sqlite3.Connection, songs: list[SheetSong]) -> None:
    """src_sheet_charts 테이블을 주어진 시트 곡 목록으로 전체 교체한다."""
    rows = [
        (
            song.title,
            chart.difficulty,
            chart.level,
            chart.bp,
            chart.perceived_bp,
            chart.s_bp,
            chart.note_count,
            chart.cut_200,
            chart.ignore_chart,
            chart.skill_issues,
            chart.hard_bpm,
            1 if chart.is_inscribed else 0,
        )
        for song in songs
        for chart in song.charts.values()
    ]
    with conn:
        cursor = conn.cursor()
        cursor.execute("DELETE FROM src_sheet_charts")
        if rows:
            cursor.executemany(
                """
                INSERT INTO src_sheet_charts (
                    sheet_title, difficulty, level, bp, perceived_bp, s_bp,
                    note_count, cut_200, ignore_chart, skill_issues, hard_bpm, is_inscribed
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                rows,
            )


def replace_wiki_source(conn: sqlite3.Connection, songs: list[WikiSong]) -> None:
    """src_wiki_songs 테이블을 주어진 위키 곡 목록으로 전체 교체한다."""
    rows = [
        (
            song.title,
            song.artist,
            song.length,
            song.bpm,
            song.pack,
            song.pack_abbr,
            song.version,
            song.pack_color,
            json.dumps({str(k): v for k, v in song.chart_versions.items()}, ensure_ascii=False),
            1 if song.is_inscribed_byd else 0,
        )
        for song in songs
    ]
    with conn:
        cursor = conn.cursor()
        cursor.execute("DELETE FROM src_wiki_songs")
        if rows:
            cursor.executemany(
                """
                INSERT INTO src_wiki_songs (
                    wiki_title, artist, length, bpm, pack, pack_abbr,
                    version, pack_color, chart_versions_json, is_inscribed_byd
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                rows,
            )


def load_sources(conn: sqlite3.Connection) -> tuple[list[SheetSong], list[WikiSong]]:
    """src_sheet_charts와 src_wiki_songs에서 원본 소스 목록을 복원한다."""
    cursor = conn.cursor()

    sheet_map: dict[str, dict[int, SheetChart]] = {}
    for row in cursor.execute(
        """
        SELECT sheet_title, difficulty, level, bp, perceived_bp, s_bp,
               note_count, cut_200, ignore_chart, skill_issues, hard_bpm, is_inscribed
        FROM src_sheet_charts
        ORDER BY rowid
        """
    ).fetchall():
        sheet_title = row[0]
        diff = int(row[1])
        chart = SheetChart(
            difficulty=diff,
            level=row[2],
            bp=row[3],
            perceived_bp=row[4],
            s_bp=row[5],
            note_count=row[6],
            cut_200=row[7],
            ignore_chart=row[8],
            skill_issues=row[9],
            hard_bpm=row[10],
            is_inscribed=int(row[11] or 0),
        )
        sheet_map.setdefault(sheet_title, {})[diff] = chart

    sheet_songs = [
        SheetSong(title=title, charts=charts)
        for title, charts in sheet_map.items()
    ]

    wiki_songs: list[WikiSong] = []
    for row in cursor.execute(
        """
        SELECT wiki_title, artist, length, bpm, pack, pack_abbr,
               version, pack_color, chart_versions_json, is_inscribed_byd
        FROM src_wiki_songs
        ORDER BY rowid
        """
    ).fetchall():
        raw_cv = json.loads(row[8]) if row[8] else {}
        chart_versions = {int(k): v for k, v in raw_cv.items()}
        wiki_songs.append(
            WikiSong(
                title=row[0],
                artist=row[1] or "",
                length=row[2],
                bpm=row[3],
                pack=row[4],
                pack_abbr=row[5],
                version=row[6],
                pack_color=row[7],
                chart_versions=chart_versions,
                is_inscribed_byd=bool(row[9]),
            )
        )

    return sheet_songs, wiki_songs


def _unique_canonical_title(base: str, ao_id: str | None, used: set[str]) -> str:
    """canonical_title UNIQUE 충돌 시 [arcaea_id] 또는 순번 접미로 유일화한다."""
    if base not in used:
        used.add(base)
        return base
    if ao_id:
        candidate = f"{base} [{ao_id}]"
        if candidate not in used:
            used.add(candidate)
            return candidate
        counter = 2
        while f"{base} [{ao_id}#{counter}]" in used:
            counter += 1
        candidate = f"{base} [{ao_id}#{counter}]"
        used.add(candidate)
        return candidate
    counter = 2
    while f"{base} [{counter}]" in used:
        counter += 1
    candidate = f"{base} [{counter}]"
    used.add(candidate)
    return candidate


def write_link_result(conn: sqlite3.Connection, result: LinkResult) -> None:
    """LinkResult를 songs/charts 테이블에 전체 교체 기록한다."""
    with conn:
        cursor = conn.cursor()
        cursor.execute("DELETE FROM charts")
        cursor.execute("DELETE FROM songs")

        used_canonical: set[str] = set()
        for entity in result.entities:
            sheet = entity.sheet
            ao = entity.ao
            wiki = entity.wiki

            base_canonical = (
                sheet.title
                if sheet is not None
                else (
                    wiki.title
                    if wiki is not None
                    else (ao.title_en or ao.title_jp or ao.arcaea_id if ao is not None else "")
                )
            )
            canonical_title = _unique_canonical_title(
                base_canonical,
                ao.arcaea_id if ao is not None else None,
                used_canonical,
            )

            title_en = (
                ao.title_en
                if (ao is not None and ao.title_en)
                else (sheet.title if sheet is not None else (wiki.title if wiki is not None else ""))
            )
            title_jp = ao.title_jp if (ao is not None and ao.title_jp) else ""
            artist = (
                ao.artist
                if (ao is not None and ao.artist)
                else (wiki.artist if (wiki is not None and wiki.artist) else "")
            )

            cursor.execute(
                """
                INSERT INTO songs (
                    canonical_title, title_en, title_jp, artist,
                    length, bpm, arcaea_id, pack, pack_abbr, version, pack_color,
                    sheet_title, wiki_title, anchor_difficulty, link_status
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    canonical_title,
                    title_en,
                    title_jp,
                    artist,
                    wiki.length if wiki is not None else None,
                    wiki.bpm if wiki is not None else None,
                    ao.arcaea_id if ao is not None else None,
                    wiki.pack if wiki is not None else None,
                    wiki.pack_abbr if wiki is not None else None,
                    wiki.version if wiki is not None else None,
                    wiki.pack_color if wiki is not None else None,
                    sheet.title if sheet is not None else None,
                    wiki.title if wiki is not None else None,
                    entity.anchor_difficulty,
                    entity.link_status,
                ),
            )
            song_id = cursor.lastrowid

            if sheet is not None:
                chart_rows = []
                for diff, chart in sorted(sheet.charts.items()):
                    chart_ver = (
                        (wiki.chart_versions.get(diff) or wiki.version)
                        if wiki is not None
                        else None
                    )
                    is_inscribed = (
                        1
                        if (
                            chart.is_inscribed
                            or (diff == 3 and wiki is not None and wiki.is_inscribed_byd)
                        )
                        else 0
                    )
                    chart_rows.append(
                        (
                            song_id,
                            diff,
                            chart.level,
                            chart.bp,
                            chart.perceived_bp,
                            chart.s_bp,
                            chart.note_count,
                            chart.cut_200,
                            chart.ignore_chart,
                            chart.skill_issues,
                            chart.hard_bpm,
                            is_inscribed,
                            chart_ver,
                        )
                    )
                if chart_rows:
                    cursor.executemany(
                        """
                        INSERT INTO charts (
                            song_id, difficulty, level, bp, perceived_bp, s_bp,
                            note_count, cut_200, ignore_chart, skill_issues, hard_bpm,
                            is_inscribed, version
                        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                        """,
                        chart_rows,
                    )


# === 조회 ===

def get_all_songs_with_charts():
    """
    Fetches all songs and their charts from songs.db.
    Returns:
        dict: {song_db_id: {
            'arcaea_id': str, 'canonical_title': str, 'title_en': str, 'title_jp': str,
            'artist': str, 'length': int, 'bpm': str,
            'charts': {difficulty: {level, bp, s_bp, perceived_bp, note_count, ignore_chart, skill_issues, hard_bpm, cut_200}}
        }}
    """
    songs_db_path = get_db_path()
    if not os.path.exists(songs_db_path):
        return {}

    conn = sqlite3.connect(songs_db_path)
    try:
        cursor = conn.cursor()
        cursor.execute("PRAGMA table_info(charts)")
        chart_cols = {col[1] for col in cursor.fetchall()}
        has_ins_col = 'is_inscribed' in chart_cols
        ins_select = "c.is_inscribed" if has_ins_col else "0"
        c_ver_select = "c.version" if 'version' in chart_cols else "''"

        cursor.execute("PRAGMA table_info(songs)")
        song_cols = {col[1] for col in cursor.fetchall()}
        pack_select = "s.pack" if "pack" in song_cols else "''"
        pack_abbr_select = "s.pack_abbr" if "pack_abbr" in song_cols else "''"
        version_select = "s.version" if "version" in song_cols else "''"
        pack_color_select = "s.pack_color" if "pack_color" in song_cols else "''"
        anchor_select = "s.anchor_difficulty" if "anchor_difficulty" in song_cols else "NULL"
        link_status_select = "s.link_status" if "link_status" in song_cols else "''"
        sheet_title_select = "s.sheet_title" if "sheet_title" in song_cols else "''"

        cursor.execute(f"""
            SELECT s.arcaea_id, s.canonical_title, s.title_en, s.title_jp, s.artist, s.length, s.bpm,
                   c.difficulty, c.level, c.bp, c.s_bp, c.perceived_bp, c.note_count,
                   c.ignore_chart, c.skill_issues, c.hard_bpm, s.id, c.cut_200, {ins_select},
                   {pack_select}, {pack_abbr_select}, {version_select}, {pack_color_select}, {c_ver_select},
                   {anchor_select}, {link_status_select}, {sheet_title_select}
            FROM songs s
            LEFT JOIN charts c ON s.id = c.song_id
            WHERE s.arcaea_id IS NOT NULL AND s.arcaea_id != ''
        """)

        result = {}
        for row in cursor.fetchall():
            arcaea_id = row[0]
            song_id = row[16]

            if song_id not in result:
                result[song_id] = {
                    'arcaea_id': arcaea_id,
                    'canonical_title': row[1] or 'Unknown',
                    'title_en': row[2] or '',
                    'title_jp': row[3] or '',
                    'artist': row[4] or 'Unknown',
                    'length': row[5] or 0,
                    'bpm': row[6] or '',
                    'pack': row[19] or '',
                    'pack_abbr': row[20] or '',
                    'version': row[21] or '',
                    'pack_color': row[22] or '',
                    'anchor_difficulty': row[24],
                    'link_status': row[25] or '',
                    'sheet_title': row[26] or '',
                    'charts': {}
                }

            if row[7] is not None:
                chart_ver = row[23] or row[21] or ''
                result[song_id]['charts'][row[7]] = {
                    'level': row[8] or '',
                    'bp': row[9] or 0.0,
                    's_bp': row[10] or 0.0,
                    'perceived_bp': row[11] or 0.0,
                    'note_count': row[12] or 0,
                    'ignore_chart': bool(row[13]),
                    'skill_issues': bool(row[14]),
                    'hard_bpm': bool(row[15]),
                    'cut_200': row[17] or 0,
                    'is_inscribed': bool(row[18]),
                    'version': chart_ver,
                }

        return result
    except Exception as e:
        print(f"Error fetching songs with charts: {e}")
        return {}
    finally:
        conn.close()


def get_song_title(arcaea_id, difficulty=None, song_title_language='en'):
    """
    Fetches display title for an arcaea_id. If difficulty is provided,
    resolves the exact song row via (arcaea_id, difficulty).
    song_title_language: 'en' or 'jp'
    """
    songs_db_path = get_db_path()
    if not os.path.exists(songs_db_path):
        return None

    conn = sqlite3.connect(songs_db_path)
    try:
        cursor = conn.cursor()
        lang = str(song_title_language or 'en').lower()
        if difficulty is not None:
            cursor.execute(
                "SELECT s.title_en, s.title_jp, s.canonical_title "
                "FROM songs s "
                "JOIN charts c ON c.song_id = s.id "
                "WHERE s.arcaea_id = ? AND c.difficulty = ? "
                "LIMIT 1",
                (arcaea_id, int(difficulty)),
            )
        else:
            cursor.execute(
                "SELECT title_en, title_jp, canonical_title FROM songs "
                "WHERE arcaea_id = ? "
                "ORDER BY "
                "CASE WHEN LOWER(canonical_title) = LOWER(arcaea_id) THEN 0 "
                "     WHEN EXISTS(SELECT 1 FROM charts c WHERE c.song_id = songs.id AND c.difficulty IN (0, 1, 2)) THEN 1 "
                "     ELSE 2 END, "
                "CASE WHEN title_en IS NOT NULL AND title_en != '' THEN 0 ELSE 1 END "
                "LIMIT 1",
                (arcaea_id,),
            )
        row = cursor.fetchone()
        if not row:
            return None
        title_en, title_jp, canonical_title = row
        if lang == 'jp':
            return title_jp or title_en or canonical_title
        return title_en or title_jp or canonical_title
    except Exception as e:
        print(f"Error fetching song title: {e}")
        return None
    finally:
        conn.close()


_WE_PATTERN = re.compile(r"^World\s+Extend(?:\s+(\d+))?$", re.IGNORECASE)
_EA_PATTERN = re.compile(r"^Extend\s+Archive(?:\s+(\d+))?$", re.IGNORECASE)


def sort_pack_names(packs: list[str]) -> list[str]:
    """Arcaea, Memory Archive, World Extend [N], Extend Archive [N]을 최상단 우선순위(최신순)로 배치하고 나머지는 대소문자 무시 알파벳순으로 정렬한다."""
    def sort_key(name: str):
        target = str(name or '').strip()
        if target.lower() == "arcaea":
            return (0, 0, "")
        if target.lower() == "memory archive":
            return (1, 0, "")

        m_we = _WE_PATTERN.match(target)
        if m_we:
            n = int(m_we.group(1)) if m_we.group(1) else 0
            return (2, -n, "")

        m_ea = _EA_PATTERN.match(target)
        if m_ea:
            n = int(m_ea.group(1)) if m_ea.group(1) else 0
            return (3, -n, "")

        return (4, 0, target.lower())

    return sorted(packs, key=sort_key)


def get_all_packs(conn=None) -> list[str]:
    """songs.db로부터 감지된 모든 고유 팩 목록을 고정 우선순위 및 알파벳순으로 정렬하여 반환한다."""
    should_close = False
    if conn is None:
        if not os.path.exists(get_db_path()):
            return []
        conn = get_connection()
        should_close = True
    try:
        cursor = conn.cursor()
        cursor.execute("SELECT DISTINCT pack FROM songs WHERE pack IS NOT NULL AND pack != ''")
        packs = [row[0] for row in cursor.fetchall() if row[0]]
        return sort_pack_names(packs)
    except Exception as e:
        print(f"Error fetching all packs: {e}")
        return []
    finally:
        if should_close:
            conn.close()


