"""songs.db 리빌드 및 오프라인 재연결 오케스트레이터."""

import os
import sqlite3
import tempfile
import threading
import time
from collections import Counter
from pathlib import Path

from models.song_sources import AoObservation, LinkResult, SheetSong, WikiSong
from repositories.score_repository import ScoreRepository
from repositories.song_repository import (
    AO_ID_MAP,
    SONGS_DB_SCHEMA_VERSION,
    WIKI_EXCEPTION_MAP,
    get_connection,
    get_db_path,
    get_songs_db_schema_version,
    init_songs_db,
    load_sources,
    replace_sheet_source,
    replace_wiki_source,
    write_link_result,
)
from services.song_linker import build_ao_units, link_sources
from services.write_conflict_guard import clear_write_activity, mark_write_activity
from utils.configuration import get_cache_dir


# The source clients are imported only when a rebuild actually fetches: web_consultantsheet pulls in
# google-auth, gspread and requests, and web_wiki pulls in bs4 (~0.7 s of the ~1 s startup import time,
# and hundreds of files to read on a cold start), while every app start imports this module through
# startup_handler / settings_handler / web_arcaeaonline. Kept as module functions so tests can patch them.
def fetch_sheet_songs():
    from utils.web_consultantsheet import fetch_sheet_songs as _fetch_sheet_songs

    return _fetch_sheet_songs()


def fetch_wiki_songs():
    from utils.web_wiki import fetch_wiki_songs as _fetch_wiki_songs

    return _fetch_wiki_songs()


def _load_ao_observations(scores_db_path: str) -> list[AoObservation]:
    """user_scores.db를 읽기 전용 URI로 열어 AO 관측치를 로드한다. 파일이 없으면 빈 목록."""
    if not scores_db_path or not os.path.exists(scores_db_path):
        return []
    uri = Path(scores_db_path).resolve().as_uri() + "?mode=ro"
    conn = sqlite3.connect(uri, uri=True)
    try:
        rows = ScoreRepository().get_chart_observations(conn.cursor())
        return [AoObservation(*row) for row in rows]
    finally:
        conn.close()


def _link_and_write(conn: sqlite3.Connection, scores_db_path: str) -> LinkResult:
    """conn의 소스 테이블과 user_scores.db 관측치를 연결해 songs/charts에 기록하고 요약을 출력한다."""
    sheet_songs, wiki_songs = load_sources(conn)
    observations = _load_ao_observations(scores_db_path)
    ao_units = build_ao_units(observations)

    result = link_sources(
        sheet_songs,
        wiki_songs,
        ao_units,
        AO_ID_MAP,
        WIKI_EXCEPTION_MAP,
    )
    write_link_result(conn, result)

    for warning in result.warnings:
        print(warning)

    counts = Counter(ent.link_status for ent in result.entities)
    print(
        f"[song-link] summary: "
        f"full={counts['full']} "
        f"no_wiki={counts['no_wiki']} "
        f"no_sheet={counts['no_sheet']} "
        f"ao_only={counts['ao_only']} "
        f"sheet_only={counts['sheet_only']} "
        f"wiki_only={counts['wiki_only']} "
        f"warnings={len(result.warnings)}"
    )
    return result


def _cleanup_temp_file(path: str) -> None:
    if path and os.path.exists(path):
        try:
            os.remove(path)
        except OSError:
            pass


def _create_temp_db_path(db_path: str) -> str:
    parent = os.path.dirname(os.path.abspath(db_path))
    if parent:
        os.makedirs(parent, exist_ok=True)
    fd, tmp_path = tempfile.mkstemp(
        dir=parent or None,
        prefix=".songs.db.",
        suffix=".building",
    )
    os.close(fd)
    return tmp_path


_DB_BUILD_LOCK = threading.Lock()
_REPLACE_RETRY_DELAYS = (0.05, 0.1, 0.2, 0.4)


def _replace_with_retry(src: str, dst: str) -> None:
    """os.replace를 수행하되 일시적 PermissionError(파일 잠금) 시 짧은 백오프로 재시도한다."""
    for delay in (*_REPLACE_RETRY_DELAYS, None):
        try:
            os.replace(src, dst)
            return
        except PermissionError:
            if delay is None:
                raise
            time.sleep(delay)


def _build_and_replace_songs_db(
    db_path: str,
    scores_db_path: str,
    sheet_songs: list[SheetSong],
    wiki_songs: list[WikiSong],
) -> None:
    """고유 임시 DB에 소스·연결 결과를 기록한 뒤 songs.db를 원자적으로 교체한다."""
    tmp_path = _create_temp_db_path(db_path)
    try:
        init_songs_db(tmp_path)
        conn = get_connection(tmp_path)
        try:
            replace_sheet_source(conn, sheet_songs)
            replace_wiki_source(conn, wiki_songs)
            _link_and_write(conn, scores_db_path)
        finally:
            conn.close()

        _replace_with_retry(tmp_path, db_path)
    except Exception:
        _cleanup_temp_file(tmp_path)
        raise


def rebuild_songs_db() -> None:
    """시트·위키를 수집해 임시 DB에 빌드·연결한 뒤 원자적으로 songs.db를 교체한다."""
    with _DB_BUILD_LOCK:
        mark_write_activity("songs_db", "song_db_rebuild")
        try:
            db_path = get_db_path()
            scores_db_path = os.path.join(get_cache_dir(), "user_scores.db")

            print("[rebuild_songs_db] Loading data from Consultant Sheet...")
            sheet_songs = fetch_sheet_songs()
            if not sheet_songs:
                raise RuntimeError("Consultant Sheet returned no songs; aborting songs.db rebuild.")
            print(f"[rebuild_songs_db] Consultant Sheet load successful ({len(sheet_songs)} songs).")

            print("[rebuild_songs_db] Loading data from Wiki...")
            wiki_songs = fetch_wiki_songs()
            if not wiki_songs:
                raise RuntimeError("Wiki returned no songs; aborting songs.db rebuild.")
            print(f"[rebuild_songs_db] Wiki load successful ({len(wiki_songs)} songs).")

            _build_and_replace_songs_db(db_path, scores_db_path, sheet_songs, wiki_songs)
        finally:
            clear_write_activity("songs_db")


def relink_songs_db() -> bool:
    """저장된 원본 소스와 user_scores.db로 네트워크 없이 songs.db를 재연결·원자적 교체한다."""
    with _DB_BUILD_LOCK:
        db_path = get_db_path()
        schema_version = get_songs_db_schema_version(db_path)
        if schema_version != SONGS_DB_SCHEMA_VERSION:
            print(
                f"[relink_songs_db] Skipping relink: songs.db schema version is "
                f"{schema_version} (expected {SONGS_DB_SCHEMA_VERSION})."
            )
            return False

        mark_write_activity("songs_db", "song_db_relink")
        try:
            scores_db_path = os.path.join(get_cache_dir(), "user_scores.db")
            src_conn = get_connection(db_path)
            try:
                sheet_songs, wiki_songs = load_sources(src_conn)
            finally:
                src_conn.close()

            _build_and_replace_songs_db(db_path, scores_db_path, sheet_songs, wiki_songs)
            return True
        finally:
            clear_write_activity("songs_db")
