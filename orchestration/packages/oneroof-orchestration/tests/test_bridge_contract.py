"""Phase 1 CLI stdio contract tests between Swift OrchestrationBridge and oneroof-orch."""

from __future__ import annotations

import json
import os
import subprocess
import sys
from pathlib import Path

import pytest


def _run_cli(
    args: list[str], stdin_obj: dict | None = None, env_override: dict[str, str] | None = None
) -> tuple[int, str, str]:
    env = dict(os.environ)
    if env_override:
        env.update(env_override)
    proc = subprocess.run(  # noqa: S603  # our own CLI, argv list
        [sys.executable, "-m", "oneroof_orch.cli", *args],
        input=json.dumps(stdin_obj) if stdin_obj is not None else None,
        capture_output=True,
        text=True,
        env=env,
        check=False,
    )
    return proc.returncode, proc.stdout, proc.stderr


@pytest.mark.parametrize("backend", ["openai_sdk", "langgraph"])
def test_cli_review_loop_run_resume_and_explicit_backend_overrides_env(
    tmp_path: Path, backend: str
) -> None:
    db = str(tmp_path / f"{backend}.sqlite")
    tid = f"oneroof:v1:review_loop:cli:{backend}"
    spec = {
        "task": "Verify stdio JSON contract — Unicode ✓",
        "lead_agent": "claude",
        "reviewers": [{"role": "reviewer", "agent": "codex"}],
        "max_rounds": 3,
        "require_owner_approval": True,
    }
    conflicting = "langgraph" if backend == "openai_sdk" else "openai_sdk"
    rc, out, err = _run_cli(
        [
            "run",
            "--backend",
            backend,
            "--flow",
            "review_loop",
            "--thread-id",
            tid,
            "--checkpoint-db",
            db,
            "--workspace",
            str(tmp_path),
            "--dry-run",
        ],
        stdin_obj=spec,
        env_override={"ONEROOF_ORCHESTRATION_SDK": conflicting},
    )
    assert rc == 0, err
    paused = json.loads(out)
    assert paused["thread_id"] == tid
    assert paused["backend"] == backend
    assert paused["flow"] == "review_loop"
    assert paused["status"] == "waiting_inbox"
    gate = paused["pending_gate"]
    assert gate is not None

    rc2, out2, err2 = _run_cli(
        [
            "resume",
            "--backend",
            backend,
            "--thread-id",
            tid,
            "--checkpoint-db",
            db,
            "--workspace",
            str(tmp_path),
            "--dry-run",
        ],
        stdin_obj={
            "spec": spec,
            "decision": {
                "action": "approve",
                "expected_diff_fingerprint": gate["diff_fingerprint"],
                "note": "Approved over stdio",
            },
        },
        env_override={"ONEROOF_ORCHESTRATION_SDK": conflicting},
    )
    assert rc2 == 0, err2
    resumed = json.loads(out2)
    assert resumed["status"] == "approved"
    assert resumed["pending_gate"] is None

    if backend == "langgraph":
        rc3, out3, err3 = _run_cli(["history", "--thread-id", tid, "--checkpoint-db", db])
        assert rc3 == 0, err3
        hist = json.loads(out3)
        assert isinstance(hist, list)
        assert len(hist) >= 5
        assert hist[-1]["status"] == "approved"


@pytest.mark.parametrize("backend", ["openai_sdk", "langgraph"])
def test_cli_objective_plan_and_factory_recipe(tmp_path: Path, backend: str) -> None:
    db = str(tmp_path / f"flows-{backend}.sqlite")
    plan = {
        "title": "Plan test",
        "done_when": "green",
        "steps": [
            {"id": "a", "title": "A", "agent": "claude", "prompt": "do A", "depends": []},
            {"id": "b", "title": "B", "agent": "codex", "prompt": "do B", "depends": ["a"]},
        ],
    }
    rc, out, err = _run_cli(
        [
            "run",
            "--backend",
            backend,
            "--flow",
            "objective_plan",
            "--thread-id",
            f"obj-{backend}",
            "--checkpoint-db",
            db,
            "--dry-run",
        ],
        stdin_obj=plan,
    )
    assert rc == 0, err
    assert json.loads(out)["status"] == "completed"

    recipe = {
        "id": "r1",
        "name": "Maker checker",
        "pattern": "makerChecker",
        "task": "Fix bug",
        "roles": {"maker": "claude", "checker": "codex"},
        "max_rounds": 2,
    }
    rc2, out2, err2 = _run_cli(
        [
            "run",
            "--backend",
            backend,
            "--flow",
            "factory_recipe",
            "--thread-id",
            f"fac-{backend}",
            "--checkpoint-db",
            db,
            "--dry-run",
        ],
        stdin_obj=recipe,
    )
    assert rc2 == 0, err2
    assert json.loads(out2)["status"] == "completed"
