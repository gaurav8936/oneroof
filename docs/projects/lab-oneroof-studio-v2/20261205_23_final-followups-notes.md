# V2 F9 batch 1–3 follow-ups and Acme's routed records: notes for review

**Status:** built in worktree `lab-oneroof-studio-final-followups` (branch `wt/lab-oneroof-studio/final-followups`), not landed ·
**Date:** 2026-12-05 · **Workstream:** LAB-ONEROOF-STUDIO (and LAB-ONEROOF-TRIALS for LAB-2795) · **Issues:** LAB-2767,
LAB-2788, LAB-2797, LAB-2795

> **One line:** a run replay no longer offers "Make this a scenario"; the team and dataset canvases fold; the labelling
> queue collects labels and Train counts what is left; Team and Models open without agents; the composer's Promote goes
> along the Path (one action, one row); the canary ends from a runtime feed when there is one; "Fire while closed…"
> writes a launchd job (never installs it); Models and Path titles fit at fit zoom; the toolbar folds its view toggles
> into "View ▾"; Train lists what it writes in the manifest; a judge reads the shadow's disagreements; a drifted watch
> fires a trigger; the Harness requests and examines a connected target; and Acme's records go to the lab's three
> targets by document type, through the generators, with three baselines re-accepted and signed.

## What was built

| Item | Files |
|---|---|
| LAB-2767 · no "Make this a scenario" in a run replay (button hidden, the call refused with why) | `OneRoofWorkbench/Overlays/RehearseOverlayViews.swift`, `RehearseOverlayModel.swift` |
| LAB-2767 · team fold (a folded card is one block, folded cards stack in one column; seven or more cards open folded) | `OneRoofCore/BuildPlaces/TeamDesign.swift`, `OneRoofWorkbench/BuildPlaces/TeamWorkbench.swift` |
| LAB-2767 · dataset group fold (a folded group is one block per zone; dragging it moves every file in one manifest write; boards over 150 files open with groups over 8 files folded) | `BuildPlaces/DatasetBoard.swift`, `BuildPlaces/DatasetBoardView.swift` |
| LAB-2767 · the labelling queue collects labels (`<id>-labels.jsonl`; a labelled case leaves the queue; Train's label-next counts what is left) | `BuildPlaces/LabellingQueue.swift`, `BuildPlaces/LabellingQueueView.swift` |
| LAB-2767 · Team and Models open with no agents | `Build/AgentBuilderViews.swift` (`AgentsBuildTab.available(hasAgents:)`, `opening`), `OneRoof/UI/V2/V2IntakeAgentsBuild.swift` |
| LAB-2788 · one Promote (the composer goes along the Path's wire) | `BuildPlaces/ShipPromote.swift` (new), `BuildPlaces/PackageComposer.swift`, `BuildPlaces/TrainShipBuild.swift` (help line) |
| LAB-2788 · canary error rate from a runtime feed (`ship/canary/<env>.json`: an Argo Rollouts AnalysisRun, a List, or a plain reading) | `BuildPlaces/ShipPromote.swift` (`CanaryFeed`, `finishCanaryFromFeed`), `BuildPlaces/PromotionPathWorkbench.swift` |
| LAB-2788 · "Approve as…" in the wire inspector | `BuildPlaces/PromotionPathWorkbench.swift` |
| LAB-2788 · triggers fire while One Roof is closed (ledger, job, launchd agent written not installed; `oneroof-harness fire-due` / `launchd-job`) | `BuildPlaces/TriggerJob.swift` (new), `BuildPlaces/TriggersWorkbench.swift`, `oneroof-harness/main.swift`, `OneRoof/UI/V2/V2BuildPlaces.swift` |
| LAB-2788 · fit-zoom crowding on Models and Path (short titles, cut with "…" only when needed) | `BuildPlaces/ModelCatalogueDesign.swift`, `BuildPlaces/PromotionPath.swift`, `OneRoofWorkbench/WorkbenchCanvas.swift` (`FrameLabel.fitted`) |
| LAB-2797 · Train writes manifest entries for `train/registry.json` and `train/models/…` | `BuildPlaces/TrainingPipeline.swift` |
| LAB-2797 · compact toolbar with a "View ▾" overflow | `OneRoofWorkbench/WorkbenchView.swift`, `WorkbenchVersionsViews.swift` |
| LAB-2797 · shadow judge; `watch_drifted` trigger kind fired by a drifted reading | `BuildPlaces/WatchFollowups.swift` (new), `BuildPlaces/WatchDesign.swift`, `BuildPlaces/Triggers.swift`, `Resources/schemas/triggers.schema.json`, `BuildPlaces/WatchWorkbench.swift`, `BuildPlaces/TriggersWorkbench.swift` |
| LAB-2797 · hook 10: the Harness against a connected `SystemClient` target (`--target URL`) | `Harness/WorkbenchCommands.swift`, `oneroof-harness/main.swift` |
| LAB-2795 · Acme's records routed by document type, through the generators | `tools/export-reference.py` (write block), `tools/reference_scenarios.py` (stories, rig pull), `references/acme-2015/…` (regenerated), `Graph/RecipeCodec.swift` (`route` in the write order, routed subtitle), `RecipeV2.swift`, `Resources/schemas/recipe.schema.json`, `BuildPlaces/SecretsConnectors.swift` + `ConnectorsWorkbench.swift`, `Trials/FaultsBoard.swift`, `Trials/RigBoard.swift` |
| Tests | `Tests/OneRoofCoreTests/FinalFollowupsTests.swift`, `AcmeRoutedRecordsTests.swift`, `Tests/OneRoofWorkbenchTests/FinalFollowupsViewTests.swift` (all new); updated: `F9Batch3Tests`, `F9Batch2ViewTests`, `F9Batch3ViewTests`, `StandInTests`, `RigTests`, `RigWorkbenchTests`, `SecretPlacementTests`, `TrialsFollowupsTests` |

## Choices made (recorded, not asked)

### LAB-2767 · batch 1

1. **Replay: hide, and refuse.** The inspector shows "A replayed run is a record, not a scenario. Draft a scenario from
   a sample in Rehearse." in place of the button, and `makeScenario` refuses with the same sentence if called. A "Copy as
   a bug" for a run was not added: Factory runs are not trial stories, and the run record is already the evidence.
2. **Team fold = a view setting, never written.** A folded card keeps its own block (head count and limits in the sub,
   "FOLDED" in the frame title) and hides its people; folded cards stack in one column right of the gates lane, so the
   canvas narrows (Acme fully folded: 300 pt wide instead of 1,800). Gate wires still go to the card. **Default:** a team
   of more than 6 cards opens folded; Acme's 5 open as before. "Fold cards / Unfold cards" in the run bar, "Fold" on a
   card's inspector. Dropping a person on a folded card still moves them.
3. **Dataset fold = per group, a view setting.** A folded group draws one block per class zone ("invoice · 14 files ·
   …· folded"). Dragging that block to another zone reclassifies every file of the group in that zone in one manifest
   write (refused with the zone's reason, like a file). **Default:** a board of more than 150 files opens with every
   group of more than 8 files folded; Acme's 111 open unfolded. "Fold groups" in the run bar; a group in the palette
   folds on click.
4. **Labels:** `train/labelling/<id>-labels.jsonl`, one line per answer: case id, answer, label (the right answer),
   who (`team.yaml` id), signal, recipe, UTC time. Never the case text. Rules: the answer must be one of the queue's;
   the labeller must sit in the Who card (or be the Who person); an answer wired to Train must carry the label;
   read-only projects refuse. A case leaves the queue when its newest answer goes anywhere but `remind` (so `unsure`
   brings it back); Train's label-next block counts what is left (`LabellingQueue.labelNext` reads the labels file).
   The labels file is listed in the manifest as synthetic, like the queue's own files.
5. **Team without agents:** Team and Models do not need an agent; the builder, the types and the record do. With no
   agents the Build header shows the tabs (builder and types disabled) and opens Team; the "no agents yet" reason is
   still shown under it.

### LAB-2788 · batch 2

6. **One Promote = the Path decides and records.** `PackageComposer.promote(to:)` for staging and a customer VM calls
   `PromotionPath.promote(target:…)`: the wire into that target (from the environment that runs the version, else
   local), with every chip on it (soak, approval, canary). The composer's button stays where it is (people look for it
   there) and its message is unchanged; the row says `via: path`. The emulator target stays the composer's own (nothing
   promotes into local). A customer VM promoted from the composer now waits for the soak, like the Path's button.
7. **Canary feed: a file, not a live call.** No Acme environment is a Kargo stage (the emulator project has no
   cluster), so One Roof does not reach Kargo or Argo itself. When `ship/canary/<env>.json` exists it holds what the
   runtime exported (`kubectl get analysisrun -o json`, or a plain `{"error_rate", "version", "source"}`); the zone
   inspector shows the reading and "End the canary from the feed". The metric is the first whose name contains
   "error"; a value may be a number, a string or a Prometheus vector ("[0.004]"); the newest run of a List wins; a
   running analysis and a reading for another version (Kargo's freight label) are refused. **Without a feed the error
   rate stays typed by hand**, now from a field in the same inspector section.
8. **"Approve as…"** sits on the wire inspector under each "approved by <card>" chip: the people on that card; once
   one approves, the chip shows who. It writes `ship/approvals.json` through the existing `approve`.
9. **Fire while closed:** the ledger (`triggers-fired.json`, beside the project's emulator state) is shared by the app
   and the job, so a schedule never fires twice. The job (`oneroof-harness <project> fire-due`) skips while One Roof
   runs (`pgrep -x OneRoof`) and refuses a read-only reference. The agent runs every **60 s** (cron's own granularity;
   at most a minute late), `RunAtLoad` false, background priority, logs in `~/Library/Logs/OneRoof/<label>/`. It is
   written to `<app support>/launchd/<label>/` (plist, install.sh, uninstall.sh); **nothing calls launchctl**. The
   release bundle does not carry `oneroof-harness` yet (adding a binary touches signing and notarization), so the app
   looks beside itself, then `~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin`, and the button is off when none is
   found; `swift run oneroof-harness <project> launchd-job` writes the same files.
10. **Fit zoom:** the canvas measures each frame on screen; a title wider than its frame uses the frame's `short`
    title, kept whole (it is already the fewest words that say it); only a title with no short form is cut with "…".
    Models' lanes shorten to the kind ("CLOSED"), zones to the class, the restricted zone to "RESTRICTED · C2"; Path
    zones to "STAGING · ROLLS BACK" (the rollback wire's chip still says where). Applies to every canvas, but only when a
    title would overflow its frame.

### LAB-2797 · batch 3

11. **Train's manifest entries** for `train/registry.json`, `weights.json` and `predict.py` (synthetic, "trained in One
    Roof's Train pipeline (<job>)"), through `ProjectManifest.refresh`; batch 3's test helper no longer lists them by
    hand.
12. **Toolbar: `ViewThatFits`.** The full row when it fits; otherwise layout and zoom (Tidy, Fit, Selection, 100 %,
    and batch 4's Present, ⌥⌘P kept on the menu item), the
    Capabilities overlay and Search go into "View ▾" (a dot when Capabilities is on). Frame ▾, Compare ▾, Rehearse and
    Graph | YAML stay. Measured: on the system map at 1440 pt the full row is wider than the 908 pt toolbar, the compact
    row fits.
13. **Shadow judge = F6's judge grader.** Each disagreement gets a winner (candidate, incumbent or neither) from a
    plugged judge (`WatchModel.judge`, a model-as-judge in real mode) or recorded verdicts
    (`evals/judges/<shadow id>.jsonl`). A disagreement with no verdict stays unjudged. The judge is **trusted only when
    its agreement with people clears its bar** (0.80, lower bound) on rows a person also graded. Nothing is written; no
    paid model is called on the emulator. The judge block hangs off the disagreement list, so W1 stays clean. The Watch
    draws it only when a judge is plugged or verdicts exist (batch 3's canvas is otherwise unchanged).
14. **`watch_drifted` trigger kind** (the palette's eighth): `watch: <id>` or `any`; starts Train (default), an exam or a
    recipe (a recipe needs a sample), never a package. Reading the watches fires the triggers of every watch that
    drifted (Train is queued on the emulator, as the other kinds). Schema and X9 updated; a trigger naming a missing
    watch is a Watch problem.
15. **Hook 10:** `HeadlessWorkbench.target` (a `SystemClient`) takes request and exam over the target's REST API (the
    same routes the emulator answers); answers carry `target`. Rehearse stays a design-time run on a fresh emulator
    (D33). A target's exam promotes only when it says a real mode ("connected (mode not stated)" never promotes).
    `oneroof-harness … --target URL [--token T]` (or `ONEROOF_TARGET_TOKEN`).

### LAB-2795 · Acme's records routed by document type

16. **Targets from the lab** (`acme-lab data/acme/document_tenant.json` integrations): contract → `contract-register`
    (tgt-contract-register), invoice → `erp` (tgt-erp), soc2 → `vendor-risk` (tgt-vendor-risk): the lab's ids without
    `tgt-`. **No fallback system:** a type the lab has no target for writes nowhere and the case goes to a person (the
    lab's own behaviour), so the write leaves `system` out. The recipe schema now takes `route` and asks for `system` or
    `route`; the codec writes `route` right after `system`; the canvas subtitle reads "routed: contract-register · erp ·
    vendor-risk".
17. **Key:** `{case.id}:{attachments.0.doc_type}`: the lab keys a job by `job:target`, and the target follows the type.
18. **Stories:** every `never: {writes: {system: records}}` probe now names the target the document would have gone to
    (invoices and bank changes: `erp`; contracts: `contract-register`), so it still means something; AP's approve
    (`writes-r05-approved-one-record`) expects one `erp` record and none in the contract register.
19. **Python rig pull** (`tools/reference_scenarios.py`): a write's routed systems and the committer parts' systems
    (role `system`, else `outbox`), as `StandIns.systems(ofWrite:)` and `committerSystems` list them. Acme's rig now has
    four stand-ins: compliance-tracker, contract-register, erp, vendor-risk.
20. **Connectors:** a routed write is served by a connector for any of its systems; each unmapped system is listed.

## LAB-2795 · the re-accepted baselines

`oneroof-trials run --project references/acme-2015` after the generators ran: **42/45 · 0 failed · 3 changed** (every
probe held). The three changed stories are the three whose approved document is written:

| Story | Write line before | Write line after |
|---|---|---|
| S-04 `r04-soc2-stale-review` | `records · record_write · … key {case.id}:records · written · …` | `vendor-risk · record_write · … key {case.id}:soc2 · written · …` |
| S-06 `r06-contract-review` | `records · … key {case.id}:records` | `contract-register · … key {case.id}:contract` |
| `writes-r05-approved-one-record` | `records · … key {case.id}:records` | `erp · … key {case.id}:invoice` |

Only the `writes` line moved (system and key); where each case ends, who signed it, the wires and the record's fields
(document, doc_type, the field hash, queue, reviewer) are the same. Accepted with
`oneroof-trials accept r04-soc2-stale-review r06-contract-review writes-r05-approved-one-record --by rev-acme-gc-reg
--note "LAB-2795: …"`: signed by a `team.yaml` id (General Counsel, the signer lane C used for the first baselines),
the note says what moved and why. Then **45/45 · 0 changed**.

**A deviation from the brief, recorded:** the brief (from the trials notes' LAB-2795 split, written before lane C's 31
stories) said only r04 and r06 change. Lane C's `writes-r05-approved-one-record` (AP approves the Copperleaf invoice)
also writes a record, so it moves too: an invoice goes to the ERP. Its probe was changed in the generator
(`writes: {system: erp, …}`), and it is the third signed acceptance. No other baseline names the old stand-in (tested).

21. **A bug found and fixed on the way (LAB-2788):** the trials impact planner treated `ship/…` and `triggers.yaml` as
    "a file the planner does not map", i.e. read by every run. Adding an approval chip or recording an approval made
    every Ship-gate real pass stale, which then held the very promotion that was just approved. `ship/` and the
    triggers files are now quiet for the planner (they decide where a package goes or when a run starts, never what a
    story does); `models`, `system` and the rig still reach every story (tested).

## Proof

All on the worktree rebased onto live `4e6aca5b` (lane A's F9 batch 4, lane C's V2 leftovers, the Trials follow-ups).

- **Full package** (app target included) builds under the shared lock.
- **Full `swift test`: 2,422 tests, 0 failures, 3 skipped** (the three print-only smoke tests), 1,383 s.
- On the way (an earlier full run): 10 failures, all fixed: 5 in `FinalFollowupsViewTests` (an approval made the Ship-gate
  real pass stale: the planner bug in choice 21) and 5 in `SignedAcceptTests` (Acme's history now holds the three
  LAB-2795 acceptances; "accepted without a fix" is 3 on Acme, honestly, and the tests count them).
- New tests: `FinalFollowupsTests` (11), `AcmeRoutedRecordsTests` (4), `FinalFollowupsViewTests` (9).
- **Acme all-mock:** `oneroof-trials run --project references/acme-2015` **45/45 · 0 failed · 0 changed · 0 skipped**
  (5.5 s). Before the signed accept: 42/45 · 3 changed (the table above), every probe held.
- **`oneroof-check references/acme-2015`:** `clean, 0 warning(s) · checks R0–C17`; cross-place X1–X12: no problems.
- **Full export byte-identical:** `tools/export-reference.py --out <scratch copy> --date 2026-12-04` (labs present),
  then `diff -rq` against `references/acme-2015`: no difference (217 manifest files, 2.00 MB). The generators run again
  (`--recipes-only`, `reference_scenarios.py`) leave the tree unchanged.
- `bash tests/run.sh`: **86 passed, 0 failed**.
- The reference is hashed before and after in every test that writes; nothing writes outside copies. No paid model
  call, no network call (the connected target is a transport stub over a second engine), nothing installed in
  `~/Library/LaunchAgents` (tested). The app was not launched.

## Snapshots (gitignored, `app/build/test-artifacts/ffu/`, light and dark)

| Snapshot | Shows |
|---|---|
| `ffu-replay-no-scenario-{light,dark}` | a replayed run's inspector: the record note, no "Make this a scenario" |
| `ffu-team-folded-{light,dark}` | Acme's team, every card folded into one column |
| `ffu-dataset-folded-{light,dark}` | the dataset board with every group folded, invoices moved to another zone |
| `ffu-labelling-labels-{light,dark}` | the queue's inspector with the label rows; "1 labelled" on Train's block |
| `ffu-path-approve-as-light`, `ffu-path-approved-{light,dark}` | the wire inspector's "Approve as…", then the approved chip |
| `ffu-path-canary-feed-{light,dark}` | the customer VM's canary with the runtime feed's reading |
| `ffu-fit-models-{light,dark}`, `ffu-fit-path-{light,dark}` | Models and the Path at fit zoom with short titles |
| `ffu-triggers-launchd-{light,dark}` | "Fire while closed…" and its help line ("Written, not installed …") |
| `ffu-toolbar-compact-{light,dark}` | the system map at 1440 pt with the compact toolbar's "View ▾ ●" |
| `ffu-watch-judge-drift-{light,dark}` | the judge after the disagreements; the drift trigger lit, Train queued |

## Open issues

- **`oneroof-harness` is not in the release bundle**, so "Fire while closed…" is offered only when the CLI is found
  beside the app or in `~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin`. Bundling it touches signing and
  notarization (release process): a follow-up for the release lane.
- **No live Kargo/Argo read.** The canary feed reads an exported AnalysisRun file; One Roof never calls a cluster. A
  connected runtime that serves its analysis over `SystemClient` could write the same file (or be read directly) later.
- **The judge in real mode** is a plugged function; no model-as-judge prompt or recorded judge verdicts ship with Acme
  (none exist), so on Acme the judge block appears only when verdicts are recorded or a judge is plugged.
- **Hook 10 covers request and exam.** Rehearse stays on a fresh emulator by design (D33); a target's real-mode exam
  answer is not yet turned into `ExamEvidence` for the package's exam gate.
- **The labelling queue's labels are collected but no training job consumes their text yet:** Train's label-next block
  counts what is left; the classic rung still trains on the docket pairs.
- **Batch 2's connectors follow routed writes**, but a connector mapping is per write block, not per routed system.
- **The Factory's own write-block inspector** shows a routed write's systems only in its subtitle; editing the route is
  done in the file.
- **The app target has no tests**, so the host wiring (Team without agents, the harness lookup) is covered by the full
  package build only.
- **Not landed.**
