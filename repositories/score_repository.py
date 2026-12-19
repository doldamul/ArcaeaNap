"""
Repository classes for user_scores.db access.

Provides clean separation of DB queries from business logic.
"""
import sqlite3
import time
from collections import Counter, defaultdict
from dataclasses import dataclass
from typing import Optional


@dataclass
class ScoreRecord:
    """scores 테이블의 레코드"""
    id: int
    arcaea_id: str
    difficulty: int
    time_played: int
    score: Optional[int] = None
    shiny_perfect_count: Optional[int] = None
    perfect_count: Optional[int] = None
    near_count: Optional[int] = None
    miss_count: Optional[int] = None


class ScoreRepository:
    """user_scores.db의 scores 테이블 접근"""
    
    SCORES_SCHEMA = '''
        CREATE TABLE IF NOT EXISTS scores (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            arcaea_id TEXT,
            difficulty INTEGER,
            score INTEGER,
            shiny_perfect_count INTEGER,
            perfect_count INTEGER,
            near_count INTEGER,
            miss_count INTEGER,
            health INTEGER,
            modifier INTEGER,
            time_played INTEGER,
            clear_type INTEGER,
            best_clear_type INTEGER,
            title_en TEXT,
            title_jp TEXT,
            artist TEXT,
            user_id INTEGER,
            yearly_play_index INTEGER,
            score_below_max INTEGER,
            UNIQUE(arcaea_id, difficulty, time_played)
        )
    '''
    
    PLAY_COUNT_SCHEMA = '''
        CREATE TABLE IF NOT EXISTS play_count (
            arcaea_id TEXT,
            difficulty INTEGER,
            year INTEGER,
            yearly_play_count INTEGER,
            PRIMARY KEY (arcaea_id, difficulty, year)
        )
    '''
    
    def ensure_tables(self, cursor: sqlite3.Cursor):
        """scores 및 play_count 테이블이 존재하는지 확인하고 없으면 생성"""
        cursor.execute(self.SCORES_SCHEMA)
        cursor.execute(self.PLAY_COUNT_SCHEMA)
    
    def score_exists(self, cursor: sqlite3.Cursor, 
                     arcaea_id: str, difficulty: int, time_played: int) -> bool:
        """해당 스코어가 이미 존재하는지 확인"""
        cursor.execute(
            'SELECT 1 FROM scores WHERE arcaea_id = ? AND difficulty = ? AND time_played = ?',
            (arcaea_id, difficulty, time_played)
        )
        return cursor.fetchone() is not None
    
    def insert_scores(self, cursor: sqlite3.Cursor, scores: list[tuple]):
        """스코어 레코드들을 일괄 삽입 (중복 무시)"""
        cursor.executemany('''
            INSERT OR IGNORE INTO scores 
            (arcaea_id, difficulty, score, shiny_perfect_count, perfect_count, near_count, 
                miss_count, health, modifier, time_played, clear_type, best_clear_type, 
                title_en, title_jp, artist, user_id, yearly_play_index, score_below_max)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ''', scores)
    
    def get_score_by_id(self, cursor: sqlite3.Cursor, score_id: int) -> Optional[ScoreRecord]:
        """ID로 스코어 레코드 조회"""
        cursor.execute(
            'SELECT id, arcaea_id, difficulty, time_played FROM scores WHERE id = ?',
            (score_id,)
        )
        row = cursor.fetchone()
        if row:
            return ScoreRecord(id=row[0], arcaea_id=row[1], difficulty=row[2], time_played=row[3])
        return None
    
    def get_latest_score_id(self, cursor: sqlite3.Cursor, difficulty: int) -> Optional[int]:
        """해당 난이도에서 가장 최근 스코어의 ID 반환"""
        cursor.execute(
            'SELECT id FROM scores WHERE difficulty = ? ORDER BY time_played DESC LIMIT 1',
            (difficulty,)
        )
        row = cursor.fetchone()
        return row[0] if row else None
    
    def find_next_older_score(self, cursor: sqlite3.Cursor, 
                               difficulty: int, before_time: int) -> Optional[tuple]:
        """
        지정된 시간보다 이전인 가장 최근 스코어를 찾습니다.
        
        Returns:
            (id, arcaea_id, time_played) 튜플 또는 None
        """
        cursor.execute(
            '''SELECT id, arcaea_id, time_played FROM scores 
               WHERE difficulty = ? AND time_played < ? 
               ORDER BY time_played DESC LIMIT 1''',
            (difficulty, before_time)
        )
        return cursor.fetchone()
    
    def has_newer_score_for_song(self, cursor: sqlite3.Cursor,
                                  arcaea_id: str, difficulty: int, after_time: int) -> bool:
        """해당 곡/난이도에 지정 시간 이후의 더 최신 스코어가 있는지 확인"""
        cursor.execute(
            'SELECT 1 FROM scores WHERE arcaea_id = ? AND difficulty = ? AND time_played > ? LIMIT 1',
            (arcaea_id, difficulty, after_time)
        )
        return cursor.fetchone() is not None

    def get_chart_observations(
        self, cursor: sqlite3.Cursor
    ) -> list[tuple[str, int, str, str, str, int | None]]:
        """
        scores 테이블에서 (arcaea_id, difficulty)별 AO 관측치를 읽기 전용으로 집계한다.

        제목·아티스트는 최신 rowid의 비어 있지 않은 값, note_count는 NULL을 제외한
        perfect_count + near_count + miss_count의 최빈값을 반환한다.
        """
        cols = {row[1] for row in cursor.execute("PRAGMA table_info(scores)").fetchall()}
        if "arcaea_id" not in cols or "difficulty" not in cols:
            return []

        def _sel(col: str) -> str:
            return col if col in cols else "NULL"

        order_by = "time_played DESC, rowid DESC" if "time_played" in cols else "rowid DESC"
        query = f"""
            SELECT arcaea_id, difficulty,
                   {_sel('title_en')}, {_sel('title_jp')}, {_sel('artist')},
                   {_sel('perfect_count')}, {_sel('near_count')}, {_sel('miss_count')}
            FROM scores
            WHERE arcaea_id IS NOT NULL AND arcaea_id != '' AND difficulty IS NOT NULL
            ORDER BY {order_by}
        """

        grouped: dict[tuple[str, int], dict] = {}
        for aid, diff, title_en, title_jp, artist, perf, near, miss in cursor.execute(query).fetchall():
            key = (aid, int(diff))
            entry = grouped.get(key)
            if entry is None:
                entry = {
                    "title_en": "",
                    "title_jp": "",
                    "artist": "",
                    "note_counts": Counter(),
                }
                grouped[key] = entry

            if not entry["title_en"] and title_en:
                entry["title_en"] = str(title_en)
            if not entry["title_jp"] and title_jp:
                entry["title_jp"] = str(title_jp)
            if not entry["artist"] and artist:
                entry["artist"] = str(artist)

            if perf is not None and near is not None and miss is not None:
                entry["note_counts"][int(perf) + int(near) + int(miss)] += 1

        observations: list[tuple[str, int, str, str, str, int | None]] = []
        for (aid, diff), entry in sorted(grouped.items()):
            counts: Counter = entry["note_counts"]
            note_count = counts.most_common(1)[0][0] if counts else None
            observations.append(
                (aid, diff, entry["title_en"], entry["title_jp"], entry["artist"], note_count)
            )
        return observations


class PlayCountRepository:
    """play_count 테이블 접근"""
    
    def get_yearly_count(self, cursor: sqlite3.Cursor,
                         arcaea_id: str, difficulty: int, year: int) -> int:
        """해당 곡/난이도/연도의 플레이 카운트 조회"""
        cursor.execute(
            'SELECT yearly_play_count FROM play_count WHERE arcaea_id = ? AND difficulty = ? AND year = ?',
            (arcaea_id, difficulty, year)
        )
        row = cursor.fetchone()
        return row[0] if row else 0
    
    def upsert_counts(self, cursor: sqlite3.Cursor, updates: list[tuple]):
        """
        플레이 카운트 일괄 업데이트 (INSERT 또는 UPDATE)
        
        Args:
            updates: (arcaea_id, difficulty, year, count, count) 형태의 튜플 리스트
                     마지막 count는 ON CONFLICT시 UPDATE용
        """
        cursor.executemany('''
            INSERT INTO play_count (arcaea_id, difficulty, year, yearly_play_count)
            VALUES (?, ?, ?, ?)
            ON CONFLICT(arcaea_id, difficulty, year) DO UPDATE SET yearly_play_count = ?
        ''', updates)

    def upsert_max(self, cursor: sqlite3.Cursor,
                   arcaea_id: str, difficulty: int, year: int, count: int) -> None:
        """플레이 카운트를 올리기만 한다. 저장된 값이 더 크면 그대로 둔다."""
        cursor.execute('''
            INSERT INTO play_count (arcaea_id, difficulty, year, yearly_play_count)
            VALUES (?, ?, ?, ?)
            ON CONFLICT(arcaea_id, difficulty, year) DO UPDATE SET
                yearly_play_count = MAX(COALESCE(yearly_play_count, 0), excluded.yearly_play_count)
        ''', (arcaea_id, difficulty, year, count))


class PinRepository:
    """pin 테이블 접근"""
    
    PIN_SCHEMA = 'CREATE TABLE IF NOT EXISTS pin (difficulty INTEGER PRIMARY KEY, score_id INTEGER, updated_at INTEGER)'
    
    def ensure_table(self, cursor: sqlite3.Cursor):
        """pin 테이블 존재 확인 및 생성"""
        cursor.execute(self.PIN_SCHEMA)
    
    def get_pin(self, cursor: sqlite3.Cursor, difficulty: int) -> Optional[int]:
        """해당 난이도의 pin score_id 조회"""
        try:
            cursor.execute('SELECT score_id FROM pin WHERE difficulty = ?', (difficulty,))
        except sqlite3.OperationalError:
            # 테이블이 없거나 스키마가 다른 경우 재생성
            cursor.execute('DROP TABLE IF EXISTS pin')
            cursor.execute(self.PIN_SCHEMA)
            cursor.execute('SELECT score_id FROM pin WHERE difficulty = ?', (difficulty,))
        
        row = cursor.fetchone()
        if row is None:
            # 레코드가 없으면 NULL로 초기화
            cursor.execute(self.PIN_SCHEMA)
            cursor.execute('INSERT OR IGNORE INTO pin (difficulty, score_id) VALUES (?, NULL)', (difficulty,))
            return None
        return row[0]
    
    def save_pin(self, cursor: sqlite3.Cursor, 
                 difficulty: int, score_id: Optional[int], timestamp: Optional[int] = None):
        """
        pin 저장
        
        Args:
            difficulty: 난이도
            score_id: 스코어 ID (None이면 pin 해제)
            timestamp: 업데이트 시각 (ms), None이면 현재 시각
        """
        if timestamp is None:
            timestamp = int(time.time() * 1000)
        
        cursor.execute(self.PIN_SCHEMA)
        cursor.execute(
            'INSERT OR REPLACE INTO pin (difficulty, score_id, updated_at) VALUES (?, ?, ?)',
            (difficulty, score_id, timestamp)
        )
    
    def get_all_pin_updates(self, cursor: sqlite3.Cursor) -> dict[int, int | None]:
        """모든 난이도의 pin 업데이트 시각 조회"""
        try:
            cursor.execute('SELECT difficulty, updated_at FROM pin')
            return {row[0]: row[1] for row in cursor.fetchall()}
        except sqlite3.OperationalError:
            return {}

    def get_pin_details_with_scores(self, cursor: sqlite3.Cursor) -> dict[int, dict]:
        """
        모든 난이도의 pin 데이터를 연관된 score 정보와 함께 조회.
        
        Returns:
            {difficulty: {'updated_at': int, 'time_played': int, 'arcaea_id': str}}
        """
        try:
            cursor.execute('''
                SELECT p.difficulty, p.updated_at, s.time_played, s.arcaea_id
                FROM pin p
                LEFT JOIN scores s ON p.score_id = s.id
            ''')
            result = {}
            for row in cursor.fetchall():
                result[row[0]] = {
                    'updated_at': row[1] or 0,
                    'time_played': row[2] or 0,
                    'arcaea_id': row[3] or ''
                }
            return result
        except sqlite3.OperationalError:
            return {}


class FavoriteRepository:
    """user_scores.db의 favorites 테이블 접근"""

    FAVORITES_SCHEMA = '''
        CREATE TABLE IF NOT EXISTS favorites (
            target_type TEXT NOT NULL,
            target_id TEXT NOT NULL,
            difficulty INTEGER NOT NULL,
            created_at INTEGER NOT NULL,
            PRIMARY KEY (target_type, target_id, difficulty)
        )
    '''
    FAVORITES_INDEX = '''
        CREATE INDEX IF NOT EXISTS idx_favorites_lookup 
        ON favorites (target_type, target_id, difficulty)
    '''

    def ensure_table(self, cursor: sqlite3.Cursor):
        """favorites 테이블 및 인덱스 존재 확인 및 멱등 생성"""
        cursor.execute(self.FAVORITES_SCHEMA)
        cursor.execute(self.FAVORITES_INDEX)

    def is_favorite(self, cursor: sqlite3.Cursor, target_type: str, target_id: str, difficulty: int = -1) -> bool:
        """해당 항목이 즐겨찾기 상태인지 읽기 전용으로 확인"""
        if not self._has_favorites_table(cursor):
            return False
        cursor.execute(
            'SELECT 1 FROM favorites WHERE target_type = ? AND target_id = ? AND difficulty = ? LIMIT 1',
            (target_type, target_id, difficulty)
        )
        return cursor.fetchone() is not None

    def toggle_pack_favorite(self, cursor: sqlite3.Cursor, pack_name: str, timestamp: Optional[int] = None) -> bool:
        """
        팩 즐겨찾기 토글.
        Returns:
            bool: 토글 후 즐겨찾기 상태 (True: 추가됨, False: 삭제됨)
        """
        self.ensure_table(cursor)
        if self.is_favorite(cursor, 'pack', pack_name, -1):
            cursor.execute(
                'DELETE FROM favorites WHERE target_type = ? AND target_id = ? AND difficulty = ?',
                ('pack', pack_name, -1)
            )
            return False
        else:
            if timestamp is None:
                timestamp = int(time.time() * 1000)
            cursor.execute(
                'INSERT INTO favorites (target_type, target_id, difficulty, created_at) VALUES (?, ?, ?, ?)',
                ('pack', pack_name, -1, timestamp)
            )
            return True

    def _has_favorites_table(self, cursor: sqlite3.Cursor) -> bool:
        """favorites 테이블 존재 여부를 DDL 없이 확인한다."""
        cursor.execute(
            "SELECT 1 FROM sqlite_master WHERE type='table' AND name='favorites' LIMIT 1"
        )
        return cursor.fetchone() is not None

    def get_song_favorite_diffs(self, cursor: sqlite3.Cursor, arcaea_id: str) -> set[int]:
        """특정 arcaea_id의 곡 즐겨찾기(target_type='song') difficulty 집합을 읽기 전용으로 조회."""
        if not arcaea_id or not self._has_favorites_table(cursor):
            return set()
        cursor.execute(
            "SELECT difficulty FROM favorites WHERE target_type = 'song' AND target_id = ?",
            (arcaea_id,),
        )
        return {int(row[0]) for row in cursor.fetchall()}

    def set_song_favorite(
        self,
        cursor: sqlite3.Cursor,
        arcaea_id: str,
        anchor: int,
        song_diffs: set[int],
        sibling_anchors: list[int],
        on: bool,
        timestamp: int | None = None,
    ) -> None:
        """
        곡 즐겨찾기를 지연 전환 규칙(설계 §5.10)에 따라 설정/해제한다.
        트랜잭션(with conn:)은 호출자가 관리하며, 이 메서드는 commit하지 않는다.
        """
        if not self._has_favorites_table(cursor):
            if not on:
                return
            self.ensure_table(cursor)

        target_diffs = {int(d) for d in song_diffs}
        if on:
            cursor.execute(
                "SELECT difficulty FROM favorites WHERE target_type = 'song' AND target_id = ?",
                (arcaea_id,),
            )
            existing_diffs = {int(row[0]) for row in cursor.fetchall()}
            if -1 in existing_diffs or (existing_diffs & target_diffs):
                return
            if timestamp is None:
                timestamp = int(time.time() * 1000)
            cursor.execute(
                "INSERT OR IGNORE INTO favorites (target_type, target_id, difficulty, created_at) "
                "VALUES ('song', ?, ?, ?)",
                (arcaea_id, int(anchor), int(timestamp)),
            )
            return

        cursor.execute(
            "SELECT created_at FROM favorites "
            "WHERE target_type = 'song' AND target_id = ? AND difficulty = -1",
            (arcaea_id,),
        )
        legacy_row = cursor.fetchone()
        if legacy_row is not None:
            legacy_created_at = (
                int(legacy_row[0])
                if legacy_row[0] is not None
                else int(timestamp if timestamp is not None else time.time() * 1000)
            )
            cursor.execute(
                "DELETE FROM favorites "
                "WHERE target_type = 'song' AND target_id = ? AND difficulty = -1",
                (arcaea_id,),
            )
            for sib_anchor in sibling_anchors:
                cursor.execute(
                    "INSERT OR IGNORE INTO favorites (target_type, target_id, difficulty, created_at) "
                    "VALUES ('song', ?, ?, ?)",
                    (arcaea_id, int(sib_anchor), legacy_created_at),
                )

        for diff in sorted(target_diffs):
            cursor.execute(
                "DELETE FROM favorites "
                "WHERE target_type = 'song' AND target_id = ? AND difficulty = ?",
                (arcaea_id, diff),
            )

    def toggle_chart_favorite(self, cursor: sqlite3.Cursor, arcaea_id: str, difficulty: int, timestamp: Optional[int] = None) -> bool:
        """
        채보 난이도 즐겨찾기 토글.
        Returns:
            bool: 토글 후 즐겨찾기 상태 (True: 추가됨, False: 삭제됨)
        """
        self.ensure_table(cursor)
        if self.is_favorite(cursor, 'chart', arcaea_id, difficulty):
            cursor.execute(
                'DELETE FROM favorites WHERE target_type = ? AND target_id = ? AND difficulty = ?',
                ('chart', arcaea_id, difficulty)
            )
            return False
        else:
            if timestamp is None:
                timestamp = int(time.time() * 1000)
            cursor.execute(
                'INSERT INTO favorites (target_type, target_id, difficulty, created_at) VALUES (?, ?, ?, ?)',
                ('chart', arcaea_id, difficulty, timestamp)
            )
            return True

    def get_all_favorites(self, cursor: sqlite3.Cursor) -> dict:
        """
        모든 즐겨찾기 목록을 읽기 전용으로 반환. favorites 테이블이 없으면 DDL 없이 빈 결과를 반환한다.
        Returns:
            dict: {
                "packs": set[str],
                "songs": dict[str, set[int]],
                "charts": dict[str, set[int]]
            }
        """
        if not self._has_favorites_table(cursor):
            return {
                "packs": set(),
                "songs": defaultdict(set),
                "charts": defaultdict(set),
            }
        cursor.execute('SELECT target_type, target_id, difficulty FROM favorites')
        packs = set()
        songs = defaultdict(set)
        charts = defaultdict(set)
        for t_type, t_id, diff in cursor.fetchall():
            if t_type == 'pack':
                packs.add(t_id)
            elif t_type == 'song':
                songs[t_id].add(int(diff))
            elif t_type == 'chart':
                charts[t_id].add(int(diff))
        return {
            "packs": packs,
            "songs": songs,
            "charts": charts
        }


class CountModeCompletionRepository:
    """user_scores.db의 count_mode_completion 테이블 접근 (쓸 때만 생성, 읽을 때 DDL 없음)"""

    SCHEMA = '''
        CREATE TABLE IF NOT EXISTS count_mode_completion (
            difficulty INTEGER NOT NULL,
            year INTEGER NOT NULL,
            completed_at INTEGER NOT NULL,
            PRIMARY KEY (difficulty, year)
        )
    '''

    def ensure_table(self, cursor: sqlite3.Cursor):
        cursor.execute(self.SCHEMA)

    def _has_table(self, cursor: sqlite3.Cursor) -> bool:
        cursor.execute(
            "SELECT 1 FROM sqlite_master WHERE type='table' AND name='count_mode_completion' LIMIT 1"
        )
        return cursor.fetchone() is not None

    def record(self, cursor: sqlite3.Cursor, difficulty: int, completed_at_ms: int, year: int) -> None:
        """난이도 완료를 기록한다. year는 횟수가 속한 해(current_count_year), 같은 해는 덮어쓴다."""
        if not self._has_table(cursor):
            self.ensure_table(cursor)
        cursor.execute(
            '''
            INSERT INTO count_mode_completion (difficulty, year, completed_at)
            VALUES (?, ?, ?)
            ON CONFLICT(difficulty, year) DO UPDATE SET completed_at = excluded.completed_at
            ''',
            (difficulty, year, completed_at_ms)
        )

    def get_all(self, cursor: sqlite3.Cursor) -> dict[int, dict[int, int]]:
        """{year: {difficulty: completed_at_ms}}"""
        if not self._has_table(cursor):
            return {}
        cursor.execute('SELECT year, difficulty, completed_at FROM count_mode_completion')
        result: dict[int, dict[int, int]] = {}
        for year, difficulty, completed_at in cursor.fetchall():
            result.setdefault(year, {})[difficulty] = completed_at
        return result

    def latest_by_difficulty(self, cursor: sqlite3.Cursor) -> dict[int, tuple[int, int]]:
        """난이도별 가장 최근 완료의 (completed_at_ms, year)"""
        if not self._has_table(cursor):
            return {}
        cursor.execute(
            # SQLite takes the bare column (year) from the row holding MAX().
            'SELECT difficulty, MAX(completed_at), year FROM count_mode_completion GROUP BY difficulty'
        )
        return {d: (t, y) for d, t, y in cursor.fetchall()}
