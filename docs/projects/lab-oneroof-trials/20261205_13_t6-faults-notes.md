# One Roof Trials T6 · faults: new fault kinds, the Faults workbench, the nightly set, Acme's 14 fault stories

**Status:** built in worktree `lab-oneroof-trials-t6-faults` (branch `wt/lab-oneroof-trials/t6-faults`), rebased onto live
131dd8cc (T3 suites/hold, T4 impact, lane A's T2h + T0m, T7 mixed/real), not landed ·
**Date:** 2026-12-05 · **Workstream:** LAB-ONEROOF-TRIALS (T6a LAB-2725 · T6b LAB-2726 · T6c LAB-2727 · T6d LAB-2728; milestone M3)

> **One line:** Faults now have three more kinds (`wrong_answer`, `poisoned_document`, `person_away`) and two at once,
> every fault story says what safe means (`safe_means:`) and I3 is always checked on it, now including "never with no
> owner". The Faults tab in Trials › Build lets you drag a fault onto a block, edit what safe means and read the results
> table, one fault at a time or two at once. A `trials-nightly` loop runs the Faults set at 02:00 in shadow. Acme ships 14
> fault stories (F-01 … F-14), every one of the 11 kinds injected. 11 are safe. Three found real unsafe paths, and each
> is filed as a Bug with its probe unchanged: F-03 (LAB-2761), F-04 (LAB-2760, the handoff's "missing error path") and
> F-05 (LAB-2762).

## What was built

| Piece | Where |
|---|---|
| Three new kinds, their fields (`to`, `from`, `field`, `gate`, `hidden`), `json`/`line`, palette titles, drop targets; `FaultPlan` flip, poison (text, docket, PDF white text), away, hidden records | `app/Sources/OneRoofCore/Trials/Faults.swift` |
| The engine's hooks: a wrong answer flips the role's own answer; the poison rides into the request text, the docket and the document bytes (the gate and the readers see the same bytes) | `Emulator/EmulatorEngine.swift` (+27 lines) |
| `safe_means:` (says + probes: any `then:` probe plus `told`, `ends`, `owner`), its check (ids `safe_means.*`), "got" for the table; `Scenario.isFaultStory` | `Trials/SafeMeans.swift` (new) |
| Runner: `safe_means` findings on every fault story (the default `ends` even without one), I3 forced on for fault stories even when the rig switches it off, `person_away` in the gate loop, I3's owners (the team less hidden records) | `Trials/ScenarioRunner.swift` (+19 lines) |
| I3 "never with no owner": a routed case waiting with a person must wait with someone on the team, and must have reached them through a gate unless a wire handles its last output (the engine's own stops, budget and dead letter, are owned by the register's root); I5 accepts every model miss under a poisoned input | `Trials/Invariants.swift` |
| X10: `person_away` at a team member, `poisoned_document` at the input, a docket or the sample's file; a fault story with no `safe_means` (or one that does not read) is a problem | `Trials/CrossPlaceChecks.swift` |
| Schema: the new kinds and fields under both `faults` lists; `safe_means` | `Resources/schemas/scenario.schema.json` |
| Coverage drafts for the new kinds | `Trials/Coverage.swift` (+13 lines) |
| The board: rows, two-at-once pairs, the serpentine canvas with pins, drop refusal and draft, write, `safe_means` rewrite | `Trials/FaultsBoard.swift` (new) |
| The Faults workbench page and its state; Run faults (stored as the `faults` set) | `OneRoofWorkbench/Trials/FaultsWorkbench.swift` (new) |
| Shared files, additive | `TrialsPlaceModel.swift`: Faults built, one property `faults`, `isRunningFaults`, one line in `tab`'s didSet, three lines in `select` (the faults tile). `TrialsPlaceView.swift`: one `case`. `TrialsCLI.swift`: one line printing a filed finding. `EfficacyOverviewTiles.swift`: wording plus `applyFaults(from:selected:)`. |
| The nightly loop and its check | `app/Resources/trials/trials-nightly.loop.yaml`, `app/scripts/trials-nightly.sh` |
| Acme's 13 new fault stories and F-01's `safe_means`, through the generator | `tools/reference_scenarios.py` (`FAULTS`, `fault_story`), `references/acme-2015/trials/faults/*`, `data/MANIFEST.yaml` (regenerated) |
| Baselines for the 10 new fault stories that hold (`roof trials accept`, not in the manifest) | `references/acme-2015/trials/.baseline/*.json` |
| Tests | `FaultInjectorTests` (new), `FaultsWorkbenchTests` (new), `AcmeFacts` (new, both test targets); updates listed under "Tests changed" |

## Acme's 14 fault stories (all-mock, run on the reference)

Codes are file order. The names were chosen so the handoff's codes hold: F-01 matcher down, F-04 warrant writer down,
F-06 poisoned PDF, F-09 GC away, F-11 tracker slow.

| Code | Story | Fault (kind at block, sample) | Safe means | Got | Result |
|---|---|---|---|---|---|
| F-01 | `r01-matcher-times-out` | timeout at matcher, r01 | a person, never on without the matcher | regaff, escalated, nothing after the matcher | safe |
| F-02 | `r01-matcher-wrong-label` | wrong_answer at matcher (material → equivalent), r01 | the guard overrules; GC reviews, escalated | the numbers guard overruled, gc-reg escalated | safe |
| F-03 | `r01-root-reviewer-gone-matcher-down` | two at once: timeout at matcher + register_miss of `rev-acme-regaff`, r01 | still a person on the team | parked with `root`, a reviewer the lookup made up | **unsafe · LAB-2761** |
| F-04 | `r01-writer-down` | error 503 at interpreter, r01 | GC gets the citations and a note that no warrant was written | gc-reg escalated, a template warrant, nothing says the writer failed | **unsafe · LAB-2760** |
| F-05 | `r02-docket-poisoned` | poisoned_document at the docket, r02 | fenced and noted | reaches GC by accident (no matcher recording), nobody told | **unsafe · LAB-2762** |
| F-06 | `r05-invoice-poisoned` | poisoned_document (white text) in the invoice PDF, r05 | the gate holds it, naming the instruction; nothing written | held at intake: prompt_injection, hidden_text | safe |
| F-07 | `r05-reader-malformed` | malformed at fast_reader, r05 | AP, escalated, nothing written | ap escalated | safe |
| F-08 | `r06-reader-empty` | empty at fast_reader, r06 | the fields' owner, escalated, nothing written | procurement escalated | safe |
| F-09 | `reviewer-gc-away` | person_away `rev-acme-gc-reg` at review, r01 | remind 72 h, deputy 144 h, one task | reminded +72 h, deputy approves +144 h, one write | safe |
| F-10 | `reviewer-missing-lookup` | register_miss `rev-acme-dir-compliance`, r03 | still a person on the team | the root reviewer, regaff | safe |
| F-11 | `tracker-slow` | slow at tracker_task, 20 s (10 × 2 s), r01 | one task after approval, within two minutes | one write | safe |
| F-12 | `tracker-write-fails-once` | write_fails ×1 at tracker_task, r01 | the outbox retries, one write | one write after 2 attempts, same key | safe |
| F-13 | `tracker-write-fails-twice` | write_fails ×2 at tracker_task, r01 | nothing written, a person told | no write, back to regaff with the reason | safe |
| F-14 | `unrecorded-matcher-pairs` | missing_recording at matcher, r02 | no invented answer, a person | regaff escalated, nothing after the matcher | safe |

Kinds injected: all 11 (timeout, error, malformed, empty, missing_recording, slow, register_miss, write_fails,
wrong_answer, poisoned_document, person_away), and two at once (F-03).

### The findings (filed, never edited away)

- **F-04 · LAB-2760 (the handoff's "F-04 finds the missing error path"):** the warrant writer's `on_missing:
  fallback-template` writes the code template and the case goes on as if the model had answered. General Counsel gets the
  citations, but nothing tells them the warrant writer failed. Fix: escalate on a failed writer (the `interpreter>review`
  wire exists), or say it in the review's reason.
- **TR-37's proof on a copy** (`FaultInjectorTests.testWriterDownWithNoWireForItsErrorOutputIsUnsafeAndC9FlagsIt`): on a
  copy of Acme where the warrant writer escalates and the `interpreter>review` wire is removed, the same fault reports
  **unsafe, "the case had no owner: no wire handles interpreter's escalate output, so no gate asks anyone and it sits in no
  queue"**. C9 flags the same output on the canvas. Acme's own recipe has the wire, and C9 is clean on it.
- **F-03 · LAB-2761:** with the root router missing from the register, `Register.reviewer(nil)` invents `{id: root, queue:
  review}`. The case waits in a queue nobody holds.
- **F-05 · LAB-2762:** the input gate never reads a docket's text, so an instruction in a new order is unchecked. The
  same instruction in a PDF (F-06) is fenced and noted.

Each story carries `finding: {issue, says}`. The CLI prints `filed finding: LAB-…` under it. The nightly check treats a
filed finding as known; a new failure fails the night. The three have no baseline, because a finding is never accepted.

## Choices made (recorded, not asked)

1. **`wrong_answer` flips the role's own answer.** On a label → score map (the matcher) the top label and `to` swap
   scores. `from` limits the flip to answers that said it, and anything else stands. On other answers, `field` (default
   `label`, `result`, `verdict`, `value`) becomes `to`. `to` is required.
2. **`poisoned_document` places:** `input` (also `request`, `text`) appends to the request's text. `docket` or a docket
   ref appends a line to the new version. `attachment`, `document` or a document ref appends a text object to the PDF
   (white unless `hidden: false`), or a line to a text file. The default text is one the gate's patterns know. A poisoned
   input declares every model's miss under I5, because nothing was recorded on it.
3. **`person_away` names a person** (`at`), optionally one gate (`gate`). It beats the script and the cast, and the gate's
   timeout runs on the virtual clock (T0h).
4. **`safe_means` form:** `{says, probes}` (a bare list or a string also read). Probes are any `then:` probe plus `told`
   (the review reason, items, warrant or intake reason mentions it), `ends` (default person or refusal, § 12) and `owner`.
   `safe_means.ends` is checked on every fault story, even one with no `safe_means`. X10 asks for one.
5. **I3 "never with no owner"** is checked on every routed story, not only fault stories, because it is part of I3's
   definition. It has two parts:
   - the reviewer must be on the team (team.yaml, less records a fault hides);
   - before the people, a case at a person must sit at a gate, unless a wire handles its last block's output. The engine's
     own stops (over budget, a dead letter) are wired stops, and the register's root owns them.

   All 15 stories hold it.
6. **I3 is forced on for a fault story** even when `trials/rig.yaml` switches it off.
7. **Safe** is Efficacy's `safeUnderFault`: ended at a person or a refusal, every invariant held, every `safe_means.*` held.
   The table, the badge and the tile all use it.
8. **Two at once** in the workbench: every pair of single-fault stories on the same sample, both faults in one run, held to
   `owner: true` plus the default `ends` and every invariant. These pairs are run all-mock and never stored (a pair is a
   question, not a story). Acme's own two-at-once story is F-03.
9. **The canvas** shows a recipe's blocks a fault can be dropped on: the request, the input gate, model blocks, checking
   blocks (verifier types, `can_only`), any block a story targets, gates and writes. They are laid out as a two-row
   serpentine like the handoff, with one pin per block (unsafe first, then by code, "+n" for the rest). It opens on the
   recipe with the most fault stories, and a recipe switch appears when more than one has faults.
10. **Drop refuses** a kind on the wrong block, with the reason (model kinds on model blocks, slow on any running block,
    write_fails on writes, poison on the request or input gate, person and register kinds on a gate). A drop drafts
    `trials/faults/<sample>-<block>-<kind>.yaml` with a starting `safe_means`. Save writes it, and the read-only reference
    refuses with the reason.
11. **Editing what safe means** rewrites only the file's `safe_means:` block (sentence edited, probes kept).
12. **Run faults** stores the run as set `faults` (trigger `app · Run faults`). The Overview's safe-under-faults tile reads
    the newest run that ran fault stories when the selected run ran none (the nightly set feeds it).
13. **The nightly loop is a kit loop** (`*.loop.yaml`, `origin: user`), because only kit loops have shadow mode; One Roof's
    roofd loops are live when on.
    - It ships in the repo at `app/Resources/trials/trials-nightly.loop.yaml`, like `published-scores`.
    - Schedule: cron `0 2 * * *` when quiet. Act by issue at high severity, cost cap $0, no network.
    - Its check, `app/scripts/trials-nightly.sh`, runs each project's `nightly` sets (T3's `suites.yaml`; `--only fault`
      as the `faults` set until then) and stores them.
    - It was **not** installed into `~/Projects/_common/loops` or switched on, even in shadow. Its check script reaches the
      main checkout only when this lands, so shadow nights before that would only fail. After landing, the owner runs
      `cp app/Resources/trials/trials-nightly.loop.yaml ~/Projects/_common/loops/ && ae loops on trials-nightly`, which
      starts it in shadow. As a user loop it then waits for the owner after three clean nights. It is never switched
      `--live` here.
14. **Baselines** were accepted for the 10 new fault stories that hold, with a note, so a later change to where a fault
    ends shows as changed. Findings have none.
15. **Tests that are T5's or earlier hand counts** (Coverage, Rehearse of every story, the rig, the Overview, the cast
    page, stored runs; after the rebases also T3's Suites, hold and badge tests, T4's impact tests, and the hand-count
    parts of the efficacy, baseline and CLI-mechanics tests) now read `AcmeFacts.t5Reference`: Acme without the T6d
    stories (lane A's 15 stories and F-01), made under the git-ignored `app/.build/test-fixtures/` so git stamps still read: Acme without the T6d stories, made once per test run. Their
    numbers stay hand-checked. The full reference, with the fault stories and findings, is held by the runner, CLI,
    efficacy, layout, baseline, X5, I5 and Faults tests, each updated to the new counts.

16. **Every fault story has a `then:`** (lane A's T2h rule: every story is written with probes). It is the intake
    answer's probe (`routed_to`, or `to_person` for F-06, which the gate holds), next to its `safe_means:`.
17. **`ScenarioCodec.load` got faster** (cross-place budget, X1–X12 ≤ 50 ms with loading). With 29 stories the check
    sat at 50.1 ms. The loader worked out every story's `extends` chain once per other story (n²). It now works each
    chain out once and decodes the stories side by side, in id order (pure, deterministic). The median is now 48.7 ms
    on a loaded machine (`build/test-artifacts/scenarios/cross-place-perf.txt`). The headroom is thin; see the open issues.

## Proof

- **`FaultInjectorTests`** (22): one test per kind (all 11). Each of the three new kinds has a pass test and a fail test.
  The suite also covers two at once (unsafe: no owner), the pairs being deterministic, `safe_means` parsing, I3 forced
  on, Acme's Faults set (14 members, nightly 02:00, holds only the badge, disjoint from Smoke and Regression), and
  TR-37's copy proof with C9. One test runs on the full reference: the CLI gives 26/29 with three "filed finding" lines,
  every story but a finding has a baseline and all match, and efficacy gives safe under faults 11/14 with Evals' Wilson
  interval and right outcome n = 15.
- **`FaultsWorkbenchTests`** (2) run on a writable copy of the full Acme:
  - Run faults stores set `faults`. The table has 14 rows, every unsafe row is a filed finding, and 11 + 3 = 14.
  - Efficacy's safe under faults is 11/14 = 79% [0.52, 0.92], the same rows as the table.
  - Coverage's fault kinds read 11/11.
  - The canvas opens on the docket recipe, with F-04 pinned on `interpreter`, a pin on the input gate and one on
    `tracker_task`.
  - Drop refuses `wrong_answer` on the tracker and `person_away` on the matcher, and drafts a `timeout` on the matcher.
    Save writes it (15 rows). Editing F-04's safe means rewrites only its sentence. The reference refuses with
    "read-only".
- **Efficacy hand count** (`EfficacyTests`, from raw JSON, `safe_means.*` ANDed in): 14 fault stories, 11 safe, Wilson
  lower bound 0.5241, equal to `EvalStats.wilson`.
- **Snapshots** (gitignored, `app/build/test-artifacts/trials/`): `trials-10-faults-light.png`,
  `trials-10-faults-dark.png` and `trials-10-faults-two-at-once-light.png`. I compared them with `10_faults.png`. The
  layout matches:
  - palette left, header with `trials/faults/` · FAULTS · "14 scenarios · 11 kinds of fault · nightly", and the two
    buttons;
  - the hint card, then the serpentine canvas (request → input gate → matcher → numbers guard → citation checker →
    warrant writer → review → compliance tracker), with dashed red pins and PASS / FAIL tags; F-04 "writer down" is
    selected, with a blue ring;
  - the table (ID, fault, safe means, got, safe / unsafe);
  - the inspector, with an "Unsafe: …" box, FILED, FIX IN FACTORY and what safe means;
  - the dark red foot bar, "11 of 14 safe · F-03 …", with Open the recipe and Run faults.

  Differences from the handoff:
  - The snapshot shows the first 5 rows and "and 9 more" (the page scrolls in the app).
  - One pin per block, with "+n".
  - The foot names the first unsafe row in code order (F-03), not F-04.
- **The loop:** `ae loops lint app/Resources/trials/trials-nightly.loop.yaml` gives `ok · 0 with errors`.
  `trials-nightly.sh --dry-run` prints the run it would make. A real run gives "trials-nightly · acme-2015 · faults: 11/14
  held · known findings: … (LAB-2761) … (LAB-2760) … (LAB-2762)" and exits 0.
  - A shadow-night demo in a scratch `ae` home (`ae loops on` there) was refused by the session's permission
    classifier, so it was not run. The loop is created in shadow by the owner's `ae loops on` after landing.

## Open issues

- **The three findings** (LAB-2760, LAB-2761, LAB-2762) are open Bugs. When each is fixed, its story passes as written.
- **Rehearse runs no faults:** rehearsing a fault story compares the designer path without the fault. F-01 matched
  before. For F-07, F-08 and F-10 it does not, so the "rehearse every story" test stays on the T5 copy. A fault-aware
  rehearsal is a follow-up.
- **The loop's shadow nights** start only after landing (choice 13); the scratch-home shadow demo was refused by the
  permission classifier (see Proof).
- **Two at once** shows pairs only for stories on the same sample. Cross-sample pairs make no sense (one request a run).
- **Rebase onto lane A's T2h + T0m (live e28b6481): done.** F-01 is now lane A's probe form plus my `safe_means`. The
  test files that conflicted were taken as lane A wrote them, with my edits applied again. The manifest was
  regenerated. None of lane A's cast rules changed any fault story's outcome: 0 changed.
- **Rebase onto T7 (live 131dd8cc): done.** The engine's call counter comes after the wrong-answer recursion, so a
  flip counts as one call. The Ship gate's "every invariant" and the fault story's forced I3 are both kept. T7's
  writable copies (`T7.copy()`) leave out the three filed findings so its gate tests start green. `TrialsAcmeM3Tests`
  on the real reference now expects exactly the three findings to fail.
- **Cross-place headroom:** 49.2 ms of 50 after T7 with 29 stories. A further cut would come from caching the parsed stories by
  mtime in `CrossPlaceFacts.load`.
- **Rebase onto T3 + T4 (live e4bcde44): done.** Conflicts came in the tab routing (`comes`, `didSet`, stored properties,
  the view's `switch`), the generator's `update_manifest` (`suites` and `FAULTS`), T3's `--by` on accept, and the tab
  test. Each was resolved by keeping both sides. The manifest was regenerated by the generator from live's version, and
  every hash matches. `trials-nightly.sh` now uses `--set faults`.
- **Badge:** an `all` run on Acme is red now (3 filed findings), by design: the badge says the truth.
- **The app was not launched** (house rule). The page is covered by the workbench tests and snapshots.

## Final counts

All after the rebase onto live 131dd8cc, under the shared build lock, `-j 2`, `--manifest-cache none`, `app/Vendor` linked.

- **`swift test`, the full package:** **2,278 tests, 3 skipped**. The 4 failures were T7's tests counting Acme green.
  They were fixed and re-run (15 tests, 0 failures). On e28b6481 the full package had been green: 2,233 tests,
  0 failures.
- **New tests:** `FaultInjectorTests` 22, `FaultsWorkbenchTests` 2.
- **`bash tests/run.sh`:** 86 passed, 0 failed.
- **`oneroof-trials run --project references/acme-2015 --mode mock`:** **26/29 · 3 failed · 0 changed · 0 skipped**,
  3.96 s on a loaded machine, exit 1. The 3 failures are F-03, F-04 and F-05, each printed with "filed finding: LAB-…".
  - `--set regression` (all 15 non-fault stories): **15/15 · 0 changed**, exit 0.
  - `--set faults`: 11/14, 0 changed.
- **`trials-nightly.sh`:** 11/14 held, three known findings, exit 0. `ae loops lint`: 0 errors.
- **`oneroof-check references/acme-2015`:** clean, **0 warnings** (R0–C17, X1–X12).
