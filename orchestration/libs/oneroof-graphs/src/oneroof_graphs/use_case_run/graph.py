"""One case through a use case's pipeline, as a graph (VLN-270: the Veylan Studio runs its use cases on this).

A use case's recipe is a list of steps. The graph walks them in order:

* ``never_rules``  first: a request that asks for what a never rule forbids ends the run before any step acts.
* one node per recipe step; after each, a step that held the case for a person ends the run (the case is theirs).
* ``sign_off``     optional last node: the run pauses with ``interrupt()`` until a person signs it off or sends it
  back, and resumes with ``Command(resume=SignOff(...))``. This is the Studio's sign-off, held in the graph's own
  checkpointed state, so a platform that resumes LangGraph threads (Veylan's) can drive it unchanged.

The work of each step happens outside the graph, in the run's context: a ``StepExecutor`` (the Studio's runner, or
Veylan's agents) is passed per run as ``context=``, never closed over, never written to a checkpoint. The steps are
the graph's shape, so the factory takes them: ``build_use_case_run_graph(steps, sign_off=..., checkpointer=None,
store=None)``.
"""

from __future__ import annotations

import operator
from dataclasses import dataclass, field
from itertools import pairwise
from typing import Annotated, Any, Literal, NotRequired, Protocol, TypedDict

from langchain_core.runnables import RunnableConfig
from langgraph.checkpoint.base import BaseCheckpointSaver
from langgraph.graph import END, START, StateGraph
from langgraph.graph.state import CompiledStateGraph
from langgraph.runtime import Runtime
from langgraph.store.base import BaseStore
from langgraph.types import interrupt
from pydantic import BaseModel, Field

GRAPH_NAME = "use_case_run"
NEVER_NODE = "never_rules"
SIGN_OFF_NODE = "sign_off"
SOURCE_COMPONENT = "oneroof_graphs.use_case_run"


class StepExecutor(Protocol):
    """What the graph asks of whoever runs the steps. Every engine asks the same questions, so they stop alike."""

    async def check_never(self) -> dict[str, Any] | None:
        """None when no never rule is broken; else ``{"stopped_at": ..., "why": ...}``."""
        ...

    async def run_step(self, key: str) -> dict[str, Any]:
        """Run one recipe step and return its record (``by``, ``did``, ``output``, ...)."""
        ...

    def halts_at(self, key: str, record: dict[str, Any]) -> bool:
        """Does this step's record hold the case for a person?"""
        ...

    def halt_note(self, key: str) -> str:
        """Why the hold at this step stops the run (for the run record)."""
        ...


class SignOff(BaseModel):
    """A person's verdict on a finished case: what resumes the graph at ``sign_off``."""

    verdict: Literal["signed_off", "sent_back"]
    by: str = Field(min_length=1)
    note: str = ""

    def model_post_init(self, _context: Any) -> None:  # noqa: ANN401
        if self.verdict == "sent_back" and not self.note.strip():
            msg = "a send-back needs a note saying why"
            raise ValueError(msg)


class UseCaseRunInput(TypedDict):
    case_id: str


class UseCaseRunOutput(TypedDict):
    case_id: str
    walked: list[str]
    stopped_at: str | None
    why: str | None
    sign_off: NotRequired[dict[str, Any] | None]


class UseCaseRunState(TypedDict):
    case_id: str
    walked: Annotated[list[str], operator.add]
    stopped_at: NotRequired[str | None]
    why: NotRequired[str | None]
    sign_off: NotRequired[dict[str, Any] | None]


@dataclass(frozen=True)
class UseCaseRunContext:
    """Who runs the steps, for which use case. Passed per run as ``context=``; never written to a checkpoint."""

    executor: StepExecutor
    use_case_id: str = ""
    stop_on_hold: bool = True
    signers: tuple[str, ...] = ()
    extra: dict[str, Any] = field(default_factory=dict)


async def _never(state: UseCaseRunState, runtime: Runtime[UseCaseRunContext]) -> dict[str, Any]:  # noqa: ARG001
    held = await runtime.context.executor.check_never()
    if held:
        return {"walked": [], "stopped_at": held["stopped_at"], "why": held["why"]}
    return {"walked": [], "stopped_at": None, "why": None}


def _step(key: str):  # noqa: ANN202  # a node factory, typed by LangGraph's matching on parameter names
    async def node(state: UseCaseRunState, runtime: Runtime[UseCaseRunContext]) -> dict[str, Any]:  # noqa: ARG001
        ex = runtime.context.executor
        record = await ex.run_step(key)
        held = runtime.context.stop_on_hold and ex.halts_at(key, record)
        return {
            "walked": [key],
            "stopped_at": key if held else None,
            "why": f"'{key}' held this case for a person ({ex.halt_note(key)})" if held else None,
        }

    node.__name__ = f"step_{key}"
    return node


def sign_off_pause(
    case_id: str, walked: list[str], signers: tuple[str, ...] = ()
) -> dict[str, Any]:
    """The pause the graph hands its resumer, in the shape of Veylan's HumanStep pause (``workflows.executor``):
    ``step_id``, ``step_name``, ``reason``, ``prompt`` and the answer's ``response_schema`` (what Veylan's
    ``resume_run`` checks an answer against), plus who may sign and what the case walked."""
    pause: dict[str, Any] = {
        "step_id": SIGN_OFF_NODE,
        "step_name": "Sign-off",
        "reason": "approval",
        "prompt": f"Sign off case {case_id}, or send it back with a note saying why.",
        "response_schema": SignOff.model_json_schema(),
        "awaiting": SIGN_OFF_NODE,
        "case_id": case_id,
        "walked": walked,
    }
    if signers:
        pause["recipient_user_ids"] = list(signers)
    return pause


async def _sign_off(state: UseCaseRunState, runtime: Runtime[UseCaseRunContext]) -> dict[str, Any]:
    raw = interrupt(
        sign_off_pause(state["case_id"], state.get("walked", []), runtime.context.signers)
    )
    answer = SignOff.model_validate(raw)
    return {"sign_off": answer.model_dump()}


def _after(nxt: str):  # noqa: ANN202
    def route(state: UseCaseRunState) -> str:
        return END if state.get("stopped_at") else nxt

    return route


def build_use_case_run_graph(
    steps: list[str],
    *,
    sign_off: bool = False,
    checkpointer: BaseCheckpointSaver | None = None,
    store: BaseStore | None = None,
) -> CompiledStateGraph[UseCaseRunState, UseCaseRunContext, UseCaseRunInput, UseCaseRunOutput]:
    """Build the compiled graph for one use case's recipe.

    Args:
        steps: the recipe's steps in order (without the person's sign-off, which ``sign_off`` adds).
        sign_off: end with the ``sign_off`` node, which pauses for a person (needs a checkpointer to resume).
        checkpointer: where each superstep is saved (``oneroof_graphs.checkpoint``); None for a stateless run.
        store: optional long-term store, passed through to ``compile`` as Veylan's factories do.
    """
    if not steps:
        msg = "a use case's recipe has no steps"
        raise ValueError(msg)
    reserved = {NEVER_NODE, SIGN_OFF_NODE} & set(steps)
    if reserved or len(set(steps)) != len(steps):
        msg = f"step names must be unique and not {sorted({NEVER_NODE, SIGN_OFF_NODE})}: {steps}"
        raise ValueError(msg)
    graph = StateGraph(
        UseCaseRunState,
        input_schema=UseCaseRunInput,
        output_schema=UseCaseRunOutput,
        context_schema=UseCaseRunContext,
    )
    graph.add_node(NEVER_NODE, _never)
    for key in steps:
        graph.add_node(key, _step(key))
    graph.add_edge(START, NEVER_NODE)
    graph.add_conditional_edges(NEVER_NODE, _after(steps[0]), [END, steps[0]])
    for a, b in pairwise(steps):
        graph.add_conditional_edges(a, _after(b), [END, b])
    if sign_off:
        graph.add_node(SIGN_OFF_NODE, _sign_off)
        graph.add_conditional_edges(steps[-1], _after(SIGN_OFF_NODE), [END, SIGN_OFF_NODE])
        graph.add_edge(SIGN_OFF_NODE, END)
    else:
        graph.add_edge(steps[-1], END)
    return graph.compile(checkpointer=checkpointer, store=store, name=GRAPH_NAME)


def run_config(thread_id: str | None, **metadata: Any) -> RunnableConfig:  # noqa: ANN401
    """The run config every caller passes: the thread (when checkpointed) and ``metadata.source_component``."""
    cfg: RunnableConfig = {"metadata": {"source_component": SOURCE_COMPONENT, **metadata}}
    if thread_id:
        cfg["configurable"] = {"thread_id": thread_id}
    return cfg
