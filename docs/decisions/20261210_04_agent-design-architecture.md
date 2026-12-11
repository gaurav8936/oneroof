# Decision: the agent design architecture (roles, contracts, DAG runner, packs, staging, tiers, adjudicator)

**Date:** 2026-12-10 · **Status:** decided by the agent-design lane, owner review pending (LAB-2966) · **Issues:**
LAB-2966–2973 · **Design:** `docs/architecture/agent-design/01_agent-design.md`

## Decisions

| # | Decision | Why |
|---|---|---|
| AD1 | Five role kinds: orchestrator (always code), planner, worker, adjudicator, person. Kinds are **derived** from a recipe role's `by`, `task_type` and name; no new recipe key. | Every existing system recipe gets an architecture with no file change; nothing that works today moves. |
| AD2 | Contracts are the recipe's stage ports (types `label`, `fields`, `record`, `document`, `scope`, `result`, `request`) checked on every step, inputs and outputs. `document` accepts text or an object; `record` anything but null. | The ports already exist and are wired; the playbook arrives as an object and the cover note as text, so the looser shapes match the shipped example. |
| AD3 | A worker whose input is a planner's `scope` output fans out, one subagent per item, joined in order. | The planner/worker split becomes visible and parallel without a new key; the Proposal desk's writer is the first case. |
| AD4 | The DAG runner keeps a **virtual clock**; the emulator walks the case once and the runner replays its answers per step. | Deterministic runs and tests; the emulator stays the single place code parts and recordings run. Running the emulator itself side by side is a follow-up. |
| AD5 | Model timings on the emulator come from a **nominal latency model** (base + output tokens / throughput per tier), labelled in the app and the run manifest. | The recordings carry no latency; inventing per-step timings is worse than a stated model. |
| AD6 | Cost is in **price-index units** by catalogue cost tier, never dollars. | No provider price is quoted from memory; the index is enough to compare tiers. |
| AD7 | The tier ladder: code and cache hits on L1, low cost-tier models on L2, medium/high models and people on L3. A broken contract retries one tier up within the step's retry budget. On the emulator the L3 retry replays the recorded stand-in and says so. | The escalation-ladder archetype, applied to calls; the label keeps the replay honest. |
| AD8 | Tool calls are written through a small `ToolCallSink` protocol: `calls.jsonl` in the run folder, and `SpanToolCallSink` onto LAB-2996's span store (`execute_tool` spans with `oneroof.tool.tier`) once it landed on the live branch. | Lanes ran in parallel; the protocol kept the two apart until the span API existed. |
| AD9 | The adjudicator is code rules in a fixed order (code checks, disagreement, floor, high stakes, accept); a model judge is one input (the rubric scores), never the decider. Every decision is logged with its rule and evidence. | Auditable, deterministic, and testable on seeded cases; matches "code checks first, then a rubric". |
| AD10 | Seeded-disagreement labels are written by the lane and say so; agreement with the owner is a follow-up. | Done-when asks for the owner's agreement; the lane cannot supply it. |
| AD11 | Studio placement: **Agents › Architecture** (roles, contracts, live DAG) and **Factory › Agent run** (run, timeline, escalations, adjudicator, packs, staging, insights). Both are new tabs; no existing tab changes. Factory edits are confined to one tab case in `V2StudioPlaces.swift`. | Factory.swift and the Factory place are shared with two other lanes. |
| AD12 | Run folders live under One Roof's data folder: `agent-design-runs/<project>/<run>/`; the pack cache per project beside them. | Next to `emulator-state/` and `factory-runs/`, never inside a project folder (reference projects are read-only). |
