"""OpenAI Agents SDK-modeled orchestration backend.

Implements the imperative Runner + Agents-as-Tools + OutputGuardrail + serialized RunState
pause model currently mirrored in One Roof's Swift orchestration layer, behind the shared
OrchestrationBackend contract so users can switch cleanly between OpenAI SDK and LangGraph.
"""

from __future__ import annotations

import json
from pathlib import Path
from typing import Any

from oneroof_graphs.contract import (
    FactoryRecipeSpec,
    FlowKind,
    InboxDecision,
    InboxGateRequest,
    ObjectivePlanSpec,
    OrchestrationConfig,
    RecipePattern,
    ReviewLoopSpec,
    RunResult,
    RunStatus,
    SDKBackend,
    SessionExecutor,
    TraceEvent,
    Verdict,
    VerdictKind,
)


class OpenAISDKBackend:
    """Imperative Runner loop mirroring OpenAI Agents SDK primitives (Runner, Guardrails, RunState)."""

    def __init__(self, config: OrchestrationConfig, executor: SessionExecutor) -> None:
        self.config = config
        self.executor = executor
        self._paused: dict[str, dict[str, Any]] = {}
        self._history: dict[str, list[dict[str, Any]]] = {}

    def _state_file(self, thread_id: str) -> Path | None:
        if self.config.checkpoint_db == ":memory:":
            return None
        return Path(self.config.checkpoint_db).with_suffix(f".{thread_id}.openai-runstate.json")

    def _save_paused(self, thread_id: str, payload: dict[str, Any]) -> None:
        self._paused[thread_id] = payload
        sf = self._state_file(thread_id)
        if sf is not None:
            sf.parent.mkdir(parents=True, exist_ok=True)
            sf.write_text(json.dumps(payload, indent=2))

    def _load_paused(self, thread_id: str) -> dict[str, Any] | None:
        if thread_id in self._paused:
            return self._paused[thread_id]
        sf = self._state_file(thread_id)
        if sf is not None and sf.exists():
            return json.loads(sf.read_text())
        return None

    def _clear_paused(self, thread_id: str) -> None:
        self._paused.pop(thread_id, None)
        sf = self._state_file(thread_id)
        if sf is not None and sf.exists():
            sf.unlink()

    def run_review_loop(self, spec: ReviewLoopSpec, *, thread_id: str) -> RunResult:
        trace: list[TraceEvent] = []
        all_verdicts: list[Verdict] = []
        prior_findings: list[str] = []
        step = 0
        diff_fp = ""
        rounds_done = 0

        # Imperative Runner loop: coder turn -> sequential output-guardrail reviewers -> repeat or pause
        for round_num in range(1, spec.max_rounds + 1):
            rounds_done = round_num
            step += 1
            diff_fp, coder_summary = self.executor.run_coder_turn(
                lead_agent=spec.lead_agent,
                task=spec.task,
                round_num=round_num,
                prior_findings=prior_findings,
            )
            trace.append(
                TraceEvent(
                    step=step,
                    node="runner.lead_turn",
                    backend=SDKBackend.OPENAI_SDK,
                    detail=coder_summary,
                    state_snapshot={"round": round_num, "diff": diff_fp},
                )
            )

            round_verdicts: list[Verdict] = []
            for rev in spec.reviewers:
                if rev.agent == spec.lead_agent:
                    continue
                step += 1
                v = self.executor.run_reviewer_turn(
                    reviewer=rev,
                    task=spec.task,
                    round_num=round_num,
                    diff_fingerprint=diff_fp,
                )
                round_verdicts.append(v)
                all_verdicts.append(v)
                trace.append(
                    TraceEvent(
                        step=step,
                        node=f"guardrail.{rev.agent}",
                        backend=SDKBackend.OPENAI_SDK,
                        detail=f"{v.kind.value}: {v.summary}",
                        state_snapshot={"round": round_num, "verdict": v.kind.value},
                    )
                )

            all_passed = bool(round_verdicts) and all(
                v.kind == VerdictKind.PASS for v in round_verdicts
            )
            if all_passed:
                if spec.require_owner_approval:
                    gate = InboxGateRequest(
                        gate_id=f"gate-{thread_id}-r{round_num}",
                        thread_id=thread_id,
                        reason="all_reviewers_passed",
                        round_num=round_num,
                        diff_fingerprint=diff_fp,
                        verdicts=round_verdicts,
                    )
                    self._save_paused(
                        thread_id,
                        {
                            "round_num": round_num,
                            "diff_fingerprint": diff_fp,
                            "gate": gate.model_dump(),
                            "verdicts": [v.model_dump() for v in all_verdicts],
                            "trace": [t.model_dump() for t in trace],
                            "reason": "all_reviewers_passed",
                        },
                    )
                    self._history[thread_id] = [t.model_dump() for t in trace]
                    return RunResult(
                        thread_id=thread_id,
                        backend=SDKBackend.OPENAI_SDK,
                        flow=FlowKind.REVIEW_LOOP,
                        status=RunStatus.WAITING_INBOX,
                        rounds_completed=rounds_done,
                        diff_fingerprint=diff_fp,
                        verdicts=all_verdicts,
                        pending_gate=gate,
                        trace=trace,
                    )
                self._history[thread_id] = [t.model_dump() for t in trace]
                return RunResult(
                    thread_id=thread_id,
                    backend=SDKBackend.OPENAI_SDK,
                    flow=FlowKind.REVIEW_LOOP,
                    status=RunStatus.APPROVED,
                    rounds_completed=rounds_done,
                    diff_fingerprint=diff_fp,
                    verdicts=all_verdicts,
                    trace=trace,
                )

            prior_findings = [f for v in round_verdicts for f in v.findings]
            if not prior_findings:
                prior_findings = [v.summary for v in round_verdicts if v.kind != VerdictKind.PASS]

        # Round limit hit -> needs owner decision in Inbox
        gate = InboxGateRequest(
            gate_id=f"gate-{thread_id}-cap",
            thread_id=thread_id,
            reason="round_limit_reached",
            round_num=rounds_done,
            diff_fingerprint=diff_fp,
            verdicts=[v for v in all_verdicts if v.round_num == rounds_done],
        )
        self._save_paused(
            thread_id,
            {
                "round_num": rounds_done,
                "diff_fingerprint": diff_fp,
                "gate": gate.model_dump(),
                "verdicts": [v.model_dump() for v in all_verdicts],
                "trace": [t.model_dump() for t in trace],
                "reason": "round_limit_reached",
            },
        )
        self._history[thread_id] = [t.model_dump() for t in trace]
        return RunResult(
            thread_id=thread_id,
            backend=SDKBackend.OPENAI_SDK,
            flow=FlowKind.REVIEW_LOOP,
            status=RunStatus.NEEDS_DECISION,
            rounds_completed=rounds_done,
            diff_fingerprint=diff_fp,
            verdicts=all_verdicts,
            pending_gate=gate,
            trace=trace,
        )

    def resume_review_loop(
        self,
        spec: ReviewLoopSpec,  # noqa: ARG002  # SessionExecutor/backend protocol signature
        *,
        thread_id: str,
        decision: InboxDecision,
    ) -> RunResult:
        paused = self._load_paused(thread_id)
        if paused is None:
            raise ValueError(f"No paused OpenAI SDK run state for thread {thread_id}")

        live_diff = self.executor.current_diff_fingerprint() or paused["diff_fingerprint"]
        if (
            decision.expected_diff_fingerprint != paused["diff_fingerprint"]
            or live_diff != paused["diff_fingerprint"]
        ):
            raise ValueError(
                f"Stale Inbox decision: expected {decision.expected_diff_fingerprint}, "
                f"gate={paused['diff_fingerprint']}, live={live_diff}"
            )

        trace = [TraceEvent(**t) for t in paused["trace"]]
        verdicts = [Verdict(**v) for v in paused["verdicts"]]
        status = RunStatus.APPROVED if decision.action == "approve" else RunStatus.REJECTED
        trace.append(
            TraceEvent(
                step=len(trace) + 1,
                node="runner.inbox_resume",
                backend=SDKBackend.OPENAI_SDK,
                detail=f"Owner decided: {decision.action} ({decision.note or 'no note'})",
                state_snapshot={"status": status.value},
            )
        )
        self._clear_paused(thread_id)
        self._history[thread_id] = [t.model_dump() for t in trace]
        return RunResult(
            thread_id=thread_id,
            backend=SDKBackend.OPENAI_SDK,
            flow=FlowKind.REVIEW_LOOP,
            status=status,
            rounds_completed=paused["round_num"],
            diff_fingerprint=paused["diff_fingerprint"],
            verdicts=verdicts,
            trace=trace,
        )

    def run_objective_plan(self, spec: ObjectivePlanSpec, *, thread_id: str) -> RunResult:
        remaining = {s.id: s for s in spec.steps}
        outputs: dict[str, Any] = {}
        trace: list[TraceEvent] = []
        step_idx = 0

        while remaining:
            ready = [s for s in remaining.values() if all(d in outputs for d in s.depends)]
            if not ready:
                return RunResult(
                    thread_id=thread_id,
                    backend=SDKBackend.OPENAI_SDK,
                    flow=FlowKind.OBJECTIVE_PLAN,
                    status=RunStatus.FAILED,
                    outputs=outputs,
                    trace=trace,
                )
            for s in sorted(ready, key=lambda item: item.id):
                step_idx += 1
                ok, out = self.executor.run_step(
                    step_id=s.id, agent=s.agent, prompt=s.prompt, context=outputs
                )
                if not ok and s.fallback_agent:
                    ok, out = self.executor.run_step(
                        step_id=s.id, agent=s.fallback_agent, prompt=s.prompt, context=outputs
                    )
                trace.append(
                    TraceEvent(
                        step=step_idx,
                        node=f"step.{s.id}",
                        backend=SDKBackend.OPENAI_SDK,
                        detail=out,
                        state_snapshot={"ok": ok},
                    )
                )
                if not ok:
                    self._history[thread_id] = [t.model_dump() for t in trace]
                    return RunResult(
                        thread_id=thread_id,
                        backend=SDKBackend.OPENAI_SDK,
                        flow=FlowKind.OBJECTIVE_PLAN,
                        status=RunStatus.FAILED,
                        outputs=outputs,
                        trace=trace,
                    )
                outputs[s.id] = out
                del remaining[s.id]

        self._history[thread_id] = [t.model_dump() for t in trace]
        return RunResult(
            thread_id=thread_id,
            backend=SDKBackend.OPENAI_SDK,
            flow=FlowKind.OBJECTIVE_PLAN,
            status=RunStatus.COMPLETED,
            outputs=outputs,
            trace=trace,
        )

    def run_factory_recipe(self, spec: FactoryRecipeSpec, *, thread_id: str) -> RunResult:
        runners = {
            RecipePattern.PIPELINE: self._recipe_pipeline,
            RecipePattern.MAKER_CHECKER: self._recipe_loop,
            RecipePattern.LOOP_UNTIL_CHECK: self._recipe_loop,
            RecipePattern.TWO_ANSWERS_JUDGE: self._recipe_judge,
        }
        return runners.get(spec.pattern, self._recipe_fan_out)(spec, thread_id)

    def _recipe_pipeline(self, spec: FactoryRecipeSpec, thread_id: str) -> RunResult:
        trace: list[TraceEvent] = []
        outputs: dict[str, Any] = {}
        for step_idx, role in enumerate(("planner", "builder", "tester", "writer"), 1):
            ok, out = self.executor.run_step(
                step_id=role,
                agent=spec.roles.get(role, "claude"),
                prompt=f"{role}: {spec.task}",
                context=outputs,
            )
            outputs[role] = out
            trace.append(
                TraceEvent(
                    step=step_idx,
                    node=role,
                    backend=SDKBackend.OPENAI_SDK,
                    detail=out,
                    state_snapshot={"ok": ok},
                )
            )
            if not ok:
                return RunResult(
                    thread_id=thread_id,
                    backend=SDKBackend.OPENAI_SDK,
                    flow=FlowKind.FACTORY_RECIPE,
                    status=RunStatus.FAILED,
                    outputs=outputs,
                    trace=trace,
                )
        return RunResult(
            thread_id=thread_id,
            backend=SDKBackend.OPENAI_SDK,
            flow=FlowKind.FACTORY_RECIPE,
            status=RunStatus.COMPLETED,
            rounds_completed=1,
            outputs=outputs,
            trace=trace,
        )

    def _recipe_loop(self, spec: FactoryRecipeSpec, thread_id: str) -> RunResult:
        trace: list[TraceEvent] = []
        outputs: dict[str, Any] = {}
        step_idx = 0
        rounds_done = 0

        maker_role = "maker" if spec.pattern == RecipePattern.MAKER_CHECKER else "builder"
        for r in range(1, spec.max_rounds + 1):
            rounds_done = r
            step_idx += 1
            ok_m, out_m = self.executor.run_step(
                step_id=f"{maker_role}-{r}",
                agent=spec.roles.get(maker_role, "claude"),
                prompt=f"{maker_role} round {r}: {spec.task}",
                context=outputs,
            )
            outputs[f"{maker_role}-{r}"] = out_m
            trace.append(
                TraceEvent(
                    step=step_idx, node=maker_role, backend=SDKBackend.OPENAI_SDK, detail=out_m
                )
            )

            step_idx += 1
            ok_c, out_c = self.executor.run_step(
                step_id=f"checker-{r}",
                agent=spec.roles.get("checker", "codex"),
                prompt=f"checker round {r}: {spec.finish_check}",
                context=outputs,
            )
            outputs[f"checker-{r}"] = out_c
            trace.append(
                TraceEvent(
                    step=step_idx,
                    node="checker",
                    backend=SDKBackend.OPENAI_SDK,
                    detail=out_c,
                    state_snapshot={"ok": ok_c},
                )
            )
            if ok_m and ok_c:
                return RunResult(
                    thread_id=thread_id,
                    backend=SDKBackend.OPENAI_SDK,
                    flow=FlowKind.FACTORY_RECIPE,
                    status=RunStatus.COMPLETED,
                    rounds_completed=rounds_done,
                    outputs=outputs,
                    trace=trace,
                )
        return RunResult(
            thread_id=thread_id,
            backend=SDKBackend.OPENAI_SDK,
            flow=FlowKind.FACTORY_RECIPE,
            status=RunStatus.NEEDS_DECISION,
            rounds_completed=rounds_done,
            outputs=outputs,
            trace=trace,
        )

    def _recipe_judge(self, spec: FactoryRecipeSpec, thread_id: str) -> RunResult:
        trace: list[TraceEvent] = []
        outputs: dict[str, Any] = {}
        for step_idx, role in enumerate(("first", "second", "judge"), 1):
            ok, out = self.executor.run_step(
                step_id=role,
                agent=spec.roles.get(role, "claude"),
                prompt=f"{role}: {spec.task}",
                context=outputs,
            )
            outputs[role] = out
            trace.append(
                TraceEvent(step=step_idx, node=role, backend=SDKBackend.OPENAI_SDK, detail=out)
            )
            if not ok:
                return RunResult(
                    thread_id=thread_id,
                    backend=SDKBackend.OPENAI_SDK,
                    flow=FlowKind.FACTORY_RECIPE,
                    status=RunStatus.FAILED,
                    outputs=outputs,
                    trace=trace,
                )
        return RunResult(
            thread_id=thread_id,
            backend=SDKBackend.OPENAI_SDK,
            flow=FlowKind.FACTORY_RECIPE,
            status=RunStatus.COMPLETED,
            rounds_completed=1,
            outputs=outputs,
            trace=trace,
        )

    def _recipe_fan_out(self, spec: FactoryRecipeSpec, thread_id: str) -> RunResult:
        trace: list[TraceEvent] = []
        outputs: dict[str, Any] = {}
        step_idx = 0

        step_idx += 1
        ok_s, split_out = self.executor.run_step(
            step_id="splitter",
            agent=spec.roles.get("splitter", "claude"),
            prompt=f"split: {spec.task}",
            context=outputs,
        )
        outputs["splitter"] = split_out
        trace.append(
            TraceEvent(
                step=step_idx, node="splitter", backend=SDKBackend.OPENAI_SDK, detail=split_out
            )
        )
        parts = [p.strip() for p in split_out.split(",") if p.strip()] or ["part-1", "part-2"]
        for part in parts:
            step_idx += 1
            _ok_w, out_w = self.executor.run_step(
                step_id=f"worker:{part}",
                agent=spec.roles.get("worker", "codex"),
                prompt=f"work {part}",
                context=outputs,
            )
            outputs[f"worker:{part}"] = out_w
            trace.append(
                TraceEvent(
                    step=step_idx, node="worker", backend=SDKBackend.OPENAI_SDK, detail=out_w
                )
            )
        step_idx += 1
        ok_m, out_m = self.executor.run_step(
            step_id="merger",
            agent=spec.roles.get("merger", "claude"),
            prompt=f"merge: {spec.task}",
            context=outputs,
        )
        outputs["merger"] = out_m
        trace.append(
            TraceEvent(step=step_idx, node="merger", backend=SDKBackend.OPENAI_SDK, detail=out_m)
        )
        return RunResult(
            thread_id=thread_id,
            backend=SDKBackend.OPENAI_SDK,
            flow=FlowKind.FACTORY_RECIPE,
            status=RunStatus.COMPLETED if (ok_s and ok_m) else RunStatus.FAILED,
            rounds_completed=1,
            outputs=outputs,
            trace=trace,
        )

    def inspect_history(self, *, thread_id: str) -> list[dict[str, Any]]:
        return list(self._history.get(thread_id, []))
