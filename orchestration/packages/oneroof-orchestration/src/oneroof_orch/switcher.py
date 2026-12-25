"""Multi-SDK Orchestration Switcher for One Roof (ONR-LANGGRAPH).

Routes every One Roof orchestration flow (Review Loop, Objective Plan, Factory Recipe)
to the active SDK backend (OpenAI SDK or LangGraph) selected via config or environment.
"""

from __future__ import annotations

import os
from typing import Any

from oneroof_graphs.contract import (
    FactoryRecipeSpec,
    InboxDecision,
    ObjectivePlanSpec,
    OrchestrationConfig,
    ReviewLoopSpec,
    RunResult,
    SDKBackend,
    SessionExecutor,
)

from oneroof_orch.backends import OrchestrationBackend
from oneroof_orch.backends.langgraph_backend import LangGraphBackend
from oneroof_orch.backends.openai_backend import OpenAISDKBackend


def resolve_backend(explicit: SDKBackend | str | None = None) -> SDKBackend:
    """Resolve the active SDK backend from explicit choice or ONEROOF_ORCHESTRATION_SDK."""
    if isinstance(explicit, SDKBackend):
        return explicit
    raw = explicit or os.environ.get("ONEROOF_ORCHESTRATION_SDK", SDKBackend.LANGGRAPH.value)
    normalized = raw.strip().lower().replace("-", "_")
    aliases = {
        "openai": SDKBackend.OPENAI_SDK,
        "openai_sdk": SDKBackend.OPENAI_SDK,
        "langgraph": SDKBackend.LANGGRAPH,
        "graph": SDKBackend.LANGGRAPH,
    }
    if normalized not in aliases:
        raise ValueError(
            f"Unsupported orchestration SDK backend: {raw!r} (expected openai_sdk or langgraph)"
        )
    return aliases[normalized]


class OrchestrationSwitcher:
    """Single entry point that switches One Roof flows cleanly between OpenAI SDK and LangGraph."""

    def __init__(self, config: OrchestrationConfig, executor: SessionExecutor) -> None:
        self.config = config
        self.executor = executor
        self._backends: dict[SDKBackend, OrchestrationBackend] = {
            SDKBackend.OPENAI_SDK: OpenAISDKBackend(config, executor),
            SDKBackend.LANGGRAPH: LangGraphBackend(config, executor),
        }

    @classmethod
    def from_env(
        cls,
        executor: SessionExecutor,
        *,
        backend: SDKBackend | str | None = None,
        thread_id: str = "run-1",
        checkpoint_db: str = ":memory:",
        workspace_path: str = ".",
    ) -> OrchestrationSwitcher:
        cfg = OrchestrationConfig(
            backend=resolve_backend(backend),
            thread_id=thread_id,
            checkpoint_db=checkpoint_db,
            workspace_path=workspace_path,
        )
        return cls(cfg, executor)

    @property
    def active_backend(self) -> OrchestrationBackend:
        return self._backends[self.config.backend]

    def switch_to(self, backend: SDKBackend | str) -> OrchestrationSwitcher:
        """Return a new switcher bound to another SDK backend, sharing config & executor."""
        new_cfg = self.config.model_copy(update={"backend": resolve_backend(backend)})
        return OrchestrationSwitcher(new_cfg, self.executor)

    def run_review_loop(self, spec: ReviewLoopSpec, *, thread_id: str | None = None) -> RunResult:
        return self.active_backend.run_review_loop(
            spec, thread_id=thread_id or self.config.thread_id
        )

    def resume_review_loop(
        self,
        spec: ReviewLoopSpec,
        decision: InboxDecision,
        *,
        thread_id: str | None = None,
    ) -> RunResult:
        return self.active_backend.resume_review_loop(
            spec, thread_id=thread_id or self.config.thread_id, decision=decision
        )

    def run_objective_plan(
        self, spec: ObjectivePlanSpec, *, thread_id: str | None = None
    ) -> RunResult:
        return self.active_backend.run_objective_plan(
            spec, thread_id=thread_id or self.config.thread_id
        )

    def run_factory_recipe(
        self, spec: FactoryRecipeSpec, *, thread_id: str | None = None
    ) -> RunResult:
        return self.active_backend.run_factory_recipe(
            spec, thread_id=thread_id or self.config.thread_id
        )

    def inspect_history(self, *, thread_id: str | None = None) -> list[dict[str, Any]]:
        return self.active_backend.inspect_history(thread_id=thread_id or self.config.thread_id)
