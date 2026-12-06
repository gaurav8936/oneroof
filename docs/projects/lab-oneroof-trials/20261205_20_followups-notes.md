# Trials follow-ups (lane B): badge idle cost, exporter, cast, writes, rig, coverage — notes for review

**Status:** rebased on live `38c432e0` (fault findings LAB-2760–2762, V2 F9 batch 3, lane C's Acme 31 stories), built in worktree `lab-oneroof-trials-followups` (branch `wt/lab-oneroof-trials/followups`), not landed · **Date:** 2026-12-05 · **Workstream:** LAB-ONEROOF-TRIALS (LAB-2768 · LAB-2792 · LAB-2753 · LAB-2754 · LAB-2758 · LAB-2755 · LAB-2756 · LAB-2738)

> **One line:** the header badge watches its folder with FSEvents, so an idle read is a stat, not 228 `lstat`s; a full
> export is byte-identical again; the Overview's Run all pauses for people set to Pause and ask me; reminders and
> deputies are edited on the Cast page (recipe gate and team.yaml) and the gate clock reads `reminders: n` and a named
> `deputy:`; writes can be routed by a value on the case, committer parts are write blocks, `correct` writes the
> corrected values; the rig zooms, scrolls, selects any wire by a click on its curve and takes palette drops; Coverage's
> heat is a green gradient and drafts from Intake examples and New System answer 6.

## What was built

| Item | Files |
|---|---|
| LAB-2768 · badge watches its folder (FSEvents, file events, 50 ms latency); an idle read dates the run folder only; a full read on any event, a new run, or every 30th read | `OneRoofCore/Trials/FolderWatch.swift` (new), `Trials/TrialBadge.swift`, `OneRoofWorkbench/Trials/TrialsBadgeView.swift` (`watch:`), `OneRoof/UI/V2/V2Trials.swift` (the app's badges watch) |
| LAB-2792 · exporter keeps `conformance/roles/` like the baselines, with the same manifest source line | `tools/export-reference.py` |
| LAB-2738 · recipe gate `timeout.reminders` (0–20, default 1) and `timeout.deputy` (a team person): parsed, validated, written back by the Factory, schema, read by the gate clock | `RecipeV2.swift`, `Emulator/GateClock.swift`, `Resources/schemas/recipe.schema.json` |
| LAB-2753 · Cast page: reminders, the gate's named deputy (recipe) and a person's own deputy (team.yaml `escalates_to`, register too) edited from the inspector; the timing line and clock follow; answers-after picker on the person (always shown, not only with a rule selected); the Overview's Run all pauses and asks on the Cast page | `Trials/CastTimeouts.swift` (new), `Trials/CastEditing.swift` (`CastGate` reminders/deputy), `OneRoofWorkbench/Trials/CastPageModel.swift`, `CastPage.swift`, `TrialsPlaceModel.swift` (`runAllFromOverview`), `TrialsOverviewPage.swift` |
| LAB-2754 · write block `route: {by, systems}`; committer parts are write blocks (system `outbox` or the role's `system`), in X12, the rig pull, the rig board and the stand-ins' log; `correct` with corrections writes them onto the case (`review.corrections`, `record.fields`, `corrected`); CLI usage says X1–X12 (from the checks); the Rehearse stand-in tag in the write block's colours | `RecipeV2.swift`, `Trials/StandIns.swift`, `Trials/Rig.swift`, `Trials/RigBoard.swift`, `Emulator/CaseRun.swift`, `Emulator/EmulatorEngine.swift`, `Trials/TrialsCLI.swift`, `Trials/RigTokens.swift` (`rehearseTag`), `Overlays/RehearseOverlayViews.swift` |
| LAB-2758 · rig: zoom (− / Fit / +, 50–200 %) and scrolling at a fixed zoom; a click on a wire's curve selects it (any wire, label or not); palette drops write `trials/rig.yaml` or a scenario | `OneRoofWorkbench/Trials/RigWorkbenchModel.swift`, `RigWorkbenchPage.swift`, `OneRoofCore/Trials/RigDrops.swift` (new) |
| LAB-2755 · draft a ghost scenario from an Intake example and from New System answer 6 (missing drafts only) | `Trials/ScenarioSources.swift` (new), `NewSystemCreate.swift` (`skipExisting`), `TrialsCheckT5.swift`, `CoveragePage.swift` |
| LAB-2756 · heat gradient: red (0) → light → mid → dark green (3) as a canvas tint option (`WorkbenchModel.heat`) | `Graph/ShapeTokens.swift` (`heat(_:)`), `WorkbenchModel.swift`, `BlockView.swift`, `WorkbenchCanvas.swift`, `TrialsCheckT5.swift` |
| Tests | `Tests/OneRoofCoreTests/TrialsFollowupsTests.swift` (new), `Tests/OneRoofWorkbenchTests/TrialsFollowupsViewTests.swift` (new), `OnSaveTests` (idle cost on the watched reader, a new watched-reader test), `TrialsT3SnapshotTests` (idle cost on the watched reader) |

## Choices made (recorded, not asked)

1. **Badge: FSEvents, not folder dates alone.** Folder dates miss an in-place write (no folder date moves); FSEvents
   with file events sees it. The app's badge reader watches (`watch: true`); the default reader (tests, the CLI) still
   checks the files on every read, because FSEvents delivers after ~50 ms and those callers write and read at once.
2. **A safety rescan every 30th read** (once a minute at the 2 s poll), so a missed event can only hide a change for a
   minute. Its cost is in the measured mean.
3. **Events in skipped folders** (`.git`, `.build`, `.worktrees`, `emulator-state`, `.oneroof`, `.DS_Store`) do not wake
   the reader, the same list the read already skips.
4. **Exporter: keep, not generate.** The fixtures are made by the app from the reference's recordings
   (`TrialsAcmeM3Tests.matcherFixtures`, Swift aligner and recordings); porting that to Python would be a second copy of
   the same logic. Kept like the baselines, and the Swift test still checks they match the recordings.
5. **Reminders and deputy in the recipe gate's `timeout` map** (`reminders`, `deputy`), next to `after` and `then`;
   they apply only to `then: remind` (validated). Default stays one reminder then the deputy (T0h).
6. **Deputy order:** the gate's named deputy (if the register knows them), else the waiting person's `escalates_to`,
   else the root reviewer. The Cast page edits both: the gate's deputy (recipe) and a person's own (team.yaml through
   `TeamDesign`, which also rewrites the reviewers register the engine reads).
7. **Cast timeout edits are written at once**, not kept in the cast draft: they live in other files (recipes,
   team.yaml), and the page says which files were written. A reference refuses.
8. **Run all honours Pause and ask me** by running through the Cast page's paused-run path (same asker, same Record
   behaviour); the Cast tab opens when the first question comes. With nobody pausing it is the plain Run all.
9. **Import from Intake approvals: not built, the data does not exist.** Intake holds restriction policies
   (`restrictions.yaml` `decision: person`) and intent cards whose target may name `who`; no Acme card names anyone,
   no answer is ever recorded, and an intake person decision never reaches a recipe gate the cast plays. Importing would
   invent answers. It needs recorded intake approvals (who approved what), which nothing writes today.
10. **Routing is a capability; Acme still writes to one `records` stand-in.** The lab does route by document type
    (`document_tenant.json`: tgt-contract-register, tgt-erp, tgt-vendor-risk). Switching Acme changes r04's and r06's
    accepted baselines (system and key) and the r09 thread's `never: {writes: {system: records}}` probe, i.e. a signed
    accept, while lane C regenerates Acme's stories through the same generator. Filed as LAB-2795 to do once on top of
    lane C's 31 stories; the generator change is one write block.
11. **`correct` writes only when the recipe wires it.** Acme's `on_correct` goes to `finish` because the lab closes the
    review with a label (the exporter's rule: fields come from what the lab does). With `on_correct: <write block>` the
    record now carries the corrected values. Acme unchanged.
12. **Committer default system `outbox`**; a committer whose system has no stand-in is blocked (case to a person), as a
    write block is. Acme has no committer, so nothing in Acme moves.
13. **Rig drops:** probes edit the scenario in place through DocFile (comments and every other line kept, the edited
    file must load back with the probe or nothing is written); faults never change a story: they draft a ghost fault
    story in `trials/faults/` that extends it. The system's own places (Recipe, Agent, …) are not droppable: they come
    from the project (Pull in).
14. **Zoom steps** 50, 67, 80, 100, 125, 150, 200 %; Fit is the default and the old behaviour.
15. **Heat levels** reuse `BlockCoverage.level` (0–3); the gradient is a tint option on the shared canvas
    (`WorkbenchModel.heat`), so the Overview and other canvases are unchanged.
16. **Answer 6 drafts only what is missing** and never overwrites a draft file (it may have been edited).

## LAB-2738: what was left

T0h's open issue 3 (DocumentRules reads the rig's `today:`) was already done in T2a (`EmulatorEngine.today` from
`rig.clock.today`, `RigTests.testTheRigsTodayFeedsTheDocumentRules`: r04 passes on a fixed rig date). Open issue 2
(per-gate `reminders: n` and a named `deputy:`) was the gap; it is closed here (format, validation, schema, gate clock,
Factory write-back, Cast page). The Factory's own gate inspector does not show the two keys yet (they round-trip; the
Cast page edits them).

## Proof

**After the second rebase (onto lane C, live `38c432e0`):** full `swift test` **2,359 tests, 0 failures, 3 skipped**
(1,337 s, load ~3 per core); Acme all-mock **45/45 · 0 failed · 0 changed · 0 skipped**, 5.54 s; `oneroof-check`
clean, 0 warnings, X1–X12 no problems; full export byte-identical (217 files, 2.00 MB); `tests/run.sh` 86/86; badge
idle read watched median 0.116 ms, mean 0.176 ms → **0.0088 % of a core** (unwatched 0.075 %), T3 snapshot copy
0.0157 %. The numbers below are from the first rebase (live `435224ac`).


- **Full package** (`app/Vendor` linked to the main checkout's GhosttyKit and RoofVT, `--manifest-cache none`, shared
  build lock, `-j 2`), after the rebase: `swift build` complete with the app target; `swift test` **2,356 tests,
  0 failures, 3 skipped** (the same three env-gated skips), 1,030 s of tests.
- **New tests:** `TrialsFollowupsTests` 13 (core), `TrialsFollowupsViewTests` 4 (pages); `OnSaveTests` +1
  (`testTheWatchedBadgeSeesEditsAndIdlesOnAStat`: in-place edit, put back, new file, removed, deleted run file, `.git`
  ignored). Updated: `OnSaveTests.testIdleCostIsMeasured`, `TrialsT3SnapshotTests` (idle cost on the watched reader).
  After the last UI fix, `TrialsFollowupsViewTests` + `CastPageTests`: 16 tests, 0 failures.
- **Badge idle cost** (debug build, Acme copy, 205 files, load 1.01 per core): unwatched read median 1.966 ms
  (0.098 % of a core, as before); **watched read (the app's) median 0.154 ms, mean 0.243 ms over 300 reads including
  the 11 full reads → 0.0121 % of a core** (target ≤ 0.03 %). The T3 snapshot test measures 0.0156 % on its own copy.
  A breaking run shows red 0.20 s after it is stored.
- **Exporter:** a full export over a scratch copy of the reference (`--date` = the manifest's `exported`) is
  `diff -r`-identical, baselines and `conformance/roles/matcher.json` included (201 files, 1.98 MB), before and after
  the rebase; `testAFullExportIsByteIdenticalWithTheRoleFixtures` runs it (23 s) when the labs are present.
- **Acme all-mock** (`oneroof-trials run --project references/acme-2015 --mode mock`): **29/29 · 0 failed · 0 changed ·
  0 skipped**, 4.40 s, exit 0. No Acme data changed in this lane (no intentional additions).
- **`oneroof-check references/acme-2015`:** `clean, 0 warning(s) · checks R0–C17`; cross-place X1–X12 no problems.
  `oneroof-trials` usage: "cross-place checks X1–X12 on the files".
- **`bash tests/run.sh`:** 86 passed, 0 failed.
- **Snapshots** (light and dark, `app/build/test-artifacts/trials/`, gitignored): `trials-followups-cast-wait-{light,dark}`
  (answers-after on the person, the wait-too-long box: 2 reminders, the person's own deputy, the clock at +9d),
  `trials-followups-rig-zoomed-{light,dark}` (125 %, the zoom bar), `trials-followups-coverage-heat-{light,dark}` (red,
  light green at 4–5 scenarios, dark green at 16; the Draft from row).

## Open issues

- **LAB-2795** (filed): switch Acme's records to the three routed stand-ins through the generator, after lane C's 31
  stories (needs a signed accept of r04 and r06).
- **Import from Intake approvals** needs recorded approvals (choice 9); nothing to import today.
- **The Factory's gate inspector** does not show `reminders` / `deputy` (the Cast page edits them; the Factory keeps them).
- **Python mirror of the rig pull** (`tools/reference_scenarios.py`) does not know `route:` or committer systems; Acme
  has neither, so pull parity holds. Needed with LAB-2795.
- **Watched badge latency:** an edit shows up to ~50 ms (FSEvents) later than with the unwatched reader; at the 2 s poll
  it is invisible. A missed event is caught by the once-a-minute rescan.
- **The app was not launched** (house rule). The app target builds; the pages are covered by snapshot tests.
