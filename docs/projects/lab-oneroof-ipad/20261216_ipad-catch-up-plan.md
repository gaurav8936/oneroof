# iPad catch-up to One Roof Mac 2.2.6-dev.9: plan, lanes and release path

**Status:** ACTIVE · **Date:** 2026-12-16 · **Workstream:** ONR-BUGS-AND-ASKS (ONR-92)

> **One line:** the iPad gets every remaining read-side gap from the 2.2.6 inventory plus today's Mac features, in five parallel lanes, then ships as iOS 1.4.0 with helper 0.21.0: TestFlight first, then an App Store submission.

## Where we start

- **Mac today:** `2.2.6-dev.9+a7c2a7df` installed. The screen-by-screen inventory is [`20261215_mac-2.2.6-inventory-and-ipad-gaps.md`](20261215_mac-2.2.6-inventory-and-ipad-gaps.md) (37 gaps).
- **Already closed on the iPad** (e72aeff0, 24fbb5a5, 346b908d, 1b1e08b5; review R1 + R2 fixed): G-01 review tree, G-04 typed Inbox cards, G-13 model label, G-19 Tools, G-20 Experiments, G-21 Settings › Connectors, and the QA rename (part of G-23).
- **Mac features that landed after the inventory** (delta, 2026-12-16):

| Commit | Mac feature | iPad lane |
|---|---|---|
| 9108a2ee | Open-weight sessions start; Fireworks coding models; Add key / Sign in in place (MissingAccess); Resume for every agent (AgentResume); review loop follows worktrees | E (models, sign-in state), A (resume/view) |
| 1c6210cc | QA › Run: plans, runs as new sessions, results by project / initiative / plan / area | D (read; start stays on the Mac) |
| 9eceb40c | Review R3 hardening (workspace kit rules, resume strictness) | none (Mac-only) |
| a7c2a7df | Crew: companions + subagents on every tab, managed delegation, the Crew tab, View for finished sessions, QA in its own window | A |

## Lanes (one helper each, own worktree, merged by the lead)

| Lane | Linear | Gaps | Helper module · iPad file |
|---|---|---|---|
| A · Sessions | ONR-93 | G-03 Agent Analysis, G-14 Shell tabs + Subagents, Crew tab, G-37 Plan panel, View a finished session | `bridge/sessionplus.py` · `PadSessionPlus.swift` |
| B · Inbox + Home | ONR-94 | G-05, G-06, G-07, G-11 Flashback, G-12 seat usage, G-17 ⌘K | `bridge/deskplus.py` · `PadDeskPlus.swift` |
| C · RUN | ONR-95 | G-24, G-25 Trace, G-26, G-27 Ship, G-33 Loops, G-34 Resources | `bridge/runplus2.py` · `PadRunPlus.swift` |
| D · BUILD + SANDBOX | ONR-96 | G-23 QA tabs + Run, G-28..G-32, G-35, G-36 | `bridge/buildmore.py` · `PadBuildMore.swift` |
| E · Projects, Settings, New Session | ONR-97 | G-08 (helper side), G-10, G-15 grouping, G-16, G-22, ONR-82 sign-in state | `bridge/workplus.py` · `PadWorkPlus.swift` |

## Out of scope tonight (decision ONR-98)

G-02 Go on / Stop, G-09 review strip, G-18 Start and G-15 rename / stickers need the Mac app to pick up a request, so they need a Mac release too, and the working branch holds another session's unreleased Mac work. The iPad shows their state read-only with an "On the Mac" note. Follow-up: a request file the app watches, shipped with the next Mac release.

**Done in ONR-98 (owner 12-17: "go ahead with ONR-98, ship the other session's work too").** The app reads `~/Library/Application Support/One Roof/phone-requests/` every second (`OneRoofCore/PhoneRequests.swift`, `AppModel+PhoneRequests.swift`) and writes `app.json` (version, actions) as a heartbeat. Helper 0.23.0 (`bridge/macrequests.py`) writes one request, waits up to 8 s for `<id>.result.json`, and refuses (409, nothing written) when the app is not reading or does not list the action; a request older than 2 minutes is answered "expired", never acted on. Routes: `GET /api/mac/actions`, `POST /api/sessions/:id/{review,rename,sticker,issue}`, `POST /api/mac/session`, `POST /api/work/{plan,start}`. iPad: the hold bar on an open session (G-02), its ⋯ menu (G-15), New Session's Review and helpers section (G-09), + › New work… (G-18). Each action calls the function the Mac's own button calls. Ships as One Roof for Mac 2.2.6 with iPad 1.4.1 (1.4.0 was never uploaded, so 1.4.1 carries it).

**Review and dev release (2026-12-17).** One Roof's adversarial review ran five rounds on this work (ONR-105); every finding in this work was fixed with tests (c2e382f6, 3bd46b40, a7cc1452, f08d8416). Work Start runs only the previewed plan under one operation id, is pending and remembered (per Mac) before it is sent, and "Check again" is a read-only route (`GET /api/mac/requests/<op>`, helper 0.23.1); an older iPad's `check: true` only reads. Mac dev release `2.2.6-dev.10+32eaee76` is installed (gesture smoke skipped: pane-edge drag checks fail on this Mac even on dev.9, ONR-107). Production (Mac 2.2.6, iPad 1.4.1) is ONR-110; request signing ONR-106 waits on the owner; review findings in other sessions' code are on ONR-108 and ONR-109.

**Split to ONR-100:** lane D's helper never started (the session's 5-helper cap was used up by the first launches), so the lead built lane D itself and shipped QA › Run, Train › Router and Factory › Agent runs. G-28 Agents architecture, G-31 Evals › Models, G-32 Intake examples and audit, G-35 Emulator internals and G-36 Capabilities are computed in Swift on the Mac and need a careful port each; they are tracked in ONR-100.

## Verify

1. `cd bridge && python3 -m pytest -q tests`: all green.
2. iOS builds for the simulator; `bash ios/Tests/pad-tour.sh` passes on one iPad simulator paired with this Mac's helper 0.21.0; a screenshot per place and per new tab is checked by eye.
3. `python3 ios/parity-check.py` shows every place and pane.
4. One Roof's Codex adversarial review loop (≤ 3 rounds) passes.

## Release

1. **Helper 0.21.0** on this Mac: `bash bridge/install.sh` (the iPad's new pages read from it).
2. **Dev:** `bash ios/dev-release.sh` (iOS 1.4.0 → TestFlight, Owner group).
3. **Prod:** the same build is submitted to App Store review (version 1.4.0, release notes, iPad screenshots from the tour). Apple's review decides when it goes live; "submitted" is the end state tonight.
