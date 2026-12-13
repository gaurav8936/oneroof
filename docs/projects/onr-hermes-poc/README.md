# ONR-HERMES-POC · Hermes POC: a do-things agent as a real One Roof session

**Status:** PLANNED (M0 kickoff 2026-12-13) · **Date:** 2026-12-13 · **Project:** ONR-HERMES-POC · **Owner:** Gaurav Narasimhan · **Linear:** [ONR: Hermes POC](https://linear.app/gaurav8936/project/onr-hermes-poc-3990de0a9eed)

> **One line:** Take the Hermes spike that passed on 13 Dec (a probe script stood in for One Roof) and make it real:
> roofd launches Hermes, every action asks in the Inbox, Shell is gated, and cost shows in Cost, all on the owner's Mac.

## Goal

The spike ([`lab-agent-frameworks/04_spike.md`](../lab-agent-frameworks/04_spike.md), LAB-3127) proved Hermes Agent
can run a real errand behind a capped gateway with typed approvals. It used stand-ins: `acp_probe.py` for the ACP
client, `cap_proxy.py` for the gateway, a command-line policy for the Inbox. This POC replaces each stand-in with
One Roof itself and shows it to the owner in an installed build.

- Hermes **must** start from roofd with a clean environment; it **never** sees the owner's shell keys or real model key.
- Every side effect **must** ask first; a shell command **never** runs without a card.
- Spend **must** stay under the $2/day per-profile cap and show per call in Cost.

## Done when

1. roofd starts Hermes over ACP (no probe), clean env, profile home, small toolset. A test proves no owner keys reach it.
2. Model calls go only through the One Roof gateway: cap, model allow-list, own pricing, balance check at start.
3. Permission requests are Inbox cards. Deny → nothing happens; allow once → it happens once; Shell and unknown kinds always ask.
4. The spike errand runs from the One Roof UI, denied and allowed, with time, calls, tokens and $ recorded in [STATUS](STATUS.md).
5. The coding-agent functional suite passes unchanged.
6. The owner has run it from an installed build, and a go/no-go note for Stage 1 (Email, LAB-3146) is in this folder.

## Milestones

| Milestone | Target | What | Exit check | Linear |
|---|---|---|---|---|
| M0 · Kickoff | 13 Dec | This folder, tickets, first update | Docs on `ganarasi/live`, update posted | ONR-13 |
| M1 · Hermes launches from roofd | 15 Dec | ACP client in roofd, clean launch, profile home, small toolset; capped gateway | Handshake + one prompt from roofd; env test green; gateway refuses over-cap and off-list | ONR-14, ONR-15 |
| M2 · Every action asks | 16 Dec | Permission → Inbox card; Shell gated by One Roof. **Shell cards for coding sessions too:** a blocked `! bash <script>` hand-off becomes a one-tap card, and the session carries on by itself | Tests (a)–(d) on ONR-16 green; ONR-20 done-when incl. off = unchanged and four timings recorded | ONR-16, ONR-20 |
| M3 · Errand demo | 17 Dec | Spike errand from the UI, cost + receipts | Two recorded runs in STATUS, functional suite green, in the batched Mac release | ONR-17 |
| M4 · Owner demo + go/no-go | 18 Dec | Owner runs it; note for Stage 1 | `02_go-no-go.md` committed, owner's call on ONR-18 | ONR-18 |

## Scope

In scope: Hermes Agent only, on the owner's Mac, one profile, the spike errand.

Out of scope:

- The general agent catalog, coding-agent migration and receipts framework → **LAB-AGENT-FRAMEWORKS Stage 0 (LAB-3145)**. This POC is the Hermes slice of Stage 0. Shared code lands once and both projects point at it.
- Email, travel, always-on, OpenClaw, enterprise → **LAB-AGENT-FRAMEWORKS Stages 1–5**.
- Public release: the POC rides the batched Mac release (~17:00); no public publish unless the owner picks it.

## Ground rules

- Spike setup stays: isolated `HERMES_HOME`, locked config (`approvals.mode manual`, no update checks, no lazy installs, no hub sync), no marketplace skills.
- Measure, don't guess: every time, RSS, token and $ number goes in STATUS.
- **Optional and not in the way** (owner 13 Dec): every new behaviour is a switch, and off means today's behaviour unchanged. Ordinary tool calls never go through cards; the card path is timed (switch off vs on, request to card, Allow to run).
- One Roof release rules: Mac fixes batched into one release, Upgrade ≠ Test ≠ Publish, release fast path.

## Documents

| Doc | What it holds |
|---|---|
| [STATUS](STATUS.md) | What is built today, measured numbers, next step |
| `01_build-notes.md` (M1–M3) | Decisions made while building |
| `02_go-no-go.md` (M4) | Owner demo result and the Stage 1 recommendation |

Background: [spike](../lab-agent-frameworks/04_spike.md) · [seams](../lab-agent-frameworks/02_seams.md) · design `docs/architecture/20261212_01_agents-that-do-things-hermes-openclaw.md` · ADR `docs/decisions/20261212_02_operator-built-in-stages.md`.

## Open decisions

| Id | Question | Recommended call | Why |
|---|---|---|---|
| D1 | Gate Shell by removing Hermes' terminal toolset, or by routing it through the host? | **Remove it for the POC; host-routed Shell cards in Stage 0 proper.** | Smallest change that makes "never runs unasked" true now; the errand needs no shell (web search + write_file). |
| D2 | Which upstream model for the demo? | **Fireworks DeepSeek V4.1 Flash, as in the spike.** | Proven in runs 5–6; OpenRouter balance was empty. |
| D3 | Own project or fold into LAB-3145? | **Own ONR project, related to LAB-3145.** | The owner created it under One Roof; it gives a demoable checkpoint before the full control plane. |
