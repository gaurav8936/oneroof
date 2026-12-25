# One Roof LangGraph vs Veylan's agents repo: gap report and alignment plan

**Project:** ONR-LANGGRAPH · **Issue:** ONR-190 (step 1) · **Date:** 2026-12-18 · **Status:** all steps done the same day; results in [07_veylan-drop-in-compliance.md](07_veylan-drop-in-compliance.md). File paths below are from before the move to `orchestration/libs/oneroof-graphs/`.

## Goal (owner, 2026-12-18)

Our LangGraph code should follow the patterns of Veylan's `agents` repo, so it can be ported there seamlessly and then
use that repo's practices. We get there in small steps; each step keeps One Roof working and adds to the last.

**Rules for this work:**

- Follow Veylan's *patterns*; never copy Veylan files into One Roof. This report names their files only so a reader
  can find the pattern there.
- Nothing is pushed to Veylan's general repos (`agents`, `veylan-platform-js`, …). A port goes through their own PR
  process, and moving One Roof code into Veylan's repo is the owner's call.

## The reference

Veylan `agents` (Python monorepo, `uv` workspace, Python ≥3.13). The production chat graph is the hand-written `react`
graph in `packages/conversations/src/conversations/agents/react/graph.py` (`build_react_agent`). Other graphs:
`supervisor` (deprecated, still registered), `deliverables/agent/graph.py` (plan → `Send` fan-out → aggregate).
House rules are in that repo's `AGENTS.md`.

`veylan-platform-js` uses `@langchain/langgraph` 1.7.5 (TypeScript) in the connector services; it is a second, smaller
LangGraph user and is not the port target.

Neither repo uses the OpenAI Agents SDK. OpenAI models are called from inside LangGraph through `langchain-openai`.

## What we have

`labs/oneroof/orchestration/` (`oneroof-orchestration`, Python ≥3.11, run with Python 3.13, `langgraph` 1.3.4):

- `engines/langgraph_review.py`: the **live** review-loop decision graph the Mac app calls (`oneroof-orch
  review-step`). Seven rule-based nodes, no model calls; One Roof's visible sessions do the work.
- `backends/langgraph_backend.py`: the fuller backend (review loop with `Send` fan-out to reviewers and an
  `interrupt()` owner gate, objective plan DAG, five factory-recipe patterns). Used by `oneroof-orch run`, not by the
  live loop today.
- `engines/openai_agents_review.py`: the same decisions on the OpenAI Agents SDK, with a rule-based stand-in model.

## Gap list

| # | Area | Veylan pattern | One Roof before step 1 | Step |
|---|---|---|---|---|
| 1 | Graph factory | `build_<name>_agent(checkpointer=None, store=None) -> CompiledStateGraph`, plus a module-level compiled graph | `build_graph()` returned an *uncompiled* graph; compiled inside `step()` | **1 ✓** |
| 2 | Registration | `langgraph.json` registers each graph, `langgraph dev` serves it | none | **1 ✓** |
| 3 | Typed boundaries | `StateGraph(State, input_schema=ChatInput, output_schema=ChatOutput, context_schema=ConversationContext)` | state only | **1 ✓** |
| 4 | Run identity | tenant/run identity in the context (`Runtime[Context]`), not in saved state | not passed | **1 ✓** (`ReviewContext`) |
| 5 | Storage choice | `get_checkpointer(url)`: `memory://` for tests, Postgres for servers, optional encrypted serializer | SQLite saver built inline | **1 ✓** (memory / SQLite / Postgres); encryption → step 2 |
| 6 | Async | `async def` nodes, `ainvoke`/`astream`, `AsyncPostgresSaver` | sync only | 2 |
| 7 | Postgres dependency | `langgraph-checkpoint-postgres`, `psycopg` | not declared | 2 (as an optional extra, so the Mac bundle doesn't grow) |
| 8 | Lint and types | ruff rule set in the root `pyproject.toml` (incl. `ANN`, `S`, `TID252` absolute imports, `PLC0415`), pyright | none | partly 1 (changed files clean); rest 3 |
| 9 | Package layout | `uv` workspace member: `src/<pkg>/`, own `tests/`, `README.md`, scaffolded with `uv init --package` | flat `oneroof_orch/` | 3 |
| 10 | Test conventions | `pytest -m "not eval and not slow"`, `asyncio_mode = "auto"`, markers `eval`/`slow`/`bdd`, one member's tests per run | plain pytest | 3 |
| 11 | Backend graphs | same factory/schema/context shape for every graph | `langgraph_backend.py` closes over `self.executor`; no schemas | 4 |
| 12 | Dependencies of nodes | passed through context or the factory (`build_agent_graph(deps)`) | closures over the backend object | 4 |
| 13 | Model calls | always through `model_gateway.build_chat_model` (one seam; model constants near the top of `graph.py`) | no model calls in graphs | 5 (add our own seam with the same signature before the first model call) |
| 14 | Observability | `observability` lib, LangSmith tracing, tenant-config redaction | `set_tracing_disabled` only | 5 |
| 15 | Owner gate | `interrupt()` / `Command(resume=…)` (and `HumanInTheLoopMiddleware` in the DeepAgent path) | in the backend; the live loop asks the owner through Swift | 6 (needs an owner decision: it changes the Mac app's contract) |
| 16 | Message state | `MessagesState` with custom reducers for turn data | not needed (no chat) | only if a graph becomes conversational |

## Step 1 (built)

- `orchestration/oneroof_orch/checkpoint.py`: `get_checkpointer(url)` for `memory://`, `sqlite:///path` or a bare path
  (what the Mac app passes), and `postgresql://` (if those packages are installed).
- `engines/langgraph_review.py`: `build_review_graph(checkpointer=None, store=None)` returns a compiled graph named
  `review`; `ReviewInput` / `ReviewOutput` / `ReviewContext` schemas; module-level `review`.
- `orchestration/langgraph.json` registers `review`.
- Unchanged on purpose: the CLI (`review-step`, `review-history`, `--checkpoint-db <path>`), the thread id
  (`oneroof:v1:review_loop:<session>:langgraph`) and the saved state keys.

**Evidence:**

- `uv run pytest` in `orchestration/`: 38 passed (31 before + 7 new in `tests/test_veylan_shape.py`), including parity
  with the native Swift rules for every event.
- A copy of the live `review-engines.sqlite` read with the new code: session `F289D4B9` (ONR-176, today) returns its 5
  recorded decisions (start_round, fix, start_round, pass, wait), and one more step appends a 6th. The live file was
  not touched.
- Veylan's ruff rules on the files changed in step 1: clean. On the whole package: 140 findings (48 relative imports,
  25 missing or `Any` annotations, 12 in-function imports, 12 subprocess, the rest complexity), for step 3.

## Next steps

1. **Step 2 · async + Postgres:** async nodes and `ainvoke`; async SQLite and Postgres savers; a `postgres` optional
   extra; optional encrypted serializer. The CLI stays sync (`asyncio.run`).
2. **Step 3 · layout, lint, tests:** `src/` layout, Veylan's ruff + pyright settings, pytest markers and
   `asyncio_mode`; clear the 140 findings.
3. **Step 4 · backend graphs:** `langgraph_backend.py` rebuilt as one factory per flow with schemas, and executors
   passed through context.
4. **Step 5 · model and tracing seams:** our own `build_chat_model` with the gateway's signature, and opt-in tracing.
5. **Step 6 · owner gate in the graph** (owner decision first).
6. **Port rehearsal:** scaffold a throwaway `uv` workspace member in their layout (local only), drop the package in,
   run their lint, pyright and test commands; list what still differs. Nothing pushed.
