"""ONR-149 · The live review-loop decision step: both opt-in engines decide exactly as native does."""

from __future__ import annotations

import itertools
import json
import subprocess
import sys
from typing import Literal

import pytest
from oneroof_graphs.review_decision.events import (
    ChangeEvent,
    Engine,
    StepRequest,
    VerdictsEvent,
    decide_native,
)
from oneroof_orch import engines

MERGED: tuple[Literal["PASS", "FINDINGS", "ERROR", "PENDING"], ...] = (
    "PASS",
    "FINDINGS",
    "ERROR",
    "PENDING",
)
OPT_IN = [Engine.OPENAI_AGENTS, Engine.LANGGRAPH]


def change_events() -> list[ChangeEvent]:
    out = []
    for phase, fp, last, rounds, limit, new in itertools.product(
        ["awaitingDeliverable", "reviewing", "fixing", "passed", "needsDecision"],
        ["", "f2"],
        [None, "f2", "f1"],
        [0, 1, 3],
        [1, 3],
        [True, False],
    ):
        out.append(
            ChangeEvent(
                phase=phase,
                fingerprint=fp,
                last_reviewed_fingerprint=last,
                rounds_this_change=rounds,
                round_limit=limit,
                next_round_starts_new_change=new,
            )
        )
    return out


def verdict_events() -> list[VerdictsEvent]:
    return [
        VerdictsEvent(
            round=max(1, r), rounds_this_change=r, round_limit=lim, merged=m, fingerprint="f"
        )
        for m, r, lim in itertools.product(MERGED, [0, 1, 2, 3, 5], [1, 3, 5])
    ]


@pytest.mark.parametrize("engine", OPT_IN, ids=lambda e: e.value)
def test_every_event_matches_native(engine: Engine, tmp_path, monkeypatch) -> None:
    monkeypatch.delenv(
        "OPENAI_API_KEY", raising=False
    )  # the SDK engine needs no key and no network
    db = str(tmp_path / "c.sqlite")
    events = change_events() + verdict_events()
    assert len(events) > 300
    for i, e in enumerate(events):
        r = engines.step(engine, StepRequest(session_id=f"s{i}", event=e), db)
        d, phase, fix, reason = decide_native(e)
        assert (r.decision, r.next_phase, r.send_fix_to_lead, r.reason) == (
            d,
            phase,
            fix,
            reason,
        ), (engine, e)
        assert r.engine is engine
        assert r.thread_id.endswith(f":s{i}:{engine.value}")


@pytest.mark.parametrize("engine", OPT_IN, ids=lambda e: e.value)
def test_decisions_survive_a_restart(engine: Engine, tmp_path) -> None:
    db = str(tmp_path / "c.sqlite")
    seq = [
        ChangeEvent(
            phase="awaitingDeliverable",
            fingerprint="a",
            rounds_this_change=0,
            round_limit=3,
            next_round_starts_new_change=True,
        ),
        VerdictsEvent(round=1, rounds_this_change=1, round_limit=3, merged="FINDINGS"),
        ChangeEvent(
            phase="fixing",
            fingerprint="b",
            last_reviewed_fingerprint="a",
            rounds_this_change=1,
            round_limit=3,
            next_round_starts_new_change=False,
        ),
        VerdictsEvent(round=2, rounds_this_change=2, round_limit=3, merged="PASS"),
    ]
    for n, e in enumerate(seq, 1):
        # each step is a fresh process, as the app calls it
        out = subprocess.run(  # noqa: S603  # our own CLI, argv list
            [
                sys.executable,
                "-m",
                "oneroof_orch.cli",
                "review-step",
                "--engine",
                engine.value,
                "--checkpoint-db",
                db,
            ],
            input=StepRequest(session_id="S", event=e).model_dump_json(),
            capture_output=True,
            text=True,
            check=True,
        )
        r = json.loads(out.stdout)
        assert r["decisions_recorded"] == n
    hist = engines.history(engine, "S", db)
    assert [h["decision"] for h in hist] == ["start_round", "fix", "start_round", "pass"]
    other = Engine.LANGGRAPH if engine is Engine.OPENAI_AGENTS else Engine.OPENAI_AGENTS
    assert engines.history(other, "S", db) == []  # engines never share a thread


def test_sdk_guardrail_rejects_a_decision_that_does_not_fit(tmp_path, monkeypatch) -> None:
    from oneroof_orch.engines import openai_agents_review as oa

    from agents.exceptions import OutputGuardrailTripwireTriggered

    monkeypatch.setattr(oa, "_choose", lambda e: ("pass_change", "wrong on purpose"))
    with pytest.raises(OutputGuardrailTripwireTriggered):
        oa.step(
            StepRequest(
                session_id="g",
                event=VerdictsEvent(
                    round=1, rounds_this_change=1, round_limit=3, merged="FINDINGS"
                ),
            ),
            str(tmp_path / "c.sqlite"),
        )


def test_native_is_not_a_python_engine(tmp_path) -> None:
    with pytest.raises(ValueError):
        engines.step(
            Engine.NATIVE,
            StepRequest(session_id="n", event=verdict_events()[0]),
            str(tmp_path / "c.sqlite"),
        )


def test_cli_version_lists_both_engines() -> None:
    out = subprocess.run(
        [sys.executable, "-m", "oneroof_orch.cli", "version"],
        capture_output=True,
        text=True,
        check=True,
    )
    v = json.loads(out.stdout)
    assert v["protocol"] == 1
    assert v["engines"] == ["openai_agents", "langgraph"]
    assert v["versions"]["openai-agents"]
    assert v["versions"]["langgraph"]
