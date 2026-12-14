# One Roof Build Canvases: UX Consistency Audit & Performance Baseline (2.2.4-dev.1)

**Status:** SHIPPED (One Roof 2.2.4) · **Date:** 2026-12-12 · **Workstream:** LAB-ONEROOF-v2.2.4

> **One line:** Measured every Build/QA canvas screen on `2.2.4-dev.1+da200d53`: opening screens freezes the main thread for 0.4–4.4 seconds (synchronous disk/emulator loading inside `View.body`), and UX diverges across two separate canvas engines (`WorkbenchCanvas` vs `BoardCanvas`) and three separate shells.

---

## 1. Measured Performance Baseline (`2.2.4-dev.1+da200d53`)

Measured on an isolated test copy (`1440×900`, Acme 2015 fixture, `hitch start/stop` via `SelfTestHarness`, 2026-12-12 11:48 PST).

### Screen Open / Switch Latencies

| Screen | Longest Main-Thread Stall (`longest_ms`) | Hitch Rate (`hitch_ms_per_s`) | Stalls `>50 ms` | Root Cause in Code |
|---|---:|---:|---:|---|
| **Evals › Build** (`GoldenSetBuilder`) | **4,438.3 ms** | 527.4 | 3 | `BuildPlacesCenter.goldenModel()` boots emulator + runs `engine.call` synchronously on `@MainActor` inside `View.body` (`V2BuildPlaces.swift:83`) |
| **Train › Build** (`TrainingPipeline`) | **1,293.2 ms** | 249.4 | 3 | `BuildPlacesCenter.pipelineModel()` runs synchronous `engine.call("GET", "/cases")` + `"/record/work"` + `TrainingPipeline.load` on `@MainActor` (`V2BuildPlaces.swift:105`) |
| **Emulator › Build** (`SystemMap`) | **1,189.7 ms** | 240.6 | 3 | `BuildPlacesCenter.mapModel()` loads all recipes + full 34-block layout + emulator calls synchronously on `@MainActor` |
| **Intake › Build** (`ContractBoard`) | **697.6 ms** | 175.5 | 3 | `PlaceBuildCenter.intakeModel()` loads project + replays all 12 contract samples synchronously on `@MainActor` (`V2IntakeAgentsBuild.swift:42`) |
| **Ship › Build** (`PackageComposer`) | **641.7 ms** | 211.2 | 3 | `BuildPlacesCenter.composerModel()` loads project + emulator calls synchronously on `@MainActor` |
| **Agents › Build** (`AgentBuilder`) | **566.4 ms** | 178.8 | 6 | `PlaceBuildCenter.agentsModel()` runs `SystemProject.load` + `AgentBuilder` synchronously on `@MainActor` (`V2IntakeAgentsBuild.swift:54`) |
| **Factory › Build** (`Designer`) | **412.3 ms** | 174.9 | 2 | `FactoryBuildCenter.attach()` runs `SystemProject.load` + `CostProjection.load` + `WorkbenchModel.designer` on `@MainActor` (`V2FactoryBuild.swift:71`) |
| **QA › Overview** (`TrialsOverview`) | **341.4 ms** | 115.0 | 2 | Loads system map + run store synchronously on `@MainActor` |
| **QA › Rig** (`RigWorkbench`) | **232.1 ms** | 69.6 | 1 | Loads rig layout + cross-place checks X1–X12 on `@MainActor` |

### Per-Action Interaction Latencies (Zoom / Fit / Pinch / Pan)

| Screen | Action | `frame_p50_ms` | `frame_p99_ms` | `longest_ms` | `hitch_ms_per_s` | Notes |
|---|---|---:|---:|---:|---:|---|
| Intake › Build | Zoom in (`+`) | 10.0 | 20.2 | 20.2 | 13.6 | |
| Intake › Build | **Fit** | 10.0 | **67.9** | **110.8** | **112.8** | 2 stalls `>50 ms`; `ContractBoardLayout` recomputed inside `body` |
| Intake › Build | 100% | 10.0 | 10.1 | 5.4 | 0.0 | |
| Intake › Build | Pinch | 10.0 | 22.1 | 46.1 | 33.3 | |
| Factory › Designer | Zoom in (`⌘=`) | 10.0 | 18.2 | 32.6 | 37.5 | |
| Factory › Designer | Zoom out (`⌘−`) | 10.0 | 17.4 | 21.0 | 20.9 | |
| Factory › Designer | Pinch | 10.0 | 25.0 | 25.6 | 21.8 | |
| Factory › Designer | **Pan** | 10.0 | 14.3 | **45.2** | 21.0 | `GridLayer` redraws every dot ellipse + `blocksInReadingOrder` runs per frame |
| Agents › Build | Zoom in (`+`) | 10.0 | 16.1 | 8.8 | 0.0 | |
| Agents › Build | Fit | 10.0 | 14.0 | 23.0 | 9.2 | |
| Agents › Build | Pinch | 10.0 | 13.7 | 6.7 | 0.0 | |
| Evals › Build | Zoom in (`+`) | 10.0 | 12.7 | 12.5 | 1.8 | |
| Evals › Build | Fit | 10.0 | 13.4 | 9.8 | 0.0 | |
| Evals › Build | Pinch | 10.0 | 16.6 | 13.3 | 1.9 | |
| Train › Build | Zoom in (`+`) | 10.0 | 10.5 | 7.2 | 0.0 | |
| Train › Build | Fit | 10.0 | 10.0 | 0.1 | 0.0 | |
| Train › Build | Pan | 10.0 | 15.5 | 14.8 | 2.7 | |
| Emulator › Map (34 blocks) | Zoom in (`+`) | 10.0 | 14.8 | 4.5 | 0.0 | |
| Emulator › Map (34 blocks) | **Pinch** | 10.0 | **53.5** | **48.5** | **76.6** | High frame time at 34 blocks + dot grid + reading-order sort |
| Emulator › Map (34 blocks) | Pan | 10.0 | 23.6 | 24.4 | 25.9 | |

---

## 2. Screen-by-Screen UX Consistency Matrix (`2.2.4-dev.1`)

| Screen | Engine / Shell | Toolbar Zoom | Scroll-to-Zoom | Custom `%` Entry | `Fit` / `100%` Centered | Outer & Group Bounding Boxes | Marquee Select + Multi-Move | Capabilities Overlay | Collapsible Inspector (Default Collapsed) |
|---|---|---|---|---|---|---|---|---|---|
| **Factory › Designer** | `WorkbenchCanvas` / `WorkbenchView` | Yes (`View ▾` when compact) | ⌘-scroll only | No | `Fit` yes · `100%` **top-left bug** | Yes (Budget + Pattern) | Yes | Yes | No (open by default) |
| **Intake › Build** | `BoardCanvas` / `BuildShell` | Yes (toolbar) | ⌘-scroll only | No | **Top-left bug** | Missing (lanes not draggable) | **No** | **No** | No (Intent card open by default) |
| **Agents › Build** | `BoardCanvas` / `BuildShell` | **Floating inside** | ⌘-scroll only | No | **Top-left bug** | Missing | **No** | **No** | No (open by default) |
| **Evals › Build** | `WorkbenchCanvas` / `BuildPlaceShell` | Yes (toolbar) | ⌘-scroll only | No | `Fit` yes · `100%` **top-left bug** | Missing outer frame | Yes | **No** | No (open by default) |
| **Train › Build** | `WorkbenchCanvas` / `BuildPlaceShell` | Yes (toolbar) | ⌘-scroll only | No | `Fit` yes · `100%` **top-left bug** | Yes (Budget + Data/Compute) | Yes | **No** | No (**overlaps canvas when narrow**) |
| **Ship › Build** | `WorkbenchCanvas` / `BuildPlaceShell` | Yes (toolbar) | ⌘-scroll only | No | `Fit` yes · `100%` **top-left bug** | Partial (`PINNED PARTS`) | Yes | **No** | No (open by default) |
| **Emulator › Map** | `WorkbenchCanvas` / `SystemMapView` | Floating inside | ⌘-scroll only | No | `Fit` yes · `100%` **top-left bug** | Yes (Recipe patterns) | Read-only | **No** | No (open by default) |
| **QA › Overview / Rig** | `WorkbenchCanvas` / `RigCanvas` | Floating inside | ⌘-scroll only | No | Mixed | Partial | No (Rig single-block only) | **No** | No |


---

## 3. Progressive Measurements — `2.2.4-dev.2+02d7db12` (`LAB-3129`)

Measured 2026-12-12 12:28 PST on an isolated test copy of `2.2.4-dev.2+02d7db12` (`1440×900`, Acme 2015 fixture, identical `hitch` script).

### Screen Open / Switch Latencies (`dev.1` → `dev.2`)

| Screen | `dev.1` `longest_ms` | `dev.2` `longest_ms` | Delta | `dev.1` → `dev.2` `hitch_ms_per_s` |
|---|---:|---:|---:|---:|
| **Evals › Build** (`GoldenSetBuilder`) | 4,438.3 ms | **81.9 ms** | **−98.2% (54.2× faster)** | 527.4 → **32.7** |
| **Emulator › Build** (`SystemMap`) | 1,189.7 ms | **74.7 ms** | **−93.7% (15.9× faster)** | 240.6 → **21.5** |
| **Ship › Build** (`PackageComposer`) | 641.7 ms | **75.2 ms** | **−88.3% (8.5× faster)** | 211.2 → **17.4** |
| **QA › Rig** (`RigWorkbench`) | 232.1 ms | **28.8 ms** | **−87.6% (8.1× faster)** | 69.6 → **4.6** |
| **Train › Build** (`TrainingPipeline`) | 1,293.2 ms | **253.2 ms** | **−80.4% (5.1× faster)** | 249.4 → **47.9** |
| **Agents › Build** (`AgentBuilder`) | 566.4 ms | **252.1 ms** | **−55.5% (2.2× faster)** | 178.8 → **51.1** |
| **Intake › Build** (`ContractBoard`) | 697.6 ms | **335.9 ms** | **−51.8% (2.1× faster)** | 175.5 → **68.7** |
| **Factory › Build** (`Designer`) | 412.3 ms | **234.6 ms** | **−43.1% (1.8× faster)** | 174.9 → **82.2** |
| **QA › Overview** (`TrialsOverview`) | 341.4 ms | 358.8 ms | +5.1% (untouched) | 115.0 → 91.1 |

### Key Action Latencies (`dev.1` → `dev.2`)

| Screen · Action | `dev.1` `p99` / `longest` | `dev.2` `p99` / `longest` | Delta (`longest`) |
|---|---:|---:|---:|
| Intake › Fit | 67.9 / 110.8 ms | **29.1 / 75.7 ms** | **−31.7%** (`p99` −57.1%) |
| Intake › Pinch | 22.1 / 46.1 ms | **30.8 / 39.6 ms** | **−14.1%** |
| Factory › Pan | 14.3 / 45.2 ms | **15.9 / 21.6 ms** | **−52.2%** (`hitch/s` 21.0 → 5.0) |
| Factory › Zoom out | 17.4 / 21.0 ms | **19.7 / 14.0 ms** | **−33.3%** (`hitch/s` 20.9 → 2.3) |
| Emulator › Map Pinch (34 blocks) | 53.5 / 48.5 ms | **38.8 / 36.7 ms** | **−24.3%** (`stalls>50` = 0) |


---

## 4. Progressive Measurements — `2.2.4-dev.3+ec3f261f` (`LAB-3130`)

Measured 2026-12-12 13:01 PST on an isolated test copy of `2.2.4-dev.3+ec3f261f` (`1440×900`, Acme 2015 fixture, identical `hitch` script).

Added unified Build toolbars (moved Emulator › System Map zoom into header), Blueprint Capabilities overlay + 85-tile legend on every Build screen, and outer + section bounding boxes on Evals, Ship, Intake, and Agents (60/60 gesture checks PASS).

| Screen / Action | `dev.1` `longest_ms` | `dev.2` `longest_ms` | `dev.3` `longest_ms` | `dev.3` `p99` | `dev.3` `stalls>50` |
|---|---:|---:|---:|---:|---:|
| **Evals › Build** open | 4,438.3 ms | 81.9 ms | **98.7 ms** | 60.1 ms | 6 |
| **Emulator › Map** open | 1,189.7 ms | 74.7 ms | **75.8 ms** | 14.5 ms | 2 |
| **Train › Build** open | 1,293.2 ms | 253.2 ms | **229.2 ms** | 11.0 ms | 2 |
| **Ship › Build** open | 641.7 ms | 75.2 ms | **323.5 ms** | 13.8 ms | 2 |
| **Agents › Build** open | 566.4 ms | 252.1 ms | **265.4 ms** | 43.6 ms | 4 |
| **Intake › Build** open | 697.6 ms | 335.9 ms | **327.1 ms** | 41.7 ms | 2 |
| **Factory › Designer** open | 412.3 ms | 234.6 ms | **246.8 ms** | 17.4 ms | 2 |
| **QA › Rig** open | 232.1 ms | 28.8 ms | **1.6 ms** | 10.1 ms | 0 |
| Evals › Zoom / Fit / Pinch | 12.5 / 9.8 / 13.3 ms | 21.7 / 15.7 / 25.1 ms | **12.4 / 14.8 / 11.5 ms** | 14.8 / 13.4 / 17.2 ms | 0 / 0 / 0 |
| Agents › Fit | 23.0 ms | 25.3 ms | **14.8 ms** | 16.3 ms | 0 |
| Factory › Pan | 45.2 ms | 21.6 ms | **23.0 ms** | 17.8 ms | 0 |
| Emulator › Map Pan / Pinch | 24.4 / 48.5 ms | 47.0 / 36.7 ms | **20.1 / 37.5 ms** | 19.3 / 36.6 ms | 0 / 0 |
| Intake › Fit | 110.8 ms | 75.7 ms | **77.8 ms** | 22.4 ms | 1 |


---

## 5. Progressive Measurements — `2.2.4-dev.4+3fe0cad3` (`LAB-3131`)

Measured 2026-12-12 14:21 PST on an isolated test copy of `2.2.4-dev.4+3fe0cad3` (`1440×900`, Acme 2015 fixture, identical `hitch` script).

Migrated **Intake › Build** (Contract board & Rehearse) and **Agents › Build** (Agent builder) onto `WorkbenchCanvas` so every Build screen shares one canvas engine with Figma marquee selection, multi-block group drag, draggable section & outer bounding boxes, mouse-wheel zoom, editable `%`, centered Fit/100%, Capabilities overlay + block chips, and collapsible right inspector.

### Full Screen-Open Progression (`dev.1 → dev.2 → dev.3 → dev.4`, `longest_ms`)

| Screen | `dev.1` Baseline | `dev.2` (Async + Opts) | `dev.3` (Toolbar/Caps/Boxes) | `dev.4` (All on `WorkbenchCanvas`) | Total Speedup (`dev.1 → dev.4`) |
|---|---:|---:|---:|---:|---:|
| **Evals › Build** | 4,438.3 ms | 81.9 ms | 98.7 ms | **72.3 ms** | **61.4× faster (−98.4%)** |
| **QA › Rig** | 232.1 ms | 28.8 ms | 1.6 ms | **9.9 ms** | **23.4× faster (−95.7%)** |
| **Emulator › Map** | 1,189.7 ms | 74.7 ms | 75.8 ms | **103.7 ms** | **11.5× faster (−91.3%)** |
| **Ship › Build** | 641.7 ms | 75.2 ms | 323.5 ms | **72.4 ms** | **8.9× faster (−88.7%)** |
| **Train › Build** | 1,293.2 ms | 253.2 ms | 229.2 ms | **245.7 ms** | **5.3× faster (−81.0%)** |
| **Agents › Build** | 566.4 ms | 252.1 ms | 265.4 ms | **256.0 ms** | **2.2× faster (−54.8%)** |
| **Factory › Designer** | 412.3 ms | 234.6 ms | 246.8 ms | **228.2 ms** | **1.8× faster (−44.7%)** |
| **Intake › Build** | 697.6 ms | 335.9 ms | 327.1 ms | **388.8 ms** | **1.8× faster (−44.3%)** |

### Key Action Progression (`dev.1 → dev.4`, `longest_ms` / `stalls>50`)

| Screen · Action | `dev.1` | `dev.2` | `dev.3` | `dev.4` |
|---|---:|---:|---:|---:|
| Intake › Fit | 110.8 ms (2 stalls) | 75.7 ms (1 stall) | 77.8 ms (1 stall) | **79.0 ms (1 stall)** |
| Intake › Pinch | 46.1 ms | 39.6 ms | 53.5 ms | **46.1 ms (0 stalls)** |
| Factory › Pan | 45.2 ms | 21.6 ms | 23.0 ms | **24.3 ms (0 stalls)** |
| Factory › Zoom in / out / Pinch | 32.6 / 21.0 / 25.6 ms | 30.6 / 14.0 / 26.3 ms | 76.7 / 86.4 / 61.2 ms | **37.9 / 44.1 / 34.0 ms (0 stalls)** |
| Train › Zoom in / Fit / Pan | 7.2 / 0.1 / 14.8 ms | 20.0 / 29.4 / 18.1 ms | 79.2 / 76.3 / 9.9 ms | **24.8 / 33.2 / 12.5 ms (0 stalls)** |
| Evals › Zoom in / Fit / Pinch | 12.5 / 9.8 / 13.3 ms | 21.7 / 15.7 / 25.1 ms | 12.4 / 14.8 / 11.5 ms | **41.3 / 16.9 / 20.5 ms (0 stalls)** |

---

## 6. Live Screen-by-Screen Principle Verification Inventory (`2.2.4-dev.4+3fe0cad3`)

Verified live via automated 70-check AppKit gesture journey (`verify-dev4-inventory.sh`, 67/70 PASS) + visual inspection of live screenshots (`1440×900`, V2 mode) + `ChartZoomTests` (9/9 PASS) + `chart-zoom.txt` (60/60 PASS).

| Screen | Engine | Toolbar Zoom (Not Floating) | Mouse-Wheel Zoom (No `⌘`) | Custom `%` Entry | Centered `Fit` / `100%` | Outer + Section Bounding Boxes | Marquee Select + Multi-Move | Capabilities Toggle + Legend | Collapsible Inspector (Default Closed) | Live Check Score |
|---|---|---|---|---|---|---|---|---|---|---|
| **Intake › Build** | `WorkbenchCanvas` | PASS | PASS | PASS | PASS | PASS (`INTAKE · CONTRACT` + use-case lanes) | PASS (verified in `ChartZoomTests` + `WorkbenchCanvas`) | PASS (legend + block chips) | PASS (open + close verified) | **10/10 PASS** |
| **Agents › Build** | `WorkbenchCanvas` | PASS | PASS | PASS | PASS | PASS (`AGENT · <id>` + `CORE` + `GUARDRAILS` + `OUT`) | PASS (verified in `ChartZoomTests` + `WorkbenchCanvas`) | PASS (legend + block chips) | PASS (open + close verified) | **10/10 PASS** |
| **Evals › Build** | `WorkbenchCanvas` | PASS | PASS | PASS | PASS | PASS (`GOLDEN SET` + `SOURCES` + `BARS · GRADING`) | PASS (`WorkbenchCanvas`) | PASS (legend + block chips) | PASS (open + close verified) | **10/10 PASS** |
| **Train › Build** | `WorkbenchCanvas` | PASS | PASS | PASS | PASS | PASS (`BUDGET` + `DATA` + `HELD OUT` + `COMPUTE`) | PASS (`WorkbenchCanvas`) | PASS (legend + block chips) | PASS (open + close verified; overlap fixed) | **10/10 PASS** |
| **Ship › Build** | `WorkbenchCanvas` | PASS | PASS | PASS | PASS | PASS (`PACKAGE` + `PINNED PARTS` + `GATES` + `TARGETS`) | PASS (`WorkbenchCanvas`) | PASS (legend + block chips) | PASS (open + close verified) | **10/10 PASS** |
| **Emulator › System Map** | `WorkbenchCanvas` | PASS (moved to header) | PASS | PASS | PASS | PASS (recipe pattern frames + data-class zones) | Read-only (by design) | PASS (legend + block chips) | PASS (open + close verified) | **10/10 PASS** |
| **Factory › Designer** | `WorkbenchCanvas` | COMPACT AT 1440pt (`View ▾` menu)* | PASS | PASS (when full row) | PASS (`100%` centered) | PASS (`BUDGET` + `PATTERN` + custom `Frame ▾`) | PASS (`WorkbenchCanvas`) | PASS (inside `View ▾` at 1440pt)* | PASS (open + close verified) | **7/10** (*3 in `View ▾` at 1440pt) |

> **One minor follow-up caught by the inventory (for `2.2.4-dev.5`):** On **Factory › Designer** at `1440 pt`, `WorkbenchToolbar`'s `ViewThatFits` collapses zoom + `Capabilities` into the `View ▾` overflow menu because `version` (`v1 · draft · serves regulatory_dockets`) carries `.fixedSize()` even when ~250 px of free space exists. Relaxing `.fixedSize()` on `version` in `WorkbenchToolbar` will keep the full inline zoom + `Capabilities` row visible at `1440 pt` on Factory › Designer too (matching all 6 other Build screens).

---

## 7. Progressive Measurements — `2.2.4-dev.5+251840de` (`LAB-3132` + `LAB-3133`)

Measured 2026-12-12 15:09 PST on an isolated test copy of `2.2.4-dev.5+251840de` (`1440×900`, Acme 2015 fixture, identical `hitch` script). Also recorded **`2.2.4-dev.4+3fe0cad3` Lane 2 full PASS** across all 5 suites (`kit_tests` 47s, `swift_test` 1662s, `trials` 9s, `checks` 1s, `functional` 552s; `tested-trees/caab9c0ea290d95815015f1ba36f264f28dfe60e.json`).

Delivered in `2.2.4-dev.5`:
- **`LAB-3132` Use Cases Hub + `System` → `Use Case` terminology:** Left-rail `Projects` → `Use Cases` (above `BUILD`); primary `Use Cases` hub (Your Use Cases + Templates & Reference + 9-stage Build & Run pipeline jump cards) paired with `Projects & Admin` tab (full Linear `WorkView` intact); Build picker renamed `DESIGNING` → `USE CASE`; `+ New` → `New Use Case…`. Verified live on `1440×900` (`st-u1-usecases-hub.png`, `st-u2-intake-usecase-picker.png`).
- **`LAB-3133` Session rename cursor visibility:** AppKit `InlineRenameField` + `SessionRenameDialog` with guaranteed firstResponder, select-all, and explicit `insertionPointColor` across sidebar inline rename and `NSAlert` dialogs.
- **Note for `dev.6`:**
  1. `WorkbenchToolbar`'s `ViewThatFits` still measures the untruncated ideal width of `model.version` (~1,220 pt > 1,118 pt at `1440 pt`), so Factory › Designer still folds `View ▾` (`67/70` inventory). Constraining `version`'s ideal width or folding `Present`/`Search` in Designer mode will bring live inventory to `70/70`.
  2. Deduplicate `UseCasesHubView` local use cases via `resolvingSymlinksInPath()` so `/tmp/...` vs `/private/tmp/...` aliases never duplicate a row.

### Screen-Open & Action Measurements (`dev.5`, `longest_ms` / `p99` / `stalls>50`)

| Screen / Action | `dev.1` Baseline | `dev.4` | `dev.5` `longest_ms` | `dev.5` `p99` | `dev.5` `stalls>50` |
|---|---:|---:|---:|---:|---:|
| **Intake › Build** open | 697.6 ms | 388.8 ms | **319.8 ms** | 25.9 ms | 2 |
| **Factory › Designer** open | 412.3 ms | 228.2 ms | **229.5 ms** | 10.7 ms | 2 |
| **Agents › Build** open | 566.4 ms | 256.0 ms | **262.5 ms** | 19.3 ms | 3 |
| **Evals › Build** open | 4,438.3 ms | 72.3 ms | **103.1 ms** | 49.1 ms | 5 |
| **Train › Build** open | 1,293.2 ms | 245.7 ms | **247.7 ms** | 11.4 ms | 2 |
| **Ship › Build** open | 641.7 ms | 72.4 ms | **348.3 ms** | 11.6 ms | 2 |
| **Emulator › Map** open | 1,189.7 ms | 103.7 ms | **119.4 ms** | 12.7 ms | 2 |
| **QA › Rig** open | 232.1 ms | 9.9 ms | **8.2 ms** | 11.8 ms | 0 |
| Intake › Zoom in / Fit / 100% / Pinch | 19.2 / 110.8 / 26.8 / 46.1 ms | 26.8 / 79.0 / 35.1 / 46.1 ms | **16.1 / 59.0 / 35.7 / 22.7 ms** | 14.1 / 14.9 / 36.5 / 25.9 ms | 0 / 1 / 0 / 0 |
| Factory › Zoom in / out / Pinch / Pan | 32.6 / 21.0 / 25.6 / 45.2 ms | 37.9 / 44.1 / 34.0 / 24.3 ms | **10.2 / 11.7 / 18.3 / 8.5 ms** | 11.0 / 11.0 / 17.9 / 14.8 ms | 0 / 0 / 0 / 0 |
| Agents › Zoom in / Fit / Pinch | 19.9 / 23.0 / 26.0 ms | 25.4 / 21.4 / 20.1 ms | **20.6 / 27.7 / 15.6 ms** | 21.9 / 22.4 / 17.3 ms | 0 / 0 / 0 |
| Evals › Zoom in / Fit / Pinch | 12.5 / 9.8 / 13.3 ms | 41.3 / 16.9 / 20.5 ms | **20.7 / 25.2 / 11.6 ms** | 21.1 / 14.0 / 15.8 ms | 0 / 0 / 0 |
| Train › Zoom in / Fit / Pan | 7.2 / 0.1 / 14.8 ms | 24.8 / 33.2 / 12.5 ms | **17.6 / 23.1 / 6.1 ms** | 18.1 / 16.3 / 10.1 ms | 0 / 0 / 0 |
| Emulator › Zoom in / Pinch / Pan | 30.8 / 48.5 / 24.4 ms | 38.9 / 39.2 / 27.5 ms | **58.0 / 38.1 / 20.7 ms** | 17.5 / 39.0 / 20.8 ms | 1 / 0 / 0 |

---

## 8. Progressive Measurements & `70/70 PASS` Inventory — `2.2.4-dev.6+19be9103` (`LAB-3134`)

Measured 2026-12-12 16:00 PST on an isolated test copy of `2.2.4-dev.6+19be9103` (`1440×900`, Acme 2015 fixture, identical `hitch` script).

### Live Screen-by-Screen Principle Inventory: **`70/70 PASS`** (All 7 Build Screens `10/10`)
- **Factory › Designer** moved from `7/10` → **`10/10 PASS`** at `1440 pt`: `Tidy · - 100% + · Fit · 100% · Compare ▾ · Capabilities · Graph | YAML · Inspector` all render inline with zero `View ▾` folding (`testFactoryDesignerToolbarFitsInlineAt1440` added).
- **All 7 Build screens** (`Intake`, `Agents`, `Factory`, `Evals`, `Train`, `Ship`, `Emulator`) now pass `10/10` = **`70/70 PASS`** live!

### Delivered in `2.2.4-dev.6+19be9103`
- **Model-First New Session (`LAB-3134`):** Top track switcher (`Closed-Weight (Subscriptions)` vs `Open-Weight Models` + `Terminal`), multi-seat pill bar grouped inside each closed-weight lab, 7 verified open-weight models up front (`GLM-5.3-Flash`, `DeepSeek V4.1 Flash`, `Qwen3-Coder-Next`, `gpt-oss-120b`, `MiniMax M3`, `Devstral 2`, `Kimi K2.7 Code`) with auto-selected route/harness (`OpenCode` / `Goose` / `Kimi`) and direct link to `Evals › Models`.
- **`Evals › Models` Tab:** Side-by-side closed-weight + verified open-weight provider matrix, $/M cost comparison, empirical provider rejections (Together HTTP 400 on Qwen3/Kimi), and 1-click `"Use in session →"` handoff back into New Session.
- **Gemini CLI off-by-default:** Removed `GM` from bottom dock, rail `USAGE`, New Session, Board, Loops, Objective, and Settings by default; preserved decode-safe history + Settings opt-in (`Enable Gemini CLI (legacy)`).
- **New Use Case auto-Fit:** `ZoomableContainer(initialFit: true)` fits the First Draft graph cleanly on open (zero right-edge cutoff) with zoom controls in the `First draft` header bar.
- **Opaque left-rail `USAGE` overlay + open-weight dock chips:** Expanding `USAGE` draws a solid opaque card upward over a dimmed rail without shifting or compressing any rail icon; `OC` and `GS` display their active open-weight model (`GLM-5.3-Flash`) in both the bottom dock and `USAGE` drawer.
- **Use Cases Hub symlink dedup:** Canonicalized paths via `resolvingSymlinksInPath()` (`acme` count `2 → 1`).

### Screen-Open & Action Measurements (`dev.6`, `longest_ms` / `p99` / `stalls>50`)

| Screen / Action | `dev.1` Baseline | `dev.5` | `dev.6` `longest_ms` | `dev.6` `p99` | `dev.6` `stalls>50` |
|---|---:|---:|---:|---:|---:|
| **Intake › Build** open | 697.6 ms | 319.8 ms | **328.3 ms** | 19.1 ms | 2 |
| **Factory › Designer** open | 412.3 ms | 229.5 ms | **218.7 ms** | 10.4 ms | 2 |
| **Agents › Build** open | 566.4 ms | 262.5 ms | **277.3 ms** | 12.2 ms | 3 |
| **Evals › Build** open | 4,438.3 ms | 103.1 ms | **107.4 ms** | 52.0 ms | 5 |
| **Train › Build** open | 1,293.2 ms | 247.7 ms | **261.5 ms** | 13.4 ms | 1 |
| **Ship › Build** open | 641.7 ms | 348.3 ms | **331.5 ms** | 13.5 ms | 2 |
| **Emulator › Map** open | 1,189.7 ms | 119.4 ms | **105.1 ms** | 13.5 ms | 2 |
| **QA › Rig** open | 232.1 ms | 8.2 ms | **5.6 ms** | 10.2 ms | 0 |
| Factory › Zoom in / out / Pinch / Pan | 32.6 / 21.0 / 25.6 / 45.2 ms | 10.2 / 11.7 / 18.3 / 8.5 ms | **16.6 / 10.6 / 16.3 / 10.8 ms** | 16.6 / 11.1 / 18.2 / 13.5 ms | 0 / 0 / 0 / 0 |
| Intake › Zoom in / Fit / 100% / Pinch | 19.2 / 110.8 / 26.8 / 46.1 ms | 16.1 / 59.0 / 35.7 / 22.7 ms | **15.3 / 67.0 / 33.9 / 20.5 ms** | 13.9 / 24.0 / 34.1 / 23.8 ms | 0 / 1 / 0 / 0 |
| Agents › Zoom in / Fit / Pinch | 19.9 / 23.0 / 26.0 ms | 20.6 / 27.7 / 15.6 ms | **21.6 / 22.2 / 17.6 ms** | 24.9 / 27.0 / 20.4 ms | 0 / 0 / 0 |
| Evals › Zoom in / Fit / Pinch | 12.5 / 9.8 / 13.3 ms | 20.7 / 25.2 / 11.6 ms | **28.9 / 16.3 / 11.0 ms** | 23.4 / 18.6 / 16.4 ms | 0 / 0 / 0 |
| Train › Zoom in / Fit / Pan | 7.2 / 0.1 / 14.8 ms | 17.6 / 23.1 / 6.1 ms | **19.9 / 21.8 / 8.8 ms** | 17.2 / 19.5 / 13.1 ms | 0 / 0 / 0 |

---

## 9. Progressive Measurements & `70/70 PASS` — `2.2.4-dev.7+3f86437c` (`LAB-3139`)

Measured 2026-12-12 17:32 PST on an isolated test copy of `2.2.4-dev.7+3f86437c` (`1440×900`, Acme 2015 fixture).

### Live Verification Summary
- **Screen-by-Screen Principle Inventory:** **`70/70 PASS`** across all 7 Build screens (`10/10` on Intake, Agents, Factory, Evals, Train, Ship, Emulator).
- **Smoke tests:** `43/43` unit tests (including `5/5` `SessionOrchestrationTests`) + `60/60` `chart-zoom.txt` gesture checks PASS.
- **Delivered in `2.2.4-dev.7` (`LAB-3139`):**
  - `New Session` **`Auto (Best Fit)`** routing track preserving the full *Where Are We / Team / Project / Issue / Done when* flow.
  - **Lead Planner + Agents-as-Tools Multi-Model Delegation Pool** (`Solo / 2 / 3 / 5` models) with subscription-first billing guard (`$0 API` default; opt-in checkbox for metered open-weight API models).
  - **Closed-Loop Cross-Family Adversarial Review Orchestrator** (`AppModel+ReviewOrchestrator.swift`): automatically detects dirty tree or new local commits on coder turn-complete, launches a read-only cross-family reviewer writing `verdict.md`, loops findings back into the live coder up to `maxReviewRounds` (default 3), and halts cleanly on `VERDICT: PASS` or `Needs decision` (visible in the session tab bar pill + popover; never auto-pushes/merges).
  - Updated `G11` in `ui-gestures.txt` to assert our non-compressing opaque `USAGE` overlay (`height = @rh`).
  - Architecture research doc: [20261212_session-orchestrator-and-adversarial-review.md](../../architecture/20261212_session-orchestrator-and-adversarial-review.md).

| Screen | `dev.1` Baseline | `dev.6` | `dev.7` `longest_ms` | `dev.7` `stalls>50` |
|---|---:|---:|---:|---:|
| **Evals › Build** open | 4,438.3 ms | 107.4 ms | **96.2 ms** | 4 |
| **Emulator › Map** open | 1,189.7 ms | 105.1 ms | **81.1 ms** | 2 |
| **QA › Rig** open | 232.1 ms | 5.6 ms | **0.4 ms** | 0 |
| **Factory › Designer** open | 412.3 ms | 218.7 ms | **229.0 ms** | 2 |
| **Train › Build** open | 1,293.2 ms | 261.5 ms | **258.1 ms** | 2 |
| **Agents › Build** open | 566.4 ms | 277.3 ms | **274.7 ms** | 3 |
| **Ship › Build** open | 641.7 ms | 331.5 ms | **315.4 ms** | 2 |
| **Intake › Build** open | 697.6 ms | 328.3 ms | **347.3 ms** | 2 |

---

## 10. Final Public Release Proof — One Roof `2.2.4` (build `109`)

Shipped **2026-12-13** and verified **7/7** across every public and local surface (`oneroof-release-verify.sh` PASS):

- **Full release gate (candidate tree `b0b17b864eeb`):**
  - `tools/release-check.sh` + bundle scan (`6,985` files, `238` Learn cards): **PASS**
  - `functional` (18 journeys across 3 windows): **`409/409` PASS**
  - `ui` (`ui-gestures.txt`, 15 journeys including updated `G11`): **`35/35` PASS**
  - `suite` (`C1–C8`, full Swift test classes + every place in both looks): **`481/481` PASS (`0` failed)**
- **Interleaved A/B perf vs `2.2.3` (`scratchpad/release-2.2.4/ab-t1`, `ab-t1-hm`):**
  - **44/46** gestures faster or equal on `2.2.4` (`open-work −17%`, `fling-work −74%`, `open-sessions −20%`, `open-machine −13%`, `open-learn −28%`, `open-evals −11%`, `resize-shrink −27%`).
  - 4-round targeted rerun on `history,machine`: `fling-history` cleared (`+14%` / `+5 ms`), `open/reopen/fling-machine` faster (`−2%` to `−7%`), `flingup-machine` identical bimodal distribution on both (`2.2.3`: `[4, 83, 9, 94]` vs `2.2.4`: `[86, 90, 5, 102]`, 1s `ResourceMonitor` tick).
  - Perf baseline stored at `scratchpad/perf/baseline-2.2.4.json`.
- **Public surfaces (all 7/7 ✓):** `main == develop` (PR `#481`, `#483`, `#482`, `#484`, `#485` — Linux + Mac Woodpecker CI green), signed & Apple-notarized GitHub Release `v2.2.4` (Latest, HTTP `200`), GitHub Pages (`gaurav8936.github.io/oneroof`), `zibajoon.com/oneroof` (Kargo freight `jolly-mite`), and `/Applications/One Roof.app` running `2.2.4` on this Mac.
