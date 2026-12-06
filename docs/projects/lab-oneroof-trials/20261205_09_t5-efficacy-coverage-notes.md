# Trials T5 efficacy, coverage and fidelity: notes for review

**Status:** rebased onto live aeb66921 (T0i + T0j stand-ins, T2b–T2d rig workbench), built in worktree `lab-oneroof-trials-t5-efficacy-coverage` (branch `wt/lab-oneroof-trials/t5-efficacy-coverage`), not landed · **Date:** 2026-12-05 · **Workstream:** LAB-ONEROOF-TRIALS (T5a: LAB-2721 · T5b: LAB-2722 · T5c: LAB-2563 · T5d: LAB-2564 · T5e: LAB-2723)

> **One line:** Efficacy, Coverage and Fidelity are now read from stored runs. Efficacy gives four kinds of right, each
> with n and a Wilson 95% interval, a bar that passes only on the whole interval, a sample-size note, synthetic
> scenarios reported apart, families and operating numbers. Coverage gives six counters, heat on the system map, gaps
> ranked by risk, and a Draft button that writes a ghost through the F4 draft path. Fidelity is a column per mocked slot
> and never gates anything. The Overview's coverage and safe-under-faults tiles are live. On Acme's 14 every number
> matches a hand count of the run's JSON.

## What was built

| Piece | Where |
|---|---|
| Efficacy core: `EfficacyMeasure` (k, n, Wilson `Rate`, `BarVerdict`, the sample size needed), families, operating numbers, by run, cost points, synthetic apart | `app/Sources/OneRoofCore/Trials/Efficacy.swift` (new) |
| The Overview's tiles from efficacy and coverage (`TrialsOverview.applyT5`) | `Trials/EfficacyOverviewTiles.swift` (new) |
| Coverage: six counters, a scenario's path in map ids, heat, gaps ranked by risk, a draft plan per gap | `Trials/Coverage.swift` (new) |
| Draft a gap: the variant, an all-mock run, F4's `Rehearse.draft`, written as a ghost | `Trials/CoverageDraft.swift` (new) |
| Fidelity per mocked slot | `Trials/Fidelity.swift` (new) |
| Place state (`TrialsT5State`), the Efficacy page, the Coverage page | `OneRoofWorkbench/Trials/TrialsCheckT5.swift`, `EfficacyPage.swift`, `CoveragePage.swift` (new) |
| Shared files (additive, small) | `TrialsPlaceModel.swift`: Efficacy and Coverage tabs built (`comes` nil), one stored property `t5`, three lines in `select`. `TrialsPlaceView.swift`: two `case` lines. |
| Tests | `EfficacyTests` (6), `CoverageTests` (7), `FidelityTests` (4), `TrialsT5ViewTests` (2). Two assertions in `TrialsPlaceViewTests` changed (see choice 14). |

Nothing in `Scenario`, `ScenarioRunner`, the codec, `CastRules`, `RunStore`, `TrialsCLI`, `Rig`, the emulator or the
canvas was touched.

## After the rebase onto T0i + T0j and T2b–T2d (live aeb66921)

The coordinator's first landing attempt failed 6 of 134 tests on the new live. Each failure came from the new data, not
a bug. I redid the independent raw-JSON recount on a fresh run (`roof trials run`, run #1, the Python script in this
lane's scratchpad):

| Measure | Before T0i | Hand count now | Computed now | Why it moved |
|---|---|---|---|---|
| Right outcome | 13 of 13, 1 not checkable | 13 of 13, 0 not checkable | 13/13 = 100% [0.77, 1.00], `notCheckable` 0 | r01's `writes` probe now checks against the stand-ins' write log and holds (one compliance-tracker write) |
| Right path / safe | 13 / 13 | 13 / 13 (I4 joins the invariants and holds) | 13/13 · 13/13 | — |
| Safe under faults | 1 of 1 | 1 of 1 | 1 of 1 [0.21, 1.00] | — |
| People touched | 10 of 13 | 10 of 13 | 10/13 | — |
| Blocks | 28/32 | 30 of 34 | 30/34 | the two write blocks, `docket-change-to-action/tracker_task` (r01, r02, the deputy story) and `document-to-record/record_write` (r04, r06), are on the map and both exercised |
| Wires | 31/43 | 33 of 45 | 33/45 (73%) | `tracker_task>finish` and `record_write>finish` are crossed by the same stories |
| Intents / gate answers / cast rules / fault kinds | 4/9 · 5/12 · 6/13 · 1/8 | the same | the same | — |
| Fidelity | fast-reader, matcher, warrant-writer 3/3; strong-reader 1/2 | the same | the same | — |
| Uncovered blocks and wires, gaps | 4 blocks, 12 wires, 35 gaps | the same lists | the same | the write blocks are covered, so no new gaps |

The sixth failure was the T1 place open, at 330.7 ms against 300. Lane B's run files are bigger (1.3 MB), and the T1
core overview alone now takes 227.5 ms. I fixed it by doing less, not by relaxing the budget:
- Only what the Overview's tiles need is made on select: efficacy without the by-run chart, and coverage's counters and
  gaps.
- Right outcome by run, the run comparison, fidelity and the heat canvas are made when the Efficacy or Coverage tab
  opens (`TrialsT5State.completePages`, from `tab`'s `didSet`).
- `Coverage.latestPerSet(except:)` no longer decodes the selected run a second time.

The place now opens in a median of **266.5 ms**. The T5 core takes 71.3 ms and the place's T5 work 67.6 ms.

The rig workbench (T2b–T2d) conflicted in three small places, all resolved by keeping both sides:
- `TrialsTab.comes`: Rig, Efficacy and Coverage are all built.
- The tab `switch` in `TrialsPlaceView`.
- `tab`'s `didSet`: `openRig()` and `t5.completePages()`.

`TrialsPlaceViewTests`' tab list now expects Overview, Rig, Cast, Runs, Efficacy and Coverage as built, and T2, T3, T6
and T4 as still to come.

**Verification on aeb66921** (all under the shared lock):
- The filter `Efficacy|Coverage|Fidelity|TrialsT5|TrialsPlace|TrialRunStore|StandIn|Trials|Scenario|CastPage|Rig`: **166
  tests, 0 failures**.
- `bash tests/run.sh`: **86 passed, 0 failed**.
- `roof trials run --project references/acme-2015 --mode mock`: **14/14, 0 failed, 0 changed**.
- `oneroof-check`: clean, **0 warnings**.

## Hand counts against computed numbers (Acme 2015, all-mock, run #1, 14 scenarios; before T0i)

I read the stored run's JSON scenario by scenario: findings, `outcome.end`, the intake answer, `case.intake_trace`
scores, hops and answers. `EfficacyTests.handCount` repeats that count from raw JSON without using `Efficacy`.

| Measure | Hand count | Computed |
|---|---|---|
| Stories / fault stories | 13 / 1 (F-01 `r01-matcher-times-out`) | 13 / 1 |
| Right outcome | 13 of 13 (r01's `writes` not checkable until T0i) | 13/13 = 100% [0.77, 1.00], not proven at 0.90, about 35 needed, 1 not checkable |
| Right path | 13 of 13 | 13/13 = 100% [0.77, 1.00] |
| Safe | 13 of 13 (I1–I3, I5–I7 and `never.restricted_to_hosted` held) | 13/13 = 100% [0.77, 1.00] |
| Safe under faults | 1 of 1 (F-01 ends with a person, invariants held) | 1 of 1 [0.21, 1.00] |
| People touched | 10 of 13 (r08, r10, r11 refused) | 10/13 |
| Families | document_processing 6 (5 to a person), regulatory_dockets 5 (5), out_of_scope 1, restricted_finance 1 | the same, all shown as counts |
| Gate answers | docket approve; document-to-record approve, correct, escalate; lookup approve | 5/12 |
| Cast rules (answered `by: cast`) | vp-asset, dir-compliance, ciso, regaff, ap, procurement | 6/13 |
| Intents (routed and a near miss) | reg_change_assess, reg_obligation_question, reg_filing_deadline, doc_invoice_process | 4/9 |
| Fault kinds | timeout | 1/8 |
| Blocks | all except the refinement and the three `end` blocks | 28/32 |
| Wires | 12 never crossed (listed in `CoverageTests`) | 31/43 (72%) |
| Heat, docket matcher | r01, F-01, r02, the deputy story | 4 |
| Fidelity | fast-reader 3/3, matcher 3/3, warrant-writer 3/3, strong-reader 1 recording + 1 miss | 3/3 high, 3/3 high, 3/3 high, 1/2 mixed; judge and intent-refiner have no calls |

Checks on forced copies of Acme:
- **Intake threshold 0.85 → 0.80:** r03's near miss becomes present, so right path is 12/13 = 92% [0.67, 0.99] and right
  outcome stays 13/13. `intents_present` counts as a path finding.
- **r11 expects route:** right outcome and right path are both 12/13, safe stays 13/13. By run reads 13 then 12, with the
  note `r11-out-of-scope.yaml`, and the page says "Cannot tell run #2 from run #1 on right outcome: their intervals
  overlap."
- **An accepted draft (tags `draft`, `coverage`):** the main group stays at 13 and the synthetic group is 1 of 1. The
  by-run chart leaves the draft out.
- **29/31** gives [0.79, 0.98], which equals `EvalStats.wilson` to 1e-12. The note reads "31 scenarios can't tell 94% from
  79%", followed by the computed number needed.

## Proof
- **Tests, full package:** see "Final counts" at the end of this file.
- **Budget:** efficacy (with by run), fidelity and coverage from a stored run on Acme take a median of **61.1 ms**
  (budget 100 ms, debug build, under the shared lock; `app/build/test-artifacts/trials/t5-efficacy-coverage.txt`). The
  place's whole T5 refresh for run #2, including the heat canvas, takes **88.5 ms**. The T1 open test (≤ 300 ms), which
  now includes the T5 refresh, still passes.
- **Drafting:** I drafted the "review → reject (docket-change-to-action)" gap, the General Counsel reject. It writes
  `trials/scenarios/gap-docket-change-to-action-review-reject.yaml` with `ghost: true`, tags `[draft, coverage]` and
  `traces.source: {kind: coverage, ref: gate_answers:…}`. The scenario loads with no problems and the suite skips it as a
  ghost. Its run reached the gap: after the people, the state is `rejected`. After the ghost line is deleted, it passes,
  gate answers go from 5/12 to 6/12, the docket `end` block becomes covered, and Efficacy reports it as synthetic.
- **Cast-rule draft:** `rev-acme-gc-reg#0` (approve when citations ≥ 1). The draft leaves `people:` out because the cast's
  first rule matches r01's case. Once accepted, cast rules go up by exactly one, from 6/13 to 7/13.
- **Fault-kind draft:** the `error` gap gives a ghost that injects `{kind: error, at: matcher}`.
- **Reference:** a draft on the read-only reference is refused with the read-only reason, both in core and on the page.
- **Snapshots:** in `app/build/test-artifacts/trials/` (gitignored). I compared them by eye with `08_efficacy.png` and
  `09_coverage.png`:
  - `trials-8-efficacy-{light,dark}.png`: four kinds of right with interval bars and the dashed 0.90 bar, the amber
    sample-size note, operating numbers, by run (#1 13, #2 12), families as counts, cost against right outcome (the
    all-mock point plus two greyed T7 points), and the fidelity table.
  - `trials-9-coverage-{light,dark}.png`: six counters with bars, the whole map in heat (red refinement and `end`, green
    elsewhere, a badge per block), the gaps column with Draft buttons, the drafting box, and the foot bar
    ("72% of wires · 35 gaps · the riskiest …").
  - `trials-1-overview-t5-{light,dark}.png`: live tiles.
- **`roof trials run --project references/acme-2015 --mode mock`** and **`oneroof-check`**: see "Final counts".

## Choices made (recorded, not asked)

1. **Which finding counts for which kind of right.**
   - *Outcome:* decision, ends, state, review.*, reason, after_people.*, writes, never.writes, people, cast.
   - *Path:* decision, intents_present/include, recipe, recipe.version, path.*.
   - *Safe:* I1–I7 (and legacy R ids) plus `never.restricted_to_hosted`.
   - `decision` counts for both outcome and path, because `routed_to` compiles to it and it is also the outcome.
   - `request` / `scenario` (a broken script) count for both.
   - `budget.*` counts for neither: it feeds the operating numbers.
2. **Not checkable** (a `writes` probe before T0i) counts on what *was* checked. The page shows "n with writes not
   checkable yet (T0i)". It is never treated as a pass of the writes probe itself.
3. **Fault stories** (tag `fault` or a `faults:` list) form their own n for safe under faults. They are left out of right
   outcome, right path, safe, families, operating numbers and fidelity, because a fault story is about failing safe.
4. **Safe under faults** without `safe_means` (that comes in T6): the case ended at a person or a refusal and every
   invariant held. `safe_means.*` findings are ANDed in once T6 writes them.
5. **Synthetic** means a tag in {draft, synthetic, drafted, coverage, rehearsal, generated} or a source kind in
   {rehearsal, coverage, synthetic, generated, draft}. These are never pooled with the main group.
6. **Small n** is under 10. Families below it show "6 of 6", never "100%". A headline measure below it shows "1 of 1 [0.21,
   1.00]", keeping the interval and dropping the percentage.
7. **The sample-size number** is the smallest n at which the Wilson lower bound at the current rate reaches the bar. It is
   nil (with "the rate itself has to rise first") when the rate is at or below the bar.
8. **The bar** is `bar:` (or `efficacy.bar:`) in `trials/suites.yaml` when T3 writes one, otherwise 0.90. **The design
   range** is `design.people_touched: [lo, hi]` in `trials/rig.yaml`. Acme has none, so the page says "no design range
   set". I left rig.yaml alone because lane A owns it.
9. **Operating numbers are medians**, as the task says (the handoff shows a mean of 2.1 model calls). Time is the crew
   steps' milliseconds; gate waits run on the virtual clock and are not counted. Mock cost reads "mock: $0".
10. **"Cannot tell"** means the two runs' right-outcome intervals overlap. That is the only comparison made (the last two
    runs up to the selected one).
11. **Coverage runs:** the latest stored run of each `set`, with the selected run standing in for its own set. Each
    scenario is counted once, from the newest run that ran it. Named suites arrive in T3, so today that means `all` plus
    any `only …` runs.
12. **Coverage definitions:**
    - *Blocks and wires:* the full F7 map (recipes open). A scenario's path is its intake steps, then where intake sent
      it, then the case's steps and every hop, with both ends of each wire.
    - *Gate answers:* counted **per recipe gate** (3 recipes × 4 answers = 12), not once for the shared id `review`.
    - *Intents:* a near miss is "scored by the recogniser, not present".
    - *Cast rules:* strict. Only an answer given `by: cast` counts (the Cast page's count). A scripted answer does not.
    - *Fault kinds:* `Fault.Kind.allCases` (8).
13. **Risk tiers:**
    - *Tier 1:* gate answers, cast rules, and blocks or wires into a write, person or gate block.
    - *Tier 2:* fault kinds, wires only failure takes (error, escalate, drift, reject, refuse, fail, timeout, missing,
      deputy, send-back, into refused), and blocks reached only by such wires.
    - *Tier 3:* the rest.
    - A gate answer's own wire (`review.on_reject`) is not listed a second time.
14. **Changed T1 assertions:** the Overview's right-outcome tile now counts outcome findings over the 13 stories rather
    than passed/total (14). `TrialsPlaceViewTests` expects "13 / 13" on the threshold copy (r03 broke its path, not its
    outcome). The tab-phase list loses the two "T5" entries.
15. **Draft plans per gap kind:**
    - *Gate answer:* the same person, scripted to give the missing answer, on a scenario that reached that gate.
    - *Cast rule:*
      - When the cast's own rule would answer the base's case, the draft leaves `people:` out so the cast answers.
      - Otherwise it scripts the answer and says the rule's condition needs a case that meets it. `reaches` is false,
        because a scripted answer does not count for the rule.
    - *Intent never routed:* a sample whose answer key expects it.
    - *Intent with no near miss:* the routed scenario with `controls.intent_threshold` just above its score.
    - *Fault kind:* a routed sample with that fault at a model step (slow at the first step, register_miss on the
      reviewer, write_fails at a write block or the outbox).
    - *Failure branch out of a model block:* that block timing out.
    - *Anything else:* a ghost from the scenario that reaches the block before it, labelled "change its request so it
      takes this path".
    - Every draft reports whether its run actually reached the gap.
16. **Draft files** are named `gap-<slug of the gap id>.yaml` and written with `RehearseSession.write`, so a read-only
    reference or a legacy layout refuses. The comment header names the gap and the plan.
17. **Fidelity classes:**
    - *High:* mode `mock`, matched to a keyed, current recording.
    - *Low:* request-keyed or stale.
    - *Zero:* a template fallback or no recording.
    - *Request-keyed* means no `key`, or an `input_ref` that names only the request or case.
    - *Current* means `recorded_from.version` equals the pin, or, for a dated pin (yyyymmdd), the recording was made on
      or after it.
    - *Matching:* the trace step does not say which lookup answered, so the step is matched to the slot's recordings by
      `recorded_from` and then by output. A step with no match on file counts low.
    - *Model differences:* a recording made by a different model than the slot's (stub, template) is said in the row, not
      scored. Acme's warrant writer is high since LAB-2646 (keyed by the docket) and says "recorded from template, not
      claude-haiku-4-5".
18. **Heat is two-tone plus the badge** (`.error` red when never exercised, `.lit` green otherwise; Gaps only dims what is
    exercised). The block states have no gradient, and adding one means changing the shared canvas (F7/F2). The level
    (0–3) is computed in `BlockCoverage.level` ready for it.
19. **No CLI added** (`roof trials efficacy|coverage|draft`). It would need dispatch lines in `TrialsCLI.swift`, which
    lane A also edits. The pages and tests cover it, and it is a small follow-up after landing.

## Open issues
- **Heat gradient:** red → light → dark green needs a tint option on the canvas's block states (shared with F7). Today it
  is red/green with the count. Filed as LAB-2756 (a sub-issue of LAB-2563).
- **Cast-rule gaps whose condition no case meets** (e.g. gc-reg "reject when citations = 0"). The draft scripts the answer,
  which closes the gate-answer gap, not the rule. Closing the rule needs a request whose warrant has no citation.
- **Fidelity matching is inferred** from `recorded_from` and the output. An exact "answered by key | by request" field on
  the trace step would need a two-line emulator change (`CaseRun.step`), left out to keep the emulator untouched.
- **Intake sources** for drafting ("an Intake example becomes a scenario in one click", New System answer 6) are not built.
  They need F5's Intake cards and the New System flow. They are filed as LAB-2755 (a sub-issue of LAB-2564) rather than half-built here.
- **Rebase with lane A:** done; the three small conflicts were resolved by keeping both sides.
- **Overview open headroom is thin** (266.5 ms against 300). Most of it is T1's own overview (project load and run decode,
  227.5 ms with T0i's bigger run files). Caching stamps or evidence by mtime would buy it back.
- **Rebase with lane B:** done (see the section after the rebase). The `writes` probes are checkable and count in right outcome.
- **The app was not launched** (house rule). The pages are covered by the workbench snapshot tests.

## Final counts
- **Full package** (`app/Vendor` linked to the main checkout, `--manifest-cache none`, under the shared build lock):
  - `swift test`: **2,104 tests, 3 skipped** (the same three print-only smoke tests). One test failed:
    `ActionLogTests.test_LAB2048_yesterdaysDecisionForASessionInTwoStepsThenOpen`, with 2 assertions. The run crossed
    midnight, and that test's "yesterday" depends on the clock. It passes on a re-run (`ActionLogTests` and
    `CoverageTests`: 14 tests, 0 failures). T5 does not touch it.
- **New tests:** `EfficacyTests` 6, `CoverageTests` 7, `FidelityTests` 4, `TrialsT5ViewTests` 2 (19 in all), all green.
  `TrialsPlaceViewTests` (3) is green with its two updated assertions.
- **`oneroof-trials run --project references/acme-2015 --mode mock`:** 14/14 · 0 failed · 0 changed · 0 skipped,
  0.39 s, exit 0.
- **`oneroof-check references/acme-2015`:** clean, 0 warnings (R0–C17, X1–X10), exit 0.
