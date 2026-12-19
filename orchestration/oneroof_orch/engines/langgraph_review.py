"""ONR-149 · LangGraph engine for the live review loop's decisions.

A real ``StateGraph``: the event enters at START, conditional edges route it (change → start a round or wait;
verdicts → pass, fix or ask the owner), and a terminal node records the decision. A checkpointer saves every
superstep under the session's thread, so the decision log (``decisions``, an append reducer) survives app restarts and
can be replayed with ``history``.

ONR-190 · Built in the shape of the Veylan agents repo's graphs, so it can move there unchanged:

* a factory ``build_review_graph(checkpointer=None, store=None) -> CompiledStateGraph`` and a module-level compiled
  ``review`` graph that ``langgraph.json`` registers (``langgraph dev`` can serve it);
* ``StateGraph(state, input_schema=…, output_schema=…, context_schema=…)``: callers send ``ReviewInput`` and get
  ``ReviewOutput``; who is running (``ReviewContext``) travels in the run's context, never in the saved state;
* storage comes from ``oneroof_orch.checkpoint.get_checkpointer`` (memory, SQLite or Postgres by URL).

The saved state keys are unchanged, so checkpoints written before ONR-190 still load.
"""

from __future__ import annotations

import operator
from collections.abc import Callable
from dataclasses import dataclass
from typing import Annotated, Any, TypedDict

from langgraph.checkpoint.base import BaseCheckpointSaver
from langgraph.graph import END, START, StateGraph
from langgraph.graph.state import CompiledStateGraph
from langgraph.store.base import BaseStore

from oneroof_orch.checkpoint import get_checkpointer
from oneroof_orch.review_step import Engine, StepRequest, StepResult, thread_id_for

GRAPH_NAME = "review"


class ReviewInput(TypedDict):
    """What a caller sends: one review-loop event (``ChangeEvent`` or ``VerdictsEvent`` as a dict)."""

    event: dict[str, Any]


class ReviewOutput(TypedDict, total=False):
    """What a caller gets back: the decision and the whole decision log of the thread."""

    decision: str
    next_phase: str
    send_fix_to_lead: bool
    reason: str
    decisions: list[dict[str, Any]]


class ReviewState(TypedDict, total=False):
    event: dict[str, Any]
    decision: str
    next_phase: str
    send_fix_to_lead: bool
    reason: str
    decisions: Annotated[list[dict[str, Any]], operator.add]


@dataclass(frozen=True)
class ReviewContext:
    """Who the run is for. Passed per run as ``context=``; never written to the checkpoint."""

    session_id: str
    engine: str = Engine.LANGGRAPH.value


def _route_event(state: ReviewState) -> str:
    return "on_change" if state["event"]["kind"] == "change" else "on_verdicts"


def _route_change(state: ReviewState) -> str:
    e = state["event"]
    if e["phase"] == "reviewing" or not e["fingerprint"] or e["fingerprint"] == (e.get("last_reviewed_fingerprint") or ""):
        return "wait"
    if e["next_round_starts_new_change"] or e["rounds_this_change"] < e["round_limit"]:
        return "start_round"
    return "wait"


def _route_verdicts(state: ReviewState) -> str:
    e = state["event"]
    if e["merged"] == "PASS":
        return "pass_change"
    if e["merged"] == "FINDINGS" and e["rounds_this_change"] < e["round_limit"]:
        return "fix"
    return "ask_owner"


def _record(
    decision: str, phase: str, fix: bool, reason_of: Callable[[dict[str, Any]], str]
) -> Callable[[ReviewState], ReviewState]:
    def node(state: ReviewState) -> ReviewState:
        e = state["event"]
        reason = reason_of(e)
        return {
            "decision": decision,
            "next_phase": phase,
            "send_fix_to_lead": fix,
            "reason": reason,
            "decisions": [{"event": e["kind"], "decision": decision, "next_phase": phase, "reason": reason,
                           "fingerprint": e.get("fingerprint", "")}],
        }
    return node


def _wait_reason(e: dict[str, Any]) -> str:
    if e["phase"] == "reviewing":
        return "a round is already running"
    if not e["fingerprint"]:
        return "no change to review"
    if e["fingerprint"] == (e.get("last_reviewed_fingerprint") or ""):
        return "this change was already reviewed"
    return f"round limit {e['round_limit']} reached for this change"


def _ask_owner_reason(e: dict[str, Any]) -> str:
    if e["merged"] == "FINDINGS":
        return f"findings after the round limit ({e['round_limit']}): the owner decides"
    return "a reviewer errored or never answered: the owner decides"


def build_review_graph(
    checkpointer: BaseCheckpointSaver | None = None,
    store: BaseStore | None = None,
) -> CompiledStateGraph:
    """Build the compiled review-decision graph.

    Args:
        checkpointer: where each superstep is saved (``get_checkpointer(url)``); None for a stateless run.
        store: optional long-term store, passed through as Veylan's graph factories do.
    """
    graph = StateGraph(
        ReviewState,
        input_schema=ReviewInput,
        output_schema=ReviewOutput,
        context_schema=ReviewContext,
    )
    graph.add_node("on_change", lambda _s: {})
    graph.add_node("on_verdicts", lambda _s: {})
    graph.add_node("start_round", _record("start_round", "reviewing", False, lambda _e: "new change: start a review round"))
    graph.add_node("wait", _record("wait", "unchanged", False, _wait_reason))
    graph.add_node("pass_change", _record("pass", "passed", False, lambda _e: "every reviewer passed"))
    graph.add_node("fix", _record("fix", "fixing", True,
                                  lambda e: f"findings in round {e['rounds_this_change']} of {e['round_limit']}: back to the lead"))
    graph.add_node("ask_owner", _record("ask_owner", "needsDecision", False, _ask_owner_reason))

    graph.add_conditional_edges(START, _route_event, ["on_change", "on_verdicts"])
    graph.add_conditional_edges("on_change", _route_change, ["start_round", "wait"])
    graph.add_conditional_edges("on_verdicts", _route_verdicts, ["pass_change", "fix", "ask_owner"])
    for n in ("start_round", "wait", "pass_change", "fix", "ask_owner"):
        graph.add_edge(n, END)
    return graph.compile(checkpointer=checkpointer, store=store, name=GRAPH_NAME)


def _config(session_id: str) -> dict[str, Any]:
    return {"configurable": {"thread_id": thread_id_for(Engine.LANGGRAPH, session_id)}}


def step(req: StepRequest, db_path: str) -> StepResult:
    app = build_review_graph(checkpointer=get_checkpointer(db_path))
    out = app.invoke(ReviewInput(event=req.event.model_dump()), config=_config(req.session_id),
                     context=ReviewContext(session_id=req.session_id))
    return StepResult(engine=Engine.LANGGRAPH, thread_id=thread_id_for(Engine.LANGGRAPH, req.session_id),
                      event=req.event.kind, decision=out["decision"], next_phase=out["next_phase"],
                      send_fix_to_lead=out["send_fix_to_lead"], reason=out["reason"],
                      decisions_recorded=len(out.get("decisions", [])))


def history(session_id: str, db_path: str) -> list[dict[str, Any]]:
    app = build_review_graph(checkpointer=get_checkpointer(db_path))
    state = app.get_state(_config(session_id))
    return list((state.values or {}).get("decisions", []))


# Module-level compiled graph for `langgraph dev` / LangGraph Platform (registered in orchestration/langgraph.json);
# the platform supplies its own checkpointer, as it does for Veylan's `react`.
review = build_review_graph()
