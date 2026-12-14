# Agents that do things in One Roof: the conceptual design (the Operator, built in stages)

**Status:** PROPOSED (owner direction 2026-12-12: start from the end state; built in stages, Hermes as the first engine, OpenClaw the second; owner calls in § 8 settled 2026-12-12) · **Date:** 2026-12-12 · **Workstream:** LAB-AGENT-FRAMEWORKS (LAB-3125)

> **One line:** One Roof becomes the place where you run agents that act in the world, not only agents that write
> code. Hermes Agent and OpenClaw run on this Mac as first-class citizens of every place in One Roof: they talk to
> it over ACP, every real-world action they take waits in the Inbox, they spend from a capped key they never see,
> they leave a receipt for everything, and their memory, skills and schedules sit in plain view next to everything
> else. It is built in six stages, each starting only when the one before passes its done-when (§ 6). Hermes
> Agent is the first engine (Stages 0–1 in December); OpenClaw joins as the second engine in Stage 4.

Companion files:
- `docs/projects/lab-agent-frameworks/`: the landscape (`01_landscape.md`), the seams in the code
  (`02_seams.md`), the ranked ideas (`03_ideation.md`) and the spike notes.
- Decision records: `docs/decisions/20261212_01_host-do-things-agents-over-acp.md` (how) and
  `docs/decisions/20261212_02_operator-built-in-stages.md` (stages, browser on, $2/day).
- Spike results: `docs/projects/lab-agent-frameworks/04_spike.md`.

---

## 0. Where this ends up

**The end state:** One Roof's own agent, the **Operator**, that does real work for you: it triages and answers
email, books and changes travel, follows up, and runs on a schedule. Around it sits a **control plane** a company
can trust:

| Control | What it means |
|---|---|
| Scoped identity | Each task gets only the accounts and scopes it needs, through connectors, never your whole browser session |
| Policy | Rules per kind of action (Send, Spend, Account, Files, Shell); unknown kinds always ask |
| Approvals | Typed cards on Mac, iPhone and iPad; timeouts deny; no "allow always" from a phone |
| Budgets | A capped model key held by One Roof; daily cap per profile (default $2/day) |
| Receipts and audit | A receipt for every external action, exportable |
| Memory you control | The agent's memory and skills in plain view, editable and forgettable |
| Enterprise layer (Stage 5) | Single sign-on, role-based policy packs, audit export, team seats |

**Engines, hands and seats.** The engine plans and acts: Hermes Agent first, OpenClaw second, and the Claude Agent
SDK as an option; engines are swappable behind the same plane. **Kimi Hosted Agents** (Moonshot, 20+ official
plugins with end-user OAuth and a token vault, announced 13 Dec) is under evaluation as a hosted engine or a source of
ready-made hands (LAB-3158). The hands are how it touches the world: APIs and MCP
connectors first, browser hands only where a site has no API. Seats are cloud agents One Roof can't host (Meta Muse,
OpenAI dots, Instinct): they appear as remote seats with plan, cost and a link.

**Why not just Claude in Chrome?** A browser extension that reads Gmail is a pair of hands inside your own logged-in
browser: one agent, your full session, approvals inside one tab. One Roof is the control plane around many agents.
Inside it, a browser agent becomes one kind of hand among several, used only where there is no API.

## 1. Why One Roof, and why now

One Roof exists because many agents at once are hard to keep up with. You don't know which one is waiting, what it
costs, what it is about to do, or what broke overnight. Coding agents raised that problem. **Agents that do
things raise it sharper:**

- They act **outside** the repo: they send messages, fill forms, book, buy, and post to chat apps.
- They are **always on**: a gateway daemon, chat channels and cron jobs keep running when you are not looking.
- They **remember**: a memory of you and your work grows in a folder you never open.
- They **install skills**, and in OpenClaw's case skills from a public marketplace with a documented malware history.

In 2026 these agents became mainstream: Hermes Agent (Nous Research, MIT), OpenClaw (open source, the largest
following), and, in the cloud, Meta Muse and OpenAI dots. The two open ones run on a Mac and speak an open
protocol. That is exactly what One Roof is built to supervise.

**The design principle:** the agent keeps doing what it is good at (planning, tools, channels, memory). One Roof
owns the four things an agent should never own on its own:
1. **the decision**: every action with consequences waits for you
2. **the money**: a capped key, held by One Roof
3. **the record**: receipts, traces and memory, readable by you
4. **the boundary**: a clean environment, curated skills and a sandbox

## 2. The two agents

| | Hermes Agent (first engine, Stages 0–3) | OpenClaw (second engine, Stage 4) |
|---|---|---|
| Maker, licence | Nous Research, MIT | Community (ex-Clawdbot/Moltbot); `openclaw/agent-skills` is MIT, core licence to confirm |
| Runtime | Python (own pinned 3.14), Node for tools | Node |
| Host protocol | `hermes acp` (ACP over stdio) | `openclaw acp` (ACP over stdio, bridged to a Gateway session) |
| Always-on part | Gateway daemon: channels + cron (60 s tick) | Gateway (WebSocket, default port 18789): channels + cron |
| Channels | 16+ (Telegram, Discord, Slack, WhatsApp, Signal, Matrix, email …) | 10+ (Telegram, WhatsApp, Discord, Slack, Signal, iMessage, Teams …) |
| Skills | agentskills.io SKILL.md | AgentSkills SKILL.md; **ClawHub marketplace (malware history)** |
| Memory | `HERMES_HOME/memories`, `SOUL.md`, `state.db` | Per-agent memory in its state folder |
| Approvals | `approvals.mode manual`; dangerous commands → ACP permission requests (allow once / session / always / deny; 300 s timeout → deny) | Approval flow through the Gateway and ACP (to map in the Stage 4 spike) |
| Why this order | MIT, no incident, already in our kit (skills sync to `~/.hermes`, guard stand-in, runbook) | Bigger following and more channels, but a supply-chain risk we must wall off first |

Measured on this Mac on 2026-12-12 (spike, LAB-3127):
- **Install:** isolated bootstrap 386 s, 2.1 GB, including its own Python, Node, Chromium and computer-use driver.
- **ACP handshake:** cold start 17.7 s, warm start 5.1 s, peak RSS 270 MB.
- **Defaults:** 57 of 59 plugins on.
- **Environment:** the first run inherited the owner's `OPENAI_API_KEY` and a messaging token. The launcher fix is
  part of this design (§ 4.3).

## 3. The shape of it

```
                 you: Mac · iPhone · iPad (relay)
                          ▲  Inbox cards, receipts, threads
 ┌──────────────────────── One Roof app ────────────────────────────────────────┐
 │ Home · Inbox · Sessions · Projects · Intake · Tools · Factory · Agents · Evals │
 │ Loops · Trace · Resources · Ship · Emulator · QA · Experiments · Learn          │
 └───────────────▲───────────────────────────────────────▲───────────────────────┘
                 │ events, decisions (roofd socket)       │ ledger, receipts, memory reads
 ┌───────────────┴──────────── roofd ────────────────────┴───────────────────────┐
 │ ACP holder (per session)   Resident supervisor (per gateway)   Model gateway  │
 │   JSON-RPC over pipes        keepalive, loopback, health         capped key   │
 │   transcript + receipts      schedules bridge                    ledger       │
 │   approval broker            memory guard                        allow-list   │
 └──────────▲─────────────────────────▲──────────────────────────────▲──────────┘
            │ stdio (ACP)             │ ws://127.0.0.1 (gateway)     │ http://127.0.0.1 (OpenAI-compatible)
     hermes acp / openclaw acp   hermes gateway / openclaw gateway    agent model traffic
            └──── agent home (per profile): config locked · curated skills · memory · sandbox ────┘
```

## 4. The foundation (built once, used by both agents)

### 4.1 Agent catalog: agents become data

Today `AgentKind` is a Swift enum switched on in 15+ files, with a second copy in the phone bridge. Adding two
agents that way costs about 34 edits and keeps the two lists drifting. The catalog replaces the cases with rows:

```yaml
- id: hermes
  name: Hermes Agent
  class: general            # coding | general
  transport: acp            # pty | acp
  launch: [hermes, acp]
  resident: [hermes, gateway]
  home_env: HERMES_HOME
  env_allow: [HOME, USER, LANG, PATH]       # plus the model gateway's two variables
  skills_dir: skills
  memory: [memories/, SOUL.md]
  schedules: cron/
  locked_config: {updates.check: false, approvals.mode: manual, terminal.home_mode: profile,
                  security.allow_lazy_installs: false, skills.hub_sync: false, model_catalog.enabled: false}
  approval_adapter: hermes
- id: openclaw
  name: OpenClaw
  class: general
  transport: acp
  launch: [openclaw, acp, --session, "agent:{agent}:{key}", --token-file, "{home}/gateway.token"]
  resident: [openclaw, gateway, --bind, 127.0.0.1]
  blocked: [clawhub]                        # never offered, never run
  approval_adapter: openclaw
```

The existing coding agents keep `transport: pty` and lose nothing. Swift reads the catalog. The bridge reads the
same file, so the two lists stop drifting.

### 4.2 ACP transport in roofd

A new **ACP holder**: the same one-process-per-session isolation as today's holders, but it speaks JSON-RPC over
pipes instead of owning a PTY.
- **Starts** the agent from the catalog's `launch`, in the agent home, with the clean environment (§ 4.3).
- **Handshakes:** `initialize` (One Roof advertises no fs or terminal capability in v1, so the agent can't use our
  files except through its own sandboxed tools), then `session/new` with One Roof's MCP server attached (§ 4.9).
- **Keeps the transcript** as JSONL next to the session record. That is what Trace, Flashback and the Agents record
  read.
- **Maps** `session/update` (message chunks, `tool_call_update`, plans) to the status engine: *working*, *waiting
  for you*, *done*. These come from the source; nothing is screen-scraped.
- **Survives the app:** like every holder, quitting or upgrading One Roof doesn't stop it. After a reboot, the
  Resume sheet uses `session/load` / `resume` (Hermes advertises both) and comes back in Manual (the 2.1.7 rule).
- **Shows controls:** `configOptions` from `session/new` (Hermes sends approval policy, model and reasoning effort)
  become the session's header menus with no per-agent UI code. One Roof filters them: no "Don't ask" option unless
  the owner set it in Settings.

### 4.3 Clean launch and agent homes

- **Clean environment:** every do-things agent starts with `env -i` plus the catalog's allow-list. Never through a
  login shell, because that is what leaked the owner's keys in the spike.
- **Agent home per profile:** `~/Library/Application Support/One Roof/agents/<agent>/<profile>/`, prepared the
  way hosted sessions are (`ae.hostedsession --prepare`): locked config, curated skills with hashes checked, the
  guard. A profile is "Hermes · Personal" or "Hermes · Ops"; each has its own memory, skills, channels and cap.
- **Install:** One Roof installs each agent into its own runtime folder (Hermes' `run-in-hermes-env` path; npm into
  a private prefix for OpenClaw). No global installer, no rc-file edits, no `~/.local/bin`, no `~/.hermes`.
  Settings › Agents shows the version and runs updates on request only.

### 4.4 Model gateway: the capped key

The hosted-agents supervisor already holds keys for OpenCode and Goose. It grows into a **model gateway** for every
general agent:
- The agent gets `OPENAI_BASE_URL=http://127.0.0.1:<port>/v1` and a throwaway token. The real key (OpenRouter or a
  provider) stays in One Roof.
- **Caps per profile:** per day, per month and per run. Past the cap the gateway answers HTTP 402 with a plain
  sentence ("One Roof spending cap reached: $4.98 of $5.00"), which the agent shows, and the Inbox gets a
  *raise the cap?* card.
- **Costs** are the provider's own per-call cost (OpenRouter `usage.cost`), written to the ledger the hosted path
  already keeps, plus a model allow-list per profile.
- Subscriptions stay as they are for coding agents. General agents always go through the gateway, because they
  run unattended.

### 4.5 Approval broker: every consequence waits in the Inbox

ACP's `session/request_permission` arrives typed. The broker classifies each request into a **DecisionKind**:

| Kind | Examples | Default policy |
|---|---|---|
| **Send** | email, Telegram/WhatsApp/Slack message, post | Always ask; the card shows recipient and full text |
| **Spend** | purchase, booking, subscription | Always ask; amount and merchant on the card; never from a lock-screen action |
| **Account** | change a setting, password, delete, connect an app | Always ask; some kinds are never allowed (like dots: password changes stay human) |
| **Files** | write or delete outside the agent home | Ask; allow for this session possible |
| **Shell** | a terminal command the agent's own safety flagged | Ask; allow for this session possible |
| **Read** | read a page, search, read an inbox | Allowed by profile policy, logged as a receipt |

Rules:
1. **"Allow always" never appears on the phone.** In Hermes it writes a permanent allowlist entry. On the Mac it is
   behind a confirmation.
2. **Timeouts deny.** Hermes already denies after `approvals.timeout`. One Roof shows the card as *expired* and
   lets you re-ask.
3. **Background work reads, foreground work writes** (the dots rule): an unattended run (Loop, cron) may only
   take Read actions without you; every other kind queues for approval.
4. Each card has **Allow · Edit · Deny**: Edit changes the message text or the amount before it goes.
5. Cards reach the iPhone and iPad through the existing Inbox relay, with no new channel needed.

### 4.6 Receipts

Every completed tool call that changed something outside the agent writes a **receipt**: what, to whom or where,
when, which approval (or "allowed by policy"), which profile, and the cost of the turn. Receipts are immutable rows
in the session store. They appear in Trace, Flashback, Home and the Agents record, and can be exported. They
answer "what did my agents do while I slept?" in one list.

### 4.7 Memory viewer

One Roof reads the agent's memory files (Hermes `memories/` and `SOUL.md`; OpenClaw's memory folder) and shows
them as cards: what it knows, when it learned it, from which session. You can search, pin or **forget** an item.
Forgetting edits the file through the agent's own command where one exists, keeps a backup, and writes a receipt.
v1 is read-only; forget comes in v2.

### 4.8 Skills: one curated library

Both agents read SKILL.md. One Roof's kit already syncs its skills into `~/.hermes`. In this design:
- A profile's skills are chosen in Tools › Skills from the **curated library** (the kit plus skills the owner
  adds), with hashes recorded.
- **Marketplaces are off:** `skills.hub_sync false` for Hermes, and for OpenClaw `clawhub` is blocked (not in PATH,
  the catalog's `blocked`, and the guard refuses it).
- A new skill passes **QA** (§ 5, Learn) before it reaches a resident profile.

### 4.9 One Roof as an MCP server

ACP's `session/new` lets the client hand the agent MCP servers. One Roof hands every general agent its own
**`oneroof` MCP server**:
- `ask_owner(question, options)` → Inbox card
- `log_receipt(...)` → receipts, for actions taken outside tool calls
- `spend_status()` → the cap, left today
- `create_work_item(title, body)` → Projects
- `loops_list()`, `loop_run(id)`, and `session_summary(id)`, which is read-only

This is how an agent reaches One Roof without a special adapter per agent.

### 4.10 Resident agents (always on)

The gateway is what makes these agents "always on". It becomes a **resident**, a long-lived process that roofd
supervises:
- **Started and stopped** from Sessions › Residents; restarted on crash with backoff, and memory-guarded like
  holders (warn at 1 GB, stop at 2 GB, tunable per agent).
- **Network:** bound to loopback only, token auth (OpenClaw's gateway token; Hermes' own). Never exposed on the LAN;
  In February 2026 researchers found more than 135,000 OpenClaw instances reachable from the internet (The Register, Bitdefender): that is the reason.
- **Channels** (Telegram, WhatsApp …) are configured in the agent home and shown read-only in v1, with on/off
  switches in v2.
- **One conversation, three doors:** an ACP session can attach to the resident's own session (OpenClaw:
  `openclaw acp --session agent:<id>:<key>`; Hermes' ACP runs as a viewer of its gateway). The thread you have on
  Telegram is the same one you see in One Roof and on the One Roof iPhone app.

### 4.11 Schedules bridge

The agents' own cron jobs (Hermes `cron/`, OpenClaw's Gateway cron) appear **in Loops**, next to One Roof's loops:
next run, last result, cost, pause and resume. One Roof's own loops can also run a general agent for a round
under the gateway's cap. Recurring paid runs, refused today for hosted agents (`LoopEngine.swift:212`), are allowed
for general agents **only under a cap and Read-only by default** (§ 4.5 rule 3).

### 4.12 Sandbox

- **v1:** clean env, agent home, `terminal.home_mode profile`, no fs/terminal capability given over ACP, the model
  gateway, and the guard.
- **v2:** a macOS sandbox profile per agent home (files: the home plus folders the owner grants; network: the model
  gateway plus the agent's allowed hosts), or a separate macOS user for residents. Codex is the only agent with an
  OS sandbox today; this brings one to every general agent.

## 5. Into every place in One Roof

The point of the design: Hermes and OpenClaw aren't a new tab. Every place gains something.

### Work: your desk, today

| Place | What it gains |
|---|---|
| **Home** | A *Residents* strip: which agents are on, what they are doing, spend today against the cap. An overnight digest of receipts: "Hermes sent 3 messages, booked nothing, 2 waiting for you" |
| **Inbox** | Typed cards for Send, Spend, Account, Files and Shell (§ 4.5) with Allow · Edit · Deny, expiry, and a filter by agent. *Raise the cap?* cards |
| **Sessions** | An ACP session kind: a chat pane (not a terminal), the agent's own menus (approval policy, model, effort), plan and tool calls as they happen. A *Residents* group. Fork and resume from the session menu (ACP `fork`, `resume`) |
| **Projects** | Errands as work items: "renew the domain", "find three flights". A ticket can be handed to Hermes like it can to Claude Code. The agent can file a work item through the MCP server (after approval) |

### Build: design and prove a system

| Place | What it gains |
|---|---|
| **Intake** | The gateways' channels (Telegram, WhatsApp, Slack, email) are real intake channels, and Intake's input-safety checks (prompt injection, personal data) run on inbound messages before the agent sees them |
| **Tools** | The curated skills library per profile. One Roof's MCP server and the agent's tool allow-list (Hermes `platform_toolsets.acp`, `disabled_toolsets`). Try a skill in a scratch profile |
| **Factory** | A new role, **Operator**: the comms/ops member of a team. A release recipe ends with "Operator posts the release note to the channel, files the follow-ups", behind approvals. A research recipe uses Hermes as a worker with web and browser tools |
| **Agents** | Rows for Hermes and OpenClaw per profile: signed in, model, cap and spend, work records built from ACP transcripts (same 11 task kinds), and how each does on errands. **Remote seats** for cloud agents (Meta Muse, OpenAI dots): plan, monthly cost and a link, so the whole fleet's cost sits in one place |
| **Evals** | Do-things benchmarks: tool use, web tasks and errands on fake accounts, run headless over ACP. Hermes and OpenClaw against the same tasks, same budget |
| **Train** | Hermes can export trajectories (its `trajectory_compressor`). Opt-in, inside the data boundary, as a dataset for routing or fine-tuning. Later, not v1 |

### Run: operate it and deliver it

| Place | What it gains |
|---|---|
| **Loops** | The agents' cron jobs listed with One Roof's loops (§ 4.11). Loop rounds that run a general agent under the cap. A loop's write actions wait in the Inbox |
| **Trace** | ACP events become spans with no per-agent parser: one mapper for every ACP agent. New **Receipts** tab. The Cost tab gains the model-gateway ledger per agent and profile |
| **Resources** | Gateways, ACP holders and the agents' Chromium and computer-use processes, with memory and CPU. The memory guard covers them |
| **Ship** | A profile (config, skills, SOUL.md, channels, cap) is a package: check it, promote it from a test profile to the resident one, and roll back to the last snapshot |

### Learn: understand and prove the whole system

| Place | What it gains |
|---|---|
| **Emulator** | Recorded do-things runs replayed against fake mail, chat and shop accounts: the whole loop with no real consequence |
| **QA** | Stories and faults specific to these agents: a prompt injection in an inbound email, a malicious skill, the cap reached mid-task, an approval that times out, a gateway that dies at 3 AM, a reboot mid-errand. A profile may not be promoted in Ship until its QA stories pass |
| **Experiments** | Which model per step: the cheapest model that still passes the errand set. Results feed the profile's model allow-list |
| **Learn** | A course card on do-things agents and One Roof's safety model, and this design as reading |

### Around the rail

| Surface | What it gains |
|---|---|
| **iPhone / iPad** | Inbox cards (never "allow always"), a thread with each resident, the Residents strip, receipts |
| **`roof` CLI** | `roof agent ls / start / stop`, `roof errand "<task>" --agent hermes`: a coding session can hand an errand to Hermes and get the result back (an ownership-scoped `roof session` for ACP sessions) |
| **Flashback** | Replays a day of receipts and tool calls: what each agent did, minute by minute |
| **Notifications** | Spend and Send waiting, cap reached, a resident restarted or stopped |
| **Settings › Agents** | Install and update (on request), profiles, cap per profile, approval policy per kind, channels, skills, sandbox (v2) |

## 6. The plan: six stages

Releases follow the One Roof rules: Mac changes batched into one release, Upgrade ≠ Test ≠ Publish, the functional
suite and perf gates on every release. **Each stage starts only when the one before passes its done-when.** Only
Stages 0 and 1 carry dates (December, on Hermes); later stages are dated when they start.

| Stage | When | What ships | Done when |
|---|---|---|---|
| **0 · Control plane** | 14–16 Dec | Agent catalog (coding agents migrated, nothing lost), ACP holder in roofd, clean launch, agent homes, capped model gateway, receipts | The spike's errand runs through roofd, not the probe; the functional suite passes unchanged for every coding agent |
| **1 · Email** | 17–24 Dec | Hermes in Sessions (chat pane, its menus), approval broker + typed Inbox cards (Mac, iPhone, iPad), an email connector, Trace spans + Cost, Agents rows + remote seats, memory viewer (read-only), One Roof MCP server, `roof errand` | A week of one inbox triaged, replies drafted, zero sends without a Send card; QA stories for injection, cap and timeout pass |
| **2 · Travel** | After Stage 1 | Search, hold, then book on a Spend card under a cap; browser hands only where there is no API; Projects errands | A real trip booked inside its budget, with a receipt |
| **3 · Always on** | After Stage 2 | Resident Hermes gateway (keepalive, loopback, memory guard), its cron in Loops, the iPhone thread, Home strip + morning brief | 72 h as a resident: no leaks over the guard, every scheduled write waited for approval, brief matches receipts |
| **4 · Second engine** | After Stage 3 | OpenClaw catalog row, `openclaw acp` sessions, its approval adapter, ClawHub blocked, curated skills only; Evals do-things set (Hermes vs OpenClaw), Experiments per step | The same errands pass on both engines with no change to policy; a ClawHub install attempt is refused and logged |
| **5 · Enterprise** | After Stage 4 | Single sign-on, role-based policy packs, audit export, team seats, Factory Operator role, Ship profile packages, Emulator replays, sandbox profiles, memory forget | A second person runs the Operator under a shared policy |

## 7. What we will not do

- **No marketplace installs**, ever, for resident profiles (ClawHub, Hermes hub).
- **No keys inside agents.** Model keys stay in the gateway; app credentials stay in the agent's own vault,
  connected by the owner.
- **No cloud agents faked as local.** Muse and dots have no API a host can drive (checked 2026-12-12). They are
  remote seats until that changes.
- **No "allow always" from a phone**, and no unattended writes.
- **No gateway on the LAN.** Loopback and tokens only. Remote access goes through One Roof's end-to-end relay.

## 8. Risks and open questions

| Risk | Mitigation | Owner of the call |
|---|---|---|
| Hermes' 2.1 GB, 6-minute install | One-time, in Settings › Agents, with progress; offer `--skip-browser` / `--skip-computer-use` equivalents | Settled (owner, 2026-12-12): browser and computer use **on by default**; the policy still decides when browser hands are used |
| Approval classification misses a consequence | Unknown kinds default to **ask**; QA fault stories; receipts make misses visible | Agent |
| OpenClaw core licence | Confirm before Stage 4 | Agent |
| ACP v1 → v2 changes (`tool_call_update` only, typed permission subjects) | Accept both shapes in the holder; the probe already logs raw frames | Agent |
| Cost of always-on residents | Daily caps per profile; residents sleep when idle (agent's own heartbeat settings) | Settled (owner, 2026-12-12): **$2/day per profile** by default |
| **Shell not gated by the agent** (spike, 13 Dec: Hermes ran `date` and `curl` with no permission request under `approvals.mode manual`) | One Roof gates Shell itself: drop the terminal toolset from the ACP profile or route every command to a Shell card (LAB-3145) | Agent |
| ~13–17k prompt tokens per call from 57 default plugins (spike) | Explicit small toolset per profile (`platform_toolsets.acp`) | Agent |
| Two daemons per agent (gateway + ACP) | Attach ACP to the resident's session (§ 4.10), so there is only one brain per profile | Agent |
