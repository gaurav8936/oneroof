#!/usr/bin/env python3
"""Blueprint v2 · The split_schedule block of the contract-renewal recipe (a command block, plug-in slot contract).

The renewal copy carries Schedule A, the fees, inside the contract text. Pricing is restricted at Acme: no model,
hosted or not, may be shown it. This block is code and runs first: it cuts Schedule A out of the text the readers are
shown (`document.text`, what read_terms and second_read get) and hands the schedule's lines only to `price`
(`schedule.lines`). Nothing else changes in the text.

stdin:  {"role", "input": {"block", "case": {"attachments": [{"kind": "document", "ref", "path"}]}, ...}}
stdout: {"result": "ok", "outputs": {"document": {"text", "withheld"}, "schedule": {"found", "heading", "lines"}}, "summary"}

Standard library only; deterministic. A contract with no Schedule A is passed on whole (`withheld: []`).
"""
import json
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HEADING = "SCHEDULE A"


def document_text(attachments):
    for a in attachments or []:
        if a.get("kind") != "document":
            continue
        rel = a.get("path") or ""
        if not rel or ".." in rel:
            continue
        for base in ("data/documents", "data", ""):
            p = os.path.join(ROOT, base, rel)
            if os.path.isfile(p):
                with open(p, encoding="utf-8") as f:
                    return a.get("ref"), f.read()
    return None, None


def split(text):
    """(shown text, Schedule A's heading, its lines): Schedule A runs from its heading to the next SCHEDULE heading."""
    lines = text.split("\n")
    start = next((i for i, l in enumerate(lines) if l.strip().upper().startswith(HEADING)), None)
    if start is None:
        return text, None, []
    end = next((i for i in range(start + 1, len(lines)) if lines[i].strip().upper().startswith("SCHEDULE ")), len(lines))
    cut = lines[start:end]
    kept = lines[:start] + lines[end:]
    return "\n".join(kept), cut[0].strip(), [l for l in cut[1:] if l.strip()]


def main():
    req = json.load(sys.stdin)
    case = (req.get("input") or {}).get("case") or {}
    ref, text = document_text(case.get("attachments"))
    if text is None:
        print(json.dumps({"result": "escalate", "summary": "no contract file attached: nothing to split, a person looks",
                          "outputs": {"schedule": {"found": False, "lines": []}}}))
        return
    shown, heading, lines = split(text)
    print(json.dumps({
        "result": "ok",
        "summary": f"{ref}: " + (f"{heading} cut out of the readers' text ({len(lines)} line(s), for price only)" if heading
                                 else "no Schedule A: the text goes on whole"),
        "outputs": {"document": {"text": shown, "withheld": [heading] if heading else []},
                    "schedule": {"found": heading is not None, "heading": heading, "lines": lines}},
    }, sort_keys=True))


if __name__ == "__main__":
    main()
