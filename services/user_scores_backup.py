"""One-time copies of user_scores.db, made before its records are changed by an update."""
from __future__ import annotations

import contextlib
import os
import sqlite3


def backup_user_scores(db_path: str, tag: str) -> str:
    """Copy the database to ``user_scores.backup-<tag>.db`` beside it and return that path.

    An existing backup is kept: it holds the state before the first change. Raises on failure and
    leaves no partial file under the final name.
    """
    target = os.path.join(os.path.dirname(db_path), f"user_scores.backup-{tag}.db")
    if os.path.exists(target):
        return target
    partial = target + ".tmp"
    if os.path.exists(partial):
        os.remove(partial)
    try:
        with contextlib.closing(sqlite3.connect(db_path, timeout=2)) as source, \
                contextlib.closing(sqlite3.connect(partial)) as copy:
            source.backup(copy)
        os.replace(partial, target)
    except Exception:
        with contextlib.suppress(OSError):
            os.remove(partial)
        raise
    return target
