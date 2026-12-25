"""Pieces the flow graphs share: reducers, trace entries, and turning a graph's output into a ``RunResult``."""

from __future__ import annotations

from collections.abc import Awaitable
from typing import Any, Protocol

from oneroof_graphs.contract import SDKBackend, TraceEvent


def merge_dicts(left: dict[str, Any], right: dict[str, Any]) -> dict[str, Any]:
    merged = dict(left)
    merged.update(right)
    return merged


def trace_entry(node: str, detail: str, **snapshot: Any) -> list[dict[str, Any]]:  # noqa: ANN401
    """One trace item, as the ``trace`` append reducer expects (a one-element list)."""
    return [{"node": node, "detail": detail, "state_snapshot": snapshot}]


def to_trace(raw: list[dict[str, Any]]) -> list[TraceEvent]:
    return [
        TraceEvent(
            step=i + 1,
            node=item["node"],
            backend=SDKBackend.LANGGRAPH,
            detail=item["detail"],
            state_snapshot=item.get("state_snapshot", {}),
        )
        for i, item in enumerate(raw)
    ]


class StateNode[S](Protocol):
    """A node that reads only the state (LangGraph matches nodes on a parameter named ``state``)."""

    def __call__(self, state: S) -> Awaitable[dict[str, Any]]: ...
