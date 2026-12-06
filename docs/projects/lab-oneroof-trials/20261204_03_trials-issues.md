# One Roof Trials: Linear issues and migration

**Status:** PROPOSAL, filing in progress (TR-01..TR-04 are LAB-2690..LAB-2693; Linear is the source of truth) · **Date:** 2026-12-04 · **Workstream:** LAB-ONEROOF-TRIALS

> **One line:** 43 new issues across M1–M3, filed as `[Claude] Trials T<n><x> · …` in LAB-ONEROOF-TRIALS. Of the 51
> old Scenarios issues, 19 move (6 as is, 13 retitled), 4 are superseded, and the 28 that are done or landing stay in
> LAB-ONEROOF-STUDIO as history with a comment.

**How to read it**
- Keys `TR-xx` are placeholders until filed. The depends-on column uses them, plus real LAB keys.
- Titles follow the house form: `[Claude] Trials T0b · …`, with the Agent label.
- Every issue body carries **Seen · Owner ask · Expected · Done when** and links `20261204_01_trials-plan.md` § 2.
- Filing command (the workspace Linear helper): `new-issue LAB-ONEROOF-TRIALS --title "…" --type … --milestone "M1 · See the whole (T0–T2: engine, place, rig)"`.

---

## 1. New issues

### M1 · See the whole (T0–T2)

| Key | Title | Type | Done when | Depends on |
|---|---|---|---|---|
| TR-01 | Trials T0a · Decision record D70–D89 (Trials, SANDBOX, ids I1–I7 / X1–X12, `trials/` layout, names, signed accept) | Decision | `docs/decisions/20261204_02_trials-decisions.md` accepted by the owner; D45, D46 (Ship part), D49 and D53 (path majority) marked superseded in the old record | — |
| TR-02 | Trials T0b · Merge the Trials design into the docs: `design-reference-harness.md` → the repo's design references, with our § 22 folded in and the conflicts resolved | Task | one design reference for Trials in `docs/`; § 22 marked superseded; `doc-check.sh` clean | TR-01 |
| TR-03 | Trials T0c · Rename: `OneRoofCore/Trials/`, `oneroof-trials`, `roof trials` (aliases `oneroof-scenarios`, `roof scenarios`), R1–R6 → I1–I7, env names, Woodpecker step, suite C4 | Task | one `git mv` commit; full `swift test` green; `roof scenarios run` and `roof trials run` both 13/13; the JSON carries `legacy_id` for rules | TR-01; LAB-2554..2557 (H3) and LAB-2628/2629 (F7) landed |
| TR-04 | Trials T0d · `trials/` layout + `roof trials migrate` (git mv, faults to `faults/`, `suite.yaml` → `suites.yaml`, `code:` short ids) + read-only fallback to `scenarios/` + exporters | Task | Acme migrated: 13/13 with 0 changed against moved baselines; `export-reference.py` byte-identical; the X10 warning on a legacy layout | TR-03 |
| TR-05 | Trials T0e · Probes: `given` / `when` / `then` with `routed_to`, `asks`, `writes`, `never`, `within`, `tap`, `expect_path`, compiled to the expectation levels; `expect:` still loads | Deliverable | `ProbeTests`: one pass and one fail test per probe; r01–r12 rewritten with probes give the same normalised outcomes | TR-03 |
| TR-06 | Trials T0f · Cast rules: `rules: [{when, answer}]`, first match wins, `no_match: fail`, `plays:`, `answers_after`; per-scenario overrides kept | Deliverable | `CastRuleTests`: no-match fails naming the person and the fields read; first match beats later rules; X8 and X10 read the rules | TR-03 |
| TR-07 | Trials T0g · Spike: every wall-clock read in the emulator (`Date()` in GraphWalk, CaseRun, decide, Recordings) and where a `TrialClock` plugs in | Spike | a list with file:line and a one-page design; no product code | TR-03 |
| TR-08 | Trials T0h · Virtual clock `TrialClock`: gate waits, gate `timeout.after` / `then`, reminders, deputies, cast timing | Deliverable | `TrialClockTests`: "answers after 2 h" in < 50 ms of wall time with `+2h` in the trace; a gate timeout takes its `then` path; determinism holds with clock times in the outcome | TR-07, TR-06 |
| TR-09 | Trials T0i · Stand-ins and writes: stand-in systems record writes (system, fields, key, after); post-gate stages carry the case's fields; invariant I4 (at most once) | Deliverable | `StandInTests`; a recipe copy that writes twice fails I4; r01's tracker write probe holds | TR-05; LAB-2683 (write blocks get a file form) |
| TR-10 | Trials T0j · Acme post-gate writes: approved → compliance tracker (docket), records (document-to-record), via the exporter | Task | Acme recipes write through stand-ins; `oneroof-check` clean; the export byte-identical; outcomes before the gate unchanged (baselines re-accepted once, with a note) | TR-09 |
| TR-11 | Trials T0k · I5 strict: an undeclared missing recording fails all-mock (declared = `no_recordings`, a fault, or an expected `no recording` step) | Task | `InvariantTests`: hiding a matcher row fails; declaring it passes; Acme 13/13 | TR-03 |
| TR-12 | Trials T0l · Stored runs: `<app support>/trial-runs/<project>/<n>.json` with trigger, commit, unsaved-diff hash, recordings hash, seed; `roof trials runs` lists them | Deliverable | two runs of the same project give the same stamps except the run number and time; the list shows the newest first | TR-03 |
| TR-13 | Trials T1a · Rail: SANDBOX group, `Place.trials` between Emulator and Learn, flask icon; Trials shell with Check \| Build and ten tabs; the "exams / trials / rehearse" sentence on every page | Deliverable | C7 renders Trials in both looks; ⌘1/⌘2 switch modes; unbuilt tabs name their phase | TR-03; F3 place shell |
| TR-14 | Trials T1b · Overview: broken-by-a-change banner, tiles (counts now; intervals and faults later), map coloured by the last run, trial-set table, "Where to look next" | Deliverable | opens from a stored run in ≤ 300 ms; the banner names the change and the scenarios it broke | TR-13, TR-12; F7 |
| TR-15 | Trials T1d · Acme example data in the Trials screens matches the files (stories named from real requests) | Task | each screen value used in a proof traces to a file; the handoff screens annotated where a name changed | TR-01 |
| TR-16 | Trials T2a · `trials/rig.yaml` model, codec and schema; Pull in from the project | Deliverable | Acme's rig is written by Pull in from the project and reads back equal; X9 validates it | TR-04; F7 |
| TR-17 | Trials T2b · Rig workbench on the system map: lanes for cast, stand-ins, sources and clock; new block kinds place / probe / fault / scenario; PASS / FAIL tags | Deliverable | snapshot tests in both looks; map structure stays locked; rig blocks are editable and saved to `rig.yaml` / `rig.layout.json` | TR-16; F1, F7 |
| TR-18 | Trials T2c · Contract inspector on wires between places (sends / accepts, data class both sides, pins and package, probes, scenarios crossing) | Deliverable | the Intake → docket wire shows the values the Acme files hold; a type mismatch shows red with X4's message | TR-17; H3 |
| TR-19 | Trials T2d · X11 (recipes in the rig pinned; a draft is flagged, Ship refuses) and X12 (every write has a stand-in); every X problem drawn on rig blocks and wires; invariants panel | Deliverable | `CrossPlaceCheckTests` gain X11 and X12 pass/fail tests; a draft recipe is flagged; X1–X12 ≤ 50 ms on Acme | TR-16, TR-09; H3 |
| TR-20 | Trials T2g · Cast page: cards, draggable rules, timing, Script / Pause and ask me / Record my answers, gap callout | Deliverable | recording two answers at a paused gate writes two rules; Pause is refused in CLI and CI with a clear message; the gap callout lists rules no scenario uses | TR-06, TR-17 |
| TR-21 | Trials T2h · Acme M1 content: `rig.yaml`, cast with rules for General Counsel, compliance desk, deputy GC and an away person, the 13 stories with probes | Task | Acme opens in Trials with a clean rig and 13/13; the export byte-identical | TR-16, TR-06, TR-05 |

### M2 · Know what a change does (T3–T5)

| Key | Title | Type | Done when | Depends on |
|---|---|---|---|---|
| TR-22 | Trials T3a · `trials/suites.yaml`: defaults (budgets per mode, real runs, `accept.signatures`) and named trial sets (selector, mode, trigger, parallel, holds) | Deliverable | schema and codec; Acme's four sets load; X10 flags an unknown scenario in a set | TR-04 |
| TR-23 | Trials T3b · Suites page: columns of scenario cards, drag between sets, the trigger → set → hold graph | Deliverable | dragging a card writes `suites.yaml`; the graph matches the file | TR-22, TR-17 |
| TR-24 | Trials T3d · Header badge in every place: `Trials n/m · t ago`, green / amber changed / red / grey stale, links to the run | Deliverable | turns red ≤ 2 s after a breaking save; idle CPU ≤ 0.1% of a core (measured) | TR-12, LAB-2567 |
| TR-25 | Trials T3e · Hard Save-as-live hold in every Build place; released by a passing re-run or a signed acceptance; Save draft never held | Deliverable | Factory's Save as live is refused with the failing list; allowed after a signed accept or a fix; Intake joins when F5 lands | TR-24; F3 |
| TR-26 | Trials T3f · Signed acceptance: accept the differences (baseline) and accept new behaviour (edits the probe, appends `accepted:`); signer = a `team.yaml` id; history; "accepted without a fix" counter | Deliverable | `roof trials accept --behaviour ID --by owner --note …` edits only that probe; a free-text name is refused; Runs shows the history | TR-05, TR-22 |
| TR-27 | Trials T3g · Acme growth to 31: 8 intake routing and near-miss stories, 6 cast variants, 3 writes and budget, 2 multi-request | Task | Regression 31/31 in mock, or each failure is filed as a Bug with its finding; all recordings derived, none invented | TR-21, TR-09, LAB-2646 |
| TR-28 | Trials T0m · Multi-request stories: `given:` as a list, follow-ups on the same case, the `seen` duplicate check in play | Deliverable | the invoice-then-bank-change story passes; the duplicate check fires where it should | TR-05 |
| TR-29 | Trials T4b · Impact page: change card, reach, net effect with the honest reading, travel graph with ± badges, before / after table, revert / try / save-and-accept | Deliverable | the threshold change on Acme shows better / worse / same equal to a hand run before and after | LAB-2566, TR-26 |
| TR-30 | Trials T4c · `ImpactPanel` in the run bar of every Build place while a change is pending (Factory first, Intake on F5) | Deliverable | the panel appears ≤ 2 s after an unsaved edit in Factory for ≤ 10 stories | TR-29; F3 |
| TR-31 | Trials T4d · Sweep a numeric setting: Regression re-run at neighbouring values via a per-run `controls:` override; CLI `roof trials impact --sweep KEY=a..b` | Deliverable | 6 values give 6 stored runs and 6 columns in ≤ 30 s on Acme; labelled "a direction, not a proof" | TR-29 |
| TR-32 | Trials T5a · Efficacy core: four kinds of right with n and Wilson 95%, bar on the interval, sample-size note, synthetic apart, by family, operating numbers | Deliverable | numbers on Regression equal a hand count from the run JSON (a test); 29/31 gives [0.79, 0.98] like `Evals.wilson` | TR-12, TR-22 |
| TR-33 | Trials T5b · Efficacy page (tiles, interval bars, by run, by family, cost against right outcome with the all-mock point; real points from T7) | Deliverable | snapshot tests in both looks; says "cannot tell" when intervals overlap | TR-32 |
| TR-34 | Trials T5e · Fidelity per mocked slot: share of calls answered by content-keyed, current recordings (request-keyed = low) | Deliverable | Acme shows the warrant writer as low fidelity until LAB-2646 is fixed, then high | TR-32 |
| TR-35 | Trials T5f · Acme M2 content: Smoke and Regression sets; Overview tiles live | Task | Smoke 12/12 on every save; impact on the threshold change shows at least one better and one worse story | TR-27, TR-22 |

### M3 · Prove it is safe to ship (T6–T7)

| Key | Title | Type | Done when | Depends on |
|---|---|---|---|---|
| TR-36 | Trials T6a · New fault kinds `wrong_answer`, `poisoned_document`, `person_away` (on the clock), two at once; `safe_means:` on every fault story | Deliverable | `FaultInjectorTests` adds one pass and one fail test per new kind; I3 is checked on every fault story | TR-08, TR-09 |
| TR-37 | Trials T6b · Faults workbench: drag a fault onto a block, safe means, results table, one-at-a-time / two-at-once | Deliverable | the writer-down fault on a docket copy without its error wire reports unsafe (no owner), and C9 flags the same output | TR-36, TR-17 |
| TR-38 | Trials T6c · Nightly trial set at 02:00 as a One Roof loop (shadowed 3 nights first), feeding the badge and Overview | Deliverable | 3 clean shadow nights logged; then posts the result; never holds a save | TR-36, TR-24 |
| TR-39 | Trials T6d · Acme's 14 fault stories in `trials/faults/` | Task | all 14 run; each result is recorded; any unsafe result is a filed Bug, never an edited expectation | TR-36 |
| TR-40 | Trials T7b · Mixed mode: chosen slots real (local file, command, hosted where allowed), the rest mock; replay from cassette | Deliverable | a mixed run with a local matcher replays byte-identically from its cassette | LAB-2568, LAB-2569 |
| TR-41 | Trials T7e · Last real pass and crossing-change selection: `trials/.realpass.json`; the Ship gate runs only Ship-gate stories crossing changes since their last real pass, plus never-passed ones | Deliverable | after a fix to one recipe, only the stories crossing it are selected (listed, and match a hand walk); X1–X12 and the invariants always run | TR-12, LAB-2566 |
| TR-42 | Trials T7g · Real-mode cost on Efficacy: real points on cost against right outcome; cost a case from real runs | Task | the Efficacy chart shows the all-mock and real points from stored runs | TR-33, LAB-2570 |
| TR-43 | Trials T7h · Skipped counts as not passed at the Ship gate (H2 open issue 6) | Task | a Ship-gate story skipped for budget or mode holds Promote, with the reason | LAB-2573 |
| TR-44 | Trials T7i · Acme M3: Ship-gate set (Regression 31 + X1–X12 + invariants, real, 3×); a documented real run with cost | Task | one real Ship-gate run on Acme within its estimate; results and dollars written in the notes | LAB-2573, TR-41 |

---

## 2. Migration of the old Scenarios issues (LAB-2527, LAB-2532–LAB-2581)

**Key**
- **done:** stays in LAB-ONEROOF-STUDIO as history. Comment: "Built as part of Scenarios; continues as One Roof Trials
  in LAB-ONEROOF-TRIALS (see reconciliation)." Issues in QA stay in QA there until the owner checks them.
- **move:** to LAB-ONEROOF-TRIALS with the title unchanged.
- **move + retitle:** moved, with the new title shown.
- **superseded:** closed as Canceled, with a comment naming the new issue.
- Moved issues take the milestone shown. "Later" means the TRIALS backlog with no milestone.

| Old | Old title (short) | State now | Verdict | New title / replaced by | Milestone |
|---|---|---|---|---|---|
| LAB-2527 | V2 · Harness: end-to-end system test place | In Progress | **done** (closes when H3 lands) | comment: "Continues as LAB-ONEROOF-TRIALS" | — |
| LAB-2532 | D1 · Name the place: Scenarios | Shipped | **done** | comment: superseded by D70 (Trials, SANDBOX) | — |
| LAB-2533 | D2 · Running cadence | Shipped | **done** | comment: the Ship part is superseded by D77 | — |
| LAB-2534 | D3 · Shared cast | Shipped | **done** | comment: extended by D74 (rules) | — |
| LAB-2535 | D4 · Real mode N = 3, path by majority | Shipped | **done** | comment: superseded by D77 (all 3 agree) | — |
| LAB-2536 | D5 · Check-id collision | Shipped | **done** | comment: extended by D86 (I1–I7, X1–X12) | — |
| LAB-2537 | S1 · CaseRun walks transitions | QA | **done** | — | — |
| LAB-2538 | S2 · Determinism audit | QA | **done** | — | — |
| LAB-2539 | S3 · `oneroof-scenarios` on Linux | Backlog | **move + retitle** | Trials · `oneroof-trials` on Linux (spike) | Later |
| LAB-2540 | H0a · Scenario core and codec | QA | **done** | — | — |
| LAB-2541 | H0b · EmulatorTarget + runner | QA | **done** | — | — |
| LAB-2542 | H0c · Generate the Acme suite | QA | **done** | — | — |
| LAB-2543 | H0d · Rules R3 R5 R6 + NormalisedOutcome | QA | **done** | — | — |
| LAB-2544 | H1a · CaseRun records transitions | QA | **done** | — | — |
| LAB-2545 | H1b · `decide()` continues after a gate | QA | **done** | — | — |
| LAB-2546 | H1c · Path and budget levels | QA | **done** | — | — |
| LAB-2547 | H1d · Scripted people + cast | QA | **done** | — | — |
| LAB-2548 | H1e · Rules R1 R2 R4 | QA | **done** | — | — |
| LAB-2549 | H1f · Faults (8 kinds) | QA | **done** | — | — |
| LAB-2550 | H2a · `oneroof-scenarios` + `roof scenarios` | QA | **done** | — | — |
| LAB-2551 | H2b · JSON, JUnit, verdict | QA | **done** | — | — |
| LAB-2552 | H2c · Baselines, *changed*, accept | QA | **done** | — | — |
| LAB-2553 | H2d · Woodpecker step + suite C4 | QA | **done** | — | — |
| LAB-2554 | H3a · Cross-place checks | In Progress (landing) | **done** on landing | — | — |
| LAB-2555 | H3b · X3 model pins | In Progress (landing) | **done** on landing | — | — |
| LAB-2556 | H3c · X9 schemas | In Progress (landing) | **done** on landing | — | — |
| LAB-2557 | H3d · X4 agent type vs wire | In Progress (landing) | **done** on landing | — | — |
| LAB-2558 | H4a · `Place.scenarios` on the rail + ScenariosPage | Backlog | **move + retitle** | Trials T1a · Rail: SANDBOX, `Place.trials`, the Trials shell | M1 (replaces TR-13: file TR-13's body into it) |
| LAB-2559 | H4b · Item view: last runs, outcome diff, Accept | Backlog | **move + retitle** | Trials T1c · Runs page: run list, scenario grid, failed table, run facts, outcome diff | M1 |
| LAB-2560 | H4c · Header chip | Backlog | **superseded** | by TR-24 (Trials T3d · Header badge) | — |
| LAB-2561 | H4d · Replay on the system map + Open in Build | Backlog | **move + retitle** | Trials T1d · Failure replayed: expected vs actual on the map, divergence step, what the block saw, probes, two ways out | M1 |
| LAB-2562 | H5a · ScenarioWorkbench | Backlog | **move + retitle** | Trials T2e · Scenario workbench: Given/When/Then strip, path and probe bands, probe inspector | M1 |
| LAB-2563 | H5b · Coverage overlay + holes strip | Backlog | **move + retitle** | Trials T5c · Coverage: six counters, heat on the map, gaps ranked by risk | M2 |
| LAB-2564 | H5c · Draft a scenario on a hole; intake examples; New System Q6 | Backlog | **move + retitle** | Trials T5d · Draft from a gap, from an Intake example (one click), from New System answer 6 | M2 |
| LAB-2565 | H5d · Rehearse reads scenarios + Make this a scenario | QA | **done** | — | — |
| LAB-2566 | H6a · `Impact` from codecs | Backlog | **move + retitle** | Trials T4a · Impact planner: diff → walk → select → better / worse / changed / same | M2 |
| LAB-2567 | H6b · ScenarioStore on-save + run-bar line | Backlog | **move + retitle** | Trials T3c · TrialStore: on-save runs of only what the change touches | M2 |
| LAB-2568 | H7a · Cassette sink | Backlog | **move** | — | M3 |
| LAB-2569 | H7b · Plug-in acceptance (fixtures) | Backlog | **move** | — | M3 |
| LAB-2570 | H7c · Real mode N-run, *unsteady* | Backlog | **move + retitle** | Trials T7c · Real mode: 3 runs, all must agree on every probe and invariant, *unsteady* holds Promote | M3 |
| LAB-2571 | H7d · Suite budgets: estimate, hard stop, exit 3 | Backlog | **move** | — | M3 |
| LAB-2572 | H7e · Failed real case → redacted scenario | Backlog | **move** | — (scope per `20261204_04_questions.md` Q1) | Later |
| LAB-2573 | H8a · Ship: Scenarios gate | Backlog | **move + retitle** | Trials T7f · Ship gate: third gate in `PromotionGate` and the package composer, manifest `trials:`, Promote hold | M3 |
| LAB-2574 | H8b · ConnectedTarget + post-deploy smoke | Backlog | **move + retitle** | Trials · Deploy smoke: `ConnectedTarget`, `deploy_smoke` ids after a deploy (outside M1–M3) | Later |
| LAB-2575 | H8c · Runtime answers vs X9 schemas | Backlog | **move** | — | Later |
| LAB-2576 | H8d · Ninth recipe type *Fix until scenarios pass* | Backlog | **move + retitle** | Trials T7j · Ninth recipe type "Fix until the trials pass" (checker = `roof trials run --verdict`) | M3 (per Q2) |
| LAB-2577 | H8e · Canary | Backlog | **move** | — | Later |
| LAB-2578 | T1 · Land § 22 in design-reference-v2 | Backlog | **superseded** | by TR-02 (merge the Trials design) | — |
| LAB-2579 | T2 · Fix example data vs files | Backlog | **superseded** | by TR-15 (Acme example data in the Trials screens) | — |
| LAB-2580 | T3 · Declare empty recordings | QA | **done** | (done-when met by H3's X5) | — |
| LAB-2581 | T4 · Draw the Scenarios screens | Backlog | **superseded** | by the owner's handoff screens (`screens-harness/`, 12 boards); comment links them | — |

**Counts (51 issues: LAB-2527 plus the 50 sub-issues):**
- done: 28 (2527, 2532–2538, 2540–2557, 2565, 2580);
- move as is: 6 (2568, 2569, 2571, 2572, 2575, 2577);
- move + retitle: 13 (2539, 2558, 2559, 2561, 2562, 2563, 2564, 2566, 2567, 2570, 2573, 2574, 2576);
- superseded: 4 (2560, 2578, 2579, 2581).

**Related issues outside the range, which should follow:**
- **LAB-2646** (warrant-writer content keys, Bug): **move** to TRIALS, M1. It blocks Acme growth (TR-27) and fidelity
  (TR-34).
- **LAB-2668** (bundle the binary, verify the Woodpecker JUnit view): **move + retitle** to "Trials T0n · Bundle
  `oneroof-trials` in the app; verify the Woodpecker JUnit view on the first push", M1.
- **LAB-2687** (F4 leftovers: intake steps on the canvas, drafts loosen expectations): stays in STUDIO. TR-14 and
  LAB-2564 list it as a dependency.
- **LAB-2683** (F3 leftovers, incl. write blocks with a file form): stays in STUDIO. TR-09 depends on it; split the
  write-block piece out as its own sub-issue so it can be scheduled first.

**After moving:** the new numbering means two new issues fold into moved ones. TR-13's body goes into LAB-2558, and
the issue moved from LAB-2567 is the TrialStore TR-24 depends on. **File 43 new issues**: TR-01..TR-44 except TR-13.
