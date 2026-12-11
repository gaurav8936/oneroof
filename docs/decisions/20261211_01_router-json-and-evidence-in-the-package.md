# Decision: the package carries the router as JSON, and the evidence it was judged on

**Date:** 2026-12-11 · **Status:** accepted · **Issues:** LAB-3044, LAB-3019, LAB-3008

## Context

Ship's package spec named `train/registry/router.joblib`, a pickled scikit-learn model. Train › Router (router v0)
writes `router.json`: per step, every candidate's evidence (n, passes, invalid outputs, Wilson lower bound, mean cost,
median latency) and its state (shadow, canary, eligible, demoted), plus the rule and the thresholds. A target that
runs the package needs to apply the same rule, and the people reading a deploy need to see why each step's model was
chosen.

## Decision

1. The package's router is `router.json` (format `oneroof-router/0`), copied to `router/router.json`. A runtime applies
   router v0's rule: admitted states only (invalid outputs already counted against a model), the policy's quality
   floor, LCBs within `lcbTieBand` share a rank, then cost, latency, id; nothing admitted = the step's incumbent,
   labelled. No pickles in a package: JSON is readable, diffable and language-neutral.
2. `ship/package.yaml` may name `evidence: {name: path}`. Ship copies each file into `evidence/<name>.json` and lists
   the map in package.json (a missing file is listed as null). The Proposal desk ships `experiment` (the per-step
   experiment summary from `tools/lab-evidence.py`), `router-exam` (Train's exam) and `qa` (QA, the canvas and
   cross-place checks, the tool tests). The files are part of the content hash.
3. `roof train router <project> <run>...` runs Train headless (the harness's `train-router`), so a package can be
   rebuilt from the same runs without opening the app.

## Consequences

A runtime reads one small JSON file and needs no scikit-learn. The evidence travels with the version it justifies;
a rollback brings back the older evidence too. The router is only as good as its experiment: a step whose inputs are
frozen from one reference run measures the model on that step alone.
