# Agents that do things, inside One Roof: plan

**Status:** IN PROGRESS (P0–P3 done and in QA, 13 Dec; next Stage 0, LAB-3145) · **Date:** 2026-12-12 · **Workstream:** LAB-AGENT-FRAMEWORKS

> **One line:** One Roof hosts coding agents today. This project adds the general-purpose agents that act in the
> world: OpenClaw, Hermes Agent and the ones the owner calls "Muse" and "Dots". It starts as research and must
> end as working functionality and documentation inside One Roof.

## Why

One Roof already keeps many coding agents in one window, with their questions, costs and loops in one place. A new
kind of agent has grown up beside them. These agents are always on, answer on chat apps, keep memory, run on a
schedule and use the browser and the computer. They have the same problems One Roof solves for coding agents,
only sharper: you can't see what they are doing, what they cost, or what they are about to do for real. One Roof
is the natural place to supervise them.

## Done when

1. **Landscape:** each agent is named precisely (maker, licence, how a host drives it, safety), with sources and
   check dates on every fact.
2. **Architecture + ADR:** a design and a decision record for how One Roof hosts them (session kind, protocol,
   sandbox, approvals, costs, memory, schedules, phone).
3. **Ideation:** a ranked catalogue of what One Roof can offer with them, and the owner's v1 pick.
4. **Spike:** at least one such agent runs as a supervised One Roof session on this Mac, with its questions in the
   Inbox, approvals gated and cost visible.
5. **v1 shipped** in a One Roof release, with a help page and an architecture doc.

## Phases

| Phase | What | Output | Linear |
|---|---|---|---|
| P0 · Landscape | Profile the agents and the standards (ACP, MCP, A2A, Agent Skills) | `01_landscape.md` | LAB-3122, LAB-3123 |
| P1 · Seams + architecture | Where they plug into One Roof today; the design; the ADR | `02_seams.md`, `05_architecture.md`, ADR in `docs/decisions/` | LAB-3124, LAB-3125 |
| P2 · Ideation | Capability catalogue, ranked by impact × effort × safety; owner picks v1 | `03_ideation.md` | LAB-3126 |
| P3 · Spike | One agent as a supervised, sandboxed One Roof session; measured | `04_spike.md` | LAB-3127 |
| P4 · Build in stages | Stage 0 Control plane · 1 Email · 2 Travel · 3 Always on · 4 Second engine (OpenClaw) · 5 Enterprise; each starts when the one before passes (design § 6, ADR `20261212_02`) | code + tests | LAB-3145, LAB-3146, LAB-3141–3144 |
| P4+ · Kimi Hosted Agents | Fit of Moonshot's hosted agents + official plugins (Gmail, Outlook, Slack, Notion …) as engine or hands; go/no-go for Stage 1 | note in this folder | LAB-3158 |
| P5 · Docs + release | Help page, architecture doc, release (batched Mac release rule) | `docs/help/`, `docs/architecture/` | LAB-3128 |

## Ground rules

- **Safety first.** These agents act for real: they send messages, spend money and touch files. Nothing runs
  outside a sandboxed profile with a capped test key until the ADR says how approvals work.
- **No marketplace installs** of third-party skills during research (known malware history; see the landscape).
- **Measure, don't guess** (owner rule): every perf and cost number in the spike is recorded.
- Releases follow the One Roof rules: batched Mac release, Upgrade ≠ Test ≠ Publish.

## Files

- `01_landscape.md`: the agents and the standards
- `02_seams.md`: where they plug into One Roof
- `03_ideation.md`: what we can build, ranked
- `04_spike.md`: the spike run (P3): real errand, deny and allow-once proven, Shell gap
- `05_architecture.md`: the integration design (P1)
