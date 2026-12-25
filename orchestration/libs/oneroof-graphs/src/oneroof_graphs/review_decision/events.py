"""The live review loop's events and decisions, shared by One Roof's three orchestration engines (ONR-149).

One Roof's Swift app does the work on screen for every engine: it notices a change, launches the visible reviewer
sessions, reads their verdicts and types findings into the lead. Only the *decisions* move to the engine picked for
the session:

* ``change``   — a new change was seen: start a review round, or wait?
* ``verdicts`` — every reviewer answered: pass, send the findings back to the lead (fix), or ask the owner?

``native`` is the Swift engine itself; ``decide_native`` below is its rules written in Python, used only as the test
oracle (the app never calls Python for native). ``openai_agents`` and ``langgraph`` are the opt-in engines; each keeps
its own durable record of every decision for the session's thread (SQLite).
"""

from __future__ import annotations

from enum import StrEnum
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field

PROTOCOL_VERSION = 1


class Engine(StrEnum):
    NATIVE = "native"
    OPENAI_AGENTS = "openai_agents"
    LANGGRAPH = "langgraph"


class ReviewerAnswer(BaseModel):
    model_config = ConfigDict(frozen=True)

    agent: str
    verdict: Literal["PASS", "FINDINGS", "ERROR", "PENDING"]
    summary: str = ""


class ChangeEvent(BaseModel):
    """A change the lead made (Swift saw a new fingerprint)."""

    model_config = ConfigDict(frozen=True)

    kind: Literal["change"] = "change"
    phase: str  # Swift ReviewLoopPhase raw value
    fingerprint: str
    last_reviewed_fingerprint: str | None = None
    rounds_this_change: int = Field(ge=0)
    round_limit: int = Field(ge=1, le=5)
    next_round_starts_new_change: bool


class VerdictsEvent(BaseModel):
    """Every reviewer of the round answered (Swift merged their verdicts)."""

    model_config = ConfigDict(frozen=True)

    kind: Literal["verdicts"] = "verdicts"
    round: int = Field(ge=1)
    rounds_this_change: int = Field(
        ge=0
    )  # before this round's result is recorded (as Swift's roundNum)
    round_limit: int = Field(ge=1, le=5)
    merged: Literal["PASS", "FINDINGS", "ERROR", "PENDING"]
    fingerprint: str = ""
    reviewers: list[ReviewerAnswer] = Field(default_factory=list)


class StepRequest(BaseModel):
    model_config = ConfigDict(frozen=True)

    session_id: str
    event: ChangeEvent | VerdictsEvent = Field(discriminator="kind")


Decision = Literal["start_round", "wait", "pass", "fix", "ask_owner"]
NextPhase = Literal["reviewing", "unchanged", "passed", "fixing", "needsDecision"]


class StepResult(BaseModel):
    model_config = ConfigDict(frozen=True)

    protocol: int = PROTOCOL_VERSION
    engine: Engine
    thread_id: str
    event: Literal["change", "verdicts"]
    decision: Decision
    next_phase: NextPhase
    send_fix_to_lead: bool = False
    reason: str
    decisions_recorded: int = 0  # how many decisions this thread holds in the engine's own store


class OwnerAnswer(BaseModel):
    """The owner's answer to a paused ``ask_owner`` decision (resumes the graph's owner gate)."""

    model_config = ConfigDict(frozen=True)

    action: Literal["approve", "another_round", "stop"]
    note: str = ""


OWNER_OUTCOMES: dict[str, tuple[NextPhase, bool]] = {
    "approve": ("passed", False),
    "another_round": ("fixing", True),
    "stop": ("needsDecision", False),
}


class OwnerResult(BaseModel):
    model_config = ConfigDict(frozen=True)

    protocol: int = PROTOCOL_VERSION
    engine: Engine
    thread_id: str
    action: Literal["approve", "another_round", "stop"]
    next_phase: NextPhase
    send_fix_to_lead: bool = False
    reason: str
    decisions_recorded: int = 0


Rule = tuple[Decision, NextPhase, bool, str]


def _decide_change(event: ChangeEvent) -> Rule:
    if event.phase == "reviewing":
        return "wait", "unchanged", False, "a round is already running"
    if not event.fingerprint:
        return "wait", "unchanged", False, "no change to review"
    if event.fingerprint == (event.last_reviewed_fingerprint or ""):
        return "wait", "unchanged", False, "this change was already reviewed"
    if not (event.next_round_starts_new_change or event.rounds_this_change < event.round_limit):
        return (
            "wait",
            "unchanged",
            False,
            f"round limit {event.round_limit} reached for this change",
        )
    return "start_round", "reviewing", False, "new change: start a review round"


def _decide_verdicts(event: VerdictsEvent) -> Rule:
    if event.merged == "PASS":
        return "pass", "passed", False, "every reviewer passed"
    if event.merged != "FINDINGS":
        return (
            "ask_owner",
            "needsDecision",
            False,
            "a reviewer errored or never answered: the owner decides",
        )
    if event.rounds_this_change < event.round_limit:
        reason = (
            f"findings in round {event.rounds_this_change} of {event.round_limit}: back to the lead"
        )
        return "fix", "fixing", True, reason
    reason = f"findings after the round limit ({event.round_limit}): the owner decides"
    return "ask_owner", "needsDecision", False, reason


def decide_native(event: ChangeEvent | VerdictsEvent) -> Rule:
    """The native Swift rules (SessionOrchestration.canStartReviewRound / phaseAfter), as the parity oracle."""
    if isinstance(event, ChangeEvent):
        return _decide_change(event)
    return _decide_verdicts(event)


def thread_id_for(engine: Engine, session_id: str) -> str:
    return f"oneroof:v1:review_loop:{session_id}:{engine.value}"
