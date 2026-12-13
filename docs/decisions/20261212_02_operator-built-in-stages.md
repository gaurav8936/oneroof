# The Operator is built in six stages; Hermes first engine, OpenClaw second; browser on, $2/day cap

**Status:** ACCEPTED (owner, 2026-12-12: "yes to all") · **Date:** 2026-12-12 · **Workstream:** LAB-AGENT-FRAMEWORKS (LAB-3125)
**Supersedes in part:** `20261212_01_host-do-things-agents-over-acp.md` (its dated order "Hermes in December,
OpenClaw in January"). Its technical decision (ACP holder, catalog, clean launch, gateway, approval broker,
receipts, residents, remote seats) stands.

> **One line:** We plan from the end state (One Roof's own Operator that handles email and travel under an
> enterprise-grade control plane), not from a calendar per framework. Six stages, each gated by its done-when.

## Context

After reading the first drafts, the owner asked not to frame the plan as "OpenClaw in January" but to start from
what we are trying to accomplish, explain how this differs from a browser extension such as Claude in Chrome, and
make it enterprise-focused. The design doc's two open owner calls (browser use by default, default cap) were
answered the same day.

## Decision

- **Plan by stages, not by framework:** 0 Control plane (14–16 Dec) · 1 Email (17–24 Dec) · 2 Travel · 3 Always on
  · 4 Second engine (OpenClaw) · 5 Enterprise. Each stage starts when the previous one passes; only 0 and 1 are dated.
- **Engines are swappable:** Hermes Agent is the first engine; OpenClaw joins in Stage 4 to prove the swap; the
  Claude Agent SDK stays an option.
- **Hands:** API/MCP connectors first; browser hands only where there is no API.
- **Browser and computer use are on by default** in a new profile (owner). The policy and approval cards still
  decide each use.
- **Default daily cap: $2/day per profile** (owner), enforced by the model gateway.

## Consequences

- The design doc § 0, § 6 and § 8 are rewritten to match; the blog series (Agents That Do Things) uses the same stages.
- Linear issues are opened per stage, with Stages 2–5 in a later milestone until the previous stage passes.
- Hermes' full install (2.1 GB, with Chromium and the computer-use driver) is the default; a slim install stays
  available in Settings › Agents.
- Full design: `docs/architecture/20261212_01_agents-that-do-things-hermes-openclaw.md`.
