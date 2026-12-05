# One Roof for iPhone: the comparable apps, where we differ, and the roadmap

**Status:** PROPOSAL · **Date:** 2026-12-04 · **Project:** LAB-ONEROOF-IPHONE · **Owner:** gaurav · **Linear:** LAB-2506 · **Read with:** [research seed](20261204_iphone-comparables-research-seed.md), [One Roof on every device](20261202_01_one-roof-on-every-device.md)

> **One line:** a dozen apps already let you steer a Mac's coding agents from an iPhone; One Roof wins by being the only one that sees *every* agent and account already running on your Mac, with your work context, and nothing of ours in between, so the roadmap closes the "phone basics" gap (alerts, approvals, diffs) the local way.

## How this was checked

A research agent checked every product live on 4 Dec 2026 (App Store pages, vendor docs, GitHub). Every source is in the table. Claims marked *vendor* are the vendor's own wording, not tested by us. **Lumzoi Desk** (in the owner's input) could not be found anywhere: no App Store listing, site or repo. It's left out until someone has a link.

## The field

| Product | What it is | How the phone reaches the Mac | Agents | Price | Source |
|---|---|---|---|---|---|
| **Claude Code Remote Control** | `/remote-control` in a running Claude Code session, then open it in the Claude app (Code tab) or claude.ai/code. Can be on for every session via `/config`. | Anthropic's relay | Claude Code only | Pro $20, Max $100/$200 a month; no API-key or free use | code.claude.com/docs/en/remote-control |
| **Codex remote (ChatGPT)** | Codex desktop app → Settings → Connections → Control this Mac; scan a QR code; the ChatGPT iPhone app steers it. Approvals, diffs, screenshots, model switch. | OpenAI's relay | Codex | All ChatGPT plans incl. Free (GA June 2026) | openai.com/blog/work-with-codex-from-anywhere; 9to5mac 2026-05-14 |
| **Happy** (slopus/happy) | Open-source app; start agents with the `happy` wrapper; push alerts, voice (ElevenLabs), diffs. | Its relay (or self-hosted), E2E encrypted *vendor* | Claude Code, Codex, Grok, Antigravity, OpenCode | Free, MIT | github.com/slopus/happy · App Store 6748571505 |
| **Happier** | A fork of Happy: 30+ agents via ACP, worktrees, diff review with inline comments, voice, mid-session agent switch. | Relay, self-hosted relay or Tailscale; AES-256-GCM E2E *vendor* | 30+ incl. Kimi, Gemini, Cursor, Copilot | Free, MIT | github.com/happier-dev/happier · App Store 6758554297 |
| **Omnara** | "AI command center" for agents on your machine. | Its service | Claude Code, Codex, Cursor, Gemini | Free + in-app | App Store 6748426727 |
| **CodeVibe** | Session app for terminal agents. | Relay, AES-256-GCM *vendor* | Claude Code, Gemini CLI, Codex, Antigravity | Free 1 session; $4.99/$9.99 a month | App Store 6756500217 |
| **Forge Remote** | Monitoring and approvals for desktop agents. | Firebase (your own project) | Claude Code, Aider, Codex | Free 1 desktop; Pro $9.99 a month | App Store 6760141378 |
| **TermOnMac** | Mac terminal on the phone, QR pairing, no SSH setup. | Relay of ciphertext *vendor* | Any CLI | Free + in-app | capterra.com/p/10040974 |
| **Termius + Tailscale + tmux** | SSH/mosh into the Mac and attach to a tmux session. | SSH over Tailscale | Any CLI, if started in tmux | Termius Pro about $10 a month | termius.com/pricing · App Store 549039908 |
| **Moshi** / **Blink Shell** | Mosh/SSH terminals tuned for agents (Moshi: on-device Whisper voice). | SSH/mosh | Any CLI | Moshi free + $3.99–14.99 a month; Blink $19.99 | App Store 6757859949, 1594898306 |
| **Jump Desktop** | Screen-shares the Mac's windows. | Jump's Fluid/RDP/VNC | Whatever is on screen | One-time purchase | App Store 364876095 |

They fall into four kinds:

1. **The vendors' own** (Claude, Codex): polished, but each sees only its own agent, through its own cloud.
2. **Wrapper apps** (Happy, Happier, Omnara, CodeVibe, Forge): many agents, but only sessions *started through their wrapper*, and traffic goes through their relay.
3. **Terminals** (Termius, Moshi, Blink, TermOnMac): any agent, but no idea what an agent is: no "needs you", no approvals, and only for sessions started inside tmux or their tool.
4. **Screen sharing** (Jump): everything, but a Mac screen squeezed onto a phone.

## Where One Roof already wins

| | One Roof | Vendors | Wrappers | Terminals | Screen share |
|---|---|---|---|---|---|
| Sees sessions you already started on the Mac, no wrapper, no `/remote-control` | **Yes** (roofd holds every session; the phone is a second viewer) | Only if enabled per session | No | Only inside tmux | Yes |
| Every agent *and every account* (Claude1/Claude2, Codex1, Kimi, Antigravity…) | **Yes**, the Mac's own seats | One each | Many agents, one account each | Yes, as raw shells | Yes |
| Knows "Needs you" / "Working" across all agents | **Yes** (the Mac's status) | Own agent | Yes | No | No |
| Work context: labels, Parked/Shipped, project tag, captions | **Yes** (the same list as the Mac) | No | No | No | No |
| Nothing of the vendor's in between | **Yes** (Tailscale peer-to-peer, or home Wi-Fi) | No | No (unless self-hosted) | Yes | Varies |
| Mac and phone at the same time | **Yes** (viewer role, no take-over) | Yes | Yes | Yes | One screen |
| Free, no subscription | Yes | Needs a paid plan (Claude) | Yes / freemium | Termius paid | Paid |

**The positioning in one line:** *your Mac is the source of truth; the phone is a window onto everything already running there, with your work around it.* Nobody else combines "any agent, any account, already running" with "nothing in between".

## Where we're behind

What every serious competitor has and we don't (as of iPhone 0.3.2):

1. **Push alerts** when a session needs you or finishes. Today you have to open the app.
2. **One-tap approvals.** Today you read the prompt in the terminal and type the key.
3. **Diff review**: see what a session changed before saying yes.
4. **Voice.** Only iOS dictation through the keyboard.
5. **Reconnect that feels instant** after a network switch (mosh-style).
6. **Lock Screen / Live Activity** status.
7. **Dev-server preview** of the app a session is building.
8. **Security beyond the token:** plain HTTP inside Tailscale; no per-device tokens or revoke (already tracked: LAB-2409).

**What we deliberately won't copy:** a relay of our own. The owner chose Tailscale (2 Dec, "don't reinvent the wheel"), and "nothing of ours in between" is the edge. Happier proves people want self-hosting; we're self-hosted by construction.

## Roadmap: the local way

Each item is built so the Mac does the work and nothing new sits in the cloud. Ranked by value ÷ effort. Each one is a Linear issue in **LAB-ONEROOF-IPHONE**.

### M1 · Never miss a question (phone basics, highest value)

| # | Feature | The local way | Effort |
|---|---|---|---|
| R1 · LAB-2658 | **Push alerts: "needs you" and "finished"** | The Mac itself sends to Apple's push service (APNs) with our .p8 key; no server of ours. The bridge registers the phone's device token at pairing. Tap → opens that session. | M |
| R2 · LAB-2659 | **One-tap approvals** | roofd already knows a session needs you; the bridge reads the prompt and returns its choices per agent (Claude 1/2/3, Codex y/n…); the phone shows buttons that send the right keys. Also from the push alert (notification actions). | M |
| R3 · LAB-2660 | **Live Activity + Lock Screen widget** | "2 need you · 5 working" on the Lock Screen and Dynamic Island, updated by the same Mac-sent pushes. | M |

| R14 · LAB-2681 | **Run a command from a session** (owner, 4 Dec) | Pick a command (Select mode, a detected line, or a map step) → run it in a new terminal in the session's folder, or an open one; cleaned so it runs. | S |
| R15 · LAB-2682 | **Attach images and screenshots** (owner, 4 Dec) | The image goes to the Mac's pasted-images folder; its path is typed into the session, as the Mac app does. | S |

**Defects fixed in the same round (owner, 4 Dec):** screen turns white when the keyboard hides (LAB-2675) · jerky movement (LAB-2676) · selecting text is hard (LAB-2679) · copied commands paste broken (LAB-2680).

### M2 · Review and steer

| # | Feature | The local way | Effort |
|---|---|---|---|
| R4 · LAB-2661 | **Changes: diff review per session** | The bridge runs `git diff` in the session's repo on the Mac; the phone shows changed files and hunks, read-only first; "Send to session" for a comment. | M |
| R5 · LAB-2662 | **Instant resume** | Keep the WebSocket's last screen; on reconnect, redraw only what changed (roofd snapshot), so a network switch is invisible. | S |
| R6 · LAB-2663 | **Voice prompt** | On-device speech (iOS Speech framework, no cloud): hold to talk, review, send to the session. | S |
| R13 · LAB-2677 | **Conversation map** (owner, 4 Dec) | Always-on progress rail (a tick per prompt, a dot for now); swipe in for Milestones (vertical) and the Steps of one milestone along the bottom (horizontal, with a scrubber); a tap opens the step. Built on the Mac from the agent's own transcript. Mac version: LAB-2678. | M |
| R7 · LAB-2664 | **Search and history** | Search across sessions' captions and output kept on the Mac. | S |

### M3 · Your Mac, from anywhere: the edge we already have

| # | Feature | The local way | Effort |
|---|---|---|---|
| R8 · LAB-2665 | **Project context on the phone** | Show the Linear issue / project behind a session; start a session from an issue, in its repo, on a chosen seat (the Mac's own launch). | M |
| R9 · LAB-2666 | **Dev-server preview** | The bridge proxies a session's local port over Tailscale; open it in an in-app browser. | M |
| R10 · LAB-2667 | **More than one Mac** | Pair several Macs; one list with a Mac badge per row. | M |
| R11 · LAB-2409 | **Security: HTTPS and per-device tokens** | Folded into LAB-2409: Tailscale HTTPS certificates, one token per phone, revoke from the Mac. | S |
| R12 · LAB-2508 | **First-run without Terminal** | Bridge built into One Roof (LAB-2508), pairing QR shown in the Mac app, Tailscale check in-app. | M |

### Not now

- Android, Apple Watch, iPad (iPad is already a roadmap item, LAB-2365).
- Our own relay (see above).
- Running agents in the cloud (that's LAB-ONEROOF-WEB).

## What it feeds

- **App Store listing (LAB-2505):** lead with "every agent already running on your Mac, nothing in between".
- **Blog (LAB-2507):** the four kinds of app above, and why the local way.
