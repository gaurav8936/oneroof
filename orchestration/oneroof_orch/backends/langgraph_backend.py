"""LangGraph orchestration backend for One Roof (ONR-LANGGRAPH).

Executes all current One Roof flows (Lead + Crew + Bounded Adversarial Review Loop,
Objectives / Plan DAG, and all 5 Factory Recipe patterns) on real LangGraph StateGraphs
with SQLite checkpoint durability, Send() parallel fan-out, commutative reducers,
interrupt()/Command(resume=...) Inbox gates, and time-travel state history inspection.
"""

from __future__ import annotations

import operator
import sqlite3
from contextlib import contextmanager
from typing import Annotated, Any, Iterator, Literal, TypedDict

from langgraph.checkpoint.memory import MemorySaver
from langgraph.checkpoint.sqlite import SqliteSaver
from langgraph.graph import END, START, StateGraph
from langgraph.types import Command, Send, interrupt

from ..contract import (
    FactoryRecipeSpec,
    FlowKind,
    InboxDecision,
    InboxGateRequest,
    ObjectivePlanSpec,
    OrchestrationConfig,
    RecipePattern,
    ReviewerSpec,
    ReviewLoopSpec,
    RunResult,
    RunStatus,
    SDKBackend,
    SessionExecutor,
    TraceEvent,
    Verdict,
    VerdictKind,
)


def merge_verdicts(
    left: dict[str, dict[str, Any]],
    right: dict[str, dict[str, Any]],
) -> dict[str, dict[str, Any]]:
    """Commutative, idempotent reducer for parallel cross-family reviewer verdicts.

    Keyed by "<round>/<reviewer_agent>". Accepts idempotent re-delivery of the same verdict;
    raises ValueError if two conflicting verdicts arrive for the same immutable key.
    """
    merged = dict(left)
    for k, v in right.items():
        if k in merged and merged[k] != v:
            raise ValueError(f"Conflicting reviewer verdict for immutable key {k}")
        merged[k] = v
    return merged


def merge_dicts(left: dict[str, Any], right: dict[str, Any]) -> dict[str, Any]:
    merged = dict(left)
    merged.update(right)
    return merged


class ReviewLoopState(TypedDict):
    thread_id: str
    task: str
    lead_agent: str
    round_num: int
    max_rounds: int
    diff_fingerprint: str
    prior_findings: list[str]
    verdicts_by_key: Annotated[dict[str, dict[str, Any]], merge_verdicts]
    gate_reason: str
    status: str
    trace: Annotated[list[dict[str, Any]], operator.add]


class ObjectiveState(TypedDict):
    outputs: Annotated[dict[str, Any], merge_dicts]
    failed: Annotated[bool, operator.or_]
    trace: Annotated[list[dict[str, Any]], operator.add]


class FactoryState(TypedDict):
    round_num: int
    max_rounds: int
    last_check_ok: bool
    parts: list[str]
    outputs: Annotated[dict[str, Any], merge_dicts]
    failed: Annotated[bool, operator.or_]
    status: str
    trace: Annotated[list[dict[str, Any]], operator.add]


class LangGraphBackend:
    """Real LangGraph StateGraph runtime behind One Roof's Multi-SDK Switcher."""

    def __init__(self, config: OrchestrationConfig, executor: SessionExecutor) -> None:
        self.config = config
        self.executor = executor
        self._memory_saver = MemorySaver()

    @contextmanager
    def _saver(self) -> Iterator[Any]:
        if self.config.checkpoint_db == ":memory:":
            yield self._memory_saver
            return
        conn = sqlite3.connect(self.config.checkpoint_db, check_same_thread=False)
        try:
            saver = SqliteSaver(conn)
            saver.setup()
            yield saver
        finally:
            conn.close()

    def _build_review_graph(self, spec: ReviewLoopSpec, saver: Any) -> Any:
        active_reviewers = [r for r in spec.reviewers if r.agent != spec.lead_agent]

        def coder_node(state: ReviewLoopState) -> dict[str, Any]:
            next_round = state["round_num"] + 1
            diff_fp, summary = self.executor.run_coder_turn(
                lead_agent=state["lead_agent"],
                task=state["task"],
                round_num=next_round,
                prior_findings=state["prior_findings"],
            )
            return {
                "round_num": next_round,
                "diff_fingerprint": diff_fp,
                "status": RunStatus.RUNNING.value,
                "trace": [
                    {
                        "node": "coder",
                        "detail": summary,
                        "state_snapshot": {"round": next_round, "diff": diff_fp},
                    }
                ],
            }

        def fan_out_reviewers(state: ReviewLoopState) -> list[Send]:
            return [
                Send(
                    "review_worker",
                    {
                        "reviewer": r.model_dump(),
                        "task": state["task"],
                        "round_num": state["round_num"],
                        "diff_fingerprint": state["diff_fingerprint"],
                    },
                )
                for r in active_reviewers
            ]

        def review_worker(job: dict[str, Any]) -> dict[str, Any]:
            rev = ReviewerSpec(**job["reviewer"])
            v = self.executor.run_reviewer_turn(
                reviewer=rev,
                task=job["task"],
                round_num=job["round_num"],
                diff_fingerprint=job["diff_fingerprint"],
            )
            key = f"{v.round_num}/{v.reviewer_agent}"
            return {
                "verdicts_by_key": {key: v.model_dump(mode="json")},
                "trace": [
                    {
                        "node": f"review_worker.{rev.agent}",
                        "detail": f"{v.kind.value}: {v.summary}",
                        "state_snapshot": {"round": v.round_num, "verdict": v.kind.value},
                    }
                ],
            }

        def decide_node(state: ReviewLoopState) -> dict[str, Any]:
            rnum = state["round_num"]
            round_verdicts = [
                Verdict(**state["verdicts_by_key"][f"{rnum}/{r.agent}"])
                for r in active_reviewers
                if f"{rnum}/{r.agent}" in state["verdicts_by_key"]
            ]
            all_passed = bool(round_verdicts) and all(v.kind == VerdictKind.PASS for v in round_verdicts)
            if all_passed:
                reason = "all_reviewers_passed"
                findings: list[str] = []
                next_status = RunStatus.WAITING_INBOX.value if spec.require_owner_approval else RunStatus.APPROVED.value
            elif rnum >= state["max_rounds"]:
                reason = "round_limit_reached"
                findings = [f for v in round_verdicts for f in v.findings]
                next_status = RunStatus.NEEDS_DECISION.value
            else:
                reason = "findings_send_back"
                findings = [f for v in round_verdicts for f in v.findings]
                if not findings:
                    findings = [v.summary for v in round_verdicts if v.kind != VerdictKind.PASS]
                next_status = RunStatus.RUNNING.value

            return {
                "gate_reason": reason,
                "prior_findings": findings,
                "status": next_status,
                "trace": [
                    {
                        "node": "decide",
                        "detail": f"round {rnum} decision: {reason}",
                        "state_snapshot": {"round": rnum, "reason": reason},
                    }
                ],
            }

        def route_after_decide(state: ReviewLoopState) -> Literal["coder", "inbox_gate", "__end__"]:
            reason = state["gate_reason"]
            if reason == "findings_send_back":
                return "coder"
            if reason == "all_reviewers_passed" and not spec.require_owner_approval:
                return END
            return "inbox_gate"

        def inbox_gate_node(state: ReviewLoopState) -> dict[str, Any]:
            rnum = state["round_num"]
            round_verdicts = [
                state["verdicts_by_key"][f"{rnum}/{r.agent}"]
                for r in active_reviewers
                if f"{rnum}/{r.agent}" in state["verdicts_by_key"]
            ]
            gate_payload = {
                "gate_id": f"gate-{state['thread_id']}-r{rnum}",
                "thread_id": state["thread_id"],
                "reason": state["gate_reason"],
                "round_num": rnum,
                "diff_fingerprint": state["diff_fingerprint"],
                "verdicts": round_verdicts,
            }
            # Durable LangGraph interrupt: persists checkpoint and suspends cleanly until Inbox resumes.
            raw_decision = interrupt(gate_payload)
            decision = InboxDecision(**raw_decision)
            live_diff = self.executor.current_diff_fingerprint() or state["diff_fingerprint"]
            if (
                decision.expected_diff_fingerprint != state["diff_fingerprint"]
                or live_diff != state["diff_fingerprint"]
            ):
                raise ValueError(
                    f"Stale Inbox decision: expected {decision.expected_diff_fingerprint}, "
                    f"gate={state['diff_fingerprint']}, live={live_diff}"
                )
            final_status = RunStatus.APPROVED.value if decision.action == "approve" else RunStatus.REJECTED.value
            return {
                "status": final_status,
                "trace": [
                    {
                        "node": "inbox_gate",
                        "detail": f"Owner decided: {decision.action} ({decision.note or 'no note'})",
                        "state_snapshot": {"status": final_status, "diff": state["diff_fingerprint"]},
                    }
                ],
            }

        graph = StateGraph(ReviewLoopState)
        graph.add_node("coder", coder_node)
        graph.add_node("review_worker", review_worker)
        graph.add_node("decide", decide_node)
        graph.add_node("inbox_gate", inbox_gate_node)

        graph.add_edge(START, "coder")
        if active_reviewers:
            graph.add_conditional_edges("coder", fan_out_reviewers, ["review_worker"])
            graph.add_edge("review_worker", "decide")
        else:
            graph.add_edge("coder", "decide")
        graph.add_conditional_edges("decide", route_after_decide, {"coder": "coder", "inbox_gate": "inbox_gate", END: END})
        graph.add_edge("inbox_gate", END)

        return graph.compile(checkpointer=saver)

    def _to_review_result(self, thread_id: str, output: dict[str, Any]) -> RunResult:
        raw_trace = output.get("trace", [])
        trace = [
            TraceEvent(
                step=i + 1,
                node=item["node"],
                backend=SDKBackend.LANGGRAPH,
                detail=item["detail"],
                state_snapshot=item.get("state_snapshot", {}),
            )
            for i, item in enumerate(raw_trace)
        ]
        verdicts = [
            Verdict(**v)
            for _, v in sorted(output.get("verdicts_by_key", {}).items(), key=lambda kv: kv[0])
        ]
        interrupts = output.get("__interrupt__")
        pending_gate: InboxGateRequest | None = None
        status = RunStatus(output.get("status", RunStatus.RUNNING.value))
        if interrupts:
            payload = interrupts[0].value
            pending_gate = InboxGateRequest(
                gate_id=payload["gate_id"],
                thread_id=payload["thread_id"],
                reason=payload["reason"],
                round_num=payload["round_num"],
                diff_fingerprint=payload["diff_fingerprint"],
                verdicts=[Verdict(**v) for v in payload["verdicts"]],
            )
            status = (
                RunStatus.NEEDS_DECISION
                if payload["reason"] == "round_limit_reached"
                else RunStatus.WAITING_INBOX
            )

        return RunResult(
            thread_id=thread_id,
            backend=SDKBackend.LANGGRAPH,
            flow=FlowKind.REVIEW_LOOP,
            status=status,
            rounds_completed=output.get("round_num", 0),
            diff_fingerprint=output.get("diff_fingerprint", ""),
            verdicts=verdicts,
            pending_gate=pending_gate,
            trace=trace,
        )

    def run_review_loop(self, spec: ReviewLoopSpec, *, thread_id: str) -> RunResult:
        cfg = {"configurable": {"thread_id": thread_id}, "recursion_limit": 40}
        initial: ReviewLoopState = {
            "thread_id": thread_id,
            "task": spec.task,
            "lead_agent": spec.lead_agent,
            "round_num": 0,
            "max_rounds": spec.max_rounds,
            "diff_fingerprint": "",
            "prior_findings": [],
            "verdicts_by_key": {},
            "gate_reason": "",
            "status": RunStatus.RUNNING.value,
            "trace": [],
        }
        with self._saver() as saver:
            app = self._build_review_graph(spec, saver)
            out = app.invoke(initial, cfg)
            return self._to_review_result(thread_id, out)

    def resume_review_loop(
        self,
        spec: ReviewLoopSpec,
        *,
        thread_id: str,
        decision: InboxDecision,
    ) -> RunResult:
        cfg = {"configurable": {"thread_id": thread_id}, "recursion_limit": 40}
        with self._saver() as saver:
            app = self._build_review_graph(spec, saver)
            snapshot = app.get_state(cfg)
            if not snapshot.next:
                raise ValueError(f"No pending LangGraph interrupt for thread {thread_id}")
            out = app.invoke(Command(resume=decision.model_dump(mode="json")), cfg)
            return self._to_review_result(thread_id, out)

    def run_objective_plan(self, spec: ObjectivePlanSpec, *, thread_id: str) -> RunResult:
        cfg = {"configurable": {"thread_id": thread_id}, "recursion_limit": 60}
        with self._saver() as saver:
            graph = StateGraph(ObjectiveState)
            by_id = {s.id: s for s in spec.steps}
            has_dependents: set[str] = set()
            for s in spec.steps:
                for d in s.depends:
                    has_dependents.add(d)

            def make_node(step_spec: Any) -> Any:
                def _node(state: ObjectiveState) -> dict[str, Any]:
                    if state["failed"]:
                        return {}
                    ok, out = self.executor.run_step(
                        step_id=step_spec.id,
                        agent=step_spec.agent,
                        prompt=step_spec.prompt,
                        context=state["outputs"],
                    )
                    if not ok and step_spec.fallback_agent:
                        ok, out = self.executor.run_step(
                            step_id=step_spec.id,
                            agent=step_spec.fallback_agent,
                            prompt=step_spec.prompt,
                            context=state["outputs"],
                        )
                    return {
                        "outputs": {step_spec.id: out} if ok else {},
                        "failed": state["failed"] or (not ok),
                        "trace": [
                            {
                                "node": f"step.{step_spec.id}",
                                "detail": out,
                                "state_snapshot": {"ok": ok},
                            }
                        ],
                    }

                return _node

            for s in spec.steps:
                graph.add_node(s.id, make_node(s))
                if not s.depends:
                    graph.add_edge(START, s.id)
                else:
                    for dep in s.depends:
                        if dep not in by_id:
                            raise ValueError(f"Step {s.id} depends on unknown step {dep}")
                        graph.add_edge(dep, s.id)
                if s.id not in has_dependents:
                    graph.add_edge(s.id, END)

            app = graph.compile(checkpointer=saver)
            out = app.invoke({"outputs": {}, "failed": False, "trace": []}, cfg)
            trace = [
                TraceEvent(
                    step=i + 1,
                    node=t["node"],
                    backend=SDKBackend.LANGGRAPH,
                    detail=t["detail"],
                    state_snapshot=t.get("state_snapshot", {}),
                )
                for i, t in enumerate(out["trace"])
            ]
            return RunResult(
                thread_id=thread_id,
                backend=SDKBackend.LANGGRAPH,
                flow=FlowKind.OBJECTIVE_PLAN,
                status=RunStatus.FAILED if out["failed"] else RunStatus.COMPLETED,
                outputs=out["outputs"],
                trace=trace,
            )

    def run_factory_recipe(self, spec: FactoryRecipeSpec, *, thread_id: str) -> RunResult:
        cfg = {"configurable": {"thread_id": thread_id}, "recursion_limit": 50}
        with self._saver() as saver:
            graph = StateGraph(FactoryState)

            if spec.pattern == RecipePattern.PIPELINE:
                roles = ("planner", "builder", "tester", "writer")
                for role in roles:
                    def make_stage(rname: str) -> Any:
                        def _stage(state: FactoryState) -> dict[str, Any]:
                            if state["failed"]:
                                return {}
                            ok, out = self.executor.run_step(
                                step_id=rname,
                                agent=spec.roles.get(rname, "claude"),
                                prompt=f"{rname}: {spec.task}",
                                context=state["outputs"],
                            )
                            return {
                                "outputs": {rname: out},
                                "failed": state["failed"] or (not ok),
                                "status": RunStatus.FAILED.value if not ok else RunStatus.COMPLETED.value,
                                "round_num": 1,
                                "trace": [{"node": rname, "detail": out, "state_snapshot": {"ok": ok}}],
                            }
                        return _stage
                    graph.add_node(role, make_stage(role))
                graph.add_edge(START, "planner")
                graph.add_edge("planner", "builder")
                graph.add_edge("builder", "tester")
                graph.add_edge("tester", "writer")
                graph.add_edge("writer", END)

            elif spec.pattern in (RecipePattern.MAKER_CHECKER, RecipePattern.LOOP_UNTIL_CHECK):
                maker_role = "maker" if spec.pattern == RecipePattern.MAKER_CHECKER else "builder"

                def maker_node(state: FactoryState) -> dict[str, Any]:
                    r = state["round_num"] + 1
                    ok, out = self.executor.run_step(
                        step_id=f"{maker_role}-{r}",
                        agent=spec.roles.get(maker_role, "claude"),
                        prompt=f"{maker_role} round {r}: {spec.task}",
                        context=state["outputs"],
                    )
                    return {
                        "round_num": r,
                        "outputs": {f"{maker_role}-{r}": out},
                        "failed": not ok,
                        "trace": [{"node": maker_role, "detail": out, "state_snapshot": {"round": r}}],
                    }

                def checker_node(state: FactoryState) -> dict[str, Any]:
                    r = state["round_num"]
                    ok, out = self.executor.run_step(
                        step_id=f"checker-{r}",
                        agent=spec.roles.get("checker", "codex"),
                        prompt=f"checker round {r}: {spec.finish_check}",
                        context=state["outputs"],
                    )
                    done_ok = ok and (not state["failed"])
                    status = (
                        RunStatus.COMPLETED.value
                        if done_ok
                        else (RunStatus.NEEDS_DECISION.value if r >= state["max_rounds"] else RunStatus.RUNNING.value)
                    )
                    return {
                        "last_check_ok": done_ok,
                        "status": status,
                        "outputs": {f"checker-{r}": out},
                        "trace": [{"node": "checker", "detail": out, "state_snapshot": {"round": r, "ok": ok}}],
                    }

                def route_check(state: FactoryState) -> Literal["maker", "__end__"]:
                    if state["last_check_ok"] or state["round_num"] >= state["max_rounds"]:
                        return END
                    return "maker"

                graph.add_node("maker", maker_node)
                graph.add_node("checker", checker_node)
                graph.add_edge(START, "maker")
                graph.add_edge("maker", "checker")
                graph.add_conditional_edges("checker", route_check, {"maker": "maker", END: END})

            elif spec.pattern == RecipePattern.TWO_ANSWERS_JUDGE:
                def make_solver(rname: str) -> Any:
                    def _solve(state: FactoryState) -> dict[str, Any]:
                        ok, out = self.executor.run_step(
                            step_id=rname,
                            agent=spec.roles.get(rname, "claude"),
                            prompt=f"{rname}: {spec.task}",
                            context=state["outputs"],
                        )
                        return {
                            "outputs": {rname: out},
                            "failed": state["failed"] or (not ok),
                            "trace": [{"node": rname, "detail": out, "state_snapshot": {"ok": ok}}],
                        }
                    return _solve

                def judge_node(state: FactoryState) -> dict[str, Any]:
                    if state["failed"]:
                        return {"status": RunStatus.FAILED.value, "round_num": 1}
                    ok, out = self.executor.run_step(
                        step_id="judge",
                        agent=spec.roles.get("judge", "agy"),
                        prompt=f"judge: {spec.task}",
                        context=state["outputs"],
                    )
                    return {
                        "outputs": {"judge": out},
                        "failed": not ok,
                        "status": RunStatus.COMPLETED.value if ok else RunStatus.FAILED.value,
                        "round_num": 1,
                        "trace": [{"node": "judge", "detail": out, "state_snapshot": {"ok": ok}}],
                    }

                graph.add_node("first", make_solver("first"))
                graph.add_node("second", make_solver("second"))
                graph.add_node("judge", judge_node)
                graph.add_edge(START, "first")
                graph.add_edge(START, "second")
                graph.add_edge("first", "judge")
                graph.add_edge("second", "judge")
                graph.add_edge("judge", END)

            else:  # FAN_OUT_MERGE using Send()
                def splitter_node(state: FactoryState) -> dict[str, Any]:
                    ok, out = self.executor.run_step(
                        step_id="splitter",
                        agent=spec.roles.get("splitter", "claude"),
                        prompt=f"split: {spec.task}",
                        context=state["outputs"],
                    )
                    parts = [p.strip() for p in out.split(",") if p.strip()] or ["part-1", "part-2"]
                    return {
                        "parts": parts,
                        "outputs": {"splitter": out},
                        "failed": not ok,
                        "trace": [{"node": "splitter", "detail": out, "state_snapshot": {"parts": parts}}],
                    }

                def fan_out_parts(state: FactoryState) -> list[Send]:
                    return [Send("worker", {"part": p, "outputs": state["outputs"]}) for p in state["parts"]]

                def worker_node(job: dict[str, Any]) -> dict[str, Any]:
                    part = job["part"]
                    ok, out = self.executor.run_step(
                        step_id=f"worker:{part}",
                        agent=spec.roles.get("worker", "codex"),
                        prompt=f"work {part}",
                        context=job["outputs"],
                    )
                    return {
                        "outputs": {f"worker:{part}": out},
                        "failed": not ok,
                        "trace": [{"node": "worker", "detail": out, "state_snapshot": {"part": part}}],
                    }

                def merger_node(state: FactoryState) -> dict[str, Any]:
                    ok, out = self.executor.run_step(
                        step_id="merger",
                        agent=spec.roles.get("merger", "claude"),
                        prompt=f"merge: {spec.task}",
                        context=state["outputs"],
                    )
                    final_ok = ok and (not state["failed"])
                    return {
                        "outputs": {"merger": out},
                        "round_num": 1,
                        "status": RunStatus.COMPLETED.value if final_ok else RunStatus.FAILED.value,
                        "trace": [{"node": "merger", "detail": out, "state_snapshot": {"ok": final_ok}}],
                    }

                graph.add_node("splitter", splitter_node)
                graph.add_node("worker", worker_node)
                graph.add_node("merger", merger_node)
                graph.add_edge(START, "splitter")
                graph.add_conditional_edges("splitter", fan_out_parts, ["worker"])
                graph.add_edge("worker", "merger")
                graph.add_edge("merger", END)

            app = graph.compile(checkpointer=saver)
            out = app.invoke(
                {
                    "round_num": 0,
                    "max_rounds": spec.max_rounds,
                    "last_check_ok": False,
                    "parts": [],
                    "outputs": {},
                    "failed": False,
                    "status": RunStatus.RUNNING.value,
                    "trace": [],
                },
                cfg,
            )
            trace = [
                TraceEvent(
                    step=i + 1,
                    node=t["node"],
                    backend=SDKBackend.LANGGRAPH,
                    detail=t["detail"],
                    state_snapshot=t.get("state_snapshot", {}),
                )
                for i, t in enumerate(out["trace"])
            ]
            return RunResult(
                thread_id=thread_id,
                backend=SDKBackend.LANGGRAPH,
                flow=FlowKind.FACTORY_RECIPE,
                status=RunStatus(out["status"]),
                rounds_completed=out["round_num"],
                outputs=out["outputs"],
                trace=trace,
            )

    def inspect_history(self, *, thread_id: str) -> list[dict[str, Any]]:
        """Read durable LangGraph checkpoint snapshots for time-travel / RunReplay."""
        cfg = {"configurable": {"thread_id": thread_id}}
        with self._saver() as saver:
            # Inspect raw checkpoint tuples directly from the saver so any graph's history is readable.
            rows: list[dict[str, Any]] = []
            for tup in saver.list(cfg):
                meta = tup.metadata or {}
                ch = tup.checkpoint.get("channel_values", {})
                rows.append(
                    {
                        "checkpoint_id": tup.config["configurable"].get("checkpoint_id"),
                        "step": meta.get("step"),
                        "source": meta.get("source"),
                        "round_num": ch.get("round_num"),
                        "status": ch.get("status"),
                        "diff_fingerprint": ch.get("diff_fingerprint"),
                    }
                )
            return list(reversed(rows))
