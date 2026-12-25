# One Roof for iPhone and iPad (App Store: "One Roof Sessions")

The sessions on your Mac, on your phone or iPad. See them, start one and answer it. The app talks to roof-bridge on your Mac (`../bridge/`) over home Wi-Fi or over Tailscale when you're away, and through the end-to-end sealed relay elsewhere. One universal app (bundle `io.github.gaurav8936.oneroof.ios`, TARGETED_DEVICE_FAMILY 1,2): on an iPad it shows the iPad shell (`OneRoofPad/`).

- **App Store (prod) release** (ONR-92, ONR-232): one App Store record, 6842314793, for iPhone and iPad. Listing text,
  age rating, privacy and screenshots: `appstore/listing.md`. Steps, after `dev-release.sh` has a VALID TestFlight build:
  1. `python3 appstore-submit.py --build <n> --notes-file release-notes/<v>-app-store.txt --listing appstore/listing.md --web-access yes` (dry run);
  2. the same with `--prepare` (makes the version, sets the text, attaches the build, changes nothing in review);
  3. `python3 asc-screenshots.py list`, and `asc-screenshots.py upload --display-type APP_IPAD_PRO_3GEN_129 --dir <pngs> --submit`
     for a missing or outdated set (iPhone APP_IPHONE_61 / 67, iPad 13" APP_IPAD_PRO_3GEN_129; Apple needs an iPad set);
  4. the same as step 1 with `--submit`. Expect WAITING_FOR_REVIEW; release type stays after approval.
  These writes need an **App Manager** API key (`ONEROOF_ASC_*` in `~/.config/oneroof/sign.env`, set once by the owner
  with `bash asc-manager-key.sh <AuthKey_XXXX.p8>`); the notary key (Developer role) gets HTTP 403 "The API key in use
  does not allow this request" on every App Store write (found 24 Dec 2026, ONR-232).
  The App Store What's New covers everything since the last App Store version (`release-notes/1.5.1-app-store.txt`
  covers 1.4.0 to 1.5.1 for people on 1.2); the other `release-notes/*.txt` are per-TestFlight-build notes.
  On the App Store: 1.0, 1.2 (7 Dec 2026); 1.5.1 submitted 24 Dec 2026 (needs One Roof for Mac 2.2.6, helper 0.23.2).

- Build, upload to TestFlight, and the away-from-home check: `../docs/runbooks/20261204_01_iphone-app-bridge-build-upload-and-away-from-home.md`
- Code: `OneRoofPhone/`
  - `Bridge.swift`: pairing, addresses, HTTP and WebSocket client
  - `LiveTerminal.swift`: the SwiftTerm live terminal
  - `SessionView.swift`, `SessionsView.swift`, `NewSessionView.swift`, `PairView.swift`, `App.swift`
  - `BridgeV5.swift`: the bridge 0.5.0 calls · `ConversationMap.swift`: rail, milestones, steps · `Attach.swift`: images
  - `Commands.swift` + `CleanCommand.swift`: Select mode, clean copy, Run… · `SessionExtras.swift`: question card,
    changes, voice, preview · `Push.swift` + `LiveActivity.swift` + `../OneRoofWidgets/`: alerts and the Live Activity
- Tests on the Mac, no simulator: `bash Tests/run.sh` (the command cleaner)
- What 1.5 adds (needs One Roof for Mac 2.2.6-dev.17+ and helper 0.23.2; 1.5.1 needs dev.19) — ONR-153: **crews from
  the iPhone**. New Session › Crew (Solo · Reviewed · Reviewed + verified · Team), Edit crew (companions by role and
  agent), Subagents (Model or Manual with chosen helpers), started on the picked seat and model by the Mac's app
  (`CrewLogic.swift`, `CrewViews.swift`); a session's ⋯ › Crew and helpers + Agent tree; the list groups Companions ·
  Helpers · Subagents. Design, protocol and how to verify: `../docs/projects/onr-iphone-crew/README.md`. Simulator walk:
  `bash Tests/phone-crew.sh`.
- What 1.1 adds (needs helper 0.9.0) — LAB-2807: keys mode falls back to the relay (`RelayTransport.swift`; Settings ›
  Macs says "Connected: Relay (…)", the list shows "Via relay"), alerts through the relay's alert server with the text
  sealed to this iPhone's key, opened by the Notification Service Extension (`../OneRoofNotify/`: `SealedAlert.swift`
  is also compiled into the app for the shared device key). `project.yml` now has Push, the shared Keychain group
  `$(AppIdentifierPrefix)io.github.gaurav8936.oneroof.shared` and the App Group `group.io.github.gaurav8936.oneroof`,
  and builds with `PUSH_ENABLED`.
- What 1.2 adds (needs helper 0.10.0) — LAB-2828/2829/2830: **Files**. A Files tab (every recent session's files on
  every paired Mac, by day, filter chips, search, a folder's many files folded into one row) and Files in a session's
  ⋯ menu. A tap fetches the file in chunks (`FilesCore.swift`: `FileCache`, 512 KB direct, 192 KB through the relay)
  and opens it in Apple's Quick Look (PDF, Excel, Word, PowerPoint, Keynote, Numbers, CSV, images, video); Share
  sends it on (Slack, Mail, AirDrop). Thumbnails are the Mac's Quick Look pictures. An alert for a file sent with
  `roof-share` (category `FILE`, Settings › Alerts "When an agent sends you a file") opens it; the tab's badge counts
  files sent since you last looked. Settings › Files: what is kept on this iPhone, and a button to remove it. UI:
  `FilesView.swift`.
  Also in 1.2 (needs helper 0.10.1 for the new part) — LAB-2841: **the terminal size follows whoever types.** Opening,
  reading, scrolling and the keyboard no longer squeeze the Mac's terminal: the phone shows the session at the Mac's
  size, fitted to its width (smaller text, 6 pt at least, then a sideways pan; `TerminalFit` in `PolishLogic.swift`,
  `LiveTerminalContainer` in `LiveTerminal.swift`). Typing (keys, paste, quick replies) takes the size; the Mac's next
  keypress or the phone leaving gives it back. With an older helper the phone works as before. Protocol:
  `../bridge/README.md` § 0.10.1.
  - **Owner, signing 1.1 (command-line Xcode has no Apple account here, so it can't sign these):**
    1. `bash ios/archive-with-push.sh` (bumps the build number, generates the project, opens Xcode).
    2. Xcode › target **OneRoofPhone** › Signing & Capabilities: team NP93NS36XB, Automatic. Check that Push
       Notifications, Keychain Sharing (`io.github.gaurav8936.oneroof.shared`) and App Groups
       (`group.io.github.gaurav8936.oneroof`) are listed; if App Groups shows a red mark, press + to register the group.
    3. Target **OneRoofNotify**: same team, Automatic; Keychain Sharing and App Groups with the same two values. Xcode
       registers the App ID `io.github.gaurav8936.oneroof.ios.notify` and its profile on first build.
    4. Product › Archive → Distribute App → App Store Connect. Before submitting: the privacy page live, the export
       compliance answer (`appstore/listing.md` § Export compliance).
- What 0.4.1 changes (needs bridge 0.5.1) — owner, 4 Dec:
  - the map is just the right-edge rail: drag it for a blurred preview of a turn, let go to open the conversation
    itself at that turn (prompts, replies, steps; more loads up and down) — no side or bottom panels (LAB-2684)
  - Compact by default: code blocks, diffs and tool output fold to one line; "Show code" brings them back (LAB-2685)
  - Settings › Look: the Mac's six looks (Sky Studio, Mint Garden, Lavender Dusk, Peach Paper, Daylight, Midnight)
    set the list, rows, accent and terminal (LAB-2686)
- What 0.4.0 adds (needs bridge 0.5.0; with 0.4.0 the new parts stay hidden) — LAB-ONEROOF-IPHONE:
  - smooth live terminal: scroll batched per frame with momentum, one resize per keyboard move, output batched, no
    white after the keyboard goes down, reconnects with the last screen kept (LAB-2676, LAB-2675, LAB-2662)
  - conversation map: a rail on the right (a tick per prompt), swipe in from the left for Milestones, Steps along the
    bottom with a scrubber, a tap opens a step with Run… and Ask about this (LAB-2677)
  - 📎 attach photos, screenshots, files, camera or a pasted image: saved on the Mac, path typed into the session (LAB-2682)
  - ⋯ → Select text: native selection; Copy cleans the text so it runs; Run… in a new terminal or an open one
    (LAB-2679, LAB-2680, LAB-2681)
  - one-tap answers to an agent's question, also Allow/Deny from the alert (LAB-2659); alerts when a session needs you
    or finishes, sent by the Mac (LAB-2658; one-time key: `bash ../bridge/setup-push.sh`); Live Activity (LAB-2660)
  - Changes (diffs), 🎤 voice recognised on the phone, Preview of a dev server, search, the session's Linear issue,
    New session from an issue, several Macs (LAB-2661, 2663, 2666, 2664, 2665, 2667)
- What 0.3.2 brought (needs bridge 0.4.0; an older bridge still works with the old list):
  - two tabs: **Sessions** (agents) and **Terminals** (shells) (LAB-2515)
  - each list is the Mac's own: filter chips All · Need you · Active · Exited; Needs you, Pinned, Active by tier
    (Now · Parked · Shipped), Next, Planned, Exited; rows with the seat badge (C1, C2, CX, AG, >_), caption, stickers and
    project; day-old exited rows behind "N older sessions" (LAB-2514)
  - New session offers the Mac's seats; New terminal starts a shell (LAB-2516)
  - live terminal: a drag scrolls (alternate screen → wheel events or arrow keys, as the Mac's scroll wheel does); a
    keyboard-down button while the keyboard is up; ⋯ → History as text (2000 lines, select and copy) (LAB-2512, LAB-2513)
- Project: `project.yml` (run `xcodegen`). SwiftTerm is pinned to 1.18.0 because 1.19+ adds a build plugin that needs interactive validation.
- Tracker: Linear LAB-2356 (F1) and its sub-issues.

## One Roof for iPad (LAB-ONEROOF-IPAD)

Since v7 (1.3.0, LAB-2877/LAB-2894) the iPad is not a second app or target: the universal **OneRoofPhone** target
compiles `OneRoofPad/` and `App.swift` shows this shell on an iPad (the old iPad-only bundle
`io.github.gaurav8936.oneroof.ipad` is retired). It grows to the whole Mac app one version at a time (plan: `../docs/strategy/20261207_01_one-roof-for-ipad.md`,
project folder `../docs/projects/lab-oneroof-ipad/`). It compiles this folder's model, connection, terminal, files and
look code (everything in `OneRoofPhone/` except `App.swift`, the iPhone's entry point; `AppModel.swift` holds the
shared model) under its own shell: a sidebar shaped like the Mac's rail with its 16 places, Sessions and Inbox in three
columns. v2 adds Home, Projects, Inbox › Loops and Decided, a grid of live terminals, ⌘K and per-window places; those
pages need helper 0.11.0 (`../bridge/README.md` § 0.11.0). Run it in the simulator, paired with this Mac:
`bash pad-sim.sh` (`--stop` when done; on a real iPad: `bash pad-device.sh`; `ROOF_BRIDGE_PORT=3976` pairs with a test helper). Every iOS change builds both
schemes.
