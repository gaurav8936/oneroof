"""Session executors: real roofd CLI adapter (visible One Roof sessions) + scripted test fake."""

from __future__ import annotations

import hashlib
import shutil
import subprocess
from collections.abc import Callable
from dataclasses import dataclass, field
from typing import Any

from oneroof_graphs.contract import ReviewerSpec, Verdict, VerdictKind


@dataclass
class ScriptedExecutor:
    """Deterministic in-memory executor for unit tests, parity checks, and blog traces.

    Never makes paid API calls; replays scripted coder diffs, reviewer verdicts, and step outputs.
    """

    coder_diffs: list[str] = field(default_factory=lambda: ["sha-r1", "sha-r2", "sha-r3"])
    reviewer_script: dict[tuple[int, str], tuple[VerdictKind, str, list[str]]] = field(
        default_factory=dict
    )
    step_script: dict[str, tuple[bool, str]] = field(default_factory=dict)
    step_hook: Callable[[str, str, dict[str, Any]], tuple[bool, str]] | None = None
    live_diff_override: str | None = None
    calls: list[dict[str, Any]] = field(default_factory=list)
    _latest_diff: str = ""

    def run_coder_turn(
        self,
        *,
        lead_agent: str,
        task: str,  # noqa: ARG002  # SessionExecutor/backend protocol signature
        round_num: int,
        prior_findings: list[str],
    ) -> tuple[str, str]:
        idx = min(max(round_num - 1, 0), len(self.coder_diffs) - 1)
        diff_fp = self.coder_diffs[idx]
        self._latest_diff = diff_fp
        summary = (
            f"{lead_agent} implemented round {round_num} ({diff_fp})"
            if not prior_findings
            else f"{lead_agent} fixed {len(prior_findings)} finding(s) in round {round_num} ({diff_fp})"
        )
        self.calls.append(
            {
                "kind": "coder",
                "agent": lead_agent,
                "round": round_num,
                "diff": diff_fp,
                "prior_findings": list(prior_findings),
            }
        )
        return diff_fp, summary

    def run_reviewer_turn(
        self,
        *,
        reviewer: ReviewerSpec,
        task: str,  # noqa: ARG002  # SessionExecutor/backend protocol signature
        round_num: int,
        diff_fingerprint: str,
    ) -> Verdict:
        self.calls.append(
            {
                "kind": "reviewer",
                "agent": reviewer.agent,
                "role": reviewer.role,
                "round": round_num,
                "diff": diff_fingerprint,
            }
        )
        if (round_num, reviewer.agent) in self.reviewer_script:
            vkind, summary, findings = self.reviewer_script[(round_num, reviewer.agent)]
        else:
            vkind, summary, findings = (
                VerdictKind.PASS,
                f"{reviewer.agent} verified {diff_fingerprint}",
                [],
            )
        return Verdict(
            round_num=round_num,
            reviewer_agent=reviewer.agent,
            role=reviewer.role,
            diff_fingerprint=diff_fingerprint,
            kind=vkind,
            summary=summary,
            findings=findings,
        )

    def run_step(
        self,
        *,
        step_id: str,
        agent: str,
        prompt: str,  # noqa: ARG002  # SessionExecutor/backend protocol signature
        context: dict[str, Any],
    ) -> tuple[bool, str]:
        self.calls.append({"kind": "step", "step_id": step_id, "agent": agent})
        if self.step_hook is not None:
            return self.step_hook(step_id, agent, context)
        if step_id in self.step_script:
            return self.step_script[step_id]
        return True, f"{agent} completed {step_id}"

    def current_diff_fingerprint(self) -> str:
        return self.live_diff_override if self.live_diff_override is not None else self._latest_diff


def _run(argv: list[str], *, check: bool = False) -> subprocess.CompletedProcess[str]:
    """Run a command by its absolute path, as an argv list (never through a shell)."""
    exe = shutil.which(argv[0]) or argv[0]
    return subprocess.run([exe, *argv[1:]], capture_output=True, text=True, check=check)  # noqa: S603


class RoofdSessionExecutor:
    """Executes orchestration nodes as real, visible One Roof child sessions via `roof session`.

    Preserves flat subscription seats ($0 marginal API cost) and full visibility in the app.
    """

    def __init__(self, workspace_path: str, timeout_sec: int = 300) -> None:
        self.workspace_path = workspace_path
        self.timeout_sec = timeout_sec

    def _git_diff_fingerprint(self) -> str:
        proc = _run(["git", "-C", self.workspace_path, "status", "--porcelain=v1"])
        head = _run(["git", "-C", self.workspace_path, "rev-parse", "HEAD"])
        payload = f"{head.stdout.strip()}\n{proc.stdout}"
        return hashlib.sha256(payload.encode()).hexdigest()[:12]

    def _run_roof_session(self, label: str, argv: list[str]) -> str:
        start = _run(
            ["roof", "session", "run", "--label", label, "--cwd", self.workspace_path, "--", *argv],
            check=True,
        )
        sid = start.stdout.strip().splitlines()[-1]
        try:
            _run(["roof", "session", "wait", sid, "--for-exit", "--timeout", str(self.timeout_sec)])
            cap = _run(["roof", "session", "capture", sid, "--lines", "120"])
            return cap.stdout
        finally:
            _run(["roof", "session", "kill", sid])

    def run_coder_turn(
        self,
        *,
        lead_agent: str,
        task: str,
        round_num: int,
        prior_findings: list[str],
    ) -> tuple[str, str]:
        prompt = task
        if prior_findings:
            prompt += "\n\nAddress these review findings:\n" + "\n".join(
                f"- {f}" for f in prior_findings
            )
        out = self._run_roof_session(f"lead-r{round_num}", [lead_agent, "-p", prompt])
        return self._git_diff_fingerprint(), out[
            -400:
        ].strip() or f"{lead_agent} finished round {round_num}"

    def run_reviewer_turn(
        self,
        *,
        reviewer: ReviewerSpec,
        task: str,
        round_num: int,
        diff_fingerprint: str,
    ) -> Verdict:
        prompt = (
            f"Read-only review of diff {diff_fingerprint} for task: {task}\n"
            "End with VERDICT: PASS or VERDICT: FINDINGS and SUMMARY: <one line>."
        )
        out = self._run_roof_session(
            f"rev-{reviewer.agent}-r{round_num}", [reviewer.agent, "-p", prompt]
        )
        kind = VerdictKind.PASS if "VERDICT: PASS" in out else VerdictKind.FINDINGS
        summary = f"{reviewer.agent} round {round_num}: {kind.value}"
        findings = (
            []
            if kind == VerdictKind.PASS
            else [line.strip() for line in out.splitlines()[-10:] if line.strip()]
        )
        return Verdict(
            round_num=round_num,
            reviewer_agent=reviewer.agent,
            role=reviewer.role,
            diff_fingerprint=diff_fingerprint,
            kind=kind,
            summary=summary,
            findings=findings,
        )

    def run_step(
        self,
        *,
        step_id: str,
        agent: str,
        prompt: str,
        context: dict[str, Any],  # noqa: ARG002  # SessionExecutor/backend protocol signature
    ) -> tuple[bool, str]:
        out = self._run_roof_session(f"step-{step_id}", [agent, "-p", prompt])
        return True, out[-400:].strip()

    def current_diff_fingerprint(self) -> str:
        return self._git_diff_fingerprint()
