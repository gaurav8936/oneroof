# One Roof Trials T2b, T2c, T2d: the rig workbench, the contract inspector, X11, X problems on the rig, invariants

**Status:** built in worktree `lab-oneroof-trials-t2b-rig-workbench` (branch `wt/lab-oneroof-trials/t2b-rig-workbench`, not landed) ·
**Date:** 2026-12-05 · **Workstream:** LAB-ONEROOF-TRIALS (T2b LAB-2706 · T2c LAB-2707 · T2d LAB-2708)

> **One line:** The Rig tab in the Trials place is now built. It draws the system map with each place collapsed, plus
> lanes for sources, the clock, the cast and the stand-ins. It has the four new block kinds, PASS / FAIL tags from the
> newest stored run, a contract inspector on each wire between places, every X problem drawn on the blocks and wires it
> names, and an invariants panel. New check X11 flags a draft or unpinned recipe in the rig, and the Ship gate refuses
> it. Acme passes 14/14 with 0 changed, and `oneroof-check` gives 0 warnings.

## What was built

| Piece | Where |
|---|---|
| **X11** `X11RecipesInTheRigArePinned`: reads `places.recipes` from the rig. A recipe file with `status: draft` is an error (a warning when the rig says `design_only: true`). It also flags a rig entry with no version, a rig pin that differs from the file's version, and a rig entry whose file is gone. With no rig file, it checks the pulled rig, which can only flag drafts | `OneRoofCore/Trials/CrossPlaceX11.swift` (new); one line in `CrossPlaceChecks.standard` |
| **Ship refuses it:** `PackageComposer.rigRefusals` (from `X11…shipRefusals(project:)`) is added to `packageGate.reasons` as `X11: …`. A draft, an unpinned entry, a recipe with no version or one that is gone all count, warnings included. Drift does not count (choice 16) | `BuildPlaces/PackageComposer.swift` (additive: one stored property, three lines) |
| **The board** `RigBoard`: lanes, blocks, wires, tags, problems mapped to blocks and wires, a contract per place wire, invariant rows, the default layout and lane rectangles | `OneRoofCore/Trials/RigBoard.swift` (new) |
| `RigKind` (place, probe, fault, scenario, plus source, clock, cast, stand-in, slot), `RigLane`, `RigTag` | `RigBoard.swift` |
| Kind colours as theme tokens, `ThemeTokens.rig(_:)`, PASS / FAIL, lanes, wire states. Light themes use the design's values; dark themes follow the `ShapeTokens` rule | `OneRoofCore/Trials/RigTokens.swift` (new) |
| `trials/rig.layout.json` (D67): `RigLayoutFile` read and write, in `GraphLayout`'s format, so the existing `layout` schema (X9) covers it | `RigBoard.swift` |
| `RigWorkbenchModel`: board, layout, selection, dragging a block (what is pinned to it moves too), saving positions, Tidy, Pull in from the project, invariant on/off (writes `rig.yaml` through `RigCodec`), the YAML view | `OneRoofWorkbench/Trials/RigWorkbenchModel.swift` (new) |
| The page: palette, header (Pull in, Tidy, Graph \| YAML), the "Stitch the system once" card, the canvas, the footnote, the inspector (contract, block, rig overview, invariants, cross-place checks) and the run bar (problem line, Run all) | `OneRoofWorkbench/Trials/RigWorkbenchPage.swift` (new) |
| Trials shell: the Rig tab is enabled (`comes` is nil). `TrialsPlaceModel.rig` is built the first time the tab opens (`tab` didSet → `openRig()`) and follows each newly selected run | `TrialsPlaceModel.swift` (+12 lines), `TrialsPlaceView.swift` (+1 line) |
| Tests: `RigWorkbenchTests` (11), `CrossPlaceX11Tests` (8). `CrossPlaceCheckTests` now expects X11 (ids, "X1–X11", 11 checks). `TrialsPlaceViewTests` covers the enabled Rig tab, and its "comes in T2" snapshot is now of Scenarios | `app/Tests/…` |

## Proof

- **`RigWorkbenchTests`** (11, 0 failures): lanes (every lane's rectangle holds its blocks; blocks in lanes never
  overlap; the wires; the count line `Acme 2015 · 3 recipes · 1 cast · 1 stand-in · 6 probes · 1 fault`). Kinds (the
  four new kinds with § 3.1's colours; a label reaches 4.5:1 in every theme; probes aggregated per kind and target; the
  matcher-timeout fault pinned to the matcher slot). Tags (none without a run; PASS everywhere on a clean run; after the
  intake threshold drops to 0.80, the contract is FAIL because r03 breaks at the recogniser). The layout sidecar (a
  drag moves the fault with its slot; save, re-read, byte-identical re-encode, X9 clean; Tidy; a read-only project keeps
  positions for the session only). The contract inspector. A draft recipe drawn on the rig. Every X problem drawn
  (X1 marks the contract, the recipe and the wire between them; X5 marks the matcher slot). The invariants panel. Pull
  in. Snapshots.
- **X11:** `test_X11_acme_everyRecipeInTheRigIsPinned_passes` passes; `test_X11_draftRecipePlacedInTheRig_fails_andShipRefusesIt`
  fails (error, `roof trials check` exits 1, Ship's package gate gives `X11: document-to-record v1 is a draft…`). There
  are also tests for design only (a warning, Ship still refuses), drift, an entry with no pin, a missing file and no rig.
- **The contract inspector on Acme** (`place:contract>place:recipe:docket-change-to-action`, run #1): the scenarios
  crossing it are exactly the stored scenarios whose intake routed to the recipe: r01, r02, wait-r01 and
  r01-matcher-times-out. It shows `request · reg_change_assess`, `confidential → confidential ✓`, `recipe v1 ✓`,
  `2 of 2 model slots pinned ✓`, one probe (expect route), and "Contract holds". Each scenario crosses at most one
  wire, and r11 (refused) crosses none. With no stored run, it lists the scenarios expected to cross (the same set).
- **Snapshots** (light and dark, 1440×1000 @2x, `app/build/test-artifacts/trials/`): `trials-rig-light.png`,
  `trials-rig-dark.png`, `trials-rig-contract-light.png`, `trials-rig-draft-light.png`, `trials-rig-draft-dark.png`.
  Compared by eye with `screens-harness/02_rig.png`. The palette sections, header, buttons, card, lanes, block shapes,
  tags, MOCK badges, red ring and red wire on the draft, contract inspector, red X11 box, cross-place line and dark
  run bar all match the board's layout. Differences are listed under open issues.
- **Full package, CLI runs:** see § Results.

## Choices made (recorded, not asked)

1. **Its own canvas, not new `BlockKind` cases.** Adding place, probe, fault and scenario to the core `BlockKind` would
   touch every exhaustive switch in the workbench (shapes, checks, codecs). That is not additive, and lanes B and C
   work near those files. The rig draws on a small SwiftUI canvas in new files, fed by `RigBoard`, which is built from
   F7's `SystemMap` (places = the map's collapsed blocks: the intake steps make up the contract place, `recipe:<id>`
   makes up each recipe place). Design § 18's "WorkbenchModel on the system map" is kept in spirit: the structure is
   the map's, and the rig adds only what surrounds it. Zoom and pan are fit-to-view; dragging moves blocks.
2. **Lanes:** SOURCES, CLOCK (under the sources), THE SYSTEM (contract, recipes, model slots, package), CAST, STAND-INS.
   Probes and faults belong to no lane: they sit next to whatever they are pinned to, with a dashed connector.
3. **Cast is one block per gate,** not per person. Acme's twelve reviewers all play `review`, so the block reads
   "review · cast, 12 people · first match". People with no `plays` go under "any gate".
4. **Probes are aggregated per kind and target** so the canvas stays readable: `routed_to` on the contract wire into
   its recipe (from every routing scenario's expectation), `asks` on the cast block of its gate, `writes` on the
   stand-in, and `never` on the recipe place (it is labelled "invariant" when it restates `restricted_to_hosted`). Path
   and budget probes are not drawn. Acme has 6 probes. Fault stories are left out of the probe aggregation and drawn
   as fault blocks instead.
5. **Tags:** a place gets FAIL when its map heat has a failure there, and PASS when a scenario crossed it. The contract
   place counts the intake steps, refused and person. A probe, fault or stand-in takes its scenarios' results. The
   package and the slots get no tag (no path runs through them). A DRAFT badge (X11) and a MOCK badge (a mocked slot)
   are separate from the tag.
6. **The scenario kind** is defined (shape, colour token, palette entry) and drawn as scenario chips in the contract and
   block inspectors. The rig canvas itself draws no scenario cards: § 3.1 says they belong to trial-set and impact views.
7. **Glyphs:** the app rule (CLAUDE.md § 9) allows only → ↗ ▸ ▾ ✓ ✕ ● …, so views draw each kind's SF Symbol.
   `RigKind.glyph` keeps ▣ ◎ ϟ ❏ for text.
8. **The sidecar** uses `GraphLayout`'s format with only positions and zoom, keys sorted. It is written when a drag ends
   and on Tidy. A read-only project (Acme) keeps positions for the session and says so. It is never written into
   `references/acme-2015`, so the exporter's byte-for-byte reproduction holds.
9. **Wires between places are contracts:** contract → recipe, and recipe → recipe when one exists. Helper wires (slot
   plays, clock fast-forward) are dashed. Recipe → cast ("asks review") and recipe → stand-in ("writes") are flows,
   with a simpler inspector.
10. **Contract fields:** *sends* is the intents routed to the recipe (an intent's own `recipe`, else its use case's).
    *Accepts* is the recipe's entry block inputs plus its use case. *Data class* is the strictest class among the
    routed use cases (`controls`), against the recipe's `data_class` or its use case's class; it holds when the
    receiver is at least as strict. *Pins* covers the rig's pin against the file, a draft, the package (the newest
    `package/packages` snapshot holds the recipe, or "no package composed yet") and the recipe's model slots. *Scenarios
    crossing* is a stored scenario whose collapsed-map path (`TrialsOverview.blocks`) contains `recipe:<id>`; with no
    run, it is the expected ones.
11. **Problems on the rig:** a problem's `.file` refs name the place that owns the file (a recipe, `intake/*`, an agent's
    slot, the package, a recording's slot, the cast, a scenario's probes, rig keys). A recipe-local `.block` names its
    recipe's place. A wire is marked when both of its ends are named, and X11 also marks the contract wire into the
    draft recipe. An error draws a red ring and a red wire; a warning draws amber. A test checks that every problem
    lands somewhere.
12. **X11 meaning of "draft":** a recipe file that says `status: draft` (the value `LibraryCard.Status` already reads).
    I did not reuse the library card's heuristic (a system recipe without `rehearse: emulator` counts as a draft):
    that would flag projects that never chose. Pinned means the rig names a version and it equals the file's.
13. **`design_only: true`** in the rig (kept by `RigCodec` as an unknown key, so the schema and codec are unchanged)
    turns X11's draft error into a warning, following the handoff's "mark the rig design only". The Ship gate refuses
    anyway.
14. **The invariants panel** reads on/off from the rig and the newest run's `rules` findings per invariant ("held in N of
    N"). The switches write `rig.yaml` through `RigCodec`. I4 reads "runs once the stand-ins record writes (Trials T0i)"
    until lane B's I4 reports.
15. **The board is built lazily,** only when the Rig tab first opens, so T1's Overview open time (≤ 300 ms budget) is
    unchanged.
16. **Drift does not hold Ship.** At first the Ship gate refused every X11 finding. The full run showed that this broke
    F6's "save v2 of a recipe, then promote" flow (`F6BuildViewTests`), because the rig still pinned v1. A rig pin that
    lags a newer saved version is the rig being stale, not the package being unsafe. X11 still reports it as an error
    (in `roof trials check` and on the rig), and Pull in fixes it. The Ship gate refuses only drafts, unpinned or
    missing recipes. A test covers this.

## After rebasing onto lane B (T0i/T0j, e4ccecff) and the Cast page (0de385b3)

- **X1–X12.** `CrossPlaceChecks.standard` runs X11 and then X12. The tests expect 12 checks and "X1–X12".
- **Stand-ins.** Acme's rig now lists `compliance-tracker` (named by docket-change-to-action and r01) and `records`
  (named by document-to-record), so the rig draws both. The wires are docket-change-to-action → compliance-tracker and
  document-to-record → records. Each stand-in block shows the writes it recorded in the newest run (from
  `StoredEvidence.writes`, one `StandIns.line` per write, prefixed by the scenario code), on its sub-line
  ("records writes · 3 writes in run #1") and in the inspector under RECORDED WRITES.
- **X12 drawn.** A write ref `recipes/<f>#writes.<id>.system` resolves to that write's system, which marks the stand-in,
  the recipe and the recipe → stand-in wire. A rig `stand_ins` ref marks only the stand-in whose system the message
  names before its "(stand-ins: …)" list; the stand-ins that exist are not marked. A stand-in a recipe writes to but the
  rig lacks is still drawn (from the recipe's write), so X12 has a block to mark. Tested.
- **Trials shell.** Lane C's Cast change is kept: Cast and Rig both have `comes == nil`, and the `tab` didSet builds
  both pages. With the Rig built, Build now opens the Rig first (`TrialsTab.first`, lane C's rule).
- **I4** now reports from lane B's runs: "held in 14 of 14".
- **Small test updates for the rebase:** docket-change-to-action has 12 blocks (its write block); the expected count
  line is "… · 2 stand-ins · …"; the writes probe sits on `standin:compliance-tracker`.

## Results

| Check | Result |
|---|---|
| After the rebase: `RigWorkbenchTests` · `CrossPlaceX11Tests` · `CrossPlaceCheckTests` · `StandInTests` · `TrialsPlaceViewTests` · `CastPageTests` · `F6BuildViewTests` | 13 · 8 · 30 · 16 · 3 · 12 · 9, 0 failures; the whole filtered set (`RigWorkbench\|CrossPlaceX11\|CrossPlaceCheck\|StandIn\|TrialsPlace\|CastPage\|F6BuildView\|Trials\|Scenario`) is 165 tests, 0 failures |
| Full package (`app/Vendor` linked, `--manifest-cache none`, under the shared build lock) | `swift build` clean. First full `swift test`: 2,092 tests, 3 skipped, 1 failing test (`F6BuildViewTests`, fixed by choice 16). Final run: **2,092 tests, 0 failures, 3 skipped** (the three print-only smoke tests) |
| `oneroof-trials run --project references/acme-2015 --mode mock` (after the rebase) | `14/14 · 0 failed · 0 changed · 0 skipped · 0.44 s`, exit 0 |
| `oneroof-check references/acme-2015` | `clean, 0 warning(s)`; `cross-place (X1–X12): no problems` |
| `bash tests/run.sh` | 86 passed, 0 failed |
| `oneroof-trials check` / `rig --check` on Acme | `X1–X12: clean, 0 warning(s) · 48.2 ms` (budget 50 ms; 42.0 ms for X1–X11 before the rebase) / `trials/rig.yaml matches the project` |

## Open issues

1. **X12 and lane B (resolved in the rebase):** X1–X12 with 12 checks; X12 problems are drawn as described above.
2. **The Cast tab (lane C, resolved in the rebase):** lane C's `TrialsTab` change is kept.
3. **Dragging new blocks in from the palette** (adding a stand-in, a probe or a fault by dropping it) is not built. The
   palette is the rig's vocabulary with the handoff's sections. Dropping should write `rig.yaml` (stand-ins, sources)
   or a scenario's `then:` (probes), which belongs with the scenario workbench (T2e/T2f).
4. **The canvas fits the whole rig into the view.** On Acme that is about 70 % scale at 1440 wide, so block text is
   smaller than in the handoff. A zoom control and scrolling are a follow-up.
5. **Wire hit-testing is by the wire's chip.** Wires with no label (none today) cannot be selected.
6. **The handoff's "Scenarios through it 14 of 45"** counts against 45 stories; Acme has 14.
7. **`tests/run.sh`:** run after the rebase: 86 passed, 0 failed.
8. **README:** rows for T2b, T2c and T2d are added to `README.md` in this folder.
