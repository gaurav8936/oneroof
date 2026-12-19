"""The use-case run graph (VLN-270): the walk every engine must match, the held gate, the never rules first, and the
sign-off as an interrupt that a fresh process can resume from the checkpoint."""

from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

import pytest
from langgraph.types import Command
from oneroof_graphs.checkpoint import async_checkpointer
from oneroof_graphs.use_case_run.graph import (
    SIGN_OFF_NODE,
    SOURCE_COMPONENT,
    SignOff,
    UseCaseRunContext,
    build_use_case_run_graph,
    run_config,
    sign_off_pause,
)

STEPS = ["intake_gate", "extract", "match", "decide"]


@dataclass
class FakeExecutor:
    """Runs nothing real: records which steps ran, holds where it is told to."""

    hold_at: str | None = None
    refuse: bool = False
    ran: list[str] = field(default_factory=list)

    async def check_never(self) -> dict[str, Any] | None:
        return (
            {"stopped_at": "never_rules", "why": "asks to approve without a PO"}
            if self.refuse
            else None
        )

    async def run_step(self, key: str) -> dict[str, Any]:
        self.ran.append(key)
        status = "hold" if key == self.hold_at else "ok"
        return {"step": key, "by": "code", "output": {"status": status}}

    def halts_at(self, key: str, record: dict[str, Any]) -> bool:
        return record["output"]["status"] == "hold" and key.endswith("gate")

    def halt_note(self, key: str) -> str:
        return "the step is marked halts: true in the recipe"


def _ctx(ex: FakeExecutor, **kw: Any) -> UseCaseRunContext:
    return UseCaseRunContext(executor=ex, use_case_id="purchase-orders", **kw)


async def test_a_clean_case_walks_every_step_in_order() -> None:
    ex = FakeExecutor()
    out = await build_use_case_run_graph(STEPS).ainvoke({"case_id": "c1"}, context=_ctx(ex))
    assert ex.ran == STEPS
    assert out["walked"] == STEPS
    assert out["stopped_at"] is None
    assert out["why"] is None


async def test_a_never_rule_ends_the_run_before_any_step() -> None:
    ex = FakeExecutor(refuse=True)
    out = await build_use_case_run_graph(STEPS).ainvoke({"case_id": "c1"}, context=_ctx(ex))
    assert ex.ran == []
    assert out["stopped_at"] == "never_rules"
    assert "PO" in (out["why"] or "")


async def test_a_held_gate_ends_the_run_there() -> None:
    ex = FakeExecutor(hold_at="intake_gate")
    out = await build_use_case_run_graph(STEPS).ainvoke({"case_id": "c1"}, context=_ctx(ex))
    assert ex.ran == ["intake_gate"]
    assert out["walked"] == ["intake_gate"]
    assert out["stopped_at"] == "intake_gate"
    assert "held this case for a person" in (out["why"] or "")


async def test_with_stop_on_hold_off_a_hold_does_not_stop_the_walk() -> None:
    ex = FakeExecutor(hold_at="intake_gate")
    out = await build_use_case_run_graph(STEPS).ainvoke(
        {"case_id": "c1"}, context=_ctx(ex, stop_on_hold=False)
    )
    assert ex.ran == STEPS
    assert out["stopped_at"] is None


async def test_a_held_case_never_reaches_the_sign_off() -> None:
    ex = FakeExecutor(hold_at="intake_gate")
    async with async_checkpointer("memory://") as saver:
        g = build_use_case_run_graph(STEPS, sign_off=True, checkpointer=saver)
        out = await g.ainvoke({"case_id": "c1"}, config=run_config("t-held"), context=_ctx(ex))
        snap = await g.aget_state(run_config("t-held"))
    assert out["stopped_at"] == "intake_gate"
    assert not snap.next
    assert not snap.interrupts


async def test_sign_off_pauses_and_a_fresh_graph_resumes_it_from_the_checkpoint(
    tmp_path: Path,
) -> None:
    url = f"sqlite:///{tmp_path / 'runs.sqlite'}"
    cfg = run_config("run-42", use_case_id="purchase-orders")
    ex = FakeExecutor()
    async with async_checkpointer(url) as saver:
        g = build_use_case_run_graph(STEPS, sign_off=True, checkpointer=saver)
        await g.ainvoke({"case_id": "c1"}, config=cfg, context=_ctx(ex))
        snap = await g.aget_state(cfg)
    assert snap.next == (SIGN_OFF_NODE,)
    pause = snap.interrupts[0].value
    assert pause == sign_off_pause("c1", STEPS)
    # Veylan's HumanStep pause keys, so its resume_run can check an answer against the schema
    assert {"step_id", "step_name", "reason", "prompt", "response_schema"} <= set(pause)
    assert pause["reason"] == "approval"
    assert set(pause["response_schema"]["properties"]) == {"verdict", "by", "note"}
    # a new process: a new graph object, the same file, the same thread
    async with async_checkpointer(url) as saver:
        g2 = build_use_case_run_graph(STEPS, sign_off=True, checkpointer=saver)
        out = await g2.ainvoke(
            Command(resume=SignOff(verdict="signed_off", by="ap@mcclatchy.com").model_dump()),
            config=cfg,
            context=_ctx(FakeExecutor()),
        )
        snap2 = await g2.aget_state(cfg)
    assert out["sign_off"] == {"verdict": "signed_off", "by": "ap@mcclatchy.com", "note": ""}
    assert out["walked"] == STEPS
    assert not snap2.next
    assert snap2.metadata is not None


def test_a_send_back_needs_a_note() -> None:
    with pytest.raises(ValueError, match="needs a note"):
        SignOff(verdict="sent_back", by="ap@mcclatchy.com")
    assert SignOff(verdict="sent_back", by="a", note="wrong vendor").note == "wrong vendor"


@pytest.mark.parametrize("steps", [[], ["a", "a"], ["never_rules", "b"], ["a", "sign_off"]])
def test_bad_step_lists_are_refused(steps: list[str]) -> None:
    with pytest.raises(ValueError):
        build_use_case_run_graph(steps)


def test_the_run_config_names_the_component_and_the_thread() -> None:
    assert run_config("t1", use_case_id="u") == {
        "metadata": {"source_component": SOURCE_COMPONENT, "use_case_id": "u"},
        "configurable": {"thread_id": "t1"},
    }
    assert "configurable" not in run_config(None)


async def test_the_named_signers_travel_with_the_pause() -> None:
    async with async_checkpointer("memory://") as saver:
        g = build_use_case_run_graph(STEPS, sign_off=True, checkpointer=saver)
        cfg = run_config("t-signers")
        await g.ainvoke(
            {"case_id": "c9"},
            config=cfg,
            context=_ctx(FakeExecutor(), signers=("ap@mcclatchy.com",)),
        )
        snap = await g.aget_state(cfg)
    assert snap.interrupts[0].value["recipient_user_ids"] == ["ap@mcclatchy.com"]
