"""The five factory-recipe patterns as graphs.

* ``pipeline``          planner → builder → tester → writer
* ``makerChecker``      maker → checker, back to the maker until the check passes or the round limit
* ``loopUntilCheck``    the same loop with a builder
* ``twoAnswersJudge``   two solvers in parallel, then a judge
* ``fanOutMerge``       a splitter, one worker per part (``Send``), then a merger

The pattern sets the graph's shape, so the graph is built per pattern; the recipe spec and the ``SessionExecutor``
come in the run's context.
"""

from __future__ import annotations

import asyncio
import operator
from collections.abc import Awaitable
from dataclasses import dataclass
from typing import Annotated, Any, Protocol, TypedDict

from langgraph.checkpoint.base import BaseCheckpointSaver
from langgraph.graph import END, START, StateGraph
from langgraph.graph.state import CompiledStateGraph
from langgraph.runtime import Runtime
from langgraph.store.base import BaseStore
from langgraph.types import Send

from oneroof_graphs.contract import (
    FactoryRecipeSpec,
    FlowKind,
    RecipePattern,
    RunResult,
    RunStatus,
    SDKBackend,
    SessionExecutor,
)
from oneroof_graphs.flow_common import merge_dicts, to_trace, trace_entry

GRAPH_NAME = "factory_recipe"
RECURSION_LIMIT = 50
PIPELINE_ROLES = ("planner", "builder", "tester", "writer")


class FactoryRecipeInput(TypedDict):
    max_rounds: int


class FactoryRecipeOutput(TypedDict):
    round_num: int
    outputs: dict[str, Any]
    failed: bool
    status: str
    trace: list[dict[str, Any]]


class FactoryRecipeState(TypedDict):
    max_rounds: int
    round_num: int
    last_check_ok: bool
    # Review R1 #4: this round's maker result (replaced each round); `failed` stays sticky for the other patterns.
    last_maker_ok: bool
    parts: list[str]
    outputs: Annotated[dict[str, Any], merge_dicts]
    failed: Annotated[bool, operator.or_]
    status: str
    trace: Annotated[list[dict[str, Any]], operator.add]


class PartJob(TypedDict):
    part: str
    outputs: dict[str, Any]


@dataclass(frozen=True)
class FactoryRecipeContext:
    spec: FactoryRecipeSpec
    executor: SessionExecutor

    def agent(self, role: str, default: str) -> str:
        return self.spec.roles.get(role, default)


Ctx = Runtime[FactoryRecipeContext]


class Node(Protocol):
    def __call__(
        self, state: FactoryRecipeState, runtime: Runtime[FactoryRecipeContext]
    ) -> Awaitable[dict[str, Any]]: ...


Builder = StateGraph[
    FactoryRecipeState, FactoryRecipeContext, FactoryRecipeInput, FactoryRecipeOutput
]


async def _run(
    ctx: FactoryRecipeContext, step_id: str, agent: str, prompt: str, context: dict[str, Any]
) -> tuple[bool, str]:
    return await asyncio.to_thread(
        ctx.executor.run_step, step_id=step_id, agent=agent, prompt=prompt, context=context
    )


def _status(ok: bool) -> str:
    return RunStatus.COMPLETED.value if ok else RunStatus.FAILED.value


# ── pipeline ──
def _pipeline_stage(role: str) -> Node:
    async def node(state: FactoryRecipeState, runtime: Ctx) -> dict[str, Any]:
        if state.get("failed", False):
            return {}
        ctx = runtime.context
        ok, out = await _run(
            ctx,
            role,
            ctx.agent(role, "claude"),
            f"{role}: {ctx.spec.task}",
            state.get("outputs", {}),
        )
        return {
            "outputs": {role: out},
            "failed": not ok,
            "status": _status(ok),
            "round_num": 1,
            "trace": trace_entry(role, out, ok=ok),
        }

    return node


def _add_pipeline(
    graph: StateGraph[
        FactoryRecipeState, FactoryRecipeContext, FactoryRecipeInput, FactoryRecipeOutput
    ],
) -> None:
    previous = START
    for role in PIPELINE_ROLES:
        graph.add_node(role, _pipeline_stage(role))
        graph.add_edge(previous, role)
        previous = role
    graph.add_edge(previous, END)


# ── maker/checker and loop-until-check ──
def _maker(maker_role: str) -> Node:
    async def node(state: FactoryRecipeState, runtime: Ctx) -> dict[str, Any]:
        ctx = runtime.context
        r = state.get("round_num", 0) + 1
        ok, out = await _run(
            ctx,
            f"{maker_role}-{r}",
            ctx.agent(maker_role, "claude"),
            f"{maker_role} round {r}: {ctx.spec.task}",
            state.get("outputs", {}),
        )
        return {
            "round_num": r,
            "outputs": {f"{maker_role}-{r}": out},
            "last_maker_ok": ok,
            "trace": trace_entry(maker_role, out, round=r),
        }

    return node


async def checker(state: FactoryRecipeState, runtime: Ctx) -> dict[str, Any]:
    ctx = runtime.context
    r = state["round_num"]
    ok, out = await _run(
        ctx,
        f"checker-{r}",
        ctx.agent("checker", "codex"),
        f"checker round {r}: {ctx.spec.finish_check}",
        state.get("outputs", {}),
    )
    done_ok = ok and state.get("last_maker_ok", True)
    if done_ok:
        status = RunStatus.COMPLETED
    elif r >= state["max_rounds"]:
        status = RunStatus.NEEDS_DECISION
    else:
        status = RunStatus.RUNNING
    return {
        "last_check_ok": done_ok,
        "status": status.value,
        "outputs": {f"checker-{r}": out},
        "trace": trace_entry("checker", out, round=r, ok=ok),
    }


def route_check(state: FactoryRecipeState) -> str:
    if state.get("last_check_ok", False) or state["round_num"] >= state["max_rounds"]:
        return END
    return "maker"


def _add_maker_checker(graph: Builder, maker_role: str) -> None:
    graph.add_node("maker", _maker(maker_role))
    graph.add_node("checker", checker)
    graph.add_edge(START, "maker")
    graph.add_edge("maker", "checker")
    graph.add_conditional_edges("checker", route_check, ["maker", END])


# ── two answers + judge ──
def _solver(role: str) -> Node:
    async def node(state: FactoryRecipeState, runtime: Ctx) -> dict[str, Any]:
        ctx = runtime.context
        ok, out = await _run(
            ctx,
            role,
            ctx.agent(role, "claude"),
            f"{role}: {ctx.spec.task}",
            state.get("outputs", {}),
        )
        return {"outputs": {role: out}, "failed": not ok, "trace": trace_entry(role, out, ok=ok)}

    return node


async def judge(state: FactoryRecipeState, runtime: Ctx) -> dict[str, Any]:
    if state.get("failed", False):
        return {"status": RunStatus.FAILED.value, "round_num": 1}
    ctx = runtime.context
    ok, out = await _run(
        ctx, "judge", ctx.agent("judge", "agy"), f"judge: {ctx.spec.task}", state.get("outputs", {})
    )
    return {
        "outputs": {"judge": out},
        "failed": not ok,
        "status": _status(ok),
        "round_num": 1,
        "trace": trace_entry("judge", out, ok=ok),
    }


def _add_two_answers_judge(
    graph: StateGraph[
        FactoryRecipeState, FactoryRecipeContext, FactoryRecipeInput, FactoryRecipeOutput
    ],
) -> None:
    graph.add_node("first", _solver("first"))
    graph.add_node("second", _solver("second"))
    graph.add_node("judge", judge)
    graph.add_edge(START, "first")
    graph.add_edge(START, "second")
    graph.add_edge(["first", "second"], "judge")
    graph.add_edge("judge", END)


# ── fan-out / merge ──
async def splitter(state: FactoryRecipeState, runtime: Ctx) -> dict[str, Any]:
    ctx = runtime.context
    ok, out = await _run(
        ctx,
        "splitter",
        ctx.agent("splitter", "claude"),
        f"split: {ctx.spec.task}",
        state.get("outputs", {}),
    )
    parts = [p.strip() for p in out.split(",") if p.strip()] or ["part-1", "part-2"]
    return {
        "parts": parts,
        "outputs": {"splitter": out},
        "failed": not ok,
        "trace": trace_entry("splitter", out, parts=parts),
    }


def fan_out_parts(state: FactoryRecipeState) -> list[Send]:
    outputs = state.get("outputs", {})
    return [Send("worker", PartJob(part=p, outputs=outputs)) for p in state.get("parts", [])]


async def worker(state: PartJob, runtime: Ctx) -> dict[str, Any]:
    ctx = runtime.context
    job = state
    part = job["part"]
    ok, out = await _run(
        ctx, f"worker:{part}", ctx.agent("worker", "codex"), f"work {part}", job["outputs"]
    )
    return {
        "outputs": {f"worker:{part}": out},
        "failed": not ok,
        "trace": trace_entry("worker", out, part=part),
    }


async def merger(state: FactoryRecipeState, runtime: Ctx) -> dict[str, Any]:
    ctx = runtime.context
    ok, out = await _run(
        ctx,
        "merger",
        ctx.agent("merger", "claude"),
        f"merge: {ctx.spec.task}",
        state.get("outputs", {}),
    )
    final_ok = ok and not state.get("failed", False)
    return {
        "outputs": {"merger": out},
        "round_num": 1,
        "status": _status(final_ok),
        "trace": trace_entry("merger", out, ok=final_ok),
    }


def _add_fan_out_merge(
    graph: StateGraph[
        FactoryRecipeState, FactoryRecipeContext, FactoryRecipeInput, FactoryRecipeOutput
    ],
) -> None:
    graph.add_node("splitter", splitter)
    graph.add_node("worker", worker)
    graph.add_node("merger", merger)
    graph.add_edge(START, "splitter")
    graph.add_conditional_edges("splitter", fan_out_parts, ["worker"])
    graph.add_edge("worker", "merger")
    graph.add_edge("merger", END)


def build_factory_recipe_graph(
    pattern: RecipePattern,
    checkpointer: BaseCheckpointSaver | None = None,
    store: BaseStore | None = None,
) -> CompiledStateGraph[
    FactoryRecipeState, FactoryRecipeContext, FactoryRecipeInput, FactoryRecipeOutput
]:
    graph = StateGraph(
        FactoryRecipeState,
        input_schema=FactoryRecipeInput,
        output_schema=FactoryRecipeOutput,
        context_schema=FactoryRecipeContext,
    )
    if pattern == RecipePattern.PIPELINE:
        _add_pipeline(graph)
    elif pattern == RecipePattern.MAKER_CHECKER:
        _add_maker_checker(graph, "maker")
    elif pattern == RecipePattern.LOOP_UNTIL_CHECK:
        _add_maker_checker(graph, "builder")
    elif pattern == RecipePattern.TWO_ANSWERS_JUDGE:
        _add_two_answers_judge(graph)
    else:
        _add_fan_out_merge(graph)
    return graph.compile(checkpointer=checkpointer, store=store, name=GRAPH_NAME)


def to_run_result(thread_id: str, output: dict[str, Any]) -> RunResult:
    return RunResult(
        thread_id=thread_id,
        backend=SDKBackend.LANGGRAPH,
        flow=FlowKind.FACTORY_RECIPE,
        status=RunStatus(output.get("status", RunStatus.RUNNING.value)),
        rounds_completed=output.get("round_num", 0),
        outputs=output.get("outputs", {}),
        trace=to_trace(output.get("trace", [])),
    )
