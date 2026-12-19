"""Parity, durability, and graph-semantics tests for One Roof's Multi-SDK Switcher."""

from __future__ import annotations

from pathlib import Path
from typing import Any, cast

import pytest
from oneroof_graphs.review_loop.graph import merge_verdicts
from oneroof_orch import (
    FactoryRecipeSpec,
    InboxDecision,
    ObjectivePlanSpec,
    OrchestrationConfig,
    OrchestrationSwitcher,
    PlanStepSpec,
    RecipePattern,
    ReviewerSpec,
    ReviewLoopSpec,
    RunStatus,
    SDKBackend,
    VerdictKind,
)
from oneroof_orch.cli import run_demo
from oneroof_orch.executors import ScriptedExecutor
from oneroof_orch.switcher import resolve_backend


def _review_spec(max_rounds: int = 3) -> ReviewLoopSpec:
    return ReviewLoopSpec(
        task="Add retry backoff to webhook dispatcher",
        lead_agent="claude",
        reviewers=[
            ReviewerSpec(role="reviewer", agent="codex"),
            ReviewerSpec(role="security", agent="agy"),
        ],
        max_rounds=max_rounds,
        require_owner_approval=True,
    )


@pytest.mark.parametrize("backend", [SDKBackend.OPENAI_SDK, SDKBackend.LANGGRAPH])
def test_review_loop_parity_and_restart_resume(tmp_path: Path, backend: SDKBackend) -> None:
    """Both backends handle Round-1 findings -> Round-2 pass -> Inbox gate -> restart -> approve."""
    db_path = str(tmp_path / f"{backend.value}.sqlite")
    script = {
        (1, "codex"): (VerdictKind.FINDINGS, "Missing 429 test", ["Add 429 Retry-After test"]),
        (1, "agy"): (VerdictKind.PASS, "Security clean", []),
        (2, "codex"): (VerdictKind.PASS, "429 test green", []),
        (2, "agy"): (VerdictKind.PASS, "Security clean", []),
    }
    executor = ScriptedExecutor(coder_diffs=["sha-r1", "sha-r2"], reviewer_script=script)
    spec = _review_spec()
    thread_id = f"t-{backend.value}"

    sw1 = OrchestrationSwitcher(
        OrchestrationConfig(backend=backend, thread_id=thread_id, checkpoint_db=db_path),
        executor,
    )
    paused = sw1.run_review_loop(spec)
    assert paused.status == RunStatus.WAITING_INBOX
    assert paused.rounds_completed == 2
    assert paused.diff_fingerprint == "sha-r2"
    assert paused.pending_gate is not None
    assert paused.pending_gate.reason == "all_reviewers_passed"
    assert len(paused.verdicts) == 4  # 2 rounds x 2 reviewers

    # Simulate process restart: brand-new switcher instance reading durable checkpoint store.
    sw2 = OrchestrationSwitcher(
        OrchestrationConfig(backend=backend, thread_id=thread_id, checkpoint_db=db_path),
        executor,
    )
    resumed = sw2.resume_review_loop(
        spec,
        InboxDecision(action="approve", expected_diff_fingerprint="sha-r2", note="LGTM"),
    )
    assert resumed.status == RunStatus.APPROVED
    assert resumed.rounds_completed == 2
    assert resumed.diff_fingerprint == "sha-r2"
    assert resumed.pending_gate is None

    # Double-click / duplicate resume must fail cleanly and never re-run coder/reviewers.
    calls_before = len(executor.calls)
    with pytest.raises(ValueError):
        sw2.resume_review_loop(
            spec,
            InboxDecision(action="approve", expected_diff_fingerprint="sha-r2"),
        )
    assert len(executor.calls) == calls_before


@pytest.mark.parametrize("backend", [SDKBackend.OPENAI_SDK, SDKBackend.LANGGRAPH])
def test_round_cap_escalates_to_needs_decision(tmp_path: Path, backend: SDKBackend) -> None:
    db_path = str(tmp_path / f"cap-{backend.value}.sqlite")
    script = {
        (1, "codex"): (VerdictKind.FINDINGS, "Bug 1", ["Fix bug 1"]),
        (2, "codex"): (VerdictKind.FINDINGS, "Bug 2", ["Fix bug 2"]),
    }
    executor = ScriptedExecutor(coder_diffs=["sha-1", "sha-2"], reviewer_script=script)
    spec = _review_spec(max_rounds=2)
    sw = OrchestrationSwitcher(
        OrchestrationConfig(backend=backend, thread_id="cap-1", checkpoint_db=db_path),
        executor,
    )
    res = sw.run_review_loop(spec)
    assert res.status == RunStatus.NEEDS_DECISION
    assert res.rounds_completed == 2
    assert res.pending_gate is not None
    assert res.pending_gate.reason == "round_limit_reached"


@pytest.mark.parametrize("backend", [SDKBackend.OPENAI_SDK, SDKBackend.LANGGRAPH])
def test_stale_diff_rejects_inbox_approval(tmp_path: Path, backend: SDKBackend) -> None:
    """If the workspace diff changes after review, approving the old gate MUST fail closed."""
    db_path = str(tmp_path / f"stale-{backend.value}.sqlite")
    executor = ScriptedExecutor(coder_diffs=["sha-reviewed"])
    spec = _review_spec()
    sw = OrchestrationSwitcher(
        OrchestrationConfig(backend=backend, thread_id="stale-1", checkpoint_db=db_path),
        executor,
    )
    paused = sw.run_review_loop(spec)
    assert paused.pending_gate is not None

    # Workspace mutated out-of-band before owner clicked Approve
    executor.live_diff_override = "sha-mutated-unreviewed"
    with pytest.raises(ValueError, match="Stale Inbox decision"):
        sw.resume_review_loop(
            spec,
            InboxDecision(action="approve", expected_diff_fingerprint="sha-reviewed"),
        )


def test_langgraph_checkpoint_history_and_commutative_reducer(tmp_path: Path) -> None:
    # Commutative + idempotent merge_verdicts
    a = {"1/codex": {"kind": "PASS", "diff": "sha-1"}}
    b = {"1/agy": {"kind": "FINDINGS", "diff": "sha-1"}}
    assert merge_verdicts(a, b) == merge_verdicts(b, a)
    assert merge_verdicts(merge_verdicts(a, b), a) == merge_verdicts(a, b)
    with pytest.raises(ValueError, match="Conflicting"):
        merge_verdicts(a, {"1/codex": {"kind": "FINDINGS", "diff": "sha-1"}})

    # Durable SQLite checkpoint history across supersteps
    db_path = str(tmp_path / "history.sqlite")
    executor = ScriptedExecutor(coder_diffs=["sha-r1"])
    spec = _review_spec()
    sw = OrchestrationSwitcher(
        OrchestrationConfig(
            backend=SDKBackend.LANGGRAPH, thread_id="hist-1", checkpoint_db=db_path
        ),
        executor,
    )
    paused = sw.run_review_loop(spec)
    assert paused.status == RunStatus.WAITING_INBOX
    history = sw.inspect_history()
    assert len(history) >= 4  # input + coder + parallel review_worker + decide + interrupt
    assert any(h["diff_fingerprint"] == "sha-r1" for h in history)


@pytest.mark.parametrize("backend", [SDKBackend.OPENAI_SDK, SDKBackend.LANGGRAPH])
def test_objective_plan_dag_and_seat_rotation_parity(backend: SDKBackend) -> None:
    attempts = {"build": 0}

    def hook(step_id: str, agent: str, ctx: dict) -> tuple[bool, str]:
        if step_id == "build":
            attempts["build"] += 1
            if agent == "claude":
                return False, "seat quota exhausted"
            return True, f"rotated to {agent} ok"
        return True, f"{agent}:{step_id}:ok"

    executor = ScriptedExecutor(step_hook=hook)
    plan = ObjectivePlanSpec(
        title="Ship feature X",
        done_when="tests pass",
        steps=[
            PlanStepSpec(id="plan", title="Plan", agent="claude", prompt="plan"),
            PlanStepSpec(
                id="build",
                title="Build",
                agent="claude",
                fallback_agent="codex",
                prompt="build",
                depends=["plan"],
            ),
            PlanStepSpec(
                id="verify", title="Verify", agent="agy", prompt="verify", depends=["build"]
            ),
        ],
    )
    sw = OrchestrationSwitcher(
        OrchestrationConfig(backend=backend, thread_id=f"obj-{backend.value}"), executor
    )
    res = sw.run_objective_plan(plan)
    assert res.status == RunStatus.COMPLETED
    assert res.outputs["build"] == "rotated to codex ok"
    assert "verify" in res.outputs


@pytest.mark.parametrize("backend", [SDKBackend.OPENAI_SDK, SDKBackend.LANGGRAPH])
@pytest.mark.parametrize("pattern", list(RecipePattern))
def test_all_five_factory_recipe_patterns_parity(
    backend: SDKBackend, pattern: RecipePattern
) -> None:
    step_script = {
        "checker-1": (False, "round 1 failed"),
        "checker-2": (True, "round 2 passed"),
        "splitter": (True, "auth,billing,docs"),
    }
    executor = ScriptedExecutor(step_script=step_script)
    recipe = FactoryRecipeSpec(
        id=f"rec-{pattern.value}",
        name=pattern.value,
        pattern=pattern,
        task="Deliver test slice",
        roles={
            "maker": "claude",
            "builder": "claude",
            "checker": "codex",
            "planner": "claude",
            "tester": "codex",
            "writer": "agy",
            "first": "claude",
            "second": "codex",
            "judge": "agy",
            "splitter": "claude",
            "worker": "codex",
            "merger": "claude",
        },
        max_rounds=3,
    )
    sw = OrchestrationSwitcher(
        OrchestrationConfig(backend=backend, thread_id=f"fac-{backend.value}-{pattern.value}"),
        executor,
    )
    res = sw.run_factory_recipe(recipe)
    assert res.status == RunStatus.COMPLETED
    if pattern in (RecipePattern.MAKER_CHECKER, RecipePattern.LOOP_UNTIL_CHECK):
        assert res.rounds_completed == 2
    if pattern == RecipePattern.FAN_OUT_MERGE:
        assert {"worker:auth", "worker:billing", "worker:docs", "merger"} <= set(res.outputs)


def test_env_switcher_and_cli_demo(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("ONEROOF_ORCHESTRATION_SDK", "openai_sdk")
    assert resolve_backend() == SDKBackend.OPENAI_SDK
    monkeypatch.setenv("ONEROOF_ORCHESTRATION_SDK", "langgraph")
    assert resolve_backend() == SDKBackend.LANGGRAPH

    sw = OrchestrationSwitcher.from_env(ScriptedExecutor())
    assert sw.config.backend == SDKBackend.LANGGRAPH
    sw_openai = sw.switch_to("openai")
    assert sw_openai.config.backend == SDKBackend.OPENAI_SDK

    demo = cast("dict[str, dict[str, Any]]", run_demo())
    assert demo["openai_sdk"]["final_status"] == "approved"
    assert demo["langgraph"]["final_status"] == "approved"
    assert demo["openai_sdk"]["rounds_completed"] == demo["langgraph"]["rounds_completed"] == 2
    assert len(demo["langgraph"]["checkpoint_history"]) >= 5


@pytest.mark.parametrize("pattern", [RecipePattern.MAKER_CHECKER, RecipePattern.LOOP_UNTIL_CHECK])
def test_both_backends_recover_from_a_failed_first_maker_round(pattern: RecipePattern) -> None:
    """Review R1 #4: a round-1 maker failure, then a clean round 2, completes on both backends."""
    maker = "maker" if pattern == RecipePattern.MAKER_CHECKER else "builder"
    spec = FactoryRecipeSpec(id="r", name="r", pattern=pattern, task="t", roles={}, max_rounds=3)
    results = {}
    for backend in (SDKBackend.OPENAI_SDK, SDKBackend.LANGGRAPH):
        ex = ScriptedExecutor(step_script={f"{maker}-1": (False, "build broke")})
        sw = OrchestrationSwitcher(
            OrchestrationConfig(backend=backend, thread_id=f"rec-{backend.value}"), ex
        )
        res = sw.run_factory_recipe(spec)
        results[backend] = (res.status, res.rounds_completed)
    assert results[SDKBackend.OPENAI_SDK] == (RunStatus.COMPLETED, 2)
    assert results[SDKBackend.LANGGRAPH] == results[SDKBackend.OPENAI_SDK]
