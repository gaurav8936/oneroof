#!/usr/bin/env python3
"""crewbench · find which fix round caused each regression (ONR-99).

  regressions.py E1 [E2 ...]

For every run whose final hidden score is below its first-turn score, scores each harness snapshot commit in order
and records which fix round lost which hidden tests. Writes <run>/regression.json and prints one line per run.
"""
from __future__ import annotations

import json
import shutil
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from agents import DATA  # noqa: E402
from run import score, TASKBANK  # noqa: E402


def main() -> int:
    for e in sys.argv[1:]:
        for f in sorted((DATA / "runs" / e).glob("*/result.json")):
            r = json.loads(f.read_text())
            run_dir = f.parent
            if r["score_final"]["hidden"]["passed"] >= r["score_initial"]["hidden"]["passed"]:
                continue
            if (run_dir / "regression.json").exists():
                print(f"{r['run_id']}: done before")
                continue
            repo = run_dir / "repo"
            log = subprocess.run(["git", "log", "--reverse", "--format=%h %s"], cwd=repo, capture_output=True,
                                 text=True).stdout.splitlines()
            snaps = [l for l in log if not l.endswith(" baseline")]
            steps, prev = [], None
            work = run_dir / "bisect"
            for line in snaps:
                sha = line.split()[0]
                shutil.rmtree(work, ignore_errors=True)
                subprocess.run(["git", "clone", "-q", str(repo), str(work / "r")], check=True)
                subprocess.run(["git", "-C", str(work / "r"), "checkout", "-q", sha], check=True)
                s = score((work / "r").resolve(), TASKBANK / r["task"], work.resolve(), "b")["hidden"]
                failed = set(s["failed_names"])
                steps.append({"commit": line, "passed": s["passed"], "total": s["total"],
                              "newly_failing": sorted(failed - prev) if prev is not None else sorted(failed),
                              "newly_fixed": sorted(prev - failed) if prev is not None else []})
                prev = failed
            shutil.rmtree(work, ignore_errors=True)
            (run_dir / "regression.json").write_text(json.dumps({"run_id": r["run_id"], "steps": steps}, indent=1))
            print(f"{r['run_id']}: " + " → ".join(f"{s['passed']}/{s['total']}" for s in steps))
    return 0


if __name__ == "__main__":
    sys.exit(main())
