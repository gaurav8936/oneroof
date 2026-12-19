# One Roof LangGraph: Veylan drop-in compliance report

**Project:** ONR-LANGGRAPH · **Issues:** ONR-191 … ONR-196 · **Date:** 2026-12-18 · **Status:** built and verified
locally; not pushed

> **One line:** One Roof's LangGraph code is now the `oneroof-graphs` library, built to Veylan's `agents`
> conventions. Dropped into a local copy of that repo it locks without changing any Veylan version, and passes their
> test command, their ruff and their pyright on their own locked `langgraph` 1.2.1.

Follows the plan in [06_veylan-alignment-gap-report.md](06_veylan-alignment-gap-report.md) (owner, 2026-12-18:
"align 100% … it's a drop-in … execute all of them in sequence").

## What changed

`labs/oneroof/orchestration/` is now a `uv` workspace shaped like Veylan's:

```
orchestration/
  pyproject.toml                      workspace root (members: packages/*, libs/*)
  libs/oneroof-graphs/                the portable LangGraph library (drops into Veylan's libs/)
    src/oneroof_graphs/{checkpoint, contract, flow_common}.py
    src/oneroof_graphs/{review_decision, review_loop, objective_plan, factory_recipe}/
    langgraph.json · tests/ · README.md
  packages/oneroof-orchestration/     One Roof only: the oneroof-orch CLI, OpenAI Agents SDK engine, switcher, roofd executors
  scripts/test.sh                     every check, member by member
  scripts/veylan-port-rehearsal.sh    the drop-in rehearsal
```

The Mac app still runs `orchestration/.venv/bin/oneroof-orch` with the same commands, the same thread ids and the
same saved state, so nothing in the app had to change (two Swift comments now point at the new file paths).

## The gap list, closed

| # | Veylan pattern | Now in `oneroof-graphs` | Issue |
|---|---|---|---|
| 1 | `build_<name>(checkpointer=None, store=None)` factory, module-level compiled graph | all four graphs; `review_decision` and `review_loop` registered | ONR-190 |
| 2 | `langgraph.json` | `libs/oneroof-graphs/langgraph.json` | ONR-190 |
| 3 | `StateGraph(State, input_schema, output_schema, context_schema)`, typed `CompiledStateGraph[S, C, I, O]` | every graph | ONR-190 · ONR-193 |
| 4 | run identity and dependencies through `Runtime[Context]` | `ReviewDecisionContext`; flow graphs get spec + `SessionExecutor` in context (no closures) | ONR-193 |
| 5 | `get_checkpointer(url)` with `memory://`, Postgres, optional encrypted serializer | sync and async; SQLite, Postgres, `encrypted=True` | ONR-191 |
| 6 | async nodes, `ainvoke` / `aget_state` | every node async; agent turns via `asyncio.to_thread`; sync wrappers only for the CLI | ONR-191 |
| 7 | `langgraph-checkpoint-postgres` + `psycopg` | `postgres` extra; tested on a real Postgres 16 | ONR-191 |
| 8 | ruff rule set, pyright | both packages clean under Veylan's config, ruff 0.15.14, pyright 1.1.409 | ONR-192 |
| 9 | `uv` workspace member: `src/`, `tests/`, `README.md`, `uv_build`, py ≥3.13, `test` group, `uv add` | both members (scaffolded with `uv init`, dependencies added with `uv add`) | ONR-192 |
| 10 | `pytest -m "not eval and not slow"`, `asyncio_mode = "auto"`, one member per run | `scripts/test.sh`, plus an isolated run per member | ONR-192 |
| 11 | one factory per flow | `langgraph_backend.py` is now a thin adapter over the library | ONR-193 |
| 12 | dependencies via context or factory | `SessionExecutor` via context | ONR-193 |
| 13 | models only through `model_gateway.build_chat_model` | no graph builds a model; a conventions test fails on a direct client | ONR-194 |
| 14 | `metadata.source_component`, tracing left on | every run config carries `source_component`; a test forbids switching tracing off in the library | ONR-194 |
| 15 | `interrupt()` / `Command(resume=…)` for a person | `review_decision` pauses at `owner_gate`; `review-resume` / `review-pending` CLI; a new event on a paused thread starts fresh (the app's current behaviour) | ONR-196 |
| 16 | `MessagesState` | not applicable: no graph holds a conversation | n/a |

## Evidence (2026-12-18)

| Check | Result |
|---|---|
| `scripts/test.sh` · oneroof-graphs | 40 passed, 5 skipped (Postgres tests need the URL) |
| `scripts/test.sh` · oneroof-orchestration | 31 passed (all the tests from before ONR-190, on the new graphs) |
| each member isolated (its declared dependencies only) | 41 passed, 4 skipped · 31 passed |
| on Postgres 16 (Docker), with the encryption extra | 43 passed, 2 skipped (the two "extra missing" tests) |
| Veylan ruff check + format, pyright (their config, their versions) | all clean, 0 errors |
| Veylan port rehearsal, from scratch (`scripts/veylan-port-rehearsal.sh`) | `uv lock`: 0 Veylan versions changed; their test command 41 passed on langgraph 1.2.1 / checkpoint 4.1.0; Postgres 43 passed; their ruff + pyright clean inside their tree |
| a copy of the live `review-engines.sqlite` | all 4 real sessions read back unchanged; a new step, a pause and an owner resume append correctly |
| encryption | the encrypted file holds no plaintext; the unencrypted control does |

Two things the rehearsal caught and fixed: the newest SQLite saver would have raised Veylan's `langgraph-checkpoint`
4.1.0 → 4.4.1 (now capped `<3.1`), and the Postgres tests ran without the Postgres extra (now skipped).

## Not done, and why

- **Veylan's Dagger CI** (`dagger call pytest --project=…`) was not run: Dagger isn't installed on this Mac. The
  isolated per-member run is what that job checks (a member using only its declared dependencies).
- **`langgraph dev`** was not started; a test imports every `langgraph.json` entry and checks it is a compiled graph.
- **Owner answers from the app (ONR-197, done 2026-12-18):** on a LangGraph session at "Needs decision", **Send
  findings to coder** sends `another_round` and **Stop** sends `stop` through `oneroof-orch review-resume`
  (`ReviewEngine.resume`, `AppModel.tellEngineOwnerDecided`). It runs in the background after any engine call already
  out for that session, never blocks the button, and lands in the session's engine decisions ("owner → …"). Running the
  review again, or a new change, drops the pause as before. Tests: `OwnerResumeTests` (6, one against the live CLI).
  The app needs a One Roof build to pick it up.
- **Nothing is in Veylan's repo.** The port itself goes through Veylan's PR process, and moving One Roof code there is
  the owner's call.
