"""Checkpointers are chosen by URL, sync and async."""

import importlib.util
from pathlib import Path
from typing import Any

import pytest
from langgraph.checkpoint.memory import InMemorySaver
from oneroof_graphs.checkpoint import (
    MEMORY_URL,
    async_checkpointer,
    get_checkpointer,
    is_postgres,
    sqlite_path,
)

HAS_SQLITE = importlib.util.find_spec("langgraph.checkpoint.sqlite") is not None
HAS_POSTGRES = importlib.util.find_spec("langgraph.checkpoint.postgres") is not None
needs_sqlite = pytest.mark.skipif(not HAS_SQLITE, reason="needs the 'sqlite' extra")


def test_urls_are_read_as_documented() -> None:
    assert sqlite_path("sqlite:///x/y.db") == "x/y.db"
    assert sqlite_path("/abs/y.db") == "/abs/y.db"
    assert is_postgres("postgresql://h/db")
    assert is_postgres("postgres://h/db")
    assert not is_postgres("/abs/y.db")


def test_memory_url_gives_an_in_memory_saver() -> None:
    assert isinstance(get_checkpointer(MEMORY_URL), InMemorySaver)


@needs_sqlite
def test_a_path_and_a_sqlite_url_give_a_sqlite_saver(tmp_path: Path) -> None:
    from langgraph.checkpoint.sqlite import SqliteSaver

    assert isinstance(get_checkpointer(str(tmp_path / "a.sqlite")), SqliteSaver)
    assert isinstance(get_checkpointer(f"sqlite:///{tmp_path / 'b.sqlite'}"), SqliteSaver)


async def test_async_memory_saver() -> None:
    async with async_checkpointer(MEMORY_URL) as saver:
        assert isinstance(saver, InMemorySaver)


@needs_sqlite
async def test_async_sqlite_saver_creates_its_folder_and_tables(tmp_path: Path) -> None:
    from langgraph.checkpoint.sqlite.aio import AsyncSqliteSaver

    db = tmp_path / "deep" / "c.sqlite"
    async with async_checkpointer(str(db)) as saver:
        assert isinstance(saver, AsyncSqliteSaver)
        assert [t async for t in saver.alist(None)] == []
    assert db.exists()


@pytest.mark.skipif(HAS_POSTGRES, reason="the 'postgres' extra is installed")
def test_postgres_without_the_extra_names_the_extra() -> None:
    with pytest.raises(RuntimeError, match=r"oneroof-graphs\[postgres\]"):
        get_checkpointer("postgresql://localhost/none")


@pytest.mark.skipif(HAS_POSTGRES, reason="the 'postgres' extra is installed")
async def test_async_postgres_without_the_extra_names_the_extra() -> None:
    with pytest.raises(RuntimeError, match=r"oneroof-graphs\[postgres\]"):
        async with async_checkpointer("postgresql://localhost/none"):
            pass


def _stored_bytes(folder: Path) -> bytes:
    """Everything SQLite wrote (the database and any journal files)."""
    return b"".join(f.read_bytes() for f in folder.iterdir())


HAS_AES = importlib.util.find_spec("Crypto") is not None


@needs_sqlite
@pytest.mark.skipif(not HAS_AES, reason="needs the 'encryption' extra")
async def test_encrypted_checkpoints_round_trip_and_hide_the_text(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    from oneroof_graphs.review_decision.graph import (
        ReviewDecisionContext,
        build_review_decision_graph,
    )

    monkeypatch.setenv("LANGGRAPH_AES_KEY", "0123456789abcdef")
    db = tmp_path / "enc.sqlite"
    event = {
        "kind": "change",
        "phase": "awaitingDeliverable",
        "fingerprint": "secret-fingerprint",
        "rounds_this_change": 0,
        "round_limit": 3,
        "next_round_starts_new_change": True,
    }
    cfg: Any = {"configurable": {"thread_id": "t"}}
    async with async_checkpointer(str(db), encrypted=True) as saver:
        app = build_review_decision_graph(checkpointer=saver)
        out = await app.ainvoke(
            {"event": event}, cfg, context=ReviewDecisionContext(session_id="t")
        )
        assert out["decision"] == "start_round"
    assert b"secret-fingerprint" not in _stored_bytes(tmp_path)
    async with async_checkpointer(str(db), encrypted=True) as saver:
        state = await build_review_decision_graph(checkpointer=saver).aget_state(cfg)
    assert state.values["decisions"][0]["fingerprint"] == "secret-fingerprint"
