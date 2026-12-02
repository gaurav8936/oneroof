# One Roof on every device: Slack, iPhone and iPad, and the Mac App Store

**Status:** DESIGN DRAFT · **Date:** 2026-12-02 · **Workstream:** CMN-FOCUS-20261207 · **Owner:** gaurav · **Linear:** LAB-2356, LAB-2357, LAB-2358

> **One line:** reach the One Roof running on this Mac from anywhere: fix the Slack bot first (it has seen no message since 21 Oct), build a small iPhone and iPad companion that talks to roofd over a private network, and treat the Mac App Store as a spike, because the App Sandbox blocks what One Roof is for.

## 1. The goal: One Roof reachable from every device

One Roof is where the owner's agents run: Claude Code, Codex, Gemini, Kimi and plain shells, kept alive by roofd on this Mac. Today the owner can only see and steer that work while sitting at the Mac. The goal for this focus window (2–7 Dec) is to keep the Mac as the one place where the work runs, and to give it doors from other devices:

| Door | What it is for | Issue | Priority |
|---|---|---|---|
| **Slack (Cockpit)** | Text a request from the phone; a local Claude turn answers in the thread | LAB-2357 (F2) | High · Day 1 |
| **iPhone and iPad app** | See live sessions, read output, send a message, approve or stop, see what waits for me | LAB-2356 (F1) | **Urgent** · Day 1–3 |
| **Mac App Store** | Install One Roof the normal way, instead of a notarized download | LAB-2358 (F3) | High · Day 2 spike |

What stays the same: **the work runs only on this Mac.** None of the doors moves agents, code or keys off the Mac. They show what is happening and carry small instructions in.

## 2. Today

### 2.1 How One Roof runs

- **The app:** a native Mac app (Swift, AppKit + SwiftUI, macOS 14+, Apple silicon). Built, signed with Developer ID, notarized and released with `_common/scripts/release/oneroof-install.sh` (runbook: [One Roof install](../../../../_common/docs/runbooks/20261022_01_one-roof-install-and-run-the-right-version.md)). Downloaded as a .zip from GitHub Releases; version 2.0.10 today.
- **roofd, the engine underneath:** one daemon plus one *holder* process per session. Every session keeps running when the window closes, the app quits or updates. The daemon speaks **newline-delimited JSON on a local Unix socket** (`roofd.sock`) with these commands: `create · list · info · read · input · signal · close` and `hello`. That list is almost exactly what a phone needs (see § 4.4).
- **Entitlements today:** hardened runtime, one exception for Apple Events (browser tab names). **No App Sandbox.** That is deliberate, and it matters for § 5.
- **Shared code:** `OneRoofCore` (150 Swift files) holds the models (sessions, loops, Linear, decisions, status names). Only 2 of those files import AppKit and 8 start processes, so most of it could compile for iOS as well.

### 2.2 How the Slack door works

```
 phone (Slack app)                     Slack cloud                     this Mac
 ┌──────────────┐  message in bot DM  ┌───────────┐  Socket Mode   ┌──────────────────────────────┐
 │ Cockpit      │ ──────────────────► │  events   │ ─────────────► │ bot_service.py (launchd)     │
 │ workspace    │ ◄────────────────── │           │ ◄───────────── │  owner + channel filter      │
 └──────────────┘   reply in thread   └───────────┘  chat.post     │  → headless Claude turn      │
                                                                   │  → reply in the thread       │
                                                                   └──────────────────────────────┘
```

Design: `_common/docs/projects/20261007_ws-dmbot-01-phone-to-local-claude/README.md`. Runtime: `~/.claude/slack-bot/` (launchd job `com.user.slack-bot`, Python + slack_bolt, Socket Mode). The bot only answers the owner, and only in the one bot DM channel named in `config.json`. Every other message is dropped.

### 2.3 What is broken: first diagnosis (read-only, 2026-12-02 08:45)

| Check | What it shows |
|---|---|
| Is the bot running? | **Yes.** launchd job loaded, one process, up since 29 Nov 17:49 (about 2 days 17 h) |
| Is it connected to Slack? | **Yes, mostly.** Socket Mode reconnects every few hours. There are 193 "broken pipe / SSL bad length" errors over its life, then it always reconnects within seconds. Last reconnect 2 Dec 08:40, healthy |
| Did the last restart go cleanly? | It took 4 minutes on 29 Nov: Slack's `auth.test` timed out and failed with **"certificate verify failed: self-signed certificate"** several times before it worked. Something on the network was intercepting TLS at that moment (Wi-Fi portal, VPN or proxy) |
| When did it last handle a message? | **21 Oct 2026, 18:28.** No "handling" line and not even a "no-wake message ignored" line since. The saved cursor for the bot DM is also 21 Oct |
| Are other Slack clients competing? | No other Socket Mode process on this Mac |

**Reading:** the bot is alive and listening, but **for six weeks not one message from the owner has reached its handler.** Either Slack is not delivering the owner's messages to this app, or the messages arrive and are dropped by the owner/channel filter, which **drops without writing any log line**. That silence is why it looks "pretty much not responsive" rather than broken.

## 3. F2 · Fix the Slack door (LAB-2357, Day 1)

### 3.1 Likely causes, ranked

| # | Cause | Why it fits | How to confirm |
|---|---|---|---|
| 1 | **The owner writes somewhere the bot does not listen.** The bot answers only in its own DM channel. The owner also has a self-DM (used for notifications, `notify-self.sh`), and the Cockpit workspace may now have a newer app or integration added today | The filter drops other channels silently; the cursor stopped exactly when use stopped | Log every dropped event (channel, user, type) for one test message from the phone |
| 2 | **Slack stopped sending DM events to this app.** The `message.im` event subscription or the `im:history` scope was removed, or the app was reinstalled or re-scoped (for example when the new integration went in) | A reinstall changes the bot's DM channel; the bot would still connect but get nothing | Slack app settings: Event Subscriptions and OAuth scopes; `conversations.info` on the configured channel |
| 3 | **Two clients share the same app token.** Slack spreads Socket Mode events across all open connections, so a second client (another machine, an old copy, a cloud runner) would take some or all messages | Would explain "sometimes works, mostly not" | Slack app settings show active Socket Mode connections; none other runs on this Mac |
| 4 | **A turn runs but the reply never posts** (Claude CLI path, timeout, a 429) | Would show "handling" lines with no reply; we see none, so unlikely | Logs after the first test message |
| 5 | **Network interception** (the self-signed certificate on 29 Nov) | Can stall start-up and posting | Repeat on another network; set the system certificate bundle explicitly |

### 3.2 The debug plan (about 1–2 hours)

1. **Make the silence visible:** log every event that reaches `on_message` with its channel, user, subtype and the reason it was dropped (no token or message text in the log).
2. Send three messages from the phone: in the bot DM, in the self-DM, and as a thread reply. See which ones arrive and which filter drops them.
3. Check the Slack app's settings: scopes, event subscriptions, Socket Mode connections, and whether the app was reinstalled today.
4. Fix the cause: update `dm_channel_id`, restore the scope or event, or close the extra connection. Restart through launchd only.
5. **Reset the stale cursor** if needed, so old messages are not replayed.

### 3.3 Done when, and the watchdog

- Three messages from the phone each get a threaded reply within a minute.
- A root-cause gotcha is written to `_common/docs/gotchas/`.
- **A check that tells us next time:** a nightly loop sends a canary message into the bot DM (a fixed text the bot answers without starting Claude) and alerts if there is no reply in 2 minutes. It also alerts if the handled-message cursor is older than the last owner message in that channel. The 92 MB `launchd.err` and the 9 MB logs get rotated.

## 4. F1 · One Roof on iPhone and iPad (LAB-2356, Urgent)

### 4.1 What v1 does (and does not)

v1 is a **remote control with a small screen**, not One Roof on a phone. Same rule as the Slack door: work runs on the Mac.

| In v1 | Not in v1 |
|---|---|
| List live sessions with their status (working · blocked · done), agent and folder | Starting new agents from scratch with custom setups |
| Open a session: read its latest screen as text | A full terminal with keyboard emulation |
| Send a message to a session (`input … --submit`) | Editing code or files |
| Approve, answer a question, or stop (`signal`, `close`) | Running anything on the phone itself |
| "Waiting for me": sessions blocked on a question + the QA count from Linear | Evals, Learn, the blog hub, settings |
| Loop status: last run, failures | Release, ship or deploy buttons |

### 4.2 How the phone reaches the Mac: options

| Option | How it works | Away from home? | Needs a server? | Data leaves the Mac? | Effort | Fit |
|---|---|---|---|---|---|---|
| **A · Same Wi-Fi only** (Bonjour) | The Mac advertises the bridge on the local network; the app finds it | **No** | No | No | Low | Fails the owner's need |
| **B · Private network** (Tailscale or WireGuard) | Mac and phone join one private network; the app talks to the Mac's private address | **Yes** | No (coordination is Tailscale's) | No: encrypted end to end, device to device | Low–medium | **Recommended for v1** |
| **C · Cloud relay** (like the Slack bot) | Mac keeps an outbound connection to a small relay on our cluster; phone talks to the relay | Yes | **Yes**: a relay service, auth, uptime | Yes, through our relay (encrypted) | Medium–high | Later, for people without a VPN app |
| **D · Apple push** (APNs) | Mac → our server → Apple → phone, for alerts only | Yes | Yes (needs the APNs key on a server) | Alert text only | Medium | **Add-on** for "a session needs you", not a transport |

**Recommendation: B for v1, D after.** A private network gives a real connection from anywhere with no server to build or run, and nothing is open on the internet. One install on the Mac and one on each device (Tailscale is not installed on this Mac today). If the owner later wants One Roof's companion for other people, C becomes the product path, and B is still the owner's own fast path. Until push exists, "a session needs you" alerts keep going through Slack (F2), which is one more reason to fix F2 first.

### 4.3 Security model

- **Owner's devices only.** The bridge listens **only on the private-network address**, never on `0.0.0.0` and never on the public internet.
- **Pairing:** the Mac shows a one-time QR code; the phone stores a device key in the iOS Keychain; every request is signed with it. Devices can be revoked from One Roof's Settings.
- **Second lock on the app:** Face ID to open the app.
- **Same gates as Slack:** destructive commands (stop all, close, anything matching the destructive list) ask for a confirmation tap. No secrets, keys or environment variables ever travel to the phone; `read` returns screen text only.
- **Audit:** every phone action goes to One Roof's action log with the device name.

### 4.4 What the Mac needs: a small bridge in front of roofd

roofd already has the right verbs on a local socket, so the bridge is a thin translator, not a new engine:

```
 iPhone / iPad app ── HTTPS + WebSocket over the private network ──► roof-bridge (on this Mac)
                                                                     │  auth: device key + pairing
                                                                     │  allow-list of verbs
                                                                     ▼
                                                    roofd.sock (JSON lines) ──► session holders
                                                    Linear (QA count) · loop state (read-only)
```

| Phone call | roofd verb | Notes |
|---|---|---|
| `GET /sessions` | `list` + `info` | Status, agent, folder, last activity |
| `GET /sessions/:id/screen` | `read <lines>` | Text of the screen; the app polls or listens on a WebSocket |
| `POST /sessions/:id/message` | `input --submit` | The main "do this" action |
| `POST /sessions/:id/stop` | `signal` / `close` | Behind a confirm |
| `GET /waiting` | `list` filtered to blocked + Linear QA count | The phone's home screen |
| `GET /loops` | loop state files | Read-only |

Where it lives: a new small target next to roofd (`roofd bridge`, or a `roof-bridge` binary started by launchd like the daemon), so it keeps working when the app is closed, just as sessions do.

### 4.5 The app itself

- **SwiftUI, one app for iPhone and iPad** (iPad gets a split view: sessions on the left, the screen on the right).
- **Share code with the Mac:** move the parts of `OneRoofCore` that have no AppKit and start no processes (most of the 150 files: status names, session and loop models, Linear types) into a package both apps build. This keeps status words identical everywhere, as the status-name standard requires.
- **Ship path:** TestFlight internal first (owner only), App Store later. Same Apple developer team as One Roof and Agent Air, same App Store Connect API key approach, same release-script pattern as `agentair-ios/scripts/release.sh`.
- **App Review risk (guideline 4.2, minimum functionality):** Agent Air's review checklist already lists it. A companion that only works with a Mac app the reviewer cannot pair with needs a **demo mode** (a recorded sample Mac) and clear review notes. TestFlight internal testing has no review, so this only matters for the public listing.

### 4.6 Done when

On iPhone and iPad, away from home Wi-Fi, the owner opens the app, sees live One Roof sessions on this Mac, and sends one message that a session acts on (seen on the Mac).

## 5. F3 · One Roof on the Mac App Store (LAB-2358, Day 2 spike)

### 5.1 The hard requirement

**Every app on the Mac App Store must use the App Sandbox.** In a sandbox an app can only touch its own container, files the user picks, and the specific powers its entitlements allow. One Roof today runs with no sandbox, on purpose.

### 5.2 What the sandbox breaks in One Roof

| One Roof feature | Why the sandbox blocks it | Severity |
|---|---|---|
| Starting agent CLIs (claude, codex, gemini, kimi) and shells | A sandboxed app's child processes inherit its sandbox; the CLIs then cannot read `~/.claude`, `~/.codex`, their own configs or keys, or run tools | **Breaks the core** |
| roofd as a launchd daemon with its own Unix socket outside the container | A sandboxed app cannot install a launch agent that runs unsandboxed, except through a separately approved login item/helper | **Breaks the core** |
| Reading and writing `~/Projects`, git, worktrees | Only folders the user picks (security-scoped bookmarks); every tool the agent runs would also need access | Severe |
| Finding installed CLIs and the accounts they are signed in to | Reading other apps' config folders is blocked | Severe |
| Hooks (`claude-hook.sh`, guard scripts), skill sync into agent homes | Writing into other tools' folders is blocked | Severe |
| Local model via Homebrew's llama-server on 127.0.0.1 | Network client entitlement allows it; starting it does not | Medium |
| Apple Events for browser tab names | Needs a temporary-exception entitlement, which App Review often rejects | Low |

### 5.3 Options

| Option | What ships on the App Store | Pros | Cons |
|---|---|---|---|
| **(a) Sandboxed "One Roof" + a helper the user installs** | A sandboxed front end; the unsandboxed engine (roofd + CLIs) comes from the website or Homebrew, and the app talks to it over a socket | One App Store listing, discoverable, automatic updates for the front end | Two installs; App Review may reject an app that only works with a separately downloaded helper; weeks of work |
| **(b) Keep the notarized download as the full app; list nothing on the Mac App Store (yet)** | Nothing new | Zero risk; today's app is already signed, notarized and free | No App Store presence for the Mac |
| **(c) The iPhone/iPad companion is the App Store presence** | F1's app on the iOS App Store, pointing Mac users to the notarized download | Uses the work we are doing anyway; no sandbox fight on the Mac | Mac users still download from GitHub |
| (d) TestFlight for Mac | A Mac build through TestFlight | Lets testers install through Apple | TestFlight for Mac also requires the sandbox, so it has the same problems as (a) |

**Recommendation:** for this window, **(b) + (c)**. The Mac app stays the notarized download, and the App Store presence comes from the iPhone and iPad companion (F1). Run the Day 2 spike only to **prove or kill (a)**: build a sandboxed shell that does one thing (lists roofd sessions through the helper socket) and read the current App Review rules on helper tools. Record the outcome as a decision. If (a) looks viable, it becomes a later release project, not part of Monday.

### 5.4 Done when

The path is chosen and recorded as a decision (ADR in `docs/decisions/`), the App Store Connect app record exists for whichever app is going to the store first, and either a build is uploaded or there is a dated reason why not yet.

## 6. How F1, F2 and F3 share work

| Shared piece | Used by | Note |
|---|---|---|
| **The Apple developer team and App Store Connect** | F1, F3 (and Agent Air's iOS app already) | Same team, same API-key way of uploading, same review checklist habits |
| **One bridge in front of roofd** | F1 now; the Slack bot later | The Slack bot could call the same verbs instead of starting a whole Claude turn for "what is running?" |
| **One security model** | F1, F2 | Owner only, allow-listed verbs, destructive confirm, everything logged |
| **One review lesson** | F1, F3 | "Works only with something the reviewer can't see" is the shared App Review risk; solve it once with a demo mode |
| **Shared Swift core** | Mac app, iPhone/iPad app | Same status words and models everywhere |

## 7. Three-day plan

| Milestone | F2 · Slack | F1 · iPhone and iPad | F3 · Mac App Store |
|---|---|---|---|
| **Day 1 · Wed 2 Dec** | Diagnose, fix, three test messages answered; gotcha written | Design locked (this doc → decisions on transport and pairing); Tailscale on Mac + phone; bridge spike: `GET /sessions` from the phone | none |
| **Day 2 · Thu 3 Dec** | Canary watchdog loop on | Bridge with the six calls + pairing; SwiftUI shell: Sessions list, Session screen, Send | Sandbox spike: prove or kill option (a); decision recorded |
| **Day 3 · Fri 4 Dec** | none | Waiting-for-me home, stop with confirm, iPad split view; signed TestFlight build on both devices | App Store Connect record for the first store app |
| **Ready for Monday 7 Dec** | Working from the phone | **Demo: from the phone, away from home Wi-Fi, see sessions and send a message a session acts on** | Decision presented: (b)+(c) now, (a) later or never |

## 8. Risks

| Risk | Effect | Mitigation |
|---|---|---|
| Bridge exposed beyond the private network | Anyone could drive agents on this Mac | Bind to the private-network interface only; device keys; a test that fails if the port answers on any other interface |
| A command from the phone does damage | Lost work | Allow-listed verbs, destructive confirm, no shell from the phone, action log |
| Tailscale not acceptable long term (third-party account) | Need a different path | Bridge is transport-agnostic; a WireGuard setup or relay (option C) can replace it later |
| App Review rejects the companion (4.2) | No public listing | TestFlight first; demo mode + review notes before any public submit |
| Mac sleeps | Phone sees nothing | Show "Mac asleep since …"; document the energy setting; later a Wake-on-LAN-style nudge |
| F2 root cause is on Slack's side (app config) | Owner action needed in Slack settings | Ask early on Day 1, with the exact screen to check |
| Three goals in three days | Slip | F2 first (small), F1 has priority, F3 is a spike only |

## 9. Open questions for the owner

1. **Where do you type to the bot?** In the bot's own DM, in your self-DM, or in a new app added today? (Decides cause #1 vs #2 in § 3.1.)
2. **Is Tailscale (a free personal account) acceptable** for the phone-to-Mac link, or must it be self-hosted (WireGuard) or a relay we run?
3. **v1 actions:** is "list, read, send a message, approve/stop, waiting-for-me, loops" the right small set? Anything missing that you do from Slack today?
4. **Mac App Store:** is the iOS companion on the App Store plus the notarized Mac download enough for now (option b + c), or is a Mac App Store listing itself the goal (option a, weeks of work)?
5. **Name:** "One Roof" on iPhone too, or a separate name for the companion (e.g. "One Roof Remote")?

## 10. Links

- Focus project: [CMN-FOCUS-20261207 · Focus: ready for Monday 7 Dec](https://linear.app/gaurav8936/project/cmn-focus-20261207-focus-ready-for-monday-7-dec-a085650d7445)
- F1 · [LAB-2356](https://linear.app/gaurav8936/issue/LAB-2356) iPhone and iPad companion
- F2 · [LAB-2357](https://linear.app/gaurav8936/issue/LAB-2357) Slack / Cockpit bot
- F3 · [LAB-2358](https://linear.app/gaurav8936/issue/LAB-2358) Mac App Store
- roofd design: `tools/public/roofd/README.md` and `app/roofd/`
- Slack bot design: `_common/docs/projects/20261007_ws-dmbot-01-phone-to-local-claude/README.md`
- Agent Air iOS (same Apple team, release script, review checklist): `agentair/agentair-docs/projects/zib-agentair-ios/`
- One Roof install and release runbook: `_common/docs/runbooks/20261022_01_one-roof-install-and-run-the-right-version.md`

## Owner decisions (2026-12-02)

- **Two apps, built in parallel:**
  1. **The One Roof Mac app itself on the App Store** (F3, LAB-2358). This is the goal, not just a spike: kicked off 2026-12-02, Urgent. The sandbox audit is step 1 and decides how (sandboxed build, helper, entitlements), not whether.
  2. **A second, separate iPhone and iPad app** (F1, LAB-2356): much smaller than the Mac app; it only lets the owner **see what is happening in a session and keep interacting with it**.
- **Don't reinvent the wheel:** use existing tools where they fit, e.g. **Tailscale** for the phone → Mac link.
- **Still open:** where the owner types to the Slack bot (F2, LAB-2357).
