"""ONR-149 · LangGraph engine for the live review loop's decisions.

A real ``StateGraph``: the event enters at START, conditional edges route it (change → start a round or wait;
verdicts → pass, fix or ask the owner), and a terminal node records the decision. A ``SqliteSaver`` checkpoints every
superstep under the session's thread, so the decision log (``decisions``, an append reducer) survives app restarts and
can be replayed with ``history``.
"""

from __future__ import annotations

import operator
import sqlite3
from pathlib import Path
from typing import Annotated, Any, TypedDict

from langgraph.checkpoint.sqlite import SqliteSaver
from langgraph.graph import END, START, StateGraph

from ..review_step import Engine, StepRequest, StepResult, thread_id_for


class ReviewState(TypedDict, total=False):
    event: dict[str, Any]
    decision: str
    next_phase: str
    send_fix_to_lead: bool
    reason: str
    decisions: Annotated[list[dict[str, Any]], operator.add]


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


def _record(decision: str, phase: str, fix: bool, reason_of) -> Any:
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


def build_graph() -> StateGraph:
    g = StateGraph(ReviewState)
    g.add_node("on_change", lambda s: {})
    g.add_node("on_verdicts", lambda s: {})
    g.add_node("start_round", _record("start_round", "reviewing", False, lambda e: "new change: start a review round"))
    g.add_node("wait", _record("wait", "unchanged", False, _wait_reason))
    g.add_node("pass_change", _record("pass", "passed", False, lambda e: "every reviewer passed"))
    g.add_node("fix", _record("fix", "fixing", True,
                              lambda e: f"findings in round {e['rounds_this_change']} of {e['round_limit']}: back to the lead"))
    g.add_node("ask_owner", _record("ask_owner", "needsDecision", False,
                                    lambda e: (f"findings after the round limit ({e['round_limit']}): the owner decides"
                                               if e["merged"] == "FINDINGS"
                                               else "a reviewer errored or never answered: the owner decides")))
    g.add_conditional_edges(START, _route_event, ["on_change", "on_verdicts"])
    g.add_conditional_edges("on_change", _route_change, ["start_round", "wait"])
    g.add_conditional_edges("on_verdicts", _route_verdicts, ["pass_change", "fix", "ask_owner"])
    for n in ("start_round", "wait", "pass_change", "fix", "ask_owner"):
        g.add_edge(n, END)
    return g


def _saver(db_path: str) -> SqliteSaver:
    Path(db_path).parent.mkdir(parents=True, exist_ok=True)
    return SqliteSaver(sqlite3.connect(db_path, check_same_thread=False))


def step(req: StepRequest, db_path: str) -> StepResult:
    thread = thread_id_for(Engine.LANGGRAPH, req.session_id)
    app = build_graph().compile(checkpointer=_saver(db_path))
    out = app.invoke({"event": req.event.model_dump()}, config={"configurable": {"thread_id": thread}})
    return StepResult(engine=Engine.LANGGRAPH, thread_id=thread, event=req.event.kind, decision=out["decision"],
                      next_phase=out["next_phase"], send_fix_to_lead=out["send_fix_to_lead"], reason=out["reason"],
                      decisions_recorded=len(out.get("decisions", [])))


def history(session_id: str, db_path: str) -> list[dict[str, Any]]:
    thread = thread_id_for(Engine.LANGGRAPH, session_id)
    app = build_graph().compile(checkpointer=_saver(db_path))
    state = app.get_state({"configurable": {"thread_id": thread}})
    return list((state.values or {}).get("decisions", []))
