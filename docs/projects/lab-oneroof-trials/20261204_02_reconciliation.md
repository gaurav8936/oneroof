# One Roof Trials: what the design asks for, and what is already built

**Status:** ACCEPTED (recorded as D70–D89 in `docs/decisions/20261204_02_trials-decisions.md`) · **Date:** 2026-12-04 · **Workstream:** LAB-ONEROOF-TRIALS (was the Scenarios
work in LAB-ONEROOF-STUDIO, LAB-2527)

> **One line:** About half of Trials already exists under the name "Scenarios": the engine, the Acme suite (13/13), the
> shared cast, faults, path and budget checks, baselines, the CLI, Rehearse, and the cross-place checks (rebasing now).
> What is missing is the place itself, the rig, cast *rules*, a virtual clock, stand-ins for writes, suites with
> triggers, impact, efficacy, coverage, and the real-mode Ship gate. Nine conflicts need a call. Each has a
> recommendation below.

Sources read: `strategy-trials.md`, `design-reference-harness.md` (§ 1–17), the 12 screens and the contact sheet, our
design `20261204_02`, the landed notes `_08`, `_11`, `_12`, `_13`, `_15`, `_17`, the rebasing notes `_16` (H3, worktree
`scenarios-h3`) and `_18` (F7, worktree `v2-f7-inflight-map`), the code in `app/Sources/OneRoofCore/Scenarios/` (14
files, 3,027 lines), `references/acme-2015/scenarios/`, `bin/roof`, the decision record `20261204_01`, and Linear.

---

## 1. Status of every Trials concept

**Key:** **built** = on the live branch (or green in a worktree and landing now, marked *landing*) and does what the
handoff asks · **partly** = the base exists; the gap is named · **new** = nothing yet.

| Concept | Status | What exists | Gap |
|---|---|---|---|
| **Rig** (whole system on one canvas, places as blocks, stand-ins around, contract wires) | **partly** | F7's system map (*landing*, `Graph/SystemMap.swift`): the whole system as one locked graph with intake ids `intake.<step>`, recipe blocks `<recipe>/<block>`, collapsed `recipe:<id>`, data-boundary overlay. X1–X10 check the seams on files (*landing*, H3). | No `rig.yaml`. No lanes for request sources, cast, stand-ins or clock. No contract inspector on a wire between places. No "Pull in from the project" (the map already builds itself from the project, so this is mostly a button). |
| **Scenario** Given / When / Then | **partly** | `Scenario` + `ScenarioCodec`: `request` (given), `people` / `controls` / `faults` (when), `expect` outcome / path / budget (then), `extends`, `traces.source`, ghosts (F4 draft). 13 Acme files. | No `given:` / `when:` / `then:` keys and no plain-words strip. "Then" is written as expectation levels, not probes (see conflict 5). Multi-request stories (`given:` a list, follow-up on the same case) are not supported. |
| **Cast**: first-match rules | **partly** | `scenarios/cast.yaml`: one **default answer per person**, people checked against `team.yaml`; per-scenario `people:` overrides (D47). X8 checks every gate has someone in the cast (*landing*). | No rules with `when` conditions on the case. No "first match wins". No `no_match: fail` (today a person always has a default). |
| **Cast**: timing | **new** | — | `answers_after: 2h` needs the virtual clock. |
| **Cast**: fallback | **partly** | The default answer is a fallback of sorts. | The handoff's fallback is *fail*, never guess. Pause-and-ask-me and Record-my-answers do not exist. |
| **Probe** `routedTo` | **built** | `outcome.decision`, `intents_present`, `recipe`. | The recipe's version (`docket-change-to-action@4`) is not checked. |
| **Probe** `asks` | **built** | `outcome.review {queue, reviewer, escalated}`, `after_people`, `path.passes` on the gate. | Only the probe spelling is missing. |
| **Probe** `writes` | **new** | The emulator's in-memory outbox with idempotency keys (H1, `write_fails`). | Acme has **no write blocks** (H1 and H3 notes: "on Acme no recipe has a write"). Post-gate stages run on a fresh context, so a write cannot see the case's fields (H1 open issue). No stand-in records writes with fields. Write blocks have no file form yet (LAB-2683). |
| **Probe** `never` | **partly** | `path.avoids` (a block or write kind); R1 covers "restricted to hosted". | General conditions (`never: {writes: unmapped}`) are missing. |
| **Probe** `within` | **built** | `budget`: `usd_max`, `seconds_max`, `model_steps_max`, `hosted_calls`. | — |
| **Probe** `tap` | **new** | Trace steps already carry every value (`block_id`, output, mode, decided_by). | A tap that records a named value into the run without asserting. |
| **Expected path** (`expect_path`) | **built** | `path.passes` (an ordered subsequence) + `path.wires` (by id or from/to/when) + `steps` + `rounds_max`. | — |
| **Invariants I1–I5** | **partly** | R1–R6 run on every scenario run (H0, H1). See conflict 1 for the mapping. | I4 "every write at most once" is new as a rule (the outbox enforces it but nothing checks it). I5 is looser than the handoff (a declared `on_missing` miss passes). |
| **Faults** | **partly** | 8 run-only kinds (`Faults.swift`): timeout, error, malformed, empty, missing_recording, slow, register_miss, write_fails. Mock and mixed only (D59). | Missing kinds: *wrong answer* (flip a label), *poisoned document* (inject into an input), *person away* (needs the clock), *two at once* (the list exists; needs a test and a rule). No `safe_means`. No `faults/` folder. No Faults workbench. No nightly run. |
| **Suites**: mode | **partly** | `RunMode` mock / mixed / real; only mock runs (mixed and real print "not yet"). | Several named suites. |
| **Suites**: trigger | **new** | `--changed` is accepted but runs everything (impact is H6). | Every save, a touched part saved, nightly, before Promote. |
| **Suites**: holds | **new** | — | Save as live, Promote, header badge. |
| **Runs** | **partly** | `SuiteRun` / `ScenarioRun` with trace, findings, normalised outcome; `--json`, `--junit`, `--verdict`. | Runs are not stored. There is no run list, no run number, and no project stamp (commit, unsaved diff hash, recordings hash, seed). |
| **Efficacy** | **new** | `ExamRunner.wilson`, `Evals.wilson`. | The four kinds of right, operating numbers, by family, sample-size note. Our D49 forbade rates in Scenarios (conflict 6). |
| **Coverage** | **new** | X5's coverage lines. The design is in our § 22.7.3 (LAB-2563). | Six counters, heat, ranked gaps, Draft. |
| **Impact** | **new** | Baselines + outcome diff (H2) give the "changed" class. `--changed` exists. | Planner (diff → walk → select), the better / worse / changed / same classes, the page, the panel in each place, sweep. |
| **Virtual clock** | **new** | A slow fault adds `ms`; the walk sums step `ms` as minutes. Gate timeouts are not scripted (H1 open issue). | `TrialClock`: gate waits, `timeout.after` / `then`, reminders, deputies, cast timing, "nightly" logic. |
| **Stand-ins** | **new** | The in-memory outbox. | Stand-in systems (tracker, records) that record writes for probes. X12 (below). |
| **Header badge** | **new** | Designed as our "Scenarios n/m" chip (LAB-2560). | Build it as `Trials 12/12 · 40 s ago`. |
| **Save-as-live hold** | **partly** | "Save as live" exists as a check place (ghosts count there, `CanvasCheck.swift`, `GraphFacts.swift`). F3's Designer saves through the codec. | No hold, no release path, no signed acceptance (conflict 7). |
| **Ship gate** | **partly** | `PromotionGate.decide(exams:package:emulator:)` with the D18 text. LAB-2573 planned. | Real mode, N = 3, crossing-change selection, the third gate, the Promote hold. |
| **SANDBOX rail** | **new** | `Place` has `.emulator, .learn` under the line ("LEARN", `Look.swift:90`). | `.trials` between them; the label becomes SANDBOX. |
| **New block kinds** (place, probe, fault, scenario; PASS / FAIL tags; heat) | **new** | F1's `BlockView` has 9 kinds × 5 states and MOCK / token badges; F4 draws fault marks and lit paths; F7 draws tokens and zones. | Four new kinds in `Graph` and `BlockView`. PASS / FAIL tags. Heat tint with a count badge. |
| **Rehearse link** | **built** | F4 (QA): chips are scenarios, lit path, divergence, "Make this a scenario", `roof scenarios rehearse`, `RehearseOverlayModel.load(_:)` as the replay hook. | — |
| **Headless CLI** | **built** | `oneroof-scenarios` / `roof scenarios`: `run`, `accept`, `check` (*landing*), `rehearse`; exit codes 0–4; Woodpecker step; suite C4 reads it. | `impact`, `draft`, `estimate`, mixed and real still print "not yet". The binary is not in the app bundle (LAB-2668). |

**In short:** the engine is built. Every screen is new. The four engine pieces the screens need first are new: cast
rules, the clock, stand-ins with writes, and stored runs.

---

## 2. Conflicts and recommended resolutions

### Conflict 1: check ids (handoff X1–X6 + I1–I5, ours X1–X10 + R1–R6)

**What clashes.** The handoff numbers six cross-place checks and five invariants. We built ten cross-place checks
(30 tests named `test_X4_…`, CLI and JSON output keys) and six system rules. There is also F2's **R0** (the recipe
file's own rules), which sits next to R1–R6 and invites confusion.

**Recommendation.**
- **Keep our X1–X10 as they are.** They are in code, tests, CLI output and CI.
- **Add the handoff's two missing checks as X11 and X12.**
- **Rename R1–R6 to invariants I1–I7.** This uses the handoff's word, which appears on the screens. It frees "R" for
  F2's R0. Keep the handoff's I1–I5 meanings and numbers, then add our two extras as I6 and I7.
- **Code change:** ids in `SystemRules.swift`. JSON keeps a `legacy_id` field for one release, so old reports still
  read.

**Cross-place checks: handoff → One Roof**

| Handoff | Handoff check | One Roof id | Status |
|---|---|---|---|
| X1 | every intent reaches a recipe or a person | **X1** (+ **X2** for restricted intents) | built |
| X2 | every recipe in the rig is pinned; a draft is flagged, Ship refuses it | **X11** (new) | new |
| X3 | every gate and queue has a cast member | **X8** (second half) | built |
| X4 | every write has a stand-in | **X12** (new) | new |
| X5 | every model slot is pinned | **X3** | built |
| X6 | no restricted data has a path to a hosted model | **X7** (static) and **I1** (at run time) | built |
| — | agent type fits its wire | **X4** | built |
| — | every mocked role has recordings for the inputs | **X5** | built |
| — | every exam named by the package exists with a bar | **X6** | built |
| — | every file matches its schema | **X9** | built |
| — | every scenario names things that exist | **X10** | built |

**Invariants: handoff → One Roof**

| New id | Invariant | Was | Change |
|---|---|---|---|
| **I1** | nothing restricted reaches a hosted model | R1 | rename |
| **I2** | a language model's value reaches a write only through a verifier or gate | R2 | rename |
| **I3** | every case ends at a person, a refusal or a finish line, never with no owner | R3 | rename |
| **I4** | every write happens at most once | — | new rule over the stand-ins' write log (the outbox already keys writes) |
| **I5** | no mock answered without a recording | R5 | rename and tighten: in all-mock, an **undeclared** miss fails. Declared misses pass (`emulator.no_recordings`, a fault at that block, or a step the scenario expects as `no recording`), so H2's LAB-2580 declarations stay valid. |
| **I6** | every step says who decided | R6 | rename |
| **I7** | within the recipe's own budget | R4 | rename (the handoff has this only as a `within` probe; ours holds on every case) |

Canvas checks C1–C17 and R0 are unchanged.

### Conflict 2: file layout

**What clashes.**
- The handoff puts everything under `tests/`: `rig.yaml`, `scenarios/S-xx.yaml`, `cast.yaml`, `suites.yaml`,
  `faults/F-xx.yaml`, plus `runs/` (not in git).
- Ours is `scenarios/*.yaml`, `scenarios/cast.yaml`, `scenarios/.baseline/*.json` and an optional
  `scenarios/suite.yaml` (Acme has none). Faults are inline.

**Recommendation: one folder, `trials/`.** Not `tests/`: a system project can hold code with its own `tests/`, and the
One Roof checkout already has `tests/run.sh`. The folder is named after the place; the files inside keep the
handoff's names.

```
trials/
  rig.yaml               # stand-ins, sources, cast bindings, clock, invariants on/off, pins; structure comes from the system map
  rig.layout.json        # positions of the blocks around the system (D67)
  cast.yaml              # people, rules (first match), timing, no_match
  suites.yaml            # defaults (budgets per mode, real runs) + named trial sets (mode, trigger, holds, parallel)
  scenarios/<id>.yaml    # one story
  faults/<id>.yaml       # one fault story: the same schema as a scenario, plus safe_means
  .baseline/<id>.json    # accepted normalised outcomes (dot folder: the loader and manifest skip it, as today)
  .realpass.json         # per scenario: the project hash and date of its last real-mode pass (Ship gate selection)
<app support>/trial-runs/<project id>/<run>.json   # runs, never in git (the handoff's runs/)
```

**Migration with no data loss:**

1. `roof trials migrate` uses `git mv` (history follows).
   - `scenarios/*.yaml` goes to `trials/scenarios/`. A file with `faults:` goes to `trials/faults/` and gains
     `safe_means:`, copied from its `expect`.
   - `cast.yaml` and `.baseline/` move as they are.
   - `suite.yaml`, if present, becomes `suites.yaml` `defaults:`.
2. **Ids do not change.** The baselines are keyed by them, and the H2 diffs and Linear refer to them. The screens'
   short codes (S-03, F-04) become an optional `code:` field that the migration assigns in file order.
3. **The loader reads `trials/` first.** It falls back to `scenarios/` read-only, with an X10 warning ("migrate with
   `roof trials migrate`"), for one release.
4. **The generators follow.** `tools/reference_scenarios.py` and `export-reference.py` write the new paths. `MANIFEST.yaml`
   entries move. The X9 schemas `scenario`, `suite` and `cast` gain `rig` and `suites`. The export must stay byte-identical
   to the committed reference (the H2/H3 proof).
5. **Proof:** after migration, Acme runs 13/13 with 0 changed, against the moved baselines.

**Inline faults stay valid.** A fault story is just a scenario that lives in `faults/`. The model needs no second
fault format.

**Acme growth** (13 → 45 scenarios, a cast with rules, 14 faults): see `20261204_01_trials-plan.md` § 6.

### Conflict 3: decision numbers (handoff D45–D60, ours D45–D69)

**What clashes.** The handoff's D45–D60 reuse numbers that already mean other things (D45 "Scenarios", D49 "no rates",
D59 "faults only in mock").

The suggested **T1–Tn is also taken**:
- D68 made One Roof's functional test categories **T1–T8**;
- the build phases are now **T0–T7**.

A third "T" family would be the same mistake again.

**Recommendation:** continue the project's one decision sequence, **D70–D89**, in a new decision record
`docs/decisions/20261204_02_trials-decisions.md`. The record marks what each new decision supersedes. The handoff's
numbers appear only in a mapping column.

| New | Decision | Handoff | Supersedes / extends ours |
|---|---|---|---|
| D70 | Place **Trials**; group **SANDBOX** (Emulator · Trials · Learn); stories stay "scenarios"; a suite is a "trial set" in UI copy | D45 | supersedes D45 |
| D71 | Check and Build modes; Build is the V2 workbench | D46 | — |
| D72 | One rig per project = the system map plus `trials/rig.yaml` for what surrounds it; contract wires; X1–X12 | D47 | extends H3 |
| D73 | Scenarios are files with Given / When / Then and probes. Probes compile to the three expectation levels; the baseline holds the rest | D48 | extends D48 |
| D74 | Cast rules: first match wins; no match fails; timing on the virtual clock; per-scenario overrides stay | D49 | extends D47 |
| D75 | Virtual clock for gates, timeouts, reminders and schedules | D50 | answers our § 22.16 Q1 |
| D76 | All-mock by default and deterministic; an undeclared missing recording fails (I5) | D51 | restates D46, D51 |
| D77 | **Ship gate in real mode:** only Ship-gate scenarios whose path crosses a change since their last real pass, each run 3×, all 3 agree (owner, 4 Dec) | D52 | supersedes D46's "real required at Ship" for all, and D53's "path by majority" |
| D78 | Invariants I1–I7 hold on every case of every scenario | D53 | renames D54's R1–R6 |
| D79 | Faults are first class with `safe_means`; I3 is always checked; mock and mixed only | D54 | merges ours D59 |
| D80 | **Efficacy:** four kinds of right with n and Wilson 95% intervals; says when it cannot tell; no LLM judging | D55 | **supersedes D49's "no rates or intervals in Scenarios"** |
| D81 | Impact shows before save, in the place of the change, and in full in Trials | D56 | — |
| D82 | **Hard Save-as-live hold** while a must-pass trial set crossing the change fails, until fixed or accepted with a signed note (owner, 4 Dec) | D57 | — |
| D83 | Coverage counts the system graph; gaps come with drafted scenarios; never a bar | D58 | restates ours D58 |
| D84 | Trials never writes to a real system; every write has a stand-in (X12) | D59 | — |
| D85 | Two ways out of a failure. Accepting needs **one signature**, and two only once a second person joins (owner, 4 Dec) | D60 | — |
| D86 | Ids: invariants I1–I7, cross-place X1–X12, phases T0–T7 (always written "Trials T3" in titles) | — | extends D68 |
| D87 | Files live in `trials/` (conflict 2) | — | supersedes § 22.5.1 |
| D88 | Names in code and CLI (conflict 4) | — | supersedes D56's names |
| D89 | Accepting writes a baseline or edits a probe; it is signed by a team id, never a real name in a public repo (conflict 7) | — | amends the H2 choice "accepting never edits an expectation" |

**Kept as they are:** D47 (shared cast), D50 (Rehearse reads scenarios), D51 (fresh engine per scenario), D52
(cassettes), D55 (Ship gate, mocks never promote), D56 (headless CLI), D57 (redaction), D60 (schemas), and D61–D69.

**The phase and category T clash.** Test categories (D68, still printed as C1–C8 by `suite.py`, so not applied yet)
and Trials phases both use T. Recommendation: keep both, and always write the qualifier ("suite T4", "Trials T4").

### Conflict 4: names in code and CLI

**Recommendation: rename what people see now; rename what code sees once, in one commit; keep aliases.**

| Today | Becomes | Alias kept |
|---|---|---|
| `roof scenarios …` | `roof trials …` | `roof scenarios` forwards for good (it costs one `case` line; scripts and the Woodpecker step keep working) |
| executable `oneroof-scenarios` | `oneroof-trials` | `oneroof-scenarios` stays as a product built from the same `main` until M3, then removed; the Woodpecker step and `suite.py` C4 switch in T0 |
| `OneRoofCore/Scenarios/` | `OneRoofCore/Trials/` | none: `git mv` in one commit |
| `ScenariosCLI`, `SystemRules`, `SystemRule` | `TrialsCLI`, `Invariants`, `Invariant` | — |
| `Scenario`, `ScenarioRunner`, `ScenarioRun`, `ScenarioCodec`, `Rehearse*` | **unchanged** (stories stay scenarios) | — |
| `SuiteRun`, `suite` in code | unchanged (handoff § 7.3: keep `suite` in code) | — |
| `Place` (none yet) | `Place.trials` | — |
| env `ONEROOF_SCENARIOS_BIN`, `ONEROOF_SCENARIO_DUMP` | `ONEROOF_TRIALS_BIN`, `ONEROOF_TRIAL_DUMP` | the old names are read too |
| JSON report keys (`scenarios`, `results`) | unchanged; add `"tool": "oneroof-trials"` | — |

**When:** after H3 (LAB-2554..2557) and F7 (LAB-2628/2629) land. They both edit files in `Scenarios/` and the
workbench. Doing the move while two lanes rebase would force three-way rebases. The move is mechanical, so it goes
first in T0, with no other lane editing `Scenarios/`.

### Conflict 5: the probe model vs our expectation levels and baselines

**They fit together; they are not rivals.**

- **Probes** are the authoring language (what a designer pins on the canvas).
- **Expectation levels** are how the runner checks them. Each probe compiles to one or more level entries.
- **The baseline** holds everything no probe states.

The file keeps both spellings. `then:` (probes) is new and preferred; `expect:` still loads; the codec writes `then:`
for new scenarios.

| Probe | Compiles to | New work |
|---|---|---|
| `routed_to: {intent, recipe@v}` | `outcome.intents_present`, `outcome.recipe` | the version check |
| `asks: gate.general_counsel` | `path.passes` (the gate) + `outcome.review` | none |
| `writes: {system, count, fields, after}` | a new `outcome.writes` entry, read from the stand-in's write log | stand-ins, write blocks, post-gate context |
| `never: {…}` | `path.avoids` for blocks; a condition over the write log or the trace for the rest | the general form |
| `within: {seconds, dollars, model_calls}` | `budget` | none |
| `tap: block.output` | a recorded value in the run; no finding | small |
| `expect_path: [...]` | `path.passes` + `path.wires` | none |

**How results line up with Impact's classes:**

| Probes | Baseline | Our result | Impact class (vs the last run) |
|---|---|---|---|
| hold | equal | pass | same |
| hold | differs | **changed** | changed |
| broke now, held before | — | fail | worse |
| hold now, broke before | — | pass / changed | better |

**Efficacy reads probes, not baselines:**
- right outcome = the `writes` and `asks` probes;
- right path = `routed_to` + path probes;
- safe = invariants;
- safe under faults = fault stories that end at a person or a refusal, plus their `safe_means`.

**Real mode compares probes and invariants only, never the baseline.** Baselines are mock outcomes; real answers
legitimately vary in text and hash. This is how D77's "all 3 agree" stays meaningful: agree on every probe and every
invariant.

### Conflict 6: rates in Trials (our D49) vs efficacy (handoff D55)

**What clashes.** D49 says "no rates or intervals in Scenarios". The handoff's Efficacy page is built on rates with
intervals.

**Recommendation:** supersede D49 with D80, and keep D49's real point. The two places stay distinct:
- **Per scenario,** Trials stays deterministic pass/fail, with no LLM judging.
- **Per trial set,** it reports rates with n and a Wilson interval, using the same `wilson` code Evals uses.
- **Evals** still owns the quality of one part's output over hundreds of items.

### Conflict 7: what "accept" means, and whose name signs it

**What clashes.**
- Our H2 rule: accepting writes a baseline and **never edits an expectation**.
- The handoff: accepting **updates the scenario's expectation, signed**.
- H2's `--by` deliberately defaults to `roof scenarios accept` and never a user name, because Acme sits in a public
  repo that `release-check` scans for names.

**Recommendation (D89): two acts, both one click, both signed, both counted** in the strategy's "accepted without a
fix" measure.
1. **Accept the differences.** No probe broke, but the outcome changed. This writes `.baseline/<id>.json`, as today.
   The Impact page's "Save and accept 3 differences" does this as part of the save.
2. **Accept new behaviour.** A probe broke and the expectation is wrong. This edits that probe in the scenario file and
   appends an `accepted:` entry (`by`, `at`, `note`, `run`, `was`). The diff shows in the PR.
   - The rule becomes "accepting never edits an expectation *silently*".

**The signature is a team id** from `team.yaml` (for example `owner`, `rev-acme-gc-reg`), never a free-text name. In a
private project the team card can map that id to a person. In Acme the signer is a role id. One signature is enough;
`suites.yaml` gets `accept: {signatures: 1}`, so two can be switched on when a second person joins (D85).

### Conflict 8: "Smoke" means two things

**What clashes.**
- Our § 22.10.4 "smoke" is the post-deploy list run against staging (`safe_on`, `install.smoke`).
- The handoff's **Smoke** is the 12-sample trial set run on every save.

**Recommendation:**
- The handoff's meaning wins inside Trials.
- The deploy list becomes `deploy_smoke` (manifest `install.smoke` as scenario ids, LAB-2574). That work is outside
  M1–M3: the strategy says no production monitoring, and staging is One Roof's own runtime, so it is parked for later.

### Conflict 9: the handoff's example data vs the files

**What clashes.** The screens use S-07 "newsletter mentions GO 166", S-19 "40-page filing", F-04 "warrant writer
down", and 29/31. These are EXAMPLE DATA. Our gap 8 showed what happens when a design's sample labels disagree with
the files (LAB-2579).

**Recommendation:**
- Acme's 45 stories are built from real Acme requests, eval items and intake examples, with recordings derived from
  acme-lab, never invented (the LAB-2645 method).
- Every proof line in the plan names the real file.
- The screens' names are kept where an honest scenario fits (a near-miss newsletter is a real intake example family),
  and changed where none does.
- F-04 is a proof on a **copy** with the writer's error wire removed, unless Acme really has that hole.

---

## 3. Smaller differences, settled here

- **Mode names.** Files keep `mock | mixed | real`; `all-mock` is accepted as an alias. UI copy says "all-mock".
- **The rig is not a second graph.** Structure comes from F7's locked system map (D63). `rig.yaml` holds only what
  surrounds it, so the rig cannot drift from the project.
- **Header badge states.** Merge ours and the handoff's:
  - green `Trials 12/12 · 40 s ago`;
  - amber `· 1 changed`;
  - red when a relevant must-pass run failed;
  - grey `stale` when files changed and on-save is off.
- **Divergence.** Use F4's divergence finder (`Rehearsal.swift`), not a second one. The handoff's `Divergence finder`
  is the same thing.
- **Parallelism.** The handoff says 4 at a time. Ours is `concurrentPerform` over all scenarios (about 0.04 s each).
  `suites.yaml parallel:` caps it, with a default of the core count minus one.
- **Isolation.** The handoff's "fresh case store and fresh stand-ins per scenario" is our D51 (`stateDir: nil`).
  Stand-ins are per engine.
- **Run stamp.** Our `SuiteRun.projectHash` covers saved files. Add the unsaved diff hash, the recordings set hash and
  the seed (handoff § 6).
- **Skipped.** H2 counts skipped as "not passed" in the summary but not in the exit code. The Ship gate must count
  skipped as not passed (H2 open issue 6). That is settled in T7.
