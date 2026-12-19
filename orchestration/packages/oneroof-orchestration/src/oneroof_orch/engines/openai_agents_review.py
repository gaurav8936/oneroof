"""ONR-149 · OpenAI Agents SDK engine for the live review loop's decisions (the real ``openai-agents`` package).

SDK pieces used as designed:
* an ``Agent`` ("One Roof review orchestrator") whose tools are the five decisions;
* ``Runner`` with ``tool_use_behavior="stop_on_first_tool"`` (the chosen tool's result is the step's answer);
* an ``output_guardrail`` that trips if a decision does not fit the event (e.g. "fix" without findings);
* ``SQLiteSession`` so every event, tool call and result of the session's thread is kept on disk.

The agent's ``Model`` is ``ReviewPolicyModel``, a custom SDK model provider that picks the tool by One Roof's review
rules instead of calling a metered API: no API key, no network, $0, and the same answer every time. Swift's visible
``roofd`` sessions (lead and reviewers) still do all the work; this engine only decides.
"""

from __future__ import annotations

import asyncio
import json
import uuid
from collections.abc import AsyncIterator
from pathlib import Path
from typing import Any, cast

from oneroof_graphs.review_decision.events import Engine, StepRequest, StepResult, thread_id_for
from openai.types.responses import ResponseFunctionToolCall
from openai.types.responses.response_prompt_param import ResponsePromptParam

from agents import (
    Agent,
    GuardrailFunctionOutput,
    ModelResponse,
    RunConfig,
    RunContextWrapper,
    Runner,
    SQLiteSession,
    Usage,
    function_tool,
    output_guardrail,
    set_tracing_disabled,
)
from agents.agent_output import AgentOutputSchemaBase
from agents.handoffs import Handoff
from agents.items import TResponseInputItem, TResponseStreamEvent
from agents.model_settings import ModelSettings
from agents.models.interface import Model, ModelTracing
from agents.tool import Tool

set_tracing_disabled(True)  # never send traces to OpenAI


def _answer(decision: str, phase: str, fix: bool, reason: str) -> str:
    return json.dumps(
        {"decision": decision, "next_phase": phase, "send_fix_to_lead": fix, "reason": reason}
    )


@function_tool
def start_round(reason: str) -> str:
    """Start a review round on the lead's new change."""
    return _answer("start_round", "reviewing", False, reason)


@function_tool
def wait_for_change(reason: str) -> str:
    """Do nothing now: no round should start for this change."""
    return _answer("wait", "unchanged", False, reason)


@function_tool
def pass_change(reason: str) -> str:
    """Every reviewer passed: the change passes."""
    return _answer("pass", "passed", False, reason)


@function_tool
def send_findings_to_lead(reason: str) -> str:
    """Findings with rounds left: send them to the lead to fix."""
    return _answer("fix", "fixing", True, reason)


@function_tool
def ask_owner(reason: str) -> str:
    """Out of rounds, or a reviewer failed: the owner decides."""
    return _answer("ask_owner", "needsDecision", False, reason)


TOOLS: list[Tool] = [start_round, wait_for_change, pass_change, send_findings_to_lead, ask_owner]


def _last_event(items: str | list[Any]) -> dict[str, Any]:
    if isinstance(items, str):
        return json.loads(items)
    for it in reversed(items):
        role = it.get("role") if isinstance(it, dict) else getattr(it, "role", None)
        if role == "user":
            content = it.get("content") if isinstance(it, dict) else getattr(it, "content", "")
            if isinstance(content, list):
                content = "".join(c.get("text", "") for c in content if isinstance(c, dict))
            return json.loads(str(content))
    raise ValueError("no event in the input")


def _choose_on_change(e: dict[str, Any]) -> tuple[str, str]:
    if e["phase"] == "reviewing":
        return "wait_for_change", "a round is already running"
    if not e["fingerprint"]:
        return "wait_for_change", "no change to review"
    if e["fingerprint"] == (e.get("last_reviewed_fingerprint") or ""):
        return "wait_for_change", "this change was already reviewed"
    if not e["next_round_starts_new_change"] and e["rounds_this_change"] >= e["round_limit"]:
        return "wait_for_change", f"round limit {e['round_limit']} reached for this change"
    return "start_round", "new change: start a review round"


def _choose_on_verdicts(e: dict[str, Any]) -> tuple[str, str]:
    merged = e["merged"]
    if merged == "PASS":
        return "pass_change", "every reviewer passed"
    if merged != "FINDINGS":
        return "ask_owner", "a reviewer errored or never answered: the owner decides"
    if e["rounds_this_change"] < e["round_limit"]:
        reason = (
            f"findings in round {e['rounds_this_change']} of {e['round_limit']}: back to the lead"
        )
        return "send_findings_to_lead", reason
    return "ask_owner", f"findings after the round limit ({e['round_limit']}): the owner decides"


def _choose(e: dict[str, Any]) -> tuple[str, str]:
    """One Roof's review policy as a tool choice: (tool name, reason)."""
    return _choose_on_change(e) if e["kind"] == "change" else _choose_on_verdicts(e)


class ReviewPolicyModel(Model):
    """A custom OpenAI Agents SDK model: answers with the policy's tool call. No API, no tokens."""

    async def get_response(  # noqa: PLR0913  # the SDK's Model interface
        self,
        system_instructions: str | None,  # noqa: ARG002  # SDK interface
        input: str | list[TResponseInputItem],  # noqa: A002  # SDK interface
        model_settings: ModelSettings,  # noqa: ARG002  # SDK interface
        tools: list[Tool],
        output_schema: AgentOutputSchemaBase | None,  # noqa: ARG002  # SDK interface
        handoffs: list[Handoff],  # noqa: ARG002  # SDK interface
        tracing: ModelTracing,  # noqa: ARG002  # SDK interface
        *,
        previous_response_id: str | None = None,  # noqa: ARG002  # SDK interface
        conversation_id: str | None = None,  # noqa: ARG002  # SDK interface
        prompt: ResponsePromptParam | None = None,  # noqa: ARG002  # SDK interface
        **_: object,
    ) -> ModelResponse:
        tool, reason = _choose(_last_event(input))
        assert tool in {t.name for t in tools}, (
            f"policy chose {tool}, which the agent does not offer"
        )
        call = ResponseFunctionToolCall(
            type="function_call",
            id=f"fc_{uuid.uuid4().hex}",
            call_id=f"call_{uuid.uuid4().hex}",
            name=tool,
            arguments=json.dumps({"reason": reason}),
            status="completed",
        )
        return ModelResponse(output=[call], usage=Usage(requests=1), response_id=None)

    def stream_response(  # noqa: PLR0913  # the SDK's Model interface
        self,
        system_instructions: str | None,
        input: str | list[TResponseInputItem],  # noqa: A002  # SDK interface
        model_settings: ModelSettings,
        tools: list[Tool],
        output_schema: AgentOutputSchemaBase | None,
        handoffs: list[Handoff],
        tracing: ModelTracing,
        *,
        previous_response_id: str | None = None,
        conversation_id: str | None = None,
        prompt: ResponsePromptParam | None = None,
    ) -> AsyncIterator[TResponseStreamEvent]:
        del system_instructions, input, model_settings, tools, output_schema, handoffs, tracing
        del previous_response_id, conversation_id, prompt
        raise NotImplementedError("the review policy model does not stream")


ALLOWED = {
    "change": {"start_round", "wait"},
    "verdicts": {"pass", "fix", "ask_owner"},
}


@output_guardrail
async def decision_fits_event(
    ctx: RunContextWrapper[dict[str, Any]],
    agent: Agent,  # noqa: ARG001  # SDK guardrail signature
    output: str,
) -> GuardrailFunctionOutput:
    e = ctx.context["event"]
    d = json.loads(output)
    bad = d["decision"] not in ALLOWED[e["kind"]]
    if e["kind"] == "verdicts":
        bad = (
            bad
            or (d["decision"] == "pass" and e["merged"] != "PASS")
            or (d["decision"] == "fix" and e["merged"] != "FINDINGS")
        )
    return GuardrailFunctionOutput(output_info=d, tripwire_triggered=bad)


def build_agent() -> Agent:
    return Agent(
        name="One Roof review orchestrator",
        instructions="Decide the next step of One Roof's review loop for the event in the last message. Call exactly one tool.",
        model=ReviewPolicyModel(),
        tools=TOOLS,
        tool_use_behavior="stop_on_first_tool",
        output_guardrails=[decision_fits_event],
    )


async def _count_calls(session: SQLiteSession) -> int:
    items = await session.get_items()
    return sum(
        1
        for it in items
        if (it.get("type") if isinstance(it, dict) else getattr(it, "type", None))
        == "function_call"
    )


def step(req: StepRequest, db_path: str) -> StepResult:
    Path(db_path).parent.mkdir(parents=True, exist_ok=True)
    thread = thread_id_for(Engine.OPENAI_AGENTS, req.session_id)
    session = SQLiteSession(thread, db_path)
    event = req.event.model_dump()
    result = Runner.run_sync(
        build_agent(),
        json.dumps(event),
        session=session,
        context={"event": event},
        run_config=RunConfig(tracing_disabled=True),
    )
    d = json.loads(result.final_output)
    n = asyncio.run(_count_calls(session))
    return StepResult(
        engine=Engine.OPENAI_AGENTS,
        thread_id=thread,
        event=req.event.kind,
        decision=d["decision"],
        next_phase=d["next_phase"],
        send_fix_to_lead=d["send_fix_to_lead"],
        reason=d["reason"],
        decisions_recorded=n,
    )


def history(session_id: str, db_path: str) -> list[dict[str, Any]]:
    session = SQLiteSession(thread_id_for(Engine.OPENAI_AGENTS, session_id), db_path)
    items = asyncio.run(session.get_items())
    out: list[dict[str, Any]] = []
    for item in items:
        it = cast("dict[str, Any]", item)
        if it.get("type") == "function_call_output":
            out.append(json.loads(it["output"]))
    return out
