# One Roof Trials: project folder

**Status:** ACTIVE · **Date:** 2026-12-04 · **Workstream:** LAB-ONEROOF-TRIALS (milestones M1 · See the whole, M2 ·
Know what a change does, M3 · Prove it is safe to ship)

> **One line:** The plan, the reconciliation, the issue list and the open questions for Trials, the place that tests a
> designed agent system end to end. It continues the Scenarios work of LAB-ONEROOF-STUDIO (LAB-2527) under its new name.

Trials was built first under the name "Scenarios" (`docs/projects/lab-oneroof-studio-v2/`, notes `_02`, `_08`, `_11`,
`_13`, `_16`, `_17`). The owner's design handoff for Trials (local, not in git) and our § 22 are merged into one design
reference, `docs/architecture/studio/08_trials.md`. The decisions are D70–D89 in
`docs/decisions/20261204_02_trials-decisions.md`.

| File | What it is | Linear |
|---|---|---|
| `20261204_01_trials-plan.md` | the build plan, phases Trials T0–T7 in three milestones: what ships, proof, dependencies, sizes, performance budgets, how Trials hooks into F3, F7 and F4, Acme growth to 45 stories, risks | milestones M1–M3 |
| `20261204_02_reconciliation.md` | every Trials concept marked built, partly or new; nine conflicts between the handoff and what exists, each with its resolution (ids, `trials/` layout, decision numbers, names, probes vs baselines, rates, accept, smoke, example data) | Trials T0a (LAB-2690) |
| `20261204_03_trials-issues.md` | the issue list TR-01..TR-44, and what happens to each of the 51 old Scenarios issues (done, moved, retitled, superseded) | LAB-2690 onwards |
| `20261204_04_questions.md` | six questions for the owner, each with a recommendation; all adopted provisionally (D70–D89 § 7) | Trials T0a (LAB-2690) |

**Ids in these files:** TR-xx are placeholder keys from before filing; TR-01..TR-04 are LAB-2690..LAB-2693. Build
phases are always written "Trials T0" to tell them apart from the functional suite's categories (D86).

## Trials T0 status

| Phase | What | Where |
|---|---|---|
| T0a | decision record D70–D89 | `docs/decisions/20261204_02_trials-decisions.md` |
| T0b | these files, and the merged design reference | this folder; `docs/architecture/studio/08_trials.md` |
| T0c | the rename: `OneRoofCore/Trials/`, `oneroof-trials`, `roof trials` (aliases kept), invariants I1–I7 | code |
| T0d | `trials/` layout, `roof trials migrate`, the read-only fallback, Acme migrated, exporters updated | code and `references/acme-2015/trials/` |
| T0k | I5 strict: an undeclared missing recording fails all-mock (declared = `emulator.no_recordings`, a fault, or an expected `no recording` step); Acme r04 declares its real strong-reader gap (LAB-2700) | `Trials/Invariants.swift`; notes `20261205_05_rig-i5-recordings-notes.md` |
| LAB-2646 | warrant-writer recordings keyed by docket content; `tagRequest` removed; Acme's X5 warning gone | `Emulator/CaseRun.swift`, `tools/export-reference.py`; notes `_05` |
| T2a | `trials/rig.yaml`: model, codec, schema, `roof trials rig --pull / --check`; the rig's `today` feeds the document rules (LAB-2705) | `Trials/Rig.swift`, `Trials/RigCLI.swift`, `references/acme-2015/trials/rig.yaml`; notes `_05` |
| T2b | rig workbench on the system map: lanes (sources, clock, the system, cast, stand-ins), place / probe / fault / scenario kinds as theme tokens, PASS / FAIL from the newest stored run, stand-ins with their recorded writes, `trials/rig.layout.json`; the Rig tab is enabled (LAB-2706) | `Trials/RigBoard.swift`, `Trials/RigTokens.swift`, `OneRoofWorkbench/Trials/RigWorkbench*.swift`; notes `20261205_08_t2b-rig-workbench-notes.md` |
| T2c | contract inspector on wires between places: sends / accepts, data class both sides, pins and package, probes, scenarios crossing (stored-run paths) (LAB-2707) | `RigBoard.contract`, `RigWorkbenchPage.swift`; notes `_08` |
| T2d | X11 (recipes in the rig pinned; a draft is flagged, Ship refuses it), every X problem (X1–X12) drawn on rig blocks and wires, the invariants panel I1–I7 (LAB-2708) | `Trials/CrossPlaceX11.swift`, `BuildPlaces/PackageComposer.swift`; notes `_08` |
