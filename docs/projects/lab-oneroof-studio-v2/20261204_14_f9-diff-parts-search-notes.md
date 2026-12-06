# V2 F9 · Graph diff and history, parts library, project-wide block search: notes for review

**Status:** built in worktree `lab-oneroof-studio-v2-f9-diff-parts-search` (branch `wt/lab-oneroof-studio/v2-f9-diff-parts-search`, not landed) · **Date:** 2026-12-04 · **Workstream:** LAB-ONEROOF-STUDIO (LAB-2630, LAB-2631, LAB-2632)

> **One line:** the workbench compares the canvas with the saved file or any git version of the recipe (added green,
> removed as red ghosts, changed amber) and writes Ship's "What changed"; a pattern frame saves as a versioned part
> that recipes use linked and pinned (`<id>@vN`), update or detach; ⇧⌘K searches every recipe's blocks by text or by
> predicates ("where is guard used", "every block on a hosted model", "every unpinned model").

## What was built

| File | What |
|---|---|
| `app/Sources/OneRoofCore/Graph/GraphDiff.swift` (new) | `GraphDiff` (blocks, wires, frames, settings by stable id; `DiffField`, `ConditionDiff`, `DiffMark`, `summary`, `whatChanged(title:)`), `DiffOverlay` (current graph + removed blocks and wires laid out together), `HistoryEntry`, `RecipeHistory` (`git log --follow`, `git show sha:path` through `Foundations.run`) |
| `app/Sources/OneRoofCore/Graph/Parts.swift` (new) | `PartRef`, `PartVersion`, `Part` (file format), `PartUse`, `PartStatus`, `Graph.partUses`, `Parts` (body of a frame, prefixed rename, insert, update, detach, status), `PartsLibrary` (`parts/` folder, save frame / body, users) |
| `app/Sources/OneRoofCore/Graph/BlockSearch.swift` (new) | `ProjectIndex` (recipes + F2's `CheckContext`, C11 problems per recipe), `BlockHit`, `BlockQuery.parse`, `BlockPredicates` (uses, hosted, unpinned, takes, gives, text), `ProjectBlockSearch` |
| `app/Sources/OneRoofCore/Graph/RecipeCodec.swift` | one line: a group's `part` / `part_prefix` keys are known (not "unmodelled") |
| `app/Sources/OneRoofWorkbench/WorkbenchVersions.swift` (new) | `WorkbenchVersions` (observable state) and the `WorkbenchModel` actions: compare, history, parts, ⇧⌘K |
| `app/Sources/OneRoofWorkbench/WorkbenchVersionsViews.swift` (new) | `VersionsLayer` (overlay marks, `CompareHeader`, `HistoryPanel`, `ProjectSearchPanel`, `VersionsShortcuts`), `VersionsToolbarItems`, `PartsPaletteSection`, diff colours from existing tokens |
| `WorkbenchModel.swift` / `WorkbenchView.swift` | additive only: one stored `versions` property; three one-line hooks (overlay on the canvas area, toolbar items, palette Parts section) |
| `app/Sources/OneRoof/UI/Workbench/WorkbenchPreviewWindow.swift` | the dev preview tells F9 its project and recipe file (history, parts, search) |
| Tests | `GraphDiffTests` (9), `PartsPinTests` (6), `BlockSearchTests` (5) in OneRoofCoreTests; `WorkbenchVersionsTests` (5) in OneRoofWorkbenchTests |

## Proof

- **New tests: 25, all pass.** `GraphDiffTests` reads the docket's format-2 version from git history (`f240fec`) and
  diffs it against format 3: no block added or removed, the 8 stages changed (each gains `result`), wires exactly as
  F0a's notes list (`checker>router` removed; `matcher>review`, `interpreter>review`, `router>review`,
  `review.on_approve/on_correct/on_escalate` added; 7 wires changed `step: done` → `result = ok` / `result ∈ ok ·
  escalate`, none rewired), settings `+ format: 3`. Plus synthetic cases (added/removed/changed blocks and role model,
  rewire with a kept id, chip diffs, an id-only change, gate answers, frames, budget, settings), the overlay layout,
  and History across a `git mv` in a throwaway repository. The text is written to
  `app/build/test-artifacts/f9/docket-format2-to-3.txt`.
- `PartsPinTests`: the docket's matcher + guard saved as `guard-check@v1`; used by the docket and a second recipe;
  bump to v2 leaves both files byte-identical and both `behind(latest: 2)` with v1 content; updating the second recipe
  keeps its wires in and out and leaves the docket on v1; detaching the docket makes an independent copy that v3 does
  not reach; an edited linked copy reads `edited`; a second copy in one recipe is prefixed and round-trips byte for
  byte; all three Acme recipes (no parts) round-trip byte for byte; a removed port drops exactly its outside wire.
- `BlockSearchTests` on Acme: "where is guard used" (and three other phrasings) returns exactly
  `docket-change-to-action/guard`; hosted returns interpreter, fast reader, strong reader; unpinned returns nothing on
  Acme and the right block on a copy whose registry versions the Haiku model.
- **Full suite:** `swift test` (with the app target, Vendor symlinked): **1,711 tests, 0 failures, 3 skipped** (the
  existing env-gated `LoopSplitTests`, `LoopsV7RealDataSmoke`, `ResourceNumbersTests`).
- **Full package build** with the app target (`swift build --manifest-cache none`): Build complete (182 s).
- **Snapshots** (gitignored, `app/build/test-artifacts/workbench/`): `f9-compare-{light,dark}.png` (overlay, header,
  History list, Parts section with a version chip and a linked use), `f9-search-{light,dark}.png` (⇧⌘K "every block on
  a hosted model").

## Choices made (no QA pause; each is a default the reviewer can flip)

1. **Diff identity is the stable id** (F0 / F0a). A removed and an added wire with the same ends and source are one
   wire whose id changed (format-2 derived ids vs format-3 named ids); anything else that moves its ends under a new id
   is removed + added. "Rewired" = same id, different end block or port.
2. **Ports diff port by port** (`+ outputs: result: result (ok)`, `outputs.x: old → new`) on derived ports, so a port
   whose type moved from guessed to declared with the same type is not a change.
3. **Role changes show on the block that plays the role** (`model`, `agent`, `by`, other keys); roles nobody plays go
   under Settings. A stage's sub-line (agent · model) is not diffed separately.
4. **Format 2's unmodelled `when` keys** (`step: done`) are chips in the condition diff, so the migration reads
   `- step: done / + result = ok`.
5. **Overlay = union graph**: the canvas's blocks keep their places; removed blocks are placed by Tidy (`.unplaced`)
   and drawn as dashed red ghosts with the name struck through; changed blocks get an amber ring and a CHANGED pill,
   added a green ring and NEW. Colours reuse `diffAddText/diffDelText/diffAddFill/diffDelFill` and the MOCK amber
   (no new hex). The overlay re-diffs after each edit (cached by graph + layout).
6. **Compare menu** in the toolbar: "Compare with saved" (the file as opened or last applied), "History… ⌥⌘H", "Close
   compare" (esc). History lists up to 50 commits newest first (short sha, date, author, subject); a click compares.
   Outside a git repository (a bundled copy) it says so.
7. **"What changed" is plain text** (`GraphDiff.whatChanged(title:)`), `+ - ~` lines grouped by blocks, wires, frames,
   settings; the header's "Copy What changed" puts it on the pasteboard for Ship until F11's Ship view embeds it.
8. **Part use is written inside the recipe, not as a reference.** The part's stages, roles and transitions are copied
   in, and a `groups` entry holds them with `"part": "<id>@vN"` (and `"part_prefix"` when ids were prefixed). The
   runner, the validator and `CaseRun` read the recipe unchanged; no new top-level key. The link is the pin.
9. **Part file** `parts/<id>.yaml`: JSON with sorted keys (D69), all versions in one file (`versions` list, `latest`),
   each version a recipe fragment (`roles`, `stages`, `transitions`, `gates`, `kind`, `format`, optional `note`). Saving
   a body equal to the latest version is not a new version.
10. **What travels in a part:** stages and gates in the frame and the wires between them. Wires to blocks outside the
    frame (including the recipe's finish line and end) stay in the recipe as outside wires.
11. **Ids:** a use keeps the part's ids unless a stage, gate or a *different* role of that name exists; then every id
    and role is prefixed `<instance>_` (instance = part id with `_`, `_2`, `_3` …).
12. **Update** replaces the copy, keeps outside wires whose block and port name still exist (else a port of a fitting
    type), and reports the ones that no longer fit (a warning under the canvas). **Detach** removes the link keys; the
    copy stays as the recipe's own group. **Editing** a linked copy is allowed and shows "edited here" (update would
    replace it; detach keeps it) rather than being locked.
13. **"Save as part"** works on a selected pattern group, the group round the selected blocks, or the selected blocks
    (a new group is made). It writes the part file at once and links the frame as one undo step; **undo does not delete
    the part file** (a written version is history, like a commit).
14. **Palette Parts section**: each part with version chips (latest bold; a click uses that version, linked), then
    "In this recipe" with status (current, `vN out`, edited here, missing), Update to vN and Detach, then the save row.
15. **Project search is ⇧⌘K**, a separate panel; ⌘K stays "add a block" (F1). A hit in this recipe selects and shows
    the block; a hit elsewhere calls `versions.openHit` (the app's job at F3) or names the recipe under the canvas.
16. **Query language:** phrases first ("where is X used", "who uses X", "every block on a hosted model", "every unpinned
    model"), then `kind:` `model:` `agent:` `takes:` `gives:` `part:` `recipe:` `uses:` tokens, the rest fuzzy text
    with the ⌘K score; tokens combine (AND). "Uses X" matches the block id, role, agent or model exactly or as a word
    of a hyphenated name (`numbers-guard`), or a part id.
17. **Hosted and unpinned use F2's rules (rebased onto 714a6d7):** a block's model comes from `GraphFacts.model(of:)`
    (role's `model`, else the agent file's); hosted = `CheckModelRegistry.entry(m)?.isHosted` (C2); unpinned = exactly
    the blocks `C11EveryModelIsPinned` reports, with C11's own sentence as the "why". `ProjectIndex` loads
    `CheckContext.load(project:)` once. Lane C's own `SearchModelRegistry` is deleted (one source of rules). Acme has
    no versions in `models.yaml`, so "every unpinned model" finds nothing there, as C11.
18. **Names chosen to avoid clashes:** F1 already has `BlockSearch` (⌘K add a block), so the project search types are
    `ProjectBlockSearch`, `ProjectIndex`, `BlockHit`, `BlockQuery`.

## Open issues

- **To file (coordinator):** a "Bump all users" action; `RecipesV2.save` dropping part links (both below).
- The build plan's done-when says "a guard part used by 2 recipes updates both on bump"; this lane follows the brief
  and D62 (pinned users stay on their version until they update). A "Bump all users" action (update every user of a
  part in one go, each recipe its own file write) is not built.
- `RecipesV2.save` (the builder recipes' writer, not `RecipeCodec`) rewrites `groups` with only `stages` and `role`, so
  it would drop a link; system recipes go through `RecipeCodec` and keep it.
- No recipe in `references/acme-2015` uses a part yet (none was asked for); a `parts/` folder appears in a project only
  when someone saves one.
- Ship's "What changed" is text and a copy button; the Ship view (F11) should render `GraphDiff` itself.
- History reads committed versions only; comparing with an uncommitted file on disk other than the open one is not
  offered. History does not show tags or the recipe's `version` field per entry.
- ⇧⌘K results in another recipe need the app to open that recipe (`versions.openHit`); the preview window does not set
  it, so it names the recipe instead.
- The overlay draws in the canvas coordinate space but has no minimap or LOD treatment below 30 %; labels hide below
  30 %.
