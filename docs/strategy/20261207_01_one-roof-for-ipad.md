# One Roof for iPad: the whole Mac app, one version at a time

**Status:** ACTIVE · **Date:** 2026-12-07 · **Workstream:** LAB-ONEROOF-IPAD · **Owner:** gaurav · **Linear:** [LAB-ONEROOF-IPAD](https://linear.app/gaurav8936/project/lab-oneroof-ipad-one-roof-for-ipad-the-whole-mac-app-one-version-at-a-6662f166da13) (umbrella LAB-2365, v1 LAB-2853–LAB-2859)

> **One line:** a new iPad app that reaches everything the Mac app does (all 16 places), built in seven versions on top of the iPhone app's connection code, until Mac, iPad and iPhone ship together on one release train.

## 1. What the owner asked for (2026-12-07)

- A **brand-new iPad app**, its own project in Linear (personal workspace, team LAB).
- **Full-featured**: everything the Mac app has. This is the difference from the iPhone app, which is deliberately small (sessions, terminals, files).
- Built **incrementally, one version at a time**, starting with the basics (sessions, inbox).
- At the end, a **cadence where Mac, iPad and iPhone are delivered together** and stay in sync.

This replaces the earlier plan (LAB-2365, 2026-12-02) of "a mid-size app between the iPhone and the Mac".

## 2. The shape of the app

| | Mac (2.1.3) | iPhone (1.2) | iPad (this plan) |
|---|---|---|---|
| Where work runs | here (roofd) | on the Mac | on the Mac |
| Places | 16 in 4 groups + Settings | Sessions, Terminals, Files tabs | all 16 + Files + Macs, same rail |
| Layout | rail · list · centre · plan edge | one screen at a time | rail · list · detail (split view) |
| Talks to | roofd socket, files, Linear, git | roof-bridge (helper) | roof-bridge (helper) |

**The one rule that does not change: the work runs only on the Mac.** The iPad, like the iPhone, is a door. It reaches roofd through the Mac's helper (`bridge/roof_bridge.py`), directly on home Wi-Fi, over Tailscale, or through the end-to-end sealed relay (relay.zibajoon.com), with per-device keys. Keys (Linear, model APIs) stay on the Mac.

**Why not run things on the iPad itself?** The Mac's `OneRoofCore` is macOS-only: 12 of its files start processes, session state lives in roofd, and the data is files on the Mac. iPadOS cannot run agents or a shell. The one place that can be native is **Learn** (bundled web content); everything else is the Mac's data, shown and steered from the iPad.

## 3. How it is built

- **A new target `OneRoofPad`** in `ios/project.yml` (iPad only, bundle `io.github.gaurav8936.oneroof.ipad`). It compiles the iPhone's model, connection, keys and relay, live terminal (SwiftTerm), files, look and session screens, and adds the iPad's own shell in `ios/OneRoofPad/`. Decision: `docs/decisions/20261207_01_ipad-app-is-its-own-target.md` (LAB-2853).
- **The shell mirrors the Mac's rail**: the same places, names, SF Symbols, order and groups as `Place` in `app/Sources/OneRoofCore/Look.swift` (WORK · BUILD · RUN · SANDBOX), and the same ⌃⌘ keys with a hardware keyboard. Files and Macs & Settings sit at the foot.
- **Sessions and Inbox are three columns** (rail · list · detail), the Mac's Sessions layout. Other places are rail · page.
- **Places not built yet are visible**, tagged with the version that brings them, and show what they do on the Mac with a picture of the Mac's page (One Roof 2.1.3), so the iPad is honest about the gap and the owner can see the whole plan from the iPad.
- **Each version adds helper routes.** Today the helper exposes sessions, screens, input, questions, changes, search, Linear issues, timeline, conversation, attach, files, devices and audit (0.10.1). It exposes none of Loops, Inbox/Decided as a list, History, the Projects roadmap, Agents, Evals, Resources, the studio places or Settings. Each version names the routes it needs (§ 5); reads first, writes behind Face ID (the iPhone's S5 rule).
- **Shared code moves into a package when it starts to diverge** (`OneRoofKit`, v2): today the iPad compiles the iPhone's files directly, so a fix lands in both.

**Owner ask, tracked for both iPad and iPhone (2026-12-07): see the Mac's localhost, not only a terminal.** Today a
device sees a dev server only when a session's own processes listen on it (Preview, LAB-2666). The owner wants every
localhost server on the Mac, opened in an in-app browser through the helper's sealed proxy, plus Chrome's localhost tabs
in one tap: "if I'm not able to see something local to my browser, Chrome, then it's not really useful." iPad: LAB-2863
(v3, with Resources › This Mac); iPhone: LAB-2864 (M3 · Your Mac, from anywhere).

## 4. Versions

| Version | Theme | Places that go live | Helper work |
|---|---|---|---|
| **v1** | Foundation | Sessions (list + live session side by side), Inbox, Files, Macs & Settings; the rail with all 16 | none (helper 0.10.1 as is) |
| **v2** | Your desk | Home, Projects; grid of terminals, a session's terminals as tabs, keyboard + pointer, several windows; Inbox › Decided and loop items | home digest, Linear roadmap (projects → milestones → tickets), decided list |
| **v3** | Run | Loops, Trace (History, X-ray, Cost), Resources, Ship; every localhost server + Chrome tabs (LAB-2863) | loop ledger/journal/state + run now/pause/stop, history moments, resources sample + end process, ship manifest + promote |
| **v4** | Build | Intake, Factory, Agents, Evals, Train | the studio's system project + connected system proxied through the Mac, agents records, evals runs/results |
| **v5** | Sandbox and Learn | Emulator, Trials, Learn | emulator + trials runs; Learn native |
| **v6** | Full parity | every Settings pane, the Workbench canvas and designer with touch and Pencil, drag and drop, external display | settings read/write; a parity check that fails when the iPad lacks a Mac place, tab or pane |
| **v7** | One release train | App Store; Mac + iPad + iPhone released together | release gate includes the parity check |

Each version is a Linear milestone in LAB-ONEROOF-IPAD. The detail per place (features, data, routes) is in `docs/projects/lab-oneroof-ipad/feature-map.md`.

## 5. The release train (v7 and after)

- One version line for the three apps (the Mac's number), one CHANGELOG with Mac · iPad · iPhone sections.
- The Mac release fast path (runbook rules) gains an iOS leg: build both iOS apps from the same tree, TestFlight, then App Store with the Mac's release.
- **Parity check in the gate**: a script reads the Mac's `Place` list, centre tabs and Settings panes and the iPad's `PadPlace` list, and fails the release when the iPad lacks something without a recorded exception.
- iPhone stays deliberately small; parity is Mac ↔ iPad.

## 6. Risks and how they are handled

- **The helper grows a lot.** Every Mac place needs routes. Keep each route read-only first, versioned (`/api/hello` advertises features), and covered by the bridge's tests; the iPad hides what an older helper does not offer, as the iPhone does.
- **Shared files drift.** The iPad compiles the iPhone's files; an iPhone-only change can break the iPad. Both targets build in every iOS change (the v1 build check), and the code moves to `OneRoofKit` in v2.
- **App Store.** A separate iPad app means a second App Store record (or a universal merge). Decided at v6, before submission (LAB-2853).
- **Machine resources.** One simulator at a time, check swap first (standard 20261128_02); `ios/pad-sim.sh --stop` when done.

## 7. Where things are

- Linear: LAB-ONEROOF-IPAD (7 milestones), umbrella LAB-2365.
- Project folder: `docs/projects/lab-oneroof-ipad/` (README, feature map, version plan, v1 status).
- Mac screens today: `design/screens/20261207_mac-2.1.3-every-place-for-ipad/` (local, design/ is not in git).
- iPad v1 screens: `design/screens/20261207_ipad-v1-first-run/`.
- Code: `ios/OneRoofPad/`, `ios/project.yml` (target OneRoofPad), `ios/pad-sim.sh`.
