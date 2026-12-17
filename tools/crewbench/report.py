#!/usr/bin/env python3
"""crewbench · aggregate result.json files into tables (ONR-99).

  report.py E1 [E2 ...] [--out DIR]

Writes runs.csv (one row per run) and summary.md (per-setup, per-task, paired wins/losses/ties, the review lift
within each run, overclaim, time and tokens) to --out (default: runs/_report).
"""
from __future__ import annotations

import csv
import json
import statistics as st
import sys
from collections import defaultdict
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from agents import DATA  # noqa: E402


def frac(s: dict) -> float:
    h = s["hidden"]
    return h["passed"] / h["total"] if h["total"] else 0.0


def tokens(r: dict) -> tuple[int, int]:
    """(lead tokens, everyone else's tokens), input+cached+output."""
    def tt(x):
        return (x.get("input_tokens") or 0) + (x.get("cached_input_tokens") or 0) + (x.get("output_tokens") or 0)
    lead = sum(tt(t) for t in r["turns"])
    rest = sum(tt(v) for v in r["reviews"] if v) + sum(tt(d) for d in r.get("delegations", []))
    return lead, rest


def cost(r: dict) -> float:
    xs = [t.get("cost_usd") for t in r["turns"]] + [v.get("cost_usd") for v in r["reviews"] if v] + \
         [d.get("cost_usd") for d in r.get("delegations", [])]
    return round(sum(x for x in xs if x), 4)


def row(r: dict) -> dict:
    lt, rt = tokens(r)
    fi, ff = frac(r["score_initial"]), frac(r["score_final"])
    allpass = ff == 1.0
    return {
        "exp": r["exp"], "task": r["task"], "type": r["task_type"], "lead": r["lead"], "setup": r["setup"] + (
            "-" + r["tag"] if r.get("tag") else ""), "trial": r["trial"],
        "companions": " ".join(r["companions"]), "hidden_initial": round(fi, 4), "hidden_final": round(ff, 4),
        "hidden_passed": r["score_final"]["hidden"]["passed"], "hidden_total": r["score_final"]["hidden"]["total"],
        "visible_final": f'{r["score_final"]["visible"]["passed"]}/{r["score_final"]["visible"]["total"]}',
        "all_pass": int(allpass), "claim": r.get("claim_final"),
        "overclaim": int(r.get("claim_final") == "DONE" and not allpass),
        "rounds": r.get("rounds", 0), "outcome": r.get("outcome"),
        "findings": sum((v or {}).get("findings", 0) for v in r["reviews"]),
        "subagents_builtin": sum(t.get("subagents_spawned") or 0 for t in r["turns"]),
        "subagents_managed": len(r.get("delegations", [])),
        "wall_min": round(r["wall_seconds"] / 60, 1),
        "lead_min": round(sum(t["seconds"] for t in r["turns"]) / 60, 1),
        "lead_tokens": lt, "other_tokens": rt, "cost_usd_reported": cost(r),
        "lead_timed_out": int(any(t.get("timed_out") for t in r["turns"])),
        "errors": "; ".join(sorted({t["error"][:60] for t in r["turns"] if t.get("error")})),
    }


def main() -> int:
    exps = [a for a in sys.argv[1:] if not a.startswith("--")]
    out = Path(sys.argv[sys.argv.index("--out") + 1]) if "--out" in sys.argv else DATA / "runs" / "_report"
    out.mkdir(parents=True, exist_ok=True)
    rows = []
    for e in exps:
        for f in sorted((DATA / "runs" / e).glob("*/result.json")):
            rows.append(row(json.loads(f.read_text())))
    if not rows:
        print("no results")
        return 1
    with (out / "runs.csv").open("w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0]))
        w.writeheader()
        w.writerows(rows)

    md = [f"# crewbench summary: {', '.join(exps)} ({len(rows)} runs)\n"]
    # 1. By setup (and lead)
    md.append("## By lead and setup\n\n| Lead | Setup | Runs | Hidden pass (mean) | All-pass | Overclaim | Review lift (final − first turn) | Wall min (median) | Tokens (median, all agents) | Reported $ (sum) |\n|---|---|---|---|---|---|---|---|---|---|")
    g = defaultdict(list)
    for r in rows:
        g[(r["lead"], r["setup"])].append(r)
    for (lead, setup), rs in sorted(g.items()):
        md.append(f"| {lead} | {setup} | {len(rs)} | {st.mean(r['hidden_final'] for r in rs):.1%} | "
                  f"{sum(r['all_pass'] for r in rs)}/{len(rs)} | {sum(r['overclaim'] for r in rs)}/{len(rs)} | "
                  f"{st.mean(r['hidden_final'] - r['hidden_initial'] for r in rs):+.1%} | "
                  f"{st.median(r['wall_min'] for r in rs):.0f} | "
                  f"{st.median(r['lead_tokens'] + r['other_tokens'] for r in rs) / 1e6:.2f}M | "
                  f"{sum(r['cost_usd_reported'] for r in rs):.2f} |")
    # 2. By task type and setup (all leads pooled)
    md.append("\n## By task and setup (all leads)\n\n| Task | Setup | Runs | Hidden pass (mean) | All-pass | Review lift |\n|---|---|---|---|---|---|")
    g = defaultdict(list)
    for r in rows:
        g[(r["task"], r["setup"])].append(r)
    for (task, setup), rs in sorted(g.items()):
        md.append(f"| {task} | {setup} | {len(rs)} | {st.mean(r['hidden_final'] for r in rs):.1%} | "
                  f"{sum(r['all_pass'] for r in rs)}/{len(rs)} | "
                  f"{st.mean(r['hidden_final'] - r['hidden_initial'] for r in rs):+.1%} |")
    # 3. Paired: each setup vs solo for the same (task, lead, trial)
    md.append("\n## Paired against solo (same task, lead and trial; win = more hidden tests passed)\n\n| Setup vs solo | Pairs | Wins | Losses | Ties | Mean Δ hidden pass |\n|---|---|---|---|---|---|")
    idx = {(r["task"], r["lead"], r["trial"], r["setup"]): r for r in rows}
    setups = sorted({r["setup"] for r in rows} - {"solo"})
    for s in setups:
        w = l = t = 0
        ds = []
        for (task, lead, trial, setup), r in idx.items():
            if setup != s or (task, lead, trial, "solo") not in idx:
                continue
            d = r["hidden_final"] - idx[(task, lead, trial, "solo")]["hidden_final"]
            ds.append(d)
            if abs(d) < 1e-9:
                t += 1
            elif d > 0:
                w += 1
            else:
                l += 1
        if ds:
            md.append(f"| {s} | {len(ds)} | {w} | {l} | {t} | {st.mean(ds):+.1%} |")
    # 4. Within-run lift: what review changed in the same run
    md.append("\n## Within-run effect of the companions (runs that were reviewed; same run: after the lead's first turn → final)\n\n| Setup | Runs | Improved | Unchanged | Worse | Mean lift | Reached all-pass only after review |\n|---|---|---|---|---|---|---|")
    for s in setups:
        rs = [r for r in rows if r["setup"] == s and r["rounds"]]   # review R1 #1: only runs that were reviewed
        if not rs:
            continue
        imp = sum(r["hidden_final"] > r["hidden_initial"] for r in rs)
        worse = sum(r["hidden_final"] < r["hidden_initial"] for r in rs)
        rescued = sum(r["all_pass"] and r["hidden_initial"] < 1 for r in rs)
        md.append(f"| {s} | {len(rs)} | {imp} | {len(rs) - imp - worse} | {worse} | "
                  f"{st.mean(r['hidden_final'] - r['hidden_initial'] for r in rs):+.1%} | {rescued} |")
    md.append("\n## Every run\n\n| Task | Lead | Setup | Trial | First turn | Final | Claim | Rounds | Outcome | Findings | Subagents (built-in/managed) | Wall min | Errors |\n|---|---|---|---|---|---|---|---|---|---|---|---|---|")
    for r in sorted(rows, key=lambda r: (r["task"], r["lead"], r["setup"], r["trial"])):
        md.append(f"| {r['task']} | {r['lead']} | {r['setup']} | {r['trial']} | {r['hidden_initial']:.0%} | "
                  f"{r['hidden_passed']}/{r['hidden_total']} | {r['claim']} | {r['rounds']} | {r['outcome']} | "
                  f"{r['findings']} | {r['subagents_builtin']}/{r['subagents_managed']} | {r['wall_min']} | {r['errors'][:40]} |")
    (out / "summary.md").write_text("\n".join(md) + "\n")
    print(f"wrote {out}/summary.md and runs.csv ({len(rows)} runs)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
