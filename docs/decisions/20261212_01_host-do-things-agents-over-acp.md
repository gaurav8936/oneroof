# Host agents that do things over ACP, Hermes first, OpenClaw next

**Status:** ACCEPTED (owner, 2026-12-12: "Agreed to all"; Hermes in December, OpenClaw next) · **Order and dates superseded by** `20261212_02_operator-built-in-stages.md` (same day) · **Date:** 2026-12-12 · **Workstream:** LAB-AGENT-FRAMEWORKS (LAB-3125)

> **One line:** One Roof hosts general-purpose agents as ACP clients in roofd, with a clean environment, a capped
> model gateway, typed approvals in the Inbox and receipts. Hermes Agent ships in December, OpenClaw in January,
> and cloud-only agents (Meta Muse, OpenAI dots) become remote seats.

## Context

The owner wants agents that act in the world inside One Roof. The landscape (`docs/projects/lab-agent-frameworks/01_landscape.md`):
- Hermes Agent and OpenClaw run locally and both speak ACP over stdio.
- Muse and dots have no host API.

One Roof today hosts coding agents through a PTY and screen-scraping (`02_seams.md`).

## Options

1. **PTY + screen-scraping**, like coding agents. Rejected: these agents' approvals and chat-style output don't fit
   keystroke menus, and every agent needs its own matchers.
2. **Drive the gateways' own WebSocket APIs.** Rejected as the primary path: a different protocol per agent. Kept
   for residents' health and channels only.
3. **ACP client in roofd (chosen).** One protocol for both agents (and later the coding agents): typed updates,
   typed permission requests, session resume and fork, host-supplied MCP servers.

## Decision

- An **ACP holder** in roofd, one process per session, like PTY holders.
- An **agent catalog** (data) replaces the `AgentKind` enum switches. Coding agents keep `transport: pty`.
- A **clean launch**: `env -i` plus an allow-list, never a login shell.
- **Agent homes** per profile with locked config.
- A **model gateway** (grown from the hosted supervisor): the agent never holds a key, and caps apply per profile.
- An **approval broker**: ACP permission requests become typed Inbox kinds (Send, Spend, Account, Files, Shell).
  Unknown kinds always ask, timeouts deny, and there is no "allow always" from a phone. Unattended runs may only
  read.
- **Receipts** for every external action, and One Roof's own **MCP server** handed to every session.
- **Residents**: gateways kept alive by roofd on loopback with token auth. Their schedules are shown in Loops.
- **Order:** Hermes Agent first (MIT, no incident, already in the kit), then OpenClaw on the same foundation with
  ClawHub blocked.
- **Cloud agents:** remote seats in Agents (plan, cost, link), no hosting.

## Consequences

- One Roof gains a second session transport; the functional suite must cover both.
- Hermes costs 2.1 GB and about 6.5 minutes to install (spike): Settings › Agents installs on request, with progress.
- Recurring paid runs become possible for general agents, but only under a cap and read-only by default. This
  changes the hosted rule at `LoopEngine.swift:212` for this class only.
- Full design: `docs/architecture/20261212_01_agents-that-do-things-hermes-openclaw.md`.
