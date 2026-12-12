# One Roof Build Canvases: UX Consistency Audit & Performance Baseline (2.2.4-dev.1)

**Status:** ACTIVE · **Date:** 2026-12-12 · **Workstream:** LAB-ONEROOF-v2.2.4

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
