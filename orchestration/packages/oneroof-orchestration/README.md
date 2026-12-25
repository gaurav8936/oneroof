# oneroof-orchestration

One Roof's orchestration runtime. The Mac app calls its `oneroof-orch` CLI (`review-step`, `review-history`,
`review-resume`, `version`, and the prototype `run` / `resume` / `history` / `demo` commands).

- `oneroof_orch.cli`: the CLI.
- `oneroof_orch.engines`: the live review-loop engines. LangGraph comes from `oneroof-graphs`; the OpenAI Agents
  SDK engine lives here (One Roof only).
- `oneroof_orch.backends`, `oneroof_orch.switcher`: the prototype flow switcher (OpenAI SDK patterns vs LangGraph).
- `oneroof_orch.executors`: run agent turns as roofd sessions, or scripted fakes for tests.

The LangGraph graphs themselves are in `../../libs/oneroof-graphs`, built to drop into Veylan's `agents` workspace.

Tests: `uv run --package oneroof-orchestration pytest packages/oneroof-orchestration/tests -m "not eval and not slow"`
