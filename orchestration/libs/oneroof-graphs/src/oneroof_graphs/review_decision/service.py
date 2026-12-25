"""Run the review-decision graph for one session: async first, with sync wrappers for short-lived callers.

The thread id per session is ``oneroof:v1:review_loop:<session>:langgraph`` (unchanged since ONR-149), and storage is
any checkpointer URL (``oneroof_graphs.checkpoint``).
"""

from __future__ import annotations

import asyncio
from typing import Any

from langgraph.types import Command

from oneroof_graphs.checkpoint import async_checkpointer
from oneroof_graphs.review_decision.events import (
    Engine,
    OwnerAnswer,
    OwnerResult,
    StepRequest,
    StepResult,
    thread_id_for,
)
from oneroof_graphs.review_decision.graph import (
    ReviewDecisionContext,
    ReviewDecisionInput,
    build_review_decision_graph,
)

SOURCE_COMPONENT = "oneroof_graphs.review_decision"
RECURSION_LIMIT = 10


def _config(session_id: str) -> dict[str, Any]:
    return {
        "configurable": {"thread_id": thread_id_for(Engine.LANGGRAPH, session_id)},
        "recursion_limit": RECURSION_LIMIT,
        "metadata": {"source_component": SOURCE_COMPONENT, "session_id": session_id},
    }


async def astep(req: StepRequest, db_url: str) -> StepResult:
    """Decide one event for a session and record it on the session's thread."""
    async with async_checkpointer(db_url) as saver:
        app = build_review_decision_graph(checkpointer=saver)
        out = await app.ainvoke(
            ReviewDecisionInput(event=req.event.model_dump()),
            config=_config(req.session_id),  # pyright: ignore[reportArgumentType]
            context=ReviewDecisionContext(session_id=req.session_id),
        )
    return StepResult(
        engine=Engine.LANGGRAPH,
        thread_id=thread_id_for(Engine.LANGGRAPH, req.session_id),
        event=req.event.kind,
        decision=out["decision"],
        next_phase=out["next_phase"],
        send_fix_to_lead=out["send_fix_to_lead"],
        reason=out["reason"],
        decisions_recorded=len(out.get("decisions", [])),
    )


async def ahistory(session_id: str, db_url: str) -> list[dict[str, Any]]:
    """The session's recorded decisions, oldest first."""
    async with async_checkpointer(db_url) as saver:
        app = build_review_decision_graph(checkpointer=saver)
        state = await app.aget_state(_config(session_id))  # pyright: ignore[reportArgumentType]
    return list((state.values or {}).get("decisions", []))


async def apending_owner_question(session_id: str, db_url: str) -> dict[str, Any] | None:
    """The question the paused owner gate is waiting on, or None when nothing is paused."""
    async with async_checkpointer(db_url) as saver:
        app = build_review_decision_graph(checkpointer=saver)
        state = await app.aget_state(_config(session_id))  # pyright: ignore[reportArgumentType]
    for task in state.tasks:
        for intr in task.interrupts:
            return dict(intr.value)
    return None


async def aresume(session_id: str, answer: OwnerAnswer, db_url: str) -> OwnerResult:
    """Resume a paused ``ask_owner`` decision with the owner's answer."""
    async with async_checkpointer(db_url) as saver:
        app = build_review_decision_graph(checkpointer=saver)
        cfg = _config(session_id)
        state = await app.aget_state(cfg)  # pyright: ignore[reportArgumentType]
        if "owner_gate" not in state.next:
            msg = f"session {session_id} has no paused owner decision"
            raise ValueError(msg)
        out = await app.ainvoke(
            Command(resume=answer.model_dump()),
            config=cfg,  # pyright: ignore[reportArgumentType]
            context=ReviewDecisionContext(session_id=session_id),
        )
    return OwnerResult(
        engine=Engine.LANGGRAPH,
        thread_id=thread_id_for(Engine.LANGGRAPH, session_id),
        action=answer.action,
        next_phase=out["next_phase"],
        send_fix_to_lead=out["send_fix_to_lead"],
        reason=out["reason"],
        decisions_recorded=len(out.get("decisions", [])),
    )


def step(req: StepRequest, db_url: str) -> StepResult:
    return asyncio.run(astep(req, db_url))


def history(session_id: str, db_url: str) -> list[dict[str, Any]]:
    return asyncio.run(ahistory(session_id, db_url))


def pending_owner_question(session_id: str, db_url: str) -> dict[str, Any] | None:
    return asyncio.run(apending_owner_question(session_id, db_url))


def resume(session_id: str, answer: OwnerAnswer, db_url: str) -> OwnerResult:
    return asyncio.run(aresume(session_id, answer, db_url))
