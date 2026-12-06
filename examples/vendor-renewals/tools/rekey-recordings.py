#!/usr/bin/env python3
"""CMN-1833 · Re-key the readers' stand-in recordings by the text the readers are shown.

Since `split_schedule` cuts Schedule A (the fees) out of the contract text before the hosted readers, a reader's
answer is keyed by that text: `sha256(sha256(shown text) | field)`, as the engine computes it. This script recomputes
each recording's `input_ref.sha256` and `key` from `tools/split-schedule.py`'s own split of the contract file. The
answers (`output`) are never touched: the same hand-written stand-in answers, keyed by what the reader now sees.
Re-runnable: a second run changes nothing. Then it refreshes data/MANIFEST.yaml (sha256 and bytes of every listed file,
new files under agents/ and tools/ added, the total).

    python3 tools/rekey-recordings.py
"""
import hashlib
import importlib.util
import json
import os
import sys

sys.dont_write_bytecode = True  # never leave a __pycache__ in the example (the manifest lists every file)
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
spec = importlib.util.spec_from_file_location("split_schedule", os.path.join(ROOT, "tools", "split-schedule.py"))
split_schedule = importlib.util.module_from_spec(spec)
spec.loader.exec_module(split_schedule)


def sha(b):
    return hashlib.sha256(b).hexdigest()


def main():
    index = {d["doc_id"]: d["path"] for d in json.load(open(os.path.join(ROOT, "data/documents/index.json")))["documents"]}
    note = "CMN-1833: keyed by the text split_schedule shows the readers (Schedule A cut out); the answer is unchanged"
    for role in ("fast-reader", "strong-reader"):
        path = os.path.join(ROOT, "data/recordings", f"{role}.jsonl")
        out = []
        for line in open(path, encoding="utf-8"):
            if not line.strip():
                continue
            r = json.loads(line)
            doc = r["input_ref"]["document"]
            with open(os.path.join(ROOT, "data/documents", index[doc]), encoding="utf-8") as f:
                shown, _, _ = split_schedule.split(f.read())
            s = sha(shown.encode("utf-8"))
            r["input_ref"]["sha256"] = s
            r["key"] = "sha256:" + sha(f"{s}|{r['input_ref']['field']}".encode("utf-8"))
            r["recorded_from"]["keyed_by"] = note
            out.append(json.dumps(r, sort_keys=True, ensure_ascii=False))
        with open(path, "w", encoding="utf-8") as f:
            f.write("\n".join(out) + "\n")
    # The manifest: every listed file's hash and size, new agents/tools files added.
    mp = os.path.join(ROOT, "data/MANIFEST.yaml")
    m = json.load(open(mp, encoding="utf-8"))
    listed = {f["path"] for f in m["files"]}
    for rel in ("agents/split-schedule.yaml", "tools/split-schedule.py", "tools/rekey-recordings.py"):
        if rel not in listed and os.path.isfile(os.path.join(ROOT, rel)):
            m["files"].append({"path": rel, "class": "synthetic",
                               "source": "written for the renewals desk (CMN-1833): Schedule A is cut out before the readers",
                               "licence": "same as One Roof", "sha256": "", "bytes": 0})
    for f in m["files"]:
        b = open(os.path.join(ROOT, f["path"]), "rb").read()
        f["sha256"], f["bytes"] = sha(b), len(b)
    m["files"].sort(key=lambda f: f["path"])
    m["total_bytes"] = sum(f["bytes"] for f in m["files"])
    with open(mp, "w", encoding="utf-8") as f:
        f.write(json.dumps(m, indent=2, ensure_ascii=False) + "\n")


if __name__ == "__main__":
    main()
