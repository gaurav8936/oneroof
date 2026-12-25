"""The flow graphs run end to end with a scripted executor passed in the run's context."""

from dataclasses import dataclass, field
from typing import Any

import pytest
from langgraph.checkpoint.memory import InMemorySaver
from langgraph.types import Command
from oneroof_graphs.contract import (
    FactoryRecipeSpec,
    InboxDecision,
    ObjectivePlanSpec,
    PlanStepSpec,
    RecipePattern,
    ReviewerSpec,
    ReviewLoopSpec,
    RunStatus,
    SessionExecutor,
    Verdict,
    VerdictKind,
)
from oneroof_graphs.factory_recipe.graph import (
    FactoryRecipeContext,
    build_factory_recipe_graph,
)
from oneroof_graphs.factory_recipe.graph import to_run_result as factory_result
from oneroof_graphs.objective_plan.graph import ObjectivePlanContext, build_objective_plan_graph
from oneroof_graphs.objective_plan.graph import to_run_result as plan_result
from oneroof_graphs.review_loop.graph import (
    ReviewLoopContext,
    build_review_loop_graph,
    merge_verdicts,
)
from oneroof_graphs.review_loop.graph import to_run_result as review_result


@dataclass
class FakeExecutor:
    """Round 1: codex finds something; round 2: everyone passes. Steps fail when their id is in ``failing``."""

    failing: set[str] = field(default_factory=set)
    calls: list[str] = field(default_factory=list)
    diff: str = ""

    def run_coder_turn(
        self, *, lead_agent: str, task: str, round_num: int, prior_findings: list[str]
    ) -> tuple[str, str]:
        self.diff = f"sha-r{round_num}"
        self.calls.append(f"coder:{lead_agent}:{round_num}:{len(prior_findings)}")
        return self.diff, f"{task} r{round_num}"

    def run_reviewer_turn(
        self, *, reviewer: ReviewerSpec, task: str, round_num: int, diff_fingerprint: str
    ) -> Verdict:
        findings = ["add a test"] if (round_num, reviewer.agent) == (1, "codex") else []
        return Verdict(
            round_num=round_num,
            reviewer_agent=reviewer.agent,
            role=reviewer.role,
            diff_fingerprint=diff_fingerprint,
            kind=VerdictKind.FINDINGS if findings else VerdictKind.PASS,
            summary=task,
            findings=findings,
        )

    def run_step(
        self, *, step_id: str, agent: str, prompt: str, context: dict[str, Any]
    ) -> tuple[bool, str]:
        self.calls.append(f"step:{step_id}:{agent}")
        if step_id == "splitter":
            return True, "x,y,z"
        return step_id not in self.failing, f"{prompt} ({len(context)})"

    def current_diff_fingerprint(self) -> str:
        return self.diff


SPEC = ReviewLoopSpec(
    task="t",
    reviewers=[ReviewerSpec(agent="codex"), ReviewerSpec(role="security", agent="agy")],
)


def test_the_fake_is_a_session_executor() -> None:
    assert isinstance(FakeExecutor(), SessionExecutor)


async def test_review_loop_fixes_then_pauses_then_the_owner_approves() -> None:
    ex = FakeExecutor()
    app = build_review_loop_graph(checkpointer=InMemorySaver())
    cfg: Any = {"configurable": {"thread_id": "T"}}
    ctx = ReviewLoopContext(spec=SPEC, executor=ex)
    paused = review_result("T", await app.ainvoke({"thread_id": "T"}, cfg, context=ctx))
    assert paused.status is RunStatus.WAITING_INBOX
    assert paused.rounds_completed == 2
    assert paused.pending_gate is not None
    assert ex.calls == ["coder:claude:1:0", "coder:claude:2:1"]
    decision = InboxDecision(action="approve", expected_diff_fingerprint="sha-r2")
    done = review_result(
        "T", await app.ainvoke(Command(resume=decision.model_dump(mode="json")), cfg, context=ctx)
    )
    assert done.status is RunStatus.APPROVED
    assert [t.node for t in done.trace][-1] == "inbox_gate"


async def test_a_stale_approval_is_refused() -> None:
    ex = FakeExecutor()
    app = build_review_loop_graph(checkpointer=InMemorySaver())
    cfg: Any = {"configurable": {"thread_id": "T"}}
    ctx = ReviewLoopContext(spec=SPEC, executor=ex)
    await app.ainvoke({"thread_id": "T"}, cfg, context=ctx)
    stale = InboxDecision(action="approve", expected_diff_fingerprint="sha-r1")
    with pytest.raises(ValueError, match="Stale Inbox decision"):
        await app.ainvoke(Command(resume=stale.model_dump(mode="json")), cfg, context=ctx)


async def test_a_lead_only_review_loop_goes_straight_to_decide() -> None:
    spec = ReviewLoopSpec(
        task="t", reviewers=[ReviewerSpec(agent="claude")], require_owner_approval=False
    )
    app = build_review_loop_graph()
    out = await app.ainvoke(
        {"thread_id": "T"}, context=ReviewLoopContext(spec=spec, executor=FakeExecutor())
    )
    assert out["gate_reason"] == "round_limit_reached"


def test_conflicting_verdicts_for_one_key_raise() -> None:
    assert merge_verdicts({"1/a": {"k": 1}}, {"1/a": {"k": 1}}) == {"1/a": {"k": 1}}
    with pytest.raises(ValueError, match="Conflicting"):
        merge_verdicts({"1/a": {"k": 1}}, {"1/a": {"k": 2}})


async def test_objective_plan_runs_in_dependency_order_with_fallback() -> None:
    spec = ObjectivePlanSpec(
        title="t",
        done_when="d",
        steps=[
            PlanStepSpec(id="a", title="a", agent="claude", prompt="pa"),
            PlanStepSpec(
                id="b", title="b", agent="codex", prompt="pb", depends=["a"], fallback_agent="agy"
            ),
        ],
    )
    ex = FakeExecutor(failing=set())
    out = await build_objective_plan_graph(spec).ainvoke(
        {"outputs": {}}, context=ObjectivePlanContext(executor=ex)
    )
    res = plan_result("T", out)
    assert res.status is RunStatus.COMPLETED
    assert ex.calls == ["step:a:claude", "step:b:codex"]


@pytest.mark.parametrize(
    ("pattern", "expected_status"),
    [
        (RecipePattern.PIPELINE, RunStatus.COMPLETED),
        (RecipePattern.MAKER_CHECKER, RunStatus.COMPLETED),
        (RecipePattern.LOOP_UNTIL_CHECK, RunStatus.COMPLETED),
        (RecipePattern.TWO_ANSWERS_JUDGE, RunStatus.COMPLETED),
        (RecipePattern.FAN_OUT_MERGE, RunStatus.COMPLETED),
    ],
    ids=lambda v: getattr(v, "value", str(v)),
)
async def test_every_recipe_pattern_completes(
    pattern: RecipePattern, expected_status: RunStatus
) -> None:
    spec = FactoryRecipeSpec(id="r", name="r", pattern=pattern, task="t", roles={})
    ex = FakeExecutor()
    out = await build_factory_recipe_graph(pattern).ainvoke(
        {"max_rounds": spec.max_rounds}, context=FactoryRecipeContext(spec=spec, executor=ex)
    )
    assert factory_result("T", out).status is expected_status
    if pattern == RecipePattern.FAN_OUT_MERGE:
        assert {"step:worker:x:codex", "step:worker:y:codex", "step:worker:z:codex"} <= set(
            ex.calls
        )


async def test_maker_checker_stops_at_the_round_limit() -> None:
    spec = FactoryRecipeSpec(
        id="r", name="r", pattern=RecipePattern.MAKER_CHECKER, task="t", roles={}, max_rounds=2
    )
    ex = FakeExecutor(failing={"checker-1", "checker-2"})
    out = await build_factory_recipe_graph(spec.pattern).ainvoke(
        {"max_rounds": 2}, context=FactoryRecipeContext(spec=spec, executor=ex)
    )
    res = factory_result("T", out)
    assert (res.status, res.rounds_completed) == (RunStatus.NEEDS_DECISION, 2)


@dataclass
class RecordingExecutor(FakeExecutor):
    """Records each step with the outputs it could see."""

    seen: list[tuple[str, list[str]]] = field(default_factory=list)

    def run_step(
        self, *, step_id: str, agent: str, prompt: str, context: dict[str, Any]
    ) -> tuple[bool, str]:
        self.seen.append((step_id, sorted(context)))
        return super().run_step(step_id=step_id, agent=agent, prompt=prompt, context=context)


async def test_a_join_step_waits_for_every_dependency_and_runs_once() -> None:
    """Review R1 #3: ``a -> b -> join`` and ``c -> join``: ``join`` runs once, after ``b`` and ``c``."""
    spec = ObjectivePlanSpec(
        title="t",
        done_when="d",
        steps=[
            PlanStepSpec(id="a", title="a", agent="claude", prompt="pa"),
            PlanStepSpec(id="b", title="b", agent="claude", prompt="pb", depends=["a"]),
            PlanStepSpec(id="c", title="c", agent="claude", prompt="pc"),
            PlanStepSpec(id="join", title="j", agent="claude", prompt="pj", depends=["b", "c"]),
        ],
    )
    ex = RecordingExecutor()
    out = await build_objective_plan_graph(spec).ainvoke(
        {"outputs": {}}, context=ObjectivePlanContext(executor=ex)
    )
    joins = [ctx for step, ctx in ex.seen if step == "join"]
    assert joins == [["a", "b", "c"]]
    assert plan_result("T", out).status is RunStatus.COMPLETED


@pytest.mark.parametrize("pattern", [RecipePattern.MAKER_CHECKER, RecipePattern.LOOP_UNTIL_CHECK])
async def test_a_failed_first_maker_round_can_recover_in_round_two(pattern: RecipePattern) -> None:
    """Review R1 #4: a round-1 maker failure must not latch the run as failed for every later round."""
    maker = "maker" if pattern == RecipePattern.MAKER_CHECKER else "builder"
    spec = FactoryRecipeSpec(id="r", name="r", pattern=pattern, task="t", roles={}, max_rounds=3)
    ex = FakeExecutor(failing={f"{maker}-1"})
    out = await build_factory_recipe_graph(pattern).ainvoke(
        {"max_rounds": 3}, context=FactoryRecipeContext(spec=spec, executor=ex)
    )
    res = factory_result("T", out)
    assert (res.status, res.rounds_completed) == (RunStatus.COMPLETED, 2)
