# V2 F0a · Format v3: notes for review

**Status:** F0a built in worktree `lab-oneroof-studio-v2-f0a-format` (not landed) · **Date:** 2026-12-04 · **Workstream:** LAB-ONEROOF-STUDIO (LAB-2582; LAB-2584–LAB-2588)

> **One line:** Recipe files stay JSON inside `.yaml` (D69) and now carry `"format": 3`, typed ports with declared
> output values, the full condition grammar and a stable `id` on every transition; Acme 2015's eleven `{step: done}`
> transitions became conditions on what the lab really records, and its `review` gate is now where every case ends.

## The file format decision

Already decided by **D69** (`docs/decisions/20261204_01_studio-v2-scenarios-and-format-decisions.md`): JSON in
`.yaml`, notes in the `*.notes.json` sidecar (D64), "comments preserved" dropped for these files. LAB-2584's ADR item
points there; no new ADR was written. Hand-written YAML-syntax recipes still load, and F0's ordered tree keeps their
comments.

## What format 3 adds

| Item | In the file | In code |
|---|---|---|
| Marker (LAB-2582) | top-level `"format": 3`; no key = format 2 (stages, before F0a); v1 recipes keep `format: 1` | `RecipeV2.formatVersion = 3`, `readableFormats = 2...3`; a newer format is refused by `RecipeV2.parse`, `RecipeCodec` and `SystemProjectChecks.checkRecipes`; `RecipeV2.tree` always writes 3 |
| Typed ports (LAB-2584) | a stage's `inputs` / `outputs` items may be `{"name", "type", "values"}` (plain names still read) | `Graph/PortTypes.swift`: `PortType.registry`, `widenings` (`verified → citations` only), `PortDecl`; `TypeRef.agent`, `inputDecls`, `outputDecls`; `Port.origin` |
| Declared values (LAB-2585) | `values` on an output; agent files gain `"type"` (agent type) and `"ports"` | `AgentType.all` (§ 9.1, § 9.2 and the engine parts' own types), `EngineParts.all` (the 16 Acme agents: typed ports, values, `result` values) |
| Condition grammar (LAB-2586) | `when`: `output` + `equals` / `in` / `not_in` / `at_least` / `at_most` / `present`; `verdict`; `rounds_left`; `budget_left`; `gate_answer`; `all`; `any` | `TransitionCondition` (parse `from(_:)`, emit `json`, `condition` ⇄ `init(_ c: Condition?)` one to one with the canvas), evaluated by `TransitionEngine.holds` |
| Stable wire ids (LAB-2587) | `"id"` first in each transition | `RecipeTransitionV2.id`; `withIds` gives older files F0's ids (`<from>><to>`, `#2` …), never one already used; `RecipeCodec` writes ids only for format ≥ 3 so a format-2 file saves byte for byte |

**Where a port's type comes from** (`Ports.derive`): the file's declaration (`origin: declared`), else the engine
part named by the role's `agent` (`part`), else F0's name table, now `PortType.legacyNames` / `guessed(fromName:)`
(`guessed`, files before v3 only). A declared type outside the registry is a validator problem.

**Evaluation rules** (`TransitionEngine.holds`): values compare case-insensitively; `present` = written and not
blank; `at_least` / `at_most` need a number (text never holds); `budget_left` = `overBudget == nil`; `gate_answer`
reads the gate the transition leaves, else the gate answered last (`RecipeRunState.lastGate`, new, optional so old
run records decode). A gate with no `on_<answer>` now follows its own transitions (`TransitionEngine.answer`).

**Validator** (`RecipeV2.problems`): unknown `when` keys are refused in format 3 (format 2 keeps ignoring `step:
done`); a test needs an output and an output needs a test; values used in `equals` / `in` / `not_in` must be among
the output's declared values; `gate_answer` must be some gate's answer; empty `in` / `all` / `any` lists; duplicate
transition ids; transitions may start at a gate; a gate reached only through another gate's answer counts as reached.

**Fixes on the way:** `equals: true` (a boolean) used to read as no value at all (F0 gap 6), so the old
`escalate equals true` condition was silently half-read; booleans and numbers now read as their text and are written
back typed. `Condition` gains `.noBudgetLeft` (`budget_left: false`) to stay one to one.

## Acme 2015 migration (LAB-2588)

Truth: `conformance/cases.json` (r01: the checker escalates, the interpreter still writes the warrant, the router
queues it escalated) and `CaseRun` (every step runs in order; a case stops only when a part fails or, with no
recording and `on_missing: escalate`, sends it to a person; every case ends in a reviewer's queue).

Every transition now reads the step's **`result`**, which every engine part writes (`CaseRun`'s step `result`) and
now declares: `ok`, plus `escalate` / `skipped` where the part can say so. `failed` is never declared or wired: a
failed step always ends the case (`TransitionEngine` finds no transition and ends the run, as the emulator stops it).

| Recipe | Transitions (id: condition) |
|---|---|
| docket-change-to-action | `cutter>shortlist`, `shortlist>matcher`, `matcher>guard`, `mapper>checker`, `interpreter>router`, `router>review`: result = ok · `guard>mapper`, `checker>interpreter`: result ∈ ok, escalate · `matcher>review`, `interpreter>review`: result = escalate |
| document-to-record | `fast_reader>prover`, `prover>rules`, `router>review`: ok · `rules>strong_reader` / `rules>router`: failing present / absent (unchanged) · `strong_reader>router`: ok, skipped · `fast_reader>review`, `strong_reader>review`: escalate |
| obligation-lookup | `lookup>router`, `router>review`: ok |

- **`checker → router when escalate = true` was removed.** In the lab the escalation never skips the warrant: it is
  the router's choice of reviewer (GC-Regulatory first). Under first-match it was also unreachable (the unconditional
  `checker>interpreter` came first), and its ports did not type-check (`escalate` is a flag, the router takes a
  warrant). Its sentence moved to `router>review`; `checker>interpreter` says the escalation travels with the case.
- **The `review` gate is wired, not deleted** (F0 gap 8): `router → review` in all three recipes (the design's
  "… → interpreter → gate", § 10; "every case ends with a person"), plus the `on_missing: escalate` paths. Its answers
  follow `EmulatorEngine.decide`: `on_approve` and `on_correct` → `finish` (the review closes; a correction is a
  label), `on_reject` → `end`, `on_escalate` → `review` (re-opened in the root reviewer's queue: the gate asks again).
  The validator's "never reached" and "no path reaches the finish" problems are gone.
- **Declared values:** the guard's `changes` carry the lab's labels `material, inserted, deleted, moved, reworded`
  (§ 6.2's example says `cosmetic, equivalent`; the lab's word for both is `reworded`); the matcher's `pair_scores`
  `equivalent, material, unrelated`; the checker's `escalate` `true, false`; the judge's verdict `PASS, FAIL`.
- **Added types** beyond § 5.3, for what Acme's parts really pass: `register`, `controls`, `queue`, `flag`,
  `intents`, `result`. F0's guess called the register `untyped` and queues `record`.

**What changed in the reference files:** the 3 recipes (format marker, typed `{name, type, values}` port entries
with `result` last, transition ids and conditions, the gate's four answers), the 16 agent files (`type` and `ports`
added, nothing else touched), and `data/MANIFEST.yaml` (their sha256 and sizes; total 1,812,960 → 1,827,456 bytes).
Written by the exporter: `tools/export-reference.py` now builds recipes and agents from `PART_PORTS` /
`reference_recipes()` / `reference_agents()` (a full export writes the same files), and
`--recipes-only --out references/acme-2015` rewrites just these and refreshes their manifest entries without the labs.
`FormatV3Tests` compares the agent files and recipe stages with `EngineParts` so the two tables stay in step.

**Outcomes are unchanged:** `CaseRun` still walks stages in order and never reads transitions (F4a), so no scenario,
conformance case or emulator answer moved; `FormatV3Tests.testWalkingTheTransitionsFollowsTheLab` walks each recipe
by its transitions with the lab's results and gets the lab's path (r01 escalated, the matcher's and r05's
`on_missing` escalations, the ladder with and without failing fields, the lookup).

## Deviations

- `result` is an explicit last output of every stage in the files (so the validator, the picker and C9 see it like
  any output) rather than an implicit engine port. A wire whose condition reads `result` is drawn from the data port
  the target takes (`RecipeCodec.ports`), not from `result`.
- Builder recipes (`RecipesV2.builtIn`, v1 presets) declare no port types: their ports stay guessed until F3/F5 give
  builder agent types typed ports.
- `RecipeV2.problems` still reports three builder-only rules on every Acme recipe (`sources: intake`, the lead
  `router` does not play the first stage, finish `result: review`); they were there before F0a and are out of scope
  (system projects are checked by `SystemProjectChecks`). Tested as exactly those three.
- Canvas tests updated for the migrated graph: the docket's speech now reads "changes to guard, changes to review"
  (the matcher has a second wire); Tidy's "checker → router dips under the return row" check became "router → review
  is drawn"; the insert-refused test uses `interpreter>router` (a warrant cannot feed a verifier);
  `WorkbenchSnapshotTests` reads the `matcher>review` wire ("when result = escalate") instead of `checker>router`.

## Open issues

- **F4a must decide the strong reader:** with no failing field the transitions go `rules → router`, but `CaseRun`
  runs the strong reader anyway and records a `skipped` step, which the normalised outcome keeps. When F4a walks by
  transitions, either it records bypassed blocks as skipped or the path level expects one step fewer (r05, r06).
- **F4a must write `outputs["<stage>.result"]`** (and the declared outputs) into `RecipeRunState` per step; nothing
  writes them yet.
- `TransitionCondition` ⇄ `Condition` is one to one on canonical forms; a hand-written `when` that orders its keys
  unusually (`present` before `equals`) gives the same meaning but a differently ordered `.all`.
- The gate's `on_escalate: review` is a self-loop; Tidy breaks it like any cycle, F1 may want a loop glyph for it.
- `REFERENCE.md`'s "File format" paragraph does not mention format 3 yet (it is written by the full export only).
- C9 itself (every declared value has a path, "otherwise") is F2; `FormatV3Tests` checks the rule on Acme today.
