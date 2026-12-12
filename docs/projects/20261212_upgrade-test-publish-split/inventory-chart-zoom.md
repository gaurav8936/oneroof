# Inventory: zoom on every chart (LAB-3121)

Read-only code inventory, 2026-12-12. Paths are under `app/Sources/`. No surface uses Swift Charts. Every chart is a custom SwiftUI `Canvas` or stacked shapes.

**Target behaviour** (Factory › Designing): `−` `+` `Fit` `100%`, ⌘-scroll zoom around the pointer, pinch, two-finger pan.

## Status by surface

| Surface | File:line | −/+ | Fit/100% | Scroll zoom | Pinch | Pan | Fix bucket |
|---|---|---|---|---|---|---|---|
| Factory › Designing (Workbench graph) | OneRoofWorkbench/WorkbenchView.swift:42 | ✅ | ✅ | ✅ | ✅ | ✅ | target |
| Build places (Evals, Exam, Train/Ship, Team, Dataset, Triggers, Watch, Connectors, Catalogue, Promotion, Labelling) | OneRoofWorkbench/BuildPlaces/BuildPlaceShell.swift:238 | ✅ | ✅ | ✅ | ✅ | ✅ | done; add tests |
| System map | OneRoofWorkbench/SystemMapView.swift:27 | ❌ | ❌ | ✅ | ✅ | ✅ | A: add buttons |
| Trials › Overview map | OneRoofWorkbench/Trials/TrialsOverviewPage.swift:93 | ❌ | ❌ | ✅ | ✅ | ✅ | A |
| Trials › Runs heat map | OneRoofWorkbench/Trials/TrialsRunsPage.swift:139 | ❌ | ❌ | ✅ | ✅ | ✅ | A |
| Trials › Coverage map | OneRoofWorkbench/Trials/CoveragePage.swift:91 | ❌ | ❌ | ✅ | ✅ | ✅ | A |
| Trials › Failure replay | OneRoofWorkbench/Trials/FailureReplayPage.swift:24 | ❌ | ❌ | ✅ | ✅ | ✅ | A |
| Trials › Rig workbench | OneRoofWorkbench/Trials/RigWorkbenchPage.swift:158 | ✅ | Fit only | ❌ | ❌ | scroll | B: replace its own zoom |
| Trials › Suites graph | OneRoofWorkbench/Trials/SuitesPage.swift:238 | ❌ | ❌ | ❌ | ❌ | ❌ | B |
| Trials › Impact travel graph | OneRoofWorkbench/Trials/ImpactPage.swift:300 | ❌ | ❌ | ❌ | ❌ | ❌ | B |
| Trials › Faults canvas | OneRoofWorkbench/Trials/FaultsWorkbench.swift:328 | ❌ | ❌ | ❌ | ❌ | ❌ | B |
| Trials › Efficacy cost chart | OneRoofWorkbench/Trials/EfficacyPage.swift:310 | ❌ | ❌ | ❌ | ❌ | ❌ | B |
| Intake Build boards | OneRoofWorkbench/Build/IntakeBuildViews.swift:218, 305, 732 | ❌ | **Fit button does nothing** (:206) | ❌ | ❌ | scroll | B (bug) |
| Agents Build (agent builder) | OneRoofWorkbench/Build/AgentBuilderViews.swift:356 | ❌ | ❌ | ❌ | ❌ | ❌ | B |
| New system first graph | OneRoofWorkbench/Build/NewSystemViews.swift:227 | ❌ | ❌ | ❌ | ❌ | ❌ | B |
| **Agents › Architecture DAG** | OneRoof/UI/V2/V2AgentDesign.swift:379 | ❌ | ❌ | ❌ | ❌ | ❌ | B (owner's example) |
| Factory › Agent run timeline | OneRoof/UI/V2/V2AgentDesign.swift:483 | ❌ | ❌ | ❌ | ❌ | ❌ | B |
| Subagents trace timeline (⇧⌘A) | OneRoof/UI/SubagentTraceView.swift:161 | ❌ | ❌ | ❌ | ✅ (time span) | vertical | C: wire −/+ to `minutes` |
| Home "overnight river" | OneRoof/UI/HomeFrontPageView.swift:395 | ❌ | ❌ | ❌ | ❌ | ❌ | B |
| Experiments frontier chart | OneRoof/UI/V2/V2Experiments.swift:418 | ❌ | ❌ | ❌ | ❌ | ❌ | B |
| Studio capability map | OneRoof/UI/V2/V2StudioFrame.swift:338 | ❌ | ❌ | ❌ | ❌ | ❌ | B |
| Work-in-flight board | OneRoof/UI/V2/V2StudioPlaces.swift:549 | ❌ | ❌ | ❌ | ❌ | ❌ | B |
| Board (⌘B kanban) | OneRoof/UI/BoardView.swift:7 | ❌ | ❌ | ❌ | ❌ | drag cards | owner call: a board, not a chart |
| Version compare / Rehearse / In-flight overlays | WorkbenchVersionsViews.swift:39, Overlays/* | inherit | inherit | inherit | inherit | inherit | — |
| Present mode | F9Batch4/PresentationViews.swift:126 | — | auto-fit | — | — | — | not interactive by design |

Out of scope: tiny inline graphics, such as sparklines, headroom/cost bars, loop strips, minimap and eval bars.

**Count:** 2 surface groups are done. 5 have scroll and pinch but no buttons (bucket A). 15 have no zoom (bucket B). The trace timeline needs only its −/+ buttons wired (bucket C). The kanban board waits on the owner.

## Existing pieces to reuse

- `WorkbenchModel` zoom: `zoom`/`pan` (:116), clamped to 0.25–2.0 (:191), `zoom(by:around:)` (:296), `fit()`, `zoomIn`/`zoomOut` (:330) and `actualSize()` (:338).
- `CanvasHost` + `ScrollZoomCatcher` (WorkbenchCanvas.swift:456-510): an NSView that handles ⌘-scroll, pinch and pan. It is generic (`onScroll`/`onMagnify` closures) but `internal`, so it must be made `public` before OneRoof/UI can use it.
- The toolbars `WorkbenchToolbar` (WorkbenchView.swift:143-149) and `BuildToolbar` (BuildPlaceShell.swift:122-143) each have their own buttons. There is no standalone zoom-control view.
- The Rig has a second, separate zoom system (RigWorkbenchModel.swift:179-191).

## Plan (LAB-3121)

1. A `ZoomControls` view (`−` `%` `+` `Fit` `100%`) built on a small `CanvasZoomable` protocol. Both toolbars move onto it.
2. **Bucket A:** overlay `ZoomControls` inside `TrialsCanvas` and `SystemMapView`, about 2 lines each.
3. **Bucket B:** a `ZoomableContainer<Content>` with its own zoom and pan, using `scaleEffect` and `offset`, the public `ScrollZoomCatcher` for ⌘-scroll and pinch, and the `ZoomControls` overlay. Fit = min(viewport / content). Each surface becomes a one-line wrap. This replaces the Rig's separate zoom and fixes the dead Intake Fit button.
4. **Bucket C:** wire −/+ to the trace's `minutes` state.
5. **Tests:** today only the Designer has real-event zoom tests (G5 in `scripts/test/journeys/ui-gestures.txt`). Point `wbexpect`/`canvasFrame` (SelfTestGestures.swift:206, :218) at a named catcher (accessibility id), then add one G5-style journey per surface: ⌘-scroll, pinch, `+`/`−`, Fit.
6. Ship as `2.2.4-dev.1` through `oneroof-upgrade.sh` (LAB-3118), timed, with no publish.
