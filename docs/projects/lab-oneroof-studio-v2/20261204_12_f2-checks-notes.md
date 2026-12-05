# V2 F2 · Canvas checks, fixes, team registry, `oneroof-check`: notes for review

**Status:** F2 built in worktree `lab-oneroof-studio-v2-f2-checks` (not landed) · **Date:** 2026-12-04 · **Workstream:** LAB-ONEROOF-STUDIO (LAB-2520, LAB-2603, LAB-2604, LAB-2605, LAB-2606, LAB-2641)

> **One line:** C1–C17 run as one list of pure, Sendable `CanvasCheck`s (plus R0, the recipe file's own rules) in the
> canvas (off the main actor), the loader, the file rules and a new `oneroof-check` CLI; Acme 2015 is clean under all
> of them; safe fixes apply as one undo step; `team.yaml` holds Acme's reviewers as people and role cards, and the
> reviewers register is rebuilt from it exactly.

## What was built

| Item | Where | Proof |
|---|---|---|
| `CanvasCheck`, `CanvasProblem`, `Fix`, `GraphRef`, `CheckContext` (§ 15) | `app/Sources/OneRoofCore/Checks/CanvasCheck.swift` | `CanvasCheckTests` |
| R0 + C1–C12 | `Checks/ChecksC1toC12.swift` | a `_passes` and a `_fails` test per check |
| C13–C17 (LAB-2641) | `Checks/ChecksC13toC17.swift` | same |
| Context models (registry, agent record, intake, controls, environments, training) | `Checks/CheckContextModels.swift` | `CheckContext.load(project:)` on Acme |
| Team registry `team.yaml` (LAB-2605) | `Checks/TeamRegistry.swift`, `references/acme-2015/team.yaml` | `CanvasCheckRunTests.testAcmeTeamIsTheReviewersRegister` |
| One list for loader, file rules, CLI, canvas (LAB-2604) | `Checks/ProjectCheck.swift`, `SystemProjectChecks.checkAll` place "Checks" | `testTheLoaderTheFileRulesAndTheCanvasRunTheSameList` |
| Fixes, "Fix all safe", diff preview (LAB-2606) | `CanvasFixes`, `FixPreview`, `GraphEditor.apply(_:)`, `applyAllSafe`, `ProjectFixes` | `testFixAllSafeIsOneUndoStep`, `testEachFixIsOneUndoStep`, `testTheFixPreviewShowsTheFileLines`, `testAProjectFixEditsOnlyItsKey` |
| CLI `oneroof-check <project> [--json] [--place …]` | `app/Sources/oneroof-check/main.swift` (new executable target) | `WorkbenchChecksTests.testTheCLIListsWhatTheRunBarListsOnAcme2015` |
| Run bar, badges, `CanvasProblemsSource` | `OneRoofWorkbench/WorkbenchChecks.swift`; small edits in `WorkbenchModel`, `RunBarView`, `drawWires` | `WorkbenchChecksTests` |

## The checks as built

Severity is error unless noted. "Safe" fixes are the ones "Fix all safe" applies: they change nothing a case does
except make the design stricter or say what it already does.

| ID | Rule as implemented | Fix (safe?) |
|---|---|---|
| R0 | `RecipeV2.problems` on the graph (`RecipeCodec.recipe(from:)`) | none |
| C1 | a checker / judge (by agent type, else role name, else `independent_of`) and its maker (its `independent_of` role, or a model block wired into it) must not be the same agent **and** model | another registry model (no); pick from the record (advice) |
| C2 | the recipe's data class (`data_class`, else its use case's class in the controls) must be in the model's registry classes, the customer's `allowed_models` and the agent's `permissions.data_classes`; "hosted" is named in the message | swap to a non-hosted model allowed that class (no); drop the field (advice) |
| C3 | project: no restricted intent (contract decision ≠ route, or named by a restriction) in a use case that routes to a recipe; no restricted use case with a recipe | wire the intent to a person / clear the recipe (yes, file edit) |
| C4 | a checker or judge has a `verdict` output | add the verdict output (yes) |
| C5 | from every lm / agent block, no path reaches a write block without passing a verifier type (verifier, field-check, checker, judge) or a gate / person | insert a verifier (no); send to review (advice) |
| C6 | every loop (DFS back edge, plus every send-back wire) has a rounds / budget-left condition, passes a gate or person, or sits in a budget frame with a limit | wrap in a budget frame, 3 rounds (yes) |
| C7 | warning: every non-`result` output is wired, read by a condition, taken by name downstream, shown by a gate, or listed in the stage's `recorded_only` | mark recorded only (yes) |
| C8 | every gate and person block names someone; with a team, `who` (else `asks`) resolves to a role card or person by id, name or alias | ask a role card (no); pick from the team (advice) |
| C9 | for every output a block's transitions read, every declared value can take some wire; every gate answer has a wire | an explicit "recorded, not sent on" wire to the end (no) |
| C10 | every block is reachable from the entries and reaches a finish (ghosts count only in Rehearse / Ship) | delete it (no); wire it (advice) |
| C11 | every model reference is a registry entry; an entry with versions needs `@version`; `latest` aliases float | pin current (yes) |
| C12 | warning outside Ship, error in Ship: every model block's agent has an exam (role `exam`, the agent file's `exam`, or a set's `agents` list) that exists | use a set (no); drop an eval set (advice) |
| C13 | a group frame's budget fits every budget frame that holds it; the recipe's `per_case_usd` ≤ the customer's `budgets.per_case_usd`, its `dollars` / `per_case_usd` ≤ `daily_usd` | clamp (yes) |
| C14 | recipe: no key / token value (`PackageChecks.secretPattern`) in any block, role or setting; project: no value and no secret reference in the package's `images`, `pinned`, `config`; no value in an environment's `config` | advice only |
| C15 | project: every environment something promotes into has a rollback (`previous-freight` or another environment, not itself); promotion targets exist | roll back to the previous freight (yes, file edit) |
| C16 | project: defaults' `restricted_threshold` ≤ `intent_threshold`; the customer's `intake/controls.yaml` may only tighten (thresholds, kill switch, LLM refinement, use cases, approval limits, auto-commit, budgets, allowed models, data classes); no role card approves more than the customer allows | put it back / lower it (yes, file edit) |
| C17 | project: with `train/zones.yaml`, every training job runs in a named zone that may hold the strictest class it touches (its own, its dataset's) | run it in a zone that may (no, file edit) |

## Choices made (no owner QA in this lane; each is a default to revisit)

1. **Names.** `Problem` and `ModelRegistry` already exist in OneRoofCore (`Problems.swift`, `StudioTrain.swift`), so § 15's
   types are `CanvasProblem` and `CheckModelRegistry`; `CanvasCheck`, `Fix`, `CheckContext`, `GraphRef` keep § 15's names.
2. **The workbench protocol is `CanvasProblemsSource`** (in OneRoofCore, `Checks/CanvasCheck.swift`): `var problems:
   [CanvasProblem]`, plus `problems(atBlock:)`, `problems(atWire:)`, `severity(ofBlock:)`, `severity(ofWire:)` in an
   extension. `WorkbenchModel` conforms. **Rebased onto canvas part 2 (8036bc7):** its stub (`CanvasProblem`,
   `CanvasProblemSource` with `problems(in:)`, `NoProblems`, `FixedProblems` in `Graph/CanvasEditing.swift`) is deleted;
   one `CanvasProblem` remains (F2's, with part 2's `init(id:check:message:blocks:wires:severity:)` kept), and
   `FixedProblems` is now a `CanvasCheck`. The model's `problemSource` became `checks: [any CanvasCheck]`
   (`CanvasChecks.standard`; tests set `[FixedProblems(…)]`). Part 2's rotor, ⌘' next problem, announcements, minimap
   dots and red chips read `model.problems` unchanged; the announcement now happens when the debounced run publishes
   (`publish(_:announce:)`), so part 2's announcement test calls `checkNow()` after its edit.
3. **CLI: a separate executable, `oneroof-check`**, next to H2's `oneroof-scenarios` in `Package.swift`; **`roof check
   <project> [--json]`** forwards to it (as `roof scenarios` does; `ONEROOF_CHECK_BIN` overrides; `tests/run.sh` covers
   it), and a Woodpecker step **`checks`** after `scenarios` in `.woodpecker/test-mac.yaml` runs
   `oneroof-check ../references/acme-2015 --json`. (`swift run oneroof-check <project> [--json] [--place design|agents|factory|rehearse|ship]`),
   OneRoofCore only so it builds in CI.
   `<project>` may be a reference's name (`acme-2015`),
   found under `references/` from the current folder up. Exit 0 = no errors, 1 = errors, 2 = usage.
4. **"CLI equals the run bar" is per recipe:** the run bar lists `CanvasChecks.run(graph, ctx)` for the open recipe;
   the CLI's `recipes[i].problems` is the same call on the same graph (loaded by `RecipeCodec.load`, sidecar ghosts
   included). Project checks (C3, C14 package half, C15, C16, C17) are listed under `project_problems`, not on a
   recipe's run bar (they belong to the Intake and Ship workbenches).
5. **One list.** `CanvasChecks.standard` = R0, C1…C17. R0 is `RecipeV2.problems`, so the file rules are in the list;
   `RecipeV2.problems` itself stays a `[String]` for its callers, and `RecipeV2.checkProblems(_:)` runs the whole list.
   `SystemProjectChecks.checkAll` gains a seventh place, **"Checks"**, from the same report (R0 is left out there: the
   Factory place already reports the file's rules). Warnings are listed as ok findings with "warning:".
6. **The 3 builder-only `RecipeV2.problems` from F0a are resolved**, not classified: for `kind: system` the lead need
   not play the first stage (it is who escalations reach), `intake` is an allowed source (with the builder sources,
   since the built-in system recipe rehearses from `inbox` / `automation`), and the finish result may be `review`,
   `record` or `report`. Builder recipes keep their rules. `FormatV3Tests` now expects zero problems on Acme.
7. **Acme 2015 is clean, with three reference edits** (all written by `tools/export-reference.py`, `--recipes-only`):
   - `recorded_only` on the docket's mapper (`unmapped`: the mapper's rule "unmapped changes are kept") and checker
     (`escalate`: the flag travels with the case). Without them C7 warns twice. `RecipeCodec` now models the key
     (`stageOrder`), so it is not "unmodelled".
   - `exam` on the six model agents' files (intent-refiner → intents; matcher, warrant-writer, judge → dockets;
     fast-reader, strong-reader → documents). Without it C12 warns (and errors in Ship) on 4 blocks.
   - `team.yaml` (new), with its manifest entry; `data/MANIFEST.yaml` refreshed (total 1,827,456 → 1,835,413 bytes).
8. **Team registry shape** (`team.yaml`, JSON syntax like the rest): `roles` (role cards: id, name, aliases, says,
   people, register_role, approval_limits) and `people` (id, name, role, queue, escalates_to, covers). Acme's four
   register roles became four cards, plus **`owning-reviewer`** (alias "the owning reviewer", the review gate's `asks`
   in all three recipes; people = root, obligation and field owners). Only the field-owner card carries an approval
   limit: the customer's `invoice_usd: 25000`. `data/register/reviewers.json` is unchanged (H0 scenarios and the router
   read it); `TeamRegistry.reviewersRegister` rebuilds it row for row and a test holds them equal.
9. **Who a gate names:** a new gate key `who` (a role card or person id; `RecipeCodec` models it, after `asks`) wins
   over `asks`. Acme's gates use no `who`: their `asks` resolves through the alias. C8's fixes write `who`.
10. **Minimal new models, absent = no problem:** `ship/environments.yaml` (C14, C15; F11 draws it) and
    `train/zones.yaml` (C17; F6 draws it). Acme has neither, so C15 and C17 find nothing on it; the customer's
    `intake/controls.yaml` (C16) is likewise optional. Acme was not given these files (no data to put in them yet).
11. **C11 with Acme's registry:** `models.yaml` has no versions, so a bare id is the pin (they are dated model names).
    A registry entry with `versions` makes a bare id float; "pin current" writes `id@<last version>`. A builder crew's
    agent with no model is not flagged (it runs its CLI's own model); a system block with no model is.
12. **Ghosts** count only when `place` is `rehearse` or `ship` (§ 8), via C10.
13. **Badges:** an error rings its block red (`BlockState.error`, after any Rehearse state) and draws the wires it names
    solid red (§ 6.1 "refused"); warnings do not ring a block (no amber port glyph yet) but show in the run bar's list
    and its colour (`runBarWarnings`). The run bar's count opens a popover listing problems with their graph fixes and
    "Fix all safe".
14. **Debounce:** 30 ms, `Task.detached` for the run, generation counter so an older run never overwrites a newer one.
    `useChecks(_:)` and `checkNow()` run synchronously (tests, the preview window, a harness).
15. **Project fixes** (`ProjectFixes.apply`) edit the file through `DocFile`, keeping keys, order and comments; a JSON
    syntax file that changes is rewritten in the writer's two-space form (as RecipeCodec does).

## Timings

`CanvasCheckRunTests.testChecksRunUnder50msOnThe200BlockGraph` (debug build, M-series Mac, the 200-block / 300-wire /
12-frame synthetic graph, Acme's context): **median 23.3 ms for all 18 checks** (7 runs, 21.7–23.9 ms). Per check
(median): R0 7.4 · C8 6.5 · C10 1.1 · C7 1.1 · C5 1.0 · C6 1.0 · C12 1.0 · C9 0.8 · C11 0.8 · C1 0.7 · C4 0.6 · C2 0.4
· C14 0.15 · C13, C3, C15–C17 < 0.01 ms. Written to `app/build/test-artifacts/canvas/check-perf.txt` on every run. C7
was 41 ms before its downstream walk became lazy. Acme 2015's whole project (3 recipes + project checks) checks in
about 30 ms.

## Open issues

- **`RecipeV2.checkProblems` sees RecipeV2's view of a recipe**, which drops keys RecipeV2 does not model
  (`recorded_only`) and fills a default `dollars`; on Acme it reports C7 twice and C13
  (`dollars` 5 > `daily_usd` 4). The canvas, the loader and the CLI check the codec's graph and are clean; only R0 is
  asserted equal between the two. Either RecipeV2 keeps unknown keys or callers should check files through
  `ProjectCheck`.
- **Problems rotor** and an amber port glyph for warnings: lane C / F3.
- **C2 is per recipe**, not per field: a recipe's data class comes from its use case; per-wire classes (§ gap analysis
  row 3, data-class zones) wait for F6 / the data boundary map.
- **C3 and C16 read files the canvas does not draw yet** (Intake's contract board is F5); their fixes are file edits
  through `ProjectFixes`, not graph undo steps.
- **C12's `exam` key** is new on agent files; the full exporter writes it, but `SystemProjectChecks.checkAgents` does not
  validate it yet (C12 does).
- `REFERENCE.md` does not mention `team.yaml` (only the full export rewrites it).

## Rebase onto H2 and canvas part 2

The reference was regenerated with `tools/export-reference.py --recipes-only` after resolving the exporter (H2's
`no_recordings` and F2's `exam` both written by `reference_agents`); the exporter reproduces every committed recipe,
agent, `team.yaml` and MANIFEST byte for byte (manifest total 1,841,993 bytes). The Acme scenarios were re-run in mock
mode against `scenarios/.baseline` (see the lane report for the result).
