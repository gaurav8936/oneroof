# One Roof studio V2: building with blocks — project folder

**Status:** ACTIVE · **Date:** 2026-12-04 · **Workstream:** LAB-ONEROOF-STUDIO (Linear milestones "V2 · Building with blocks" and "V2 · F9–F15 · Comprehensive")

> **One line:** Research, gap analysis and the Scenarios (system test) design that extend the V2 design reference into a build plan F0a–F15 plus H0–H8.

The V2 design reference itself lives with the owner's design handoff (`design/handoffs/20261204_redesign_v2/`, not in git). These files extend it.

| File | What it is | Linear |
|---|---|---|
| `20261204_02_scenarios-system-test-design.md` | § 22 draft: the Scenarios place (end-to-end system test): scenarios as files, cast, rules R1–R6, cross-place checks X1–X10, baselines, faults, CLI, Ship gate, staging smoke, H0–H8 | LAB-2527 (sub-issues LAB-2532–2581) |
| `20261204_03_scenarios-issues.md` | the issue list behind LAB-2532–2581 (SCN ids map 1:1 in each issue's body) | — |
| `20261204_04_v2-gap-analysis.md` | coverage of the blueprint's 85 capabilities (37 drag-and-drop, 27 partial, 21 missing), settings to turn into drag and drop, V1 vs V2 screens, answers to § 18, extensions | LAB-2529, LAB-2530 |
| `20261204_05_swiftui-canvas-research.md` | build vs adopt (build; libraries checked 2026-12-04), canvas architecture, layout, code to reuse | LAB-2529 |
| `20261204_06_v2-build-plan-refined.md` | phases F0a–F15 with proofs, sizes, and the issue list | F0a LAB-2582, F4a LAB-2583, items LAB-2584–2644, phases LAB-2518–2526 |

**Numbering to fix when this lands in the design reference:** the Scenarios draft uses D45–D60 and the gap analysis proposes D45–D51 for the § 18 answers; renumber the § 18 answers to D61–D67. Canvas checks C1–C17 vs test categories C1–C8 clash (LAB-2536).
**Correction:** the GO 166 docket where the guard overrules the matcher is sample r01, not 03 (LAB-2579).
**Trials (4 Dec):** the Scenarios work continues as One Roof Trials in LAB-ONEROOF-TRIALS. Its plan is in
`docs/projects/lab-oneroof-trials/`, its design reference in `docs/architecture/studio/08_trials.md` (which supersedes
`20261204_02`), and its decisions D70–D89 in `docs/decisions/20261204_02_trials-decisions.md`.
