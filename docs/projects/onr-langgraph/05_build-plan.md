# Build plan: three-way engine switch, proved on screen (ONR-149)

**Status:** In progress · **Date:** 2026-12-17 · **Workstream:** ONR-LANGGRAPH · **Decision:** [00](00_three-way-engine-switch.md)

> **One line:** Make the engine switch real for the review loop on all three engines (native default, OpenAI Agents SDK, LangGraph), ship it as a dev build, and prove it by running the same QA plan once per engine from QA › Run, against a "before" baseline on the previous build.

## 1. Goal and done-when

**Goal.** A session's review loop runs on the engine picked in Settings, and native does exactly what it did before.

**Done when** all of these hold:

1. **Before:** the native QA plan has run on the build before this change (2.2.6-dev.14), with results under QA.
2. **Dev build:** a dev build containing ONR-149 is installed on this Mac (oneroof-dev-release, Stage 1).
3. **After:** the same QA plan has run three times on that build, once per engine, each started from QA › Run as its own visible tester session, with results under QA.
4. Native's "after" results match its "before" results on every scenario that existed before (no regression), and the two opt-in engines reach the same outcomes as native.
5. Python tests, the new Swift tests and the existing review-loop/Crew tests pass.

## 2. What the code does

The review loop has two decisions. Native makes them in Swift, as before; the opt-in engines make them in the Python runtime:

| Decision point | Swift (all engines) | Engine decides |
|---|---|---|
| A change appears (3 s tick, new fingerprint) | finds the change, launches reviewers if told to | `start_round` or `wait` |
| All reviewer verdicts are in | merges them, records the round, types into the lead if told to | `pass`, `fix` (send findings) or `ask_owner` |

- **Bridge:** `oneroof-orch review-step --engine openai_agents|langgraph --checkpoint-db <db>`, one JSON request on stdin, one JSON answer on stdout. Swift checks the protocol, engine, event, session thread and that the decision is allowed for the event. An error line, a timeout, a bad reply or a missing runtime pauses that session's review with the reason. It never switches engine.
- **OpenAI Agents SDK engine:** `Agent` + 5 decision tools + `Runner` (`stop_on_first_tool`) + `output_guardrail` + `SQLiteSession`. The model is `ReviewPolicyModel`, a custom SDK model that applies One Roof's rules: no API, no key, $0.
- **LangGraph engine:** a `StateGraph` with conditional edges (event → change/verdicts → decision node), `SqliteSaver` checkpoints per session thread, and an append reducer holding the decision log.
- **Pinning:** `SessionOrchestration.engine` is set when a session is created (New Session and iPad/phone requests). Old sessions have none, so they run native.
- **Visibility:** the review pill names the engine. The popover shows the engine, any notice, and the latest decisions. Every decision is kept in `engineDecisions`, native's included.
- **Rules parity:** `decide_native` (Python) mirrors Swift's `canStartReviewRound` / `phaseAfter`. The tests run more than 300 events per engine against it.

## 3. Work items

| # | Item | Where | State |
|---|---|---|---|
| 1 | Decision doc, docs 02–04, blog draft | `docs/projects/onr-langgraph/`, `_common/blogs/` | Done (ONR-148) |
| 2 | QA plans, one per engine (9 scenarios each), and their generator | `app/Resources/qa/plans/onr-engine-switch-*.json`, `app/scripts/qa-engine-switch-plans.py` | Done |
| 3 | "Before" baseline: native plan on 2.2.6-dev.14 from QA › Run | QA › Run results | Running |
| 4 | Python: `review_step.py`, `engines/{openai_agents,langgraph}_review.py`, CLI `version` / `review-step` / `review-history`, `openai-agents` dependency | `orchestration/` | Done: 31 tests pass |
| 5 | Swift: three-way `OrchestrationSDKBackend` (legacy `openai_sdk` → native), `OrchPrototypeBackend` for the Phase 1 prototype, `ReviewEngine` bridge, pinning, hooks in the review loop, Settings section, pill/popover | `app/Sources/` | Done: builds; `EngineSwitchTests` (7) + bridge (6) + review/Crew regression (89) pass |
| 6 | Help page and changelog | `docs/help/orchestration-engines.md`, `CHANGELOG.md` | Done |
| 7 | Adversarial review of the diff, fix findings | One Roof review loop | Next |
| 8 | Land on the live branch (`wt-land.sh`), keep other lanes' work | worktree → live | After review |
| 9 | Dev release Stage 1, installed | `oneroof-dev-release` | After landing |
| 10 | "After" QA: native, OpenAI Agents SDK, LangGraph plans from QA › Run | QA › Run results | After install |
| 11 | Compare before/after, write the report, update Linear | `docs/reports/`, Linear | Last |

## 4. QA plan (same 9 scenarios per engine)

| Id | What it proves |
|---|---|
| build-01 | The installed build is the one under test |
| picker-01 | Settings shows three engines, native marked default; select the engine under test (on screen) |
| picker-02 | The choice is saved |
| loop-01 | A real review loop on that engine: a Claude lead in a throwaway worktree, a cross-family reviewer, visible sessions, decisions recorded with the engine's name |
| loop-02 | A second change, or an owner decision, is handled once |
| switch-01 | Flipping the setting does not move a running session; a new session shows the new engine |
| fallback-01 | The help page and tests cover the missing-runtime fallback |
| parity-01 | The Python parity tests pass |
| cleanup-01 | Sessions stay open for the owner to inspect |

In the "before" baseline, picker-01 is expected to fail: that build has the two-option Phase 1 picker. That failure is the baseline, not a regression. Every native scenario that existed before must give the same result after.

## 5. Coordination with other lanes

- **The scheduled 23:00 production release (ONR-110)** is a separate lane. The owner said not to wait for it (2026-12-17). This lane builds a dev build from the committed live branch and never touches `develop`/`main`, the release tags or the public download pages. If the 23:00 release replaces the installed app while "after" runs are going, I reinstall the dev build and rerun whatever ran on the wrong build.
- **Shared live branch:** land only through `wt-land.sh` (it rebases on the latest live and runs the tests). Commit by explicit path. No pushes and no Rule-4 resets from this lane.
- **The release check:** the public-repo check (`tools/release-check.sh`) must stay clean so this lane cannot block the 23:00 release.

## 6. Not in this build (tracked)

- Objectives, Factory and Loops on the opt-in engines (Phases 3–5: ONR-135..137). They run native on every engine and the QA plan says so.
- Shipping the Python runtime inside the signed app. The dev build finds it in the checkout (`orchestration/.venv`) or at `ONEROOF_ORCH_BIN`.
- An LLM-driven OpenAI Agents SDK orchestrator on subscription seats (option A's model as a `roofd` session). Today's SDK model is the deterministic One Roof policy.
