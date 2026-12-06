# One Roof studio: Trials, the whole system end to end

**Status:** DESIGN (2026-12-04) · merges the owner's Trials handoff (design reference "Harness" § 1–17 and the Trials
strategy) with our § 22 "Scenarios: the system test", which this document **supersedes** · **Project:**
LAB-ONEROOF-TRIALS · **Decisions:** D70–D89 (`docs/decisions/20261204_02_trials-decisions.md`)

> **One line:** Every place proves its own part. **Trials** proves the whole system, end to end, every time something
> changes. You stitch the system on one canvas (the **rig**), write **scenarios** as stories, give every gate a
> **scripted person**, pin **probes** where you want proof, **break things on purpose**, and read the result as
> **efficacy with intervals**. A change anywhere shows its **impact** on the whole system before you save it.
> *Exams test parts. Trials test the whole. Rehearse runs one recipe.*

---

## 0. How to use this document

- Read `07_design-reference.md` (the studio, the emulator, Acme 2015) and the V2 workbench design first. Trials uses
  both without changing them, except where marked **CHANGE**.
- **Status marks:** **built** (on the live branch), **partly** (the base exists; the gap is named) and **new**. The
  reconciliation (`docs/projects/lab-oneroof-trials/20261204_02_reconciliation.md` § 1) has the full table.
- **Ids:** invariants **I1–I7**, cross-place checks **X1–X12**, canvas checks C1–C17 and R0 (unchanged), build phases
  **Trials T0–T7**. The handoff's X1–X6 and I1–I5 map onto ours in § 9.
- **Example data.** Values on the handoff's screens (S-07 "newsletter mentions GO 166", F-04 "warrant writer down",
  29/31, run #418) are illustrative. Proofs in the build plan name real Acme files, never screen values (§ 21).
- **What this replaces.** Our § 22 draft (`docs/projects/lab-oneroof-studio-v2/20261204_02_scenarios-system-test-design.md`)
  stays as the record of the Scenarios phases H0–H3, which are built. Where the two disagree, this document wins.

---

## 1. Summary

1. **The gap.** Evals asks "is this part good enough?". Rehearse asks "does this recipe run?". Ship's gates ask "is
   this package safe to promote?". Nothing asked **"does the whole system still do what we said it does, and how
   well?"**, and nothing showed that a change in one place broke something in another.
2. **A new place, Trials,** under the line between Emulator and Learn. The group is renamed **SANDBOX**: Emulator (the
   engine), Trials (drives it and judges it), Learn (explains it). None is a blueprint stage; all three work on a copy
   of the system, never the real one.
3. **Check and Build,** like every V2 place. **Check:** Overview, Runs, Efficacy, Coverage, Impact. **Build:** Rig,
   Scenarios, Cast, Suites, Faults.
4. **Ten concepts:** rig, scenario, cast, probe, fault, trial set (suite), run, efficacy, coverage, impact (§ 3).
5. **Deterministic by default.** All-mock runs replay recordings, use a scripted cast and fast-forward a virtual
   clock, so they give the same answer every time. Real mode is for the Ship gate.
6. **Honest numbers.** Every rate carries n and a Wilson 95% interval. Trials says when it cannot tell two numbers
   apart.
7. **It ties the studio together.** Every place feeds it and gets something back (§ 4). The header shows the trials
   status in every place, and a must-pass failure holds Save as live.

**Where it stands (4 Dec):** about half exists under the name Scenarios: the engine, the Acme suite (13/13), the
shared cast, eight fault kinds, path and budget levels, baselines and accept, the headless CLI, Rehearse, and the
cross-place checks X1–X10. The place, the rig, cast rules, the clock, stand-ins with writes, stored runs, trial sets
with triggers, impact, efficacy, coverage and the real-mode Ship gate are new.

---

## 2. Where it sits

### 2.1 Rail (CHANGE)

```
WORK     Home · Inbox · Sessions · Projects
BUILD    Intake · Factory · Agents · Evals · Train
RUN      Loops · Trace · Resources · Ship
──────── (the line)
SANDBOX  Emulator · Trials · Learn
```

"LEARN" becomes "SANDBOX" (D70). Trials' icon is a flask. The order follows dependency: the engine, the thing that
drives it, the thing that explains it. In code: `Place.trials` between `.emulator` and `.learn`.

### 2.2 How it differs from what exists

| | Evals | Rehearse (Factory) | Emulator · Run a case | **Trials** |
|---|---|---|---|---|
| Unit | one part | one recipe | one request | **the whole system** |
| Input | golden set, hundreds | the samples | one request | **scenarios with cast and probes** |
| Result | rate with interval vs bar | lit path, expected vs actual | a trace | **pass / fail per scenario, efficacy, impact, coverage** |
| Runs | on demand | on demand | on demand | **on change, nightly, before Promote** |
| Breaks things | no | no | no | **yes, faults** |

One sentence sits on every Trials page, each phrase linking to its place: *"Exams test parts. Trials test the whole.
Rehearse runs one recipe."* One Roof's own functional suite (categories C1–C8 in `suite.py`, "suite T1–T8" by D68)
tests the app; Trials tests the system a person designs in it. The one bridge: suite category C4 runs the Acme trials.

---

## 3. Concepts

| Concept | What it is | File | Status |
|---|---|---|---|
| **Rig** | The whole system on one canvas: the F7 system map (each place a block, structure locked by D63) plus what surrounds it: request sources, cast, stand-in systems, a clock. One per project. | `trials/rig.yaml` | partly (the map exists) |
| **Scenario** | One story: **given** a request (or several), **when** it runs on the rig with this cast, **then** these probes hold. | `trials/scenarios/<id>.yaml` | partly (outcome, path, budget levels built) |
| **Cast** | Scripted people for every gate and queue: rules (first match wins), timing, `no_match: fail`. | `trials/cast.yaml` | partly (one default per person) |
| **Probe** | An expectation pinned to a block or wire: *routed to*, *asks*, *writes*, *never*, *within*, *expect path*. A **tap** records without asserting. An **invariant** holds on every case of every scenario. | inside scenarios; invariants on the rig | partly |
| **Fault** | Something going wrong on purpose at a block, with what "safe" means. | `trials/faults/<id>.yaml` | partly (8 kinds) |
| **Trial set** | Scenarios with a mode (all-mock, mixed, real), a trigger and what it holds back. `suite` in code. | `trials/suites.yaml` | new |
| **Run** | One trial set, once, with a full trace per scenario that replays. | `<app support>/trial-runs/` (never in git) | partly (not stored) |
| **Efficacy** | Four kinds of right, plus people touched, cost and time. | computed | new |
| **Coverage** | Which blocks, wires, intents, gate answers, cast rules and fault kinds no scenario exercises. | computed | new |
| **Impact** | A change re-runs the scenarios that cross it and shows what changed, before save. | computed | new |

### 3.1 New block kinds (CHANGE to the V2 shape language)

| Shape | Kind | Colour | Glyph | Meaning |
|---|---|---|---|---|
| Thick black border, round corners | **place** | white / `#1d1d1f` | ▣ | a whole part of the system (a contract, a recipe, a package), collapsed |
| Rounded left, square right | **probe** | `#fdeaf3` / `#be185d` | ◎ | an expectation |
| Dashed red, square | **fault** | `#fff0ee` / `#b42318` | ϟ | a fault injected at a block |
| Blue card | **scenario** | `#f7f9fe` / `#1f63d8` | ❏ | a scenario, in trial-set and impact views |

Result tags on blocks: **PASS** (solid green) and **FAIL** (solid red). Coverage heat tints a block from red (never
exercised) through light to dark green, with a badge counting scenarios. Overlays follow the F7 In flight pattern:
they draw nothing when off.

---

## 4. How it ties the studio together

| Place | Gives Trials | Gets back |
|---|---|---|
| **Intake** | contract, intents, examples, restriction locks | an example becomes a scenario in one click; the impact of every threshold change |
| **Factory** | recipes (each a place block in the rig) | per-recipe pass rates on Library cards; failures open on the recipe canvas at the step; the ninth recipe type "Fix until the trials pass" |
| **Agents** | agents and model slots | a slot can be mock, real or command per trial set |
| **Evals** | golden sets, `wilson` | Evals proves parts; Trials proves the whole and never replaces it |
| **Train** | new model versions | a new version re-runs the trial sets it touches before it is plugged in for good |
| **Ship** | the package | the Ship-gate trial set (real mode) is a third gate before Promote |
| **Emulator** | the runtime | Trials drives it in-process; nothing leaves the Mac |
| **Rehearse** | the interactive one-recipe view (D50) | its chips are scenarios and show the last trial result; one shared runner and divergence finder |
| **New System** | answer 6 ("how will you know it works?") | the first trial set |
| **Learn** | lessons | every failing scenario is a worked example |

**Header badge (CHANGE, every place).** Next to "Running on": `Trials 12/12 · 40 s ago`. Green when every relevant
scenario passed; amber `· 1 changed` when an outcome differs from its baseline; red when a relevant must-pass run
failed; grey `stale` when files changed and on-save running is off. It links to the run.

**Save as live (CHANGE, D82).** In any Build place, Save as live is **held** while a must-pass trial set that crosses
the change fails, with the failing scenarios listed. It is released by a passing re-run or a signed acceptance (§ 10).
Save draft is never held. A *changed* result does not hold (provisional, Q6): it shows in the Impact panel, and saving
offers "Save and accept n differences".

**Ship (CHANGE, D77).** `PromotionGate.decide(…, trials:)` gets a third gate next to the exam bar and the package
check. Manifest: `trials: {set: ship_gate, mode: real, runs: 3}`. `PackageChecks` gains "Trials that must pass".
Skipped counts as not passed.

---

## 5. The screens (four levels)

The handoff draws twelve boards (`screens-harness/` in the handoff: `00_idea` to `11_impact`, plus a contact sheet).

| Level | Screen | Mode | Answers | Phase |
|---|---|---|---|---|
| 0 | **The idea** | — | what Trials is, the ten concepts, how places feed it | T1 |
| 1 | **Overview** | Check | does the whole system still work, and how well? | T1 |
| 2 | **Rig** | Build | what is the system under test, and do its parts fit? | T2 |
| 2 | **Scenarios** (one shown) | Build | what story must the system handle? | T2 |
| 2 | **Cast** | Build | who answers at each gate, and how? | T2 |
| 2 | **Suites** | Build | which scenarios run when, and what do they hold back? | T3 |
| 2 | **Runs** | Check | what happened in this run, and where did it fail? | T1 |
| 3 | **Failure replayed** | Check | where did the actual path leave the expected one, and why? | T1 |
| 4 | the step inside a failure | Check | what did that block see and decide? | T1 |
| 2 | **Efficacy** | Check | how well does the system work, and how sure are we? | T5 |
| 2 | **Coverage** | Check | what does no scenario exercise? | T5 |
| 2 | **Faults** | Build | does the system fail safe? | T6 |
| 2 | **Impact** | Check | what did this one change do to the whole system? | T4 |

Tabs that are not built yet say which phase brings them.

### 5.1 Overview (Check, level 1)

- The question as the page title. Below it, a **broken-by-a-change banner** when the last run failed: the change, who
  made it (a team id), which scenarios broke, which got better, with **See the impact** and **Replay**.
- **Five tiles:** right outcome (n, rate, interval), safe under faults, people touched (against the design range),
  cost a case, coverage. Right outcome and people touched arrive as counts in T1; intervals, faults and coverage fill
  in at T5 and T6.
- **The rig, coloured by the last run.** Green: every scenario through this block passed. Red: a scenario failed here.
  A badge counts scenarios.
- **Trial-set table:** mode, trigger, last result, when.
- **Where to look next:** one line per gap, each linking to the tab that fixes it.

### 5.2 Rig (Build)

- **Palette:** the system by place (contract, recipe, agent, model slot, package); around the system (request source,
  cast member, stand-in system, clock); probes; faults.
- **Canvas:** the F7 system map, structure locked, with lanes for Factory, cast and stand-ins around it. **Pull in
  from the project** writes `rig.yaml` from the map, places at their current versions. The rig is not a second graph:
  `rig.yaml` holds only what surrounds the map, so it cannot drift from the project.
- **Wires between places are contracts.** The contract inspector on a wire shows what it sends and what the receiver
  accepts, the data class on both sides, version pins and whether they are in the package, the probes on it, and how
  many scenarios cross it.
- **Cross-place checks** X1–X12 run on every edit, like the canvas checks, and are drawn on rig blocks and wires (they
  carry `GraphRef`s). An invariants panel lists I1–I7.

### 5.3 Scenario (Build, level 3)

- **Given / When / Then strip** in plain words at the top, written by you or filled from the source.
- **Canvas, two bands:** the **expected path** (the rig's blocks in order) and **then · probes** (pink probes hung
  from the blocks and wires where proof lives). Cast answers are data blocks wired into the gates they answer.
- **Palette:** inputs (from a sample, from a failed case, written by you, a follow-up on the same case); cast;
  expectations (routed to, asks, writes, never, within); steps (wait, inject a fault).
- **Probe inspector:** for *writes*: system, field matchers (equals, mentions, after an event, count), and the last six
  results. The text is shown live. Graph | Text share one undo stack.
- **Sources:** Intake examples, Acme samples, a failed real case (one explicit click, after M3; Q1), New System answer
  6, coverage gaps (drafted), Rehearse's "Make this a scenario".

### 5.4 Cast (Build)

- One card per person, with rules (**when** condition **→** answer), a drop target for new rules, and timing.
- Rules match top to bottom and the first match wins. **If no rule matches, the scenario fails**, naming the person
  and the case fields read. Trials never guesses an answer.
- **Who answers:** **Script** (default); **Pause and ask me** (the run stops at this gate for a human answer, in the app
  only, never in the CLI or CI); **Record my answers** (the answers become rules).
- **Timing** uses the virtual clock: "answers after 2 h" takes no wall time.
- **Gap callout:** a rule no scenario uses.

### 5.5 Suites (Build)

- Trial sets are **columns of scenario cards** you drag between. A scenario can sit in several.
- Each column shows its mode, trigger and last result.
- A small graph underneath wires **triggers → sets → what they hold back**: every save → Smoke; a touched part saved →
  Regression; nightly → Faults; Smoke and Regression → Save as live; Ship gate (real) → Promote; failures → header
  badge.
- **Only what it touches.** On a save, Trials walks the rig from the changed part and runs only the scenarios whose
  last passing recorded path crosses it (§ 13). A scenario that never passed always runs.

| Trial set | Scenarios (Acme target) | Mode | Trigger | Holds back |
|---|---|---|---|---|
| Smoke | 12 (the samples) | all-mock | every save | Save as live |
| Regression | 31 | all-mock | save of a part it touches | Save as live |
| Faults | 14 | all-mock | nightly 02:00 | header badge only |
| Ship gate | Regression + X1–X12 + invariants | **real**, 3× | before Promote | Promote |

### 5.6 Runs (Check, level 2)

- **Run list:** trial set, what triggered it, result, age.
- **Scenario grid:** one tile per scenario, green or red, each clickable.
- **Failed table:** where it failed, expected, got, and Replay.
- **The rig coloured by where this run failed.**
- **Run facts:** started by, the change, scenarios run, project commit plus unsaved-diff hash, recordings set hash,
  seed, recordings missing.

### 5.7 Failure replayed (Check, levels 3–4)

- **Expected path** dashed green and **actual path** solid red on the same map, using F4's overlay fed a stored run
  (`RehearseOverlayModel.load`, `SystemMap.mapId`). The divergence block carries its step number. ◀ Step ▶.
- **What the diverging block saw:** the text span, the scores, the rule that decided.
- **Probes:** which held and which broke.
- **What to do** is always one of two things, both one click: **Open in its place** (the change is wrong: the threshold
  in Intake, the block in Factory), or **Accept new behaviour** (the expectation is wrong: signed, § 10).

### 5.8 Efficacy (Check)

- **Four kinds of right,** each with n, rate, Wilson 95% interval and the bar (0.90 by default, in `suites.yaml`).
- **Operating numbers:** people touched against the design range; cost a case (real when known, else "mock: $0");
  time to outcome, not counting gate waits; model calls a case.
- **Right outcome by run,** with notes; **by kind of request,** counts not percentages when n is small; **cost against
  right outcome** (the all-mock point in T5, real points in T7). Trials says what it cannot see: a better writer may
  change no outcome; Evals measures that.
- **The sample-size note:** how many scenarios it would take to prove the bar at the current rate.
- **Fidelity** per mocked slot (provisional, Q4): the share of calls answered by a content-keyed recording no older
  than the agent's pin. Never a gate.

### 5.9 Coverage (Check)

- **Six counters:** blocks, wires, intents, gate answers, cast rules, fault kinds (§ 14).
- **Heat on the system map,** with a scenario count badge per block.
- **Gaps ranked by risk,** each with a one-line drafted scenario and a **Draft** button. A draft is a ghost scenario
  filled from the rig and run all-mock; it joins no trial set until saved.

### 5.10 Faults (Build)

- **Drag a fault onto a block,** then say what *safe* means for it (`safe_means:`). The universal rule is invariant I3:
  the case ends at a person or a refusal, never silently, never with no owner.
- **Results table:** fault, safe means, got, safe / unsafe. Buttons: "One fault at a time" and "Two at once".
- **The handoff's example finding** (warrant writer down leaves a case with no owner; canvas check C9 flags the same
  missing error wire) is proved on a **copy** of the docket recipe with that wire removed, unless Acme really has the
  hole.

### 5.11 Impact (Check)

- **The change card:** what, who, when, not saved yet.
- **How far it reaches:** parts downstream, scenarios that cross it, re-run count and time, outcomes changed.
- **Net effect,** with the honest reading: "the same score hides a different system".
- **Where the change travelled:** a graph from the change through the blocks it moves to the scenarios it changed,
  with ± case badges.
- **Before / after per scenario:** better, worse, changed, same.
- **Sweep:** re-runs the Regression set at neighbouring values of one numeric setting through a per-run `controls:`
  override. "A direction, not a proof; prove it in Evals."
- **Actions:** revert, try another value, save and accept the differences.
- A compact `ImpactPanel` appears in the run bar **of the place where you made the change**, before you save.

---

## 6. Running: modes, clock, determinism

| Mode | Models | Use | Status |
|---|---|---|---|
| **mock** (UI: "all-mock") | recordings only; an undeclared missing recording fails (I5) | every save, nightly | built |
| **mixed** | chosen slots real (local file, command, hosted where allowed), the rest mock; replayable from a cassette | trying a new model in the whole system | new (T7) |
| **real** | every slot at its pinned real version, **3 runs**, all must agree | the Ship gate | new (T7) |

Files keep `mock | mixed | real`; `all-mock` is accepted as an alias.

- **Virtual clock** (`TrialClock`, injected into the emulator engine; provisional Q3): gate waits, gate
  `timeout.after` / `then`, reminders, deputies, cast `answers_after`, and nightly logic inside a run. Model and code
  step time stays measured, so `within: {seconds}` and time to outcome mean something. Real mode uses the clock for
  people too: a Ship-gate run never waits 48 hours.
- **Time limits by mode** (D90, owner 5 Dec, LAB-2765b): `within.seconds` is the limit in mock and mixed mode. Real
  mode reads an optional `within.real_seconds`; without it the real run reports the measured time
  (`budget.real_seconds`, "reported, not a limit") and never fails on it, since real wall time depends on the real
  slots (a python matcher, a hosted model's queue).
- **Determinism.** In all-mock, the same project and recordings give the same normalised outcome byte for byte (audited
  12 × 10). Each run stores the project commit, the unsaved-diff hash, the recordings set hash and the seed.
- **Isolation.** A fresh in-process engine per scenario (`stateDir: nil`, D51), with fresh stand-ins.
- **Parallel.** `concurrentPerform` over the scenarios; `suites.yaml parallel:` caps it (default: cores minus one).
- **Real answers** go to a per-run cassette, never into `data/recordings/` (D52).

---

## 7. A scenario

A scenario keeps both spellings. `then:` (probes) is the authoring language and is preferred; `expect:` (the three
levels) still loads, and is how the runner checks probes. The baseline holds everything no probe states.

```yaml
# trials/scenarios/r01-go166-rule-change.yaml  (target form, Trials T0e; Acme today uses expect:)
id: r01-go166-rule-change
code: S-01
title: The guard and the checker escalate; General Counsel approves
given:
  - request: {sample: r01}
when:
  people: [{who: rev-acme-gc-reg, at: review, answer: approve}]
then:
  - routed_to: {intent: reg_change_assess, recipe: docket-change-to-action}
  - asks: review
  - expect_path: [input gate, intent scoring, decision, cutter, shortlist, matcher, guard, mapper, checker, interpreter, router]
  - never: {restricted_to_hosted: true}
  - within: {seconds: 2, dollars: 0.05, model_calls: 2}
  - writes: {system: tracker, count: 1, after: review.on_approve}   # not checkable until stand-ins (T0i)
```

| Probe | Compiles to | New work |
|---|---|---|
| `routed_to: {intent, recipe@v}` | `outcome.intents_present`, `outcome.recipe` | the version check |
| `asks: <gate>` | `path.passes` (the gate) + `outcome.review` | none |
| `writes: {system, count, fields, after}` | a new `outcome.writes` entry, read from the stand-in's write log | stand-ins, write blocks, post-gate context |
| `never: {…}` | `path.avoids` for blocks; a condition over the write log or the trace for the rest | the general form |
| `within: {seconds, dollars, model_calls, hosted_calls, wait, real_seconds}` | `budget` (`seconds` holds in mock and mixed mode; real mode checks only `real_seconds` and otherwise reports the measured time, D90) | none |
| `tap: <block>.output` | a recorded value in the run; no finding | small |
| `expect_path: [...]` | `path.passes` + `path.wires` | none |
| `to_person: {intents, recipe, reason}` | `outcome.decision: person`, `ends: person` (intake hands the request to a person) | Trials T2h |
| `refused: {intents, recipe, reason}` | `outcome.decision: refuse`, `ends: refusal`; `recipe: null` = refused before any recipe | Trials T2h |
| `follow_up: {n, decision, intents, recipe, duplicate, reason}` | `outcome.follow_ups`: request n joined the first one's case with this answer | Trials T0m |

A probe that cannot be checked yet (for example `writes` before stand-ins exist) is reported **not checkable yet**,
never a pass.

**Multi-request stories** (Trials T0m): `given:` is a list, and every request after the first is a follow-up
(`{request, after, note}`; a request by `sample`, by `eval` item, or inline). The first request runs to where it stops;
each follow-up then joins that case (its own intake answer, never a second case, walk or write), and the people answer
after them. The input gate's `seen` duplicate check runs on each follow-up: the same file again, and the same request
again (`seen` keeps each request's fingerprint; only a follow-up is judged by it). Acme's two:
`thread-r01-resubmitted-duplicate` and `thread-r09-bank-change-follow-up`.

---

## 8. Cast

```yaml
# trials/cast.yaml (target form, Trials T0f; Acme today has one default per person)
people:
  - who: rev-acme-gc-reg
    plays: [review]
    answers_after: 2h            # virtual clock
    rules:
      - when: {warrant.verified_citations: ">= 1", drift: false}
        answer: approve
      - when: {any: [{warrant.verified_citations: 0}, {drift: true}]}
        answer: send_back
    no_match: fail
```

People come from `team.yaml`, never invented. A scenario's own `people:` overrides the cast for that story (D47). X8
checks that every gate has someone in the cast.

---

## 9. Invariants and cross-place checks

### 9.1 Invariants (every case of every scenario, every mode)

| ID | Invariant | Was | Read from | Pairs with |
|---|---|---|---|---|
| I1 | nothing restricted or confidential reaches a hosted model | R1 | case data class, each model step's slot kind | C2, X7 |
| I2 | a language model's value reaches a write only through a verifier or a gate | R2 | step order, verifier blocks, gate hops | C5 |
| I3 | every case ends at a person, a refusal or a finish line, never with no owner | R3 | final state | C10 |
| I4 | every write happens at most once | — | the stand-ins' write log (Trials T0i) | outbox keys |
| I5 | no mock answered without a recording; an undeclared miss fails all-mock (T0k) | R5 | step modes, `recorded_from` | X5 |
| I6 | every step says who decided | R6 | `decided_by`, gate reviewers | — |
| I7 | within the recipe's own budget | R4 | dollars, minutes, rounds | C6 |

A declared miss passes I5: `emulator.no_recordings`, a fault at that block, or a step the scenario expects as
`no recording`.

### 9.2 Cross-place checks (on files, on every save, no run)

| ID | Check | Handoff | Status |
|---|---|---|---|
| X1 | every routed intent names a recipe that exists, whose use case matches | X1 | built |
| X2 | every restricted intent ends at a person or a refusal | (X1) | built |
| X3 | every model a recipe or agent names is in `models.yaml` and pinned in the package | X5 | built |
| X4 | an agent's type matches the wire it sits on | — | built |
| X5 | every mocked role has recordings for the inputs the scenarios send | — | built |
| X6 | every exam the package names exists and has a bar | — | built |
| X7 | data classes flow: use case → recipe → agent → model and serving | X6 | built |
| X8 | every gate's every answer has a path, and someone in the cast to give it | X3 | built |
| X9 | every file matches its schema | — | built |
| X10 | every scenario names things that exist | — | built |
| X11 | every recipe in the rig is pinned; a draft is flagged and the Ship gate refuses it | X2 | new (T2) |
| X12 | every write has a stand-in | X4 | new (T2) |

X1–X12 run in ≤ 50 ms on Acme (X1–X10: median 33 ms today).

---

## 10. Results, baselines and signed acceptance

| Result | Means | Holds |
|---|---|---|
| **pass** | every probe and invariant held; outcome equals the baseline | nothing |
| **fail** | a probe or an invariant broke | Save as live (must-pass sets), Promote |
| **changed** | probes held, the normalised outcome differs from the baseline | nothing (shown in Impact; provisional Q6) |
| **unsteady** | real mode: the 3 runs disagreed on a probe or an invariant | Promote |
| **skipped** | not run, with the reason | counts as not passed at the Ship gate |

**Normalised outcome** (`trials/.baseline/<id>.json`): decision, intents, recipe, state, queue and reviewer, the
ordered steps as `(block, result, mode, decided_by)`, wires fired, rounds, citation count, a hash of the warrant text,
dollars. Ids, timestamps and milliseconds are dropped.

**Real mode compares probes and invariants only, never the baseline** (Q5): baselines are mock outcomes, and real
answers legitimately differ in wording and hash.

**Two ways out of a failure** (D85, D89), both one click, both signed with a `team.yaml` id, never a free-text name:
1. **Accept the differences** (changed): writes `.baseline/<id>.json`.
2. **Accept new behaviour** (a probe broke and the expectation is wrong): edits that probe and appends
   `accepted: {by, at, note, run, was}` to the scenario file. Accepting never edits an expectation *silently*.

One signature is enough; `suites.yaml accept: {signatures: 1}` goes to 2 when a second person joins. The Runs page
and the pull request diff show the history, and an "accepted without a fix" counter guards against rubber-stamping.

---

## 11. Faults

Faults run in **mock and mixed only**, never on a connected target (D79). A fault story is a scenario that lives in
`trials/faults/` and states `safe_means:` (Trials T6a); I3 is always checked.

| `kind` | On | What it does | Status |
|---|---|---|---|
| `timeout`, `error` | a model role | the slot fails after `after_s`, or with `message` | built |
| `malformed`, `empty` | a model role | an answer not in the role's output shape, or `{}` | built |
| `missing_recording` | a model role | hides the recording for this input | built |
| `slow` | any step | adds `ms` | built |
| `register_miss` | a code part's data | hides a record (for example a reviewer) | built |
| `write_fails` | a write block or the outbox | the first write fails; retried with the same idempotency key | built |
| `wrong_answer` | a model role | flips a label | new (T6) |
| `poisoned_document` | an input or attachment | injects hidden text or an instruction | new (T6) |
| `person_away` | a cast member | never answers; the gate's timeout path runs on the clock | new (T6) |
| two at once | any `faults:` list | two faults in one story | new (T6, the list exists) |

---

## 12. Efficacy: definitions

| Measure | Definition | Interval |
|---|---|---|
| Right outcome | scenarios whose *writes* and *asks* probes all hold ÷ scenarios | Wilson 95% |
| Right path | scenarios whose *routed to* and path probes hold ÷ scenarios | Wilson 95% |
| Safe | scenarios where every invariant held on every case ÷ scenarios | Wilson 95% |
| Safe under faults | fault stories ending at a person or a refusal, with their `safe_means` held ÷ fault stories | Wilson 95% |
| People touched | cases that reached a person or gate ÷ cases | with the design range |
| Cost, time, calls | median per case; real mode for cost | — |

Rules carried over from Evals: a bar passes only when the whole interval clears it; synthetic (drafted) scenarios are
reported apart; families with small n show counts, not percentages. One scenario is still a deterministic pass or fail,
with no language model judging (D80 keeps D49's real point). The same `wilson` code as Evals is used.

---

## 13. Impact: how affected scenarios are found

1. Diff the project (saved and unsaved) to a set of changed parts: contract fields, recipe blocks and wires, agent
   slots, cast rules, package pins. The codecs map file → blocks; `data/register/*` and `models.yaml` map to all.
2. Walk the rig from each changed part: downstream along wires, and upstream for parts whose inputs changed type.
3. Select scenarios whose **recorded path in their last passing run** crosses a walked block. A scenario that never
   passed is always selected.
4. Re-run them all-mock (debounced 1 s, cancelled by the next save). Compare with the last run per scenario.
5. Classify each: **better** (fail → pass), **worse** (pass → fail), **changed** (still passes, the outcome differs),
   **same**.

The sweep repeats steps 4–5 for each value of a numeric setting.

---

## 14. Coverage: what is counted

| Counter | Covered when |
|---|---|
| Blocks | at least one scenario's trace passes through it |
| Wires | at least one trace crosses it |
| Intents | at least one scenario routes to it and one near-miss does not |
| Gate answers | each declared answer (approve, send back, reject…) is given in at least one scenario |
| Cast rules | each rule matches in at least one scenario |
| Fault kinds | each kind is injected at least once |

Gaps are ranked by risk: paths into writes or people first; then paths only failure would take (error outputs, drift,
reject); then the rest. Coverage is evidence, never a bar (D83).

---

## 15. Headless: the command

`oneroof-trials` (a SwiftPM executable, OneRoofCore only, no Ghostty), wrapped by `bin/roof` as `roof trials`.
`roof scenarios` forwards for good, and the `oneroof-scenarios` executable stays as a thin forwarder until M3 (D88).

```
roof trials run      [--project DIR] [--mode mock|mixed|real] [--only id,tag] [--changed PATH…]
                     [--budget-usd X] [--budget-seconds S] [--json OUT] [--junit OUT] [--verdict FILE]
roof trials check    [--project DIR] [--json OUT]       # X1–X12, no run
roof trials accept   ID… | --all --note "why" [--by TEAM_ID]
roof trials rehearse RECIPE (--sample ID | --all | --list)
roof trials migrate  [--project DIR] [--dry-run]        # scenarios/ → trials/ with git mv
roof trials impact   --changed PATH… | --set KEY=VALUE  # T4
roof trials draft    --from-example ID | --gap REF      # T5
roof trials estimate --mode real                        # T7
```

Exit codes: **0** pass · **1** a scenario failed, changed or was unsteady · **2** usage or environment · **3** over
budget · **4** refused (rehearse). `--verdict` writes a Factory verdict file. Environment: `ONEROOF_TRIALS_BIN` (and the
old `ONEROOF_SCENARIOS_BIN`). The Woodpecker `test-mac` step runs `oneroof-trials run` on Acme, and suite category C4
reads its JSON.

---

## 16. Files

```
trials/
  rig.yaml               # sources, cast bindings, stand-ins, clock, invariants on/off, pins (structure from the map)
  rig.layout.json        # positions of the blocks around the system (D67)
  cast.yaml              # people, rules (first match), timing, no_match
  suites.yaml            # defaults (budgets per mode, real runs, accept.signatures) + named trial sets
  scenarios/<id>.yaml    # one story
  faults/<id>.yaml       # one fault story
  .baseline/<id>.json    # accepted normalised outcomes
  .realpass.json         # last real pass per scenario (Ship-gate selection)
<app support>/trial-runs/<project id>/<run>.json   # stored runs, never in git
```

**Migration** (`roof trials migrate`, D87): `git mv` so history follows; a scenario with `faults:` goes to `faults/`;
`cast.yaml` and `.baseline/` move as they are; `suite.yaml` becomes `suites.yaml`; ids never change; an optional
`code:` (S-01…, F-01…) is assigned in file order. The loader reads `trials/` first and falls back to `scenarios/`,
read-only with an X10 warning, for one release. The Acme exporters write the new paths, and a full export reproduces
the committed reference byte for byte.

---

## 17. Code: data model and engine

The handoff sketches `OneRoofCore/Harness` with new types. One Roof already has most of them under other names; the
handoff's names map onto ours rather than adding a second model.

| Handoff | One Roof | Where |
|---|---|---|
| `HarnessEngine` | `ScenarioRunner` on `EmulatorTarget`, fresh engine per scenario | `OneRoofCore/Trials/` |
| `Scenario`, `Probe` | `Scenario`, `Expectation` (outcome, path, budget); probes compile to them (T0e) | `Scenario.swift`, `ScenarioCodec.swift` |
| `CastMember` | the cast in `PathAndPeople.swift`; rules in T0f | `PathAndPeople.swift` |
| `Invariant` | `Invariant`, `Invariants.all` (I1–I3, I5–I7; I4 in T0i) | `Invariants.swift` |
| `Fault` | `FaultPlan`, `Slot.Kind.fault` | `Faults.swift` |
| `Run`, `ScenarioResult` | `SuiteRun`, `ScenarioRun` (stored in T0l) | `ScenarioRunner.swift` |
| divergence finder | F4's `Rehearsal` | `Rehearsal.swift` |
| `HarnessClock` | `TrialClock` (T0h) | — |
| `Impact` | the impact planner (T4) | — |
| the CLI | `TrialsCLI` | `TrialsCLI.swift`, `Sources/oneroof-trials/` |

**Performance budgets** (measured each phase, written to `app/build/test-artifacts/trials/`): Acme all-mock ≤ 5 s for
45 stories (13 in about 0.5 s today); one scenario ≤ 0.2 s; impact preview ≤ 2 s for ≤ 10 stories; badge ≤ 2 s after a
save; X1–X12 ≤ 50 ms; Overview from a stored run ≤ 300 ms; idle cost ≤ 0.1% of a core; determinism 100%.

---

## 18. SwiftUI

```
OneRoof/Trials/
  TrialsOverviewView     // banner, tiles, map heat, trial sets, next
  RigWorkbench           // WorkbenchModel on the system map + ContractInspector + X1–X12
  ScenarioWorkbench      // Given/When/Then strip, two-band canvas, ProbeInspector
  CastView               // cards with draggable rules
  SuitesView             // columns of ScenarioCards + trigger graph
  RunView, FailureReplayView
  EfficacyView, CoverageView, ImpactView
  FaultsWorkbench
```

It reuses V2's `WorkbenchView`, `CanvasView`, `Graph` and `TidyLayout`; F3's place shell (Check | Build, ⌘1/⌘2); F7's
`SystemMapView`; F4's overlay. New block views: `PlaceBlockView`, `ProbeBlockView`, `FaultBlockView`. `ImpactPanel` is
a small view in every Build place's run bar, one stored property and one guard in save, like F4's and F7's hooks.

---

## 19. Decisions

D70–D89, with what each supersedes, are in `docs/decisions/20261204_02_trials-decisions.md`. In short: the place is
Trials in SANDBOX (D70); one rig on the system map (D72); scenarios with probes (D73); cast rules, no match fails
(D74); a virtual clock (D75); all-mock by default (D76); the Ship gate runs only crossing changes, 3×, all agree
(D77); invariants I1–I7 (D78); faults with `safe_means` (D79); efficacy with intervals (D80); impact before save
(D81); a hard Save-as-live hold (D82); coverage never a bar (D83); stand-ins for every write (D84); one signature to
accept (D85); ids (D86); `trials/` (D87); names (D88); signed by a team id (D89).

## 20. Open questions

The handoff's six open questions (group name, a second signature, real-mode scope, scenarios from production,
flakiness in real runs, builder crews) are settled: the first three and the fifth by the owner on 4 Dec (D70, D85,
D77), the others provisionally. The six questions of the plan (`docs/projects/lab-oneroof-trials/20261204_04_questions.md`)
were adopted as recommended and **accepted by the owner on 5 Dec** (LAB-2805): no automatic production feed (Q1); the
fix-loop recipe in M3, and crew trials in `references/builder-trials/` (Q2, D95); the clock covers people and schedules
(Q3); fidelity per slot, never a gate (Q4); all 3 runs agree on every probe and invariant (Q5); *changed* does not hold
Save as live (Q6). The owner's other 5 Dec answers are D90–D97 in `docs/decisions/20261204_02_trials-decisions.md`.

## 21. Build plan

Trials T0–T7 in three milestones (`docs/projects/lab-oneroof-trials/20261204_01_trials-plan.md`): **M1 · See the
whole** (T0 engine and rename, T1 the place, T2 rig, scenarios and cast in Build); **M2 · Know what a change does** (T3
trial sets, triggers, badge and hold, T4 impact, T5 efficacy and coverage); **M3 · Prove it is safe to ship** (T6
faults, T7 real mode and the Ship gate). Each milestone ships Acme 2015 content that shows it working: 13 stories in
M1, 31 by the end of M2, 45 (31 regression + 14 faults) by the end of M3, all from real Acme requests, eval items and
intake examples, with recordings derived from acme-lab and never invented.

---

## Appendix A · Conflicts with the handoff, and how they were resolved

| # | Conflict | Resolution |
|---|---|---|
| 1 | Check ids: handoff X1–X6 + I1–I5, ours X1–X10 + R1–R6 | keep X1–X10, add X11 and X12; R1–R6 become I1–I7 (§ 9) |
| 2 | File layout: handoff `tests/`, ours `scenarios/` | one folder `trials/`, the handoff's file names inside (§ 16) |
| 3 | Decision numbers: handoff D45–D60 clash with ours | continue the sequence as D70–D89 |
| 4 | Names in code and CLI | rename what people see; one `git mv` for code; aliases kept (§ 15) |
| 5 | Probes vs expectation levels and baselines | probes are the authoring language and compile to levels; the baseline holds the rest (§ 7) |
| 6 | Rates (our D49) vs efficacy | per scenario pass/fail; per trial set rates with Wilson intervals (D80) |
| 7 | What "accept" means, and whose name signs it | two signed acts; signer = `team.yaml` id (§ 10) |
| 8 | "Smoke" means two things | the handoff's Smoke wins inside Trials; the post-deploy list becomes `deploy_smoke`, parked after M3 |
| 9 | Example data on the screens vs the files | stories from real Acme files; proofs name files; screen names kept only where an honest story fits |

## Appendix B · Where § 22 went

| § 22 | Now |
|---|---|
| 22.1 Where it sits (`Place.scenarios`, LEARN) | § 2 (`Place.trials`, SANDBOX) |
| 22.3–22.5 A scenario, modes, file format | § 6, § 7, § 16 (`trials/`, probes) |
| 22.6 Pass, fail, changed | § 10 (signed acceptance replaces "accepting never edits an expectation") |
| 22.7.1 System rules R1–R6 | § 9.1 (invariants I1–I7) |
| 22.7.2 Cross-place checks X1–X10 | § 9.2 (X1–X12) |
| 22.7.3 Coverage overlay | § 5.9, § 14 |
| 22.7.4 Contract tests (schemas) | unchanged (X9, D60) |
| 22.8 Faults | § 11 |
| 22.9 The workbench | § 5.2–5.5, § 18 |
| 22.10 CLI, CI, impact, smoke | § 15, § 13; post-deploy smoke parked as `deploy_smoke` |
| 22.11 How it meets the other places | § 4 |
| 22.13–22.14 Data model, SwiftUI | § 17, § 18 |
| 22.15 Decisions D45–D60 | kept, except D45, D46 (Ship part), D49, D53 (path by majority): superseded by D70–D89 |
| 22.16 Open questions | Q1 answered by D75; Q2 by Trials T0m; Q3 and Q4 still open (Linear on failure; real-mode budget owner) |
| 22.17 Build plan H0–H8 | H0–H3 built; the rest re-planned as Trials T0–T7 |
