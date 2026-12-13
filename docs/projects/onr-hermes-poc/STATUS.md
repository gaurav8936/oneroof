# ONR-HERMES-POC · Status

**Status:** PLANNED · **Date:** 2026-12-13 · **Workstream:** ONR-HERMES-POC

> **One line:** Nothing is built in One Roof yet. The spike's stand-ins (probe, proxy, policy flag) work on this Mac,
> and the plan, milestones and tickets are in place. Next: M1, roofd launches Hermes.

## What is built

| Piece | State | Where |
|---|---|---|
| Hermes install, isolated home, locked config | ✅ from the spike | `labs-data/agent-frameworks/hermes-agent`, `hermes-home` (not in git) |
| ACP client in roofd | ✗ spike stand-in only (`acp_probe.py`) | ONR-14 |
| Clean launch + profile home + small toolset | ✗ (`env -i` proven in the spike launcher) | ONR-14 |
| Capped model gateway | ✗ spike stand-in only (`cap_proxy.py`) | ONR-15 |
| Inbox approval cards + Shell gate | ✗ policy flag only; Shell **not** gated | ONR-16 |
| Errand from the UI, cost + receipts | ✗ | ONR-17 |
| Shell cards for coding sessions (replace `! bash` hand-offs), switchable, timed | ✗ | ONR-20 |
| Owner demo + go/no-go | ✗ | ONR-18 |

## Baseline numbers (from the spike, 12–13 Dec)

| Measure | Value |
|---|---|
| Cold / warm start | 17.7 s / 5.1 s |
| Peak RSS | 270 MB |
| First bootstrap | 386 s, 2.1 GB |
| Errand end to end | 15–20 s |
| Prompt tokens per call | ~13–17k before any work (57 default plugins) |
| Cost, runs 5–6 | $0.343 at a deliberately high $3 / $10 per 1M; cap $2 |

## Log

- **2026-12-13:** Project created by the owner under One Roof. Kickoff (ONR-13): this folder, milestones M0–M4, tickets ONR-14 to ONR-18, first project update.
- **2026-12-13:** Owner: blocked `! bash` hand-offs from any session should be one-tap Shell cards, optional, with no slowdown on the normal path → ONR-20 (M2).

## Next

M1: ONR-14 (roofd launches Hermes) and ONR-15 (gateway), due 15 Dec.
