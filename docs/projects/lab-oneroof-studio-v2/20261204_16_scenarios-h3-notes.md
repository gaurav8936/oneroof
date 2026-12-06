# Scenarios H3 · Cross-place checks X1–X10 and file contracts: notes for review

**Status:** H3 built in worktree `lab-oneroof-studio-scenarios-h3` (not landed) · **Date:** 2026-12-04 · **Workstream:** LAB-ONEROOF-STUDIO (H3a–d = LAB-2554, LAB-2555, LAB-2556, LAB-2557; LAB-2580's done-when; LAB-2646 reported)

> **One line:** the ten cross-place checks run as ordinary F2 `CanvasCheck`s over the project's files, in
> `oneroof-check` (new "cross-place" section), the loader (`SystemProjectChecks.checkAll`, place "Cross-place") and
> `roof scenarios check`; every exchanged file has a JSON schema checked by a small in-house validator; Acme 2015 now
> pins its models in the package and is clean (0 errors, 1 warning: LAB-2646).

## What was built

| Item | Where |
|---|---|
| X1–X10 (`CrossPlaceCheck: CanvasCheck`, `CrossPlaceChecks.standard`, report, coverage) | `app/Sources/OneRoofCore/Scenarios/CrossPlaceChecks.swift` |
| What they read (`CrossPlaceFacts`: every exchanged file parsed once, in parallel) | `app/Sources/OneRoofCore/Scenarios/CrossPlaceFacts.swift` |
| JSON-schema validator (subset) and `SchemaStore` | `app/Sources/OneRoofCore/Scenarios/CrossPlaceSchemas.swift` |
| 23 schemas | `app/Sources/OneRoofCore/Resources/schemas/*.schema.json` |
| `CheckContext.crossPlace` (one new optional field), `loadWithCrossPlace`, `packageModelPins` | `Checks/CanvasCheck.swift` (one line), `CrossPlaceFacts.swift` |
| C11 reads the package's pins | `Checks/ChecksC1toC12.swift` (one call), `CheckModelRegistry.pin(_:packagePins:)` in `CrossPlaceChecks.swift` |
| `oneroof-check` cross-place section (text and `--json` keys `cross_place_checks`, `cross_place`, `cross_place_coverage`) | `Checks/ProjectCheck.swift` |
| Loader place "Cross-place" | `SystemProjectChecks.checkAll`, `SystemProjectChecks.checkCrossPlace` |
| `roof scenarios check [--project DIR] [--json OUT]` | `Scenarios/ScenariosCLI.swift` (was "not yet") |
| Schemas shipped in the app | `app/scripts/bundle.sh` copies them to `Contents/Resources/schemas`; `Package.swift` excludes `Resources` from the target |
| Model pins in the reference, the exporter, and one use-case fix | `tools/export-reference.py` (`MODEL_PINS`, `pin_models`, `pin_package`, `write_pins`); `references/acme-2015/{models.yaml, package/manifest.yaml, recipes/obligation-lookup.yaml, data/MANIFEST.yaml}` |
| Tests | `app/Tests/OneRoofCoreTests/CrossPlaceCheckTests.swift` (30 tests) |

## The checks as built

Severity is error unless noted. Fixes follow F2: "safe" only when the edit makes the design stricter or says what it
already does.

| ID | Rule as implemented | Fix (safe?) |
|---|---|---|
| X1 | every intent with decision `route` names a recipe (its own `recipe`, else its use case's); the recipe is in `recipes/`; the recipe's `use_case` equals the intent's. Also every use case's `recipe` exists and agrees. | pick a recipe (advice); send to a person (file edit, no); set the recipe's use_case (file edit, no) |
| X2 | an intent is restricted when it says so, a restriction names it, its use case is restricted, or the controls class its use case `restricted`; then its decision is `person` or `refuse` and it names no recipe. A restriction ends at person/refuse and names only real intents. | wire it to a person (yes); clear its recipe (yes) |
| X3 | every model a recipe role or agent file names is in `models.yaml`; with a package, it is pinned in `package/manifest.yaml` `models:` to a version `models.yaml` lists; an `id@version` in a recipe must equal the package's pin; a package pin must name a registry model. One problem per model, pointing at every place that names it. | pin current (`models.<id> = <last version>`, yes); "pin current" for all when the package has no `models:` (yes) |
| X4 | for every stage played by an agent file: the agent type's `takes`/`gives` meet the stage's typed inputs / outputs (`PortType.feeds`, `any` matches all), and every stage port exists on the agent's declared `ports` with a compatible type | swap agent (advice, lists the agents that fit); change the stage (advice) |
| X5 | for every scenario that routes to a recipe, every stage whose agent has `emulator.mock` (plus the intent recogniser when `llm_refinement` is on, by the controls or the scenario): no recordings is an error; request-keyed and document-keyed recordings must hold the scenario's sample / attached document. Declared gaps are not holes: the agent's `emulator.no_recordings`, a fault at that block/role/agent, or a step the scenario expects as `no recording`. Request-keyed recordings are a **warning** (LAB-2646). Escalation readers and content-keyed recordings (the matcher's pair hashes) are coverage lines only: which inputs they get is known only to a run (R5 checks those). | record from a slot (advice); declare the gap (`emulator.no_recordings`, file edit, no) |
| X6 | every exam in the package's `evals` has a golden set in `evals/sets/`, at least one numeric bar, and only bars the set itself defines in `must_pass` | add a bar (the set's own, yes); add the set (advice) |
| X7 | per recipe: its data class (`data_class`, else the controls' class of its use case) must be allowed by every stage's agent `permissions.data_classes` and model `data_classes` (a stricter class allowed covers a looser one; synthetic = public), and restricted data never reaches a hosted model. One problem per recipe, at the first block that breaks it and the wire into it. | swap to an open-weight model (advice, lists them) |
| X8 | every gate answer has a path (`on_<answer>` or a `gate_answer` wire) to a block, `finish` or `end`; with a cast, at least one person who may answer the gate (the team card or person its `who`/`asks` resolves to; everyone on the register without a team) is in `scenarios/cast.yaml` | add a transition (advice); add to cast (advice) |
| X9 | every exchanged file a schema describes parses and validates; at most 5 violations listed per file (then "n more"); jsonl files per line | open in YAML (advice) |
| X10 | every scenario: sample, `traces.use_case`, intents, outcome recipe, review queue and reviewer, `people[].who` and `.at` (a gate of its recipe), `path.passes` / `steps` (blocks of its recipe or intake steps), `path.avoids` (any block, intake step or write kind), `path.wires` (`from`/`to` blocks, `id` a transition or gate answer), `faults[].at` (block, role, agent, write kind, or a register file for `register_miss`); scenario files that do not load; cast people; the suite's `smoke` ids | pick from the list (advice, lists the choices) |

## Choices made (no owner QA in this lane; each is a default to revisit)

1. **One framework.** X-checks are `CanvasCheck`s with ids `X1`…`X10` and only `runProject`; `CrossPlaceCheck` is a marker
   protocol. They read one new optional field, `CheckContext.crossPlace` (nil on the canvas, so recipe checks and the
   run bar are untouched). Sorting, problem ids, fixes, `ProjectFixes.apply` and the CLI line format are F2's.
2. **Not in `CanvasChecks.standard`.** The X list is its own list, run by the loader, `oneroof-check` and `roof scenarios
   check`; the canvas run bar stays R0, C1–C17 (F2's "CLI equals the run bar" still holds per recipe). Showing X
   problems on blocks belongs to the Build places (H4/H6), which can read `GraphRef.block` from them.
3. **Problems point at files and blocks.** Every X problem carries a `.file(path, key:)` ref (the loader's file column);
   block-level ones (X4, X7, X8) also carry `.block(stage id)`, and X7 the wire into it.
4. **The loader shows them once.** `checkAll` gains a place "Cross-place"; the "Checks" place runs `ProjectCheck` with
   `crossPlace: false`, so nothing is listed twice. `ProjectCheck.run` includes them by default (its `ok` now counts X
   errors), which is what `oneroof-check` and the Woodpecker `checks` step run. No new CI step: the `checks` step covers it.
5. **Acme's one real X1 finding was fixed in the data.** `obligation-lookup` said `use_case: regulatory_questions`, a
   use case only the controls know; its intents (`reg_obligation_question`, `reg_filing_deadline`) are in
   `regulatory_dockets`, and the emulator always uses the case's (intent's) use case. The recipe now says
   `regulatory_dockets` (both classes are public, so C2 and R1 are unchanged); the controls' `regulatory_questions`
   switch is now unused (left alone: it is the lab's).
6. **Model pins (X3, gap 4): both places the design names.** `models.yaml` entries get `versions: [<pin>]`, and
   `package/manifest.yaml` gets `models: {id: version}` after `evals`. Pins: `claude-haiku-4-5` → `20251001`,
   `claude-sonnet-4-5` → `20250929` (dated snapshot ids), `ed-minilm-l6-3way` → `int8-23MB` (its recordings'
   `recorded_from.version`), `rules` → `0.1.0-57ed6cc` (the acme-lab image it runs in), `moonshot/kimi-k3` and
   `qwen3-1.7b-class` → `2015.1` (never run by the reference; the reference's version). All six are pinned although X3
   needs only the five that are named.
7. **C11 agrees with X3.** With a package that has `models:`, a bare id is pinned exactly when the package pins it to a
   registry version (`CheckModelRegistry.pin(_:packagePins:)`); `id@version` keeps C11's own rule. Without a `models:`
   section C11 behaves as in F2 (registry only) while X3 says "the package pins no models": the one place they differ,
   kept so projects without a package keep their C11 results. C11's "pin current" writes `id@version` into the recipe;
   X3's writes the package pin. Unpinning a model in the package turns both red; X3's fix turns both green (tested).
8. **The exporter reproduces it.** `export-reference.py` writes the pins in a full export and in `--recipes-only`
   (`write_pins`, idempotent). A full export from the labs into a scratch folder is byte-identical to the committed
   reference (`diff -r`: no differences, 182 files, 1.85 MB, about 23 s).
9. **Schemas: JSON Schema 2020-12 syntax, a subset.** 23 files, `$id` `oneroof:<name>@1` (versioned), each naming its files
   in `x-oneroof-files` / `x-oneroof-not`. Keys a file may add beyond the schema are allowed (a newer One Roof's file
   still validates); the schema fixes the keys places rely on and their types and enums. The validator implements
   exactly `type` (incl. `integer`, type lists), `enum`, `const`, `properties`, `required`, `additionalProperties`,
   `items`, `minItems`, `minLength`, `minimum`, `maximum`, `anyOf`, local `$ref`; a test fails if any schema uses another
   keyword. No new dependency.
10. **Schema coverage.** recipes, agents, intents, use_cases, contract, restrictions, controls (defaults and customer),
    input_gate, team, cast, scenario, suite, models, package manifest, eval-set, eval-item (per jsonl line), system,
    layout and notes sidecars, plus datasets, train-job, zones and environments (C15/C17's files). The only exchanged
    file without one is `intake/rules.json` (the lab's scoring rules, read by the intake scorer only); recordings and
    `data/` are evidence, not exchanged files.
11. **Where schemas are read from.** `ONEROOF_SCHEMAS`, else the app's `Contents/Resources/schemas` (bundle.sh), else the
    checkout (debug builds, tests, `swift run`); loaded once per process. With none found, X9 is a warning ("files were
    not checked"), never a silent pass. A release `oneroof-scenarios` outside the app needs `ONEROOF_SCHEMAS`.
12. **X5 is static.** It reads files only (§ 22.7.2 "no run"), so it cannot know which provision pairs the matcher sees
    or which fields reach the strong reader; those are coverage lines and R5 checks them at run time. A scenario's
    reached recipe is its `expect.outcome.recipe`, else its sample's `expected.recipe`, and only when the decision is
    `route` (refused and person samples still name a recipe, H0 finding 4).
13. **LAB-2646 as a warning.** Any recordings file whose rows are keyed by `input_ref.request` gets one warning per role,
    naming any scenario with its own (non-sample) request. Acme's warrant writer is the one case, so Acme shows
    `0 problems, 1 warning`. The issue's done-when (content keys match, or the miss declared) is not met by H3; the
    warning keeps it visible.
14. **LAB-2580's done-when is met.** With `llm_refinement: true`, the intent refiner (and the judge, if a recipe used it)
    reports "declared, no recordings (…)" in the coverage lines and no problem; removing its `no_recordings` turns X5 red.
15. **X10's `avoids` may name a write kind** (`committer`, `write`, `outbox`) that the recipe does not have: r01 avoids
    `committer`, and "never writes" stays meaningful if someone adds a committer later. `passes`, `steps` and wires must
    name real blocks of the scenario's recipe or intake steps (`schema`, `input gate`, `intent scoring`, `refinement`,
    `allowed?`, `decision`, `intake`, and their `intake.*` block ids).
16. **X8's cast rule** is "someone who may answer the gate is in the cast", not "every answer is someone's default":
    which answers get exercised is coverage, and coverage is never a bar (D58).
17. **X7's class order.** An agent or model allowed a stricter class may see a looser one (confidential covers public);
    synthetic counts as public (`ControlsModel.rank`). Only restricted data is barred from hosted models here; C2 still
    checks the customer's `allowed_models`.
18. **Speed.** Files are parsed concurrently (`DispatchQueue.concurrentPerform`), X9 validates one file per worker, the
    recordings are read once per file, and files no schema describes and no check reads are not parsed.
19. **Existing tests adjusted** (each because Acme's package now pins every model): `CanvasCheckTests.test_C11_floatingModel_fails`
    drops the package from its context; `CanvasCheckRunTests.brokenDocket` unpins Haiku in the package; `BlockSearchTests.testEveryUnpinnedModel`'s
    copy strips the other models' versions (it has no package). `ScenariosCLITests` no longer lists `check` as "not yet".

## Proof

- `CrossPlaceCheckTests`: 30 tests, 0 failures. A `_passes` and a `_fails` test per check, named after it
  (`test_X4_interpreterInTheMatcherSlot_fails`, `test_X9_malformedIntentsJSON_fails_namingTheFileAndThePath`, …), plus
  the validator subset, schema keywords, sidecars/suite, CLI, loader + `oneroof-check`, and the timing test.
- H3c: a malformed `intents.json` fails with `intake/intents.json: intents[2].decision: must be one of route, person,
  refuse, found maybe (schema intents)` (and `intents[4]: id is required`, `threshold: must be at most 1, found 1.5`); a
  file that is not JSON fails with `intake/intents.json does not read: not JSON …`. Every Acme file validates.
- H3b: removing `claude-haiku-4-5` from the package's `models:` gives one X3 error, "claude-haiku-4-5 is named but the
  package does not pin it", fix "Pin current (claude-haiku-4-5@20251001)" (safe); C11 is red on the interpreter block too;
  applying the fix clears both.
- H3d: putting `warrant-writer` (an Interpreter) in the matcher slot gives one X4 error on block `matcher`: "docket-change-to-action:
  matcher is played by warrant-writer, an Interpreter that does not fit its wire: an Interpreter takes citations, the stage
  brings candidates (pairs); … it has no input candidates; …", fix "Swap agent (matcher)" (the one agent that fits).
- Acme 2015: `roof scenarios check --project references/acme-2015` → clean, 1 warning (X5, LAB-2646), exit 0.
  `oneroof-check ../references/acme-2015` → clean, cross-place section "0 problem(s), 1 warning(s)", exit 0.
- `oneroof-scenarios run --project ../references/acme-2015 --mode mock`: **13/13, 0 failed, 0 changed**, exit 0
  (the use-case edit moved no outcome; no baseline re-accepted).
- Timings (machine load average about 30 throughout: other lanes building):
  - `CrossPlaceCheckTests.testCrossPlaceChecksRunUnder50msOnAcme` (debug, in process, X1–X10 including reading every
    file, 9 warm runs): **median 33.1 ms** (32.3–33.6). Written to `app/build/test-artifacts/scenarios/cross-place-perf.txt`.
  - `oneroof-scenarios check` (debug binary, the report's own figure, cold process, schemas loaded each time): 43–63 ms;
    a release build of an earlier revision: 27–46 ms. Before parallel parsing and reading recordings once, a debug run
    took 190 ms.
  - Per check (debug): X9 6–16 ms (it validates every file), X10 about 1 ms, the other eight under 1 ms each; reading
    the files is the rest.
- Full package (`app/Vendor` linked to the main checkout's GhosttyKit and RoofVT, `--manifest-cache none`): `swift build`
  clean; `swift test` **1,834 tests, 0 failures, 3 skipped** (the three print-only smoke tests). `tests/run.sh` 80 passed.

## Open issues

- **LAB-2646 stays open** (warning by design): make the warrant writer's content keys match the emulator's facts, or
  declare the miss, then the warning goes.
- **X problems are not drawn on the canvas yet.** They carry block and wire refs; H4/H6 (the place, on-save runs in the
  Build places) should show them. The design's "on every save" tier (D46) needs H6's `ScenarioStore`; today they run
  in the loader, `oneroof-check`, `roof scenarios check` and CI.
- **X4 only sees agent files.** A role played by an engine part with no agent file is skipped (Acme has a file for
  every part). F5's agent cards may want X4 to read `EngineParts` too.
- **The controls' `regulatory_questions` switch** (and `vendor_payments`) name use cases `use_cases.json` does not have.
  Not an X-check today; C16 or a future X could flag controls keys that name no use case.
- **Schemas describe, not prescribe, recipe v1 files**: the recipe schema accepts a roles list or map so builder recipes
  validate; tightening per `kind` waits for F3.
- **SCN-H8c** (runtime answers checked against the same schemas in smoke) can reuse `SchemaStore`/`SchemaValidator`; it
  needs response schemas (`/intake`, `/cases/{id}`) that H3 did not write.
- `REFERENCE.md` does not mention the pins (only a full export rewrites it, and the full export reproduces it unchanged).
