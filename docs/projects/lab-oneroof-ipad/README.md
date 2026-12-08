# LAB-ONEROOF-IPAD · One Roof for iPad

**Status:** ACTIVE (v1–v7: one universal One Roof app for iPhone + iPad; parity check in the release gate; helper 0.16.0) · **Date:** 2026-12-07 · **Workstream:** LAB-ONEROOF-IPAD · **Linear:** [project](https://linear.app/gaurav8936/project/lab-oneroof-ipad-one-roof-for-ipad-the-whole-mac-app-one-version-at-a-6662f166da13)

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

## v2: what works (2026-12-07 late, simulator, paired with a test copy of helper 0.11.0 on port 3976)

- **Home** (LAB-2866): the Mac's front page from `/api/home`: the lead story (that night: "95 loop runs failed in the
  last day"), other stories (loop outcomes to decide, the Mac short of memory), figures (need you, working, agents,
  terminals, memory, swap, disk), Needs you / Working / Just finished, loops in the last 24 hours. A story opens its
  place; a row opens its session.
- **Projects** (LAB-2867): three columns. Teams (newest activity first, filter chips, search) and their open projects
  with status, health and progress; the picked project's milestones with their open issues. An issue's state menu
  moves it in Linear (through the Mac's key, audited on the Mac); ▶ starts a session from the issue (New session with
  the issue filled in, like the Mac's ▷); Open in Linear.
- **Inbox › Loops and Decided** (LAB-2869): loop outcomes waiting for a decision (60 that night) and the week's
  decisions, from the loops ledger, with each one's detail. Approving stays on the Mac until the Loops place (v3).
- **Grid** (LAB-2868): Single · Grid above the session; up to four live terminals at once (pinned with a long press
  in the list, then the newest live agents). Viewing never resizes the Mac's terminal.
- **⌘K Go to** (LAB-2870): places, sessions (names, captions and screens through the helper's search) and projects;
  also the magnifying glass on the rail.
- **Several windows** (LAB-2870): each iPad window keeps its own place (SceneStorage).

Screens: `design/screens/20261207_ipad-v2-desk/`.

**Not done in v2, and why:**
- LAB-2865 signing + TestFlight on the owner's iPad: needs the owner's Apple account in Xcode's window (command-line
  Xcode here has none). Steps are the iPhone's (`ios/archive-with-push.sh`), with the iPad target.
- Helper 0.11.0 is **not installed** on this Mac: the installed helper (0.10.1) serves the owner's iPhone, and the iPad
  is not on a device yet, so nothing needs it. Install with `bash bridge/install.sh` when the iPad build reaches the
  owner (it adds routes only; the iPhone is unaffected).
- `OneRoofKit` (moving the shared files into a package): deferred, no user change, risk to the iPhone build; stays in
  LAB-2870's list.
- A session's own terminals as tabs (Mac 2.1.3): needs a roofd/helper route for a session's terminals; split out.

## v3: what works (2026-12-08, simulator, test copy of helper 0.12.0 on port 3976, real data)

- **Loops** (LAB-2871): three columns. Every loop (One Roof's own and the kit's, 34 on this Mac) by family, filters
  On · Failing · Decide · All, a square per day for the last week; the picked loop's goal, week, outcomes to approve or
  reject (Face ID for approve; commits and PRs are approved on the Mac) and Run now · Pause / Resume / Stop · On / Off.
- **Resources** (LAB-2872) › **Localhost** (LAB-2863): every web server on the Mac (17 that morning, e.g. "Veylan Atlas ·
  technical onboarding" on :5390 from Terminal 33) with the session that started it; a tap opens it in an in-app
  browser; "Show the Mac's Chrome tabs on localhost" lists Chrome's localhost tabs and opens the same page.
  **This Mac**: memory, swap, disk, One Roof itself, sessions, apps by memory, biggest processes with End (Face ID).
- **Trace** (LAB-2872): History (30 days of moments, kind chips, search), Decisions, Rules, Cost (loop spend by day
  and loop). X-ray is planned on the Mac too.
- **Ship** (LAB-2873): each studio system's state, health, package, deploys; Promote stays on the Mac.

Screens: `design/screens/20261208_ipad-v3-run/`. Not through the relay yet: localhost pages (Tailscale or home Wi-Fi).

## On your own iPad (no TestFlight)

**Done 2026-12-08:** v3 runs on the owner's iPad Pro 12.9" (signed Xcode build, paired with its own key). Install,
pair and update steps, device ids and limits: [`../../runbooks/20261208_01_ipad-app-on-a-real-ipad-install-pair-update.md`](../../runbooks/20261208_01_ipad-app-on-a-real-ipad-install-pair-update.md).
First time on another iPad: `bash ios/pad-device.sh` (Xcode on OneRoofPad, the steps, then a keys pairing code).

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

## v4 · Build (2026-12-08, LAB-2874)

The studio's BUILD places, read-only (`ios/OneRoofPad/PadStudio.swift`, helper 0.13.0 `bridge/studio.py`, routes in
`bridge/README.md` § 0.13.0): **Intake** (Overview · Use cases · Intents · Control of the connected system, Acme Lab
first), **Factory** (Recipes with each one's record · Runs in flight and past · the system's Cases · Review queue),
**Agents** (the kind × agent·model matrix of 30 days, best cell outlined · Records by kind), **Evals** (Results per task
and model · Runs · Explore the benchmark catalog) and **Train** (Jobs · Datasets · Models). Starting a run, an eval or a
job and editing recipes or the contract stay on the Mac. Screens: `design/screens/20261208_ipad-v4-build/` (local).

## v5 · Sandbox and Learn (2026-12-08, LAB-2875)

`ios/OneRoofPad/PadSandbox.swift`, helper 0.14.0 `bridge/sandbox.py` (bridge/README.md § 0.14.0). **Emulator**: the system
project (Acme 2015: customer, purpose, regulators, use cases, recipes, dataset) and what the emulator saved (cases with their
steps, the audit trail). **Trials**: every stored run by project, a run's scenarios and faults with pass/fail, baseline
changes and failed expectations (filter All · Failed · Changed · Faults). **Learn**: the 238 cards by band and kind with
search, a card sheet with "Use in a session" (starts a session with `/learn <slug>`), and the shared Learn page (radio,
writing, player) in a web view. Running the emulator or a trial stays on the Mac. Screens: `design/screens/20261208_ipad-v5-sandbox/`.

## v6 · Full parity (2026-12-08, LAB-2876)

`ios/OneRoofPad/PadParity.swift`, helper 0.15.0 `bridge/parity.py` (bridge/README.md § 0.15.0). **Settings** is two
sides: This iPad (the iPhone's form) and **One Roof on the Mac**: all twelve Mac panes (General … Evals) read from the
Mac's preferences, secrets left out; changing them stays on the Mac (the app owns its defaults and writes them back
whole). **Workbench canvas** (Factory › Canvas and Emulator › Map): intake and each recipe as blocks and wires, laid out
in bands of four columns, fit to the view, pan and pinch, tap a block for its inspector (agent, model, in, out, wires),
and the **Pencil** draws over the map (kept on the iPad per project and recipe). Read-only structure, as on the Mac.
**Parity check**: `python3 ios/parity-check.py` (exit 1 on a gap; also `bridge/tests/test_parity.py`) — 16/16 places,
12/12 Settings panes, Settings page and canvas reachable. Screens: `design/screens/20261208_ipad-v6-parity/`.

## v7 · One universal app, one release train (2026-12-08, LAB-2877 owner yes, LAB-2878)

- **One app:** the OneRoofPad target is gone. OneRoofPhone (bundle `io.github.gaurav8936.oneroof.ios`, "One Roof") is
  universal (`TARGETED_DEVICE_FAMILY 1,2`, version 1.3.0): it compiles `OneRoofPad/` and `App.swift` shows `PadAppRoot`
  (the iPad shell) on an iPad and the tabs on an iPhone. Info.plist: several windows, every iPad orientation, no full
  screen requirement. The iPad gets Push alerts too (the iPhone's capability). `pad-sim.sh`, `pad-device.sh` and the
  device runbook build the one scheme.
- **Release gate:** `_common/scripts/release/oneroof-release-fast.sh` step 0 runs `ios/parity-check.py` before anything is
  pushed; a gap stops the release (`ONEROOF_PARITY_OVERRIDE` with the owner's words to ship anyway).
- **App Store:** 1.3.0 is the first universal upload (the owner's account in Xcode; iPad screenshots in App Store Connect).

## Next (after v7)

1. (was v7) One release train: Mac + iPad + iPhone with one version line, the parity check in the release gate (LAB-2878);
   needs the owner's decision LAB-2877 (two App Store apps or one universal app) and Xcode for App Store Connect.
2. Follow-ups: LAB-2884 (review queue actions), LAB-2886 (Learn offline, start a trial), LAB-2863 relay, LAB-2879.
2. Optional: TestFlight for the iPad (LAB-2865, needs the owner in Xcode).
