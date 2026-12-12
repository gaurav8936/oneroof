# One Roof 2.2.3 · Mac UI gestures and the 2.2.2 perf baseline (track 1)

**Status:** fixes landed; 2.2.3 release waits on one owner command (Mac CI down) · **Date:** 2026-12-11 · **Workstream:** LAB-ONEROOF-v2.2.3 (track 1 of 4)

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

## Perf (LAB-3095 · LAB-3080 · LAB-3061)

**2.2.2 perf run** (`oneroof-test --suite perf --app /Applications/One Roof.app`, 16:52–17:14, full 60 s windows, screen
unlocked; report `labs/oneroof/scratchpad/test-runs/2.2.2-baseline-t1/report.md`): FAIL on 123 measures, but the Mac was
starved the whole run: load up to 83, swap up to 20.8 GB, 19 mdworkers with Spotlight up to 95 % CPU, disk I/O up to
1.96 GB/s (OrbStack, fseventsd, mediaanalysisd, Time Machine). Every measure moved 3–15× at once, including the idle
window (idle-2s longest 146 ms vs 3.5 ms), which no code change can do. **Not a code signal; not stored as a baseline.**

| Kind | Name | Measure | 2.2.2 (this run, loaded Mac) | 2.1.9 baseline | vs 2.1.9 | 2.2.0 baseline |
|---|---|---|---|---|---|---|
| scenario | idle | app_cpu | 8.41 | 2.91 | +189 % | 2.99 |
| scenario | places | app_cpu | 16.68 | 9.66 | +73 % | 9.11 |
| scenario | places | main_busy | 10.8 | 5.7 | +89 % | 5.3 |
| scenario | idle | footprint_mb | 75 | 69 | +9 % | 70 |
| scenario | places | footprint_mb | 112 | 93 | +20 % | 92 |
| scenario | memory | mb_per_terminal | 0.4 | 0.6 | -33 % | 0.6 |
| scenario | spinners6 | app_cpu | 5.83 | 2.92 | +100 % | 3.11 |
| gesture | idle-2s | longest_ms | 146.1 | 3.5 | +4074 % | 3.5 |
| gesture | resize-shrink | longest_ms | 168.1 | 23.8 | +606 % | 23.8 |
| gesture | resize-shrink | hitch_ms_per_s | 565.4 | 119.6 | +373 % | 140.3 |
| gesture | drag-sessions-edge | longest_ms | 148.5 | 42.5 | +249 % | 45.4 |
| gesture | open-home | longest_ms | 433.9 | 68.3 | +535 % | 86.5 |
| gesture | open-history | longest_ms | 280.1 | 64.4 | +335 % | 73.9 |
| gesture | fling-history-deep | hitch_ms_per_s | 393.6 | 63.9 | +516 % | 129.3 |
| gesture | open-sessions | longest_ms | 563.3 | 158.8 | +255 % | 163.5 |
| gesture | open-machine | longest_ms | 698.2 | 66.5 | +950 % | 81.9 |
| gesture | open-learn | longest_ms | 1877.3 | 116.5 | +1511 % | 217.3 |
| gesture | reopen-home | longest_ms | 564.4 | 43.2 | +1206 % | 39.3 |
| gesture | reopen-history | longest_ms | 669.8 | 107.7 | +522 % | 123.0 |
| gesture | step-wide | hitch_ms_per_s | 58.2 | 27.0 | +116 % | 21.5 |

(2.2.1 has no stored baseline: its gate was skipped at release, LAB-3080. 2.1.9 and 2.2.0 baselines were taken with the
screen locked; this run was unlocked, another reason the comparison is informational only.)


**2.2.3 gate, run 3** (`scratchpad/test-runs/2.2.3-gate-20261211-194259`, screen locked, Mac busy: load up to 24, swap
15 GB, 18 mdworkers): functional 409/409 · UI gesture journeys 35/35 · suite 481/481 (C1–C8) · perf FAIL vs the stored
2.2.0 baseline (both screen-locked, so this one is comparable in kind):

| Kind | Name | Measure | 2.2.3 gate | 2.2.0 baseline | change |
|---|---|---|---|---|---|
| scenario | idle | app_cpu | 3.89 | 2.99 | +30 % |
| scenario | places | app_cpu | 11.43 | 9.11 | +25 % |
| scenario | places | main_busy | 6.6 | 5.3 | +25 % |
| scenario | idle | footprint_mb | 79 | 70 | +13 % |
| scenario | places | footprint_mb | 99 | 92 | +8 % |
| scenario | spinners6 | app_cpu | 3.46 | 3.11 | +11 % |
| gesture | resize-shrink | longest_ms | 24.9 | 23.8 | +5 % |
| gesture | drag-sessions-edge | longest_ms | 15.9 | 45.4 | −65 % |
| gesture | open-home | longest_ms | 64.9 | 86.5 | −25 % |
| gesture | open-history | longest_ms | 98.1 | 73.9 | +33 % |
| gesture | open-sessions | longest_ms | 185.3 | 163.5 | +13 % |
| gesture | open-machine | longest_ms | 123.2 | 81.9 | +50 % |
| gesture | open-learn | longest_ms | 202.9 | 217.3 | −7 % (budget 200: the A/B was not attempted because of this 3 ms miss) |
| gesture | open-evals | longest_ms | 86.1 | 83.7 | +3 % |
| gesture | reopen-home | longest_ms | 47.8 | 39.3 | +22 % |
| gesture | reopen-machine | longest_ms | 130.0 | 70.1 | +85 % |

**A/B, interleaved on this Mac** (`oneroof-ab-targeted.sh`, median longest_ms per gesture; verdict FAIL only when B is
> 25 % AND > 20 ms worse):

- **2.2.2 (A) vs 2.2.3 (B), 2 rounds, 41 gestures** (`labs/oneroof/scratchpad/release-2.2.3/ab-t1/ab.txt`): every gesture
  within the limit except open-learn +39 % (+88 ms; A [241, 207] B [362, 262]). Re-run on Learn alone, 4 rounds
  (`ab-t1-learn`): open-learn **−2 %** (A [203, 130, 110, 112] B [186, 114, 124, 110]) → noise. Machine: open +4 %,
  reopen −1 %; resize-wiggle −56 %, drag-sessions-edge −47 %, step-focus −33 %. **Verdict: no 2.2.3 regression.** The
  stored-baseline misses (Machine, places CPU) are the same in 2.2.2 on the same Mac.
- **2.1.9 (A) vs 2.2.2 (B), 3 rounds** (LAB-3061: 2.2.1 was reported +21 ms open-history, +41 ms reopen-home, +20 ms
  resize-shrink vs 2.1.9; `labs/oneroof/scratchpad/perf/ab-2.1.9-vs-2.2.2-t1/ab.txt`): open-history **−11 %**,
  reopen-home **−18 %**, resize-shrink **−27 %**: none of LAB-3061's three is a regression when measured side by side.
  One flag: reopen-learn +50 % (+91 ms; A [209, 177, 181] B [272, 319, 197]). Re-measured on Learn alone, 5 rounds
  (`ab-2.1.9-vs-2.2.2-learn`): reopen-learn **−25 %** (A [42, 41, 36, 37, 42] B [31, 37, 31, 31, 31]), open-learn −4 % →
  noise (Learn is a web view; its first open varies by 100+ ms between runs). **Verdict: no regression 2.1.9 → 2.2.2.**

**Decision (owner rule: block only on a > 25 % A/B-confirmed regression):** the only valid comparison on this Mac tonight is
interleaved A/B. The 2.2.3 release gate runs perf with `--ab` against the 2.2.2 app; the gate's A/B was not attempted (a
3 ms absolute-budget miss on open-learn stops it), so it was run by hand with the release's own A/B tool (above): no
confirmed regression → the release goes on with `ONEROOF_GATE_OVERRIDE` quoting that rule. `baseline-2.2.3.json` is stored
by the release from run 3's perf.json when it finishes (`finish-2.2.3.sh`).

## Release 2.2.3

- Run 3 (19:43, lift PR #479 merged): gate as above. **develop → main (PR #477) cannot merge: Mac CI has been down
  since ~13:25** (LAB-3111: the Woodpecker agent's port-forward to the cluster API, 100.63.1.75:6443, times out; the
  cluster node is not on this Mac's tailnet). The admin-bypass merge is classifier-blocked for agents (fast-path rule 7),
  so the release ends in one owner command: `bash ~/Projects/labs/oneroof/scratchpad/release-2.2.3/finish-2.2.3.sh`
  (checks PR #477's head tree is the gated candidate tree, merges, resumes the fast release on #479 with the gate
  override: sign, notarize, install, GitHub release, download pages, verify).
- Run 1 (18:08, lift PR #476 merged to develop): the gate's UI journeys failed 4 checks: (a) the Build places opened in
  **Check** (each place remembers Check | Build in the test copy's own defaults; my runs had used a debug bundle with the
  owner's bundle id, which read the owner's "build"), and (b) the window-grow check could not grow the window with the
  screen locked. Test-setup gaps, not app bugs. Stopped, fixed (⌘2 sets Build; the height check shrinks then restores;
  `ui-gestures.sh` now uses a re-identified test copy, so a run never reads or writes the owner's preferences),
  35/35 on the candidate, released again (run 2, lift PR #478).
- Run 2 (18:45): functional, UI and perf ran, but the UI journeys left Intake/Factory/Agents/Evals in Build in the test
  copy's own defaults (`io.github.gaurav8936.oneroof.perf`), so C7 (the Check page's stage question) failed on three places
  and perf measured Build pages (open-evals 4.6 s). Fixed: the journeys end with ⌘1 on each place, and `oneroof-test` /
  `ui-gestures.sh` export the test copy's defaults before the UI journeys and import them after (verified: domain md5
  identical before/after). Stray keys from runs 1–2 removed from that test domain.
- Side effect to know: before that fix, my exploratory runs launched debug bundles with the app's real bundle id, so they
  read (and for Factory's Check | Build, wrote the same value back: `factory.mode = build`) the owner's own preferences.
  No other key is written by those paths; nothing to restore.

## Open

- LAB-3105 Projects list column not resizable · LAB-3106 Resources lists not resizable · LAB-3107 owner: Accessibility
  for real system drag-and-drop tests (palette → canvas/slot drops cannot be driven in-process).
- LAB-3088 / LAB-3063 flaky tests: not reached (the functional journeys passed 409/409 twice tonight).
