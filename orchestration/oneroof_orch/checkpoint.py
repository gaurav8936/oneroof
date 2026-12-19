"""ONR-190 · Checkpointer builders for One Roof graphs, chosen by URL.

Same shape as the Veylan agents repo (``conversations.checkpoint``): one ``get_checkpointer(url)`` that every graph
factory accepts, so a graph moves between repos without touching its storage code.

* ``memory://``                 → ``InMemorySaver`` (tests)
* ``sqlite:///<path>`` or a path → ``SqliteSaver`` (One Roof on the Mac today; the app passes a path)
* ``postgresql://…``            → ``PostgresSaver`` (Veylan's servers; needs langgraph-checkpoint-postgres + psycopg)
"""

from __future__ import annotations

import sqlite3
from pathlib import Path

from langgraph.checkpoint.base import BaseCheckpointSaver
from langgraph.checkpoint.memory import InMemorySaver
from langgraph.checkpoint.sqlite import SqliteSaver

MEMORY_URL = "memory://"
_SQLITE_PREFIX = "sqlite:///"
_POSTGRES_PREFIXES = ("postgresql://", "postgres://")


def sqlite_path(url: str) -> str:
    """The file a SQLite URL (or a bare path) points at."""
    return url[len(_SQLITE_PREFIX) :] if url.startswith(_SQLITE_PREFIX) else url


def build_sqlite_checkpointer(path: str) -> BaseCheckpointSaver:
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    saver = SqliteSaver(sqlite3.connect(path, check_same_thread=False))
    saver.setup()
    return saver


def build_postgres_checkpointer(url: str, *, setup: bool = False) -> BaseCheckpointSaver:
    try:
        import psycopg  # noqa: PLC0415  # optional extra, imported only for a postgres URL
        from langgraph.checkpoint.postgres import PostgresSaver  # noqa: PLC0415
        from psycopg.rows import dict_row  # noqa: PLC0415
    except ImportError as exc:  # not a default dependency (ONR-190 S2 adds a `postgres` extra)
        raise RuntimeError("postgres checkpointer needs langgraph-checkpoint-postgres and psycopg installed") from exc
    conn = psycopg.connect(url, autocommit=True, prepare_threshold=0, row_factory=dict_row)
    saver = PostgresSaver(conn)
    if setup:
        saver.setup()
    return saver


def get_checkpointer(url: str, *, setup: bool = False) -> BaseCheckpointSaver:
    """Return the checkpointer a URL names (see the module docstring)."""
    if url == MEMORY_URL:
        return InMemorySaver()
    if url.startswith(_POSTGRES_PREFIXES):
        return build_postgres_checkpointer(url, setup=setup)
    return build_sqlite_checkpointer(sqlite_path(url))
