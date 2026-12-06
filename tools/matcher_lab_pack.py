#!/usr/bin/env python3
"""Build the matcher's features-only lab pack (LAB-2804 · matcher v2 retrain).

    ~/Projects/labs/energy-lab-2/.venv/bin/python tools/matcher_lab_pack.py [--out references/acme-2015/train/packs/matcher-lab-pairs.v3.json]

Rows: every aligned pair the lab's comparisons recorded with the cross-encoder's three probabilities
(`cmp-*.json` in the folders MATCHER_LAB_OUTPUTS names: the lab data folder's energy-lab-2 and energy-documents outputs, scorer
`cross-encoder:ed-minilm-l6-3way`), plus BM25 candidate pairs from the same comparisons that the aligner never kept,
scored here by the same int8 cross-encoder on this Mac's CPU (needs the energy-lab-2 venv: onnxruntime + tokenizers).
The recorded pairs hold only material and equivalent answers (an aligned pair is never unrelated), so the candidates
give the teacher's unrelated answers.

Kept out, so nothing the exams use can leak in:
  * every instrument behind an Acme docket (CPUC GO 166 / 167 / 174, CAISO Tariff Section 22, AB 1373, 18 CFR 385);
  * every NERC instrument (Acme's held-out kind);
  * any pair with a provision whose span hash appears in any Acme docket (both versions, all 12 dockets).

The pack stores the features (feature set v3, computed by the predictor the Swift code writes, extracted from
`ClassicMatcher.swift` so the two can never drift) and the teacher's probabilities, never the texts.
"""
from __future__ import annotations

import argparse
import glob
import hashlib
import importlib
import json
import os
import random
import re
import sys
import types
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
REF = ROOT / "references" / "acme-2015"
LABS = Path.home() / "Projects" / "labs"
LAB2_SRC = LABS / "energy-lab-2" / "src"
MODEL_DIR = LABS / "energy-lab-2" / "models" / "energy-documents" / "cross-encoder"
# The lab's comparison output folders (cmp-*.json), from the private data folder: MATCHER_LAB_OUTPUTS, separated by ':'.
OUTPUTS = [Path(p) for p in os.environ.get("MATCHER_LAB_OUTPUTS", "").split(os.pathsep) if p]
ACME_INSTRUMENTS = ("CPUC-GO166", "CPUC-GO167", "CPUC-GO174", "CAISO-TARIFF-SECTION22", "CA-LEG-2023-AB1373",
                    "US-FED-ECFR-18-CFR-385", "NERC")
ACME_TITLES = ("General Order 166", "General Order 167", "General Order 174", "NERC")
LABELS = ["equivalent", "material", "unrelated"]
CANDIDATE_CAP = 4000
SEED = 1205


def predictor() -> types.ModuleType:
    """The predictor script as written by ClassicMatcher.swift, loaded as a module (its main() is not run)."""
    src = (ROOT / "app/Sources/OneRoofCore/BuildPlaces/ClassicMatcher.swift").read_text()
    body = src.split('public static let predictorScript = #"""', 1)[1].split('"""#', 1)[0]
    mod = types.ModuleType("oneroof_predict")
    exec(compile(body.lstrip("\n"), "predict.py", "exec"), mod.__dict__)
    return mod


def label_of(s: dict) -> str:
    e, m, u = s["equivalent"], s["material"], s["unrelated"]
    return "unrelated" if u >= max(e, m) else ("material" if m > e else "equivalent")


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=str(REF / "train/packs/matcher-lab-pairs.v3.json"))
    args = ap.parse_args()
    sys.path.insert(0, str(LAB2_SRC))
    from energy_lab_2.consume import Provision, provisions_from_text, span_hash
    from energy_lab_2.matching.scorer import OnnxCrossEncoderScorer
    candidates = importlib.import_module("energy_lab_2.matching.candidates").candidates
    pred = predictor()

    acme_hashes: set[str] = set()
    for d in sorted((REF / "data/dockets").iterdir()):
        if d.is_dir():
            for v in ("v1.txt", "v2.txt"):
                acme_hashes |= {p.hash for p in provisions_from_text((d / v).read_text())}

    def kept(sample: str, title: str, old: str, new: str) -> bool:
        if sample.upper().startswith(ACME_INSTRUMENTS) or any(t.upper() in title.upper() for t in ACME_TITLES):
            return False
        return span_hash(old) not in acme_hashes and span_hash(new) not in acme_hashes

    if not OUTPUTS:
        sys.exit("set MATCHER_LAB_OUTPUTS to the lab's comparison output folders (':'-separated)")
    files = [f for o in OUTPUTS for f in sorted(glob.glob(str(o / "cmp-*.json")))]
    recorded, cands, seen = [], [], set()
    dropped = {"acme_or_nerc": 0}
    for f in files:
        d = json.load(open(f))
        al = d.get("alignment") or {}
        if not str(al.get("scorer", "")).startswith("cross-encoder:ed-minilm-l6-3way"):
            continue
        sample = d.get("sample_id") or d.get("document_id") or ""
        title = d.get("title") or ""
        group = (sample or title).split("__")[0] or os.path.basename(f)
        olds, news, aligned = {}, {}, set()
        for c in al.get("changes", []):
            o, n = c.get("old_text") or "", c.get("new_text") or ""
            if o:
                olds[c.get("old_address") or o[:20]] = o
            if n:
                news[c.get("new_address") or n[:20]] = n
            if o and n:
                aligned.add((span_hash(o), span_hash(n)))
            if not (o and n and c.get("scores")):
                continue
            key = (span_hash(o), span_hash(n))
            if key in seen:
                continue
            seen.add(key)
            if not kept(sample, title, o, n):
                dropped["acme_or_nerc"] += 1
                continue
            recorded.append({"group": group, "old": o, "new": n, "p": c["scores"]})
        O = [Provision(a, "", b, span_hash(b), i) for i, (a, b) in enumerate(olds.items())]
        N = [Provision(a, "", b, span_hash(b), i) for i, (a, b) in enumerate(news.items())]
        if len(O) < 2 or len(N) < 2:
            continue
        for i, js in candidates(O, N, k=4).items():
            for j in js:
                o, n = O[i], N[j]
                key = (o.hash, n.hash)
                if key in aligned or o.hash == n.hash or key in seen:
                    continue
                seen.add(key)
                if not kept(sample, title, o.body, n.body):
                    dropped["acme_or_nerc"] += 1
                    continue
                cands.append({"group": group, "old": o.body, "new": n.body})
    random.Random(SEED).shuffle(cands)
    cands = cands[:CANDIDATE_CAP]
    scorer = OnnxCrossEncoderScorer(str(MODEL_DIR))
    for r, s in zip(cands, scorer.score([(r["old"], r["new"]) for r in cands])):
        r["p"] = s.as_dict()

    rows_src = recorded + cands
    groups = sorted({r["group"] for r in rows_src})
    gi = {g: i for i, g in enumerate(groups)}
    rows, counts = [], {"recorded": {}, "teacher_scored_candidates": {}}
    for kind, rs in (("recorded", recorded), ("teacher_scored_candidates", cands)):
        for r in rs:
            p = r["p"]
            s = p["equivalent"] + p["material"] + p["unrelated"]
            x = pred.features(r["old"], r["new"])
            rows.append([gi[r["group"]]] + [round(v, 4) for v in x] + [round(p[l] / s, 4) for l in LABELS])
            lab = label_of(p)
            counts[kind][lab] = counts[kind].get(lab, 0) + 1
    pack = {
        "pack": "matcher-lab-pairs",
        "feature_set": "v3",
        "features": pred.NAMES,
        "labels": LABELS,
        "class": "public",
        "source": {
            "summary": f"{len(recorded)} recorded cross-encoder answers from the lab's comparisons + {len(cands)} BM25 candidates scored by the same model on CPU",
            "teacher": "ed-minilm-l6-3way int8-23MB (energy-lab-2 models/energy-documents/cross-encoder)",
            "comparisons": len(files),
            "counts": counts,
            "excluded": {"instruments": list(ACME_INSTRUMENTS), "span_hashes_in_acme_dockets": True, "dropped_pairs": dropped["acme_or_nerc"]},
            "texts": "not stored: features and probabilities only",
            "tool": "tools/matcher_lab_pack.py",
        },
        "groups": groups,
        "rows": rows,
    }
    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    text = json.dumps(pack, separators=(",", ":"), sort_keys=False)
    out.write_text(text + "\n")
    print(f"{out}: {len(rows)} rows ({len(recorded)} recorded, {len(cands)} candidates), {len(groups)} groups, "
          f"{len(text) / 1e6:.2f} MB, sha256 {hashlib.sha256(text.encode()).hexdigest()[:12]} · {json.dumps(counts)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
