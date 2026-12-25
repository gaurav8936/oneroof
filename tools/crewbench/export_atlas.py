#!/usr/bin/env python3
"""crewbench · export the study as one data block for the Atlas lab page (ONR-99 → VLN-177).

  export_atlas.py <out.json> E1 E2 E3 E4 E5

Everything the page shows comes from here: headline figures, per-tier and per-lead tables, paired and within-run
results, reviewer pairings, the hand-classified finding sample, cost and time, and every run (compact).
"""
from __future__ import annotations

import collections
import json
import statistics as st
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from agents import DATA  # noqa: E402
from report import row  # noqa: E402

TASKS = {
    "t1-semver": ("Well specified", "Semver resolver", "npm ranges, prerelease rules, backtracking resolver"),
    "t2-bughunt": ("Well specified", "Bug hunt", "6 seeded bugs in a job queue; one symptom reported"),
    "t3-feature": ("Well specified", "Ledger feature", "multi-currency + undo/redo in an existing app"),
    "t4-concurrency": ("Well specified", "Concurrency", "single-flight cache, TTL, stale-while-revalidate"),
    "t5-security": ("Well specified", "Security hardening", "6 vulnerabilities in a file-share service"),
    "t6-cron": ("Well specified", "Cron + DST", "cron parser, next run across daylight-saving changes"),
    "h1-regex": ("Hard, oracle", "Regex engine", "matches Python's re on thousands of fuzz cases"),
    "h2-decimal": ("Hard, oracle", "Decimal arithmetic", "matches Python's decimal, 8 rounding modes"),
    "h3-format": ("Hard, oracle", "format() mini-language", "matches Python's format() exactly"),
    "e5-ticket": ("No oracle", "Codebase ticket", "25 criteria in prose on a 3,300-line app"),
    "e5-brief": ("No oracle", "Research brief", "35 documents with traps; every claim cited"),
}
LEAD = {"claude": "Claude Code", "codex": "Codex", "agy": "Antigravity", "kimi": "Kimi Code",
        "oc:glm-5p3-flash": "GLM-5.3-Flash (open)"}
SETUP = {"solo": "Solo", "reviewer": "Reviewer", "crew": "Crew", "reviewer-owrev": "Open-weight reviewer",
         "reviewer-samefam": "Same-family reviewer", "crew-nochangereview": "Crew (pre-rule variant)"}


def main() -> int:
    out, exps = Path(sys.argv[1]), sys.argv[2:]
    raw, rows = [], []
    for e in exps:
        for f in sorted((DATA / "runs" / e).glob("*/result.json")):
            r = json.loads(f.read_text())
            raw.append(r)
            rows.append(row(r))
    strong = [r for r in rows if r["lead"] in ("claude", "codex")]

    def allpass(rs):
        return sum(r["all_pass"] for r in rs)

    tiers = []
    for tier in ("Well specified", "Hard, oracle", "No oracle"):
        for s in ("solo", "reviewer", "crew"):
            rs = [r for r in strong if TASKS[r["task"]][0] == tier and r["setup"] == s]
            if rs:
                tiers.append({"tier": tier, "setup": SETUP[s], "runs": len(rs), "allPass": allpass(rs),
                              "meanPass": round(st.mean(r["hidden_final"] for r in rs) * 100, 2),
                              "minutes": round(st.median(r["wall_min"] for r in rs), 1)})
    reviewed = [r for r in rows if r["setup"] in ("crew", "reviewer") and r["rounds"]]   # review R1 #1
    within = {"reviewed": len(reviewed), "improved": sum(r["hidden_final"] > r["hidden_initial"] for r in reviewed),
              "worse": sum(r["hidden_final"] < r["hidden_initial"] for r in reviewed)}
    idx = {(r["task"], r["lead"], r["trial"], r["setup"]): r for r in rows}
    paired = []
    for s in ("reviewer", "crew"):
        w = l = t = 0
        for (task, lead, trial, setup), r in idx.items():
            so = idx.get((task, lead, trial, "solo"))
            if setup != s or not so:
                continue
            d = r["hidden_final"] - so["hidden_final"]
            w, l, t = w + (d > 0), l + (d < 0), t + (d == 0)
        paired.append({"setup": SETUP[s], "pairs": w + l + t, "wins": w, "losses": l, "ties": t})
    leads = []
    for lead in LEAD:
        for s in ("solo", "reviewer", "crew"):
            rs = [r for r in rows if r["lead"] == lead and r["setup"] == s]
            if not rs:
                continue
            leads.append({"lead": LEAD[lead], "setup": SETUP[s], "runs": len(rs), "allPass": allpass(rs),
                          "minutes": round(st.median(r["wall_min"] for r in rs), 1),
                          "tokensM": round(st.mean(r["lead_tokens"] + r["other_tokens"] for r in rs) / 1e6, 2),
                          "usd": round(sum(r["cost_usd_reported"] for r in rs), 2),
                          "managedSubagents": sum(r["subagents_managed"] for r in rs)})
    pairings = []
    for lead, rev, label in (("claude", "codex", "Codex reviews Claude"), ("codex", "claude", "Claude reviews Codex")):
        rr = [x for x in raw if x["lead"] == lead and x["setup"] in ("reviewer", "crew") and not x.get("tag")]
        pairings.append({"pair": label, "runs": len(rr),
                         "findings": sum(v["findings"] for x in rr for v in x["reviews"] if v),
                         "needsDecision": sum(x["outcome"] == "needs-decision" for x in rr)})
    for tag, label in (("samefam", "Claude reviews Claude (same family)"), ("owrev", "GLM-5.3 reviews Claude (open-weight)")):
        rr = [x for x in raw if x["lead"] == "claude" and x.get("tag") == tag]
        pairings.append({"pair": label, "runs": len(rr),
                         "findings": sum(v["findings"] for x in rr for v in x["reviews"] if v),
                         "needsDecision": sum(x["outcome"] == "needs-decision" for x in rr)})
    glm = [{"task": TASKS[r["task"]][1], "setup": SETUP[r["setup"]], "passed": r["hidden_passed"],
            "total": r["hidden_total"], "stalled": r["outcome"] in ("no-change",) or
            (r["setup"] == "solo" and r["hidden_initial"] < 0.5)}
           for r in rows if r["lead"] == "oc:glm-5p3-flash" and r["setup"] in ("solo", "crew")]
    runs = [{"task": r["task"], "lead": LEAD.get(r["lead"], r["lead"]), "setup": SETUP.get(r["setup"], r["setup"]),
             "trial": int(r["trial"]), "first": round(r["hidden_initial"] * 100, 1),
             "final": round(r["hidden_final"] * 100, 1), "passed": r["hidden_passed"], "total": r["hidden_total"],
             "outcome": r["outcome"], "rounds": r["rounds"], "findings": r["findings"], "minutes": r["wall_min"]}
            for r in rows]
    cost_solo = sum(r["cost_usd_reported"] for r in rows if r["lead"] == "claude" and r["setup"] == "solo")
    cost_crew = sum(r["cost_usd_reported"] for r in rows if r["lead"] == "claude" and r["setup"] == "crew")
    data = {
        "run": {"lab": "Lab 1 · Solo agent vs Crew", "experiment": "Experiment 1",
                "label": "Runs of 16–17 Dec 2026", "runs": len(rows), "source": "ONR-99 · VLN-177"},
        "headline": {
            "kicker": "Topic 04 · Agent ensembles · Lab 1 · Experiment 1",
            "title": "Strong agents finish alone. Reviewers added time, not quality.",
            "lede": ("We ran 11 hard coding and research tasks, each graded by hidden tests the agents never see, "
                     "with one agent alone and with a Crew: a reviewer and a verifier from another vendor plus managed "
                     "helpers. Claude, Codex and Antigravity already passed nearly everything alone. Across "
                     f"{within['reviewed']} reviewed runs the reviewers raised the score {within['improved']} times "
                     f"and lowered it {within['worse']} time; what they did find was real, just not what the tests measure."),
        },
        "figures": [
            {"value": str(len(rows)), "label": "graded runs"},
            {"value": "11", "label": "tasks, 3 tiers"},
            {"value": f"{within['improved']} / {within['reviewed']}", "label": "reviewed runs the reviewers improved"},
            {"value": "≈2×", "label": "wall time, Crew vs solo (median)"},
            {"value": f"{cost_crew / cost_solo:.1f}×", "label": "Claude API-equivalent cost, Crew vs solo"},
            {"value": "11 / 12", "label": "sampled findings that were real defects"},
        ],
        "findings": [
            {"title": "The strong leads were already at the ceiling",
             "text": "Claude and Codex alone passed every hidden test on 43 of 44 runs, across all three tiers.",
             "evidence": "Hidden tests run after the lead's first turn and at the end of every run."},
            {"title": f"Reviewers raised the score {within['improved']} times in {within['reviewed']} runs",
             "text": "Every win against solo was already there after the lead's first turn (another trial, or a stall); the one loss made by a review is the security regression.",
             "evidence": "Within-run lift = final score − first-turn score in the same run."},
            {"title": "One review-driven fix reopened two security holes",
             "text": "Fixing a valid finding, the lead undid its own path and header checks: 80/80 → 71/80. Later rounds looked only at new findings.",
             "evidence": "regressions.py scored each fix-round commit."},
            {"title": "What reviewers found was real, just untested",
             "text": "11 of 12 sampled findings were real defects with a reproduction (0 false positives), mostly in corners ordinary use never reaches. One was a genuine contradiction in a ticket.",
             "evidence": "12 findings drawn at random from 281 and checked by hand against each spec."},
            {"title": "The reviewer's family decides how loud the review is",
             "text": "Codex reviewing Claude ran out of rounds in more than half the runs; Claude reviewing Codex almost always passed; an open-weight reviewer passed everything.",
             "evidence": "Pairing table below."},
            {"title": "A weak model needs a second chance, not a reviewer",
             "text": "GLM-5.3-Flash solved hard tasks when it started, but often spent its whole output budget thinking and wrote nothing. A single 'continue' took it from 1 to 76 of 76.",
             "evidence": "Stalled runs leave the repository unchanged, so One Roof starts no review."},
        ],
        "tiers": tiers, "within": {**within, "assigned": sum(r["setup"] in ("crew", "reviewer") for r in rows),
                       "notReviewed": sum(r["setup"] in ("crew", "reviewer") and not r["rounds"] for r in rows)}, "paired": paired, "leads": leads, "pairings": pairings, "glm": glm,
        "tasks": [{"id": k, "tier": v[0], "name": v[1], "hard": v[2],
                   "hidden": next((r["hidden_total"] for r in rows if r["task"] == k), 0)} for k, v in TASKS.items()],
        "sample": json.loads((Path(__file__).parent / "atlas_sample.json").read_text()),
        "recommendations": [
            "Turn companions on by risk, not by default: security-sensitive or unverified work yes, well-tested routine work no.",
            "After every fix round, re-run the first round's checks, not only the new findings.",
            "Add a stall watchdog: one 'continue' when a lead ends a turn with no change.",
            "Prefer an executable check (tests, an oracle) and a verifier that runs it over a second opinion.",
            "Tune reviewer pairing and add severity, so exotic findings go to a person instead of another round.",
            "Managed subagents need work big enough to split; no strong lead delegated on tasks this size.",
        ],
        "method": [
            "Setups: Solo (one agent, its own subagents), Reviewer (one reviewer from another vendor), Crew (reviewer + verifier from another vendor, managed subagents, cap 2).",
            "The review loop replays One Roof's own protocol: its reviewer prompt, a strict PASS/FINDINGS verdict file, the fix message into the lead's conversation, at most 3 rounds per change, no review when nothing changed.",
            "Leads: Claude Code (Opus 5.5), Codex CLI, Antigravity, Kimi Code (k3.1-pro), GLM-5.3-Flash on Fireworks. Closed models on subscriptions; Fireworks spend $7.38.",
            "Scoring: hidden tests the agents never see; every reference solution passes 100%, every starter fails most. Paired by task, lead and trial.",
        ],
        "threats": [
            "Tasks are at most 4k lines and one hour; long, multi-session work is not measured.",
            "Hidden tests undercount real findings outside them.",
            "One or two trials per cell; Kimi coverage is thin (its 5-hour quota allows about one run).",
            "Quota-interrupted runs were discarded and rerun, never scored.",
        ],
        "runs": runs,
    }
    out.write_text(json.dumps(data, indent=1))
    print(f"wrote {out} ({len(rows)} runs, {out.stat().st_size // 1024} KB)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
