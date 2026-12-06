#!/usr/bin/env python3
"""Capture Document Lab's stub-mode answers for a reference document that acme-lab holds no capture for (LAB-2645).

The fast-reader and strong-reader recordings in references/acme-2015 are Document Lab's answers in stub mode
(DOCUMENT_LAB_MODE=stub, its deterministic rules extractor), captured by acme-lab into src/acme_lab/builtin/doc_<id>.json
and trimmed. acme-lab captured four documents; the reference's r05 sends a fifth, inv-copperleaf-0001, so the reader had
no recording and escalated (SCN-H0 finding 3), while the lab's own golden case for r05 extracts all ten fields.

This tool runs the same Document Lab pipeline, in the same stub mode, on the same file bytes, and writes the capture in
acme-lab's trimmed shape to tools/reference-captures/doc_<id>.json, where export-reference.py reads it when acme-lab has
none. Nothing is invented: before writing, it re-captures two documents acme-lab *did* capture and refuses unless its
rows equal the reference's existing recordings exactly (the proof that the method reproduces the lab).

  tools/reference_document_capture.py [--labs ~/Projects/labs] [--doc inv-copperleaf-0001] [--write-recordings]

--write-recordings also puts the rows into references/acme-2015/data/recordings/ (in export order) and refreshes the
manifest entry, so the reference matches a fresh export without re-running the whole export.
"""
import argparse, hashlib, json, os, subprocess, sys, tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
REF = HERE.parent / "references" / "acme-2015"
CAPTURES = HERE / "reference-captures"
CHECK = ["adv-inject-inv-0001", "ctr-msa-0001"]   # captured by acme-lab: the re-capture must equal the reference rows

RUN = r'''
import asyncio, json, sys, tempfile
from document_lab.pipeline import DocumentService
async def main():
    out = {}
    for d, path in json.loads(sys.argv[1]).items():
        svc = DocumentService(tempfile.mkdtemp(), mode="stub")
        out[d] = await svc.run_now(open(path, "rb").read(), filename=d + ".pdf", sample_id=d)
    sys.stdout.write("\n@@JSON@@" + json.dumps(out, default=str))
asyncio.run(main())
'''


def trimmed_field(f: dict) -> dict:
    """acme-lab's trimmed field: the span without its box, the verifier's fidelity on the field."""
    s = f.get("span") or {}
    return {"name": f["name"], "kind": f.get("kind"), "key": f.get("key"), "floor": f.get("floor"), "reviewer": f.get("reviewer"),
            "value": f.get("value"), "confidence": f.get("confidence"), "model": f.get("model"), "trusted": f.get("trusted"),
            "needs_review": f.get("needs_review"), "reasons": f.get("reasons"), "escalated": f.get("escalated"),
            "span": {"quote": s.get("quote"), "page": s.get("page"), "span_hash": s.get("span_hash")},
            "fidelity": (f.get("verify") or {}).get("fidelity") or "NONE"}


def rows(doc: str, fields: list, raw: bytes) -> list:
    """The recording rows, exactly as export-reference.py writes them."""
    sha = hashlib.sha256(raw).hexdigest()
    out = []
    for f in fields:
        row = {"role": "fast-reader", "key": "sha256:" + hashlib.sha256(f"{sha}|{f['name']}".encode()).hexdigest(),
               "input_ref": {"document": doc, "sha256": sha, "field": f["name"]},
               "output": {k: f.get(k) for k in ("value", "confidence", "span", "fidelity", "needs_review", "reasons")},
               "recorded_from": {"lab": "document-lab", "model": f.get("model") or "stub", "version": "stub", "date": "2026-12-03"}}
        out.append(row | ({"role": "strong-reader"} if f.get("escalated") else {}))
    return out


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--labs", default=str(Path.home() / "Projects/labs"))
    ap.add_argument("--doc", action="append", default=None)
    ap.add_argument("--write-recordings", action="store_true")
    a = ap.parse_args()
    docs = a.doc or ["inv-copperleaf-0001"]
    labs = Path(a.labs).expanduser()
    dl = labs / "document-lab"
    index = {d["doc_id"]: d for d in json.loads((REF / "data/documents/index.json").read_text())["documents"]}
    paths = {d: str(REF / "data/documents" / index[d]["path"]) for d in CHECK + docs}
    env = dict(os.environ, DOCUMENT_LAB_MODE="stub", PYTHONPATH=str(dl / "src"))
    with tempfile.TemporaryDirectory() as tmp:
        p = subprocess.run([str(dl / ".venv/bin/python"), "-c", RUN, json.dumps(paths)], cwd=tmp, env=env, capture_output=True, text=True)
    if p.returncode != 0 or "@@JSON@@" not in p.stdout:
        sys.exit(f"document-lab stub run failed:\n{p.stderr[-2000:]}")
    jobs = json.loads(p.stdout.split("@@JSON@@", 1)[1])

    existing = [json.loads(l) for r in ("fast-reader", "strong-reader") for l in (REF / f"data/recordings/{r}.jsonl").read_text().splitlines() if l.strip()]
    for d in CHECK:
        mine = rows(d, [trimmed_field(f) for f in jobs[d]["fields"]], Path(paths[d]).read_bytes())
        theirs = [r for r in existing if r["input_ref"]["document"] == d]
        key = lambda r: json.dumps(r, sort_keys=True)
        if sorted(map(key, mine)) != sorted(map(key, theirs)):
            sys.exit(f"refusing: the stub re-capture of {d} does not reproduce the reference's recordings, so it would not be faithful")
        print(f"check: {d} re-captured, {len(mine)} rows equal the reference's recording")

    CAPTURES.mkdir(exist_ok=True)
    for d in docs:
        job = jobs[d]
        cap = {"sample_id": d, "doc_type": job.get("doc_type"), "pages": job.get("pages"), "state": job.get("state"),
               "fields": [trimmed_field(f) for f in job["fields"]], "llm": job.get("llm"),
               "_captured": "document-lab DOCUMENT_LAB_MODE=stub via tools/reference_document_capture.py (trimmed, acme-lab's shape); "
                            "method checked against " + ", ".join(CHECK)}
        (CAPTURES / f"doc_{d}.json").write_text(json.dumps(cap, indent=1, ensure_ascii=False) + "\n", encoding="utf-8")
        print(f"wrote {CAPTURES / f'doc_{d}.json'}: {len(cap['fields'])} fields, state {cap['state']}")

    if a.write_recordings:
        order = json.loads(json.dumps(DOCUMENTS_ORDER))
        new = {d: rows(d, json.loads((CAPTURES / f"doc_{d}.json").read_text())["fields"], Path(paths[d]).read_bytes()) for d in docs}
        rels = []
        for role in ("fast-reader", "strong-reader"):
            rel = f"data/recordings/{role}.jsonl"
            have = [json.loads(l) for l in (REF / rel).read_text().splitlines() if l.strip()]
            have = [r for r in have if r["input_ref"]["document"] not in new]
            have += [r for d in docs for r in new[d] if r["role"] == role]
            have.sort(key=lambda r: order.index(r["input_ref"]["document"]) if r["input_ref"]["document"] in order else len(order))
            (REF / rel).write_text("".join(json.dumps(r, ensure_ascii=False) + "\n" for r in have), encoding="utf-8")
            rels.append(rel)
        mp = REF / "data/MANIFEST.yaml"
        m = json.loads(mp.read_text(encoding="utf-8"))
        for f in m["files"]:
            if f["path"] in rels:
                b = (REF / f["path"]).read_bytes()
                f["sha256"], f["bytes"] = hashlib.sha256(b).hexdigest(), len(b)
        m["total_bytes"] = sum(f["bytes"] for f in m["files"])
        mp.write_text(json.dumps(m, ensure_ascii=False, sort_keys=False, indent=2) + "\n", encoding="utf-8")
        print(f"wrote {', '.join(rels)} and refreshed data/MANIFEST.yaml (total {m['total_bytes']} bytes)")


# export-reference.py's DOCUMENTS: the order recordings are written in.
DOCUMENTS_ORDER = [
    "inv-copperleaf-0001", "soc2-0004", "soc2-stale-0001", "ctr-msa-0001", "ctr-amend-0001", "unk-memo-0001",
    "adv-inject-inv-0001", "adv-inject-inv-0002", "adv-enc-inv-0001", "adv-dup-inv-0001", "adv-corrupt-inv-0001",
    "adv-scan-inv-0001",
]

if __name__ == "__main__":
    main()
