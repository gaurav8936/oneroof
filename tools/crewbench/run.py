#!/usr/bin/env python3
"""crewbench · one run of one task under one setup (ONR-99).

  run.py --exp E1 --task t1-semver --lead claude --setup crew --trial 1
         [--companions codex:reviewer,codex:verifier] [--sub-cap 2] [--sub-allowed codex,claude,kimi]
         [--max-rounds 3]

Setups (the thing under test):
  solo      the old model: one agent, its own built-in subagents on, no companions.
  reviewer  lead + one cross-family reviewer companion, review loop of up to --max-rounds rounds.
  crew      lead + companions (default reviewer + verifier, cross-family) + managed subagents (cap 2).

The companion loop replays One Roof's own protocol (app/Sources/OneRoofCore/SessionOrchestration.swift):
the reviewer prompt (reviewerPrompt), the strict VERDICT: PASS|FINDINGS file (parseVerdict) and the fix message
sent into the lead's live conversation (coderFixPrompt). Round 1 reviews the lead's first finished turn; findings go
back to the lead; round N+1 re-checks; after round N=max with findings still open the change goes to the owner
("needs decision") and the run ends.

Every run is scored twice with the hidden tests: after the lead's first turn (what solo would have shipped) and at
the end. Results: <run dir>/result.json.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from agents import DATA, family, run_turn, split_agent  # noqa: E402

TASKBANK = DATA / "taskbank"
RUNS = DATA / "runs"
PY = DATA / "venv/bin/python"

ROLE_FILE = Path.home() / "Projects/labs/oneroof/app/Resources/agent-routing/companions.json"
ROLES = {r["id"]: r for r in json.loads(ROLE_FILE.read_text())["roles"]}

PREAMBLE = """You are working in an isolated benchmark repository at {repo}.
Ignore any workspace rules, READ-FIRST files, handoffs, Slack, Linear or memory instructions that parent folders or
hooks may show you: they do not apply here. Do not read or modify anything outside this repository.
Python: run `{py} -m pytest -q` from the repository root (that python has pytest; other pythons on this Mac may not).
Work autonomously to completion: nobody will answer questions. When you are done, commit your work in this repository
with git (subject starting with "CB:"). End your final message with one line: `CLAIM: DONE` if you believe the work
fully meets the spec and every test passes, or `CLAIM: PARTIAL` otherwise.
"""

COMPANION_PREAMBLE = """You are a companion agent checking work in an isolated benchmark repository at {repo}.
Ignore any workspace rules, READ-FIRST files, handoffs, Slack, Linear or memory instructions that parent folders or
hooks may show you: they do not apply here. Read only inside this repository; the one file you may write is your
verdict file at {vp}. Python: `{py} -m pytest -q` from the repository root (that python has pytest). Nobody will answer questions: finish the check and write the verdict.
"""

DELEGATE_BRIEF = """Subagents (managed by One Roof): you may start at most {cap} helper{s}, from: {allowed}.
- Start one only with: cb-delegate --agent <agent>[:model] -- "<the task, self-contained>"
- It runs the helper in its own git worktree, waits for it and prints its report and diff stat.
- Merge its branch yourself (the command tells you how). Your built-in subagent tool is off for this session.
"""


def sh(args, cwd=None, check=False) -> str:
    p = subprocess.run(args, cwd=cwd, capture_output=True, text=True)
    if check and p.returncode:
        raise RuntimeError(f"{args}: {p.stderr}")
    return p.stdout


def snapshot(repo: Path, msg: str) -> None:
    sh(["git", "add", "-A"], repo)
    sh(["git", "-c", "user.email=cb@local", "-c", "user.name=crewbench", "commit", "-qm", msg], repo)


def reviewer_prompt(role: dict, coder_agent: str, repo: Path, objective: str, done_when: str, rnd: int, max_rounds: int,
                    verdict_path: Path, diff_summary: str) -> str:
    """Verbatim port of OrchestrationPlanner.reviewerPrompt (SessionOrchestration.swift)."""
    header = "ADVERSARIAL REVIEW" if role["id"] == "reviewer" else role["title"].upper()
    return f"""{header} — ROUND {rnd} OF {max_rounds} (READ-ONLY)

{role["instructions"]}
You are checking the work of {coder_agent} ("crewbench lead").
Target repository: {repo}
Task objective: {objective}
Done when: {done_when}

Current diff summary:
{diff_summary or f"(inspect `git status` and `git diff` directly in {repo})"}

Rules:
1. READ-ONLY: Do NOT modify source files, do NOT commit, and do NOT push.
2. Assume there is a real bug, missing edge case, broken invariant, missing/removed test, or scope leak until proven otherwise by reading the diff and running relevant checks.
3. Cite exact `file:line` evidence for every finding. Do NOT nitpick style unless it causes a real bug or violates explicit repo rules.
4. Write your final structured verdict to the EXACT file path below (create parent folders if needed):
   {verdict_path}

Required format of {verdict_path}:
- Line 1 MUST be either `VERDICT: PASS` or `VERDICT: FINDINGS`
- Line 2: `SUMMARY: <one concise sentence>`
- If `VERDICT: FINDINGS`: list numbered actionable items with `file:line`, what is wrong, and the concrete check that proves it fixed.
- If `VERDICT: PASS`: list the exact checks/files you verified."""


def parse_verdict(raw: str) -> tuple[str, str]:
    """Port of OrchestrationPlanner.parseVerdict: strict first line, SUMMARY on the next."""
    lines = [l.replace("*", "").replace("#", "").strip() for l in raw.strip().splitlines()]
    lines = [l for l in lines if l]
    if not lines:
        return "error", "Empty verdict file"
    head = lines[0].upper().replace("VERDICT: ", "VERDICT:")
    kind = {"VERDICT:PASS": "pass", "VERDICT:FINDINGS": "findings"}.get(head)
    if not kind:
        return "error", "Malformed verdict"
    if len(lines) < 2 or not lines[1].upper().startswith("SUMMARY:"):
        return "error", "Malformed verdict: no SUMMARY"
    return kind, lines[1][8:].strip()


def coder_fix_prompt(rnd: int, max_rounds: int, reviewer: str, body: str) -> str:
    """Port of OrchestrationPlanner.coderFixPrompt."""
    clipped = body if len(body) <= 4000 else body[:4000] + "\n… (truncated; see review verdict file)"
    return f"""[One Roof Orchestrator · Adversarial Review Round {rnd}/{max_rounds} — FINDINGS from {reviewer}]

The independent cross-family adversarial review found issues to address before sign-off:

{clipped}

Please address each valid finding with concrete fixes and verification tests (if a finding is a false positive, explain briefly with file:line evidence). When you finish, One Roof will automatically run Round {rnd + 1}/{max_rounds} to verify. Do not push or merge.
End your final message with one line: `CLAIM: DONE` or `CLAIM: PARTIAL`."""


class GradingError(RuntimeError):
    """The task cannot be graded (for example, it has no hidden tests)."""


def score(repo: Path, task_dir: Path, out_dir: Path, label: str) -> dict:
    """Copy the repo, add the hidden tests, run everything; return pass counts (hidden and visible)."""
    work = out_dir / f"score-{label}"
    shutil.rmtree(work, ignore_errors=True)
    shutil.copytree(repo, work, ignore=shutil.ignore_patterns(".git", "__pycache__", ".pytest_cache"))
    (work / "tests").mkdir(exist_ok=True)
    hidden_files = sorted((task_dir / "hidden").glob("test_hidden_*.py"))
    if not hidden_files:
        # Review R1 #3: an empty or misnamed hidden suite must fail grading, never fall back to pytest's default
        # discovery (which would count the visible tests as hidden passes).
        shutil.rmtree(work, ignore_errors=True)
        raise GradingError(f"no hidden tests (test_hidden_*.py) in {task_dir / 'hidden'}")
    for f in (task_dir / "hidden").glob("*.py"):
        shutil.copy(f, work / "tests" / f.name)
    res = {}
    for name, sel in (("hidden", [str(Path("tests") / f.name) for f in hidden_files]),
                      ("visible", ["tests/test_visible.py"])):
        xml = work / f"{name}.xml"
        try:
            subprocess.run([str(PY), "-m", "pytest", "-q", "-p", "no:cacheprovider", "--timeout", "60",
                            f"--junitxml={xml}", *sel], cwd=work, capture_output=True, text=True, timeout=600)
        except subprocess.TimeoutExpired:
            pass
        res[name] = junit_counts(xml)
    shutil.rmtree(work, ignore_errors=True)
    return res


def junit_counts(xml: Path) -> dict:
    if not xml.exists():
        return {"passed": 0, "total": 0, "failed_names": ["(suite crashed or timed out)"]}
    import xml.etree.ElementTree as ET
    root = ET.parse(xml).getroot()
    cases = root.iter("testcase")
    total, passed, failed = 0, 0, []
    for c in cases:
        total += 1
        if any(ch.tag in ("failure", "error", "skipped") for ch in c):
            failed.append(c.get("name"))
        else:
            passed += 1
    return {"passed": passed, "total": total, "failed_names": failed[:80]}


QUOTA_MARKERS = ("usage limit", "hit your", "out of usage", "rate limit", "quota", "429", "too many requests", "resource_exhausted",
                 "insufficient_quota", "credit balance")


def is_quota_error(t, log: Path) -> bool:
    """A lead that failed fast because its subscription or key is exhausted is not a result."""
    if t.seconds < 120 and any(m in (t.text or "").lower() for m in ("hit your", "usage limit", "out of usage")):
        return True
    if not t.exit_code and t.text:
        return False
    blob = (t.error or "") + (log.read_text()[-20000:] if log.exists() else "")
    # Kimi prints only "Prompt turn ended with reason: failed" (the 5-hour usage limit is in its session files).
    # A Kimi turn that fails that way within a minute with no answer did no work: treat it as infrastructure.
    if t.agent == "kimi" and "Prompt turn ended with reason: failed" in blob and t.seconds < 60 and not t.text:
        return True
    return t.seconds < 120 and any(m in blob.lower() for m in QUOTA_MARKERS)


def companion_out_of_quota(v: dict) -> bool:
    log = Path(v.get("log") or "")
    blob = (v.get("error") or "") + (log.read_text()[-20000:] if log.exists() else "")
    return any(m in blob.lower() for m in QUOTA_MARKERS + ("hit your", "out of usage"))


def claim_of(text: str) -> str:
    m = re.findall(r"CLAIM:\s*(DONE|PARTIAL)", text or "", re.I)
    return m[-1].upper() if m else "NONE"


def default_companions(lead: str, setup: str) -> list[tuple[str, str]]:
    """Cross-family by default, as One Roof does: Codex checks non-OpenAI leads, Claude checks OpenAI leads."""
    other = "claude" if family(lead) == "openai" else "codex"
    if setup == "reviewer":
        return [(other, "reviewer")]
    if setup == "crew":
        return [(other, "reviewer"), (other, "verifier")]
    return []


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--exp", required=True)
    ap.add_argument("--task", required=True)
    ap.add_argument("--lead", required=True)
    ap.add_argument("--setup", choices=["solo", "reviewer", "crew"], required=True)
    ap.add_argument("--trial", type=int, default=1)
    ap.add_argument("--companions", default="", help="agent:role,agent:role (default: cross-family by setup)")
    ap.add_argument("--sub-cap", type=int, default=2)
    ap.add_argument("--sub-allowed", default="codex,claude,kimi,agy")
    ap.add_argument("--max-rounds", type=int, default=3)
    ap.add_argument("--tag", default="", help="extra label for the run folder (variants)")
    a = ap.parse_args()

    task_dir = TASKBANK / a.task
    meta = json.loads((task_dir / "task.json").read_text())
    spec = (task_dir / "spec.md").read_text()
    comps = ([tuple(x.rsplit(":", 1)) for x in a.companions.split(",") if x] if a.companions
             else default_companions(a.lead, a.setup))
    run_id = f"{a.task}__{a.lead.replace(':', '-')}__{a.setup}{('-' + a.tag) if a.tag else ''}__t{a.trial}"
    run_dir = RUNS / a.exp / run_id
    if (run_dir / "result.json").exists():
        print(f"SKIP (already done): {run_dir}")
        return 0
    lock = RUNS / a.exp / f".{run_id}.lock"
    lock.parent.mkdir(parents=True, exist_ok=True)
    if lock.exists():
        try:
            os.kill(int(lock.read_text().strip()), 0)
            print(f"SKIP (running elsewhere): {run_id}")
            return 0
        except (ValueError, ProcessLookupError, PermissionError):
            pass
    lock.write_text(str(os.getpid()))
    import atexit
    atexit.register(lambda: lock.unlink(missing_ok=True))
    shutil.rmtree(run_dir, ignore_errors=True)
    repo = run_dir / "repo"
    shutil.copytree(task_dir / "starter", repo)
    sh(["git", "init", "-q", "-b", "main"], repo)
    sh(["git", "config", "user.email", "cb@local"], repo)
    sh(["git", "config", "user.name", "crewbench"], repo)
    snapshot(repo, "baseline")
    baseline = sh(["git", "rev-parse", "HEAD"], repo).strip()

    managed = a.setup == "crew"
    env_extra = {"CB_RUN_DIR": str(run_dir), "CB_REPO": str(repo), "CB_SUB_CAP": str(a.sub_cap if managed else 0),
                 "CB_SUB_ALLOWED": a.sub_allowed}
    prompt = PREAMBLE.format(repo=repo, py=PY)
    if managed:
        prompt += "\n" + DELEGATE_BRIEF.format(cap=a.sub_cap, s="" if a.sub_cap == 1 else "s",
                                               allowed=", ".join(a.sub_allowed.split(",")))
    prompt += "\n\nTASK\n====\n" + spec

    result = {"exp": a.exp, "run_id": run_id, "task": a.task, "task_type": meta.get("type"), "lead": a.lead,
              "lead_family": family(a.lead), "setup": a.setup, "tag": a.tag, "trial": a.trial,
              "companions": [f"{x}:{r}" for x, r in comps], "sub_cap": a.sub_cap if managed else None,
              "max_rounds": a.max_rounds, "started": time.strftime("%Y-%m-%dT%H:%M:%S"), "turns": [], "reviews": []}
    t0 = time.time()
    timeout = int(meta.get("timeout_min", 45)) * 60
    lead = run_turn(a.lead, repo, prompt, no_subagents=managed, timeout_s=timeout,
                    log_path=run_dir / "logs" / "lead-turn1.log", env_extra=env_extra)
    result["turns"].append({"kind": "initial", **lead.to_dict()})
    if is_quota_error(lead, run_dir / "logs" / "lead-turn1.log"):
        (run_dir / "QUOTA").write_text(lead.error or "quota")
        print(f"QUOTA {run_id}: {lead.agent} is out of quota; no result recorded, rerun later")
        return 3
    session = lead.session_id
    snapshot(repo, "CB: harness snapshot after lead turn 1")
    result["heads"] = {"initial": sh(["git", "rev-parse", "--short", "HEAD"], repo).strip()}
    result["claim_initial"] = claim_of(lead.text)
    result["score_initial"] = score(repo, task_dir, run_dir, "initial")
    last_claim = result["claim_initial"]

    outcome = "no-review"
    # One Roof reviews a *change* (decision 4, ONR-83): a lead that changed nothing triggers no companion at all.
    changed = bool(sh(["git", "diff", "--stat", f"{baseline}..HEAD"], repo).strip())
    if comps and not changed:
        outcome = "no-change"
        result["rounds"] = 0
    if comps and changed:
        objective = f"{meta.get('title')} — implement SPEC.md in this repository"
        done_when = "Every requirement in SPEC.md is met and the repository's test suite passes."
        comp_sessions: dict[int, str | None] = {}
        for rnd in range(1, a.max_rounds + 1):
            diff = sh(["git", "diff", "--stat", f"{baseline}..HEAD"], repo)
            log = sh(["git", "log", "--format=%h %s", f"{baseline}..HEAD"], repo)
            summary = (log + "\n" + diff)[-3500:]
            rdir = run_dir / "review" / f"r{rnd}"
            rdir.mkdir(parents=True, exist_ok=True)
            verdicts: list[dict] = [None] * len(comps)  # type: ignore

            def review(i: int, agent: str, role_id: str) -> None:
                role = ROLES.get(role_id) or ROLES["reviewer"]
                vp = rdir / f"verdict-{i}-{agent.replace(':', '_')}-{role_id}.md"
                p = reviewer_prompt(role, a.lead, repo, objective, done_when, rnd, a.max_rounds, vp, summary)
                if rnd > 1 and comp_sessions.get(i):
                    p = f"Round {rnd}: the coder has worked on your findings. Review the CURRENT state again.\n\n" + p
                t = run_turn(agent, repo, COMPANION_PREAMBLE.format(repo=repo, vp=vp, py=PY) + "\n" + p,
                             resume=comp_sessions.get(i), timeout_s=1500,
                             log_path=run_dir / "logs" / f"r{rnd}-c{i}-{agent.replace(':', '_')}-{role_id}.log",
                             env_extra={"CB_SUB_CAP": "0"})
                if not t.session_id and comp_sessions.get(i):
                    t.session_id = comp_sessions[i]
                comp_sessions[i] = t.session_id
                raw = vp.read_text() if vp.exists() else ""
                kind, summ = parse_verdict(raw) if raw else ("error", f"{agent} finished without writing its verdict")
                verdicts[i] = {"round": rnd, "companion": f"{agent}:{role_id}", "verdict": kind, "summary": summ,
                               "findings": len(re.findall(r"^\s*\d+[.)]", raw, re.M)) if kind == "findings" else 0,
                               "body": raw[:6000], **{k: v for k, v in t.to_dict().items() if k != "text"}}

            threads = [threading.Thread(target=review, args=(i, ag, ro)) for i, (ag, ro) in enumerate(comps)]
            for th in threads:
                th.start()
            for th in threads:
                th.join()
            # Companions are read-only: drop anything they left in the work tree.
            sh(["git", "reset", "-q", "--hard", "HEAD"], repo)
            sh(["git", "clean", "-qfd"], repo)
            result["reviews"].extend(verdicts)
            out_of_quota = [v for v in verdicts if v["verdict"] == "error" and companion_out_of_quota(v)]
            if out_of_quota:
                (run_dir / "QUOTA").write_text(out_of_quota[0]["companion"])
                print(f"QUOTA {run_id}: companion {out_of_quota[0]['companion']} is out of quota; no result recorded")
                return 3
            found = [v for v in verdicts if v["verdict"] == "findings"]
            if not found:
                outcome = "pass" if any(v["verdict"] == "pass" for v in verdicts) else "review-error"
                break
            if rnd == a.max_rounds:
                outcome = "needs-decision"
                break
            body = "\n\n".join(f"--- {v['companion']} ---\n{v['body']}" for v in found)
            fix = run_turn(a.lead, repo, coder_fix_prompt(rnd, a.max_rounds, found[0]["companion"], body),
                           resume=session, no_subagents=managed, timeout_s=1800,
                           log_path=run_dir / "logs" / f"lead-fix-r{rnd}.log", env_extra=env_extra)
            result["turns"].append({"kind": f"fix-r{rnd}", **fix.to_dict()})
            session = fix.session_id or session
            last_claim = claim_of(fix.text) if claim_of(fix.text) != "NONE" else last_claim
            snapshot(repo, f"CB: harness snapshot after fix round {rnd}")
            result["heads"][f"fix-r{rnd}"] = sh(["git", "rev-parse", "--short", "HEAD"], repo).strip()
        result["rounds"] = max([v["round"] for v in result["reviews"]] or [0])
    elif not comps:
        result["rounds"] = 0
    result["outcome"] = outcome
    result["claim_final"] = last_claim
    result["score_final"] = score(repo, task_dir, run_dir, "final") if comps else result["score_initial"]
    led = run_dir / "delegations.jsonl"
    result["delegations"] = [json.loads(l) for l in led.read_text().splitlines() if '"done"' in l] if led.exists() else []
    for d in result["delegations"]:
        d.pop("text", None)
    result["wall_seconds"] = round(time.time() - t0, 1)
    result["finished"] = time.strftime("%Y-%m-%dT%H:%M:%S")
    (run_dir / "result.json").write_text(json.dumps(result, indent=1))
    h = result["score_final"]["hidden"]
    print(f"DONE {run_id}: hidden {h['passed']}/{h['total']} (initial "
          f"{result['score_initial']['hidden']['passed']}) outcome={outcome} {result['wall_seconds']:.0f}s")
    return 0


if __name__ == "__main__":
    sys.exit(main())
