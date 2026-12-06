# V2 F0 · Graph core: notes for review

**Status:** F0 built in worktree `lab-oneroof-studio-v2-f0-graph-core` (not landed) · **Date:** 2026-12-04 · **Workstream:** LAB-ONEROOF-STUDIO (LAB-2478)

> **One line:** `OneRoofCore/Graph` reads every Acme 2015 recipe into a graph and writes it back byte for byte without
> changing the on-disk format; these notes list where the code differs from the design reference V2 § 15 and the
> format gaps to close in F0a (file format v3).

## What was built

| File | What |
|---|---|
| `app/Sources/OneRoofCore/Graph/Graph.swift` | The model (§ 15): `Graph`, `Block`, `BlockKind`, `TypeRef`, `Port`, `Ports` (derived), `PortType`, `PortRef`, `GraphWire`, `Condition`, `GraphFrame`, `Budget`, `GraphRole`, `GraphLayout` and `LayoutSidecar` (`*.layout.json`), the `GraphCodec` protocol |
| `app/Sources/OneRoofCore/Graph/RecipeCodec.swift` | `RecipeCodec`: recipe ⇄ graph (§ 13.2), `Condition` ⇄ `when` |
| `app/Sources/OneRoofCore/Graph/DocTree.swift` | The file as written: an ordered tree (`DocNode`) that keeps key order, scalar text, YAML comments and untouched lines; JSON and YAML writers; `DocTree.merge` |
| `app/Sources/OneRoofCore/RecipeV2.swift` | `RecipeYAML` (the existing recipe YAML reader) now builds the ordered tree; `parse` still returns `JSONValue`, so every existing caller is unchanged |
| `app/Tests/OneRoofCoreTests/GraphRoundTripTests.swift` | 15 tests: the § 19 proof plus edits, YAML comments, the sidecar |
| `app/Tests/OneRoofCoreTests/WireConditionTests.swift` | 7 tests: `Condition` encoding |
| `app/Tests/OneRoofCoreTests/PortDerivationTests.swift` | 7 tests: ports from `typeRef`, joins, shapes |

## "Byte-identical apart from formatting", as tested

1. Unchanged graph, saved with the original: the original bytes (all 3 Acme recipes).
2. The writer with no shortcut: the file's tree, and the graph's tree merged over it, write the same bytes (the JSON
   writer reproduces `json.dumps(indent=2, ensure_ascii=False)`).
3. No original (a new file): the JSON value equals the original's (only key order and number spelling such as
   `0.0` → `0` may differ), and loads back into the same graph (also when written as YAML).
4. `RecipeCodec.recipe(from: graph)` equals `RecipeV2.parse(file)`: the runtime reads the same recipe.
5. Edits: a changed sentence changes one line; a changed condition changes only its `when`; a removed wire removes
   only its lines; an added block keeps every other line (and every unmodelled key) as written; in YAML syntax,
   comments stay with their key and a changed line keeps its comment.

## Deviations from § 15

- **Renamed for name clashes:** `Wire` → `GraphWire`, `Frame` → `GraphFrame` (roofd has its own `Wire` and `Frame`,
  and `RoofdTests` imports both modules: ambiguous), `Layout` → `GraphLayout` (SwiftUI's `Layout` protocol is used by
  app views such as `FlowLayout: Layout`), `Direction` → `Port.Direction`, `Verdict` → `Condition.Verdict` (the
  Factory has a `Verdict`). `Port` stays, but app code that imports Foundation must write `OneRoofCore.Port`.
- **`Graph` has more than four fields**, so a save never drops anything: `roles` (a block points at its role through
  `typeRef.name`; roles are shared between stages), `settings` (file keys not on the canvas: id, name, kind, lead,
  sources, record, rehearse, use_case …) and `unmodelled` (paths of keys the canvas does not model, for the § 13.3
  rule 4 banner). Blocks, wires and frames carry `properties` (the entry's other keys).
- **`TypeRef`** is `{part (role, gate, finish, end, data, write), name, inputs, outputs}`: the declared ports. Recipe
  files have no agent type or engine part per stage yet.
- **`Condition`** adds `.absent(output)` and `.noRoundsLeft`: today's files use `present: false` and
  `rounds_left: false`, which § 15 cannot express.
- **`GraphWire.source`** says how a wire is written: a transition, a gate's `on_<answer>`, a gate's `next`, or the
  finish line's `on_fail`.
- **`end`** is a `.finish` block with `typeRef.part == .end`; it exists only while a wire goes to it and is written
  nowhere.
- **`Layout`'s points and rects** are `GraphPoint` / `GraphRect` (`{x, y}` in JSON), not `CGPoint` / `CGRect`
  (which encode as arrays). The sidecar also stores the ghosts (§ 13.2) and a `version`.
- **Stable IDs:** a block's id is its stage id, gate id, `finish` or `end`. A wire's id is `<from>><to>` for a
  transition (`#2`, `#3` … for repeats of the same pair, in file order), `<gate>.on_<answer>` / `<gate>.next`, and
  `finish.on_fail`. Frames: `pattern`, `budget`, `group:<id>`. A wire's id changes if its ends change.

## Format gaps for F0a (file format v3)

The on-disk format is unchanged. These are what the canvas cannot express or read from today's files:

1. **The Acme `.yaml` files are JSON syntax** (by design, REFERENCE.md "File format"). YAML comments therefore never
   occur there; the YAML-syntax path keeps comments (tested on the § 9.2 example), but nothing writes YAML today
   (`RecipesV2.save` writes sorted JSON).
2. **No port types.** Stages declare input and output *names* only. F0 infers a type from the name
   (`PortType.synonyms`: `candidates` → pairs, `pair_scores` → changes, `affected` → citations …); a name the table
   does not know gets the placeholder `untyped`, which joins anything. The inference is a heuristic, not a
   declaration.
3. **No value lists on outputs.** Only a `verdict` output gets PASS / FAIL. The guard's `material, inserted, deleted,
   cosmetic, equivalent` (§ 6.2) and check C9 need declared enums.
4. **`when: {step: done}`** (every Acme forward transition but one) is not in the recipe vocabulary: the runtime
   ignores the key and treats the transition as unconditional. F0 reads it as no condition and keeps `step: done`
   as written (round-trip only).
5. **`TransitionCondition` reads only `output` + `equals` / `present`, `verdict`, `rounds_left`.** The codec also
   reads and writes `in`, `not_in`, `at_least`, `at_most`, `budget_left`, `gate_answer`, `all`, `any` (so the canvas
   can express § 6.2), but the runner ignores them: they are round-trip-only until the engine reads them.
6. **`equals: true`** (a boolean) is compared as text by the runner; F0 keeps the boolean on write.
7. **Keys the recipe reader drops, kept by F0 as unmodelled:** `use_case` (top level), `roles.<r>.can_only`,
   `roles.<r>.per`, `budget.per_case_usd` (the Acme budget has no `dollars`, so the runner's budget is its default
   $10), `transitions[i].when.step`.
8. **Gates no transition reaches.** Every Acme recipe has a `review` gate with only `on_reject: end`; nothing leads
   to it (the validator says "never reached"). F0 draws it with its one wire.
9. **No data, write or person blocks in the format.** External inputs (`docket.old`, `register`, `controls`) are
   unwired input ports; there is no `by: person`, no outbox write, no data source block. `BlockKind` has the cases;
   the codec reads `by: person` as a person block if one appears.
10. **No group budgets or lanes in the files.** `groups:` round-trips (map or list form) with an optional `budget`;
    lanes have no YAML (§ 7: grouping only).
11. **`finish_line.on_fail`** is a send-back with no condition in the file; F0 shows it as `FAIL and rounds left`.

## Open issues

- `PortType.synonyms` should be replaced by declared types in v3 (gap 2), and value lists by declarations (gap 3).
- A YAML flow map or list that changes is rewritten in canonical order (`{output, equals}`); the line's comment is
  kept, alignment spaces are not.
- `Port` is ambiguous with `Foundation.Port` in app code; F1 may prefer to rename it like `GraphWire`.
- Checks (C1–C12), Tidy layout and the UI are F1/F2.
