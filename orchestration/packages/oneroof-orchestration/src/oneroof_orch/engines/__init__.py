"""Live review-loop decision engines: OpenAI Agents SDK and LangGraph (native is the Swift app).

LangGraph's engine is the ``oneroof-graphs`` library's ``review_decision`` graph; the OpenAI Agents SDK engine is
One Roof's own (``openai_agents_review``).
"""

from __future__ import annotations

import importlib
from types import ModuleType
from typing import Any

from oneroof_graphs.review_decision import service as langgraph_review
from oneroof_graphs.review_decision.events import (
    Engine,
    OwnerAnswer,
    OwnerResult,
    StepRequest,
    StepResult,
)


def _sdk_engine() -> ModuleType:
    """The OpenAI Agents SDK engine, imported on first use so LangGraph calls never load the SDK."""
    return importlib.import_module("oneroof_orch.engines.openai_agents_review")


_NATIVE = "native runs in the One Roof app (Swift), not in the Python runtime"


def step(engine: Engine, req: StepRequest, db_path: str) -> StepResult:
    if engine is Engine.LANGGRAPH:
        return langgraph_review.step(req, db_path)
    if engine is Engine.OPENAI_AGENTS:
        return _sdk_engine().step(req, db_path)
    raise ValueError(_NATIVE)


def history(engine: Engine, session_id: str, db_path: str) -> list[dict[str, Any]]:
    if engine is Engine.LANGGRAPH:
        return langgraph_review.history(session_id, db_path)
    if engine is Engine.OPENAI_AGENTS:
        return _sdk_engine().history(session_id, db_path)
    raise ValueError("native keeps its history in the One Roof app")


def resume(engine: Engine, session_id: str, answer: OwnerAnswer, db_path: str) -> OwnerResult:
    """Send the owner's answer to a paused ``ask_owner`` decision (LangGraph pauses; the others don't)."""
    if engine is Engine.LANGGRAPH:
        return langgraph_review.resume(session_id, answer, db_path)
    msg = f"{engine.value} does not pause for the owner; the app handles the decision"
    raise ValueError(msg)
