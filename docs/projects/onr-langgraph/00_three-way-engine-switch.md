# Three-way orchestration engine switch (decision)

**Status:** Decided · **Date:** 2026-12-17 · **Workstream:** ONR-LANGGRAPH · **Supersedes:** the two-way `openai_sdk ⇄ langgraph` wording in [03](03_deep-dive-use-case.md) and [04](04_migration-plan.md)

> **Layout note (2026-12-18, ONR-192):** the Python code moved: LangGraph graphs to `orchestration/libs/oneroof-graphs/`, the CLI and the OpenAI Agents SDK engine to `orchestration/packages/oneroof-orchestration/`. See [07](07_veylan-drop-in-compliance.md).

> **One line:** One Roof gets a three-way engine switch: **native Swift (default)**, **OpenAI Agents SDK** and **LangGraph**. Native stays exactly as it is today, and the other two are opt-in.

## Why this changed

The first plan described a two-way switch, `openai_sdk ⇄ langgraph`, with "OpenAI SDK" as the default. An audit on 2026-12-17 showed that One Roof does **not** use the OpenAI Agents SDK anywhere:

- The Mac app imports no OpenAI library. The review loop, Crew, Objectives, Factory, Loops and Schedules are One Roof's own Swift code.
- The Python package `orchestration/` depends only on `langgraph`, `langgraph-checkpoint-sqlite` and `pydantic`. The `openai-agents` package is neither installed nor in `uv.lock`.
- `orchestration/oneroof_orch/backends/openai_backend.py` is hand-written code *modeled on* the SDK's ideas (run loop, agents as tools, guardrails, pause and resume). It never calls the SDK.

So "OpenAI SDK" was a label for the native engine. The owner decided to make all three real and separately selectable.

## The three engines

| Setting (Swift case) | Wire value | What runs | Needs | Status |
|---|---|---|---|---|
| **One Roof native** · `.native` (**default**) | `native` | Today's Swift orchestration in the app and `roofd`. No bridge, no Python. | Nothing new | Shipping today. **Must not regress.** |
| **OpenAI Agents SDK** · `.openAIAgents` | `openai_agents` | The real `openai-agents` Python package (`Agent`, `Runner`, agents as tools, guardrails, `RunState` pause and resume) driving the same flows. | Optional Python sidecar | New. To build. |
| **LangGraph** · `.langGraph` | `langgraph` | LangGraph `StateGraph` with `Send()` fan-out, SQLite checkpoints and `interrupt()` Inbox gates. | Optional Python sidecar | Prototype exists (Phase 1, scripted tests only). |

Rules for all three:

1. **Native is the default and the fallback.** If the sidecar is missing, damaged or an older version, new runs use native, and the picker says why.
2. **The engine is pinned per run.** It is recorded when a run starts. Flipping the switch affects only new runs, and a run never changes engine halfway.
3. **Same visible sessions.** Every agent any engine starts is a visible One Roof session under `roofd`, on the same subscription seats. No engine kills or hides finished helper sessions.
4. **Same contract.** All three take the same inputs (`ReviewLoopSpec`, `ObjectivePlanSpec`, `FactoryRecipeSpec`) and return the same `RunResult`, so their outcomes can be compared side by side.
5. **Old values still load.** A saved `openai_sdk` value (from the Phase 1 picker, which never changed behavior) is read as `native`. A missing or unknown value is also read as `native`.

## How the OpenAI Agents SDK engine keeps seats at $0

By design, the OpenAI Agents SDK calls a model through an API on every turn, and that is metered. One Roof's rule is $0 extra spend on subscription seats. Two options:

| Option | How | Cost |
|---|---|---|
| **A · recommended** | A custom SDK `Model` provider whose "model" is a visible `roofd` session (Claude, Codex, …). The SDK's `Runner`, handoffs, guardrails and `RunState` stay real; the turns run on seats. | $0 extra on eligible seats |
| B | Use the SDK's normal API models for the orchestrator only; workers stay `roofd` sessions | Metered; capped by the $20-per-key limit; needs the owner's yes |

Build A first. Option B is never used as a silent fallback.

## What this changes in the code (to be done, tracked in Linear)

| Where | Change |
|---|---|
| `app/Sources/OneRoofCore/OrchestrationBridge.swift` | `OrchestrationSDKBackend` gets three cases: `.native` (default), `.openAIAgents`, `.langGraph`. `.native` never starts the bridge. |
| `app/Sources/OneRoofCore/Settings.swift` | Default `.native`; decode legacy `openai_sdk` as `.native`. |
| `app/Sources/OneRoof/UI/SettingsView.swift` | Three-way picker, labelled "One Roof native (default)", "OpenAI Agents SDK", "LangGraph". Each shows whether it is available. |
| `orchestration/oneroof_orch/contract.py`, `switcher.py` | `SDKBackend` gets `openai_agents` and `langgraph`. Native is the app itself, not a Python backend. The Python default is no longer LangGraph: the backend is always passed explicitly. |
| `orchestration/oneroof_orch/backends/openai_backend.py` | Renamed to a **native-parity reference** (a Python copy of the Swift behavior, used only as a test oracle). A new `openai_agents_backend.py` uses the real `openai-agents` package. |
| `orchestration/pyproject.toml` | Add `openai-agents` (pinned in `uv.lock`). |

## How it is proved

All proof runs on screen, through **QA › Run**: each run is a new, visible tester session with one result per scenario.

1. **Before:** the QA plan runs on today's build with **native** only. This is the baseline.
2. **After:** the same QA plan runs three times, once per engine. Native must match the baseline exactly (no regressions). The other two must reach the same outcomes.
3. **Switch tests:** flipping between all three, flipping during an Inbox gate (the running run stays on its engine), and the sidecar missing (falls back to native, with a visible notice).

Python and Swift unit tests still run, but they back up the QA runs. They do not replace them.
