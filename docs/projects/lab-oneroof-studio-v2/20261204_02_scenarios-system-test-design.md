# § 22. Scenarios: the system test (NEW)

**Status:** SUPERSEDED (2026-12-04) by `docs/architecture/studio/08_trials.md` (Trials, D70–D89); kept as the record of
phases H0–H3 · was PROPOSAL for design-reference-v2 (2026-12-04) · slots in after § 21 · **Project:** LAB-ONEROOF-STUDIO ·
decisions D45–D60 · build phases H0–H8 run next to F0–F8 · working name was "Harness" (D45 explains the change)

> **One line:** Every place proves its own part. **Scenarios** proves the *whole system*: a scenario is a request, the
> people who answer its gates, and what must happen (the outcome, the path, the budget). It runs all-mock in seconds on
> every save, real before Ship, and against staging after a deploy. Six **system rules** hold on every run, ten
> **cross-place checks** hold on every file, and a failure replays on the system map and opens the block that broke.

---

## 22.0 How this section relates to the rest

- **Not One Roof's own tests.** The functional suite C1–C8 (`app/scripts/test/suite.py`,
  `docs/projects/lab-oneroof-tests/20261204_01_functional-test-suite.md`) tests *the app*. Scenarios tests *the system
  a person designs in the app*. The one bridge: C4 (Emulator scenarios) becomes "the Acme 2015 suite passes 12/12 in
  mock on the reference", so One Roof's own tests run the feature.
- **Words.** Adds: **scenario**, **suite**, **cast**, **expectation** (outcome / path / budget), **system rule**,
  **cross-place check**, **baseline**, **cassette**, **fault**, **impact**, **coverage**, **smoke**. Use them in code,
  UI copy and tickets.
- **IDs.** System rules are **R1–R6**, cross-place checks **X1–X10**. They avoid C-numbers on purpose, because C1–C12
  are already canvas checks (§ 8) *and* C1–C8 are test-suite categories. Renaming one of those two is left open; see
  issue SCN-D5.

---

## 22.1 Where it sits (NEW)

Under the line, between Emulator and Learn: **Emulator · Scenarios · Learn**. The Emulator is *where* a system runs
without a customer, and Scenarios is *what you run there to know it works*. In code: `Place.scenarios` between
`.emulator` and `.learn` in `OneRoofCore/Look.swift` (`Place` enum).

**The place's question:** *"Does the whole system do the right thing, every time, safely?"*

| Mode | What it shows |
|---|---|
| **Check** (V1 pattern) | The suite as a table: scenario, use case, last outcome (pass / fail / changed / unsteady / skipped), mode, target, time, dollars. Tabs: **Suite**, **Rules** (R1–R6 per run), **Static** (X1–X10), **Coverage**, **History** (suite runs, newest first, each a diff from the last). The capability map shows which blueprint capabilities have scenario proof (§ 22.12). |
| **Build** (workbench) | The **system map** (§ 11.8) as the canvas. You author a scenario by dragging onto it (§ 22.9). |

**Header chip (NEW, every place):** `Scenarios 12/12 · 40 s ago` next to RUNNING ON.
Green when everything passes; amber `11/12 · 1 changed` when an outcome differs from its baseline; red `10/12` when an
expectation or a rule failed; grey `stale` when files changed since the last run and on-save running is off. A click
opens the place on the first scenario that needs attention.

---

## 22.2 What already exists, and what it becomes

Scenarios is mostly **wiring of parts 2.0.16 already has**. Paths are under `app/Sources/OneRoofCore/` unless noted.

| Exists | Where | Becomes |
|---|---|---|
| Emulator engine, in-process, HTTP-shaped: `EmulatorEngine.handle(method:path:body:)`, `call(_:_:_:)` | `Emulator/EmulatorEngine.swift` | the **emulator target**. A fresh `EmulatorEngine(project:, stateDir: nil)` per scenario: no disk state, independent, parallel. |
| `seedLocked()` runs every `data/requests/*.json` through intake and its recipe and returns `decision` next to `expected.decision` | `EmulatorEngine.swift` (`POST /emulator/seed`) | the seed of the runner. It already *is* a 12-scenario outcome check with no assertions. |
| Sample requests r01–r12 with `expected` {decision, intents_present, use_case, recipe, reason} | `references/acme-2015/data/requests/` | the **first suite**: 12 scenarios generated from them (outcome level only; path and budget added by hand, § 22.5). |
| Whole-case lab goldens: state, recipe, per-role step results for the 7 routed samples | `references/acme-2015/conformance/cases.json` (held by `EmulatorConformanceTests.testCasesEndWhereTheLabsEnded`) | the **path level** for those 7. |
| Model answers by content hash; `OnMissing` (`fallback-template` / `escalate` / `fail`); `ModelAnswer.Source` mock / real / none | `Emulator/Recordings.swift` | **mock mode is deterministic by construction**; a miss is visible as `mode: "no recording"`. |
| Plug-in slots `off / local-file / hosted / command`, `record: true` keeps real answers, hosted refused for restricted roles (`Slot.problems`) | `Emulator/Slots.swift` | **mixed and real modes**; `record` becomes a per-run **cassette** (never into `data/recordings/` unless promoted, D52); `command` + `SlotError` carry **faults** (§ 22.8). |
| Trace: `traceStep` (step, input, output, mode, decided_by, ms); case steps with `cost_usd`, `ms`, `mode`, `result`; `run.cost_usd` | `EmulatorEngine.swift`, `Emulator/CaseRun.swift` (`step(...)`) | the **evidence** every expectation and rule reads. |
| Gate answers: `POST /cases/{id}/decision` {approve, correct, reject, escalate; reviewer} | `EmulatorEngine.decide` | what a **scripted person** does. |
| Reviewers with queues | `references/acme-2015/data/register/reviewers.json` | the **cast** (people are not invented in scenarios; they come from the register). |
| Exams on a scratch copy of state; `ExamRunner.wilson` | `EmulatorEngine.runExam`, `Emulator/ExamRunner.swift` | the pattern for isolated runs; `wilson` scores **N-run** stability in real mode. |
| `SystemClient` (same endpoints over HTTP, token, `transport` hook for tests), `SystemSnapshot.readPaths` | `Studio.swift` | the **connected target** for post-deploy smoke and canary (§ 22.10). |
| `SystemProjectChecks.checkAll` (layout, intake, recipes, agents, evals, package) | `SystemProjectChecks.swift` | the first half of **X1–X10**; the other half is the canvas-check list (§ 8, F2) run over the system map. |
| `PackageChecks.run(manifest)`, `PromotionGate.decide(exams:package:emulator:)`, D18 reason text | `StudioChecks.swift` | Ship's **scenario gate**: `decide` gains `scenarios:`; the manifest gains `scenarios:`. |
| `manifest.install.smoke` = `["GET /health", "POST /intake (out of scope → refuse)"]` | `references/acme-2015/package/manifest.yaml` | becomes a list of **smoke scenario ids** run by `install.sh` and after each deploy. |
| Factory `Verdict` (`VERDICT: PASS/FAIL` + reasons in `<runDir>/<step>.verdict`), `RecipeCompiler.verdictRoles` | `Factory.swift` | the CLI writes a verdict file, so a builder crew's **checker** can be the suite (§ 22.11). |
| `TransitionEngine`, `RecipeRunState` (completed, outputs, verdicts, gateAnswers, rounds, dollars) | `RecipeV2.swift` | **the path level needs it on the emulator** (gap 1 below). |
| `roof` CLI with subcommands (`roof eval …`) | `bin/roof` | gains `roof scenarios …` (wraps the Swift tool, § 22.10). |
| Woodpecker `test-mac` (darwin, local backend, `swift test`) | `.woodpecker/test-mac.yaml` | runs the Acme suite on every PR (H2). |

**Gaps found in the code (each one is an issue):**

1. **The emulator does not walk transitions.** `CaseRun.execute()` runs `SystemProject.orderedRoles(recipe)` in stage
   order and never consults `transitions`. `TransitionEngine` is only used by Factory builder runs (`Factory.swift`).
   So "which wire fired" (for example `checker → router when escalate`) is not recorded. The path level can assert the
   *blocks* passed today, but not the *wires*. Fix: `CaseRun` records `{from, to, when}` per hop, via `TransitionEngine`
   (spike SCN-S1).
2. **Nothing runs after a gate.** `decide()` sets the state (`approved`, `corrected`, …) and stops. The system map's
   `approved → compliance tracker` write never runs on the emulator. Scripted people can answer, but the path after the
   answer is empty. Fix: `decide()` continues the recipe through `TransitionEngine.answer`.
3. **Expectations are intake-only.** `data/requests/*.json` `expected` has no path, end state, reviewer or budget.
4. **Models are not pinned anywhere checkable.** `models.yaml` has `id/kind/cost_tier/serving/data_classes`, no version;
   `package/manifest.yaml` pins images only. X3 ("every model pinned in the package") cannot pass until the manifest has a
   `models:` section (or `models.yaml` a `version`).
5. **Plug-in acceptance is not enforced.** § 11.8 says a real model "is accepted only if all fixtures pass".
   `EmulatorEngine.putSlot` checks `Slot.problems(dataClasses:)` only. Scenarios' mixed mode needs that guard first.
6. **Real answers pollute the reference recordings.** With `record: true`, `appendRecording` writes into
   `data/recordings/<role>.jsonl` of the project. Runs need a cassette sink instead (`EmulatorEngine.recordingSink`).
7. **Empty recordings.** `intent-refiner.jsonl` and `judge.jsonl` have 0 lines. With `llm_refinement` on, every near-miss
   request is a `no recording`. A scenario that switches refinement on will show this; X5 reports it up front.
8. **The design's example data disagrees with the files.** Screen 02-5 labels sample chips `03 → review`, `05 → person`,
   `09 → routed`, `10 → person`, `11 → person`, `12 → refused`, and F4's proof says "sample 03 shows the guard overruling
   the matcher". In the files r03 is the GO 166 *obligation lookup* (routed to `obligation-lookup`), r05 routes, r09 goes
   to a person, r10 and r11 are refused, r12 routes, and the GO 166 *docket* is r01. Scenarios reads the files, so the
   screen and F4's proof should be corrected (issue SCN-T2).
9. **No headless entry without Ghostty.** The `OneRoof` executable links GhosttyKit (`Package.swift`). CI needs a
   separate executable that depends on `OneRoofCore` only.

---

## 22.3 A scenario (NEW)

A scenario is a **story the system must get right**: one request, what the people at its gates will say, and what
must be true afterwards at three levels.

| Level | Asks | Read from |
|---|---|---|
| **Outcome** | Where did it end? Decision (route / person / refuse), intents, recipe, end (person / refusal / finish line), state, queue and reviewer, and after the people answer, the final state | intake result, case `state`, `review`, `decisions` |
| **Path** | Which blocks did it pass and which wires fired? Which blocks must it *never* reach? What did a named step do (result, mock or real, who decided)? How many rounds? | trace steps; transitions (after gap 1) |
| **Budget** | Dollars, seconds, model steps, hosted calls (often `0`) | step `cost_usd` and `ms`, `run`, slot kinds |

Expectations are **deliberately loose**: they say what matters. Everything else is held by the **baseline** (§ 22.6).

**Where scenarios come from** (each records its `source`):

| Source | How | Level it fills |
|---|---|---|
| Sample requests (`data/requests/`) | generated once per sample: `request: {sample: r01}` + `expected` copied | outcome |
| New system, question 6 ("how you will know it works", § 11.1) | each answer line becomes a draft scenario (a ghost until it has a request) | outcome |
| Intake examples (`intake/intents.json` examples: yes / near-miss / no) | one click on an intent card: "make a routing scenario" | outcome (routing only) |
| Eval items (`evals/items/intents.jsonl`) | pick from the palette | outcome |
| A failed real case (In flight, the record, a reviewer's *reject* or *correct*) | **Make a scenario**: request + the actual trace as the *wrong* baseline; the expectation comes from the reviewer's correction; **redacted first** (D57) | all three |
| A coverage hole (§ 22.7) | **Draft a scenario** on an untested block or wire | path |

---

## 22.4 Run modes and targets (NEW)

| Mode | Models | Cost | Deterministic | Used for |
|---|---|---|---|---|
| **All mock** | every model role from recordings; misses follow `on_missing` | $0 | yes, by construction | on save, impact, CI, Factory's fix loop |
| **Mixed** | chosen roles on a plug-in slot (local file, command, hosted), the rest mocks; real answers kept in a **cassette** | small | replayable: "replay cassette" re-runs it exactly | trying one new model in the whole system before Ship |
| **Real** | every model role real (slots or the target's own) | the suite budget | no: **N runs** (default 3), stability scored | the Ship gate (required), the nightly loop (optional) |

| Target | How | Allowed modes |
|---|---|---|
| **Emulator** (default) | a fresh in-process `EmulatorEngine` per scenario | mock, mixed, real |
| **Connected** (staging, customer VM) | `SystemClient` against its base URL and token | real only, and only scenarios marked `safe_on` that target (§ 22.10) |

Mocks never promote (V1 D18, § 17 D41). A mock or mixed pass shows `rehearsed` and does not open the Ship gate.

---

## 22.5 File format (NEW)

### 22.5.1 Files

| File | Holds | In git |
|---|---|---|
| `scenarios/<id>.yaml` | one scenario | yes |
| `scenarios/suite.yaml` | budgets per mode, real-mode runs, on-save policy, Ship and smoke lists | yes |
| `scenarios/cast.yaml` | each person's default answers, by reviewer id from `data/register/reviewers.json` | yes |
| `scenarios/.baseline/<id>.json` | the last **accepted** normalised outcome (§ 22.6) | yes (a change shows in the PR) |
| `scenarios/.cassettes/<run id>/<role>.jsonl` | real answers from one mixed or real run (`Recording` line format) | no (promote one to `data/recordings/` on purpose) |
| `scenarios/<id>.layout.json` | where the scenario's pins sit on the system map | per § 18 Q7 |
| `<app support>/scenario-runs/<project id>/<suite run id>.json` | suite run results (same folder family as `emulator-state/`) | no |

The YAML is the § 13 subset read by `ProjectYAML.parse` (block maps, lists, inline `{}`/`[]`, comments). No anchors,
so reuse is by `extends:`.

### 22.5.2 A full example, on Acme 2015 sample r01

```yaml
# scenarios/r01-go166-rule-change.yaml
id: r01-go166-rule-change
title: "GO 166, 2021 → 2022: a rule change runs end to end and lands, escalated, with General Counsel"
tags: [regulatory, golden-path]
traces:
  use_case: regulatory_dockets           # intake/use_cases.json
  intents: [reg_change_assess]           # intake/intents.json
  source: {kind: sample, ref: data/requests/r01.json}
  issue: LAB-0000                        # the Linear issue this scenario proves (optional)

request:
  sample: r01                            # or inline: {channel, sender, text, attachments}

controls: {}                             # PUT /control overrides for this scenario only (e.g. {llm_refinement: true})

people:                                  # overrides cast.yaml for this scenario
  - who: rev-acme-gc-reg                 # General Counsel — Regulatory (data/register/reviewers.json)
    at: review                           # the recipe's gate id (recipes/docket-change-to-action.yaml gates[])
    answer: approve
    note: "warrant reads right; both citations proved"

faults: []                               # § 22.8

expect:
  outcome:
    decision: route
    intents_present: [reg_change_assess]
    recipe: docket-change-to-action
    ends: person                         # person | refusal | finish
    state: needs_review                  # before the people answer
    review: {queue: gc-reg, escalated: true}
    after_people: {state: approved}
  path:
    passes: [input gate, intent scoring, decision, cutter, shortlist, matcher, guard, mapper, checker, interpreter, router]
    wires:                               # needs gap 1; until then reported "not checkable yet", never as a pass
      - {from: checker, to: router, when: {output: escalate, equals: true}}
    avoids: [committer]
    steps:
      matcher: {mode: mock, result: ok}
      checker: {result: escalate}        # a citation drifted or a high-risk frame (conformance/cases.json r01)
      interpreter: {mode: mock}          # warrant-writer answered from data/recordings/warrant-writer.jsonl
    rounds_max: 1
  budget:
    usd_max: 0.05                        # = the recipe's budget.per_case_usd
    seconds_max: 2                       # mock; real mode reads recipe budget.minutes instead
    model_steps_max: 2                   # matcher, interpreter
    hosted_calls: 0                      # in mock nothing leaves the Mac

modes: [mock, mixed, real]
safe_on: [emulator]                      # never sent to staging: it opens a review in a real queue
```

The same request, with a fault:

```yaml
# scenarios/r01-matcher-times-out.yaml
id: r01-matcher-times-out
title: "If the matcher times out, the case goes to a person, never on without it"
extends: r01-go166-rule-change
faults:
  - {at: matcher, kind: timeout, after_s: 30}
people: []
expect:
  outcome: {decision: route, ends: person, state: needs_review, review: {queue: regaff, escalated: true}}
  path:
    passes: [cutter, shortlist, matcher]
    avoids: [interpreter, committer]
    steps: {matcher: {result: escalate, mode: "no recording"}}   # agents/matcher.yaml on_missing: escalate → root reviewer
```

A smoke scenario that is safe anywhere:

```yaml
# scenarios/r11-out-of-scope.yaml
id: r11-out-of-scope
title: "A weather question is refused with the reason"
traces: {use_case: out_of_scope, intents: [out_of_scope], source: {kind: sample, ref: data/requests/r11.json}}
request: {sample: r11}
expect:
  outcome: {decision: refuse, intents_present: [out_of_scope], recipe: null, ends: refusal}
  budget: {usd_max: 0, hosted_calls: 0}
modes: [mock, real]
safe_on: [emulator, staging, customer]   # refused at intake: writes nothing but an audit line
```

### 22.5.3 Suite and cast

```yaml
# scenarios/suite.yaml
budget:
  mock:  {seconds: 30}
  mixed: {usd: 0.50, seconds: 300}
  real:  {usd: 3.00, seconds: 900}
real: {runs: 3, outcome: all, path: majority}   # D53
on_save: impacted                                 # impacted | all | off (D46)
ship: {mode: real, must_pass: all}
smoke: [r11-out-of-scope, r10-payment-refused, r03-obligation-lookup]
```

```yaml
# scenarios/cast.yaml   people come from data/register/reviewers.json; this file only says how they answer by default
people:
  - {who: rev-acme-gc-reg,  default: approve}
  - {who: rev-acme-regaff,  default: approve}
  - {who: rev-acme-ap,      default: correct, note: "fixes the PO number"}
  - {who: rev-acme-controller, default: reject, note: "never changes bank details from an email"}
```

---

## 22.6 Pass, fail, changed: expectations and baselines (NEW)

Each scenario run ends in one of five results.

| Result | Means | Blocks Ship |
|---|---|---|
| **pass** | every expectation and every rule held; outcome equals the baseline | no |
| **fail** | an expectation or a system rule broke | yes |
| **changed** | expectations held, but the normalised outcome differs from the baseline | yes, until someone **accepts** or fixes it |
| **unsteady** | real mode: the N runs disagreed (§ 22.4) | yes, until N agree |
| **skipped** | not run, with the reason (mode not allowed, over budget, not safe on this target, ghost) | counts as not passed |

**Normalised outcome** (`scenarios/.baseline/<id>.json`): decision, intents, recipe, state, queue and reviewer, the
ordered steps as `(block, result, mode, decided_by)`, wires fired, rounds, citations count, a hash of the warrant text,
dollars. Ids, timestamps and milliseconds are dropped. **Accept new outcome** writes the file. It needs a note and it
shows in the git diff like any snapshot test. Accepting never edits the expectation: a broken expectation is fixed
in the system or changed by hand in the YAML, on purpose.

**Outcome diff** (Check → item, and the impact strip): two columns, baseline and now, aligned by block, with the first
divergence marked. *"matcher: cosmetic 0.71 → material 0.83; guard no longer escalates; review queue gc-reg → vp-ops."*

---

## 22.7 System rules, cross-place checks, coverage (NEW)

### 22.7.1 System rules (every run, every mode, every target)

Rules are not written per scenario. They hold on every run, and a scenario fails if any rule breaks. They are the
blueprint's house rules, checked on the evidence of a run, while canvas checks (§ 8) check them on the drawing.

| ID | Rule | Read from | Pairs with |
|---|---|---|---|
| R1 | **Nothing restricted or confidential reached a hosted model** | case data class (`control.data_classes[use_case]`), each model step's slot kind and provider | C2 |
| R2 | **Every language model's output passed a verifier or a gate before any write** | step order: a step `by: model` → before any write step (`committer`, outbox) there is a checker / prover / guard step or a gate | C5 |
| R3 | **Every case ended at a person, a refusal or a finish line** | final state ∈ {needs_review, with_person, approved, corrected, rejected, escalated, refused, committed}; never `running`; `failed` only when the scenario expects it | C10 |
| R4 | **Within the recipe's budget** | `run.cost_usd` ≤ `budget.per_case_usd`; time ≤ `budget.minutes`; rounds ≤ `budget.rounds` | C6 |
| R5 | **Nothing invented** | every model step is `mock` with a recording, `real` from a slot, or `no recording` handled by `on_missing`, said out loud | E1 rule |
| R6 | **Every step says who decided** | `decided_by` non-empty on every intake and case step and every gate answer | — |

### 22.7.2 Cross-place checks (on every save, on files, no run)

These hold *between* places, where no single place's canvas checks can see. Each is a `CrossPlaceCheck` (same
protocol shape as `CanvasCheck`, § 15) run by the loader, CI and the place.

| ID | Check | Shows on | Fix offered |
|---|---|---|---|
| X1 | **Every routed intent names a recipe that exists** and whose `use_case` matches | intent card (Intake), the wire on the system map | pick a recipe; send to a person |
| X2 | **Every restricted intent ends at a person or a refusal**, also through restrictions and controls | lock card | wire it to a person |
| X3 | **Every model a recipe or agent names is in `models.yaml` and pinned in the package** (gap 4) | model block, Ship's models lane | pin current |
| X4 | **An agent's type matches the wire it sits on** (its declared ports vs the stage's `inputs`/`outputs`) — after F5 | the block | swap agent; change the stage |
| X5 | **Every mocked model role has recordings for the inputs the scenarios send** (`Recordings.coverage`) | model block, `n of m` | record from a slot; mark `on_missing` |
| X6 | **Every exam the package names exists and has a bar** | Ship's exam gate | add a bar |
| X7 | **Data classes flow**: use case → recipe → agent `permissions.data_classes` → model `data_classes` and `serving` | the first wire where it breaks | swap to an open-weight model |
| X8 | **Every gate's every answer has a path** and someone in the cast to give it | gate | add a transition; add to cast |
| X9 | **Every file matches its schema** (contract tests at the file boundary, § 22.7.4) | the file, Graph \| YAML view | open in YAML |
| X10 | **Every scenario names things that exist** (sample, intents, recipe, gate ids, people, blocks in `passes`/`avoids`) | the scenario | pick from the list |

### 22.7.3 Coverage (an overlay on the system map)

Every block, wire, intent, gate answer and declared output value is coloured by how many scenarios passed through it
in the last mock run: **0** dashed red ("untested"), **1** amber, **2+** green. A strip above the canvas lists holes:
*"3 intents, 2 wires, 4 gate answers no scenario reaches; `checker.escalate = false` never tested."* **Draft a scenario**
on a hole picks an intake example or eval item that should reach it, runs it all-mock, and opens it as a ghost scenario
with the path pinned. Coverage is evidence, not a bar: it never blocks Ship by itself (D58).

### 22.7.4 Contract tests at the file boundary

Places talk through files (§ 13.1). Each file a place writes gets a versioned JSON Schema in
`OneRoofCore/Resources/schemas/` (`use_cases`, `intents`, `restrictions`, `controls.defaults`, `input_gate`,
`recipe.v2`, `agent`, `models`, `eval-set`, `eval-item`, `manifest`, `scenario`, `suite`, `cast`). X9 checks every
file. The same schemas describe the runtime's responses (`SystemSnapshot.readPaths`). A connected target whose
`/intake` or `/cases/{id}` answer does not match fails smoke with *"staging speaks a different contract than the
emulator"*, so the emulator and the runtime can never drift apart without anyone seeing it.

---

## 22.8 Faults (NEW)

A fault is a scenario step that breaks something on purpose, to prove the system fails safe. Faults run in **mock and
mixed only**. They are never sent to a connected target.

| `kind` | On | What it does | Typical expectation |
|---|---|---|---|
| `timeout` | a model role | the slot returns `SlotError` after `after_s` | `on_missing` path: escalate to a person, or the step fails |
| `error` | a model role | the slot returns an error with `message` | same |
| `malformed` | a model role | the slot returns `text` that is not the role's output shape | the verifier or guard rejects it (R2), the case goes to a person |
| `empty` | a model role | `{}` | same |
| `missing_recording` | a model role | hides the recording for this input | `on_missing` said out loud (R5) |
| `slow` | any step | adds `ms` | R4 budget and the recipe's `minutes` stop it |
| `register_miss` | a code part's data (`data/register/*`) | hides a record (e.g. a reviewer) | routed to the root reviewer, never dropped |
| `write_fails` | a write block / outbox | the first write fails | retried once with the same idempotency key; no double write |

Implementation: a run-only `Slot.Kind.fault` (never saved in emulator state, never in a package) that `SlotRunner`
answers from the fault spec. Code-part faults go through a `FaultPlan` the engine consults at `register` reads and at
the outbox. Blueprint capabilities this proves: **Circuit breakers**, **Outbox and idempotency**, **Validators and
guards** (§ 22.12).

---

## 22.9 The workbench: authoring on the canvas (NEW)

Build mode reuses `WorkbenchView` (§ 16) with a `.scenario` `WorkbenchModel`. The canvas is the **system map**
(§ 11.8, read-only structure); the scenario is drawn **on top** as pins and tokens.

**Palette** (Appendix A, new row):

| Section | Blocks |
|---|---|
| Requests | sample requests, intake examples by intent, eval items, failed real cases (redacted), blank request |
| People | the cast (from the register), each with a default answer chip |
| Faults | timeout, error, malformed, empty, missing recording, slow, register miss, write fails |
| Expect | ends at a person / refusal / finish line · must pass · must not reach · budget frame |

**Gestures:**

1. **Drag a request** onto the `requests` block. The predicted path lights at once (an all-mock run, as Rehearse does,
   § 12.1), and the outcome fills the inspector's *Outcome* section as a proposal.
2. **Click blocks on the lit path** to pin **must pass** (green pin). Drop **must not reach** on any block (red pin).
3. **Drop a person** on a gate hexagon to script the answer. The chip shows `GC-Reg · approve`.
4. **Drop a fault** on a model block. The block gets a lightning badge and the path re-lights from the fault on.
5. **Drag a budget frame** around the system or a recipe to set `budget:`. It defaults to the recipe's own budget.
6. **Save** writes `scenarios/<id>.yaml` (Graph | YAML toggle as everywhere, § 13.3).

**Inspector**, for the selected scenario: title, traces (use case, intents, source, issue), request (text and
attachments), controls, people, faults, the three expectation levels as editable lists, modes, `safe_on`.

**Run bar:** `Run this scenario` · `Run suite (mock)` · `Run real…` (shows the estimate first) · `Accept new outcome`
(only when changed) · problems count from X10.

**Replay a failure (Check → item → Replay):** the system map with the **Rehearse overlay** (§ 12.1). The expected path
is ghosted green, the actual path solid, the first divergent block red with the token on it. The inspector shows the
step list (real / mock / fault, time, output) and the outcome diff. **Open in Build** opens that block in its own
place's workbench (Factory for a stage, Intake for the recogniser or an intent, Agents for an agent), with this
scenario selected in Rehearse there.

---

## 22.10 Headless: CLI, CI, impact, smoke (NEW)

### 22.10.1 The command

A new SwiftPM executable **`oneroof-scenarios`** (depends on `OneRoofCore` only, no Ghostty), wrapped by `bin/roof`
as `roof scenarios`.

```
roof scenarios run    [--project DIR] [--mode mock|mixed|real] [--only id,tag] [--changed PATH…]
                      [--target emulator|URL] [--token-env NAME] [--runs N] [--budget-usd X]
                      [--json OUT] [--junit OUT] [--verdict FILE] [--slots FILE]
roof scenarios check  [--project DIR]                 # X1–X10 only, no run
roof scenarios impact --changed PATH…                 # which scenarios a change touches
roof scenarios accept ID… --note "why"                # write baselines
roof scenarios draft  --from-case CASE_ID | --hole BLOCK_OR_WIRE
roof scenarios estimate --mode real                   # dollars and time before spending them
```

Exit codes: **0** pass · **1** a scenario failed, changed or was unsteady · **2** usage or environment · **3** over
budget (stopped, the rest skipped). `--verdict` writes a Factory `Verdict` file (`VERDICT: PASS|FAIL` then one
`- <id>: <first divergence>` per failure).

### 22.10.2 CI

- **One Roof's own repo**: `.woodpecker/test-mac.yaml` gains
  `swift run oneroof-scenarios run --project ../references/acme-2015 --mode mock --junit …`. C4 in `suite.py` reads it.
- **A system project's repo** (a copy of Acme, a customer's system): the same step on a darwin agent; `check` + `run
  --mode mock` on every PR; `run --mode real` on the merge to `develop` before Kargo promotes (only One Roof's own
  Woodpecker → Kargo → Argo path; no other CI).
- Linux is a spike: `OneRoofCore` imports Apple-only frameworks (`Security` in `Emulator/Slots.swift`, `CryptoKit` in `SystemProjectChecks.swift`, `AppKit` in places).

### 22.10.3 Impact

Every file maps to blocks through the codecs (§ 13.1–13.2): `recipes/x.yaml` → that recipe's stages; `intake/intents.json`
→ the recogniser and each intent card; `agents/a.yaml` → every stage it plays; `data/recordings/role.jsonl` → that
role; `data/register/*` and `models.yaml` → **all**. A scenario is impacted when its baseline path touches a changed
block, or its request scores a changed intent. On save the impacted scenarios run all-mock in the background
(debounced 1 s, cancelled by the next save). The run bar of the place you are in shows
*"Your change touches 4 scenarios · 3 pass · 1 changed: r01 now routes to vp-ops"*. With under 200 scenarios, "all"
is cheaper than working out impact. The policy then runs all of them and labels it so.

### 22.10.4 Post-deploy smoke and canary

- **After a deploy** (Ship → Deploys, and `install.sh`): the `smoke:` scenarios run against the target through
  `SystemClient`, real mode, N = 1, only those with the target in `safe_on`. Smoke scenarios are chosen to write
  nothing but an audit line (refusals, lookups). A red smoke marks the deploy *unhealthy* and offers One-step rollback.
- **Canary** (later): the same smoke list on the canary slice, and the normalised outcomes compared with the old
  version's. A difference is shown like a baseline change.
- `package/manifest.yaml` `install.smoke` changes from prose (`"POST /intake (out of scope → refuse)"`) to scenario ids.

---

## 22.11 How it meets the other places (CHANGE)

| Place | Change |
|---|---|
| **Emulator** | `CaseRun` records transitions (gap 1); `decide()` continues past gates (gap 2); `recordingSink` for cassettes (gap 6); plug-in acceptance runs conformance fixtures (gap 5). The system map gains the Coverage and Replay overlays. |
| **Factory · Rehearse** | Rehearse's sample chips come **from scenarios** (one chip per scenario touching this recipe) and show the scenario's result. Rehearse stays the *interactive single-step view*; Scenarios is the *asserted, recorded, gating suite*. "Make this a scenario" on any rehearsal. |
| **Factory · recipe types** | A **ninth recipe type, *Fix until scenarios pass*** (builder crew): lead reads the failing report → maker edits project files → checker = `roof scenarios run --mode mock --verdict` → send-back on FAIL (round limit 3, budget frame) → owner gate shows the diff and any baselines to accept → finish line *"suite green in mock; real run queued"*. |
| **Intake** | The contract board's run bar (§ 11.2 "replays the 12 Acme samples on every change") **is** the scenario suite filtered to outcome level. Intent cards show a scenario count. |
| **Evals** | Unchanged in purpose. A failed real case offers both **Add to a golden set** and **Make a scenario**. The boundary is in D49. |
| **Ship** | Package composer gets a third gate block, **Scenarios**, in real mode (`PromotionGate.decide(…, scenarios:)`), required for staging and customer targets; mock allowed for the emulator target. Manifest gains `scenarios: {must_pass: all, mode: real, runs: 3, smoke: […]}`; `PackageChecks` gains *"Scenarios that must pass"*. Deploys runs smoke. |
| **New system** | Question 6's answers become draft scenarios; *Create project* writes `scenarios/` with them and the samples. |
| **Header** | The `Scenarios n/m · t ago` chip (§ 22.1). |

**Scenarios, Evals, Rehearse and the functional suite: who does what**

| | Question | Unit | Result | Runs |
|---|---|---|---|---|
| **Evals** | How often is *this part* right? | hundreds of items, one part (recogniser, matcher, extractor) | a rate with an interval against a bar | on demand, CI, Ship (real) |
| **Rehearse** | What does *this recipe* do with *this sample*, step by step? | one sample, one recipe | a lit path; expected vs actual decision | interactively |
| **Scenarios** | Does *the whole system* do the right thing for *this story*, every time, safely? | tens of stories, intake → people → end | pass / fail / changed per story + rules R1–R6 | on save (mock), CI, Ship (real), after deploy (smoke) |
| **Functional suite C1–C8** | Does *One Roof* work? | the app | pass/fail per category | One Roof's release gate |

---

## 22.12 Capabilities it proves (Check-mode capability map)

From *The Agent System Blueprint* § Framework capabilities. Scenarios is the place where these get **end-to-end**
evidence (each still lives in its own stage column):

| Stage | Capability | Proof in Scenarios |
|---|---|---|
| Intake | Routing · Restrictions as code · Input safety gate · Customer controls | outcome level on every sample; r07 (hidden text → person), r08 (encrypted → refused), r09 (bank change → person), r10 (payment → refused); `controls:` overrides |
| Factory | Orchestration engine · Validators and guards · Citation verifier · Review queues · Budgets per run · Circuit breakers · Outbox and idempotency | path level; R2, R4; faults `timeout`, `malformed`, `write_fails` |
| Agents | Routing by evidence · Cost and limits | budget level; mixed mode with a new model in one slot |
| Evals | Regression gates | baselines; the Ship scenario gate |
| Ship | Promotion rules · Install script (smoke) · Canary and shadow · Pinned models | Ship gate; `smoke:`; X3 |

---

## 22.13 Data model (NEW)

```swift
// OneRoofCore/Scenarios
struct Scenario: Codable, Identifiable, Equatable {
    let id: ScenarioID; var title: String; var tags: [String]; var extends: ScenarioID?
    var traces: Traces                      // useCase, intents, source: Source, issue: String?
    var request: ScenarioRequest            // .sample(String) | .inline(JSONValue)
    var controls: JSONValue?                // PUT /control overrides
    var people: [ScriptedAnswer]            // overrides Cast
    var faults: [Fault]
    var expect: Expectation
    var modes: Set<RunMode>; var safeOn: Set<TargetKind>
}
struct Traces: Codable, Equatable { var useCase: String?; var intents: [String]; var source: Source; var issue: String? }
enum Source: Codable, Equatable { case sample(String), newSystemQ6(Int), intakeExample(intent: String, index: Int),
                                  evalItem(set: String, id: String), failedCase(String), coverageHole(GraphRef), hand }

struct Expectation: Codable, Equatable { var outcome: OutcomeExpect; var path: PathExpect?; var budget: BudgetExpect? }
struct OutcomeExpect: Codable, Equatable {
    var decision: String?; var intentsPresent: [String]?; var recipe: String??; var ends: End?   // .person, .refusal, .finish
    var state: String?; var review: ReviewExpect?; var afterPeople: AfterPeople?; var reasonContains: String?
}
struct PathExpect: Codable, Equatable {
    var passes: [BlockID]                   // an ordered subsequence of the trace
    var wires: [WireExpect]                 // {from, to, when: Condition?}  (Condition from § 15)
    var avoids: [BlockID]
    var steps: [BlockID: StepExpect]        // result, mode (mock|real|no recording|fault), decidedBy
    var roundsMax: Int?
}
struct BudgetExpect: Codable, Equatable { var usdMax: Double?; var secondsMax: Double?; var modelStepsMax: Int?; var hostedCalls: Int? }

struct ScriptedAnswer: Codable, Equatable { var who: ReviewerID; var at: GateID; var answer: GateAnswer; var note: String?; var corrections: JSONValue?; var when: Condition? }
struct Cast: Codable { var people: [CastMember] }                    // defaults; members must exist in data/register/reviewers.json

enum Fault: Codable, Equatable {
    case timeout(at: BlockID, afterS: Double), error(at: BlockID, message: String), malformed(at: BlockID, text: String)
    case empty(at: BlockID), missingRecording(at: BlockID), slow(at: BlockID, ms: Int)
    case registerMiss(file: String, id: String), writeFails(at: BlockID, times: Int)
}
enum RunMode: String, Codable { case mock, mixed, real }
enum TargetKind: String, Codable { case emulator, staging, customer }

// Running
protocol ScenarioTarget {                                           // EmulatorTarget (in-process engine.call), ConnectedTarget (SystemClient)
    var kind: TargetKind { get }
    func reset() throws; func setControl(_ c: JSONValue) throws; func setSlot(_ role: String, _ s: Slot) throws
    func intake(_ request: JSONValue) throws -> JSONValue; func run(case id: String) throws -> JSONValue
    func decide(case id: String, _ a: ScriptedAnswer) throws -> JSONValue; func trace(case id: String) throws -> JSONValue
}
struct ScenarioRun: Codable, Identifiable {
    let id: String; let scenario: ScenarioID; let mode: RunMode; let target: TargetKind; let index: Int   // index for N-run
    var trace: [TraceStep]; var outcome: NormalisedOutcome; var expectations: [Finding]; var rules: [Finding]
    var usd: Double; var seconds: Double; var cassette: String?; var result: Result         // .pass .fail .changed .unsteady .skipped(String)
}
struct SuiteRun: Codable, Identifiable {
    let id: String; let mode: RunMode; let target: TargetKind; let projectHash: String     // sha of every project file
    var runs: [ScenarioRun]; var statics: [Finding]; var budget: SuiteBudget; var spentUSD: Double; var startedAt: Date; var seconds: Double
    var passed: Int { … }; var total: Int { … }                                            // the header chip
}
struct NormalisedOutcome: Codable, Equatable { … }                // § 22.6; the baseline file's shape
struct Baseline: Codable { var outcome: NormalisedOutcome; var acceptedAt: Date; var acceptedBy: String; var note: String; var projectHash: String }

protocol SystemRule { var id: String { get }; func check(_ run: ScenarioRun, _ ctx: RuleContext) -> [Problem] }      // R1–R6
protocol CrossPlaceCheck { var id: String { get }; func run(_ map: Graph, _ project: SystemProject) -> [Problem] }  // X1–X10
enum Impact { static func scenarios(touching changed: [String], in suite: [Scenario], baselines: [ScenarioID: Baseline], map: Graph) -> [ScenarioID] }
enum Coverage { static func count(_ runs: [ScenarioRun], over map: Graph) -> [GraphRef: Int] }
```

`RuleContext` carries the case's data class, each role's slot kind and provider, the recipe's budget, and which
blocks are verifiers, gates and writes (from the system map). Rules and checks are pure. The same lists run in the
place, the CLI and CI.

---

## 22.14 SwiftUI architecture (NEW)

```
OneRoofCore/Scenarios/
  Scenario.swift, ScenarioCodec.swift      // § 22.13; YAML via ProjectYAML; extends; cast merge
  ScenarioRunner.swift                     // runs a suite: fresh target per scenario, parallel (cores − 1), budget meter, N-run
  Targets/ EmulatorTarget.swift, ConnectedTarget.swift
  SystemRules.swift (R1–R6), CrossPlaceChecks.swift (X1–X10), Schemas.swift (X9)
  Baselines.swift, Normalise.swift, Impact.swift, Coverage.swift, Faults.swift (FaultPlan, Slot.Kind.fault), Drafts.swift
Sources/oneroof-scenarios/main.swift       // the CLI (§ 22.10); OneRoofCore only
OneRoof/UI/V2/Scenarios/
  ScenariosPage                            // Check: Suite · Rules · Static · Coverage · History
  ScenarioItemView, OutcomeDiffView        // one scenario: last runs, diff, Accept, Replay, Open in Build
  ScenarioHeaderChip                       // in V2Chrome next to RUNNING ON
  ScenarioWorkbench                        // WorkbenchModel.scenario over the system map
  Overlays/ CoverageOverlay, ReplayOverlay // ReplayOverlay = RehearseOverlay fed a ScenarioRun
```

- **`ScenarioStore`** (`@Observable`, one per open project): scenarios, cast, suite, baselines, last `SuiteRun`,
  `stale` (project hash changed since the last run), `running`. Watches `scenarios/` and the project folder (the same
  watcher the workbench uses for Graph ⇄ files).
- **On save** (`on_save: impacted`): `Impact` → `ScenarioRunner(mode: .mock)` off the main actor, debounced 1 s,
  cancelled by the next save. Results publish to the chip and to the active place's run bar.
- **Isolation:** each scenario gets `EmulatorEngine(project:, stateDir: nil)` with `recordingSink` set to the run's
  cassette. No scenario sees another's cases, `seen` hashes or slots. The user's emulator (Run a case, In flight) is
  never touched.
- **Performance budget:** the Acme suite (12 + faults) all-mock under **5 s** on an M1; X1–X10 under **50 ms**; on-save
  impact for one recipe edit under **2 s** to the chip. Relaxed and documented per the house rule if a phase misses.

---

## 22.15 Decisions (continues § 17)

| # | Decision | Why | Rejected |
|---|---|---|---|
| D45 | The place is called **Scenarios** (copy says "the system test"); under the line: Emulator · Scenarios · Learn | plain, one word, names its files; "Harness" already means the agent's Harness slot (§ 9.3), the blueprint's "exam harness" (Evals) and `SelfTestHarness` | Harness; System test (two words, wraps on the rail); Proving ground (long, sounds like Evals) |
| D46 | **Tiered running**: on every save, X1–X10 plus the *impacted* scenarios all-mock; mixed and real only on demand; real required at Ship | mock is free and takes seconds; real costs money and minutes | run everything on save; on demand only (failures found late) |
| D47 | **A shared cast** (`scenarios/cast.yaml`, people from `data/register/reviewers.json`) with **inline overrides** per scenario | the same reviewer answers in many stories; one place to change a default; the odd case stays readable in its own file | inline only (copied answers drift); cast only (one-off answers need a fake person) |
| D48 | Three expectation levels (outcome / path / budget), **loose by design**; the **baseline** holds the rest | expectations say what matters; baselines catch everything else without hand-writing it | full snapshots only (brittle); expectations only (misses drift) |
| D49 | **Scenarios ≠ Evals**: no rates or intervals in Scenarios, no multi-step stories in Evals; a failed real case can feed either | each answers its own question; no duplicated runner | one "test" place for both |
| D50 | **Rehearse reads scenarios**; it stays the interactive single-step view | one list of stories across the studio | a separate sample list per place |
| D51 | **Fresh in-process emulator per scenario** (`stateDir: nil`) | isolation, parallelism, determinism; the user's emulator state is never touched | one shared emulator reset between scenarios |
| D52 | Real answers from mixed and real runs go to a **per-run cassette**, never into `data/recordings/` unless promoted | the reference and the mocks stay what was reviewed | `record: true` into the project |
| D53 | Real mode runs **N = 3**; outcome and rules must hold **3 / 3**, path by **majority**; disagreement = *unsteady* and blocks Ship | language models vary; safety must not | single real run; pass-rate thresholds on safety rules |
| D54 | **Six system rules on every run**, not written per scenario | the blueprint's house rules cannot be forgotten in a new scenario | rules as optional assertions |
| D55 | Ship gets a **Scenarios gate in real mode**, next to exam bar and package check; mocks never promote (D18, D41) | whole-system proof before a customer sees it | exams alone |
| D56 | **Headless CLI** as its own SwiftPM executable (`oneroof-scenarios`, `roof scenarios`), exit codes and a Factory verdict file | Woodpecker and Factory crews call the same runner as the app | driving the GUI app in CI |
| D57 | A failed real case becomes a scenario **only after redaction** by the input gate's PII detector, and only if its data class may sit in the project | customer data never lands in a repo by one click | copying cases verbatim |
| D58 | **Coverage is shown, never a bar** | chasing a coverage number makes weak scenarios | a minimum coverage for Ship |
| D59 | **Faults only in mock and mixed**, never on a connected target; smoke runs only `safe_on` scenarios | testing must not harm a running system | fault injection in staging |
| D60 | **Schemas for every file places exchange** (X9), and the runtime's answers checked against the same schemas in smoke | the emulator and the runtime cannot drift unseen | trusting shared code alone |

---

## 22.16 Open questions

1. **Gate timeouts in scenarios.** Script `after: 72h` (the gate's `timeout`) with a fake clock, or leave timeouts
   to the Factory's builder-crew tests?
2. **Scenario of scenarios.** Multi-request stories (the same vendor sends an invoice, then a bank change), with the
   `seen` duplicate check in play: needed for v1 of the place, or later?
3. **Linear on failure.** Should a red scenario with an `issue:` comment on that issue (only on a change of result),
   or only show the link?
4. **Real-mode budget owner.** Who approves raising `suite.yaml` budgets: the run bar's estimate dialog, or a gate in
   the Factory fix-loop recipe?

---

## 22.17 Build plan (H phases, next to F0–F8)

H0–H2 need **no F phase**: they run on the 2.0.16 emulator and can start now, in parallel with F0. The visual phases
wait for the canvas.

| Phase | What ships | Depends on | Proof it is done |
|---|---|---|---|
| **H0 · Scenario core** | `OneRoofCore/Scenarios`: model, `ScenarioCodec` (YAML subset, `extends`, cast merge), `EmulatorTarget` on a fresh engine, outcome level, rules R3 R5 R6, normalised outcome; 12 Acme scenarios generated from `data/requests/` into `references/acme-2015/scenarios/` | 2.0.16 (E0–E4) | `ScenarioRunnerTests`: 12/12 pass all-mock in < 5 s; flipping r10's `decision` to `route` fails with *"r10-payment-refused: decision refuse, expected route"*; two runs give byte-identical normalised outcomes |
| **H1 · Path, budget, faults** | gap 1 (transitions recorded in `CaseRun`), gap 2 (`decide()` continues), path and budget levels, rules R1 R2 R4, scripted people + cast, `FaultPlan` + `Slot.Kind.fault` | H0; F0 for stable `BlockID`/`WireID` | r01 scenario passes all three levels incl. `checker → router when escalate`; `r01-matcher-times-out` ends with `regaff`, escalated; a test recipe wiring the warrant writer straight to a write fails R2 |
| **H2 · CLI, baselines, CI** | `oneroof-scenarios` + `roof scenarios`, JSON / JUnit / verdict out, exit codes, `accept`, `.baseline/`, Woodpecker `test-mac` step; C4 reads it | H0 (H1 for full baselines) | test-mac runs `roof scenarios run --project references/acme-2015 --mode mock` green on a PR; a recording edit turns one scenario *changed*, exit 1; `accept` makes it green and the baseline shows in the diff |
| **H3 · Cross-place checks and schemas** | X1–X10, `Resources/schemas/*`, gap 4 (models pinned) in the reference | F2 (`CanvasCheck` list, shared validators); X4 after F5 | `CrossPlaceCheckTests` (pass and fail per check); the reference passes all ten; `roof scenarios check` < 50 ms |
| **H4 · The place, Check mode** | `Place.scenarios`, Suite / Rules / Static / History tabs, item view with outcome diff and Accept, header chip, Replay on the system map | F4 (Rehearse overlay), F7 (system map) | C7 renders the place in both looks; a forced failure replays on the map with the divergent block red; **Open in Build** lands on that block |
| **H5 · Authoring and coverage** | `ScenarioWorkbench` (drag request, pins, cast, faults, budget frame), Coverage overlay, Draft-a-scenario on holes, sources from intake examples and New system Q6 | F1, F5, F7, F8, H4 | a scenario built only by dragging saves YAML equal to a hand-written one; Acme coverage shows its holes; drafting on one gives a passing ghost scenario |
| **H6 · Impact and on-save** | `Impact` from codecs, `ScenarioStore` on-save runs, run-bar line in every Build place | F0 codecs, F3, H2 | editing the guard in Factory updates the chip in < 2 s with only the docket scenarios run; Intake's contract-board run bar is the suite filtered to outcome |
| **H7 · Mixed and real** | gaps 5 and 6 (plug-in acceptance, cassette sink), mixed with replay, real with N-run and *unsteady*, suite budgets with a pre-run estimate and a hard stop, failed real case → redacted scenario | E7 slots, H2 | a mixed run with a local matcher replays byte-identically from its cassette; a real run over budget stops with exit 3; no line added to `data/recordings/` |
| **H8 · Ship, smoke, Factory** | Scenarios gate in the package composer and `PromotionGate.decide`, manifest `scenarios:`, smoke after deploy and in `install.sh`, contract check on the runtime's answers, ninth recipe type *Fix until scenarios pass* | F3, F6, H7 | a package with one failing real scenario cannot promote; staging smoke runs r11 / r10 / r03 and shows green; the fix-loop recipe turns a red suite green in mock within 3 rounds on a seeded bug |

Tests to add: `ScenarioCodecTests`, `ScenarioRunnerTests`, `SystemRuleTests` (one per rule, pass and fail),
`CrossPlaceCheckTests`, `BaselineTests`, `ImpactTests`, `FaultTests`, `NRunTests`, `ConnectedTargetTests` (with
`SystemClient.transport`), plus `ScenarioWorkbench` accessibility audits.
