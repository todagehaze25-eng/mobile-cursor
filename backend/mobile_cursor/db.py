from __future__ import annotations

import json
from contextlib import asynccontextmanager
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, AsyncIterator

import aiosqlite

from .config import get_settings

SCHEMA_SQL = """
PRAGMA journal_mode=WAL;
PRAGMA foreign_keys=ON;

CREATE TABLE IF NOT EXISTS api_profiles (
    id              TEXT PRIMARY KEY,
    name            TEXT NOT NULL,
    protocol        TEXT NOT NULL,
    base_url        TEXT NOT NULL,
    api_key_enc     TEXT,
    custom_headers  TEXT DEFAULT '{}',
    models_json     TEXT DEFAULT '[]',
    is_default      INTEGER DEFAULT 0,
    created_at      TEXT NOT NULL,
    updated_at      TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS model_roles (
    id              INTEGER PRIMARY KEY CHECK (id = 1),
    primary_profile_id   TEXT,
    primary_model        TEXT,
    background_profile_id TEXT,
    background_model     TEXT,
    updated_at      TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS chats (
    id              TEXT PRIMARY KEY,
    title           TEXT NOT NULL DEFAULT 'New Chat',
    status          TEXT NOT NULL DEFAULT 'active',
    workspace_path  TEXT NOT NULL,
    profile_id      TEXT,
    model           TEXT,
    git_remote      TEXT,
    git_branch      TEXT,
    tmux_session    TEXT,
    env_json        TEXT DEFAULT '{}',
    last_error      TEXT,
    created_at      TEXT NOT NULL,
    updated_at      TEXT NOT NULL,
    last_activity   TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS messages (
    id              TEXT PRIMARY KEY,
    chat_id         TEXT NOT NULL REFERENCES chats(id) ON DELETE CASCADE,
    role            TEXT NOT NULL,
    content         TEXT NOT NULL DEFAULT '',
    thinking        TEXT,
    tool_calls_json TEXT,
    tool_call_id    TEXT,
    tokens_in       INTEGER DEFAULT 0,
    tokens_out      INTEGER DEFAULT 0,
    created_at      TEXT NOT NULL,
    sequence        INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_messages_chat_seq ON messages(chat_id, sequence);

CREATE TABLE IF NOT EXISTS context_summaries (
    id              TEXT PRIMARY KEY,
    chat_id         TEXT NOT NULL REFERENCES chats(id) ON DELETE CASCADE,
    summary_md      TEXT NOT NULL,
    covered_until_seq INTEGER NOT NULL,
    files_touched   TEXT DEFAULT '[]',
    decisions       TEXT DEFAULT '[]',
    open_bugs       TEXT DEFAULT '[]',
    test_results    TEXT DEFAULT '[]',
    next_steps      TEXT DEFAULT '[]',
    created_at      TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_summaries_chat ON context_summaries(chat_id, covered_until_seq DESC);

CREATE TABLE IF NOT EXISTS mcp_servers (
    id              TEXT PRIMARY KEY,
    name            TEXT NOT NULL,
    transport       TEXT NOT NULL,
    command         TEXT,
    args_json       TEXT DEFAULT '[]',
    env_json        TEXT DEFAULT '{}',
    url             TEXT,
    headers_json    TEXT DEFAULT '{}',
    preset_key      TEXT,
    enabled_global  INTEGER DEFAULT 1,
    created_at      TEXT NOT NULL,
    updated_at      TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS chat_mcp (
    chat_id         TEXT NOT NULL REFERENCES chats(id) ON DELETE CASCADE,
    mcp_server_id   TEXT NOT NULL REFERENCES mcp_servers(id) ON DELETE CASCADE,
    enabled         INTEGER DEFAULT 1,
    PRIMARY KEY (chat_id, mcp_server_id)
);

CREATE TABLE IF NOT EXISTS approvals (
    id              TEXT PRIMARY KEY,
    chat_id         TEXT NOT NULL REFERENCES chats(id) ON DELETE CASCADE,
    command         TEXT NOT NULL,
    reason          TEXT NOT NULL,
    risk_level      TEXT NOT NULL DEFAULT 'high',
    status          TEXT NOT NULL DEFAULT 'pending',
    created_at      TEXT NOT NULL,
    resolved_at     TEXT
);

CREATE TABLE IF NOT EXISTS agent_runs (
    id              TEXT PRIMARY KEY,
    chat_id         TEXT NOT NULL REFERENCES chats(id) ON DELETE CASCADE,
    status          TEXT NOT NULL DEFAULT 'running',
    started_at      TEXT NOT NULL,
    finished_at     TEXT,
    progress_label  TEXT DEFAULT 'Working…',
    error           TEXT
);

CREATE TABLE IF NOT EXISTS settings (
    key             TEXT PRIMARY KEY,
    value           TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS push_devices (
    id              TEXT PRIMARY KEY,
    apns_token      TEXT NOT NULL UNIQUE,
    platform        TEXT DEFAULT 'ios',
    created_at      TEXT NOT NULL,
    updated_at      TEXT NOT NULL
);
"""


def utcnow() -> str:
    return datetime.now(timezone.utc).isoformat()


def jdumps(obj: Any) -> str:
    return json.dumps(obj, ensure_ascii=False)


def jloads(raw: str | None, default: Any = None) -> Any:
    if raw is None or raw == "":
        return default if default is not None else None
    return json.loads(raw)


class Database:
    def __init__(self, path: str | None = None) -> None:
        self.path = path or get_settings().db_path
        self._conn: aiosqlite.Connection | None = None

    async def connect(self) -> None:
        Path(self.path).parent.mkdir(parents=True, exist_ok=True)
        self._conn = await aiosqlite.connect(self.path)
        self._conn.row_factory = aiosqlite.Row
        await self._conn.executescript(SCHEMA_SQL)
        await self._conn.commit()
        # ensure singleton model_roles row
        cur = await self._conn.execute("SELECT id FROM model_roles WHERE id=1")
        if await cur.fetchone() is None:
            await self._conn.execute(
                "INSERT INTO model_roles (id, updated_at) VALUES (1, ?)",
                (utcnow(),),
            )
            await self._conn.commit()

    async def close(self) -> None:
        if self._conn:
            await self._conn.close()
            self._conn = None

    @property
    def conn(self) -> aiosqlite.Connection:
        if not self._conn:
            raise RuntimeError("Database not connected")
        return self._conn

    async def execute(self, sql: str, params: tuple | list = ()) -> aiosqlite.Cursor:
        cur = await self.conn.execute(sql, params)
        await self.conn.commit()
        return cur

    async def executemany(self, sql: str, seq: list) -> None:
        await self.conn.executemany(sql, seq)
        await self.conn.commit()

    async def fetchone(self, sql: str, params: tuple | list = ()) -> dict | None:
        cur = await self.conn.execute(sql, params)
        row = await cur.fetchone()
        return dict(row) if row else None

    async def fetchall(self, sql: str, params: tuple | list = ()) -> list[dict]:
        cur = await self.conn.execute(sql, params)
        rows = await cur.fetchall()
        return [dict(r) for r in rows]

    @asynccontextmanager
    async def transaction(self) -> AsyncIterator[aiosqlite.Connection]:
        try:
            yield self.conn
            await self.conn.commit()
        except Exception:
            await self.conn.rollback()
            raise


db = Database()
