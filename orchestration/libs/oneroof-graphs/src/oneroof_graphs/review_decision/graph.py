"""The live review loop's decision graph (ONR-149; Veylan shape since ONR-190).

One event enters at START and conditional edges route it: a change starts a round or waits; verdicts pass, fix or ask
the owner. Each terminal node records its decision in ``decisions`` (an append reducer), so the thread's checkpoints
hold the whole decision log. After ``ask_owner`` the graph pauses at ``owner_gate`` with ``interrupt()``; the owner's
``OwnerAnswer`` resumes it with ``Command(resume=...)``. A new event on a paused thread starts a fresh run and leaves
the pause behind, which is what the One Roof app relies on when the lead simply makes another change.

Shape (as Veylan's ``build_react_agent``): ``build_review_decision_graph(checkpointer=None, store=None)`` returns a
compiled graph with input, output and context schemas; the module-level ``review_decision`` graph is registered in
``langgraph.json``. The saved state keys are the ones the graph has used since ONR-149, so older threads still load.
"""

from __future__ import annotations

import operator
from collections.abc import Callable
from dataclasses import dataclass
from typing import Annotated, Any, NotRequired, TypedDict

from langgraph.checkpoint.base import BaseCheckpointSaver
from langgraph.graph import END, START, StateGraph
from langgraph.graph.state import CompiledStateGraph
from langgraph.store.base import BaseStore
from langgraph.types import interrupt

from oneroof_graphs.flow_common import StateNode
from oneroof_graphs.review_decision.events import OWNER_OUTCOMES, Engine, OwnerAnswer

GRAPH_NAME = "review_decision"


class ReviewDecisionInput(TypedDict):
    """One review-loop event: a ``ChangeEvent`` or ``VerdictsEvent`` as a dict."""

    event: dict[str, Any]


class ReviewDecisionOutput(TypedDict):
    """The decision for the event, and the thread's whole decision log."""

    decision: NotRequired[str]
    next_phase: NotRequired[str]
    send_fix_to_lead: NotRequired[bool]
    reason: NotRequired[str]
    decisions: NotRequired[list[dict[str, Any]]]


class ReviewDecisionState(TypedDict):
    event: dict[str, Any]
    decision: NotRequired[str]
    next_phase: NotRequired[str]
    send_fix_to_lead: NotRequired[bool]
    reason: NotRequired[str]
    decisions: NotRequired[Annotated[list[dict[str, Any]], operator.add]]


@dataclass(frozen=True)
class ReviewDecisionContext:
    """Who the run is for. Passed per run as ``context=``; never written to a checkpoint."""

    session_id: str
    engine: str = Engine.LANGGRAPH.value


Event = dict[str, Any]
Node = StateNode[ReviewDecisionState]


def _route_event(state: ReviewDecisionState) -> str:
    return "on_change" if state["event"]["kind"] == "change" else "on_verdicts"


def _route_change(state: ReviewDecisionState) -> str:
    e = state["event"]
    already = e["fingerprint"] == (e.get("last_reviewed_fingerprint") or "")
    if e["phase"] == "reviewing" or not e["fingerprint"] or already:
        return "wait"
    if e["next_round_starts_new_change"] or e["rounds_this_change"] < e["round_limit"]:
        return "start_round"
    return "wait"


def _route_verdicts(state: ReviewDecisionState) -> str:
    e = state["event"]
    if e["merged"] == "PASS":
        return "pass_change"
    if e["merged"] == "FINDINGS" and e["rounds_this_change"] < e["round_limit"]:
        return "fix"
    return "ask_owner"


def _entry(event: Event, decision: str, phase: str, reason: str) -> dict[str, Any]:
    return {
        "event": event["kind"],
        "decision": decision,
        "next_phase": phase,
        "reason": reason,
        "fingerprint": event.get("fingerprint", ""),
    }


def _record(decision: str, phase: str, fix: bool, reason_of: Callable[[Event], str]) -> Node:
    async def node(state: ReviewDecisionState) -> dict[str, Any]:
        e = state["event"]
        reason = reason_of(e)
        return {
            "decision": decision,
            "next_phase": phase,
            "send_fix_to_lead": fix,
            "reason": reason,
            "decisions": [_entry(e, decision, phase, reason)],
        }

    return node


async def _pass_through(state: ReviewDecisionState) -> dict[str, Any]:  # noqa: ARG001  # a routing hop
    return {}


async def _owner_gate(state: ReviewDecisionState) -> dict[str, Any]:
    e = state["event"]
    raw = interrupt(
        {
            "decision": "ask_owner",
            "reason": state.get("reason", ""),
            "round": e.get("round"),
            "fingerprint": e.get("fingerprint", ""),
        }
    )
    answer = OwnerAnswer.model_validate(raw)
    phase, fix = OWNER_OUTCOMES[answer.action]
    reason = f"the owner chose {answer.action}" + (f": {answer.note}" if answer.note else "")
    return {
        "decision": f"owner_{answer.action}",
        "next_phase": phase,
        "send_fix_to_lead": fix,
        "reason": reason,
        "decisions": [
            {
                "event": "owner",
                "decision": answer.action,
                "next_phase": phase,
                "reason": reason,
                "fingerprint": e.get("fingerprint", ""),
            }
        ],
    }


def _wait_reason(e: Event) -> str:
    if e["phase"] == "reviewing":
        return "a round is already running"
    if not e["fingerprint"]:
        return "no change to review"
    if e["fingerprint"] == (e.get("last_reviewed_fingerprint") or ""):
        return "this change was already reviewed"
    return f"round limit {e['round_limit']} reached for this change"


def _fix_reason(e: Event) -> str:
    return f"findings in round {e['rounds_this_change']} of {e['round_limit']}: back to the lead"


def _ask_owner_reason(e: Event) -> str:
    if e["merged"] == "FINDINGS":
        return f"findings after the round limit ({e['round_limit']}): the owner decides"
    return "a reviewer errored or never answered: the owner decides"


def build_review_decision_graph(
    checkpointer: BaseCheckpointSaver | None = None,
    store: BaseStore | None = None,
) -> CompiledStateGraph[
    ReviewDecisionState, ReviewDecisionContext, ReviewDecisionInput, ReviewDecisionOutput
]:
    """Build the compiled review-decision graph.

    Args:
        checkpointer: where each superstep is saved (``oneroof_graphs.checkpoint``); None for a stateless run.
        store: optional long-term store, passed through to ``compile`` as Veylan's factories do.
    """
    graph = StateGraph(
        ReviewDecisionState,
        input_schema=ReviewDecisionInput,
        output_schema=ReviewDecisionOutput,
        context_schema=ReviewDecisionContext,
    )
    graph.add_node("on_change", _pass_through)
    graph.add_node("on_verdicts", _pass_through)
    graph.add_node(
        "start_round",
        _record("start_round", "reviewing", False, lambda _e: "new change: start a review round"),
    )
    graph.add_node("wait", _record("wait", "unchanged", False, _wait_reason))
    graph.add_node(
        "pass_change", _record("pass", "passed", False, lambda _e: "every reviewer passed")
    )
    graph.add_node("fix", _record("fix", "fixing", True, _fix_reason))
    graph.add_node("ask_owner", _record("ask_owner", "needsDecision", False, _ask_owner_reason))
    graph.add_node("owner_gate", _owner_gate)

    graph.add_conditional_edges(START, _route_event, ["on_change", "on_verdicts"])
    graph.add_conditional_edges("on_change", _route_change, ["start_round", "wait"])
    graph.add_conditional_edges("on_verdicts", _route_verdicts, ["pass_change", "fix", "ask_owner"])
    graph.add_edge("ask_owner", "owner_gate")
    for n in ("start_round", "wait", "pass_change", "fix", "owner_gate"):
        graph.add_edge(n, END)
    return graph.compile(checkpointer=checkpointer, store=store, name=GRAPH_NAME)


# For `langgraph dev` / LangGraph Platform (langgraph.json); the platform supplies the checkpointer.
review_decision = build_review_decision_graph()
