# LAB-ONEROOF-IPAD · One Roof for iPad

**Status:** ACTIVE (v1 built, runs in the simulator) · **Date:** 2026-12-07 · **Workstream:** LAB-ONEROOF-IPAD · **Linear:** [project](https://linear.app/gaurav8936/project/lab-oneroof-ipad-one-roof-for-ipad-the-whole-mac-app-one-version-at-a-6662f166da13)

> **One line:** the project folder for the iPad app: the plan, the feature map, what v1 does today, how to run it, and what comes next.

## Read in this order

1. Strategy: [`../../strategy/20261207_01_one-roof-for-ipad.md`](../../strategy/20261207_01_one-roof-for-ipad.md): why, the shape, the seven versions, the release train.
2. Decision: [`../../decisions/20261207_01_ipad-app-is-its-own-target.md`](../../decisions/20261207_01_ipad-app-is-its-own-target.md) (LAB-2853).
3. Feature map: [`feature-map.md`](feature-map.md): every Mac place → data → helper routes → iPad version.
4. This file: v1 status and how to run it.

## Linear

Project LAB-ONEROOF-IPAD (team LAB, personal workspace "cockpit"), umbrella LAB-2365.

| Milestone | Issues |
|---|---|
| v1 · Foundation | LAB-2853 decision · LAB-2854 Mac screens + feature map · LAB-2855 target + shell · LAB-2856 Sessions · LAB-2857 Inbox · LAB-2858 Files, Macs, Settings · LAB-2859 run locally |
| v2 · Your desk | LAB-2865 signing + Push · LAB-2866 Home · LAB-2867 Projects · LAB-2868 grid + tabs · LAB-2869 Inbox Decided + loops · LAB-2870 ⌘K, windows, OneRoofKit |
| v3 · Run | LAB-2871 Loops · LAB-2872 Trace + Resources · LAB-2873 Ship · **LAB-2863 every localhost server + Chrome tabs** (owner, important; iPhone twin LAB-2864) |
| v4 · Build | LAB-2874 Intake, Factory, Agents, Evals, Train |
| v5 · Sandbox and Learn | LAB-2875 Emulator, Trials, Learn |
| v6 · Full parity | LAB-2876 Settings panes, Workbench + Pencil, parity check · LAB-2877 decision: two apps or universal |
| v7 · One release train | LAB-2878 App Store, release gate, one version line |

## v1: what works (2026-12-07, simulator, paired with this Mac's helper 0.10.1)

- **The rail**: all 16 Mac places in WORK · BUILD · RUN · SANDBOX, then Files and Macs & Settings; unbuilt places carry their version tag (v2–v5); the Inbox shows a count; ⌃⌘ keys with a hardware keyboard.
- **Sessions**: three columns. Agents / Terminals, the Mac's filter chips and groups (Active · Now / Parked, Next, Planned, Exited…), search across sessions and output, + / ⌘N new session; the open session is the iPhone's session screen (live SwiftTerm terminal at the Mac's size, keyboard, attach, voice, ⋯ menu: select, changes, files, preview, history).
- **Inbox**: sessions that wait for you on every Mac, with what they ask; the picked one shows its question card (one tap per option, Face ID for a risky yes) above its live screen.
- **Files**: every session's files on the Mac by day, filter chips, search, Quick Look, share.
- **Macs & Settings**: paired Macs with versions and addresses, keys and paired devices, activity, five looks, alerts note, files kept on this iPad.
- **Coming places**: what the place does on the Mac, the feature list, and the Mac's page today (bundled picture, tap to zoom).

Screens: `design/screens/20261207_ipad-v1-first-run/` (local; design/ is not in git).

**Not verified by automation:** typing into a live session from the iPad (the simulator could not be driven: no assistive access for scripts). It is the same code path as the iPhone 1.2 app (`SessionView` + `LiveTerminal`), unchanged. Landscape was not captured for the same reason; the layout is a standard split view.

## Run it

```bash
cd ~/Projects/labs/oneroof/ios
bash pad-sim.sh                                  # build, install, launch in ONE iPad simulator, paired with this Mac
PLACE=needsYou bash pad-sim.sh --no-build        # start on a place
OPEN=<session id> bash pad-sim.sh --no-build     # open a session
SHOT=/tmp/x.png bash pad-sim.sh --no-build       # + a screenshot
bash pad-sim.sh --stop                           # shut the simulator down when done
```

Needs the helper running on the Mac (`bridge/install.sh`). The pairing link (with the helper's token) is made at each run and never written to disk.

## Next (v2, in order)

1. Signing + Push for the iPad (alerts, App Group, keychain group) and a TestFlight build on the owner's iPad.
2. Helper routes `/api/home` and `/api/roadmap`; Home and Projects pages.
3. Grid of terminals (the Mac's Single · Grid · Wall) and a session's terminals as tabs.
4. Inbox › Decided and loop items (`/api/inbox`, `/api/decided`).
5. ⌘K palette, several windows, pointer hover.
6. Move shared code into `OneRoofKit`.
