"""The review-decision graph: native parity, the decision log, and the owner gate (interrupt / resume)."""

import itertools
from pathlib import Path
from typing import Literal

import pytest
from oneroof_graphs.checkpoint import MEMORY_URL
from oneroof_graphs.review_decision import service
from oneroof_graphs.review_decision.events import (
    ChangeEvent,
    OwnerAnswer,
    StepRequest,
    VerdictsEvent,
    decide_native,
)

MERGED: tuple[Literal["PASS", "FINDINGS", "ERROR", "PENDING"], ...] = (
    "PASS",
    "FINDINGS",
    "ERROR",
    "PENDING",
)
NEW_CHANGE = ChangeEvent(
    phase="awaitingDeliverable",
    fingerprint="a",
    rounds_this_change=0,
    round_limit=3,
    next_round_starts_new_change=True,
)
FINDINGS_AT_LIMIT = VerdictsEvent(
    round=3, rounds_this_change=3, round_limit=3, merged="FINDINGS", fingerprint="a"
)
NEXT_CHANGE = ChangeEvent(
    phase="needsDecision",
    fingerprint="b",
    last_reviewed_fingerprint="a",
    rounds_this_change=3,
    round_limit=3,
    next_round_starts_new_change=True,
)


def _db(tmp_path: Path) -> str:
    return f"sqlite:///{tmp_path / 'r.sqlite'}"


async def test_every_event_matches_the_native_rules() -> None:
    changes = [
        ChangeEvent(
            phase=p,
            fingerprint=fp,
            last_reviewed_fingerprint=last,
            rounds_this_change=r,
            round_limit=lim,
            next_round_starts_new_change=new,
        )
        for p, fp, last, r, lim, new in itertools.product(
            ["awaitingDeliverable", "reviewing", "fixing", "passed", "needsDecision"],
            ["", "f2"],
            [None, "f2", "f1"],
            [0, 1, 3],
            [1, 3],
            [True, False],
        )
    ]
    verdicts = [
        VerdictsEvent(
            round=max(1, r), rounds_this_change=r, round_limit=lim, merged=m, fingerprint="f"
        )
        for m, r, lim in itertools.product(MERGED, [0, 1, 2, 3, 5], [1, 3, 5])
    ]
    for i, e in enumerate([*changes, *verdicts]):
        r = await service.astep(StepRequest(session_id=f"s{i}", event=e), MEMORY_URL)
        assert (r.decision, r.next_phase, r.send_fix_to_lead, r.reason) == decide_native(e), e


async def test_ask_owner_pauses_at_the_owner_gate(tmp_path: Path) -> None:
    db = _db(tmp_path)
    await service.astep(StepRequest(session_id="S", event=NEW_CHANGE), db)
    r = await service.astep(StepRequest(session_id="S", event=FINDINGS_AT_LIMIT), db)
    assert (r.decision, r.next_phase) == ("ask_owner", "needsDecision")
    pending = await service.apending_owner_question("S", db)
    assert pending is not None
    assert pending["decision"] == "ask_owner"
    assert pending["fingerprint"] == "a"


async def test_the_owners_answer_resumes_the_gate_and_is_logged(tmp_path: Path) -> None:
    db = _db(tmp_path)
    await service.astep(StepRequest(session_id="S", event=FINDINGS_AT_LIMIT), db)
    res = await service.aresume("S", OwnerAnswer(action="another_round", note="one more"), db)
    assert (res.next_phase, res.send_fix_to_lead) == ("fixing", True)
    assert res.reason == "the owner chose another_round: one more"
    log = await service.ahistory("S", db)
    assert [(d["event"], d["decision"]) for d in log] == [
        ("verdicts", "ask_owner"),
        ("owner", "another_round"),
    ]
    assert await service.apending_owner_question("S", db) is None


async def test_resume_without_a_pause_is_refused(tmp_path: Path) -> None:
    db = _db(tmp_path)
    await service.astep(StepRequest(session_id="S", event=NEW_CHANGE), db)
    with pytest.raises(ValueError, match="no paused owner decision"):
        await service.aresume("S", OwnerAnswer(action="approve"), db)


async def test_a_new_change_while_paused_starts_fresh_and_drops_the_pause(tmp_path: Path) -> None:
    db = _db(tmp_path)
    await service.astep(StepRequest(session_id="S", event=FINDINGS_AT_LIMIT), db)
    r = await service.astep(StepRequest(session_id="S", event=NEXT_CHANGE), db)
    assert r.decision == "start_round"
    assert await service.apending_owner_question("S", db) is None
    assert [d["decision"] for d in await service.ahistory("S", db)] == ["ask_owner", "start_round"]


def test_sync_wrappers_match_the_async_api(tmp_path: Path) -> None:
    db = _db(tmp_path)
    assert service.step(StepRequest(session_id="S", event=NEW_CHANGE), db).decision == "start_round"
    assert [d["decision"] for d in service.history("S", db)] == ["start_round"]
    assert service.pending_owner_question("S", db) is None
