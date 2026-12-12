# What One Roof can do with agents that do things

**Status:** PROPOSAL, owner picks v1 · **Date:** 2026-12-12 · **Workstream:** LAB-AGENT-FRAMEWORKS (P2 · Ideation, LAB-3126)

> **One line:** One Roof already makes coding agents safe to run many at once. Do it for agents that act in the
> world: host them over ACP, put every real-world action through the Inbox, cap their spend, share curated
> skills, keep a receipt of everything they did, and let you see and edit what they remember.

Based on `01_landscape.md` (what exists) and `02_seams.md` (where it plugs in).

## The idea in one picture

```
                    ┌──────────────────────── One Roof (Mac) ─────────────────────────┐
  you (Mac, iPhone) │  Inbox: "Hermes wants to email Sam: …"  [Allow] [Edit] [Deny]   │
        ▲           │  Receipts · Memory · Loops (its cron) · Cost cap                │
        │ relay     │        ▲ typed permission          ▲ events / usage             │
        └───────────│  roofd holder ── ACP (JSON-RPC, stdio) ── hermes acp / openclaw acp
                    │        │                                    │
                    │  capped key proxy (hosted supervisor) ◀── model calls         │
                    │  sandboxed agent home: curated SKILL.md skills, no ClawHub      │
                    └──────────────────────────────────────────────────────────────────┘
  cloud agents (Muse, dots, Manus): remote seats: card, cost, link; dots' Slack posts watched
```

## Catalogue

Scores are 1–5. **I** = impact for the owner. **E** = ease (5 = small). **S** = safety (5 = no new risk).
Rank = I × E × S.

| # | Idea | What you'd see in One Roof | I | E | S | Rank |
|---|---|---|---|---|---|---|
| 1 | **Curated shared skills** | The kit's skills work in Hermes and OpenClaw as they are (both read SKILL.md). One Roof installs only reviewed skills into the agent's home; ClawHub is blocked | 4 | 5 | 5 | 100 |
| 2 | **Capped keys** | The agent never sees your API key: model calls go through One Roof's loopback proxy (the hosted supervisor) with a daily and monthly cap | 4 | 4 | 5 | 80 |
| 3 | **Receipts (action log)** | A timeline of every real-world action: message sent, form filled, purchase, file touched. Each has what, to whom, why, which approval and cost | 4 | 4 | 5 | 80 |
| 4 | **Approvals for real-world actions** | ACP permission requests become typed Inbox cards: *send a message*, *spend money*, *act on an account*, *touch files*. Answer them on the Mac or the iPhone | 5 | 3 | 5 | 75 |
| 5 | **Memory viewer** | What the agent knows about you (`~/.hermes/memories`, OpenClaw's memory files): read it, search it, forget one item | 4 | 4 | 4 | 64 |
| 6 | **ACP session kind** | Hermes (then OpenClaw) as a normal One Roof session: chat pane, status, questions in the Inbox, no screen-scraping | 5 | 3 | 4 | 60 |
| 7 | **Remote seats for cloud agents** | Muse, dots and Manus as cards in Agents: plan, monthly cost, open link; dots' Slack posts shown in context | 2 | 5 | 5 | 50 |
| 8 | **ACP for the coding agents too** | Claude Code, Codex, Gemini and Goose over ACP instead of screen-scraping: exact questions, exact tool calls | 5 | 2 | 5 | 50 |
| 9 | **One Roof as an MCP server** | Any agent can call One Roof: ask the owner, log a receipt, read the loop ledger, check the cap | 4 | 3 | 4 | 48 |
| 10 | **Its cron jobs in Loops** | Hermes and OpenClaw scheduled jobs listed with One Roof's own loops: next run, last result, cost, pause | 4 | 3 | 4 | 48 |
| 11 | **Agent thread on iPhone** | Talk to your resident agent from One Roof for iPhone through the relay, not Telegram | 4 | 3 | 4 | 48 |
| 12 | **Resident agents** | An always-on agent (its gateway) kept running by roofd: start, stop, health, memory and CPU, restart on crash, its channels listed | 5 | 3 | 3 | 45 |
| 13 | **Sandbox profiles** | Each agent home gets a file and network allow-list (macOS sandbox profile or a separate user). It's what makes 12 safe | 4 | 2 | 5 | 40 |
| 14 | **Errands from a coding session** | Claude Code hands an errand to Hermes ("email the beta list", "book the room") via `roof` or MCP, and the result comes back to the session | 4 | 3 | 3 | 36 |
| 15 | **Operator role in Factory** | Teams get a comms/ops member: it posts the release note, files the ticket, replies to the customer, all behind approvals | 3 | 3 | 4 | 36 |
| 16 | **Agent catalog** | Agents become a JSON catalog, not a Swift enum. Enabler: adding OpenClaw is one row | 3 | 2 | 5 | 30 |
| 17 | **Trials for do-things agents** | Replay errands against fake accounts in a sandbox and score them before the agent may do them for real | 3 | 2 | 5 | 30 |
| 18 | **Chat-channel approvals** | Approve from Telegram or WhatsApp where the agent already talks to you | 3 | 3 | 3 | 27 |

## Proposed cut

**v1: "Hermes under One Roof's roof"** (one release, about 1–2 weeks of agent time):
- 16 (the minimal version: an `acp` transport and a Hermes row)
- 6 (ACP session kind)
- 4 (typed approvals, which also reach the iPhone through the existing Inbox relay)
- 2 (capped keys)
- 1 (curated skills)
- 3 (receipts)
- 5 (memory viewer, read-only)

The result: you can run a do-things agent on this Mac, see and approve everything it does, cap what it spends, and
keep a record.

**v2: "always on":**
- 12 (resident agents) with 13 (sandbox profiles)
- 10 (cron in Loops)
- OpenClaw as the second row
- 9 (MCP server)
- 11 (iPhone thread)

**v3: "one roof for every agent":**
- 8 (ACP for coding agents)
- 14 (errands)
- 15 (operator role)
- 7 (remote seats)
- 17 (Trials)
- 18 (channel approvals)

## Why Hermes before OpenClaw

1. **Licence and risk:** Hermes is MIT and has no marketplace incident; OpenClaw's skill marketplace has a
   documented malware history.
2. **Already started:** the kit already syncs skills into `~/.hermes`, the guard names Hermes, and the runbook has
   a Hermes section.
3. **OpenClaw is cheap to add next:** both speak ACP, so it becomes a catalog row once v1 works.

## Questions for the owner

1. **v1 cut:** take the proposed v1, or move something in or out (e.g. resident agents into v1)?
2. **Spike agent:** Hermes first (recommended) or OpenClaw first?
3. **Spike budget:** a capped test key. Recommended: OpenRouter, $5 cap, cheap model.
4. **Cloud agents:** do you use Muse or dots yourself? If yes, remote seats (7) move up.
