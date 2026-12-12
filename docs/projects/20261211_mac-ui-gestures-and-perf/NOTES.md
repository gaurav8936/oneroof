# One Roof 2.2.3 · Mac UI gestures and the 2.2.2 perf baseline (track 1)

**Status:** in progress · **Date:** 2026-12-11 · **Workstream:** LAB-ONEROOF-v2.2.3 (track 1 of 4)

> **One line:** every gesture performed for real on every place of the Mac app (press–drag–release, two-finger scroll, pinch, key chords) through a new self-test gesture harness; each failure filed, fixed and given its own automated journey; plus a fresh 2.2.2 perf baseline.

## How the gestures were performed

- **Harness (LAB-3094):** `app/Sources/OneRoof/SelfTestGestures.swift`, steps in the self-test script language:
  `mdrag` · `mclick` · `wheel` · `wheelcmd` · `pinch` · `key`, and checks `scrollexpect` / `scrollmark` (the scroll view under a
  point: width, height, offset), `wbexpect` / `wbmark` (the Designer canvas: zoom, pan, a block's position), `axdump`
  (discovery), `hit`, `designer`, `fixture`, `stickercheck`.
- **Real events, not handler calls.** Mouse events are CGEvent-backed NSEvents delivered to the view under the press (as the
  window sends them to a key window); scroll and magnify go through `NSApp.sendEvent` (so local monitors, like the canvas's
  pinch/⌘-scroll catcher, see them); key chords go through the window's key equivalents, then the menus.
- **Three harness findings worth knowing** (each cost a round, recorded so nobody repeats them):
  1. An NSEvent made from a CGEvent has no window: scroll and magnify events were dropped. The harness ties its own events to
     the window (a table read by `window` / `windowNumber` / `locationInWindow`, self-test only, as Chromium's event tests do).
  2. The test copy runs behind the owner's apps and macOS 14+ no longer lets an app activate itself, so a press through
     `NSWindow.sendEvent` only tried to activate the window: SwiftUI taps and drags never fired (Buttons did). Delivering the
     press to the hit view, as AppKit does for a key window, fixed it; split views and controls (own tracking loop) get the
     press last with the rest of the gesture queued.
  3. SwiftUI's accessibility tree is not vended in-process to the app itself (27 nodes, window chrome only), so selectors use
     window points, scroll views and model state rather than AX labels.
- **Not performable in-process: system drag-and-drop** (`.draggable` → an NSDraggingSession tracked by the window server with
  the real pointer). In-window moves (`DragGesture`: Designer blocks, frames, marquee, dividers) are performed and checked.
  Palette → canvas / slot drops need real HID events, which need Accessibility permission for the terminal (this shell:
  `AXIsProcessTrusted() = 0`). Owner action filed (see Open).

## Findings (2.2.2 tree, test copy at 1440×900, real events)

| Place | Gesture | Symptom | Fix | Test | Linear |
|---|---|---|---|---|---|
| Agents, Intake, Evals, Train, Ship, Emulator (Build) | drag palette edge → 100 pt; inspector edge ← 100 pt | nothing moves: palette fixed 232, inspector 300; Agents' Context/Exam blocks cut by the inspector | `ResizableColumn` (9 pt grab strip, resize cursor, kept per column, double-click resets, VoiceOver adjustable) on BuildShell | ui-gestures G1, G2; `PaneWidthTests` | LAB-3097 |
| Factory › Designer | drag palette / inspector edge | fixed 232 / 300 | same, on WorkbenchView | G3 | LAB-3097 |
| Tools | drag list edge | fixed 340 | same | G6 | LAB-3098 |
| Experiments | drag list edge | fixed 280 | same | G7 | LAB-3099 |
| Inbox (and Decided) | drag list edge | fixed 440 (the pre-v2 Needs you list could be dragged, LAB-1932) | same, one width for both tabs | G8 | LAB-3100 |
| Loops | drag details panel edge | fixed 340 | same | G9 | LAB-3101 |
| Factory › Designer, Evals, Agents canvases | pinch +50 %, ⌘-scroll to 200 % | every block past 100 % drawn only in its 100 % box (a quarter of a block at 200 %) | 2.2.2's crisp zoom (drawingGroup after scaleEffect) drew into the unscaled frame; now the zoomed frame plus a margin | G5 `blockcheck guard`: pixels at 12 % and 88 % of the block's width must match; on the 2.2.2 drawing they differ (0.95 vs 0.98, FAIL), fixed they are equal (PASS). An ImageRenderer unit test was tried first and dropped: ImageRenderer does not reproduce the clip | LAB-3102 |
| Factory › Designer | ⌘− then ⌘= | zoom unchanged (37 %): at usual widths the toolbar is the compact row and Zoom in/out live inside "View ▾"; shortcuts on items of a closed SwiftUI Menu never fire (also ⇧⌘L, ⌥⌘P) | hidden buttons with the same shortcuts on the compact row | G5 `key cmd+-` / `key cmd+=` | LAB-3104 |
| Experiments › frontier chart | look | model names drawn on top of each other | `ChartLabels.place` keeps names apart | `ChartLabelsTests`, G7 snap | LAB-3103 |
| Rail usage card | click to expand | a second "Agent use" card over the places; numbers twice | one card grows upward in place; places get shorter and scroll | G11 | LAB-3051 |
| Sessions rows | look (dark and light) | sticker pills 13 pt; project chip hazy (accent text on a faint outline); an exited row's Shipped pill unreadable (whole row desaturated to 55 %) | 11 pt stickers, firmer chip; exited rows fade to 70 % and leave stickers/chips out of the grey-out | G12 `stickercheck` (pill ≤ 19 pt tall) + before/after snaps | LAB-3085 |
| Rail foot (Settings) | look, every look | no broken hairline any more: Settings has its own tray since 2.1.x (the code carries the LAB-2837 note) | none needed in 2.2.3 | G13 snap (midnight + daylight) | LAB-2837 |

Not a bug (harness artefact, recorded): Experiments' page "did not scroll" in the first sweep: it did; after scrolling, a
horizontal table sat under the probe point and the check read that table's offset. Offset checks now read the innermost view
that scrolls in that direction.

Before / after evidence: `scratchpad/runs/before/` (2.2.2 tree: B1 shows the second AGENT USE card over the places and its
check FAILs; B2 the 13 pt pills) and `scratchpad/runs/ui3/` (fixed: 34/34 UI checks, 409/409 functional checks) in the worktree.

Gestures that worked on 2.2.2 (kept as regression journeys): Designer block drag, marquee, two-finger pan, pinch and
⌘-scroll zoom; list and page scrolling (Trace, Inbox, Tools, palettes); scroll areas grow with the window (G10, G13).

## Decisions

- Column widths are shared per kind of column (all Build places share palette and inspector widths), kept in the app's
  preferences (a self-test's own suite in a test run). Limits: palettes 180–460, inspectors 240–560, lists per place.
- UI gesture journeys run inside the functional suite of `oneroof-test` (their checks join `functional.json`), so the
  release gate fails on a broken gesture. Standalone: `app/scripts/test/ui-gestures.sh <app>`.

## Perf (2.2.2 baseline, LAB-3095)

(filled in below when the run finishes)

## Open
