#!/usr/bin/env python3
"""Proposal desk · re-key the stand-in recordings after a sample's text changes.

A task-typed model block (archetype 4) finds its recording by the content hash of

    task: <task_type>\\nblock: <stage>\\nrequest: <the case's text>

normalised as every One Roof recording key is (lower case, whitespace collapsed): see the emulator's
TaskModelPart.swift. Each recording's `input_ref` names the sample, the block and the task type; this tool reads the
sample's text from data/requests/<request>.json and writes the key again. Run it after editing a sample's text:

    python3 tools/rekey-recordings.py          # rewrite data/recordings/*.jsonl in place
    python3 tools/rekey-recordings.py --check  # exit 1 when any key is stale
"""
import hashlib
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def key(task, block, text):
    s = " ".join(f"task: {task}\nblock: {block}\nrequest: {text}".lower().split())
    return "sha256:" + hashlib.sha256(s.encode("utf-8")).hexdigest()


def main(argv):
    check = "--check" in argv
    stale = 0
    for f in sorted((ROOT / "data" / "recordings").glob("*.jsonl")):
        out = []
        for line in f.read_text(encoding="utf-8").splitlines():
            if not line.strip():
                continue
            r = json.loads(line)
            ref = r.get("input_ref") or {}
            sample = ROOT / "data" / "requests" / f"{ref.get('request')}.json"
            if isinstance(ref, dict) and ref.get("task_type") and ref.get("block") and sample.exists():
                k = key(ref["task_type"], ref["block"], json.loads(sample.read_text(encoding="utf-8"))["text"])
                if r.get("key") != k:
                    stale += 1
                    r["key"] = k
            out.append(json.dumps(r, sort_keys=True))
        if not check:
            f.write_text("\n".join(out) + "\n", encoding="utf-8")
    print(f"{stale} stale key(s)" + ("" if check else " rewritten"))
    return 1 if check and stale else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
