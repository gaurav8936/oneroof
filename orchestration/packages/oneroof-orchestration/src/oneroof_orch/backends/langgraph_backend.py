"""LangGraph backend for One Roof's SDK switcher: runs the ``oneroof-graphs`` flow graphs.

The graphs (review loop, objective plan, factory recipes) live in the library; this adapter picks the checkpointer
from the config, passes the spec and the session executor in the run's context, and turns each output into a
``RunResult``. ``":memory:"`` keeps one in-memory saver per backend so a paused run can be resumed in-process.
"""

from __future__ import annotations

import asyncio
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from typing import Any

from langgraph.checkpoint.base import BaseCheckpointSaver
from langgraph.checkpoint.memory import InMemorySaver
from langgraph.types import Command
from oneroof_graphs.checkpoint import async_checkpointer
from oneroof_graphs.contract import (
    FactoryRecipeSpec,
    InboxDecision,
    ObjectivePlanSpec,
    OrchestrationConfig,
    ReviewLoopSpec,
    RunResult,
    SessionExecutor,
)
from oneroof_graphs.factory_recipe import graph as factory_recipe
from oneroof_graphs.factory_recipe.graph import FactoryRecipeContext, build_factory_recipe_graph
from oneroof_graphs.objective_plan import graph as objective_plan
from oneroof_graphs.objective_plan.graph import ObjectivePlanContext, build_objective_plan_graph
from oneroof_graphs.review_loop import graph as review_loop
from oneroof_graphs.review_loop.graph import (
    ReviewLoopContext,
    ReviewLoopInput,
    build_review_loop_graph,
)

LEGACY_MEMORY = ":memory:"


def _config(thread_id: str, recursion_limit: int, flow: str) -> Any:  # noqa: ANN401  # RunnableConfig is a TypedDict
    return {
        "configurable": {"thread_id": thread_id},
        "recursion_limit": recursion_limit,
        "metadata": {"source_component": f"oneroof_graphs.{flow}"},
    }


class LangGraphBackend:
    """Runs every One Roof flow on the library's LangGraph graphs."""

    def __init__(self, config: OrchestrationConfig, executor: SessionExecutor) -> None:
        self.config = config
        self.executor = executor
        self._memory_saver = InMemorySaver()

    @asynccontextmanager
    async def _saver(self) -> AsyncIterator[BaseCheckpointSaver]:
        if self.config.checkpoint_db == LEGACY_MEMORY:
            yield self._memory_saver
            return
        async with async_checkpointer(self.config.checkpoint_db) as saver:
            yield saver

    async def _review(
        self, spec: ReviewLoopSpec, thread_id: str, payload: ReviewLoopInput | Command
    ) -> RunResult:
        async with self._saver() as saver:
            app = build_review_loop_graph(checkpointer=saver)
            cfg = _config(thread_id, review_loop.RECURSION_LIMIT, "review_loop")
            if isinstance(payload, Command) and not (await app.aget_state(cfg)).next:
                msg = f"No pending LangGraph interrupt for thread {thread_id}"
                raise ValueError(msg)
            out = await app.ainvoke(
                payload, cfg, context=ReviewLoopContext(spec=spec, executor=self.executor)
            )
        return review_loop.to_run_result(thread_id, out)

    def run_review_loop(self, spec: ReviewLoopSpec, *, thread_id: str) -> RunResult:
        return asyncio.run(self._review(spec, thread_id, ReviewLoopInput(thread_id=thread_id)))

    def resume_review_loop(
        self, spec: ReviewLoopSpec, *, thread_id: str, decision: InboxDecision
    ) -> RunResult:
        return asyncio.run(
            self._review(spec, thread_id, Command(resume=decision.model_dump(mode="json")))
        )

    async def _objective(self, spec: ObjectivePlanSpec, thread_id: str) -> RunResult:
        async with self._saver() as saver:
            app = build_objective_plan_graph(spec, checkpointer=saver)
            out = await app.ainvoke(
                {"outputs": {}},
                _config(thread_id, objective_plan.RECURSION_LIMIT, "objective_plan"),
                context=ObjectivePlanContext(executor=self.executor),
            )
        return objective_plan.to_run_result(thread_id, out)

    def run_objective_plan(self, spec: ObjectivePlanSpec, *, thread_id: str) -> RunResult:
        return asyncio.run(self._objective(spec, thread_id))

    async def _factory(self, spec: FactoryRecipeSpec, thread_id: str) -> RunResult:
        async with self._saver() as saver:
            app = build_factory_recipe_graph(spec.pattern, checkpointer=saver)
            out = await app.ainvoke(
                {"max_rounds": spec.max_rounds},
                _config(thread_id, factory_recipe.RECURSION_LIMIT, "factory_recipe"),
                context=FactoryRecipeContext(spec=spec, executor=self.executor),
            )
        return factory_recipe.to_run_result(thread_id, out)

    def run_factory_recipe(self, spec: FactoryRecipeSpec, *, thread_id: str) -> RunResult:
        return asyncio.run(self._factory(spec, thread_id))

    async def _history(self, thread_id: str) -> list[dict[str, Any]]:
        rows: list[dict[str, Any]] = []
        async with self._saver() as saver:
            async for tup in saver.alist({"configurable": {"thread_id": thread_id}}):
                meta = tup.metadata or {}
                ch = tup.checkpoint.get("channel_values", {})
                rows.append(
                    {
                        "checkpoint_id": tup.config.get("configurable", {}).get("checkpoint_id"),
                        "step": meta.get("step"),
                        "source": meta.get("source"),
                        "round_num": ch.get("round_num"),
                        "status": ch.get("status"),
                        "diff_fingerprint": ch.get("diff_fingerprint"),
                    }
                )
        return list(reversed(rows))

    def inspect_history(self, *, thread_id: str) -> list[dict[str, Any]]:
        """Read durable LangGraph checkpoint snapshots for time-travel / RunReplay."""
        return asyncio.run(self._history(thread_id))
