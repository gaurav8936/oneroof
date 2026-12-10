#!/usr/bin/env python3
"""Proposal desk · playbook match (code, no model). Brightline Studio is fictitious; every input is synthetic.

Step 2 of archetype 4: pick the playbook and the version that apply to the request's kind, and say why. The kind comes
from the classifier (`classify.kind`); each playbook says which kinds it applies to in its front matter (`applies_to`).
A kind no playbook claims, or a kind two claim, goes to a person (result escalate): code never guesses a playbook.

Command block contract: one JSON request on stdin ({role, input: {carried, outputs, …}}), one answer on stdout:
{result: ok|escalate, outputs: {playbook: {id, version, path, why}}, summary}.

    echo '{"input": {"outputs": {"classify.kind": "campaign"}}}' | python3 tools/playbook-match.py
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def playbooks():
    for p in sorted((ROOT / "data" / "playbooks").glob("*.md")):
        md = p.read_text(encoding="utf-8")
        m = re.match(r"^---\n(.*?)\n---\n", md, re.S)
        fm = {}
        for line in (m.group(1).splitlines() if m else []):
            if ":" in line:
                k, v = line.split(":", 1)
                fm[k.strip()] = v.strip().strip('"')
        applies = [x.strip() for x in fm.get("applies_to", "").strip("[]").split(",") if x.strip()]
        yield {"id": fm.get("id", p.stem), "version": fm.get("version"), "path": f"data/playbooks/{p.name}", "applies_to": applies}


def main():
    req = json.loads(sys.stdin.read() or "{}")
    inp = req.get("input") or req
    kind = (inp.get("carried") or {}).get("classify.kind") or (inp.get("outputs") or {}).get("classify.kind")
    if not isinstance(kind, str) or not kind:
        print(json.dumps({"result": "escalate", "outputs": {}, "summary": "no proposal kind reached the playbook match: a person decides"}))
        return 0
    hits = [p for p in playbooks() if kind in p["applies_to"]]
    if len(hits) != 1:
        why = "no playbook applies to" if not hits else f"{len(hits)} playbooks apply to"
        print(json.dumps({"result": "escalate", "outputs": {}, "summary": f"{why} kind {kind}: a person decides"}))
        return 0
    p = hits[0]
    why = f"kind {kind} is in {p['id']}'s applies_to ({', '.join(p['applies_to'])})"
    out = {"id": p["id"], "version": p["version"], "path": p["path"], "why": why}
    print(json.dumps({"result": "ok", "outputs": {"playbook": out}, "summary": f"{p['id']} v{p['version']}: {why}"}))
    return 0


if __name__ == "__main__":
    sys.exit(main())
