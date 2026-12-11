#!/usr/bin/env python3
"""Renewals example · The act step of the renew-by-chat conversation (2.2.0, LAB-2984): register a decision.

Appends one line to the contract register's outbox and answers what it wrote. It WRITES, so its contract asks for a
confirm (and the conversation asks the person first); on the emulator it never runs: its recording answers.

stdin:  {"doc", "vendor", "decision", "note"}
stdout: {"result": "ok", "written": {...}, "outbox": "<file>", "summary": "..."}

The outbox is ONEROOF_TOOL_OUTBOX, else ~/Library/Application Support/One Roof/tool-outbox (never the project).
Standard library only.
"""
import json
import os
import sys


def main():
    req = json.load(sys.stdin)
    entry = {k: req.get(k) for k in ("doc", "vendor", "decision", "note")}
    if entry["decision"] not in ("renew", "renegotiate", "terminate"):
        print(json.dumps({"result": "escalate", "summary": f"not a decision: {entry['decision']}", "written": None}))
        return
    out = os.environ.get("ONEROOF_TOOL_OUTBOX") or os.path.expanduser("~/Library/Application Support/One Roof/tool-outbox")
    os.makedirs(out, exist_ok=True)
    path = os.path.join(out, "register.jsonl")
    with open(path, "a", encoding="utf-8") as f:
        f.write(json.dumps(entry, sort_keys=True) + "\n")
    print(json.dumps({"result": "ok", "written": entry, "outbox": "register.jsonl",
                      "summary": f"registered {entry['decision']} for {entry['vendor']} ({entry['doc']})"}, sort_keys=True))


if __name__ == "__main__":
    main()
