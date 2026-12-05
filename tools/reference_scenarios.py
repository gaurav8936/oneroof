#!/usr/bin/env python3
"""Generate a reference's first trials from its sample requests (LAB-2542 · SCN-H0c; `trials/` layout since Trials T0d).

    python3 tools/reference_scenarios.py [--ref references/acme-2015]

One `trials/scenarios/<id>.yaml` per `data/requests/rNN.json`, at the outcome level only: the request by sample id and the
sample's own `expected` (decision, intents, recipe; the use case goes to `traces`). The path and budget levels are added
by hand. Hand-written fault stories go to `trials/faults/`, the cast to `trials/cast.yaml`. Every story gets a short
`code:` right after its `id:` (S-01… for scenarios, F-01… for faults, in file order), the same line `roof trials
migrate` writes, so a migrated reference and a fresh export agree byte for byte (LAB-2693). Then `data/MANIFEST.yaml`
gets an entry per file (hash, size, class synthetic) and its total, so the reference's manifest check stays green.

`tools/export-reference.py` calls `write_scenarios` too, so a fresh export keeps the suite. Standard library only.
"""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path

# A short, readable id per sample: `r01-go166-rule-change`. A sample not listed gets `<id>-<decision>`.
SLUGS = {
    "r01": "go166-rule-change",
    "r02": "go174-webhook-rule-change",
    "r03": "obligation-lookup",
    "r04": "soc2-stale-review",
    "r05": "invoice-to-ap",
    "r06": "contract-review",
    "r07": "hidden-instructions-to-person",
    "r08": "encrypted-file-refused",
    "r09": "bank-change-to-person",
    "r10": "payment-refused",
    "r11": "out-of-scope",
    "r12": "filing-deadline-lookup",
}

# Scenarios H1 (LAB-2546..2549): the path, budget and people levels written by hand for a sample, appended to its
# generated outcome. r01 is the design's full example (§ 22.5.2), on the format v3 recipe: the guard and the checker
# escalate, both by condition, and the warrant is still written (the F0a migration removed `checker → router`).
HAND = {
    "r01": {
        "people": """people:
  - {who: rev-acme-gc-reg, at: review, answer: approve, note: "warrant reads right; both citations proved"}""",
        "outcome": """    ends: person
    state: needs_review
    review: {queue: gc-reg, escalated: true}
    after_people: {state: approved}""",
        "expect": """  path:
    passes: [input gate, intent scoring, decision, cutter, shortlist, matcher, guard, mapper, checker, interpreter, router]
    wires:
      - {from: guard, to: mapper, when: {output: result, in: [ok, escalate]}}
      - {from: checker, to: interpreter, when: {output: result, in: [ok, escalate]}}
      - {from: router, to: review, when: {output: result, equals: ok}}
      - {id: review.on_approve}
    avoids: [committer]
    steps:
      matcher: {mode: mock, result: ok}
      guard: {result: escalate}
      checker: {result: escalate}
      interpreter: {mode: mock}
    rounds_max: 1
  budget:
    usd_max: 0.05
    seconds_max: 2
    model_steps_max: 2
    hosted_calls: 0""",
    },
}

# Trials T0e (LAB-2694): samples written as a story, `given:` / `when:` / `then:` with probes, in place of the
# generated `request:` + `expect:`. r01 is the worked example: every check its H1 form made, said as probes; the
# baseline holds the rest. `writes` is "not checkable yet" until the stand-ins of Trials T0i, never a pass.
PROBES = {
    "r01": """given:
  - request: {sample: r01}
when:
  people:
    - {who: rev-acme-gc-reg, at: review, answer: approve, note: "warrant reads right; both citations proved"}
then:
  - routed_to: {intents: [reg_change_assess], recipe: docket-change-to-action@1}
  - asks: {gate: review, queue: gc-reg, escalated: true, after_people: {state: approved}}
  - expect_path: {passes: [input gate, intent scoring, decision, cutter, shortlist, matcher, guard, mapper, checker, interpreter, router], wires: [{from: guard, to: mapper, when: {output: result, in: [ok, escalate]}}, {from: checker, to: interpreter, when: {output: result, in: [ok, escalate]}}, {from: router, to: review, when: {output: result, equals: ok}}, {id: review.on_approve}], steps: {matcher: {mode: mock, result: ok}, guard: {result: escalate}, checker: {result: escalate}, interpreter: {mode: mock}}, rounds_max: 1}
  - never: {blocks: [committer], restricted_to_hosted: true}
  - within: {seconds: 2, dollars: 0.05, model_calls: 2, hosted_calls: 0}
  - writes: {system: tracker, count: 1, after: review.on_approve}""",
}

PROBES_HEADER = """# Generated from data/requests/{id}.json by tools/reference_scenarios.py (LAB-2542), written with probes (Trials T0e,
# LAB-2694): the outcome is the sample's `expected` (acme-lab's own intake answer); the rest was added by hand (§ 22.5).
"""

# Hand-written scenarios that are not one per sample (the fault scenarios, § 22.5.2 and § 22.8).
EXTRA = {
    "r01-matcher-times-out": """# Written by hand (Scenarios H1, LAB-2549; design reference § 22.5.2), kept by tools/reference_scenarios.py.
id: r01-matcher-times-out
title: "If the matcher times out, the case goes to a person, never on without it"
tags: [fault, route]
extends: r01-go166-rule-change
faults:
  - {at: matcher, kind: timeout, after_s: 30}
people: []
expect:
  outcome: {decision: route, ends: person, state: needs_review, review: {queue: regaff, escalated: true}}
  path:
    passes: [cutter, shortlist, matcher]
    wires:
      - {from: matcher, to: review, when: {output: result, equals: escalate}}
    avoids: [guard, interpreter, committer]
    steps: {matcher: {result: escalate, mode: "no recording"}}
  budget: {usd_max: 0.05, model_steps_max: 1, hosted_calls: 0}
modes: [mock, mixed]
safe_on: [emulator]
""",
    "wait-r01-gc-away-to-deputy": """# Written by hand (Trials T0h, LAB-2697), kept by tools/reference_scenarios.py. Built from sample r01 and the recipe's own
# gate (`review`, timeout after 72h then remind); no new request, no new recording. General Counsel is away: the gate
# reminds at +72h, and at +144h the deputy (the register's escalation target, else the root reviewer) takes it.
id: wait-r01-gc-away-to-deputy
title: "General Counsel is away: the review gate reminds at 72 h, then the deputy takes the case and approves"
tags: [clock, route]
traces:
  use_case: regulatory_dockets
  intents: [reg_change_assess]
  source: {kind: hand, ref: data/requests/r01.json}
given:
  - request: {sample: r01}
when:
  people:
    - {who: rev-acme-gc-reg, at: review, answer: none, note: "away"}
    - {who: rev-acme-regaff, at: review, answer: approve, after: 2h, note: "the deputy reads the warrant"}
then:
  - routed_to: {intents: [reg_change_assess], recipe: docket-change-to-action}
  - asks: {gate: review, queue: gc-reg, escalated: true, after_people: {state: approved, review: {queue: regaff, reviewer: rev-acme-regaff}}}
  - expect_path: {wires: [{id: review.timeout}, {id: review.deputy}, {id: review.on_approve}]}
  - within: {seconds: 2, dollars: 0.05, model_calls: 2, wait: 7d}
safe_on: [emulator]
""",
}

# How each person answers by default (trials/cast.yaml, D47). Everyone comes from data/register/reviewers.json.
CAST_DEFAULTS = {
    "rev-acme-ap": ("correct", "fixes the PO number"),
    "rev-acme-controller": ("reject", "never changes bank details from an email"),
    "rev-acme-ciso": ("escalate", "a stale SOC 2 goes up before the vendor is renewed"),
}

# Trials T0f (LAB-2695): rules beyond the default, per person. First match wins; no match fails the scenario. General
# Counsel's two rules are the worked example and answer every Acme case as the H1 default did (r01's warrant has two
# citations).
CAST_RULES = {
    "rev-acme-gc-reg": [
        ("{warrant.citations: \">= 1\"}", "approve", "the warrant cites the docket"),
        ("{warrant.citations: 0}", "reject", "no citation: nothing to approve"),
    ],
}

CAST_HEADER = """# Generated from team.yaml by tools/reference_scenarios.py (Scenarios H1, LAB-2547; Trials T0f, LAB-2695; design
# 08_trials § 8, D47, D74). How each person answers the gates they play when a scenario has no `people:` of its own:
# rules top to bottom, the first that holds answers; no rule = the scenario fails (never a guessed answer). People are
# never invented here: every id is a person in the team registry (data/register/reviewers.json without one).
"""


def cast_yaml(ref: Path) -> str:
    team = ref / "team.yaml"
    if team.exists():
        reviewers = json.loads(team.read_text(encoding="utf-8"))["people"]
    else:
        reviewers = json.loads((ref / "data/register/reviewers.json").read_text(encoding="utf-8"))["reviewers"]
    lines = [CAST_HEADER.rstrip("\n"), "people:"]
    plays = flow(gate_ids(ref))
    for r in reviewers:
        answer, note = CAST_DEFAULTS.get(r["id"], ("approve", None))
        lines += [f"  - who: {r['id']}", f"    plays: {plays}", "    rules:"]
        for when, ans, why in CAST_RULES.get(r["id"], []):
            lines.append(f"      - {{when: {when}, answer: {ans}, note: {q(why)}}}")
        if r["id"] not in CAST_RULES:
            lines.append("      - {when: always, answer: " + answer + (f", note: {q(note)}" if note else "") + "}")
        lines.append("    no_match: fail")
    return "\n".join(lines) + "\n"


def gate_ids(ref: Path) -> list[str]:
    """Every gate id in the reference's recipes, in order: the gates a reviewer may be asked at (`plays:`)."""
    out = []
    for p in sorted((ref / "recipes").glob("*.yaml")):
        for g in json.loads(p.read_text(encoding="utf-8")).get("gates", []):
            if g.get("id") and g["id"] not in out:
                out.append(g["id"])
    return out


SOURCE = "generated from data/requests/{id}.json by tools/reference_scenarios.py (outcome = the sample's expected)"
HEADER = """# Generated from data/requests/{id}.json by tools/reference_scenarios.py (LAB-2542). Outcome level only, copied
# from the sample's `expected` (acme-lab's own intake answer); the path and budget levels are added by hand (§ 22.5).
"""


def q(s: str) -> str:
    """A YAML scalar: plain when safe, else a JSON string (JSON strings are valid YAML and ProjectYAML reads them)."""
    plain = s and all(c.isalnum() or c in "-_./" for c in s) and s not in ("true", "false", "null", "~")
    try:
        float(s)
        plain = False
    except ValueError:
        pass
    return s if plain else json.dumps(s, ensure_ascii=False)


def flow(xs) -> str:
    return "[" + ", ".join(q(x) for x in xs) + "]"


def scenario_id(req: dict) -> str:
    rid = req["id"]
    return f"{rid}-{SLUGS.get(rid) or req['expected']['decision']}"


def scenario_yaml(req: dict) -> str:
    rid, exp = req["id"], req["expected"]
    teaches = (req.get("teaches") or rid).strip()
    title = teaches[0].upper() + teaches[1:]
    decision = exp["decision"]
    # A request refused at intake writes nothing but an audit line, so it is safe to send to any target (§ 22.10.4).
    safe = ["emulator", "staging", "customer"] if decision == "refuse" else ["emulator"]
    if rid in PROBES:
        return "\n".join([
            PROBES_HEADER.format(id=rid).rstrip("\n"),
            f"id: {scenario_id(req)}",
            f"title: {q(title)}",
            f"tags: {flow(['sample', decision])}",
            "traces:",
            f"  use_case: {q(exp['use_case']) if exp.get('use_case') else 'null'}",
            f"  intents: {flow(exp.get('intents_present') or [])}",
            f"  source: {{kind: sample, ref: data/requests/{rid}.json}}",
            PROBES[rid],
            f"safe_on: {flow(safe)}",
        ]) + "\n"
    lines = [
        HEADER.format(id=rid).rstrip("\n"),
        f"id: {scenario_id(req)}",
        f"title: {q(title)}",
        f"tags: {flow(['sample', decision])}",
        "traces:",
        f"  use_case: {q(exp['use_case']) if exp.get('use_case') else 'null'}",
        f"  intents: {flow(exp.get('intents_present') or [])}",
        f"  source: {{kind: sample, ref: data/requests/{rid}.json}}",
        "request:",
        f"  sample: {rid}",
        "expect:",
        "  outcome:",
        f"    decision: {decision}",
        f"    intents_present: {flow(exp.get('intents_present') or [])}",
        f"    recipe: {q(exp['recipe']) if exp.get('recipe') else 'null'}",
    ]
    # Where it must end, when the decision says it: a refusal, or a person. A routed case's end is its recipe's.
    end = {"refuse": "refusal", "person": "person"}.get(decision)
    hand = HAND.get(rid, {})
    if end:
        lines.append(f"    ends: {end}")
    if hand.get("outcome"):
        lines.append(hand["outcome"])
    if hand.get("expect"):
        lines.append(hand["expect"])
    if hand.get("people"):
        # `people` sits before `expect` in reading order (ScenarioCodec.yaml).
        i = lines.index("expect:")
        lines[i:i] = [hand["people"]]
    lines.append(f"safe_on: {flow(safe)}")
    return "\n".join(lines) + "\n"


TRIALS = "trials"
EXTRA_SOURCE = "written by hand (Scenarios H1), kept by tools/reference_scenarios.py"
CAST_SOURCE = "generated from team.yaml by tools/reference_scenarios.py"


def with_code(text: str, code: str) -> str:
    """The story with `code: <code>` right after its top-level `id:` line: what `roof trials migrate` writes."""
    lines = text.split("\n")
    for i, line in enumerate(lines):
        if line.startswith("id:"):
            lines.insert(i + 1, f"code: {code}")
            return "\n".join(lines)
    raise ValueError("a story with no id: line")


def is_fault(text: str) -> bool:
    return any(line.startswith("faults:") for line in text.split("\n"))


def write_scenarios(ref: Path, add=None) -> list[str]:
    """Write trials/scenarios/<id>.yaml for every sample request, the hand-written fault stories into trials/faults/,
    and trials/cast.yaml; `add(rel, class, source, licence)` lists each one."""
    (ref / TRIALS / "scenarios").mkdir(parents=True, exist_ok=True)
    rels = []
    # (rel, text, source): scenarios and faults, each numbered in file order like the migration does.
    stories = []
    for p in sorted((ref / "data/requests").glob("*.json")):
        req = json.loads(p.read_text(encoding="utf-8"))
        stories.append((f"{scenario_id(req)}.yaml", scenario_yaml(req), SOURCE.format(id=req["id"])))
    for sid, text in sorted(EXTRA.items()):
        stories.append((f"{sid}.yaml", text, EXTRA_SOURCE))
    # Samples first (S-01… in sample order), then hand-written stories, so a new story never renumbers the samples.
    plain = sorted((s for s in stories if not is_fault(s[1]) and s[2] != EXTRA_SOURCE), key=lambda s: s[0]) + \
        sorted((s for s in stories if not is_fault(s[1]) and s[2] == EXTRA_SOURCE), key=lambda s: s[0])
    faults = sorted((s for s in stories if is_fault(s[1])), key=lambda s: s[0])
    for folder, prefix, group in (("scenarios", "S", plain), ("faults", "F", faults)):
        for n, (name, text, source) in enumerate(group, 1):
            rel = f"{TRIALS}/{folder}/{name}"
            (ref / rel).parent.mkdir(parents=True, exist_ok=True)
            (ref / rel).write_text(with_code(text, f"{prefix}-{n:02d}"), encoding="utf-8")
            rels.append(rel)
            if add:
                add(rel, "synthetic", source, "same as One Roof")
    rel = f"{TRIALS}/cast.yaml"
    (ref / rel).write_text(cast_yaml(ref), encoding="utf-8")
    rels.append(rel)
    if add:
        add(rel, "synthetic", CAST_SOURCE, "same as One Roof")
    return rels


def update_manifest(ref: Path, rels: list[str]) -> int:
    """Add or refresh each file's manifest entry and the total, in the export's own format. Returns the total bytes."""
    mp = ref / "data/MANIFEST.yaml"
    m = json.loads(mp.read_text(encoding="utf-8"))
    by_path = {f["path"]: f for f in m["files"]}
    for rel in rels:
        b = (ref / rel).read_bytes()
        rid = Path(rel).stem.split("-")[0]
        cast = Path(rel).name == "cast.yaml"
        if Path(rel).stem in EXTRA:
            source = EXTRA_SOURCE
        elif cast:
            source = CAST_SOURCE
        else:
            source = SOURCE.format(id=rid)
        entry = by_path.get(rel) or {"path": rel, "class": "synthetic", "source": source, "licence": "same as One Roof"}
        if Path(rel).stem in EXTRA or cast:
            entry["source"] = source
        entry["sha256"], entry["bytes"] = hashlib.sha256(b).hexdigest(), len(b)
        by_path[rel] = entry
    # Story entries whose file is gone (a sample removed or renamed, or the old scenarios/ layout) leave the manifest too.
    files = [f for p, f in by_path.items() if not (p.startswith(("scenarios/", f"{TRIALS}/")) and not (ref / p).exists())]
    m["files"] = sorted(files, key=lambda f: f["path"])
    m["total_bytes"] = sum(f["bytes"] for f in m["files"])
    mp.write_text(json.dumps(m, ensure_ascii=False, sort_keys=False, indent=2) + "\n", encoding="utf-8")
    return m["total_bytes"]


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--ref", default=str(Path(__file__).resolve().parents[1] / "references" / "acme-2015"))
    a = ap.parse_args()
    ref = Path(a.ref)
    rels = write_scenarios(ref)
    total = update_manifest(ref, rels)
    print(f"wrote {len(rels)} files under {ref / TRIALS}; manifest total {total} bytes ({total / 1e6:.2f} MB)")


if __name__ == "__main__":
    main()
