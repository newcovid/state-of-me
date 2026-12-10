"""SQLite WAL connection manager and PRAGMA user_version sequential migrations."""
from __future__ import annotations

import os
import sqlite3
import threading
import time
from collections.abc import Callable
from contextlib import contextmanager
from pathlib import Path

_MAX_TRACKED_DBS = 64
_init_lock = threading.RLock()
_initialized_dbs: set[tuple[str, int, int, int]] = set()

SCHEMA_V1 = """
CREATE TABLE IF NOT EXISTS snapshots (
    device TEXT PRIMARY KEY,
    seq INTEGER,
    received REAL,
    payload TEXT
);
CREATE TABLE IF NOT EXISTS users (
    id TEXT PRIMARY KEY,
    name TEXT UNIQUE NOT NULL,
    salt TEXT NOT NULL,
    password TEXT NOT NULL,
    recovery TEXT NOT NULL,
    public_fields TEXT NOT NULL DEFAULT '[]'
);
CREATE TABLE IF NOT EXISTS sessions (
    token_hash TEXT PRIMARY KEY,
    uid TEXT NOT NULL,
    expires REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS user_devices (
    id TEXT PRIMARY KEY,
    uid TEXT NOT NULL,
    label TEXT NOT NULL,
    token_hash TEXT NOT NULL,
    platform TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS qq_bindings (
    qq TEXT PRIMARY KEY,
    uid TEXT UNIQUE NOT NULL
);
CREATE TABLE IF NOT EXISTS group_grants (
    uid TEXT NOT NULL,
    group_id TEXT NOT NULL,
    fields TEXT NOT NULL,
    PRIMARY KEY(uid, group_id)
);
CREATE TABLE IF NOT EXISTS bind_codes (
    code_hash TEXT PRIMARY KEY,
    uid TEXT NOT NULL,
    group_id TEXT NOT NULL,
    expires REAL NOT NULL,
    candidate TEXT
);
CREATE TABLE IF NOT EXISTS device_enrollments (
    uid TEXT NOT NULL,
    enrollment_id TEXT NOT NULL,
    session_hash TEXT NOT NULL,
    nonce TEXT NOT NULL,
    device TEXT NOT NULL,
    platform TEXT NOT NULL,
    PRIMARY KEY(uid, enrollment_id)
);
CREATE TABLE IF NOT EXISTS native_sessions (
    token_hash TEXT PRIMARY KEY,
    uid TEXT NOT NULL,
    expires REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS account_revisions (
    uid TEXT PRIMARY KEY,
    revision INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS auth_limits (
    bucket TEXT PRIMARY KEY,
    count INTEGER NOT NULL,
    expires REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS usage_history (
    device TEXT PRIMARY KEY,
    received REAL NOT NULL,
    payload TEXT NOT NULL
);
"""


def _migrate_v1(conn: sqlite3.Connection) -> None:
    conn.executescript(SCHEMA_V1)


MIGRATIONS: list[tuple[int, Callable[[sqlite3.Connection], None]]] = [
    (1, _migrate_v1),
]
LATEST_SCHEMA_VERSION = MIGRATIONS[-1][0]


def _current_db_path() -> str | os.PathLike[str]:
    from . import app as app_mod

    return app_mod.DB


def clear_cache() -> None:
    with _init_lock:
        _initialized_dbs.clear()


def _cache_key(resolved: str) -> tuple[str, int, int, int] | None:
    try:
        st = os.stat(resolved)
    except OSError:
        return None
    return (resolved, st.st_dev, st.st_ino, LATEST_SCHEMA_VERSION)


def run_migrations(
    conn: sqlite3.Connection,
    migrations: list[tuple[int, Callable[[sqlite3.Connection], None]]] | None = None,
) -> int:
    """Run sequential migrations keyed by PRAGMA user_version and return final version."""
    steps = MIGRATIONS if migrations is None else migrations
    current = int(conn.execute("PRAGMA user_version").fetchone()[0])
    for version, fn in steps:
        if current < version:
            fn(conn)
            conn.execute(f"PRAGMA user_version = {int(version)}")
            current = version
    return current


def ensure_initialized(db_path: str | os.PathLike[str] | None = None) -> str:
    """Ensure the SQLite DB at `db_path` (or `server.app.DB`) has WAL enabled and migrations applied."""
    target = str(_current_db_path() if db_path is None else db_path)
    is_memory = target == ":memory:" or target.startswith("file:")
    resolved = target if is_memory else str(Path(target).resolve())

    if not is_memory:
        key = _cache_key(resolved)
        if key is not None:
            with _init_lock:
                if key in _initialized_dbs:
                    return resolved

    with _init_lock:
        if not is_memory:
            key = _cache_key(resolved)
            if key is not None and key in _initialized_dbs:
                return resolved

        init_conn = sqlite3.connect(target, timeout=5)
        try:
            init_conn.execute("PRAGMA journal_mode=WAL")
            run_migrations(init_conn)
            init_conn.commit()
        finally:
            init_conn.close()

        if not is_memory:
            key = _cache_key(resolved)
            if key is not None:
                if len(_initialized_dbs) >= _MAX_TRACKED_DBS:
                    _initialized_dbs.clear()
                _initialized_dbs.add(key)
    return resolved


@contextmanager
def db(db_path: str | os.PathLike[str] | None = None):
    """Yield an auto-committing SQLite connection after ensuring schema initialization."""
    target = str(_current_db_path() if db_path is None else db_path)
    ensure_initialized(target)
    conn = sqlite3.connect(target, timeout=5)
    try:
        with conn:
            yield conn
    finally:
        conn.close()


def cleanup_expired(conn: sqlite3.Connection, now: float | None = None) -> dict[str, int]:
    """Prune expired usage_history (>30d), sessions, native_sessions, bind_codes, and auth_limits."""
    ts = time.time() if now is None else now
    if not conn.in_transaction:
        conn.execute("BEGIN IMMEDIATE")
    counts = {
        "usage_history": conn.execute(
            "DELETE FROM usage_history WHERE received < ?", (ts - 30 * 86400,)
        ).rowcount,
        "sessions": conn.execute("DELETE FROM sessions WHERE expires < ?", (ts,)).rowcount,
        "native_sessions": conn.execute(
            "DELETE FROM native_sessions WHERE expires < ?", (ts,)
        ).rowcount,
        "bind_codes": conn.execute("DELETE FROM bind_codes WHERE expires < ?", (ts,)).rowcount,
        "auth_limits": conn.execute("DELETE FROM auth_limits WHERE expires < ?", (ts,)).rowcount,
    }
    return counts
