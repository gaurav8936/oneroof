# V2 polish lane: LAB-2802 and the non-owner parts of LAB-2803, notes for review

**Status:** built in worktree `lab-oneroof-studio-polish` (branch `wt/lab-oneroof-studio/polish`), on live 082316a0, not
landed · **Date:** 2026-12-05 · **Workstream:** LAB-ONEROOF-STUDIO · **Issues:** LAB-2802, LAB-2803

> **One line:** Declared wire types are compared in recipe files and are part of R0, because Acme and the F8 example
> were measured clean first. Draw this repo scans off the main thread, with a progress line and Cancel. Fields are
> traced along wires, drawn as zones and edited on intents and agents. A port-type rename rewrites every reference as
> one undo step. The board's X1 fix can be undone. The type editor's dark headings are readable. Collected labels feed
> Train. Connectors map fields per routed system. The Factory write inspector edits routes. A connected target's real
> exam opens the package exam gate.

## What was built

| Issue | Item | Where |
|---|---|---|
| LAB-2802 · 1 | Declared wire types: a transition or `read_by` wire whose two ports both have a type declared in the file must join (same type, a declared widening, or a wildcard), in the project's port-type scope. Measured first, then added to R0 as an error on the wire, with an advice fix | `Checks/WireTypes.swift` (new), `Checks/ChecksC1toC12.swift` (R0) |
| LAB-2802 · 2 | Draw this repo: the scan and imports run on a background queue (`DrawRepo.gather`, cancellable, progress every 25 files). The drafter and checks then run on the main thread. The box shows "Reading …: N files looked at" and Cancel | `Graph/DrawRepo.swift`, `LastExtras/DrawRepoPanel.swift` (`startDrawThisRepo`, `cancelDrawThisRepo`, `DrawRepoScan`), `WorkbenchModel.swift` (+2 stored properties) |
| LAB-2802 · 3 | Per-field data classes: `FieldTrace` (a field enters at each block whose agent declares it and reaches every block downstream). C2 checks every model block a field reaches. The canvas has a field-zones overlay (chips in class colours, a legend, a toggle in the recipe's settings and in View ▾). There is a `fields:` editor in the board's intent inspector and the agent builder's permissions inspector | `Checks/FieldTrace.swift` (new), C2 `fieldProblems`, `Build/IntakeBoard.swift` (`setField`, `fields(ofIntent:)`), `Build/AgentBuilder.swift` (`setField`, `fields`), `Polish/FieldZones.swift`, `Polish/FieldsEditor.swift` (new), `BlockView.swift`, `WorkbenchView.swift`, `FactoryDesigner.swift`, `IntakeBuildViews.swift`, `AgentBuilderViews.swift` |
| LAB-2802 · 4 | Renaming a port type that is in use rewrites the type's id, widenings, agent-type ports, and every declared port in `recipes/` and `agents/` (in place) and the manifest entries. It is one undo step in the type editor | `Graph/PortTypeRename.swift` (new), `F9Batch4/AgentTypeEditor.swift` (`renamePortType`, `undo`, `canUndo`) |
| LAB-2802 · 5 | The board's X1 fix is a board undo step: the recipe's bytes from before are kept with the step and put back by Undo | `Build/IntakeBuildModel.swift` (`BoardStep`) |
| LAB-2802 · 6 | The type editor's dark-theme headings were drawn with Daylight ink, about 1.2:1. The view read `wbTheme` from its parent's environment, and the `.environment` set in its own body reaches only its children. It now reads its own theme's tokens | `F9Batch4/AgentTypeEditor.swift` |
| LAB-2803 · 1 | Collected labels feed a training job: `PipelineDataset.Kind.labels` reads `train/labelling/<id>-labels.jsonl`. It is in the default pipeline once a label wired to Train exists, and it is offered in Train's palette. The classic run puts the labels on the training pairs and reports what each label did | `BuildPlaces/LabelsSource.swift` (new), `BuildPlaces/TrainingPipeline.swift`, `BuildPlaces/TrainShipBuild.swift` |
| LAB-2803 · 2 | Connector mappings per routed system: `connectors(serving:)`, `isMapped`, one wire per system (chip "erp: 1 of 5 fields"), one mapping strip per system in the write inspector, and the palette offers the first system that has no connector | `BuildPlaces/SecretsConnectors.swift`, `BuildPlaces/ConnectorsWorkbench.swift` |
| LAB-2803 · 3 | The Factory write inspector edits routes: "Route by", value → system rows (each removable), and add a row or "Add a route". Each change is one undo step. The subtitle names each system once | `Graph/EndBlocks.swift` (`setWriteRouteBy`, `setWriteRouteSystem`, `writeRoute`), `Polish/WriteRouteBox.swift` (new), `FactoryDesigner.swift`, `Graph/RecipeCodec.swift` (`routedSub` de-duplicates) |
| LAB-2803 · 4 | A connected target's real-mode exam becomes `ExamEvidence` for the package's exam gate, through `ExamEvidence.from` and the manifest's bars. It is tested with a stand-in target, a second engine behind the client's transport | `Harness/WorkbenchCommands.swift` (`exam`) |
| Tests | `Tests/OneRoofCoreTests/PolishTests.swift` (10), `Tests/OneRoofWorkbenchTests/PolishViewTests.swift` (7). Two existing assertions are updated by design: in `LastExtrasViewTests`, a rename of a type in use now succeeds (choice 7); in `SecretPlacementTests`, the routed write's wire is now per system (`maps:document-to-record/record_write@contract-register`, chip `contract-register: stand-in`, choice 11) | |

## Measured before adding the wire-type rule (LAB-2802 · 1)

`RecipeWireTypes.mismatches` was run on every recipe in its project's scope
(`app/build/test-artifacts/polish/polish-wire-types.txt`):

| Project | Recipe | Findings |
|---|---|---|
| Acme 2015 | docket-change-to-action, document-to-record, obligation-lookup | clean (each has wires with a declared type at both ends, so the rule did compare something) |
| F8 example (`NewSystem.create(.example)`) | rule-change-to-action, lookup-no-model | clean |

The full suite then found two more places, both in built-in generators, not in Acme or the F8 example:

| Where | Finding | Read as |
|---|---|---|
| Factory blueprint import (`F9Batch3Tests`) | `wire review>fix: review.verdict is declared as verdict, which cannot feed fix.repro (declared as handoff)` | a **send-back**: the checker's verdict goes back to the maker as feedback, and the codec ties it to the maker's first input |
| The empty recipe, filled (`FactoryBuildTests`) | `wire request>reader: request.request is declared as request, which cannot feed reader.document (declared as document)` | the **request block** hands the whole case (its attachments too) to the first stage |

Neither is a data mismatch, so the rule skips send-backs and wires out of a request (data) block, and stays in R0. A
store's `read_by` wire is still compared. After that, both tests pass unchanged.

Acme is clean, so the rule is in R0 as the brief asked, not a warning. Proof: if `router.obligations` is declared as
`warrant` by hand, R0 reports `wire lookup>router: lookup.obligations is declared as register, which cannot feed
router.obligations (declared as warrant)`, and `oneroof-check`'s project run reports it too.

## Choices made (no QA pause; each is a default the reviewer can flip)

1. **Only declared types are compared, on data hand-offs.** A port whose type is guessed from its name, or comes from
   an engine part, is skipped: the rule reads what the file says. Gate-answer, timeout and on-fail wires are not
   transitions, so they are skipped. Send-backs and wires out of the request block are skipped too, as shown in the
   measurement above.
2. **Draw this repo: only the file reads move off the main thread.** The scan and the importers are pure and
   `Sendable`. The drafter (a protocol that is not `Sendable`), the canvas checks (which need the task-local port-type
   scope) and `editor.replace` stay on the main thread, and they take milliseconds. A Cancel is honoured between files
   and once more when the result arrives, so a cancelled run never proposes. A second press while a scan runs is
   ignored. `drawThisRepo()` stays the synchronous form for the Harness and the existing tests.
3. **Where a field enters.** It enters at each block whose agent declares it (`fields:` on an agent means "this agent
   is given these"). It reaches every block downstream along forward wires. Send-backs and store reads are not
   followed. Its class is the strictest that any declaring agent or routed intent gives it. **An intent's field that no
   agent on the recipe is given enters nowhere:** the request carries it, but no block is shown it, so there is nothing
   to check. Making intent fields enter at the request block would flag every model on every recipe the intent routes
   to. That is a stricter reading the reviewer can choose.
4. **C2 per field, downstream wording.** A downstream block's message adds "it enters at <block>". The key stays
   `field:<block>:<field>:<class>`, and the per-recipe filter (only fields stricter than the recipe's class) is
   unchanged. Acme declares no fields, so its output is identical.
5. **The field-zones toggle sits in the recipe's settings and the View ▾ menu, not the toolbar row.** Adding a button
   to the full row would change when `ViewThatFits` switches to the compact row (lane B's measurement). It is a view
   setting and is never written. The trace is cached per graph and per the declared fields.
6. **The `fields:` editors stage their edits** like every other board or builder edit, written by Save. An edit can be
   undone on the board. An unknown class is refused with the list of classes. The board does not refuse a field edit
   in C2's words (its `laneC2Problems` reads the intents from disk). The Factory's C2 reports it after Save.
7. **A rename is written at once, not staged.** Recipes and agents would otherwise name a type that does not exist.
   The edited carries and widenings go with it. A rename to a built-in or an existing id is refused, and so is a rename
   on a read-only project. If the form's unsaved ports use the type, the rename is refused until the form is saved or
   cleared. The undo stack holds renames only: other type-editor edits are still staged and saved by "Save port types".
   JSON files are rewritten through `DocFile`, and only the nodes that changed lose their written text.
8. **The board's X1 undo restores the recipe's bytes.** The step holds the board and the file's previous bytes. Save
   clears the board's undo stack, as before.
9. **The type editor uses its own `theme.tokens`.** Headings use `text` (at least 4.5:1) and sub-lines and labels use
   `text2` and `text3` (at least 3:1) on `window`, in Daylight, Graphite and Midnight. This is measured on the tokens,
   and on the rendered pixels of the heading.
10. **How labels become training data.** Only the newest answer per case that is wired to Train counts. A label's
    first words name the matcher class (`material`, `equivalent` (also `not material`, `immaterial`), `unrelated`), and
    text after a ":" is the reason. The case is found in the engine, and its docket is found the way a case run finds
    it. The person's class replaces the teacher's label on that docket's pairs that the teacher called material: the
    change the case turned on. If the teacher found nothing material, there is no pair to place the label on, so it is
    read but not joined. **A held-out docket keeps the teacher's label**, so no label leaks into the exam. The run line
    adds "N labels read · M joined (K pairs relabelled) …". The dataset appears in the default pipeline only once a
    label exists, so Acme's pipeline is unchanged. A saved pipeline counts the labels from the file each time it loads.
11. **Connectors: a routed write is "mapped" only when every system it names has a real connector with at least one
    mapped field.** Mappings were already kept per connector, and a connector serves one system. What was missing was
    seeing and editing them per system. A write to a single system keeps its old wire id `maps:<write>`. A routed
    write's wires are `maps:<write>@<system>`. "Would send" appears under the system that the recorded stand-in write
    went to.
12. **Route editing rules.** A blank "by" or system is refused. A first value without "by" defaults to
    `attachments.0.doc_type`, which is what Acme reads. Removing the last value removes the route, and is refused while
    the write has no `system` of its own, so a write never writes nowhere.
13. **Exam evidence comes only from a connected target whose answer says `mode: real`.** In-process runs, mock runs and
    runs with no stated mode never count (D18). The bars come from the package manifest. A new run of the same set on
    the same target replaces the earlier evidence and does not add to it. The exam's JSON gains `evidence` (null when
    none was recorded).

## Left for the owner

- **Bundling `oneroof-harness` into the signed release:** this touches signing and notarization, which is the release
  process.
- **A live Kargo/Argo read for the canary:** it needs cluster access. The canary still reads an exported feed file.
- **Recorded judge verdicts:** they need real judge runs. None ship with Acme.

## Proof

All runs are on this worktree, on live 082316a0. Every swift build and test ran under the shared swift-build lock,
with `app/Vendor` symlinked to the main checkout's GhosttyKit and RoofVT, and `--manifest-cache none`.

- **Full package (app target included):** `swift build --build-tests`: **Build complete**.
- **Full `swift test`: 2,450 tests, 0 failures, 3 skipped** (the existing env-gated skips), 1,429 s.
  - The first full run had 4 assertion failures in 3 tests. Two were the wire-type rule in built-in generators (see
    the measurement above), and one was the connector test's single wire (by design, choice 11). All are fixed, and
    the second full run is the one counted above.
  - This lane adds 17 tests: `PolishTests` 10 and `PolishViewTests` 7.
- **Acme all-mock:** `oneroof-trials run --project references/acme-2015 --mode mock` gives **45/45 · 0 failed ·
  0 changed · 0 skipped** (5.4 s).
- **`oneroof-check references/acme-2015`:** `clean, 0 warning(s) · checks R0–C17`; every recipe Ready · 0 problems;
  cross-place X1–X12: no problems. The new wire-type rule is in R0 and finds nothing on Acme.
- **Full export byte-identical:** `cp -R references/acme-2015 <scratch>`, then `tools/export-reference.py --out
  <scratch> --date 2026-12-04`, then `diff -rq` against `references/acme-2015`: **no difference** (217 files, 2.00 MB).
  Exporting into an empty folder differs by `conformance/roles` and `trials/.baseline`, which the exporter keeps from
  its destination by design (LAB-2768). That is why the copy is used.
- No paid model calls and no network calls: the connected target is a transport stub over a second engine. The app was
  not launched, and nothing was signed or bundled. The reference's hash is checked unchanged in the tests that read it.

### Snapshots (gitignored, `app/build/test-artifacts/polish/`, light and dark)

| File | Shows |
|---|---|
| `polish-draw-repo-progress-*` | the recipe's settings while the scan runs: the progress line and Cancel |
| `polish-draw-repo-cancelled-*` | after Cancel: "Draw this repo was cancelled: nothing changed" |
| `polish-agent-fields-*` | the agent builder's permissions slot with "Fields this agent is given" (filer_ssn · restricted) |
| `polish-intent-fields-*` | the contract board's intent inspector with "Fields the request carries" |
| `polish-field-zones-*` | the docket with field zones on: filer_ssn chips from the matcher downstream and the legend |
| `polish-field-zones-box-*` | the recipe's settings with the Field zones box |
| `polish-port-rename-*` | the type editor after renaming summary to precis ("Renamed … in 2 places … ⌘Z undoes it") |
| `polish-board-x1-fixed-*`, `polish-board-x1-undone-*` | the board after the X1 fix, then after Undo (the fix is offered again) |
| `polish-type-editor-*` | the type editor in Daylight and Midnight (headings readable) |
| `polish-connectors-routed-*` | record_write's inspector: one strip per routed system, three wires with per-system chips |
| `polish-write-route-*` | the Factory write inspector's Route box (contract, invoice, nda, soc2) |

Text artifacts: `polish-wire-types.txt`, `polish-field-trace.txt`, `polish-train-labels.txt`, `polish-exam-evidence.txt`.

## Open issues

- **The intent fields with no agent enter nowhere** (choice 3). If intent fields should enter at the request block,
  that is a one-line change in `FieldTrace.trace`, and it will flag more blocks.
- **The board does not check a field edit against C2 before Save** (choice 6).
- **The app was not launched** (lane rule). The Draw this repo progress and Cancel are covered by the view test, which
  uses a real background queue.
- **Not landed.** Linear and Slack were left to the coordinating session.
