"""An objective's plan as a graph: one node per step, edges from each step's dependencies.

Steps with no dependency start in parallel; a step runs once all it depends on have run. A failed step (after its
fallback agent, if any) marks the run failed and later steps do nothing. The graph's shape comes from the plan, so it
is built per plan; the ``SessionExecutor`` comes in the run's context.
"""

from __future__ import annotations

import asyncio
import operator
from collections.abc import Awaitable
from dataclasses import dataclass
from typing import Annotated, Any, NotRequired, Protocol, TypedDict

from langgraph.checkpoint.base import BaseCheckpointSaver
from langgraph.graph import END, START, StateGraph
from langgraph.graph.state import CompiledStateGraph
from langgraph.runtime import Runtime
from langgraph.store.base import BaseStore

from oneroof_graphs.contract import (
    FlowKind,
    ObjectivePlanSpec,
    PlanStepSpec,
    RunResult,
    RunStatus,
    SDKBackend,
    SessionExecutor,
)
from oneroof_graphs.flow_common import merge_dicts, to_trace, trace_entry

GRAPH_NAME = "objective_plan"
RECURSION_LIMIT = 60


class ObjectivePlanInput(TypedDict):
    outputs: NotRequired[dict[str, Any]]


class ObjectivePlanOutput(TypedDict):
    outputs: dict[str, Any]
    failed: bool
    trace: list[dict[str, Any]]


class ObjectivePlanState(TypedDict):
    outputs: Annotated[dict[str, Any], merge_dicts]
    failed: Annotated[bool, operator.or_]
    trace: Annotated[list[dict[str, Any]], operator.add]


@dataclass(frozen=True)
class ObjectivePlanContext:
    executor: SessionExecutor


Ctx = Runtime[ObjectivePlanContext]


class StepNode(Protocol):
    def __call__(
        self, state: ObjectivePlanState, runtime: Runtime[ObjectivePlanContext]
    ) -> Awaitable[dict[str, Any]]: ...


def _step_node(step: PlanStepSpec) -> StepNode:
    async def node(state: ObjectivePlanState, runtime: Ctx) -> dict[str, Any]:
        if state.get("failed", False):
            return {}
        run = runtime.context.executor.run_step
        context = state.get("outputs", {})
        ok, out = await asyncio.to_thread(
            run, step_id=step.id, agent=step.agent, prompt=step.prompt, context=context
        )
        if not ok and step.fallback_agent:
            ok, out = await asyncio.to_thread(
                run, step_id=step.id, agent=step.fallback_agent, prompt=step.prompt, context=context
            )
        return {
            "outputs": {step.id: out} if ok else {},
            "failed": not ok,
            "trace": trace_entry(f"step.{step.id}", out, ok=ok),
        }

    return node


def build_objective_plan_graph(
    spec: ObjectivePlanSpec,
    checkpointer: BaseCheckpointSaver | None = None,
    store: BaseStore | None = None,
) -> CompiledStateGraph[
    ObjectivePlanState, ObjectivePlanContext, ObjectivePlanInput, ObjectivePlanOutput
]:
    """Build the compiled graph for one plan. Raises ``ValueError`` for a dependency on an unknown step."""
    graph = StateGraph(
        ObjectivePlanState,
        input_schema=ObjectivePlanInput,
        output_schema=ObjectivePlanOutput,
        context_schema=ObjectivePlanContext,
    )
    known = {s.id for s in spec.steps}
    has_dependents = {d for s in spec.steps for d in s.depends}
    for s in spec.steps:
        graph.add_node(s.id, _step_node(s))
        for dep in s.depends:
            if dep not in known:
                msg = f"Step {s.id} depends on unknown step {dep}"
                raise ValueError(msg)
        # Review R1 #3: several dependencies are ONE join edge, so the step runs once, after all of them.
        if len(s.depends) == 1:
            graph.add_edge(s.depends[0], s.id)
        elif s.depends:
            graph.add_edge(list(s.depends), s.id)
        if not s.depends:
            graph.add_edge(START, s.id)
        if s.id not in has_dependents:
            graph.add_edge(s.id, END)
    return graph.compile(checkpointer=checkpointer, store=store, name=GRAPH_NAME)


def to_run_result(thread_id: str, output: dict[str, Any]) -> RunResult:
    return RunResult(
        thread_id=thread_id,
        backend=SDKBackend.LANGGRAPH,
        flow=FlowKind.OBJECTIVE_PLAN,
        status=RunStatus.FAILED if output.get("failed") else RunStatus.COMPLETED,
        outputs=output.get("outputs", {}),
        trace=to_trace(output.get("trace", [])),
    )
