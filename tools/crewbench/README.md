# crewbench — solo agent vs One Roof Crew (ONR-99)

Measures what One Roof's Crew setup (lead + companions + managed subagents, decision
`docs/decisions/20261216_01_crew-lead-companions-subagents.md`) does to the outcome of hard, verifiable coding tasks,
against the old model (one agent, its own subagents, no reviewers, no companions).

- `agents.py` — headless adapters: claude (slot 2, no user hooks), codex, kimi, agy (Antigravity), `oc:<model>`
  (open-weight on Fireworks through OpenCode). Personal API keys are stripped: closed models run on subscriptions.
- `run.py` — one run: task × lead × setup (`solo` · `reviewer` · `crew`) × trial. The companion loop replays One Roof's
  own reviewer prompt, strict verdict file and fix message (ported from `SessionOrchestration.swift`). Every run is
  scored by hidden tests after the lead's first turn and at the end.
- `bin/cb-delegate` — stand-in for `roof session delegate` (managed subagents: allowed agents, enforced cap, own
  worktree per helper).
- `sched.py` — runs a matrix in parallel lanes, restartable (finished runs are skipped).
- `report.py` — tables: by lead/setup, by task, paired vs solo, within-run review lift, overclaim, time, tokens.

Data (task bank with hidden tests, runs, transcripts) lives in `$CREWBENCH_DATA` (default `~/crewbench-data`; see the top of `agents.py` for the other settings) and is
never committed. The report is in `docs/reports/onr-crew-case-study/`.
