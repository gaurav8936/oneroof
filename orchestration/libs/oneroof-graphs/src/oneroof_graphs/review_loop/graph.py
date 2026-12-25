"""A whole bounded review loop as one graph.

coder turn → reviewers in parallel (``Send`` per reviewer) → decide → back to the coder with findings, end, or pause
at the owner's Inbox gate (``interrupt()``, resumed with ``Command(resume=InboxDecision)``). A stale approval (the
diff moved since the gate opened) is refused.

The spec and the ``SessionExecutor`` that runs the agent turns come in the run's context (``ReviewLoopContext``), so
the graph's shape is the same for every spec and the module-level ``review_loop`` graph can be registered.
"""

from __future__ import annotations

import asyncio
import operator
from dataclasses import dataclass
from typing import Annotated, Any, TypedDict

from langgraph.checkpoint.base import BaseCheckpointSaver
from langgraph.graph import END, START, StateGraph
from langgraph.graph.state import CompiledStateGraph
from langgraph.runtime import Runtime
from langgraph.store.base import BaseStore
from langgraph.types import Send, interrupt

from oneroof_graphs.contract import (
    FlowKind,
    InboxDecision,
    InboxGateRequest,
    ReviewerSpec,
    ReviewLoopSpec,
    RunResult,
    RunStatus,
    SDKBackend,
    SessionExecutor,
    Verdict,
    VerdictKind,
)
from oneroof_graphs.flow_common import to_trace, trace_entry

GRAPH_NAME = "review_loop"
RECURSION_LIMIT = 40


def merge_verdicts(
    left: dict[str, dict[str, Any]],
    right: dict[str, dict[str, Any]],
) -> dict[str, dict[str, Any]]:
    """Commutative, idempotent reducer for parallel reviewer verdicts, keyed ``"<round>/<reviewer>"``.

    The same verdict delivered twice is accepted; two different verdicts for one key raise ``ValueError``.
    """
    merged = dict(left)
    for k, v in right.items():
        if k in merged and merged[k] != v:
            msg = f"Conflicting reviewer verdict for immutable key {k}"
            raise ValueError(msg)
        merged[k] = v
    return merged


class ReviewLoopInput(TypedDict):
    thread_id: str


class ReviewLoopOutput(TypedDict):
    round_num: int
    diff_fingerprint: str
    verdicts_by_key: dict[str, dict[str, Any]]
    gate_reason: str
    status: str
    trace: list[dict[str, Any]]


class ReviewLoopState(TypedDict):
    thread_id: str
    round_num: int
    diff_fingerprint: str
    prior_findings: list[str]
    verdicts_by_key: Annotated[dict[str, dict[str, Any]], merge_verdicts]
    gate_reason: str
    status: str
    trace: Annotated[list[dict[str, Any]], operator.add]


class ReviewJob(TypedDict):
    reviewer: dict[str, Any]
    round_num: int
    diff_fingerprint: str


@dataclass(frozen=True)
class ReviewLoopContext:
    spec: ReviewLoopSpec
    executor: SessionExecutor

    @property
    def active_reviewers(self) -> list[ReviewerSpec]:
        return [r for r in self.spec.reviewers if r.agent != self.spec.lead_agent]


Ctx = Runtime[ReviewLoopContext]


async def coder(state: ReviewLoopState, runtime: Ctx) -> dict[str, Any]:
    spec = runtime.context.spec
    next_round = state.get("round_num", 0) + 1
    diff_fp, summary = await asyncio.to_thread(
        runtime.context.executor.run_coder_turn,
        lead_agent=spec.lead_agent,
        task=spec.task,
        round_num=next_round,
        prior_findings=state.get("prior_findings", []),
    )
    return {
        "round_num": next_round,
        "diff_fingerprint": diff_fp,
        "status": RunStatus.RUNNING.value,
        "trace": trace_entry("coder", summary, round=next_round, diff=diff_fp),
    }


def fan_out_reviewers(state: ReviewLoopState, runtime: Ctx) -> list[Send] | str:
    reviewers = runtime.context.active_reviewers
    if not reviewers:
        return "decide"
    return [
        Send(
            "review_worker",
            ReviewJob(
                reviewer=r.model_dump(),
                round_num=state["round_num"],
                diff_fingerprint=state["diff_fingerprint"],
            ),
        )
        for r in reviewers
    ]


async def review_worker(state: ReviewJob, runtime: Ctx) -> dict[str, Any]:
    job = state
    rev = ReviewerSpec(**job["reviewer"])
    v = await asyncio.to_thread(
        runtime.context.executor.run_reviewer_turn,
        reviewer=rev,
        task=runtime.context.spec.task,
        round_num=job["round_num"],
        diff_fingerprint=job["diff_fingerprint"],
    )
    return {
        "verdicts_by_key": {f"{v.round_num}/{v.reviewer_agent}": v.model_dump(mode="json")},
        "trace": trace_entry(
            f"review_worker.{rev.agent}",
            f"{v.kind.value}: {v.summary}",
            round=v.round_num,
            verdict=v.kind.value,
        ),
    }


def _round_verdicts(state: ReviewLoopState, ctx: ReviewLoopContext) -> list[dict[str, Any]]:
    rnum = state["round_num"]
    by_key = state.get("verdicts_by_key", {})
    keys = (f"{rnum}/{r.agent}" for r in ctx.active_reviewers)
    return [by_key[k] for k in keys if k in by_key]


async def decide(state: ReviewLoopState, runtime: Ctx) -> dict[str, Any]:
    spec = runtime.context.spec
    rnum = state["round_num"]
    verdicts = [Verdict(**v) for v in _round_verdicts(state, runtime.context)]
    findings = [f for v in verdicts for f in v.findings]
    if verdicts and all(v.kind == VerdictKind.PASS for v in verdicts):
        reason, findings = "all_reviewers_passed", []
        status = RunStatus.WAITING_INBOX if spec.require_owner_approval else RunStatus.APPROVED
    elif rnum >= spec.max_rounds:
        reason, status = "round_limit_reached", RunStatus.NEEDS_DECISION
    else:
        reason, status = "findings_send_back", RunStatus.RUNNING
        findings = findings or [v.summary for v in verdicts if v.kind != VerdictKind.PASS]
    return {
        "gate_reason": reason,
        "prior_findings": findings,
        "status": status.value,
        "trace": trace_entry(
            "decide", f"round {rnum} decision: {reason}", round=rnum, reason=reason
        ),
    }


def route_after_decide(state: ReviewLoopState, runtime: Ctx) -> str:
    reason = state["gate_reason"]
    if reason == "findings_send_back":
        return "coder"
    if reason == "all_reviewers_passed" and not runtime.context.spec.require_owner_approval:
        return END
    return "inbox_gate"


async def inbox_gate(state: ReviewLoopState, runtime: Ctx) -> dict[str, Any]:
    rnum = state["round_num"]
    gate = InboxGateRequest(
        gate_id=f"gate-{state['thread_id']}-r{rnum}",
        thread_id=state["thread_id"],
        reason=state["gate_reason"],
        round_num=rnum,
        diff_fingerprint=state["diff_fingerprint"],
        verdicts=[Verdict(**v) for v in _round_verdicts(state, runtime.context)],
    )
    decision = InboxDecision(**interrupt(gate.model_dump(mode="json")))
    live = await asyncio.to_thread(runtime.context.executor.current_diff_fingerprint)
    live = live or state["diff_fingerprint"]
    gate_fp = state["diff_fingerprint"]
    if decision.expected_diff_fingerprint != gate_fp or live != gate_fp:
        msg = (
            f"Stale Inbox decision: expected {decision.expected_diff_fingerprint}, "
            f"gate={state['diff_fingerprint']}, live={live}"
        )
        raise ValueError(msg)
    final = RunStatus.APPROVED if decision.action == "approve" else RunStatus.REJECTED
    return {
        "status": final.value,
        "trace": trace_entry(
            "inbox_gate",
            f"Owner decided: {decision.action} ({decision.note or 'no note'})",
            status=final.value,
            diff=state["diff_fingerprint"],
        ),
    }


def build_review_loop_graph(
    checkpointer: BaseCheckpointSaver | None = None,
    store: BaseStore | None = None,
) -> CompiledStateGraph[ReviewLoopState, ReviewLoopContext, ReviewLoopInput, ReviewLoopOutput]:
    graph = StateGraph(
        ReviewLoopState,
        input_schema=ReviewLoopInput,
        output_schema=ReviewLoopOutput,
        context_schema=ReviewLoopContext,
    )
    graph.add_node("coder", coder)
    graph.add_node("review_worker", review_worker)
    graph.add_node("decide", decide)
    graph.add_node("inbox_gate", inbox_gate)
    graph.add_edge(START, "coder")
    graph.add_conditional_edges("coder", fan_out_reviewers, ["review_worker", "decide"])
    graph.add_edge("review_worker", "decide")
    graph.add_conditional_edges("decide", route_after_decide, ["coder", "inbox_gate", END])
    graph.add_edge("inbox_gate", END)
    return graph.compile(checkpointer=checkpointer, store=store, name=GRAPH_NAME)


def to_run_result(thread_id: str, output: dict[str, Any]) -> RunResult:
    """Turn the graph's output (and a pending gate, if it paused) into the SDK-neutral ``RunResult``."""
    status = RunStatus(output.get("status", RunStatus.RUNNING.value))
    pending: InboxGateRequest | None = None
    if interrupts := output.get("__interrupt__"):
        pending = InboxGateRequest(**interrupts[0].value)
        status = (
            RunStatus.NEEDS_DECISION
            if pending.reason == "round_limit_reached"
            else RunStatus.WAITING_INBOX
        )
    verdicts = [Verdict(**v) for _, v in sorted(output.get("verdicts_by_key", {}).items())]
    return RunResult(
        thread_id=thread_id,
        backend=SDKBackend.LANGGRAPH,
        flow=FlowKind.REVIEW_LOOP,
        status=status,
        rounds_completed=output.get("round_num", 0),
        diff_fingerprint=output.get("diff_fingerprint", ""),
        verdicts=verdicts,
        pending_gate=pending,
        trace=to_trace(output.get("trace", [])),
    )


review_loop = build_review_loop_graph()
