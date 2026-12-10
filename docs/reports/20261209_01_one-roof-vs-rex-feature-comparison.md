# One Roof (Mac) vs Superlogical Rex: feature comparison and what to bring over

**Status:** Draft for owner review · **Date:** 2026-12-09 · **Workstream:** LAB-ONEROOF-STUDIO

> **One line:** Rex is a terminal and session manager whose sessions survive restarts and can be driven from any device or by any agent; One Roof already covers most of that layer and far more above it, so the gain is about ten specific features, led by a `roof` control CLI that agents can use and agent-conversation resume after a restart.

Sources: all 39 pages of the Rex docs (superlogical.com/rex/docs, read 2026-12-09 via llms.txt) plus the product page, changelog and the 3 Dec "available to everyone" post. One Roof 2.1.6 (ganarasi/live `90af2dd5`), the One Roof functionality inventory (RUN-25), `CHANGELOG.md` and the source. The fetched Rex pages are Superlogical's content and are kept out of this public repo; read them at superlogical.com/rex/docs.

---

## 1. What Rex is (correction: not a browser)

- A native terminal (libghostty, by the Ghostty team) joined to a multiplexer like tmux. Sessions live on a long-running **Rex Server** (local, a Linux/FreeBSD/Windows box, or shared), so they survive client and server restarts.
- Clients: Mac (1.0, 3 Dec 2026), iPhone/iPad (1.0), Windows (alpha), and the `rex` CLI. Linux client and Android are planned.
- **No AI inside.** Outside agents (Claude Code, Codex, OpenCode, Pi, Gemini, Copilot, Crush) run in Rex terminals and drive Rex through the same CLI and API people use.
- Free, no account, no telemetry. Pricing: "free and always will be"; how it will make money is not announced.

**Why it matters for One Roof:** both are libghostty terminals whose sessions outlive the app (Rex Server ≈ roofd) and that you can reach from a phone (Rex pairing relays ≈ roof-relay). Rex goes deep on the **terminal/session layer**: scripting, resume, remote hosts. One Roof goes broad **above** it: Inbox, Linear, loops, studio, evals. They overlap on the bottom layer, not on product intent.

---

## 2. Side by side

Legend: ✅ has it · ◐ partial · ✗ missing

| Area | Rex | One Roof (Mac 2.1.6) | Gap for One Roof |
|---|---|---|---|
| Terminal engine | libghostty | libghostty (Ghostty 1.3.1) | none |
| Sessions outlive the app | ✅ Rex Server | ✅ roofd (one holder per session) | none |
| Scrollback | ~64 MiB per terminal | 8 MB headless VT per session | small: raise the cap |
| **Restore after a full restart (server/Mac reboot)** | ✅ layout + labels back; programs resume through trust rules | ◐ roofd survives app quit/update; after a reboot, sessions don't come back with their agent conversation | **yes** |
| **Agent conversation resume** | ✅ Claude (hook), Pi; rules for Codex, Gemini, OpenCode, Copilot, Crush; flags kept or dropped by rule | ◐ "resume a Claude conversation" in the New session sheet, by hand | **yes** |
| **Control CLI agents can call** | ✅ `rex` on every PATH, `REX_BLOCK` context; new/run/split/send/send-key/capture/wait/kill/focus/events, `--json`, exit codes | ◐ `roofd issue` (Linear updates via Inbox), `roof swarm`/`check`/`trials`; no per-session control CLI | **yes, the biggest gap** |
| Agents start, watch and message other agents | ✅ any host | ◐ Factory recipes + `roof swarm` (structured); no ad-hoc "open a pane, run X, wait, read" | yes (falls out of the CLI) |
| Self-describing API | ✅ `rex api list/describe/call`, ~80 methods, JSON Schema | ✗ (bridge HTTP API exists for phones, not described or offered to agents) | yes |
| Event stream | ✅ `rex events --json`, `rex.on`: ports_changed, url_clicked, bell, child_exited, pwd_changed, program_status_changed … | ◐ internal (StatusEngine, CommitWatch, port polling for Viewer); not exposed | yes |
| Agent status | ✅ OSC 7501 Program Status Protocol (open spec: idle/working/done/blocked kind=permission/question/auth, progress %) | ✅ heuristic StatusEngine + EndOfTurn + OSC 9/777 | medium: read OSC 7501 as a precise signal |
| Activity view (working / waiting on you / done) | ✅ | ✅ Inbox P0–P2 + session groups, far richer | none (One Roof ahead) |
| Teach agents the tool | ✅ `rex skill setup` installs a skill + session-start hook for Claude and Codex | ◐ `roof sync-skills`, kit hooks; no skill that teaches the roof session CLI (there is no CLI yet) | yes (with the CLI) |
| Scripting / config | ✅ one `init.lua`: bindings, key sequences (tmux prefix), key modes, custom actions in the palette, `rex.ui.input/pick` prompts on every device | ◐ shortcuts editable in Settings; loops are zsh checks; no user script or custom palette actions | medium |
| Remote hosts (sessions on other machines) | ✅ SSH, built-in Tailscale, shared and login servers, `rex server install ssh://host` | ✗ sessions run on this Mac only | large, strategic (overlaps Runbay) |
| Port forwarding / open in browser | ✅ `rex open` (BROWSER=rex-open), auto-forward localhost, OAuth callback ports, `forward open` to a block's dev server | ◐ Viewer finds a session's ports and printed URLs (Mac); iPad/iPhone via Mac proxy on LAN/Tailscale only (relay = 409) | medium: OAuth callback + relay path (LAB-2893) |
| `rex cp` file copy over the connection | ✅ | ◐ roof-share (file to phone) | low |
| Undo close | ✅ panes/windows/sessions, up to 600 s | ✅ ⇧⌘T reopen | none |
| Navigate back/forward across tabs and sessions | ✅ ⌥⌘[ ⌥⌘] | ◐ ⌘[ ⌘] previous/next session | small |
| Jump to previous/next prompt | ✅ ⌘↑ ⌘↓ | ✗ | small, cheap |
| Vim copy mode | ✅ | ✗ | small |
| Quick Terminal (drop-down over any app, hidden from screen share) | ✅ | ✗ | small–medium |
| Go to Anything / Go to Directory / Insert Path / Quick Look | ✅ | ◐ ⌘K/⌘P palette, ⇧⌘S find, composer `@file` + images | small |
| Floating panes / layers | ✅ | ✗ (splits, Grid/Wall, pop-out windows) | low |
| Themes | 41 + import Ghostty/iTerm themes | 8 Looks, per-panel | low: theme import |
| Universal clipboard across devices | ✅ text + images | ✗ | iPad/iPhone scope, out of this focus |
| Device policy / MDM lockdown | ✅ | ✗ | low for a solo owner |
| Privacy statement listing every endpoint | ✅ | ◐ README "Safe by default" | low, cheap |
| Inbox approvals (risk-scored, never auto-approve) | ✗ | ✅ | One Roof only |
| Linear, Objectives (plan → approve → run steps) | ✗ | ✅ | One Roof only |
| Loops (check-first, ledger, harvest) | ✗ (only Lua timers/events) | ✅ | One Roof only |
| Studio (Intake, Factory, Agents, Evals, Train, Ship, Emulator, Trials) | ✗ | ✅ | One Roof only |
| Files editor, Changes/diff review, Subagents trace, captions | ✗ | ✅ | One Roof only |
| Built-in Viewer (browser in the session) | ✗ (opens your browser) | ✅ | One Roof only |
| Seats (several accounts per agent), hosted open-weight agents, Resources + memory guard, Learn | ✗ | ✅ | One Roof only |

---

## 3. What to bring into One Roof, ranked

Ranked by value to the owner's daily Mac use × how well it fits One Roof's rules (no auto-approve, no new dependencies, nothing ships un-asked). Size: S < 1 day, M 1–3 days, L a week or more.

| # | Feature | Why | How in One Roof | Size |
|---|---|---|---|---|
| 1 | **`roof session` control CLI for agents** | Rex's core idea: an agent opens a pane, starts the dev server, waits until it is ready, reads the failing tests, then closes what it opened. One Roof's agents can't do this today | Add `ROOF_SESSION` to every roofd session; `roof session new/split/run/send/capture/wait/kill/ls --json` over the existing roofd socket. Anything that writes into *another* person-owned session goes through the Inbox | L |
| 2 | **Agent conversation resume after a restart or reboot** | After a Mac reboot today the owner rebuilds sessions by hand | roofd saves `{agent, repo, cwd, conversation id, flags}` per session; on start it offers "Resume N sessions" (Claude `--resume <uuid>`, Codex `resume <uuid>`, Gemini/OpenCode where supported). Keep Rex's safety rules: never resume as root, drop risky flags, never resume twice, and **never keep `--dangerously-skip-permissions` without asking** | M |
| 3 | **Read OSC 7501 Program Status** | An open protocol gives exact working/blocked-on-permission/question/done states, plus progress, instead of guessing from screen text | StatusEngine reads OSC 7501 when a program sends it, otherwise falls back to today's heuristics; blocked kind=permission feeds the Inbox | S–M |
| 4 | **Event stream** (`roof events --json`) | Lets loops and scripts react to ports opening, URL clicks, a process exiting or a status change, instead of polling | Expose what StatusEngine, Viewer port polling and CommitWatch already know; loops can use an event as a trigger | M |
| 5 | **Install the roof skill for agents** | Rex's `rex skill setup` teaches each agent the CLI and tells it which session it is in, saving tokens | One more skill in the kit plus a session-start hook line ("you are in One Roof session X"); `roof sync-skills` already ships skills | S (after #1) |
| 6 | **Self-describing API** (`roof api list/describe`) | Agents learn the API on their own, without docs in context | JSON Schema for each roofd/bridge method | M |
| 7 | **OAuth callback + `BROWSER` hook** | `npm run dev` / `gh auth login` sign-ins land in the session's Viewer automatically; groundwork for the Viewer away from home | Set `BROWSER=roof-open` in sessions → open in the Viewer; same code path helps LAB-2893 | S–M |
| 8 | **Terminal ergonomics batch** | Cheap daily wins | Jump to prompt (⌘↑/⌘↓ via OSC 133 marks), vim copy mode, back/forward across sessions, Quick Terminal drop-down (hidden from screen share), raise scrollback toward 64 MiB, import Ghostty/iTerm themes | S each |
| 9 | **Custom palette actions** | The owner's own scripts appear in ⌘K and get a shortcut | A `~/.config/oneroof/actions/` folder of scripts with a small header; no Lua (no new dependency) | M |
| 10 | **Remote hosts** | Sessions on a Linux box or cloud sandbox show beside the Mac ones | Strategic; overlaps Runbay (cloud sandboxes, runbayd). Decide whether One Roof or Runbay owns this before building | L |

**Don't bring over:** Lua as the config language (it would be a new dependency, against `app/CLAUDE.md`); shared/login multi-user servers and MDM device policy (solo owner today); Rex's anonymous-access listener; universal clipboard and the iOS key bar (iPad/iPhone, outside this Mac focus).

**One Roof's lead to protect:** everything above the terminal (Inbox approvals, Objectives, Linear, loops, studio, Viewer, seats) is absent from Rex. Rex's own docs call a "unified priority inbox" and push-to-mobile for status "planned", so One Roof is ahead there today.

---

## 4. Suggested next step

Owner picks from §3. Suggested first slice: **#3 (OSC 7501) + #2 (resume) + #8 (ergonomics)**, all Mac-only and inside one release batch, then **#1 + #5** as the next project milestone ("Agents drive One Roof"). Each picked item becomes a LAB-ONEROOF-STUDIO issue with a done-when.

## 5. Open checks before building

- Confirm what roofd does after a full Mac reboot today (do sessions come back as shells, or not at all?). The inventory says it survives app quit/update; reboot behaviour is not stated.
- Check whether any agent already sends OSC 7501 (Rex says Claude Code resumes through *Rex's hook*, not a native OSC report, so native support may be thin).
- Rex's Program Resume Protocol (OSC 7577) is an open spec; adopting it would let programs tell One Roof how to resume them. Worth a spike after #2.
