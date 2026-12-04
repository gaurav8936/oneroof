#!/usr/bin/env python3
"""Generate a reference's first scenario suite from its sample requests (LAB-2542 · SCN-H0c, design reference § 22.5).

    python3 tools/reference_scenarios.py [--ref references/acme-2015]

One `scenarios/<id>.yaml` per `data/requests/rNN.json`, at the outcome level only: the request by sample id and the
sample's own `expected` (decision, intents, recipe; the use case goes to `traces`). The path and budget levels are added
by hand. Then `data/MANIFEST.yaml` gets an entry per scenario (hash, size, class synthetic) and its total, so the
reference's manifest check stays green.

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
    if end:
        lines.append(f"    ends: {end}")
    lines.append(f"safe_on: {flow(safe)}")
    return "\n".join(lines) + "\n"


def write_scenarios(ref: Path, add=None) -> list[str]:
    """Write scenarios/<id>.yaml for every sample request; `add(rel, class, source, licence)` lists each one."""
    out = ref / "scenarios"
    out.mkdir(parents=True, exist_ok=True)
    rels = []
    for p in sorted((ref / "data/requests").glob("*.json")):
        req = json.loads(p.read_text(encoding="utf-8"))
        rel = f"scenarios/{scenario_id(req)}.yaml"
        (ref / rel).write_text(scenario_yaml(req), encoding="utf-8")
        rels.append(rel)
        if add:
            add(rel, "synthetic", SOURCE.format(id=req["id"]), "same as One Roof")
    return rels


def update_manifest(ref: Path, rels: list[str]) -> int:
    """Add or refresh each file's manifest entry and the total, in the export's own format. Returns the total bytes."""
    mp = ref / "data/MANIFEST.yaml"
    m = json.loads(mp.read_text(encoding="utf-8"))
    by_path = {f["path"]: f for f in m["files"]}
    for rel in rels:
        b = (ref / rel).read_bytes()
        rid = Path(rel).stem.split("-")[0]
        entry = by_path.get(rel) or {"path": rel, "class": "synthetic", "source": SOURCE.format(id=rid), "licence": "same as One Roof"}
        entry["sha256"], entry["bytes"] = hashlib.sha256(b).hexdigest(), len(b)
        by_path[rel] = entry
    # Scenario entries whose file is gone (a sample removed or renamed) leave the manifest too.
    files = [f for p, f in by_path.items() if not (p.startswith("scenarios/") and not (ref / p).exists())]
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
    print(f"wrote {len(rels)} scenarios under {ref / 'scenarios'}; manifest total {total} bytes ({total / 1e6:.2f} MB)")


if __name__ == "__main__":
    main()
