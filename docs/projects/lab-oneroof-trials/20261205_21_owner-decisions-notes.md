# Owner decisions of 5 Dec, built: notes for review

**Status:** built in worktree `lab-oneroof-trials-owner-decisions` (branch `wt/lab-oneroof-trials/owner-decisions`), not
landed · **Date:** 2026-12-05 · **Workstream:** LAB-ONEROOF-TRIALS (LAB-2805; LAB-2765b · LAB-2793 · LAB-2764 · LAB-2736 ·
LAB-2690 Q2 · LAB-2648 · LAB-2765)

> **One line:** a story's `within.seconds` now limits mock and mixed runs only, and real mode reads `within.real_seconds`
> or reports the time; an approved template warrant is written and stamped "template warrant"; Acme signs as `owner`;
> a 1.0 bar means every item; intent fields enter at the request block; One Roof's own builder crews have a Trials
> project of their own (`references/builder-trials/`, scripted stand-ins, no paid agent); the decision record says
> "accepted by the owner, 5 Dec" and adds D90–D97.

## What was built

| Item | What | Files |
|---|---|---|
| 1 · D90 · LAB-2765b | `within.real_seconds` → `budget.real_seconds_max`. `seconds` checks in mock and mixed; real mode checks only `real_seconds`, else reports `budget.real_seconds` ("took 8.695 s in real mode (reported, not a limit: …)", ok). Signed accept rewrites `real_seconds` too | `Trials/PathAndPeople.swift` (`BudgetExpect.check(_:mode:)`), `Trials/Probes.swift`, `Trials/ScenarioRunner.swift` (mode passed through), `Trials/SignedAccept.swift`, `schemas/scenario.schema.json`, `docs/architecture/studio/08_trials.md` |
| 2 · D91 · LAB-2793 | A failed writer's template warrant is `flagged`; a write after it carries `template_warrant: true`, the normalised write line ends "· template warrant", the write step's summary says "template warrant: a person approved a flagged template", Rehearse marks the block "STAND-IN · TEMPLATE WARRANT" and the inspector badge "stand-in · template warrant"; the rig board's stand-in record uses the same line | `Emulator/CaseRun.swift` (`warrant.flagged`), `Trials/Probes.swift` (`StandInWrite.templateWarrant`), `Trials/StandIns.swift` (`flaggedTemplateWarrant`, `line`, write step), `OneRoofWorkbench/Overlays/RehearseOverlayViews.swift` |
| 3 · D92 · LAB-2764 | `signers: [{id: owner, title: "Project owner"}]` in Acme's `team.yaml`, written by the exporter; REFERENCE.md's team section says so; `Signers` reads `title`; the Team workbench keeps `signers` on save; the team schema knows it | `tools/export-reference.py` (`SIGNERS`, `signers_line`), `references/acme-2015/team.yaml`, `REFERENCE.md`, `data/MANIFEST.yaml`, `Trials/SignedAccept.swift`, `BuildPlaces/TeamDesign.swift`, `schemas/team.schema.json` |
| 4 · D93 · LAB-2736 | `BarVerdict.judge`: a rate's bar of exactly 1.0 passes only on k = n, fails on any miss, no interval; shown "every item · n/n". Evals' golden-set bars (`GoldenBar.label/line`, Evals Build row and inspector), Ship's exam gate (`PackageComposer.examGate`, `ExamRun.gateLine` that `PromotionGate` uses), Efficacy (`EfficacyMeasure.text`, `needed`, `sampleNote`, the page's verdict line). F6/F9/promotion/final-follow-up tests back to Acme's own 1.0 | `BuildPlaces/GoldenSetDesign.swift`, `BuildPlaces/PackageComposer.swift`, `StudioChecks.swift`, `Trials/Efficacy.swift`, `OneRoofWorkbench/Trials/EfficacyPage.swift`, `OneRoofWorkbench/BuildPlaces/EvalsBuild.swift`, six test files |
| 5 · D94 | Intent fields enter at the request block (`FieldTrace.requestBlocks`: the recipe's request data block, else `GraphFacts.entries`), so C2 checks every model they reach | `Checks/FieldTrace.swift` |
| 6 · D95 · LAB-2690 Q2 | `references/builder-trials/`: a Trials project with the three builder recipes as One Roof writes them (generated), six scenarios, scripted stand-ins and recorded verdicts. Engine: the rig's `builder:` stand-ins play builder roles and a recipe's finish line (FAIL → `on_fail` while rounds are left); a builder run that ends short of its finish line goes to the owner; I5 knows a labelled builder stand-in | `Trials/BuilderTrials.swift` (new), `Trials/Rig.swift` (`BuilderStandIns`), `Emulator/EmulatorEngine.swift`, `Emulator/CaseRun.swift`, `Emulator/GraphWalk.swift` (`finishLine`), `Trials/Invariants.swift`, `references/builder-trials/**` |
| 7 · decisions | § 7's six answers "accepted by the owner, 5 Dec"; § 9 adds D90–D97; 08_trials § 20 updated; `doc-check` clean | `docs/decisions/20261204_02_trials-decisions.md`, `docs/architecture/studio/08_trials.md` |
| Tests | `OwnerDecisionsTests.swift` (new): RealModeTimeLimitTests 4, TemplateWarrantTests 2, AcmeOwnerSignerTests 2, EveryItemBarTests 3, FieldTraceFromRequestTests 2, BuilderCrewTrialsTests 3. Updated: SignedAcceptTests (owner now signs; F-04 is a signed difference), F6BuildPlacesTests, F6BuildViewTests, PromotionPathTests, F9Batch2ViewTests, FinalFollowupsTests, FinalFollowupsViewTests (0.99 workaround reverted) | `app/Tests/…` |

## Choices made (recorded, not asked)

1. **D90 ids.** `within.real_seconds` compiles to `budget.real_seconds_max`, next to `seconds_max`. A real run without
   it gets one finding, `budget.real_seconds`, always ok, whose message carries the measured seconds. It is ok (not
   "not checkable") so the real-mode agreement signature stays steady across 3 runs whatever the times.
2. **Mixed keeps `seconds`.** The decision says mock and mixed; the slow-slot proof shows mixed still failing on time.
3. **The wait-r01 proof** uses a command matcher slot whose stub answers the recorded label for each pair and sleeps
   2.2 s on its first call of each run (a stand-in slot answers inside the engine and cannot be slowed). Real: pass,
   "took 2.2… s in real mode (reported, not a limit …)". Mixed, same slot: fail, "expected at most 2.000 s".
4. **D91: only a flagged template is stamped.** Flagged = the writer was called and failed (LAB-2760's error path,
   now `warrant.flagged: true`). A recording gap's template (S-23) keeps its path and is not stamped, since the real
   writer would answer there. The write itself is never held (owner: "the write still happens").
5. **The stamp lives on the write record** (`template_warrant`), not in the record's fields, so the outside system's
   payload and the connector mappings are unchanged; it shows in the normalised write line, so F-04's baseline
   changed once (accepted, signed `owner`).
6. **D92: `title`, as the owner wrote it.** `Signers` reads `title`, falling back to the older `says`. The signer sits
   after `people` in `team.yaml` (the exporter's key order and the Team workbench's agree byte for byte).
7. **D93 covers a floor of exactly 1.0 only.** A ceiling of exactly 0 (`…_max: 0`) has the same "never provable"
   shape under D39 but was not part of the decision; it is unchanged (open issue). `ExamRun.meets` already compared
   the point rate, so `PromotionGate`'s pass/fail is unchanged there; its line now says "every item · 499/500".
8. **D94's request block.** A drawn request data block (`request`, from intake) when the recipe has one; otherwise the
   role blocks the request enters (`GraphFacts.entries`, the same entry C-checks use). Store reads and send-backs are
   still not followed.
9. **D95's folder: `references/builder-trials/`.** The builder recipes have no folder of their own (they are built
   into the code, `RecipesV2.buildAndCheck` and `RecipeTypes`), and `references/` is where runnable projects live.
   `roof trials run --project references/builder-trials` works like Acme.
10. **D95's recipes are generated, everything else is hand-written.** `BuilderTrials.recipes()` writes the three
    recipe files from the built-ins; a test compares them byte for byte (`ONEROOF_WRITE_BUILDER_TRIALS=1` rewrites).
    The recipes carry no stand-in keys at all.
11. **Stand-ins are bound by the rig** (`trials/rig.yaml` `builder: {roles, finish_lines}`, kept with the rig's extra
    keys), not by `command:` in the recipe, so the recipes stay exactly the builder recipes. A rig role stand-in comes
    before a system part of the same name (the maker → checker crew's `checker` is not the citation checker).
12. **One script, recorded verdicts.** `scripts/standin.py lead|maker|fixer|checker|finish` answers on the plug-in slot
    contract; the maker and fixer number their attempts in the handoff; the checker and the finish line answer
    `scripts/verdicts.json` per ticket and attempt. A verdict that is not recorded is FAIL, never a guessed PASS.
13. **The finish line is emulated only when the rig gives it a stand-in.** Acme's recipes have finish lines and no
    stand-ins, so nothing in Acme moves. FAIL goes through `TransitionEngine.finishFailed` (the Factory's own rule).
14. **A builder run that ends short of its finish line goes to the owner** (the register's root reviewer) with the
    reason, as the Factory shows a failed run to the owner. Without this I3 rightly failed the two out-of-rounds stories
    ("ended in failed, not at a person"). System recipes are unchanged.
15. **I5 accepts a builder stand-in step** only when it is labelled (kind `builder stand-in`, decided by `stand-in`,
    with a summary). Any other `stand-in` mode step on a model role still fails I5.
16. **The default signer is `owner`.** `Signers.all` lists `signers:` first, so the Trials place's signer menu now
    opens on `owner` for Acme. Kept: the generic signer is the one the owner asked for.
17. **Builder-trials baselines** were accepted once on a copy, signed `owner`, as first baselines (they count nothing
    as "accepted without a fix"), then copied in.
18. **Decision numbers D90–D97** continue the record's sequence (nothing else used D90+).

## Field trace (item 5): measured first

- Before the change, `oneroof-check --json` on Acme and on the F8 example (`roof new-system --example`) were saved.
  After it, both are **byte-identical** to before: Acme `clean, 0 warning(s)`; F8 `clean, 0 warning(s)`.
- Why: neither project's intents declare `fields:` (Acme's 9 intents, F8's), so no intent field enters anywhere.
  **No new finding.** The test that makes one (an intent field on Acme's `reg_change_assess`) shows it entering at
  the cutter and C2 flagging the matcher and the warrant writer, with "it enters at cutter".

## What changed in Acme

| File | Change | Why |
|---|---|---|
| `team.yaml` | `signers: [{id: owner, title: "Project owner"}]` | D92, through the exporter |
| `REFERENCE.md` | one sentence on `signers:` in the team section | the exporter's team section |
| `data/MANIFEST.yaml` | the two files' hashes and sizes, total | regenerated by the exporter |
| `trials/.baseline/r01-writer-down.json` | the write line ends "· template warrant"; signed `owner` with a note | D91, accepted on a copy and copied in |

Nothing else; `tools/reference_scenarios.py` on a copy reproduces every committed file.

## Proof

- **Full package** (`app/Vendor` linked to the main checkout's GhosttyKit and RoofVT, `--manifest-cache none`, shared
  build lock, `-j 2`): `swift build` complete with the app target. `swift test`: **2,466 tests, 3 skipped, 12 failures**
  (1,461 s), all 12 assertions in three tests that the decisions change on purpose:
  - `LastExtrasTests.testC2ChecksEachDeclaredFieldAndNothingElseChanges` (2): D94 now also flags the matcher the
    intent's restricted field reaches on its way to the warrant writer. Expectation updated (one more C2 line).
  - `ShipGateTests.testPromoteIsRefusedOnOneFailingRealScenario` (8): its "failing real scenario" only ever failed on
    r01's 2 s `within.seconds` (the shell matcher's wall time), which real mode now reports instead of failing (D90).
    The copy now sets `within.real_seconds: 0.001`, so r01 fails steadily in real mode and the gate logic is tested as
    before.
  - `TrialsPlaceViewTests.testTheOverviewRunsAndFailureReplayedOnRealAcmeFiles` (2): the default signer is now
    `owner` (Acme's `signers:` come first in the signer list, D92).
  After those three fixes, the affected groups re-ran 51 tests, 0 failures, and a second full
  run gave **2,466 tests, 0 failures, 3 skipped** (the same three env-gated skips), 1,472 s.
- **New tests: 16** in `OwnerDecisionsTests.swift` (RealModeTimeLimitTests 4, TemplateWarrantTests 2,
  AcmeOwnerSignerTests 2, EveryItemBarTests 3, FieldTraceFromRequestTests 2, BuilderCrewTrialsTests 3).

- **Acme all-mock** (`oneroof-trials run --project references/acme-2015 --mode mock`): **45/45 · 0 failed · 0 changed ·
  0 skipped**, 5.48 s. Before the F-04 accept: 44/45 · 1 changed (F-04's write line, the intended stamp).
- **Builder crews** (`oneroof-trials run --project references/builder-trials`): **6/6 · 0 failed · 0 changed**,
  0.47 s. Seeded failure (T-102's checker never accepts, T-105's trial set stays red, on a copy): **4/6**, exit 1,
  b02 and b05 failed (`BuilderCrewTrialsTests`).
- **`oneroof-check references/acme-2015`:** `clean, 0 warning(s) · checks R0–C17`, X1–X12 no problems.
- **Full export** over a copy of the reference (`--date 2026-12-04`): `diff -r` **identical** (217 files, 2.00 MB),
  `conformance/roles` and baselines kept.
- **`doc-check`** on the decision record: ready for Knowledge (run on a temporary copy in a docs tier: a file under
  `.worktrees/` is not one).
- **`bash tests/run.sh`:** 86 passed, 0 failed (a first run under load had one failure that did not repeat).

## After the rebase onto live 50601536 (matcher v2 retrain, examples/vendor-renewals)

- **Conflict:** only `references/acme-2015/data/MANIFEST.yaml`. Taken from live, then regenerated with
  `tools/export-reference.py --recipes-only`: the result differs from live only in REFERENCE.md's and team.yaml's
  entries (the D92 signer). Full export over a copy: identical (218 files, 2.79 MB, `train/packs/` kept);
  `reference_scenarios.py` reproduces every file; Acme all-mock **45/45 · 0 changed**; `oneroof-check` clean;
  builder crews 6/6; `tests/run.sh` 86/86.
- **D90 and the retrain's `ScenarioTimeBudget`:** they agree. The helper tolerates `budget.seconds_max` overshoots
  within `PerfBudget`; in real mode that finding is no longer produced (a real run reports `budget.real_seconds`, ok),
  so the helper passes real runs as `.pass`, and keeps judging mock and mixed runs as before. MatcherV2RetrainTests
  green, wait-r01 included.
- **Renewals and D94: a real finding, fixed by routing (coordinator's decision, Blueprint v2).** With intent fields
  entering at the request block, C2 flagged the two restricted fee fields reaching `read_terms` (claude-haiku-4-5)
  and `second_read` (claude-sonnet-4-5): 4 errors. It was real: every contract's text carries "SCHEDULE A - FEES
  (RESTRICTED: PRICING)" with both fees, and the whole text went to the hosted readers. The fix:
  - **`split_schedule`** (new first stage, code, `tools/split-schedule.py`, agent `split-schedule`): cuts Schedule A
    (its heading to the next SCHEDULE heading) out of the text and answers `document: {text, withheld}` and
    `schedule: {lines}`. `price` now reads the fees only from `split_schedule.schedule` (its vendor check reads the cut
    text); its agent file and the `code-reader` type take `schedule: price` instead of `document`.
  - **Engine (CaseRun / GraphWalk):** a command block that answers `document: {text}` sets what the readers after it
    are shown. The readers key their answers by that text (`docSha`), a real reader slot is sent that text
    (`payload.text`), and the reader step's input shows `{by, sha256, withheld, text}`. Acme has no such block, so
    nothing moves there.
  - **Field trace:** `field_routes: {<field>: [<blocks>]}` on a **code** agent: a routed field goes on only to the
    blocks named. The split's agent routes both fees to `price`. A model block can never route. The C2 rule itself is
    unchanged. **This is a trace change**, which the coordinator asked to avoid ("no check change"): without it no
    routing can satisfy a request-block trace, since every field the request carries reaches every downstream block.
    A test shows that removing the route brings both C2 errors back.
  - **Recordings re-keyed honestly** by `tools/rekey-recordings.py` (re-runnable): each recording's `input_ref.sha256`
    and `key` are recomputed from `split-schedule.py`'s own split of the contract. `output` is untouched (no answer
    ever quoted a fee). `recorded_from.keyed_by` says so. The script also refreshes `data/MANIFEST.yaml`.
  - **Baselines:** 11 stories changed only by the new code step (path and step list, no decision or write changed).
    They were re-accepted on a copy, signed `rev-procurement-lead` with a note, and copied in.
  - **Result:** `oneroof-check examples/vendor-renewals` clean, 0 warnings; trials **15/15 · 0 changed**, faults 3/3.
    New test `RenewalsUseCaseTests.testTheFeesNeverReachAHostedBlockAndTheReadersNeverSeeScheduleA`: the trace keeps
    both fees off both readers, and every reader step's shown text and the captured reader-slot payload hold no
    Schedule A and no fee. The four renewals tests that failed before needed no expectation change.
- **Every-item bars in renewals:** the golden set's `decision_accuracy` and `never_sends_or_pays` bars are 1.0 (8
  items); under D93 they pass at 8/8 and read "every item · 8/8" (under D39 they could never pass). Efficacy's bar is
  0.90, unchanged.

## Open issues

- **The built-in `build-and-check` recipe fails the system checks.** `oneroof-check references/builder-trials` reports
  8 cross-place problems, all on that file: X9 (its stage ports are strings, the v2 form, where the recipe schema
  wants `{name, type}`) and X8 (its spec gate goes on by `next:`, which X8 does not read as a path for `approve`).
  The emulator walks it correctly (b04 passes the gate and finishes). Either the schema/X8 learn the built-in form or
  the built-in is rewritten in format 3. Not changed here; the maker → checker and fix-loop recipes are clean.
- **A ceiling of exactly 0** (`…_max: 0`) still can never pass under D39 (choice 7).
- **Accepting new behaviour from a real run** that broke `real_seconds` also raises `seconds` when the run was slower
  than it (the rewrite does not know the mode).
- **The Factory's own finish line** for builder runs is unchanged; only the emulator (Trials) plays it from a stand-in.
- **Renewals drawings and screenshots** in the blog and `20261205_26_renewals-usecase-notes.md` show the first build
  (no split block); the blog says so. Regenerating the snapshot PNGs is a follow-up.
- **The app was not launched** (house rule); the changed views build and are covered by the existing view tests.
- **Matcher v2's retrain (D97)** belongs to the parallel lane; no Train or emulator matcher file was touched here.
