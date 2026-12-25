#!/usr/bin/env python3
"""crewbench · rescore finished runs of one task after its hidden tests were amended (ONR-99).

  rescore.py <task> "<why>"

Rescores each run's first-turn commit (result heads.initial) and final HEAD with the current hidden tests, keeps the
old scores under "score_before_rescore", and records why. Every run of the task is rescored the same way.
"""
from __future__ import annotations

import json
import shutil
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from agents import DATA  # noqa: E402
from run import TASKBANK, score  # noqa: E402


def score_at(repo: Path, sha: str, task: str, work: Path) -> dict:
    shutil.rmtree(work, ignore_errors=True)
    subprocess.run(["git", "clone", "-q", str(repo), str(work / "r")], check=True)
    subprocess.run(["git", "-C", str(work / "r"), "checkout", "-q", sha], check=True)
    s = score((work / "r").resolve(), TASKBANK / task, work.resolve(), "rs")
    shutil.rmtree(work, ignore_errors=True)
    return s


def main() -> int:
    task, why = sys.argv[1], sys.argv[2]
    for f in sorted((DATA / "runs").glob(f"*/{task}__*/result.json")):
        r = json.loads(f.read_text())
        repo, work = f.parent / "repo", f.parent / "rescore"
        log = subprocess.run(["git", "log", "--reverse", "--format=%h %s"], cwd=repo, capture_output=True,
                             text=True).stdout.splitlines()
        first = (r.get("heads") or {}).get("initial") or next((l.split()[0] for l in log if not l.endswith(" baseline")),
                                                                log[0].split()[0])
        head = subprocess.run(["git", "rev-parse", "--short", "HEAD"], cwd=repo, capture_output=True,
                              text=True).stdout.strip()
        before = {"initial": r["score_initial"]["hidden"]["passed"], "final": r["score_final"]["hidden"]["passed"]}
        r.setdefault("score_before_rescore", {"initial": r["score_initial"], "final": r["score_final"]})
        r["score_initial"] = score_at(repo, first, task, work)
        r["score_final"] = score_at(repo, head, task, work) if head != first else r["score_initial"]
        r.setdefault("rescored", []).append(why)
        f.write_text(json.dumps(r, indent=1))
        print(f"{r['run_id']}: initial {before['initial']}→{r['score_initial']['hidden']['passed']}, "
              f"final {before['final']}→{r['score_final']['hidden']['passed']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
