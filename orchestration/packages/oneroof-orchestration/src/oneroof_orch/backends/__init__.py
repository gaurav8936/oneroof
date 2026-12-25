"""Orchestration backends selectable by the One Roof SDK Switcher."""

from __future__ import annotations

from typing import Any, Protocol

from oneroof_graphs.contract import (
    FactoryRecipeSpec,
    InboxDecision,
    ObjectivePlanSpec,
    ReviewLoopSpec,
    RunResult,
)


class OrchestrationBackend(Protocol):
    def run_review_loop(self, spec: ReviewLoopSpec, *, thread_id: str) -> RunResult: ...
    def resume_review_loop(
        self, spec: ReviewLoopSpec, *, thread_id: str, decision: InboxDecision
    ) -> RunResult: ...
    def run_objective_plan(self, spec: ObjectivePlanSpec, *, thread_id: str) -> RunResult: ...
    def run_factory_recipe(self, spec: FactoryRecipeSpec, *, thread_id: str) -> RunResult: ...
    def inspect_history(self, *, thread_id: str) -> list[dict[str, Any]]: ...
