# iPhone crew catch-up (ONR-153 … ONR-159, ONR-175) · 2026-12-17

The iPhone (and the iPad, which shares the sheet) can start a session **with a crew** the way the Mac does, and see a
session's crew. Linear: project ONR-IPHONE, parent ONR-153; next step ONR-175 (iPhone 1.5.2).

## What the owner gets

- **New session › Crew**: Solo · Reviewed · Reviewed + verified · Team, each with the line of agents it means for this
  lead ("Reviewer · Auto · Verifier · Kimi · asks you after 3 rounds · subagents: the model's own"). Reviewer picker
  (only agents that are on, never the lead), Two reviewers, rounds per change.
- **Edit crew…**: every companion by role (the Mac's `companions.json` roles: reviewer, verifier, test writer,
  security, QA, docs, performance, UX, plan reviewer, wrap-up) and agent; add, remove.
- **Subagents**: *Model* (the agent's own) or *Manual* (up to 1 · 2 · 3 · 5 helpers through One Roof, on the agents
  switched on). Team = Reviewed + Manual 3.
- The session starts **on the seat and model picked** (e.g. Claude2 · sonnet).
- A session's **⋯ › Crew and helpers** and **Agent tree** (the iPad's PadCrewTab / PadAgentsTab), and the list groups a
  lead's agents as **Companions · Helpers · Subagents** (the Mac's ONR-109 tree).

## How it works

```
iPhone CrewChoice ──POST /api/mac/session──▶ helper 0.23.2 (macrequests: passes crew args on)
   crew, companions, helpers, subagents,      │  writes phone-requests/<op>.json
   reviewer, two, rounds, seat, model, issue  ▼
                                   One Roof app (AppModel+PhoneRequests.newCrewSessionFromPhone)
                                     PhoneRequests.crewPlan      → companions + subagent policy (CrewPresetPlan, same as the sheet)
                                     PhoneRequests.seatAndModel  → account + --model (validated)
                                     PhoneRequests.crewOrchestration → review loop + Crew + engine pinned from Settings
                                     createPlanned(...)          → the session, its review orchestrator and delegate door
```

- **Capability handshake**: the app's heartbeat lists `session.new.crew`; `GET /api/mac/actions` (helper 0.23.2) adds
  `crewArgs: true` and the Mac's companion `roles`. The phone shows the Crew card only when both are there; an older Mac
  keeps the review switch (MacReviewSection) and says crews need the newer Mac.
- **Parity rules** (each pinned by tests): the phone previews slots in the Mac's order (reviewer, second reviewer by
  `ReviewMerge.secondReviewer`, verifier by `CrewPresetPlan.verifierOrder`), fills a slot only when an agent fits and
  says which are missing; with Auto the Mac picks and the phone shows "Auto". Operators (Hermes), hosted agents and
  terminals never fill a slot (`isCodingAgent && !isHosted`; the phone's `CrewAgents.all` is checked against
  `AgentKind` by `test_phoneCrewAgentList_matchesTheMacsCodingAgents`). An explicit helper list is never widened.
  Every preset resets Subagents as the Mac's `applyPreset` (Team = Manual 3, others = Model); re-picking a row keeps
  settings. The engine is pinned like every new session (ONR-149).

## Code

| Where | What |
|---|---|
| `app/Sources/OneRoofCore/PhoneRequests.swift` | `crewPlan`, `seatAndModel`, `crewOrchestration`, `crewAction` |
| `app/Sources/OneRoof/AppModel+PhoneRequests.swift` | `newCrewSessionFromPhone` |
| `app/Sources/OneRoof/AppModel+ReviewEngine.swift` | `engineRuntimeForPin` (shared by `pinEngine`) |
| `bridge/macrequests.py`, `bridge/roof_bridge.py` | helper 0.23.2: crew args allowlist, roles + crewArgs |
| `ios/OneRoofPhone/CrewLogic.swift` | `CrewChoice` (slots, line, body, beginCustom, reconcile), `CrewAgents`, `AgentGroupKind` |
| `ios/OneRoofPhone/CrewViews.swift` | `CrewSection`, `SubagentsSection`, `CrewEditor` |
| `ios/OneRoofPhone/NewSessionView.swift`, `SessionView.swift`, `SessionsView.swift`, `DemoMac.swift` | wiring, Crew/Agent tree sheets, grouped list, demo answers |

## Tests and how to verify

```bash
cd ~/Projects/labs/oneroof
bash ios/Tests/run.sh                                   # iOS logic incl. crew tests + 1440-case preview→Custom sweep
(cd app && swift test --manifest-cache none --filter PhoneRequestsTests)   # Mac: crewPlan, seat/model, engine, parity
python3 -m unittest discover -s bridge/tests            # helper (366)
python3 -m unittest discover -s tools/tests             # the live check's own tests (mocked helper)
bash ios/Tests/phone-crew.sh                            # ONE iPhone simulator, demo Mac: the crew walk + screenshots
python3 tools/crew-phone-live-test.py --out <dir> --folder <scratch worktree>
    # LIVE, on the installed Mac + helper: exit 2 "NOT READY" on a Mac without session.new.crew (never a pass);
    # V1 unknown seat refused · V2 Reviewed + verified on a non-default seat + model saved as asked · V3 Team helpers;
    # closes every session it started (failed closes fail the run). Take the install lock first if you install.
```

Reports: `docs/reports/onr-20261217-iphone-crew-live/` (pre-install NOT READY; dev.17 10/10).

## Releases (dev only, nothing deployed)

| What | Build | Commit |
|---|---|---|
| iPhone 1.5.0 | 202612172018 · TestFlight | b259bbfc |
| iPhone 1.5.1 | 202612172214 · TestFlight | 965a4d89 |
| Mac | 2.2.6-dev.17+b259bbfc → dev.18+6ae08647 → dev.19+fbe807b2 (bug-fix lane, contains ours) | |
| Helper | 0.23.2 | b259bbfc |

## Open

- **ONR-175 → iPhone 1.5.2**: reconcile the crew from the always-mounted Form (Antigravity round 28: an off-screen
  section header misses lead changes). f121941c's fixes are on live as 41723ed7.
- **ONR-160** (ONR-BUGS-AND-ASKS lane): `tools/crew-live-test.py` false passes.

## ONR-214 · Windows and session activity

On iPhone, Sessions opens on Windows when the Mac supplies a catalog. Only windows and Unassigned with a nonzero recent count appear. All Sessions remains available. Each visible window shows
recent agent sessions, working and attention counts, and a separate older count. Choose a
window and then a thread. Windows returns to the catalog. All Sessions and global search
include sessions outside the selected window. Terminals keep their own tab.

The bridge reads ordered workspaces and membership together from the Mac store. Each
session contributes once to its window, even when nested. Children with an absent or
filtered parent remain visible. A session without a known workspace stays in All Sessions
and Unassigned. Older helpers keep the flat list.

In a thread, choose Session activity and crew. Companion roles come from the Mac's launch
labels. A QA label alone says nothing about parentage. Managed helpers come from delegation,
Claude subagents from its transcript, and live process names from the session holder's
descendants. Processes can include the agent itself and foreground commands. They are
never added to agent totals. Other agents may have no native transcript evidence.
Configured companions describe the saved plan.
