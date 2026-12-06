# Trials: the place, the ids, the files and the names (D70–D97)

**Status:** ACCEPTED (the six provisional answers accepted by the owner, 5 Dec; D90–D97 added, § 9) · **Date:** 2026-12-04, amended 2026-12-05 · **Workstream:** LAB-ONEROOF-TRIALS
(Trials T0a, LAB-2690; owner decisions LAB-2805)

> **One line:** The system test built as "Scenarios" becomes the place **Trials** in a new **SANDBOX** group (Emulator ·
> Trials · Learn). Invariants are I1–I7 and cross-place checks X1–X12. The files live in `trials/`. The command is
> `roof trials`, and `roof scenarios` stays as a permanent alias. Accepting a result takes one signature, by a
> `team.yaml` id. These decisions continue the project's one sequence as D70–D89, and the owner's 5 Dec answers add
> D90–D97 (§ 9).

The owner decided four things on 4 Dec 2026: the name Trials with the group SANDBOX, a hard Save-as-live hold, the
Ship-gate rule (scenarios that cross changes since their last real pass, 3 runs each, all 3 agree) and one signature
to accept a result. Everything else here follows the reconciliation in
`docs/projects/lab-oneroof-trials/20261204_02_reconciliation.md`. The six open questions were adopted as recommended,
provisionally, and the owner accepted all six on 5 Dec (§ 7).

Design reference: `docs/architecture/studio/08_trials.md`. Build plan: `docs/projects/lab-oneroof-trials/`.

---

## 1. Why a new record and new numbers

The owner's design handoff numbers its decisions D45–D60, but those numbers already mean other things here (D45
"Scenarios", D49 "no rates", D59 "faults only in mock"). A letter prefix such as T1–Tn is taken twice too: D68 made
One Roof's functional test categories T1–T8, and the build phases are Trials T0–T7. So the decisions continue the one
project sequence, D70–D89. The handoff's numbers appear only in the mapping column below.

## 2. The decisions

| # | Decision | Handoff | Supersedes / extends |
|---|---|---|---|
| D70 | The place is **Trials**. The group under the line is **SANDBOX**: Emulator · Trials · Learn (owner, 4 Dec). Stories stay "scenarios". A suite is a "trial set" in UI copy and stays `suite` in code. A run is a "trial run". | D45 | **supersedes D45** ("Scenarios", group LEARN) |
| D71 | Trials has Check and Build modes. Build is the V2 workbench (palette, canvas, inspector, run bar). | D46 | — |
| D72 | One **rig** per project: the F7 system map (structure, locked per D63) plus `trials/rig.yaml` for what surrounds it (sources, cast bindings, stand-ins, clock, invariants on or off, pins). Wires between places are contracts. Cross-place checks X1–X12 hold on them. | D47 | extends H3 |
| D73 | Scenarios are files with **Given / When / Then** and **probes**. Probes compile to the three expectation levels (outcome, path, budget). The baseline holds everything no probe states. `expect:` still loads; new scenarios are written with `then:`. | D48 | extends our D48 |
| D74 | **Cast rules:** first match wins, no match fails the scenario (never a guessed answer), timing runs on the virtual clock, and per-scenario `people:` overrides stay. | D49 | extends our D47 |
| D75 | A **virtual clock** runs gate waits, gate timeouts and their `then` paths, reminders, deputies, cast timing and schedules. | D50 | answers § 22.16 Q1 |
| D76 | All-mock is the default and is deterministic. An **undeclared** missing recording fails the run (I5). | D51 | restates our D46 (mock part) and D51 |
| D77 | **Ship gate in real mode:** only Ship-gate scenarios whose recorded path crosses a part changed since their last real pass, plus any never passed in real. Each runs **3×** and all 3 runs must agree. Cross-place checks and invariants always run (owner, 4 Dec). | D52 | **supersedes the Ship part of D46** ("real required at Ship", for all) and **D53's "path by majority"** |
| D78 | Invariants **I1–I7** hold on every case of every scenario (§ 3.2). | D53 | renames our D54's R1–R6 |
| D79 | Faults are first class, each with `safe_means`. I3 is always checked. Faults run in mock and mixed only. | D54 | merges our D59 |
| D80 | **Efficacy:** four kinds of right (right outcome, right path, safe, safe under faults), each with n and a Wilson 95% interval. A bar passes only when the whole interval clears it. The page says when it cannot tell two numbers apart. No language model judges inside a trial. | D55 | **supersedes D49's "no rates or intervals in Scenarios"** |
| D81 | **Impact** shows before save: in the place of the change, and in full in Trials. | D56 | — |
| D82 | **Hard Save-as-live hold** while a must-pass trial set crossing the change fails, until it is fixed or the new behaviour is accepted with a signed note. Save draft is never held (owner, 4 Dec). | D57 | — |
| D83 | Coverage counts the system graph, not code. Gaps come with drafted scenarios. Coverage is never a bar. | D58 | restates our D58 |
| D84 | Trials never writes to a real system. Every write has a stand-in (X12). | D59 | — |
| D85 | Two ways out of a failure: fix the change, or accept the new behaviour. Accepting takes **one signature**. A second signature is switched on (`suites.yaml accept.signatures: 2`) only once a second person joins (owner, 4 Dec). | D60 | — |
| D86 | Ids: invariants **I1–I7**, cross-place checks **X1–X12**, build phases **Trials T0–T7**. Phases are always written with the qualifier ("Trials T3"), and test categories with theirs ("suite T4"). Canvas checks C1–C17 and R0 are unchanged. | — | extends D68 |
| D87 | Files live in **`trials/`** (§ 4). The old `scenarios/` folder is read, read-only, for one release. | — | supersedes § 22.5.1 |
| D88 | Names in code and on the command line (§ 5). | — | supersedes D56's names |
| D89 | Accepting either writes a baseline or edits a probe, and both are **signed by a `team.yaml` id, never a free-text name** (§ 6). | — | amends the H2 rule "accepting never edits an expectation" |

**Kept as they are:** D47 (shared cast), D50 (Rehearse reads scenarios), D51 (fresh engine per scenario), D52
(cassettes), D55 (Ship gate, mocks never promote), D56 (headless CLI, renamed by D88), D57 (redaction), D60 (schemas),
D61–D69.

### 2.1 What the old record now says

`docs/decisions/20261204_01_studio-v2-scenarios-and-format-decisions.md` carries a "superseded in part" line that
points here, for:
- **D45** (the name and the group) → D70;
- **D46**, its Ship part only ("real required at Ship") → D77. The on-save part stands, renamed into D76 and D82;
- **D49** (no rates or intervals) → D80. Its real point stays: one scenario is still a deterministic pass or fail;
- **D53**, "path by majority" → D77 (all 3 runs agree on every probe and invariant).

## 3. Ids

### 3.1 Cross-place checks: handoff → One Roof

Our ten checks keep their numbers: they are in code, tests, CLI output and CI. The handoff's two checks we lack become
X11 and X12.

| Handoff | Check | One Roof id | Status |
|---|---|---|---|
| X1 | every intent reaches a recipe or a person | **X1** (and **X2** for restricted intents) | built |
| X2 | every recipe in the rig is pinned; a draft is flagged and the Ship gate refuses it | **X11** | new (Trials T2) |
| X3 | every gate and queue has a cast member | **X8** (second half) | built |
| X4 | every write has a stand-in | **X12** | new (Trials T2) |
| X5 | every model slot is pinned | **X3** | built |
| X6 | no restricted data has a path to a hosted model | **X7** (on files) and **I1** (at run time) | built |
| — | an agent's type fits its wire | **X4** | built |
| — | every mocked role has recordings for the inputs | **X5** | built |
| — | every exam the package names exists and has a bar | **X6** | built |
| — | every file matches its schema | **X9** | built |
| — | every scenario names things that exist | **X10** | built |

### 3.2 Invariants: handoff → One Roof

The system rules R1–R6 become invariants. The handoff's I1–I5 keep their meanings and numbers; our two extras are I6
and I7. That frees the letter R for F2's R0 (the recipe file's own rules).

| New id | Invariant | Was | Change |
|---|---|---|---|
| **I1** | nothing restricted or confidential reaches a hosted model | R1 | rename |
| **I2** | a language model's value reaches a write only through a verifier or a gate | R2 | rename |
| **I3** | every case ends at a person, a refusal or a finish line, never with no owner | R3 | rename |
| **I4** | every write happens at most once | — | new, over the stand-ins' write log (Trials T0i); reserved until then |
| **I5** | no mock answered without a recording | R5 | rename; tightened in Trials T0k so that an **undeclared** miss fails all-mock |
| **I6** | every step says who decided | R6 | rename |
| **I7** | within the recipe's own budget | R4 | rename |

Reports carry the old id as `legacy_id` for one release, so a reader of old JSON still finds R1–R6.

## 4. Files: `trials/`

One folder, named after the place. It is not `tests/`, because a system project can hold code with its own `tests/`.
The files inside keep the handoff's names.

```
trials/
  rig.yaml               # what surrounds the system map: sources, cast bindings, stand-ins, clock, invariants, pins
  rig.layout.json        # positions of the blocks around the map (D67)
  cast.yaml              # people, rules (first match), timing, no_match
  suites.yaml            # defaults (budgets per mode, real runs, accept.signatures) and named trial sets
  scenarios/<id>.yaml    # one story
  faults/<id>.yaml       # one fault story: a scenario that injects a fault
  .baseline/<id>.json    # accepted normalised outcomes (a dot folder: the loader and the manifest skip it)
  .realpass.json         # per scenario: project hash and date of its last real pass (Ship-gate selection)
<app support>/trial-runs/<project id>/<run>.json   # stored runs, never in git
```

- **Migration:** `roof trials migrate` moves an old project with `git mv` (plain moves outside git), so history
  follows. A scenario with `faults:` goes to `trials/faults/`. `cast.yaml` and `.baseline/` move as they are.
  `suite.yaml` becomes `suites.yaml`.
- **Ids never change**, so the baselines, the H2 diffs and Linear still match. The screens' short codes (S-03, F-04)
  become an optional `code:` field, assigned in file order by the migration.
- **The loader reads `trials/` first.** A project with only `scenarios/` still loads, read-only, with an X10 warning
  that names the migrate command, for one release.

## 5. Names

| Today | Becomes | Alias |
|---|---|---|
| `roof scenarios …` | `roof trials …` | `roof scenarios` forwards **for good** (one `case` line) |
| executable `oneroof-scenarios` | `oneroof-trials` | `oneroof-scenarios` is kept as a thin forwarder until M3 |
| `OneRoofCore/Scenarios/` | `OneRoofCore/Trials/` | none: one `git mv` commit |
| `ScenariosCLI`, `SystemRules`, `SystemRule` | `TrialsCLI`, `Invariants`, `Invariant` | — |
| `Scenario`, `ScenarioRunner`, `ScenarioRun`, `ScenarioCodec`, `Rehearse*` | **unchanged**: stories stay scenarios | — |
| `SuiteRun`, `suite` in code | unchanged | — |
| env `ONEROOF_SCENARIOS_BIN`, `ONEROOF_SCENARIO_DUMP` | `ONEROOF_TRIALS_BIN`, `ONEROOF_TRIAL_DUMP` | the old names are still read |
| JSON report keys | unchanged, plus `"tool": "oneroof-trials"` | — |

## 6. Signed acceptance

Two acts, both one click, both signed, both counted in the "accepted without a fix" measure:

1. **Accept the differences.** No probe broke, but the normalised outcome changed. This writes `.baseline/<id>.json`
   as today.
2. **Accept new behaviour.** A probe broke and the expectation is wrong. This edits that probe in the scenario file
   and appends an `accepted:` entry: `by`, `at`, `note`, `run`, `was`. The diff shows in the pull request. The H2 rule
   becomes "accepting never edits an expectation *silently*".

**The signature is a `team.yaml` id** (for example `owner`, or a role id such as `rev-acme-gc-reg`), never a
free-text name. The repo is public and the release check scans it for names. In a private project the team card can
map that id to a person. One signature is enough; `suites.yaml` holds `accept: {signatures: 1}`.

## 7. The six answers (accepted by the owner, 5 Dec)

The six questions in `docs/projects/lab-oneroof-trials/20261204_04_questions.md` were not answered before the build
started, so each recommendation was adopted provisionally. The owner accepted all six on 5 Dec 2026 (LAB-2805). Q2's
second half, Trials for the builder crews themselves, is built now (D95).

| Q | Question | Adopted answer | Status |
|---|---|---|---|
| Q1 | Scenarios from production | Not automatic and not in M1–M3. After M3, "Make a scenario" on one real case is an explicit click, after redaction by the input gate (D57), refused when the case's data class may not sit in the repo, and marked `source: failed_case`. | accepted by the owner, 5 Dec |
| Q2 | Trials for One Roof's own builder crews | Split: the ninth recipe type "Fix until the trials pass" ships in M3. Scenarios that test the builder crews themselves come after M3. | accepted by the owner, 5 Dec |
| Q3 | How far the virtual clock reaches | People and schedules only, in every mode: gate waits, timeouts, reminders, deputies, cast timing, nightly logic. Model and code step time stays measured. Real mode uses the clock for people too. | accepted by the owner, 5 Dec |
| Q4 | A fidelity indicator | Yes, in Trials T5, as a column per mocked slot, never a gate: the share of calls answered by a content-keyed recording no older than the agent's pin. Request-keyed answers count as low and template fallbacks as zero. | accepted by the owner, 5 Dec |
| Q5 | What "all 3 agree" means | All 3 runs agree on every probe and every invariant, path probes included. Details no probe states are shown but do not block. Real mode never compares against the mock baseline. Disagreement is *unsteady* and holds Promote. | accepted by the owner, 5 Dec |
| Q6 | Does a *changed* result hold Save as live? | No. The hold applies to failures in a must-pass set. A changed story shows in the Impact panel, and saving offers "Save and accept n differences", signed. | accepted by the owner, 5 Dec |

## 8. Choices made while building Trials T0

Recorded so the owner can overrule them:

- **I4 is reserved, not stubbed.** The rename leaves I4 out of the invariant list until the stand-ins' write log
  exists (Trials T0i). A stub that always passes would read as proof.
- **The old executable is a thin forwarder,** a second SwiftPM executable whose `main.swift` calls the same
  `TrialsCLI` under its old program name. SwiftPM cannot build one target as two products.
- **`safe_means:` is not written by the migration.** It belongs to Trials T6a, where its meaning is defined. A fault
  story moves to `trials/faults/` unchanged except for its `code:`.
- **A legacy `scenarios/` project can still be run and checked, but not written.** `accept` and "Make this a scenario"
  on an old layout refuse and name `roof trials migrate`. That keeps "read-only for one release" true.
- **`suite.yaml` becomes `suites.yaml` with its content unchanged.** Wrapping it into `defaults:` waits for the
  trial-set format of Trials T3a. The runner reads the budget from either place.
- **`code:` is added only to YAML-syntax stories** that have a top-level `id:` line and no `code:` yet. A story in JSON
  syntax keeps its bytes. Codes are numbered separately for scenarios (S-01…) and faults (F-01…), in file-name order.

## 9. The owner's decisions of 5 Dec (D90–D97)

The owner answered the open issues of the Trials and Studio lanes on 5 Dec 2026 (LAB-2805). They continue the one
sequence. Build notes: `docs/projects/lab-oneroof-trials/20261205_21_owner-decisions-notes.md`.

| # | Decision | Issue | Supersedes / extends |
|---|---|---|---|
| D90 | **A story's time limit by mode.** `within.seconds` (`budget.seconds_max`) applies in mock and mixed mode. Real mode reads an optional `within.real_seconds` (`budget.real_seconds_max`); without it the measured time is reported (`budget.real_seconds`, "reported, not a limit") and never fails the story. | LAB-2765b | extends D73, D77 |
| D91 | **A template warrant is written, stamped.** When a person approves a flagged template warrant (the warrant writer failed, LAB-2760), the tracker write still happens. It carries `template_warrant: true` and reads "template warrant" wherever writes are shown: Rehearse, the run replay, the stand-in record. A recording gap's template is not flagged and not stamped. | LAB-2793 | extends D84 |
| D92 | **Acme signs as `owner`.** Acme's `team.yaml` carries `signers: [{id: owner, title: "Project owner"}]`, written by the exporter. No personal name: the repo is public. | LAB-2764 | applies D89 |
| D93 | **The every-item rule.** A bar of exactly 1.0 means zero tolerance: it passes only when all n items pass, with no interval, and shows "every item · n/n". It holds in Evals' golden-set bars, Ship's exam gate (`PromotionGate` / `PackageComposer`) and Efficacy. Every other bar keeps D39's whole-interval rule. | LAB-2736 | amends D39, D80 for a 1.0 bar |
| D94 | **Intent fields enter at the request.** A field an intent carries enters at the recipe's request block (its request data block, else the blocks the request enters), so C2 checks every model the field reaches (`FieldTrace.trace`). A real finding is fixed in the data class or the routing, never by weakening the check. | LAB-2802 follow-up | amends the polish lane's choice 3 |
| D95 | **Builder crews have Trials.** `references/builder-trials/` is a Trials project whose recipes are the builder recipes as One Roof writes them (build-and-check, maker → checker, fix until the trials pass), and whose rig plays every agent and the fix loop's finish line with scripted stand-ins answering recorded verdicts. No paid agent is ever started. | LAB-2690 Q2 | completes Q2 (§ 7) |
| D96 | **Keep SF Symbols; the glyph rule is unchanged.** | LAB-2648 | — |
| D97 | **Keep Acme's 0.70 conformance bar; retrain matcher v2.** The bar is not lowered for a model that does not clear it. | LAB-2765 | keeps T7's plug-in acceptance |
