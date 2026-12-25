"""SDK-neutral orchestration contract shared across OpenAI SDK and LangGraph backends.

Mirrors One Roof's Swift domain types (SessionOrchestration, CrewSetup, Objective,
AgentRecipe) so any flow executes identically regardless of the selected SDK backend.
"""

from __future__ import annotations

from enum import StrEnum
from typing import Any, Protocol, runtime_checkable

from pydantic import BaseModel, ConfigDict, Field


class SDKBackend(StrEnum):
    """Supported orchestration backends selectable via the One Roof SDK switcher."""

    OPENAI_SDK = "openai_sdk"
    LANGGRAPH = "langgraph"


class FlowKind(StrEnum):
    """Current One Roof orchestration flows supported behind the SDK switcher."""

    REVIEW_LOOP = "review_loop"
    OBJECTIVE_PLAN = "objective_plan"
    FACTORY_RECIPE = "factory_recipe"


class VerdictKind(StrEnum):
    PASS = "PASS"  # noqa: S105  # a verdict, not a password
    FINDINGS = "FINDINGS"
    ERROR = "ERROR"


class RunStatus(StrEnum):
    RUNNING = "running"
    WAITING_INBOX = "waiting_inbox"
    APPROVED = "approved"
    REJECTED = "rejected"
    COMPLETED = "completed"
    FAILED = "failed"
    NEEDS_DECISION = "needs_decision"


class RecipePattern(StrEnum):
    MAKER_CHECKER = "makerChecker"
    PIPELINE = "pipeline"
    FAN_OUT_MERGE = "fanOutMerge"
    TWO_ANSWERS_JUDGE = "twoAnswersJudge"
    LOOP_UNTIL_CHECK = "loopUntilCheck"


class ReviewerSpec(BaseModel):
    model_config = ConfigDict(frozen=True)

    role: str = "reviewer"
    agent: str
    model: str | None = None


class Verdict(BaseModel):
    model_config = ConfigDict(frozen=True)

    round_num: int
    reviewer_agent: str
    role: str
    diff_fingerprint: str
    kind: VerdictKind
    summary: str
    findings: list[str] = Field(default_factory=list)


class InboxGateRequest(BaseModel):
    model_config = ConfigDict(frozen=True)

    gate_id: str
    thread_id: str
    reason: str
    round_num: int
    diff_fingerprint: str
    verdicts: list[Verdict] = Field(default_factory=list)


class InboxDecision(BaseModel):
    model_config = ConfigDict(frozen=True)

    action: str  # "approve" | "reject" | "fix_again"
    expected_diff_fingerprint: str
    note: str = ""


class ReviewLoopSpec(BaseModel):
    model_config = ConfigDict(frozen=True)

    task: str
    lead_agent: str = "claude"
    reviewers: list[ReviewerSpec] = Field(
        default_factory=lambda: [ReviewerSpec(role="reviewer", agent="codex")]
    )
    max_rounds: int = Field(default=3, ge=1, le=5)
    require_owner_approval: bool = True


class PlanStepSpec(BaseModel):
    model_config = ConfigDict(frozen=True)

    id: str
    title: str
    agent: str
    prompt: str
    depends: list[str] = Field(default_factory=list)
    fallback_agent: str | None = None


class ObjectivePlanSpec(BaseModel):
    model_config = ConfigDict(frozen=True)

    title: str
    done_when: str
    steps: list[PlanStepSpec]


class FactoryRecipeSpec(BaseModel):
    model_config = ConfigDict(frozen=True)

    id: str
    name: str
    pattern: RecipePattern
    task: str
    roles: dict[str, str]  # role name -> agent name
    max_rounds: int = Field(default=3, ge=1, le=5)
    finish_check: str = "tests"


class OrchestrationConfig(BaseModel):
    model_config = ConfigDict(frozen=True)

    backend: SDKBackend = SDKBackend.LANGGRAPH
    thread_id: str = "run-1"
    checkpoint_db: str = ":memory:"
    workspace_path: str = "."


class TraceEvent(BaseModel):
    model_config = ConfigDict(frozen=True)

    step: int
    node: str
    backend: SDKBackend
    detail: str
    state_snapshot: dict[str, Any] = Field(default_factory=dict)


class RunResult(BaseModel):
    model_config = ConfigDict(frozen=True)

    thread_id: str
    backend: SDKBackend
    flow: FlowKind
    status: RunStatus
    rounds_completed: int = 0
    diff_fingerprint: str = ""
    verdicts: list[Verdict] = Field(default_factory=list)
    pending_gate: InboxGateRequest | None = None
    outputs: dict[str, Any] = Field(default_factory=dict)
    trace: list[TraceEvent] = Field(default_factory=list)


@runtime_checkable
class SessionExecutor(Protocol):
    """Pluggable execution seam: drives real roofd CLI sessions or deterministic test fakes."""

    def run_coder_turn(
        self,
        *,
        lead_agent: str,
        task: str,
        round_num: int,
        prior_findings: list[str],
    ) -> tuple[str, str]:
        """Execute a coder turn. Returns (diff_fingerprint, summary)."""
        ...

    def run_reviewer_turn(
        self,
        *,
        reviewer: ReviewerSpec,
        task: str,
        round_num: int,
        diff_fingerprint: str,
    ) -> Verdict:
        """Execute a read-only cross-family reviewer turn against an immutable diff."""
        ...

    def run_step(
        self,
        *,
        step_id: str,
        agent: str,
        prompt: str,
        context: dict[str, Any],
    ) -> tuple[bool, str]:
        """Execute a generic objective/factory step. Returns (ok, output)."""
        ...

    def current_diff_fingerprint(self) -> str:
        """Return the workspace's live diff fingerprint for stale-approval checks."""
        ...
