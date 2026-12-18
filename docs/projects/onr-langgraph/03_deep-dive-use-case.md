# LangGraph Deep-Dive Use Case & Multi-SDK Switcher (`ONR-126`)

**Status:** Built & Verified · **Date:** 2026-12-17 · **Workstream:** ONR-LANGGRAPH

> **One line:** One Roof's three live orchestration flows (Lead + Crew Review Loop, Objectives DAG, and all 5 Factory Recipe patterns) now run behind a pluggable `OrchestrationSwitcher` (`openai_sdk` ↔ `langgraph`) over a shared `SessionExecutor` seam, verified by 20/20 parity and crash-recovery tests.

> **Update 2026-12-17 · three-way switch ([00](00_three-way-engine-switch.md)).** Read this doc as a description of the **Python prototype** only. Two corrections:
> 1. **`openai_sdk` here is not the OpenAI Agents SDK.** `backends/openai_backend.py` is a hand-written Python copy of One Roof's native Swift behavior and calls no SDK. It will be renamed to a native-parity reference, and a real `openai-agents` engine will be added.
> 2. **The app's flows do not run through the switcher yet.** The Mac app still runs every flow on its native Swift engine; the Phase 1 picker is saved but not wired to any flow. The engine switch is now three-way: **native Swift (default)**, **OpenAI Agents SDK** and **LangGraph**.

## 1. What was built

Location: `orchestration/` in `labs/oneroof` (`oneroof-orchestration` Python package, Python 3.12, `langgraph 1.3.4`, `langgraph-checkpoint-sqlite 3.2.0`, `pydantic 2.14.4`).

| Module | Role |
|---|---|
| `oneroof_orch/contract.py` | SDK-neutral Pydantic models mirroring Swift `SessionOrchestration`, `CrewSetup`, `Objective`, `AgentRecipe`, plus `SDKBackend` (`openai_sdk` \| `langgraph` today; becomes `openai_agents` \| `langgraph`, with native kept in Swift) and `SessionExecutor` protocol. |
| `oneroof_orch/executors.py` | `RoofdSessionExecutor` (runs visible child sessions via `roof session run/wait/capture/kill`, preserving flat-rate subscription seats) and `ScriptedExecutor` (deterministic test/demo double). |
| `oneroof_orch/backends/openai_backend.py` | OpenAI Agents SDK–modeled backend (`Runner` loop, sequential output-guardrail reviewers, serialized paused `RunState` for Inbox resume). |
| `oneroof_orch/backends/langgraph_backend.py` | Real LangGraph `StateGraph` backend: `Send()` parallel fan-out, commutative `merge_verdicts` reducer, `Annotated[bool, operator.or_]` failure channel, `interrupt()` + `Command(resume=...)` Inbox gate on `SqliteSaver`, Objectives DAG compiler, all 5 Factory Recipe compilers, and `inspect_history()` checkpoint reader. |
| `oneroof_orch/switcher.py` | `OrchestrationSwitcher` + `resolve_backend()` (`ONEROOF_ORCHESTRATION_SDK=langgraph\|openai_sdk`, `switch_to()`). |
| `oneroof_orch/cli.py` | CLI bridge (`oneroof-orch demo\|run\|resume\|history`) callable from Swift `OneRoofCore` or localhost deployments. |
| `tests/test_switcher_and_langgraph.py` | 20 pytest cases covering backend parity, crash-restart resume, round-cap escalation, stale-diff rejection, duplicate-resume safety, commutative reducers, Objectives DAG + seat rotation, and all 5 Factory patterns. |

## 2. The concrete deep-dive use case

**Scenario:** A lead coding agent (`claude`) implements retry backoff for a webhook dispatcher. Two independent cross-family companions (`codex` as Reviewer, `agy` as Security) inspect every diff in parallel.

- **Round 1 (`sha-r1-a1b2`):** `codex` returns `FINDINGS` (missing `429 Retry-After` unit test); `agy` returns `PASS`. `decide` merges both verdicts through `merge_verdicts`, sees unresolved findings with rounds remaining (`1 < 3`), and routes back along the conditional edge to `coder`.
- **Round 2 (`sha-r2-c3d4`):** `claude` addresses the finding. Both `codex` and `agy` return `PASS`. `decide` routes to `inbox_gate`.
- **Durable Interrupt & Simulated Crash:** `inbox_gate` calls `interrupt(gate_payload)`. `SqliteSaver` persists checkpoint `step 6` (`status: waiting_inbox`, `diff_fingerprint: sha-r2-c3d4`). The process/switcher instance is discarded and rebuilt from the same SQLite file.
- **Verified Resume:** The owner clicks Approve in Inbox (`Command(resume=...)`). `inbox_gate` re-validates that the workspace's live diff fingerprint still equals `sha-r2-c3d4`, writes `step 7` (`status: approved`), and reaches `END`. A second click fails closed without re-running any agent.

## 3. Graph topology & Pregel supersteps

```text
START ──► coder ──► Send("review_worker", codex) ──┐
            ▲       Send("review_worker", agy)   ──┼──► decide ──(all PASS)──► inbox_gate (interrupt) ──► END
            │                                      │       │
            └──────────(FINDINGS & round < max)────┘       └──(FINDINGS & round == max)──► inbox_gate (needs_decision)
```

## 4. Verification proof (run 2026-12-17)

```bash
cd orchestration
uv sync --python /opt/homebrew/opt/python@3.12/bin/python3.12
uv run pytest -v          # 20 passed in 0.22s (0 warnings)
uv run oneroof-orch demo  # verified side-by-side openai_sdk & langgraph JSON traces + 9 SQLite checkpoints
```

**Live engineering lesson captured during testing:** On the first test run, LangGraph immediately threw `InvalidUpdateError` on `fanOutMerge` and `twoAnswersJudge` because parallel branches wrote to `failed: bool` in the same Pregel superstep without a reducer. Changing `failed` to `Annotated[bool, operator.or_]` resolved both cleanly—demonstrating why explicit state schemas and reducers catch concurrency bugs at the graph boundary instead of letting them corrupt state silently.
