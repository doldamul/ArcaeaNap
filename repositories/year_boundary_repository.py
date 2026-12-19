from __future__ import annotations

import sqlite3
from dataclasses import dataclass

from services.year_boundary import Bounds


@dataclass(frozen=True)
class PendingCount:
    """서버가 준 횟수 중 어느 해 값인지 아직 모르는 것"""
    arcaea_id: str
    difficulty: int
    boundary_year: int               # 경계 뒤의 새해
    observed_at: int                 # 응답 수신 시각(ms)
    observed_exact: bool             # False면 저장 시각을 대신 쓴 것
    server_count: int
    score_time_played: int | None    # 함께 저장한 새 스코어. 없으면 None


class YearBoundaryRepository:
    """user_scores.db의 year_boundary_* 테이블 접근 (쓸 때만 생성, 읽을 때 DDL 없음)"""

    PENDING_SCHEMA = '''
        CREATE TABLE IF NOT EXISTS year_boundary_pending (
            arcaea_id TEXT NOT NULL,
            difficulty INTEGER NOT NULL,
            boundary_year INTEGER NOT NULL,
            observed_at INTEGER NOT NULL,
            observed_exact INTEGER NOT NULL,
            server_count INTEGER NOT NULL,
            score_time_played INTEGER,
            PRIMARY KEY (arcaea_id, difficulty, boundary_year, observed_at)
        )
    '''
    STATE_SCHEMA = '''
        CREATE TABLE IF NOT EXISTS year_boundary_state (
            boundary_year INTEGER PRIMARY KEY,
            lower_at INTEGER,
            upper_at INTEGER,
            contradicted INTEGER NOT NULL DEFAULT 0,
            repaired_by TEXT
        )
    '''

    @staticmethod
    def _has_table(cursor: sqlite3.Cursor, name: str) -> bool:
        cursor.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name=? LIMIT 1", (name,))
        return cursor.fetchone() is not None

    def get_bounds(self, cursor: sqlite3.Cursor, year: int) -> Bounds:
        if not self._has_table(cursor, 'year_boundary_state'):
            return Bounds()
        cursor.execute(
            'SELECT lower_at, upper_at, contradicted FROM year_boundary_state WHERE boundary_year = ?',
            (year,)
        )
        row = cursor.fetchone()
        return Bounds(row[0], row[1], bool(row[2])) if row else Bounds()

    def save_bounds(self, cursor: sqlite3.Cursor, year: int, bounds: Bounds) -> None:
        cursor.execute(self.STATE_SCHEMA)
        cursor.execute(
            '''
            INSERT INTO year_boundary_state (boundary_year, lower_at, upper_at, contradicted)
            VALUES (?, ?, ?, ?)
            ON CONFLICT(boundary_year) DO UPDATE SET
                lower_at = excluded.lower_at, upper_at = excluded.upper_at,
                contradicted = excluded.contradicted
            ''',
            (year, bounds.lower, bounds.upper, int(bounds.contradicted))
        )

    def add_pending(self, cursor: sqlite3.Cursor, rows: list[PendingCount]) -> None:
        if not rows:
            return
        cursor.execute(self.PENDING_SCHEMA)
        # The same response saved again must not drop the score remembered the first time.
        cursor.executemany(
            '''
            INSERT INTO year_boundary_pending
                (arcaea_id, difficulty, boundary_year, observed_at, observed_exact,
                 server_count, score_time_played)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(arcaea_id, difficulty, boundary_year, observed_at) DO UPDATE SET
                server_count = MAX(server_count, excluded.server_count),
                score_time_played = COALESCE(excluded.score_time_played, score_time_played)
            ''',
            [(r.arcaea_id, r.difficulty, r.boundary_year, r.observed_at, int(r.observed_exact),
              r.server_count, r.score_time_played) for r in rows]
        )

    def list_pending(self, cursor: sqlite3.Cursor) -> list[PendingCount]:
        """observed_at 순"""
        if not self._has_table(cursor, 'year_boundary_pending'):
            return []
        cursor.execute('''
            SELECT arcaea_id, difficulty, boundary_year, observed_at, observed_exact,
                   server_count, score_time_played
            FROM year_boundary_pending
            ORDER BY observed_at, arcaea_id, difficulty
        ''')
        return [PendingCount(a, d, y, at, bool(exact), count, played)
                for a, d, y, at, exact, count, played in cursor.fetchall()]

    def delete_pending(self, cursor: sqlite3.Cursor, row: PendingCount) -> None:
        cursor.execute(
            '''DELETE FROM year_boundary_pending
               WHERE arcaea_id = ? AND difficulty = ? AND boundary_year = ? AND observed_at = ?''',
            (row.arcaea_id, row.difficulty, row.boundary_year, row.observed_at)
        )
