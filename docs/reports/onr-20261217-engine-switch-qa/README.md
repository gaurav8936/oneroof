# Engine switch QA: before and after, three engines (ONR-149)

**Date:** 2026-12-17 · **Workstream:** ONR-LANGGRAPH · **Plans:** `app/Resources/qa/plans/onr-engine-switch-*-20261217.json` · **Decision:** [00](../../projects/onr-langgraph/00_three-way-engine-switch.md) · **Build plan:** [05](../../projects/onr-langgraph/05_build-plan.md)

> **One line:** On the build with the switch, all three engines start the same visible review rounds and make the same decisions on the same events. Native behaves as it did before the switch. The one failure all three share is that New Session does not show the engine (ONR-167).

## How it was run

- Every run was started from **QA › Run** in One Roof. Each was a new, visible tester session (Claude, verifier skill) that clicked through the app with `app/scripts/ax-drive.swift` and wrote one result per scenario. The results are in QA › Run › Results (filter: project ONR-LANGGRAPH, plan "Engine switch").
- **Before:** 2.2.6-dev.16+fcc2b315, the last build without ONR-149. It has the Phase 1 two-option picker and no engine pinning.
- **After:** 2.2.6-dev.18+6ae08647. It contains ONR-149 (`723d3004`) and the other lanes' fixes up to that commit. All three "after" runs used this one build.
- The same 9 scenarios ran in each run, one engine per plan. The runs went one at a time, because each run changes the global engine setting.

## Results

| Scenario | Before · native · dev.16 | After · native · dev.18 | After · OpenAI Agents SDK · dev.18 | After · LangGraph · dev.18 | Earlier · OpenAI Agents SDK · dev.17 |
|---|---|---|---|---|---|
| build-01 | ✓ pass | ✓ pass | ✓ pass | ✓ pass | ✓ pass |
| picker-01 | ✕ fail | ✓ pass | ✓ pass | ✓ pass | ✓ pass |
| picker-02 | ✕ fail | ✓ pass | ✓ pass | ✓ pass | ✓ pass |
| loop-01 | ✕ fail | ✕ fail | ● blocked | ✓ pass | ✕ fail |
| loop-02 | ✕ fail | ● blocked | ● blocked | ● blocked | ● blocked |
| switch-01 | ✕ fail | ✕ fail | ✕ fail | ✕ fail | ✕ fail |
| fallback-01 | ✕ fail | ✓ pass | ✓ pass | ✓ pass | ✓ pass |
| parity-01 | ✓ pass | ✓ pass | ✓ pass | ✓ pass | ✓ pass |
| cleanup-01 | ✓ pass | ✓ pass | ✓ pass | ✓ pass | ✓ pass |
| **Tally** | 3 pass · 6 fail | 6 pass · 2 fail · 1 blocked | 6 pass · 1 fail · 2 blocked | 7 pass · 1 fail · 1 blocked | 6 pass · 2 fail · 1 blocked |

Runs:
- Before · native · dev.16: `20261217-222018-onr-engine-switch-native-20261217-496a48`
- After · native · dev.18: `20261217-214136-onr-engine-switch-native-20261217-3e1d8b`
- After · OpenAI Agents SDK · dev.18: `20261217-220806-onr-engine-switch-openai-agents-20261217-643ec2`
- After · LangGraph · dev.18: `20261217-215535-onr-engine-switch-langgraph-20261217-ec2289`
- Earlier · OpenAI Agents SDK · dev.17: `20261217-211303-onr-engine-switch-openai-agents-20261217-3376ba`. This run used the first version of loop-01, before the fix below.

A first native baseline (`20261217-175733-…-91c5cc`) never produced results. Its tester ran the workspace start-up routine instead of the plan, and then the screen locked. The plans now tell the tester to skip that routine.

## What the runs show

**The switch works.**
- Settings › Permissions › Orchestration engine lists One Roof native (default), OpenAI Agents SDK and LangGraph.
- The line under the picker says whether the selected engine is available. The runtime reported openai-agents 0.27.0 and langgraph 1.3.4.
- The choice is saved (picker-01, picker-02), and the help page explains the fallback (fallback-01).
- The before build has only "OpenAI SDK (Native Swift) / LangGraph (StateGraph)", with no availability line and no help page. That is expected.

**Pinning holds on every engine.** In switch-01, a running session kept its engine after the setting was changed to another engine and back.

**The live review loop is the same on all three engines.**

| | Round start | Verdicts | Decisions recorded on the session |
|---|---|---|---|
| Native (after) | lead's commit → round 1 | Codex ERROR (out of usage), Antigravity PASS | `start_round` → `ask_owner` (engine native) |
| OpenAI Agents SDK | lead's commit → round 1 | Codex ERROR (out of usage), Antigravity PASS | `start_round` → `ask_owner` → `wait` (engine openai_agents) |
| LangGraph | lead's commit → round 1 | Codex ERROR (out of usage), Antigravity PASS | `start_round` → `ask_owner` → `wait` (engine langgraph) |
| Native (before) | lead's commit → round 1 | Codex ERROR, Antigravity ERROR (signed out) | none (that build keeps no decision log) |

- Every round ended in Needs decision at round 1 of 3, because a reviewer failed. That matches native's rule.
- The two opt-in engines also record the `wait` they decide when the same change is seen again. Native does not log its waits.
- The reviewer sessions stayed visible under their lead, and no engine closed one.
- The Python parity tests run more than 300 events per engine against native's rules (parity-01, 31 tests).

**No regression on native.** The before and after native runs take the same path: the commit starts round 1, and a failed reviewer ends the round in Needs decision. The after build only adds the decision log and the engine name.

## Why the remaining scenarios are not green

| Scenario | Cause | Engine problem? | Tracked |
|---|---|---|---|
| switch-01 (all) | New Session does not show which engine a new session will get. | No: a missing display line (pinning works) | ONR-167 |
| loop-01 (native fail, OpenAI blocked) | The tester could not bring the lead's review pill on screen. The lead sat in another window, and selecting it in the QA window showed a reviewer's pane. The loop itself ran, and its fields prove the decisions. | No | test tooling: `AX_WINDOW` added to ax-drive |
| loop-01 (earlier dev.17 run) | The lead started in the main checkout and committed in a worktree, so no round started on any engine. The plans now start the lead inside its worktree (`app/scripts/qa-start-lead.py`, the iPad's `session.new` request). | No | fixed in the plans |
| loop-02 (all) | The plan asked for "Go on" in Needs decision, but that button only exists while a round runs. The plans now use "Run review now" from the review popover. | No: a plan error | fixed in the plans |
| Reviewer verdicts | Codex was out of usage until 22:28, and Antigravity's Gemini account showed "wrong account". | No | — |

Also seen by the testers, outside this change:
- Codex's usage-limit error showed as "finished without writing its verdict". ONR-166, on live after this build, names it.
- The lead was told "round limit reached … last round" at round 1 of 3 when a reviewer failed. That message comes from the review-settled wording (ONR-163).

## Follow-ups

- **ONR-167:** show the engine in New Session. Once fixed, switch-01 can pass.
- **ONR-164:** a message whose Enter failed twice sits unsent and nothing says so.
- **ONR-162:** the dev-release gesture smoke fails 6 checks on every build tonight. It is environmental and was skipped with the owner's approval.
- Rerun the three "after" plans with the updated loop-01/loop-02 and reviewers that have usage, to see a PASS and a FINDINGS → fix → PASS cycle on each engine.
