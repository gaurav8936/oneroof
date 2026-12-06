# V2 per-phase leftovers (lane C): F2, F4, F5, F8 and F3+ open issues, notes for review

**Status:** built in worktree `lab-oneroof-studio-v2-leftovers` (branch `wt/lab-oneroof-studio/v2-leftovers`), not landed ·
**Date:** 2026-12-05 · **Workstream:** LAB-ONEROOF-STUDIO · **Issues:** LAB-2671 (F2), LAB-2687 (F4, remaining parts),
LAB-2735 (F5), LAB-2737 (F8), LAB-2740 (F3+)

> **One line:** The open issues the F2, F4, F5, F8 and F3+ notes left are closed. The checks now see one recipe view
> everywhere. Ports with warnings get an amber glyph, and `exam` is validated. Drafts are outcome-only by default, and the
> intake's steps show as blocks while you rehearse. On the contract board you can move cards between lanes, make new
> intents and use cases, and edit the controls in place. The Model slot has a fallback ladder, and Compare with vN works.
> New system writes better lock phrases, prunes stand-in data, refreshes its manifest, writes real write blocks, and has a
> Rehearse button. Recipes gain data stores, and the retrieval index slot is read by the runtime.

## What was built

| Issue | Item | Where |
|---|---|---|
| LAB-2671 | `RecipeV2.checkProblems` checks the codec's graph of the file the recipe was read from (`RecipeSourceText`, never part of equality); an edited or code-built recipe checks its own tree | `RecipeV2.swift`, `Checks/ProjectCheck.swift` |
| LAB-2671 | Amber glyph on a port a check warns about (C7 "never read"), the message in the tooltip; new token `portWarning` (≥ 3:1 on the canvas, both themes) | `OneRoofWorkbench/BlockView.swift`, `WorkbenchChecks.swift` (`portWarning`), `Graph/ShapeTokens.swift` |
| LAB-2671 | `SystemProjectChecks.checkAgents` validates `exam`: it must name a golden set in `evals/sets` (by id or file name), and when the set lists `agents`, the agent must be one of them | `SystemProjectChecks.swift` |
| LAB-2671 | REFERENCE.md has a "People (`team.yaml`)" section written by the exporter (full export: `{team}` in the template; `--recipes-only`: `write_reference_team` refreshes it and its manifest entry) | `tools/export-reference.py`, `references/acme-2015/REFERENCE.md`, `data/MANIFEST.yaml` |
| LAB-2687 | Drafts are loose by default: `DraftLevel.outcome` writes the outcome only; `.full` (CLI `--draft --full`, overlay "Pin the path and budget too") also writes the path and budget | `Trials/RehearseDraft.swift`, `Trials/RehearseCLI.swift`, `Overlays/RehearseOverlay*.swift` |
| LAB-2687 | The intake's detail steps (schema, input gate, intent scoring, allowed?, decision) are drawn as blocks left of the recipe while rehearsing, with a wire into the request block (else the first recipe block the run entered); a refused request stops red with no wire; Fit takes the lane in | `Overlays/RehearseIntakeLane.swift` (new), `WorkbenchCanvas.swift`, `WorkbenchModel.fit` |
| LAB-2735 | Cards move between lanes (drag a card onto another lane's frame or card, or use the card inspector's Lane menu) | `Build/IntakeBoard.swift` (`moveIntent`), `IntakeBuildModel.swift`, `IntakeBuildViews.swift`, `BuildShell.swift` (`drag`, `dropFrame`) |
| LAB-2735 | New intents and new use cases are made on the board (palette Intent, Use case → the inspector's form) | `IntakeBoard.addIntent`, `addUseCase`; `CreateCardInspector` |
| LAB-2735 | The control palette items (Approval limit, Budget, Data class) open the lane's inspector, where they are edited in place in the customer's `intake/controls.yaml`; C16 refuses anything that loosens | `IntakeBoard.setApprovalLimit`, `setBudget`, `setDataClass`; `LaneControlsEditor` |
| LAB-2735 | The Model slot has a fallback ladder: F9 batch 2's gateway ladder (`models.yaml` `gateway.ladders`); a rung must pass the slot's data check (C2) and the gateway's no-widening rule; `fallbackReplay` replays outcomes through the breaker | `Build/AgentBuilder.swift`, `AgentBuilderViews.swift` |
| LAB-2735 | "Compare with vN": the prompt of an earlier version (`instructions_history`) against the current one, line by line (an LCS over sections and sentences), in the Instructions slot | `PromptVersionDiff`, `AgentBuilder.compare(version:)`, `versionDiffView` |
| LAB-2737 | Better lock phrases: a filler word (anything, ever …) never ends a phrase, and a leading verb keeps its object; the runtime rule matches inflections and up to two words in between (`lockPattern`); keywords add the object | `NewSystemCreate.swift` (`keyPhrase`, `lockPattern`, `lockKeywords`) |
| LAB-2737 | New projects prune stand-in data outside the archetype: samples whose intents the contract drops, and `data/dockets` / `data/documents` when no kept recipe, exam or sample reads them; `data/MANIFEST.yaml` is refreshed for every file at the end | `NewSystemCreate.swift` (`pruneStandIns`, `refreshManifest`) |
| LAB-2737 | "Rehearse a sample" on the New system page: a scratch copy before Create project (the created project after), the first stand-in that reaches the first recipe, on the emulator; the result card lists every step and expected against actual | `NewSystem.rehearse`, `NewSystemViews.swift`, `V2NewSystem.swift` (reference path) |
| LAB-2737 | The intent block's sub lists every intent the recipes route | `NewSystemPlan.swift` |
| LAB-2740 | Data stores get a file form: `stores: [{id, kind (register · index), path, outputs?, read_by}]`, drawn as data blocks; `read_by` is drawn as wires (new `WireSource.reads`), which are data, not flow; R0 rules, C10 ("no step reads it"), the schema, the palette (Register, Search index), the inspector (kind, path, readers) | `Graph/Graph.swift`, `RecipeV2.swift` (`RecipeStoreV2`), `Graph/RecipeCodec.swift`, `Graph/GraphEditor.swift`, `Graph/EndBlocks.swift`, `Checks/GraphFacts.swift`, `Checks/ChecksC1toC12.swift`, `schemas/recipe.schema.json`, `FactoryDesigner.swift` (`StoreInspector`) |
| LAB-2740 | New system turns answer 4 into a real write block in every recipe: the review gate's approval (and a correction that went the same way) goes to the write, which goes on to `finish`; `system.yaml` `writes` names the blocks | `NewSystemCreate.swift` (`withWriteBlock`) |
| LAB-2740 | The retrieval index is a drop slot: drop a Search index or Register from the palette on it (or pick a store), and the store reads into the block. The emulator reads `retrieval.k` (the matcher aligns with the same k) and `index`; vector and hybrid run BM25 and say so | `EndBlocks.setRetrievalIndex`, `IndexSlot`, `Emulator/CaseRun.swift` |

## Choices made (no QA pause; each is a default the reviewer can flip)

1. **One recipe view through the source text, not a second model.** `RecipeV2` keeps the text `parse` read. While the
   recipe still equals what that text parses to, `checkProblems` checks the codec's graph of the text. RecipeV2 still
   drops `recorded_only` and fills `dollars` in its own tree, so a recipe built in code or edited in memory is checked
   as before. This keeps every RecipeV2 caller unchanged and makes every file path agree: Acme's three recipes give 0
   problems on the RecipeV2 path, the canvas, the loader and the CLI.
2. **The amber glyph is a port token, not the run bar's colour.** The run bar's amber is a dark background for white
   text. Ports get `portWarning` (#B4690E light, a lightened #E8A33D dark, at least 3:1 on the canvas), a thicker ring
   and a soft halo. An error on a port is still shown by its block's red state.
3. **C2 stays per recipe. Field-level classes do not exist in any file.** No recipe, port declaration, agent or
   controls file carries a data class per field or per wire. Acme's classes are per use case (controls) and per file
   (MANIFEST). Inventing a per-field key here would be a new file format with nothing to read it. Data-class zones per
   wire wait until a format gives fields a class (the data boundary map). No code changed for this item.
4. **`exam` validation is the loader's, in its own words.** A missing set is named along with the sets the project
   has. The agents-list rule applies only when a set lists agents (Acme's sets do not). An Acme agent shows
   "six parts · exam dockets".
5. **REFERENCE.md through the exporter, both paths.** The full export fills `{team}`. `--recipes-only` (no labs
   needed) replaces or inserts the section and refreshes the manifest entry, and a second run changes nothing
   (checked). The reference's `REFERENCE.md` and `data/MANIFEST.yaml` were rewritten only by running the exporter.
6. **Draft levels: outcome by default everywhere drafts are made, except coverage drafts.** Rehearse's "Make this a
   scenario", the CLI and New system's first trials hold the outcome only. A coverage draft keeps `.full`, because the
   gap it closes names the path it must cross.
7. **The intake lane is an overlay, not graph blocks.** It is never saved and never in the undo stack, and the canvas
   stays a recipe's. It sits left of everything on the canvas, level with the entry block, so it never overlaps the
   recipe. Its ids are the runtime's (`intake.input_gate` …).
8. **Moving a card never loosens a route.** Into a restricted lane, a routed card becomes a lock that a person decides
   (stricter, never refused). Into a routable lane, a card that followed its old lane's recipe follows the new lane's.
   A lock stays a lock. A lock that a restriction names may not move into a lane that routes to a recipe: C3 refuses
   it in its own words and nothing changes. Between restricted lanes, a lock moves freely. Use cases' `intents` lists
   follow, in `use_cases.json` and, when it lists them, `contract.json`.
9. **New intents copy the house shape** (id, use_case, title, description, risk, restricted, decision, recipe,
   keywords, examples) into `intents.json`, and into `contract.json` when it has an intents list. Ids are snake-case
   slugs. A new routable use case must name one of the project's recipes. A restricted one has none. If that recipe
   declares another `use_case`, the cross-place check X1 reports it with its fix ("Set <recipe>'s use_case to …"). The
   board does not edit recipes, and that fix belongs to the Factory.
10. **Controls in place write only the customer's file.** On Acme, a lower invoice limit is also refused, because
    the field owners' role card approves up to 25,000 and C16 keeps role cards within the customer's limit. Lower the
    role card in Agents › Team first.
    A value equal to the default removes the key, so the default
    applies. The approval limits and budgets offered are the numeric keys of the defaults. A data class is one of
    public, internal, confidential or restricted. Raising a use case's class can create C2 problems in its recipes.
    Those show in the Factory, not here (the board's propose checks run C3 and C16 only, as before).
11. **The ladder lives in `models.yaml`, the gateway's file.** The agent builder edits the same `ModelCatalogueDesign`
    the Models workbench edits (one source), and it saves that file with the agent's. A rung must pass two checks: the
    gateway's rule (it may see every class the rung above sees) and the slot's C2 for this agent. On Acme, Sonnet fits
    under Haiku. Kimi is refused, because it may not see confidential data, which Haiku sees.
12. **Compare with vN diffs sentences, not characters.** Sections (`## `, list items) and sentences (split on `. `
    and `; `) are the lines, so a reworded clause is one removed and one added line. With an unsaved edit, the button
    compares the saved text with the edit ("v1 → v2 (unsaved)").
13. **Lock phrases.** "Legal advice sent without a lawyer" still gives "legal advice". "Never approve anything" gives
    "approve", which is deliberately broad: a lock sends work to a person, and a verb-only "never" reads as "never do
    this act". "pay anyone over $10k" gives "pay over 10k". The rule allows inflections (`mov\w*`) and up to two words
    between, and keeps the word order.
14. **Pruning is coarse-grained.** Whole `data/documents` or `data/dockets` folders go when nothing kept reads them.
    The register always stays (the reviewers live in it). Recordings were already pruned by agent. Inside a kept
    folder, nothing is pruned file by file.
15. **The manifest is refreshed, not rebuilt.** Listed files keep their class, source and licence. New files are
    "synthetic · written by New system (V2 F8)". Files gone leave. `checkManifest` on a new project finds nothing.
16. **Rehearse on the New system page uses a scratch copy** in the temp folder until the project is created, and the
    created project after that. Typing clears a scratch rehearsal. It is the Factory's `RehearseSession.rehearse`, so
    nothing hosted is called.
17. **No judge archetype.** The judge's stand-in recordings are empty on purpose (REFERENCE.md: the lab ran it off).
    A "two answers → judge" system would only escalate, so New system keeps its three archetypes. A test holds this.
18. **Stores are data, not flow.** `read_by` wires (`WireSource.reads`) are skipped by every walk (`GraphFacts`), are
    never send-backs and are not transitions. The engine, GraphWalk and Trials never see them. A reader that is not a
    stage is an R0 error. A store no step reads is C10. Unknown readers show the YAML banner and are dropped on save.
19. **Write blocks in New system** reuse F3+'s file form (`writes[]`): id from answer 4's label (`tracker_task`),
    system from where it goes (`compliance-tracker`), key `{case.id}:tracker_task`, `after: review.approve`,
    `fields: {case: case.id}`. The stand-ins take implied systems from the recipes' writes, so the emulator delivers
    them.
20. **The retrieval default is top 4, the runtime's own k.** The inspector said top 5 while the shortlist ran 4. Now
    that the runtime reads the setting, the default matches it, so an untouched file runs as before. F3+'s test was
    updated from "top 5" to "top 4". The emulator has no embeddings: vector and hybrid run BM25, and the step says so.
    The index names a store. The provisions still come from the docket, the only index the emulator holds.

## Proof

- Tests: `OneRoofCoreTests/V2LeftoversTests` (16) and `OneRoofWorkbenchTests/V2LeftoversViewTests` (8).
- See "Full package and suite" for the totals, Acme and `oneroof-check`.

## Snapshots (gitignored, `app/build/test-artifacts/v2-leftovers/`, light and dark)

| File | Shows |
|---|---|
| `v2l-port-warning-*` | the docket with one output no longer recorded-only: the amber glyph on that port |
| `v2l-intake-lane-r01-*` | r01 at step 1: five intake blocks left of the recipe, ringed, the wire into the cutter |
| `v2l-intake-lane-r10-refused-*` | r10 refused at intake: the last intake step red, no wire |
| `v2l-draft-level-*` | the Rehearse inspector with "Pin the path and budget too" and the loose draft |
| `v2l-intake-new-intent-*`, `v2l-intake-new-use-case-*` | the new intent and new use case forms |
| `v2l-intake-moved-card-*` | doc_invoice_process moved into the regulatory lane, its Lane row |
| `v2l-intake-controls-*` | document_processing's inspector, Approval limit focused, edited in place |
| `v2l-agent-ladder-*` | warrant-writer's Model slot: Haiku → Sonnet ladder |
| `v2l-agent-compare-v1-*` | Compare with v1 in the Instructions slot |
| `v2l-new-system-rehearse-*` | the New system page after Rehearse a sample |
| `v2l-store-inspector-*`, `v2l-index-slot-*` | a Search index store's inspector; the shortlist's index slot holding it |

## Open issues

- **Per-field data classes** (C2 zones) need a file format first (choice 3).
- **Unknown `read_by` names are dropped on save** (the YAML banner shows them first). A store's readers are always
  stages, so this only bites a hand-edited file.
- **Raising a lane's data class** on the board is not checked against its recipes' models there. The Factory's C2
  shows any problem.
- **Vector and hybrid retrieval** run as BM25 on the emulator (no embeddings). The `index` is recorded, not searched.
- **A judge archetype** waits for judge recordings.
- **The frame drop** for a card onto an empty lane relies on the frame's hit area. Dropping onto a card, or using the
  Lane menu, always works. The app was not launched (lane rule), so the owner's QA should drag a card once.
- **Linear and Slack** were left to the coordinating session.

## Full package and suite

Rebased onto live after Acme 31 (Trials T3g/T5f) and lane B's Trials follow-ups. The only conflict was
`data/MANIFEST.yaml`: I took live's copy and ran `tools/export-reference.py --recipes-only` again, so only
REFERENCE.md and its entry differ from live.

- **Build:** `swift build --build-tests` with the app target (`app/Vendor` symlinked to the main checkout's GhosttyKit
  and RoofVT, `--manifest-cache none`, under the shared swift-build lock): **Build complete**.
- **`swift test`:** **2,383 tests, 3 skipped** (the existing env-gated skips). The full run had 1 failing test: F3+'s
  palette test counted the old Data-and-ends items. It now expects Register and Search index, and re-runs green
  (F3LeftoversTests + V2Leftovers: 39 tests, 0 failures). This lane adds 24 tests: V2LeftoversTests 16 and V2LeftoversViewTests 8.
- **`tests/run.sh`:** 86 passed, 0 failed.
- **Acme:** `oneroof-trials run --project references/acme-2015 --mode mock` gives **45/45 · 0 failed · 0 changed ·
  0 skipped**.
- **`oneroof-check references/acme-2015`:** clean, **0 warnings** (R0–C17, X1–X12).
- **A New system project** (`oneroof-new-system --example`): `oneroof-check` clean, 0 warnings. The drafts load and
  are skipped (0/6, 6 skipped). With `ghost: true` removed, they give 6/6, 0 failed.
