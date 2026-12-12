# Where a do-things agent plugs into One Roof

**Status:** DRAFT · **Date:** 2026-12-12 · **Workstream:** LAB-AGENT-FRAMEWORKS (P1 · Seams + architecture, LAB-3124)

> **One line:** One Roof was built for coding agents in terminals: a hard-coded agent list, screen-scraped
> questions, and work only inside ~/Projects. Hosting an always-on agent touches eight seams. The hosted-agents
> path (OpenCode and Goose) has already solved half of them.

Paths are relative to the repo root. `Core/` = `app/Sources/OneRoofCore/`, `roofd/` = `app/roofd/Sources/roofd/`.
Read-only map made from the code on 2026-12-12 (base `da200d53`).

## How a session works today

1. **Launch:** `AppModel.launch` → `Core/LaunchPlan.swift` (enforces rule zero: only inside ~/Projects) →
   `Core/RoofdRuntime.swift:314` builds argv: `zsh -l -i -c "<cli> <args>; exec zsh -l -i"`, or the supervisor for
   hosted agents.
2. **Hold:** roofd `create` (`roofd/Daemon.swift:154`) spawns one holder per session. The holder runs `forkpty`
   (`roofd/Holder.swift:155-190`) and sets `ONEROOF_SESSION`, `ONEROOF_ROOFD`, `ONEROOF_AGENT` and `BROWSER=roof-open`.
3. **Status:** `Core/StatusEngine.swift` uses the strongest signal available:
   1. OSC 7501 (Codex, Kimi, Antigravity)
   2. Claude hooks via `roofd report claude` (`roofd/main.swift:60`)
   3. screen-scraping (`Core/Decisions.swift`)
   4. output timers
4. **Questions:** status `blocked` → `DecisionMatcher` reads the prompt off the screen → `InboxBlock`
   (`Core/Inbox.swift`). Answers are keystrokes sent back through roofd.
5. **Cost:** `Core/Router.swift` (Claude status-line JSON, Codex logs). For hosted agents, a reservation ledger
   (`Core/HostedConnections.swift:433-470`).

## The hosted-agents path is the template

`docs/architecture/20261030_hosted-coding-agents.md` (OpenCode and Goose on a hosted model) already does the hard
parts a do-things agent needs:
- a **private home** for the agent, prepared by the kit (`ae.hostedsession --prepare`), with skills and guards
  installed and hashes checked
- a **supervisor** that holds the API key: the agent gets a loopback bearer token, never the real key
- **per-session and shared spend ceilings** (reservation ledger)
- **recurring paid runs refused**: `roofd/LoopEngine.swift:212` allows only one manual round for hosted loops

## The eight seams

| # | Seam | Where | Today | What a do-things agent needs |
|---|---|---|---|---|
| 1 | **Agent list** | `Core/Session.swift:4` `enum AgentKind` + 15 Swift files that switch on it + a Python copy in `bridge/roof_bridge.py:82` | Hard-coded cases | A data-driven **agent catalog** (JSON: cli, home env var, transport `pty`/`acp`, class `coding`/`general`, permission flags, badge) so adding Hermes or OpenClaw is a row, not 17 edits |
| 2 | **Launch** | `LaunchPlan.swift`, `RoofdRuntime.swift:314`, `Holder.swift` | PTY + login shell, cwd inside ~/Projects | A **stdio transport** (ACP over pipes, no PTY) and an **agent home** outside any repo (cwd = One Roof's agent-home folder, still under rule zero's spirit: One Roof decides where) |
| 3 | **Status** | `StatusEngine.swift`, `ProgramStatus.swift`, `roofd report` | Signals from terminals | Map ACP `session/update` (message chunks, `tool_call_update`, plan) onto status: working, blocked, done. New states for residents: **sleeping**, **scheduled**, **messaging** |
| 4 | **Inbox + Decisions** | `Decisions.swift:189`, `Inbox.swift` | Screen-scraped menus, keystroke answers | ACP `session/request_permission` → a **typed Decision** (title, subject, options) → answer as JSON. New `DecisionKind`s: **send a message**, **spend money**, **act on an account** |
| 5 | **Cost** | `Router.swift`, `AgentRegistry.swift`, `HostedConnections.swift` | Coding-seat quotas; hosted ledger | Reuse the hosted supervisor + ledger: the agent's model traffic goes through One Roof's loopback proxy with a hard cap |
| 6 | **Telemetry** | `Telemetry/TranscriptSpans.swift` (Claude, Codex, Kimi) | Transcript parsers | ACP events are already structured: one generic ACP → span mapper covers every ACP agent |
| 7 | **Orchestration** | `Objectives.swift` (`PlanStep`), `routing.json`, `LoopEngine`, `Scheduler.swift`, `Factory.swift` | Coding kinds only; hosted recurring runs refused | New routing kinds (errand, research, comms). The agent's own cron jobs **shown in Loops** (read-only first). Recurring paid runs allowed only under a cap |
| 8 | **Safety + kit** | `bin/roof:99-125`, `guard/guard-exec.sh`, `tools/sync-skills.sh`, `PermissionMode.swift`, `MemoryWatchdog.swift` | Guards for coding CLIs; no OS sandbox | A sandbox profile per agent home (file and network), curated skills only (ClawHub blocked), a read-only **memory viewer** (`~/.hermes/memories`), and egress approval for messages and purchases |

## Already in place

- **Skills sync** already includes `~/.hermes` (`tools/sync-skills.sh`), and both agents read SKILL.md.
- **The guard stand-in** names Hermes (`guard/guard-exec.sh:2`), and `docs/runbooks/adding-an-agent.md` has a
  Hermes section.
- **The kit matrix** has a Hermes column (`docs/architecture/oneroof-kit.md:16-36`).
- **The Agents rail placeholder** "HERMES, OPENCLAW, MUSE" is in the roadmap
  (`labs-docs/projects/lab-oneroof-enhancements/20261119_01_…md:23`).

## Not in place

- No ACP, no A2A, and no MCP **server**. One Roof only reads MCP configs today (`Core/Tools/MCPImport.swift`).
- No OS-level sandbox for any agent except Codex's own.
- No chat channels into One Roof (Telegram, WhatsApp). Slack appears only as a loop-ledger outcome.
