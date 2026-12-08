# One Roof for iPad: feature map, Mac place by place

**Status:** ACTIVE · **Date:** 2026-12-07 · **Workstream:** LAB-ONEROOF-IPAD · **Linear:** LAB-2854

> **One line:** every Mac place (One Roof 2.1.3), what it holds, where its data lives, what the helper must expose for the iPad, and the iPad version that brings it.

Source: a read of `app/Sources/{OneRoof,OneRoofCore,OneRoofWorkbench}` and `bridge/roof_bridge.py` (0.10.1) on 2026-12-07. Screens: `design/screens/20261207_mac-2.1.3-every-place-for-ipad/`. "Bridge" = only through the Mac's helper; "Native" = the iPad can do it alone.

## WORK

| Place (key) | On the Mac | Data | Helper today | Needs | iPad |
|---|---|---|---|---|---|
| **Home** (⌃⌘1) | front page: masthead, ticker, lead + side stories, Decide now, overnight river; Overview (window cards, activity, objectives, agents at work + subagents, seat usage, just finished, foundations) | loop ledger, History moments, Inbox, seat usage from `~/.claude*`/`~/.codex*`, Linear, Mac memory/disk | none | `/api/home` (the front page as data) | **v2** · Bridge |
| **Inbox** (⌃⌘2) | every ask: permissions with risk, question menus, finished turns + reply (images), plan approve/edit/reject, loop items; Decided tab, always-allow rules | roofd screen + status, `sessions.sqlite`, loop state | `needsYou` on rows, `/question`, `/input` | `/api/inbox` (kinds, loop items), `/api/decided` | **v1** (sessions) · v2 (Decided, loops) |
| **Sessions** (⌃⌘3) | Ghostty terminals in roofd; list with groups, tiers, stickers; new session (seat, issue, when); plan panel, composer, steps; split panes, Single · Grid · Wall; catalog/resume, subagents, objectives, files/editor tabs, review changes, find, reopen, board | roofd socket, `sessions.sqlite`, transcripts, git, files, Linear | sessions, screen, terminal WS, input, interrupt, close, changes, search, context, timeline, conversation, attach, ports/preview, files | v2: `/api/sessions/:id/tabs`, subagents, catalog/resume; v3: objectives, board | **v1** (list + live session) · v2 (grid, tabs, resume) |
| **Projects** (⌃⌘4) | Linear teams → projects → roadmap with milestones and tickets; status chips, QA badges, change state, plan a session from a ticket, new work item, quality bar | Linear GraphQL with the Mac's key; `linear-mapping.json` | `/api/issues`, `/context` | `/api/roadmap` (teams, projects, milestones, tickets), `POST /api/issues/:id/state` | **v2** · Bridge (keeps the key on the Mac) |

## BUILD (the studio: each place has a Designing project and a Running-on target)

| Place | On the Mac | Needs | iPad |
|---|---|---|---|
| **Intake** (⌃⌘I) | Overview, The contract, Examples, Preview, Capabilities; contract board | `/api/studio/system` (system.yaml as data), `/api/studio/intake` | **v4** |
| **Factory** (⌃⌘P) | 5 recipe patterns, run on a task (worktree), run page, In flight, cases, review queue (Approve/Correct/Reject/Escalate), Rehearse, recipe editor | `/api/factory/{recipes,runs,cases}`, review actions behind Face ID | **v4** |
| **Agents** (⌃⌘A) | record matrix (11 kinds × agent·model; n, tokens, minutes, turns), agent definitions, the system's own record per step | `/api/agents/records` (agents-records.json) | **v4** |
| **Evals** (⌃⌘8) | Overview, Your evals, Explore (129 benchmarks), Run, Results, Learn; judges, compare, golden sets | `/api/evals/{runs,results}`; starting a run is a Mac job | **v4** |
| **Train** (⌃⌘R) | jobs from templates, datasets, registry, label next, A/B, export | `/api/train/*` | **v4** |

## RUN

| Place | On the Mac | Needs | iPad |
|---|---|---|---|
| **Loops** (⌃⌘6) | kinds (Watch, Check, Report, Improve), Activity, Today, Tonight, Week, Needs you, library, new/edit, run reports; run now, pause, stop, pin, delete | `/api/loops` (loop.json, state.json, rounds.jsonl, ledger.sqlite), actions | **v3** |
| **Trace** (⌃⌘9) | History (every session's key moments, filters, search), action log; X-ray, Cost | `/api/history`, `/api/actions` | **v3** |
| **Resources** (⌃⌘5) | One Roof, roofd, every session and every Mac app incl. browser tabs; end process | `/api/resources`, `POST /api/resources/end` (Face ID) | **v3** |
| **Ship** (⌃⌘S) | package manifest + checks, promote (blocked reasons), deploys, bundles, blueprint capabilities | `/api/ship` | **v3** |

## SANDBOX

| Place | On the Mac | Needs | iPad |
|---|---|---|---|
| **Emulator** (⌃⌘E) | runs a system project (Acme 2015) on its dataset, recorded model answers | `/api/emulator` | **v5** |
| **Trials** (⌃⌘X) | rig, cast, scenarios and faults, suites, impact, efficacy, coverage | `/api/trials` | **v5** |
| **Learn** (⌃⌘7) | Agentic Engineering: Radio, Writing, All cards, How do I…, narration player, Use in a session | bundled web + mp3 (Native); "Use in a session" via the helper | **v5** · Native |

## Settings and other Mac surfaces

| Surface | On the Mac | iPad |
|---|---|---|
| Settings (⌘,) | General, Appearance, Seats & accounts, Notifications, On-device model, Foundations, Learn, Shortcuts, Updates, Permissions, Linear, Evals | v1: Macs, keys/devices, look, files kept; **v6**: every pane (read, then write) |
| Command palette / search (⌘K) | search everything, ask how do I | v1: session search; v2: ⌘K palette |
| Roof windows, pop-out windows | a window per repo; a session in its own window | v2: several iPad windows (scenes) |
| Workbench canvas, Factory designer | blocks on a canvas | **v6** with touch and Pencil |
| Dock seat chips | usage per agent account | v2 (Home ticker) |
| Menu-bar extra, Dock badge, desktop notifications | | iPad: badge + alerts (v2, with signing) |

## iPhone code the iPad reuses (v1)

Reused as is: `AppModel.swift`, `Bridge.swift`, `BridgeV5.swift`, `BridgeKeys.swift`, `Seal.swift`, `RelayTransport.swift`, `LiveTerminal.swift`, `SessionView.swift` (+ `ConversationMap`, `Attach`, `Commands`, `CleanCommand`, `SessionExtras`, `Polish`, `PolishLogic`), `FilesCore.swift` + `FilesView.swift`, `DevicesView.swift`, `Look.swift`, `PairView.swift`, `NewSessionView.swift`, `Push.swift`, `DemoMac.swift`. iPad-only: `ios/OneRoofPad/` (`PadApp`, `PadPlace`, `PadSessions`, `PadInbox`, `PadComing`).
