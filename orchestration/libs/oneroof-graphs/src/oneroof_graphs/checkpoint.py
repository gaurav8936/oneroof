"""Checkpointer builders for One Roof graphs, chosen by URL.

Same shape as Veylan's ``conversations.checkpoint``: graph factories take any ``BaseCheckpointSaver``, and callers
pick one by URL, so a graph moves between apps without touching its storage code.

* ``memory://``                  → ``InMemorySaver`` (tests)
* ``sqlite:///<path>`` or a path → ``SqliteSaver`` / ``AsyncSqliteSaver`` (the One Roof Mac app; extra ``sqlite``)
* ``postgresql://…``             → ``PostgresSaver`` / ``AsyncPostgresSaver`` (servers; extra ``postgres``)

``encrypted=True`` wraps the serializer with ``EncryptedSerializer.from_pycryptodome_aes()`` (key in
``LANGGRAPH_AES_KEY``; extra ``encryption``).
"""

from __future__ import annotations

import sqlite3
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from pathlib import Path

from langgraph.checkpoint.base import BaseCheckpointSaver
from langgraph.checkpoint.memory import InMemorySaver
from langgraph.checkpoint.serde.encrypted import EncryptedSerializer

MEMORY_URL = "memory://"
SQLITE_PREFIX = "sqlite:///"
POSTGRES_PREFIXES = ("postgresql://", "postgres://")


def is_postgres(url: str) -> bool:
    return url.startswith(POSTGRES_PREFIXES)


def sqlite_path(url: str) -> str:
    """The file a SQLite URL (or a bare path) points at."""
    return url.removeprefix(SQLITE_PREFIX)


def _build_serializer(encrypted: bool) -> EncryptedSerializer | None:
    return EncryptedSerializer.from_pycryptodome_aes() if encrypted else None


def _missing(extra: str) -> RuntimeError:
    return RuntimeError(f"this checkpointer needs the '{extra}' extra: oneroof-graphs[{extra}]")


def build_sqlite_checkpointer(path: str, *, encrypted: bool = False) -> BaseCheckpointSaver:
    """Create a synchronous SQLite checkpointer (tables are created here)."""
    try:
        from langgraph.checkpoint.sqlite import SqliteSaver  # noqa: PLC0415  # optional extra
    except ImportError as exc:
        raise _missing("sqlite") from exc
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    saver = SqliteSaver(
        sqlite3.connect(path, check_same_thread=False), serde=_build_serializer(encrypted)
    )
    saver.setup()
    return saver


def build_checkpointer(
    db_url: str, *, setup: bool = False, encrypted: bool = False
) -> BaseCheckpointSaver:
    """Create a synchronous checkpointer for a Postgres or SQLite URL."""
    if not is_postgres(db_url):
        return build_sqlite_checkpointer(sqlite_path(db_url), encrypted=encrypted)
    try:
        import psycopg  # noqa: PLC0415  # optional extra
        from langgraph.checkpoint.postgres import PostgresSaver  # noqa: PLC0415
        from psycopg.rows import dict_row  # noqa: PLC0415
    except ImportError as exc:
        raise _missing("postgres") from exc
    conn = psycopg.connect(
        db_url,
        autocommit=True,
        prepare_threshold=0,
        row_factory=dict_row,  # pyright: ignore[reportArgumentType]
    )
    saver = PostgresSaver(conn, serde=_build_serializer(encrypted))  # pyright: ignore[reportArgumentType]
    if setup:
        saver.setup()
    return saver


def get_checkpointer(
    db_url: str, *, setup: bool = False, encrypted: bool = False
) -> BaseCheckpointSaver:
    """Return the synchronous checkpointer a URL names; ``memory://`` gives an in-memory one."""
    if db_url == MEMORY_URL:
        return InMemorySaver()
    return build_checkpointer(db_url, setup=setup, encrypted=encrypted)


@asynccontextmanager
async def async_checkpointer(
    db_url: str, *, setup: bool = False, encrypted: bool = False
) -> AsyncIterator[BaseCheckpointSaver]:
    """Open the async checkpointer a URL names for one unit of work, and close its connection after.

    A long-running server keeps one open (Veylan's ``build_async_checkpointer``); a short process such as One
    Roof's CLI opens one per call, so nothing keeps the process alive at exit.
    """
    serde = _build_serializer(encrypted)
    if db_url == MEMORY_URL:
        yield InMemorySaver()
        return
    if is_postgres(db_url):
        try:
            from langgraph.checkpoint.postgres.aio import AsyncPostgresSaver  # noqa: PLC0415
            from psycopg import AsyncConnection  # noqa: PLC0415
            from psycopg.rows import dict_row  # noqa: PLC0415
        except ImportError as exc:
            raise _missing("postgres") from exc
        conn = await AsyncConnection.connect(
            db_url,
            autocommit=True,
            prepare_threshold=0,
            row_factory=dict_row,  # pyright: ignore[reportArgumentType]
        )
        try:
            saver = AsyncPostgresSaver(conn, serde=serde)  # pyright: ignore[reportArgumentType]
            if setup:
                await saver.setup()
            yield saver
        finally:
            await conn.close()
        return
    try:
        import aiosqlite  # noqa: PLC0415  # optional extra
        from langgraph.checkpoint.sqlite.aio import AsyncSqliteSaver  # noqa: PLC0415
    except ImportError as exc:
        raise _missing("sqlite") from exc
    path = sqlite_path(db_url)
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    async with aiosqlite.connect(path) as conn:
        saver = AsyncSqliteSaver(conn, serde=serde)
        await saver.setup()
        yield saver
