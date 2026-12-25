"""CLI bridge & side-by-side demo for One Roof's Multi-SDK Orchestration Switcher."""

from __future__ import annotations

import argparse
import json
import sys
import tempfile
from importlib.metadata import version
from pathlib import Path

from oneroof_graphs.contract import (
    FactoryRecipeSpec,
    InboxDecision,
    ObjectivePlanSpec,
    OrchestrationConfig,
    ReviewerSpec,
    ReviewLoopSpec,
    SDKBackend,
    VerdictKind,
)
from oneroof_graphs.review_decision import service as review_service
from oneroof_graphs.review_decision.events import PROTOCOL_VERSION, Engine, OwnerAnswer, StepRequest

from oneroof_orch import engines
from oneroof_orch.executors import RoofdSessionExecutor, ScriptedExecutor
from oneroof_orch.switcher import OrchestrationSwitcher, resolve_backend


def run_demo() -> dict[str, object]:
    """Run the concrete One Roof use case on BOTH OpenAI SDK and LangGraph backends.

    Use case: Claude leads a feature edit; Codex + Antigravity review in parallel.
    Round 1 finds a missing edge-case test -> loops back to Claude -> Round 2 passes ->
    suspends at the Inbox gate -> survives a simulated process restart on SQLite -> owner approves.
    """
    spec = ReviewLoopSpec(
        task="Add retry backoff to webhook dispatcher",
        lead_agent="claude",
        reviewers=[
            ReviewerSpec(role="reviewer", agent="codex"),
            ReviewerSpec(role="security", agent="agy"),
        ],
        max_rounds=3,
        require_owner_approval=True,
    )
    script = {
        (1, "codex"): (
            VerdictKind.FINDINGS,
            "Missing unit test for 429 Retry-After header",
            ["Add unit test covering 429 Retry-After jitter cap in webhook_tests"],
        ),
        (1, "agy"): (VerdictKind.PASS, "No secret leakage or SSRF risks", []),
        (2, "codex"): (VerdictKind.PASS, "429 Retry-After test added and green", []),
        (2, "agy"): (VerdictKind.PASS, "Security checks still green", []),
    }

    report: dict[str, object] = {}
    with tempfile.TemporaryDirectory() as tmp:
        db_path = str(Path(tmp) / "oneroof-checkpoints.sqlite")
        for backend in (SDKBackend.OPENAI_SDK, SDKBackend.LANGGRAPH):
            executor = ScriptedExecutor(
                coder_diffs=["sha-r1-a1b2", "sha-r2-c3d4"], reviewer_script=script
            )
            thread_id = f"demo-{backend.value}"
            switcher = OrchestrationSwitcher(
                OrchestrationConfig(backend=backend, thread_id=thread_id, checkpoint_db=db_path),
                executor,
            )
            paused = switcher.run_review_loop(spec)
            assert paused.pending_gate is not None

            # Simulate app restart: construct a brand-new switcher against the same SQLite checkpoint store.
            restarted_switcher = OrchestrationSwitcher(
                OrchestrationConfig(backend=backend, thread_id=thread_id, checkpoint_db=db_path),
                executor,
            )
            resumed = restarted_switcher.resume_review_loop(
                spec,
                InboxDecision(
                    action="approve",
                    expected_diff_fingerprint=paused.pending_gate.diff_fingerprint,
                    note="Shipped after clean Round 2",
                ),
            )
            report[backend.value] = {
                "paused_status": paused.status.value,
                "gate_id": paused.pending_gate.gate_id,
                "final_status": resumed.status.value,
                "rounds_completed": resumed.rounds_completed,
                "diff_fingerprint": resumed.diff_fingerprint,
                "trace_nodes": [t.node for t in resumed.trace],
                "checkpoint_history": restarted_switcher.inspect_history(),
            }
    return report


def runtime_version() -> dict[str, object]:
    return {
        "protocol": PROTOCOL_VERSION,
        "engines": ["openai_agents", "langgraph"],
        "versions": {
            name: version(name)
            for name in ("oneroof-orchestration", "oneroof-graphs", "langgraph", "openai-agents")
        },
    }


def _build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="oneroof-orch", description="One Roof Multi-SDK Orchestration CLI"
    )
    sub = parser.add_subparsers(dest="cmd", required=True)

    sub.add_parser(
        "demo", help="Run the concrete review-loop use case on both OpenAI SDK and LangGraph"
    )

    run_p = sub.add_parser("run", help="Run a JSON flow spec from stdin")
    run_p.add_argument("--backend", default=None, help="openai_sdk or langgraph")
    run_p.add_argument(
        "--flow", required=True, choices=["review_loop", "objective_plan", "factory_recipe"]
    )
    run_p.add_argument("--thread-id", required=True)
    run_p.add_argument("--checkpoint-db", default=":memory:")
    run_p.add_argument("--workspace", default=".")
    run_p.add_argument(
        "--dry-run", action="store_true", help="Use ScriptedExecutor instead of live roofd sessions"
    )

    res_p = sub.add_parser("resume", help="Resume a paused review_loop Inbox gate from JSON stdin")
    res_p.add_argument("--backend", default=None)
    res_p.add_argument("--thread-id", required=True)
    res_p.add_argument("--checkpoint-db", required=True)
    res_p.add_argument("--workspace", default=".")
    res_p.add_argument("--dry-run", action="store_true")

    sub.add_parser("version", help="Protocol version and the engines this runtime serves (JSON)")

    step_p = sub.add_parser(
        "review-step", help="ONR-149: one live review-loop decision; StepRequest JSON on stdin"
    )
    step_p.add_argument("--engine", required=True, choices=["openai_agents", "langgraph"])
    step_p.add_argument("--checkpoint-db", required=True)

    rh_p = sub.add_parser(
        "review-history", help="ONR-149: a session's recorded review decisions for one engine"
    )
    rh_p.add_argument("--engine", required=True, choices=["openai_agents", "langgraph"])
    rh_p.add_argument("--session-id", required=True)
    rh_p.add_argument("--checkpoint-db", required=True)

    rr_p = sub.add_parser(
        "review-resume",
        help="ONR-196: the owner's answer to a paused ask_owner decision; OwnerAnswer JSON on stdin",
    )
    rr_p.add_argument("--engine", required=True, choices=["langgraph"])
    rr_p.add_argument("--session-id", required=True)
    rr_p.add_argument("--checkpoint-db", required=True)

    rp_p = sub.add_parser(
        "review-pending",
        help="ONR-196: what a paused ask_owner decision is waiting on (JSON, or null)",
    )
    rp_p.add_argument("--engine", required=True, choices=["langgraph"])
    rp_p.add_argument("--session-id", required=True)
    rp_p.add_argument("--checkpoint-db", required=True)

    hist_p = sub.add_parser("history", help="Inspect LangGraph checkpoint history for a thread")
    hist_p.add_argument("--thread-id", required=True)
    hist_p.add_argument("--checkpoint-db", required=True)

    return parser


def _print_json(value: object) -> int:
    print(json.dumps(value))
    return 0


def _review_command(args: argparse.Namespace) -> int:
    """The live review-loop commands the app calls. A failure is one JSON line, never a traceback."""
    eng = Engine(args.engine)
    try:
        if args.cmd == "review-history":
            return _print_json(engines.history(eng, args.session_id, args.checkpoint_db))
        if args.cmd == "review-pending":
            return _print_json(
                review_service.pending_owner_question(args.session_id, args.checkpoint_db)
            )
        if args.cmd == "review-resume":
            answer = OwnerAnswer.model_validate_json(sys.stdin.read())
            print(
                engines.resume(eng, args.session_id, answer, args.checkpoint_db).model_dump_json()
            )
            return 0
        req = StepRequest.model_validate_json(sys.stdin.read())
        print(engines.step(eng, req, args.checkpoint_db).model_dump_json())
    except Exception as exc:  # noqa: BLE001  # the app shows any failure as one JSON line
        print(json.dumps({"error": f"{type(exc).__name__}: {exc}"[:500]}))
        return 3
    return 0


def _history_command(args: argparse.Namespace) -> int:
    sw = OrchestrationSwitcher(
        OrchestrationConfig(
            backend=SDKBackend.LANGGRAPH, thread_id=args.thread_id, checkpoint_db=args.checkpoint_db
        ),
        ScriptedExecutor(),
    )
    print(json.dumps(sw.inspect_history(), indent=2))
    return 0


def _flow_command(args: argparse.Namespace) -> int:
    """``run`` a flow spec, or ``resume`` a paused review loop, from JSON on stdin."""
    payload = json.loads(sys.stdin.read())
    executor = ScriptedExecutor() if args.dry_run else RoofdSessionExecutor(args.workspace)
    cfg = OrchestrationConfig(
        backend=resolve_backend(args.backend),
        thread_id=args.thread_id,
        checkpoint_db=args.checkpoint_db,
        workspace_path=args.workspace,
    )
    sw = OrchestrationSwitcher(cfg, executor)
    if args.cmd == "resume":
        res = sw.resume_review_loop(
            ReviewLoopSpec(**payload["spec"]), InboxDecision(**payload["decision"])
        )
    elif args.flow == "review_loop":
        res = sw.run_review_loop(ReviewLoopSpec(**payload))
    elif args.flow == "objective_plan":
        res = sw.run_objective_plan(ObjectivePlanSpec(**payload))
    else:
        res = sw.run_factory_recipe(FactoryRecipeSpec(**payload))
    print(res.model_dump_json(indent=2))
    return 0


REVIEW_COMMANDS = ("review-step", "review-history", "review-resume", "review-pending")


def main(argv: list[str] | None = None) -> int:
    args = _build_parser().parse_args(argv)
    if args.cmd == "demo":
        print(json.dumps(run_demo(), indent=2))
        return 0
    if args.cmd == "version":
        return _print_json(runtime_version())
    if args.cmd in REVIEW_COMMANDS:
        return _review_command(args)
    if args.cmd == "history":
        return _history_command(args)
    return _flow_command(args)


if __name__ == "__main__":
    raise SystemExit(main())
