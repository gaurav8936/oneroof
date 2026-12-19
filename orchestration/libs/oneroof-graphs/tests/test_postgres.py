"""The review-decision graph on a real Postgres server (Veylan's production storage).

Runs only when ``ONEROOF_GRAPHS_TEST_POSTGRES_URL`` names a throwaway database, e.g.
``postgresql://postgres:pw@localhost:55432/postgres`` from ``docker run --rm -p 55432:5432
-e POSTGRES_PASSWORD=pw postgres:16-alpine``.
"""

import importlib.util
import os
import uuid

import pytest
from oneroof_graphs.checkpoint import async_checkpointer, get_checkpointer
from oneroof_graphs.review_decision import service
from oneroof_graphs.review_decision.events import (
    ChangeEvent,
    OwnerAnswer,
    StepRequest,
    VerdictsEvent,
)

URL = os.environ.get("ONEROOF_GRAPHS_TEST_POSTGRES_URL", "")
HAS_POSTGRES = importlib.util.find_spec("langgraph.checkpoint.postgres") is not None
pytestmark = [
    pytest.mark.skipif(not URL, reason="set ONEROOF_GRAPHS_TEST_POSTGRES_URL to run"),
    pytest.mark.skipif(not HAS_POSTGRES, reason="needs the 'postgres' extra"),
]


@pytest.fixture(scope="module", autouse=True)
def tables() -> None:
    get_checkpointer(URL, setup=True)


async def test_async_saver_is_postgres() -> None:
    from langgraph.checkpoint.postgres.aio import AsyncPostgresSaver

    async with async_checkpointer(URL) as saver:
        assert isinstance(saver, AsyncPostgresSaver)


async def test_a_session_runs_pauses_and_resumes_on_postgres() -> None:
    session = f"pg-{uuid.uuid4()}"
    change = ChangeEvent(
        phase="awaitingDeliverable",
        fingerprint="a",
        rounds_this_change=0,
        round_limit=1,
        next_round_starts_new_change=True,
    )
    limit = VerdictsEvent(
        round=1, rounds_this_change=1, round_limit=1, merged="FINDINGS", fingerprint="a"
    )
    assert (
        await service.astep(StepRequest(session_id=session, event=change), URL)
    ).decision == "start_round"
    assert (
        await service.astep(StepRequest(session_id=session, event=limit), URL)
    ).decision == "ask_owner"
    assert await service.apending_owner_question(session, URL) is not None
    res = await service.aresume(session, OwnerAnswer(action="approve"), URL)
    assert res.next_phase == "passed"
    log = [d["decision"] for d in await service.ahistory(session, URL)]
    assert log == ["start_round", "ask_owner", "approve"]


def test_sync_wrappers_on_postgres() -> None:
    session = f"pg-{uuid.uuid4()}"
    change = ChangeEvent(
        phase="awaitingDeliverable",
        fingerprint="a",
        rounds_this_change=0,
        round_limit=3,
        next_round_starts_new_change=True,
    )
    assert service.step(StepRequest(session_id=session, event=change), URL).decisions_recorded == 1
