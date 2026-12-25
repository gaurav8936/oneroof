# oneroof-graphs

One Roof's LangGraph graphs and checkpointers, built as a Veylan `agents` workspace library so the folder can be
dropped into that repo's `libs/` unchanged.

| Module | Graph | Factory |
|---|---|---|
| `review_decision` | the live review loop's decisions; pauses for the owner (`interrupt`) and resumes (`Command`) | `build_review_decision_graph(checkpointer=None, store=None)` |
| `review_loop` | coder → parallel reviewers (`Send`) → decide → owner gate | `build_review_loop_graph(checkpointer=None, store=None)` |
| `objective_plan` | an objective's steps as a dependency graph | `build_objective_plan_graph(spec, checkpointer=None, store=None)` |
| `factory_recipe` | pipeline · maker/checker · loop-until-check · two answers + judge · fan-out/merge | `build_factory_recipe_graph(pattern, checkpointer=None, store=None)` |
| `use_case_run` | one case through a use case's recipe: never rules first, a node per step, a held gate ends the run, optional `sign_off` that pauses (`interrupt`) until a person signs off or sends back (`Command(resume=SignOff(...))`); the steps run through a `StepExecutor` in the context. Veylan Studio runs its use cases on it (VLN-270) | `build_use_case_run_graph(steps, sign_off=False, checkpointer=None, store=None)` |
| `checkpoint` | `get_checkpointer(url)` and `async_checkpointer(url)` for `memory://`, SQLite and Postgres | |

Every factory returns `CompiledStateGraph[State, Context, Input, Output]` with typed input, output and context
schemas. Nodes are `async`. Work done outside a graph (agent sessions) comes in through the run's context as a
`SessionExecutor`, never through closures. `langgraph.json` registers the graphs whose shape doesn't depend on a
spec (`review_decision`, `review_loop`).

## Extras

- `sqlite`: `langgraph-checkpoint-sqlite` (capped `<3.1` so it fits Veylan's locked `langgraph-checkpoint` 4.1.0).
- `postgres`: `langgraph-checkpoint-postgres`, `psycopg[binary]`.
- `encryption`: `pycryptodome`, for `EncryptedSerializer.from_pycryptodome_aes()` (key in `LANGGRAPH_AES_KEY`).

## Tests

```bash
uv run --package oneroof-graphs pytest libs/oneroof-graphs/tests -m "not eval and not slow"
ONEROOF_GRAPHS_TEST_POSTGRES_URL=postgresql://… uv run --package oneroof-graphs --extra postgres \
  pytest libs/oneroof-graphs/tests -m "not eval and not slow"
```

## Porting into Veylan's agents repo

1. Copy this folder to `libs/oneroof-graphs/` (the workspace's `libs/*` glob picks it up).
2. `uv lock`: this adds `oneroof-graphs` and its optional packages and changes none of Veylan's locked versions.
3. Run that repo's checks: the test command above, `ruff check`, `ruff format --check`, `pyright`.
4. When a graph first calls a model, build it with `model_gateway.build_chat_model` (the conventions test fails on a
   direct `ChatOpenAI` / `init_chat_model`).

`orchestration/scripts/veylan-port-rehearsal.sh` in One Roof does steps 1–3 in a throwaway local copy and removes it.
