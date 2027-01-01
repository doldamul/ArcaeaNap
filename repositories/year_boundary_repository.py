from __future__ import annotations

import sqlite3
from dataclasses import dataclass


@dataclass(frozen=True)
class PendingCount:
    """v1.6.0이 어느 해 값인지 몰라 미뤄 둔 횟수"""
    arcaea_id: str
    difficulty: int
    boundary_year: int               # 경계 뒤의 새해
    observed_at: int                 # 응답 수신 시각(ms)
    observed_exact: bool             # False면 저장 시각을 대신 쓴 것
    server_count: int
    score_time_played: int | None    # 함께 저장한 새 스코어. 없으면 None


class YearBoundaryRepository:
    """v1.6.0이 user_scores.db에 만든 year_boundary_pending 테이블 접근. 새로 쓰지 않는다."""

    def list_pending(self, cursor: sqlite3.Cursor) -> list[PendingCount]:
        """observed_at 순"""
        cursor.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='year_boundary_pending'")
        if cursor.fetchone() is None:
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
