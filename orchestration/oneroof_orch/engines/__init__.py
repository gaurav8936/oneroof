"""ONR-149 · Live review-loop decision engines: OpenAI Agents SDK and LangGraph (native is the Swift app)."""

from __future__ import annotations

from typing import Any

from ..review_step import Engine, StepRequest, StepResult


def step(engine: Engine, req: StepRequest, db_path: str) -> StepResult:
    if engine is Engine.LANGGRAPH:
        from . import langgraph_review
        return langgraph_review.step(req, db_path)
    if engine is Engine.OPENAI_AGENTS:
        from . import openai_agents_review
        return openai_agents_review.step(req, db_path)
    raise ValueError("native runs in the One Roof app (Swift), not in the Python runtime")


def history(engine: Engine, session_id: str, db_path: str) -> list[dict[str, Any]]:
    if engine is Engine.LANGGRAPH:
        from . import langgraph_review
        return langgraph_review.history(session_id, db_path)
    if engine is Engine.OPENAI_AGENTS:
        from . import openai_agents_review
        return openai_agents_review.history(session_id, db_path)
    raise ValueError("native keeps its history in the One Roof app")
