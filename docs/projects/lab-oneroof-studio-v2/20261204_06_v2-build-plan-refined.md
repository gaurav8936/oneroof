# One Roof studio V2 build plan, refined (F0–F15)

**Date:** 2026-12-04 · **Extends:** `design-reference-v2.md` § 19 (F0–F8) · **Inputs:** `gap-analysis.md`,
`swiftui-canvas-research.md` in this folder · **Project:** LAB-ONEROOF-STUDIO (suggested milestone prefix "V2 ·").

## What changed from § 19

1. **Two phases are added in front, because the plan as written can't pass its own proofs.**
   - **F0a · Format v3:** typed ports, declared output values, the full condition grammar, and a YAML decision.
   - **F4a · Graph executor:** the emulator runs a recipe by its transitions, not in stage order.

   Without F0a, check C9 and the condition picker have nothing to read. Without F4a, Rehearse can't light a
   conditional path.
2. **The team registry moves into F2.** C8 ("every gate names a person or role") needs it. Its workbench follows later
   (F10).
3. **Accessibility, undo and the Harness hooks are acceptance criteria of F1–F4**, not a later pass.
4. **Seven phases are added after F8 (F9–F15)** to close the 21 capabilities with no visual configuration and the 27
   partial ones. Each is useful on its own.
5. **Sizes:** S ≈ 1–3 days, M ≈ 1–2 weeks, L ≈ 3–4 weeks of agent-crew time, plus owner QA.

## Phases

| Phase | What ships | Proof it is done | Depends on | Size |
|---|---|---|---|---|
| **F0a · Format v3** (NEW) | port-type registry (`request`, `document`, `pairs`, `changes`, `fields`, `citations`/`verified`, `warrant`, `verdict`, `handoff`, `scope`, `record`, `label`, plus widenings); declared output values on agent types and engine parts; condition grammar (`in`, `not`, `compare`, `present`, `verdict`, `roundsLeft`, `budgetLeft`, `gateAnswer`, `all`, `any`); stable `id` on wires; the files decision (ADR: comment-preserving YAML writer, *or* JSON in `.yaml` with "comments preserved" dropped from § 13.3); migrate Acme 2015's `{step: done}` transitions to real conditions | `RecipeV2Tests` parse and emit every new condition; Acme 2015 loads with typed ports and zero `{step: done}`; the ADR is written | — | M |
| **F0 · Graph core** | `OneRoofCore/Graph`: model (§ 15), `RecipeCodec`, sidecar `*.layout.json` (positions, frames, ghosts, notes), per-user `.oneroof/view.json`, snapshot undo | `GraphRoundTripTests`: every Acme 2015 recipe loads and saves identically apart from formatting; 100 random edits undo and redo to identity | F0a | M |
| **F1 · Canvas** | `WorkbenchView`, `CanvasHost` (pan, zoom), blocks (9 kinds × 5 states), ports, wires (one `Canvas`), wire spatial index, frames (budget / pattern / lane / **zone**), port-wiring gesture, `Transferable` palette drops (canvas, wire, slot, Finder URL), Tidy (layered, deterministic), culling + level of detail, **accessibility** (labels, custom content, rotors, identifiers), **undo** across Graph and YAML | `CanvasPerfTests` (200 blocks / 300 wires, 60 fps on M1, numbers in the perf report); screenshot tests light and dark at 25 / 100 / 200 %; `TidyLayoutTests` deterministic; XCUITest reading order = topological order | F0 | L |
| **F2 · Checks** | C1–C12 as `CanvasCheck`, plus **C13** (nested budgets fit), **C14** (secrets never in pinned parts), **C15** (a rollback path always exists), **C16** (customer floors only tighten), **C17** (training compute inside the data boundary); fixes and "Fix all safe"; **team registry** (`team.yaml`: people, role cards, approval limits) feeding C8; **`oneroof check <project> --json`** CLI | `CanvasCheckTests` (each check passes and fails); the loader and CI use the same list; the CLI output matches the canvas run bar on Acme 2015 | F0 (F1 for UI) | M |
| **F3 · Factory Build** | Library, Designer, wire inspector (condition picker from declared values), empty recipe, 8 recipe types with cost-mix bar, retry / timeout badges, retrieval block settings, review-queue block slots (Who / Shows / Answers / SLA) | a new recipe from a type is designed, checked and saved; the file diff is clean; C9 refuses a missing "otherwise" | F1, F2 | L |
| **F4a · Graph executor** (NEW) | the emulator runs system recipes by transitions (reuse `TransitionEngine`); every trace step carries `block_id`; a generic **command block** (plug-in slot contract) so a designer-invented code part runs; `on_missing` per block | sample 03 takes the guard's escalate path by condition, not by order; a recipe with a command block rehearses; `EmulatorConformanceTests` still pass | F0a | M |
| **F4 · Rehearse** | overlay on any workbench graph (Factory first, then Intake and the system map); step, run all, expected vs actual; machine-readable result `{sample, path, outcome, expected, pass}`; `oneroof rehearse` CLI | all 12 Acme 2015 samples rehearse; sample 03 shows the guard overruling the matcher; the CLI JSON equals the overlay | F3, F4a | M |
| **F5 · Intake and Agents Build** | Contract board (lanes, lock cards, confidence dial, use-case switches, floor stop marks), input gate strip (custom check as regex / field rule or `command`), **examples as three drop lanes** on the intent card, Intake Rehearse; agent builder (six slots), agent types, **prompt strip**, **permission tiles**, model fallback ladder on the Model slot | reordering gate checks re-runs samples; C2 and C3 refuse unsafe wiring; moving an example between lanes re-scores live; a prompt edit makes a new agent version | F3, F4 | L |
| **F6 · Evals, Train, Ship Build** | golden set builder with **bar dials** and a **metrics palette** (incl. ECE, judge agreement), judge grader block, benchmark source; pipeline with **compute zones**, data-boundary refusal (C17), dataset version chips, held-out lane, budget frame; package composer | a pipeline trains the classic matcher on CPU and plugs v2 into the emulator; dropping a restricted dataset into a hosted-GPU zone is refused; a package passes both gates | F3, F4 | L |
| **F7 · In flight and system map** | In-flight overlay (tokens, stage tiles, inline gate answers, budget arc); system map (structure read-only, settings editable: mock / real / command, data-class zones, triggers); **data-boundary overlay** | a builder recipe's spec gate is approved from the canvas; tokens move; a restricted zone shows every flow out of it | F4, F5 | M |
| **F8 · New system** | six questions → archetype graph with reasons; ghosts for missing answers | a new project from answers rehearses a sample | F3, F4 | S |
| **F9 · Versions and parts** (NEW) | graph diff ("Compare with vN": added / removed / changed blocks, wires and conditions) in every workbench and in Ship's "What changed"; named history list; **parts library** (save a pattern frame as `parts/<id>.yaml`, pin `@vN`, link vs detach); project-wide `⌘K` search over blocks with check predicates | the diff of docket v3 → v4 shows exactly the changed wires; a guard part used by 2 recipes updates both on bump; "every unpinned model" search finds C11's blocks | F3 | M |
| **F10 · Team and queues** (NEW) | Team workbench (people into role-card frames, approval-limit dials); gate and person blocks take a role card in the Who slot; **review queue and labelling queue designer** (label-next as a queue) | every gate in Acme 2015 names a role card; C8 passes; a label from a review queue reaches Train's "label next" | F2, F5 | M |
| **F11 · Environments, connectors, secrets, promotion** (NEW) | Ship › **Path** workbench: environments as zones (emulator → staging → prod / customer VM) holding config and **secret blocks** (Keychain / cluster-secret references); **connector blocks** with a Key slot and a field-mapping strip on write blocks; promotion wires with condition chips (real-mode exam, soak, approver role); **canary block** with % dial; undeletable **rollback wire** (C15); signing / SBOM and migrations as package-check blocks (shown MISSING until LAB-2472 / LAB-2489 land) | Acme 2015 promotes emulator → staging only with a real-mode exam; a secret dropped in Pinned parts is refused (C14); rollback is one click to the previous freight | F6, F2 | L |
| **F12 · Models, gateway, triggers** (NEW) | Agents › Models Build: catalogue as blocks in kind lanes with data-class zones, serving, cost tier; gateway settings (keys by reference, spend ceiling dial, fallback order); **circuit-breaker block** on hosted wires; **trigger palette** (Intake request, Linear label, schedule with cron dial, webhook, folder drop, record threshold, exam failed) for recipes, pipelines, exams and packages | a recipe starts from a schedule trigger on the emulator; a pipeline starts at "50 new verdicts"; a hosted model can't be added to a restricted zone | F5, F6 | M |
| **F13 · Watch: drift, shadow, cost** (NEW) | watch blocks (drift metric and bar) on a connected target; **shadow block** beside an incumbent; exam schedule; **capability overlay** (blocks lit by the capabilities they exercise); projected $ a case and p50 in the run bar | Acme 2015 on the emulator shows 85-capability coverage on the map; a shadow candidate runs beside the matcher on samples, judged, never shipped | F7, F12 | M |
| **F14 · Harness hooks** (NEW, cross-cutting; mostly acceptance criteria in F1–F4) | `WorkbenchCommands` protocol (headless Check / Rehearse / Save / Freeze / Promote-to-emulator); `AsyncStream<WorkbenchEvent>`; accessibility identifiers = stable IDs; reserved `harness/` folder in the project layout; Rehearse and In flight only through `SystemClient` | the Harness team can run "request → rehearse → exam → package" headless on Acme 2015 and get JSON at every step | F2, F4 | S |
| **F15 · Import and templates** (NEW, later) | export and import recipe and agent types as a `templates/` folder; import a Warp Factory Blueprint → draft recipe with ghosts; "draw this repo" builder crew proposes a graph as a diff | a Warp blueprint example imports with every unknown as a ghost and passes checks after fixing the ghosts | F9 | M |

**Order (critical path):**

```
F0a → F0 → F1 → F2 → F3 → F4a → F4 → F5 → F6 → F7 → F8
```

Then F9 and F10 (can run in parallel lanes), then F11, F12, F13, with F14 folded into F1–F4 and F15 last.

Ship in steps, following the owner's rule: a release after F4 (Factory Build + Rehearse on the emulator) is already
useful.

**Suggested releases:**

| Release | Phases |
|---|---|
| 2.1.0 | F0a–F4 (the factory designer, rehearsed) |
| 2.1.x | F5–F8 (every place has Build) |
| 2.2.0 | F9–F11 (versions, team, environments) |
| 2.2.x | F12–F13 |

One Roof Mac fixes are batched into one release per the owner's rule.

**Tests to add (beyond § 19):**

- `FormatV3Tests`
- `GraphExecutorTests`
- `WireHitTests`
- `CanvasPerfTests`
- `CanvasA11yReadingOrderUITests`
- `GraphDiffTests`
- `PartsPinTests`
- `TeamRegistryTests`
- `PromotionPathTests`
- `SecretPlacementTests`
- `TriggerTests`
- `CheckCLITests`

---

## Linear-ready issue list

Format: **Title** · Type · Done when. Suggested labels: `Agent: Claude` (and `[Claude]` / `[Codex]` title prefix per
the house rule when shared); milestone = phase.

### F0a · Format v3

1. **Decide the file format: comment-preserving YAML writer vs JSON in `.yaml`** · Decision (ADR) · ADR in
   `labs/oneroof/docs/decisions/` with the trade-off and the chosen option; § 13.3 rule 2 updated to match.
2. **Port-type registry and widenings** · Feature · `PortType` enum plus widening table in OneRoofCore; every
   reference agent and engine part declares typed inputs and outputs; unit tests.
3. **Declared output values on agent types and engine parts** · Feature · the guard declares `kind ∈ {material,
   inserted, deleted, cosmetic, equivalent}` (and so on for each part); the values load into the condition picker data.
4. **Full condition grammar in `TransitionCondition`** · Feature · `in`, `not`, `compare`, `present`, `verdict`,
   `roundsLeft`, `budgetLeft`, `gateAnswer`, `all`, `any` parse, emit and evaluate; `RecipeV2Tests` cover each.
5. **Stable wire IDs** · Feature · every transition has an `id`; old files get deterministic IDs on load.
6. **Migrate Acme 2015 transitions from `{step: done}` to real conditions** · Chore · zero `{step: done}` left;
   conformance and scenario tests pass.

### F0 · Graph core

7. **`OneRoofCore/Graph` model and `RecipeCodec`** · Feature · `GraphRoundTripTests` pass on all reference recipes.
8. **Layout sidecar and per-user view state** · Feature · `*.layout.json` (committed) and `.oneroof/view.json`
   (ignored) written with stable key order; deleting the sidecar loses only positions.
9. **Snapshot undo service** · Feature · 100 random edits undo and redo to identity; named actions.

### F1 · Canvas

10. **CanvasHost: transform, pan (scroll wheel), pinch zoom, Fit / 100 %** · Feature · 60 fps pan on an empty
    canvas; Reduce Motion honoured.
11. **BlockView: 9 kinds × 5 states, MOCK and token badges, culling, level of detail** · Feature · snapshot tests
    light and dark at three zooms.
12. **Wires layer (one Canvas) and spatial-hash hit-testing** · Feature · `WireHitTests`; 300 wires redraw under
    2 ms.
13. **Port-to-port wiring gesture with type matching and drop-on-empty palette** · Feature · UI test wires guard →
    mapper; incompatible ports refuse.
14. **Palette Transferable drops: canvas, wire insert, slot fill, Finder model file** · Feature · a UI test per
    target; exported UTType declared.
15. **Frames: budget, pattern, lane, zone** · Feature · membership by drag; leaving a pattern frame warns.
16. **Tidy layout (deterministic layered, two-row fold, frames as clusters)** · Feature · `TidyLayoutTests`:
    deterministic, no overlap, crossings ≤ baseline.
17. **Spike: elk-swift (EPL-2.0) vs our layout on 11 fixture graphs** · Spike · a crossings and area table; adopt or
    reject recorded.
18. **Accessibility: labels, custom content, rotors, announcements, identifiers** · Feature · XCUITest reading order
    = topological order; Accessibility Inspector audit clean.
19. **Graph | YAML toggle with one undo stack** · Feature · edit in YAML → graph animates; ⌘Z undoes across both.
20. **Canvas perf gate: 200 blocks / 300 wires** · Test · `CanvasPerfTests` in the release gate; numbers in the perf
    report.

### F2 · Checks

21. **C1–C12 as `CanvasCheck` (pure, Sendable, off the main actor)** · Feature · `CanvasCheckTests` pass and fail per
    check; the loader uses the same list.
22. **C13–C17 (nested budgets, secrets placement, rollback path, floors tighten, training boundary)** · Feature ·
    tests per check.
23. **Team registry `team.yaml` (people, role cards, approval limits)** · Feature · Acme 2015 reviewers migrated; C8
    resolves role cards.
24. **`oneroof check <project> --json` CLI** · Feature · output equals the run bar on Acme 2015.
25. **Fixes and "Fix all safe" with diff preview** · Feature · each check's fix applies and is undoable as one step.

### F3 · Factory Build

26. **Factory Library (cards with small graphs, shared-parts strip)** · Feature · matches screen 02-1.
27. **Designer and block inspector (Plays it, evidence, checks on this block)** · Feature · matches screen 02-2.
28. **Wire inspector: condition picker from declared values, "otherwise", says, live YAML** · Feature · C9 refuses a
    missing path.
29. **Empty recipe and 8 recipe types with cost-mix bar** · Feature · a new recipe from each type saves a clean file.
30. **Block badges: retries, timeout; async lane with chunk dial** · Feature · values round-trip to the file.
31. **Review-queue block slots: Who, Shows, Answers, SLA** · Feature · each answer has a wire; the timeout wire is
    drawn.

### F4a and F4 · Executor and Rehearse

32. **Emulator graph executor (transitions, not stage order)** · Feature · sample 03 escalates by condition.
33. **`block_id` on every trace step** · Feature · `/emulator/trace` steps carry block IDs.
34. **Command block (plug-in slot contract) for custom code parts** · Feature · a recipe with a command block
    rehearses.
35. **Rehearse overlay (step, run all, expected vs actual)** · Feature · all 12 samples; sample 03 lit correctly.
36. **`oneroof rehearse` CLI with JSON result** · Feature · the JSON equals the overlay for all 12.

### F5 · Intake and Agents Build

37. **Contract board: lanes, intent cards, lock cards, confidence dial, use-case switches, floor stop marks** ·
    Feature · C3 and C16 refuse unsafe changes.
38. **Input gate strip with custom checks (rule or command)** · Feature · reorder re-runs samples; built-ins can't be
    removed (D37).
39. **Examples as three drop lanes on an intent card** · Feature · a moved example re-scores live.
40. **Intake Rehearse** · Feature · the bank-details sample splits into a routed part and a person.
41. **Agent builder: six slots, type picker, side-by-side model compare** · Feature · matches screen 03-1; C2 runs on
    the Model slot.
42. **Prompt strip in the Instructions slot** · Feature · sections reorder; context chips type-checked; an edit
    makes a new version.
43. **Permission tiles (read / write / call × resources)** · Feature · a tile beyond the recipe's writes is red.

### F6 · Evals, Train, Ship Build

44. **Golden set builder with bar dials and metrics palette** · Feature · dragging a bar re-scores "passes / not
    proven / fails".
45. **Judge grader block and benchmark source** · Feature · judge agreement shown with n.
46. **Training pipeline with compute zones, dataset version chips, held-out lane, budget frame** · Feature · a
    restricted dataset in a hosted zone is refused (C17).
47. **Package composer** · Feature · a package passes both gates; "What changed" lists versions.

### F7 and F8

48. **In-flight overlay with inline gate answers and budget arc** · Feature · a spec gate approved from the canvas.
49. **System map: settings editable, structure read-only, data-boundary overlay** · Feature · mock / real toggle per
    block; restricted flows highlighted.
50. **New system: six questions → archetype graph** · Feature · a new project rehearses a sample.

### F9–F15

51. **Graph diff in every workbench and in Ship's "What changed"** · Feature · `GraphDiffTests` on docket v3 → v4.
52. **Parts library: save a frame as a versioned part, link or detach** · Feature · `PartsPinTests`.
53. **Project-wide block search (⌘K) with check predicates** · Feature · "every unpinned model" returns C11's blocks.
54. **Team workbench (role-card frames, approval dials)** · Feature · every Acme 2015 gate names a role card.
55. **Labelling queue designer (label next)** · Feature · a review correction reaches Train's label-next block.
56. **Ship › Path: environments as zones, promotion wires with condition chips, canary block, rollback wire** ·
    Feature · `PromotionPathTests`.
57. **Secret and connector blocks with field mapping** · Feature · `SecretPlacementTests` (C14); a write block maps
    fields to a connector.
58. **Model catalogue workbench with gateway fallback ladder and circuit-breaker block** · Feature · a hosted model
    can't enter a restricted zone.
59. **Trigger palette (request, Linear, schedule, webhook, folder, record threshold, exam failed)** · Feature ·
    `TriggerTests`; a schedule starts a recipe on the emulator.
60. **Watch blocks (drift), shadow block, exam schedule** · Feature · a shadow candidate runs beside the matcher on
    samples, never ships.
61. **Capability overlay and projected cost / p50 in the run bar** · Feature · Acme 2015's map shows its coverage of
    the 85.
62. **Harness hooks: `WorkbenchCommands`, event stream, reserved `harness/` folder** · Feature · a headless request →
    rehearse → exam → package run returns JSON at each step.
63. **Templates export and import; Warp blueprint import** · Feature · a Warp example imports with ghosts and passes
    checks after the fixes.

### Decisions to record (from gap-analysis § 4)

64. **ADR: answers to V2 § 18 Q1–Q7** · Decision · the seven recommended answers accepted or changed by the owner,
    written as D45–D51 in the design reference.
