# ONR-HERMES-POC · Status

**Status:** BUILT, owner's live run done (2026-12-22), go/no-go (ONR-18) open · **Date:** 2026-12-13, updated 2026-12-23 · **Workstream:** ONR-HERMES-POC

> **One line:** Built and tested: `roof hermes` starts Hermes as a One Roof session (badge HM) through a capped
> gateway, with no terminal tool; every permission is an Inbox card (Mac, iPhone, iPad); any agent can send a Shell
> card with `roof ask` (Settings › Permissions › Shell cards, off by default). Next: the owner's live run (M3, M4).

## What is built

| Piece | State | Where |
|---|---|---|
| Hermes install, runtime | ✅ (shared by every profile) | the profile's `install_dir` and `runtime_dir` |
| ACP client in One Roof | ✅ | `tools/acp_host/acp.py`, `host.py` (ONR-14) |
| Clean launch, profile home, small toolset, no terminal | ✅ real Hermes offered 7 tools, no terminal | `tools/acp_host/launch.py` (ONR-14) |
| Capped model gateway | ✅ cap, allow-list, pricing, ledger, balance check | `tools/acp_host/gateway.py` (ONR-15) |
| Inbox approval cards (typed, roofd queue) + phone | ✅ | `roofd ask`, Holder, EngineHub, Inbox, bridge (ONR-16) |
| Shell cards for coding sessions, switchable | ✅ off by default | `roof ask --script`, Settings › Permissions (ONR-20) |
| Errand from the UI, cost + receipts | ✅ owner's live run 2026-12-22 (QA) | `roof hermes` in One Roof (ONR-17) |
| Owner demo + go/no-go | ✗ | ONR-18 |

Detail, decisions and measurements: [01 · Build notes](01_build-notes.md). Help page: `docs/help/28_hermes-and-cards.md`.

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
- **2026-12-13:** Built M1, M2 and ONR-20 (owner: "build it all the way through"); tests green (Python 16, Swift cards 11, OneRoofCore 2,531).
- **2026-12-13:** Owner: blocked `! bash` hand-offs from any session should be one-tap Shell cards, optional, with no slowdown on the normal path → ONR-20 (M2).

## Measured (13 Dec, mock model)

Warm start 3.2 s (spike 5.1 s) · first start of a new profile 133 s · 7 tools, no terminal · system prompt ~21.6k
characters (spike 13–17k tokens per call). Owner-run numbers (real model, card timings, iPhone) are added after the
live run.

## Measured (22 Dec, owner's live run, real model)

Errand: SFO → SEA nonstop flights, out Thu 7 Jan 2027 evening, back Sun 10 Jan 2027 morning. Folder
`<data folder>/agent-frameworks/errands/20261222_sfo-sea-flights/`.

| Run | Model | Calls | Tokens in / out | Cost | Result |
|---|---|---|---|---|---|
| 1 | DeepSeek on Fireworks | 15 | 575,274 / 27,430 | $2.00 at the $3/$10 placeholder prices (cap hit) | stopped at the cap; Google Flights pages cached |
| 2 | Claude Haiku 5.5 (Anthropic API, OpenAI-compatible endpoint, $0.10/$0.50 per 1M) | 4 | 64,409 total | $0.0078, 74.8 s | `flights.md` written after a Files card (Allow once, 27.1 s) |

Run 2 reused run 1's saved results instead of searching again (the old files were still in the folder). Airline
sites (alaskaair.com, delta.com, united.com) timed out or returned 404; Google Flights worked.

## Log (continued)

- **2026-12-22:** Owner's live run. Fixes on the way: uv Python 3.14 reinstalled; broken bundled node moved aside;
  key_file moved off the retired admin credentials file (now personal Bitwarden via `secret file`); default profile switched
  to Claude Haiku 5.5 with a $10/day cap (Anthropic's terms do not allow the Claude subscription for third-party agents,
  so it uses an API key). Backups: `profile.json.bak-20261222`, `profile.json.bak-fireworks`.
- **2026-12-22/23:** `roof hermes` said "unknown command hermes" in One Roof terminals: ONR-121 put roofd's own `roof`
  first on PATH and it had no `hermes` verb. Fixed in `RoofCommand.swift` (28de8d9a, tests pass), installed as
  2.2.6-dev.31+28de8d9a, pushed to live.

## Next

1. Owner runs plain `roof hermes` in a new One Roof terminal (ONR-17 QA); move old `flights*.md` aside first for a fresh search.
2. ONR-18 go/no-go.
3. ONR-219: real Fireworks prices in the backup profile; reinstall uv-managed Python 3.12.
