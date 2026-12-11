#!/usr/bin/env python3
"""Proposal desk · gather the evidence a package ships with (code, no model). Synthetic data only.

    python3 tools/lab-evidence.py <experiment run folder>... [--out ship/evidence/experiment.json]

Reads each scored run folder (experiment.json, summary.json) and writes one summary: per step, every model's cells,
passes, fails and invalid outputs (kept apart), pass rate, the Wilson 95% lower bound of the pass rate (invalid counts
as a fail, as Train's router counts it), mean cost and median latency; the spend per step and in total. Ship copies the
file into the package as evidence/experiment.json, next to Train's router exam.
"""
import json
import math
import sys
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def wilson(k: int, n: int, z: float = 1.96) -> float:
    if n == 0:
        return 0.0
    p = k / n
    c = p + z * z / (2 * n)
    m = z * math.sqrt((p * (1 - p) + z * z / (4 * n)) / n)
    return max(0.0, (c - m) / (1 + z * z / n))


# The exam's bar, set before the run (Lab 3): on held-out kinds the router must (1) be at least as good as always-cheapest,
# (2) stay within 0.05 of the incumbent's quality, (3) cost no more than the incumbent, and (4) stay within 0.05 of
# always-strongest. Regret against the oracle is reported, not gated.
TOL = 0.05


def exam_verdict(exams: list[dict]) -> list[dict]:
    out = []
    for e in exams:
        rows = {r["policy"]: r for r in e.get("rows") or []}
        r, ch, st, inc, orc = (rows.get(k) for k in ("router", "always-cheapest", "always-strongest",
                                                      "fixed rule (incumbent)", "oracle"))
        if not (r and ch and st and inc):
            out.append({"step": e.get("step"), "passed": None, "why": "baselines missing"}); continue
        tests = [("beats or ties always-cheapest", r["quality"] >= ch["quality"] - 1e-9),
                 (f"within {TOL} of the incumbent's quality", r["quality"] >= inc["quality"] - TOL - 1e-9),
                 ("costs no more than the incumbent", r["cost"] <= inc["cost"] + 1e-12),
                 (f"within {TOL} of always-strongest", r["quality"] >= st["quality"] - TOL - 1e-9)]
        out.append({"step": e["step"], "passed": all(ok for _, ok in tests),
                    "tests": [{"test": t, "passed": ok} for t, ok in tests],
                    "router": {"quality": r["quality"], "cost": r["cost"]},
                    "incumbent": {"quality": inc["quality"], "cost": inc["cost"]},
                    "regret_vs_oracle": round(r["quality"] - (orc or r)["quality"], 4) * -1,
                    "saving_vs_incumbent_pct": round(100 * (1 - r["cost"] / inc["cost"]), 1) if inc["cost"] else None})
    return out


def main(argv: list[str]) -> int:
    out = ROOT / "ship" / "evidence" / "experiment.json"
    if "--out" in argv:
        i = argv.index("--out"); out = Path(argv[i + 1]); del argv[i:i + 2]
    if not argv:
        print(__doc__, file=sys.stderr); return 2
    steps, models = [], []
    for folder in map(Path, argv):
        exp = json.loads((folder / "experiment.json").read_text())
        summ = json.loads((folder / "summary.json").read_text())
        per = []
        for mid, m in (summ.get("models") or {}).items():
            n = int(m.get("cells") or 0)
            passes = round((m.get("pass_rate") or 0) * (m.get("scored") or 0))
            inv = int(m.get("invalid") or 0)
            per.append({"model": mid, "n": n, "pass": passes, "fail": n - passes - inv, "invalid": inv,
                        "pass_rate": round(passes / n, 4) if n else 0.0, "lcb": round(wilson(passes, n), 4),
                        "mean_cost_usd": m.get("mean_cost_usd"), "total_cost_usd": m.get("total_cost_usd"),
                        "p50_latency_s": m.get("p50_latency_s"), "p95_latency_s": m.get("p95_latency_s")})
            if mid not in models:
                models.append(mid)
        per.sort(key=lambda r: (-r["lcb"], r["mean_cost_usd"] or 0))
        reqs = sum(1 for _ in open(folder / "requests.jsonl")) if (folder / "requests.jsonl").exists() else None
        steps.append({"step": exp["system"]["step"], "task_type": exp["system"]["task_type"], "experiment": exp["id"],
                      "requests": reqs, "repeats": exp.get("repeats", 1), "cells": summ.get("cells"),
                      "spend_usd": round(summ.get("total_cost_usd") or 0, 6), "incumbent": summ.get("incumbent"),
                      "pareto_front": summ.get("pareto_front"), "per_model": per,
                      "checks": [c.get("label") or c["name"] for c in exp["scoring"]["checks"]]})
    doc = {"format": "oneroof-evidence/experiment@1", "id": "proposal-desk-steps",
           "title": "Proposal desk, per-step experiments (4 model steps, frozen inputs)",
           "generated": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"), "models": models,
           "total_cells": sum(s["cells"] or 0 for s in steps),
           "total_spend_usd": round(sum(s["spend_usd"] for s in steps), 4),
           "note": "One row per step x model. Invalid (not one JSON object of the step's shape, or the call failed) is "
                   "kept apart from fail (usable but broke a rule); the LCB counts invalid as a fail.",
           "steps": steps}
    exam_file = ROOT / "train" / "registry" / "router-exam.json"
    if exam_file.is_file():
        doc["exam_bar"] = ("on held-out kinds: >= always-cheapest; within 0.05 of the incumbent; no costlier than the "
                           "incumbent; within 0.05 of always-strongest (set before the run)")
        doc["exam_verdict"] = exam_verdict(json.loads(exam_file.read_text()))
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(doc, indent=1) + "\n")
    print(json.dumps({"out": str(out), "steps": len(steps), "cells": doc["total_cells"], "spend_usd": doc["total_spend_usd"]}))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
