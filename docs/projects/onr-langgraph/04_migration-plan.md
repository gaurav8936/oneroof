# One Roof orchestration migration plan (ONR-127)

**Status:** Plan · **Date:** 2026-12-17 (three-way switch: 2026-12-17, see [00](00_three-way-engine-switch.md)) · **Workstream:** ONR-LANGGRAPH

> **One line:** Ship a native-default three-way engine picker (native Swift · OpenAI Agents SDK · LangGraph) and a tested bridge first, then move one workflow at a time onto each opt-in engine, proving no regression on native.

> **Update 2026-12-17 · three-way switch.** This plan first described a two-way `openai_sdk ⇄ langgraph` switch whose "OpenAI SDK" default was really One Roof's native Swift engine: One Roof does not use the OpenAI Agents SDK anywhere. The decision in [00_three-way-engine-switch.md](00_three-way-engine-switch.md) replaces that with three engines. Native Swift (`native`) is the default and must not regress, the **real** OpenAI Agents SDK (`openai_agents`) is opt-in, and LangGraph (`langgraph`) is opt-in. Wherever this plan says "both backends" or "both adapters", read "both opt-in engines, compared against native".

## Executive decision

Adopt a **three-way engine switch**. Keep Swift in charge of settings, permission policy, the board and Inbox. Choose one transition engine at run creation. Keep every agent visible as a One Roof session under `roofd`, with the same account selection and subscription quotas. The target is $0 marginal API spend on eligible subscription seats. Seats still consume quota. Queue when capacity runs out.

| Settings.orchestrationSDK | Wire value | Execution |
|---|---|---|
| `native` (**default**) | `native` | Today's native Swift orchestration (designed in the style of OpenAI Agents SDK concepts, but it uses no SDK). No Python, no bridge, no provider SDK. Must not regress. A saved legacy `openai_sdk` value decodes to `native`. |
| `openAIAgents` | `openai_agents` | The real `openai-agents` Python package (`Agent`, `Runner`, agents as tools, guardrails, `RunState`) in the optional sidecar. Its turns run on visible `roofd` sessions through a custom SDK `Model` provider, so seats stay at $0 extra (see [00](00_three-way-engine-switch.md)). |
| `langGraph` | `langgraph` | Swift launches an optional local executable like `llama-server`. A Python StateGraph decides the next step and persists state. Swift links no Python runtime. |
| Future `pydanticAI` or `claudeSDK` | Reserve until supported | Register an adapter only after it passes the same capability, billing, recovery and visibility tests. No placeholder picker options. |

A wholesale replacement would put existing reviews, unattended runs and saved gates at risk together. Pinning the engine per run lets us compare decisions without launching agents twice, restore native admission immediately and keep a working app on Macs without the sidecar. Localhost consumes the same graph definition, compiler and executor interface. Only the host, storage location and transport change.

### Evidence and limits

Read [framework comparison](01_research-graph-frameworks.md), [Swift audit](02_research-agent-sdks-and-oneroof-audit.md) and [prototype](03_deep-dive-use-case.md) together. ONR-126 reports 20 passing Python tests with scripted execution. That establishes a reference for three flow kinds, five patterns and review interruption. Swift dispatch, live safety, arbitrary v2 graphs and concurrent recovery still need proof.

| Existing implementation | Migration boundary |
|---|---|
| `orchestration/oneroof_orch/contract.py`, `orchestration/oneroof_orch/switcher.py` | Mirror Pydantic DTOs and `RunResult`. Always pass an explicit backend (`openai_agents` or `langgraph`; `native` never reaches Python). Today Python defaults to LangGraph and accepts environment selection: remove the default. Neither may override the Mac setting. |
| `orchestration/oneroof_orch/cli.py`, `orchestration/oneroof_orch/executors.py` | Separate JSON transport, scripted replay and authorized live execution. Today omitting `--dry-run` selects live execution. The live executor must leave finished helper sessions visible (no `roof session kill`). |
| `orchestration/oneroof_orch/backends/openai_backend.py` | Today a hand-written imitation of the OpenAI Agents SDK that calls no SDK. Rename it to a **native-parity reference** (a Python copy of the Swift behavior, test oracle only). Add `openai_agents_backend.py` on the real `openai-agents` package. |
| `orchestration/oneroof_orch/backends/langgraph_backend.py` | Compare against the native-parity reference: parallel review, reducers, SQLite interrupts and history. Never interchange serialized states between engines. |

## Flow ownership and translation

For each event resolve the persisted run binding first. A native tick skips graph-owned work even after restart or a settings change. A graph result updates the existing Swift read model through one revision-checked writer. Views, mobile clients and scheduled launches use the same commands.

| Flow and current Swift source | Target contract and behavior |
|---|---|
| Review in `app/Sources/OneRoof/AppModel+ReviewOrchestrator.swift` and `app/Sources/OneRoofCore/SessionOrchestration.swift` | `review_loop` → `ReviewLoopSpec`. Begin from the visible lead's deliverable, reuse the lead for fixes, fan out immutable evidence, join required verdicts, route findings back within budget and escalate exhaustion. Map waiting, reviewing, fixing, passed, decision, paused and disabled to existing phases. A new diff after pass starts a new cycle. |
| Crew in `app/Sources/OneRoofCore/Crew.swift` and the review orchestrator | Extend `ReviewerSpec` with stable slot ID, trigger and role policy reference. Preserve standby child IDs and `standbyStartedAt`. Attach missing slots once per session. Dispatch `plan` before implementation on plan submission, `eachChange` per distinct deliverable and `end` once on declared completion before parent cleanup. Today only change review is wired. |
| Objectives and Rotation in `app/Sources/OneRoof/AppModel+Objectives.swift` and `app/Sources/OneRoofCore/Objectives.swift` | `objective_plan` → `ObjectivePlanSpec`. Keep draft, planning and owner review in Swift. Compile approved step IDs and dependencies into ready sets and joins. Bind `.done`, `.failed` and `.handoff` to the correct attempt. Preserve handoff text, rotation count and prior child links across reassignment. |
| Factory in `app/Sources/OneRoof/AppModel+Factory.swift`, `app/Sources/OneRoofCore/Factory.swift` and `app/Sources/OneRoofCore/RecipeV2.swift` | `factory_recipe` → `FactoryRecipeSpec` for v1 plus a versioned v2 graph variant. Keep validation, review, stop and finish evidence. Replace Objective step expansion with graph edges. Project waiting gates, spans and outcomes back to FactoryRun. |
| Design rehearsal in `app/Sources/OneRoofCore/AgentDesign/DagRunner.swift` and `app/Sources/OneRoofCore/AgentDesign/DesignRun.swift` | Keep virtual-clock rehearsal as a test oracle for joins, retries and tier changes. Compile the same validated design for live execution. Rehearsal cannot reserve seats. |
| Loops in `app/Sources/OneRoofCore/Loops.swift` and `app/roofd/Sources/roofd/LoopEngine.swift` | Add a negotiated loop wrapper in Phase 3. Trigger → check → bounded child workflow → recheck. Preserve exit status, repeated-failure cutoff, elapsed and round limits, stop, needs-you and `rounds.jsonl`. Keep daemon ownership until headless resume passes. |
| Schedules in `app/Sources/OneRoofCore/Schedules.swift`, `app/roofd/Sources/roofd/Scheduler.swift` and `app/Sources/OneRoof/AppModel+Engines.swift` | Keep clocks, missed fires and enablement outside the graph. Claim one invocation per schedule ID and due instant across app and daemon. Snapshot the effective backend at admission. |
| Phone/iPad in `app/Sources/OneRoofCore/PhoneRequests.swift` and `app/Sources/OneRoof/AppModel+PhoneRequests.swift` | Preserve request ID, expiration, app heartbeat and result JSON. Route `session.new` and confirmed `work.start` through admission, preserve `work.plan` preview and fingerprint, defer `session.schedule` to the scheduler. Send `review.goOn` as use-verdicts-in-hand and `review.stop` as cancellation. Neither grants approval. Rename, sticker and issue stay local. Cache results by request ID. |

### Factory compilation rules

| v1 pattern | Graph and failure semantics |
|---|---|
| `makerChecker` | maker → checker → finish. Checker FAIL or nonzero finish sends reasons to maker while rounds remain. |
| `loopUntilCheck` | builder → checker → executable check. Feed failures and bounded output back to builder until pass or cap. |
| `pipeline` | planner → builder → tester → writer → finish. Preserve verdict failure as terminal. |
| `twoAnswersJudge` | Send first and second independently, join both, validate judge verdict and PICK against submitted IDs, then finish. No implicit send-back. |
| `fanOutMerge` | splitter → validate nonempty bounded parts → Send one worker per part → ordered all-parts join → merger → finish. Reject missing, duplicate or invalid parts. |

For every pattern require valid expected verdicts and a real successful finish command before pass. Distinguish a transient launch failure from a checker rejecting work. v2 consumes stages, typed ports, ordered conditions, `all/any`, `waits_for`, gate answers and timeouts, output and verdict predicates, rounds and budget. Match `TransitionEngine` first-true ordering. Only explicit parallel constructs fan out. Reject ambiguous imports, unbounded cycles and unresolved roles at validation. Keep `says` as display text. Preserve actual recipe limits or reject unsupported ranges before launch.

## Durable run contract

**Proposed storage.** Resolve the user Application Support directory with Foundation and append `One Roof/Orchestration/checkpoints.sqlite`. Pass its resolved path explicitly. Use a private directory and owner-only files including journals, WAL with bounded busy retries, a single writer lease per thread and consistent SQLite backups before upgrades. Use isolated stores for tests and shadow runs. Never use `:memory:`, `run-1` or the current directory as production defaults.

Use `oneroof:v1:<flow>:<entity-uuid>:<run-uuid>` for `thread_id`. Persist it before dispatch. A retry, restart or gate answer reuses it. A rerun, fork or changed definition gets a new run UUID and a parent reference. Store the immutable normalized spec, policy version, graph digest, workspace identity and baseline with the binding. Resolve local paths on the trusted host.

| Proposed record | Key and recovery data |
|---|---|
| `orch_runs` | thread primary key, source row ID, backend, flow, schema/compiler/runtime versions, spec reference, status, revision, latest checkpoint, owner epoch, deadlines and remaining budgets |
| LangGraph SqliteSaver | Runtime owns checkpoint, namespace, parent and pending writes. State includes ready set, round, attempts, child IDs, findings, keyed outputs, evidence hashes and pending interrupt. Never edit saver blobs from Swift. |
| `orch_effects` | Unique (thread, node, iteration, branch, attempt, operation), intent, reservation, daemon request ID, child ID, result reference and confirmation state |
| `orch_gates` | Unique (thread, gate ID), checkpoint ID, revision, evidence digest, allowed actions, expiration, decision ID and pending/claimed/applied state |
| `orch_events` | Unique source event ID, thread, sequence, receipt, processing state, resulting revision and projection acknowledgement. Persist source cursor with ingestion. |

Keep `Session.orchestration` optional and decode existing Crew, reviewer aliases, round history, pause and decision fields unchanged. Add only optional binding metadata. No binding means native for existing rows. Never infer migration from the global setting. Use a durable ownership index to guard ticks if row projection lags. Rebuild projections from committed checkpoints on restart. If ownership cannot be determined, suspend the affected run. Retain old readers and backups until all pinned runs drain. Keep raw transcripts and sensitive environment data out of checkpoints and exports.

### Inbox and effect protocol

1. Commit evidence and enter a side-effect-free `interrupt()`. Surface `InboxGateRequest` with thread, gate, reason, round, fingerprint and verdicts plus checkpoint and revision. Deduplicate the card by gate. A decision-required gate must clearly distinguish escalation from a clean pass.
2. Submit the stored spec and `InboxDecision` with action, expected fingerprint and optional note. Extend the current payload with gate ID, expected revision, checkpoint and decision UUID before live use. Validate owner authority, allowed action, thread, version and expiration. Atomically claim only the pending matching gate. Return the first receipt for a repeated decision ID and reject competing clicks.
3. Recompute `ReviewDiff.fingerprint` from the same session-owned commits, full tracked patch and untracked content hashes under the workspace lease. Compare displayed, checkpoint and live values immediately before resume and recheck before any dependent write. Missing, unreadable or changed evidence invalidates approval and requires a fresh review. Replace the prototype's HEAD plus porcelain hash and empty-value fallback.
4. Under the thread lease invoke `Command(resume=...)` against the current interrupt. Approve and reject are explicit outcomes. Reject unknown actions. Both prototypes currently collapse non-approval into rejection. Enable `fix_again` only after implementing a budget-checked edge to the lead. Record decision ID in graph state, acknowledge the checkpoint, then update the card and row. After a crash inspect the checkpoint before replaying a claim. Never resume the next gate with an old answer.
5. Before any launch, message, finish command or cleanup, persist an effect intent. Require daemon-side request deduplication or a proven lookup by request ID. Reattach confirmed children, release proven unused reservations and pause ambiguous effects for reconciliation. A restarted node reads completed receipts. Increment attempt only for a confirmed retryable failure. Fence stale writers by owner epoch. SQLite and process creation are separate operations.

## Delivery sequence and acceptance gates

Run these baseline commands from the repository root at every phase. The first Python suite is the existing reference. Named suites and scripts below are proposed deliverables of their phases. Require a nonzero test count, no skipped required scenarios and zero failures. Archive normalized traces and performance measurements with each gate.

```sh
(cd app && swift test)
(cd orchestration && uv sync --frozen --python 3.12 && uv run pytest -v)
(cd orchestration && uv run oneroof-orch demo)
```

### Phase 0 · Freeze the reference

Capture anonymized native inputs, decisions, selected wires, assignments, retries, gates and terminal evidence. Include saved rows without orchestration, legacy Crew settings and in-progress reviews. Record cold start, idle memory, checkpoint size and latency, restore time and seat minutes on the same Mac. Define supported graph versions and a per-flow admission flag, initially off. Separate intentional policy changes from parity failures.

**Gate.** Run `(cd app && swift test --filter SessionOrchestrationTests)` and `(cd orchestration && uv run pytest -v tests/test_switcher_and_langgraph.py)`. Reproduce the 20-case baseline and demo's findings → second round → waiting → restart → approved sequence on the native-parity reference and LangGraph (the OpenAI Agents SDK engine joins once it exists). Verify scripted tests create no live sessions. Freeze fixtures alongside ONR-128 development.

### Phase 1 · ONR-128 immediate kickoff — setting, contract and bridge

1. Add `OrchestrationSDKBackend: String, Codable, CaseIterable, Sendable` in proposed `app/Sources/OneRoofCore/OrchestrationBridge.swift`. Set explicit raw values from the decision table. In `app/Sources/OneRoofCore/Settings.swift` the concrete Settings type is `AppSettings`. Add `orchestrationSDK` to its fresh initializer and tolerant keyed decoder. Cases are `.native` (default), `.openAIAgents` and `.langGraph`. Missing, malformed or unknown preferences, and the legacy Phase 1 value `openai_sdk`, select `.native` without resetting other settings. `.native` never starts the bridge. Unknown pinned engines require recovery.
2. Use `app/Sources/OneRoof/Prefs.swift` and `app/Sources/OneRoof/AppModel.swift` unchanged where possible. `Prefs.loadSettings()` loads the blob and the published property's didSet saves JSON under `settings` outside self-test. In `app/Sources/OneRoof/UI/SettingsView.swift` add an Orchestration section to the shared Permissions view, binding a Picker to `$model.settings.orchestrationSDK`. Explain new-run scope, availability and native fallback. Keep trust and fences independent. Show unavailable or pilot-only status until enabled.
3. Define Codable request, result, trace, gate, decision, history and typed JSON value DTOs with explicit snake-case coding keys. Validate flow-specific inputs and result identity. Add a version/capabilities probe before activation. Refuse unsupported schemas, mismatched thread/backend/flow, unknown statuses and invalid round limits. Preserve extensible output values.
4. Implement an asynchronous injectable `OrchestrationBridge` process runner. Resolve a trusted executable, pass argv directly, restrict inherited environment, write one UTF-8 JSON document then close stdin. Drain bounded stdout and stderr concurrently off the main actor. Decode the entire stdout document, including pretty-printed JSON. On timeout, cancellation, nonzero exit or malformed reply report a redacted error and reconcile outstanding effects before retry. Cancelling the bridge does not prove child cancellation.

Current CLI forms for bridge fixtures follow. Substitute `langgraph` or `openai_agents` for BACKEND (today the CLI still accepts `openai_sdk`, the native-parity reference, until the rename lands). Use the same DB and thread for a run and its resume. The history subcommand is LangGraph-only.

```text
oneroof-orch run --backend BACKEND --flow review_loop --thread-id THREAD --checkpoint-db DB --workspace ROOT --dry-run
oneroof-orch resume --backend BACKEND --thread-id THREAD --checkpoint-db DB --workspace ROOT --dry-run
oneroof-orch history --thread-id THREAD --checkpoint-db DB
```

Run stdin is the bare spec, also for `objective_plan` and `factory_recipe`. Resume stdin is `{"spec":{...},"decision":{...}}`. History returns an array. Negotiate later extensions explicitly because an older decoder may ignore extra fields. Production native dispatch bypasses this process. Phase 1 bridge calls use scripted execution only.

**Gate.** Add `app/Tests/OneRoofCoreTests/OrchestrationBridgeTests.swift` and `orchestration/tests/test_bridge_contract.py`. Run `(cd app && swift test --filter OrchestrationBridgeTests)` and `(cd orchestration && uv run pytest -q tests/test_bridge_contract.py)`. Exchange golden JSON in both directions for all flows, decisions, nulls, Unicode, nested outputs and history. Assert exact argv for both opt-in engines with conflicting environment, no native process spawn, settings persistence across relaunch, unavailable binary, truncated output, timeout and wrong-thread failures. Exercise the actual dry-run CLI against a temporary DB. Verify both Settings layouts show the same choice.

### Phase 2 · Adversarial review and Crew

**Shadow first.** Native owns all effects. Replay recorded lead diffs and reviewer receipts into a separate graph store with a replay-only executor that fails on missing data. Disable live launches, messages, Inbox writes and seat claims in shadow. Normalize event ordering by slot and round. Compare against native decisions, including auto-pass versus explicit owner approval, manual continuation, paused time, cap exhaustion and changed work after pass.

**Live pilot.** Enable only selected LangGraph reviews after parity. Adapt the prototype coder node to await the existing lead's first diff. Deliver fixes through the existing pending-message queue when ready. Enforce cross-family selection, enabled models, parent links and read-only role fences before launch. Preserve delegation caps through `app/Sources/OneRoofCore/Delegation.swift`. Validate one structured final verdict per slot, round and diff. A substring in captured output cannot establish PASS. Treat incomplete, conflicting and timed-out receipts as explicit errors. Freeze active deadlines during pause. Wire plan and end from explicit lifecycle events, deduplicated by session, trigger, generation and slot. Hold completion until end checks resolve. Test these new triggers against declared fixtures separately from historical parity.

**Gate.** Run `(cd app && swift test --filter CrewBridgeTests)` and `(cd orchestration && uv run pytest -q tests/test_review_parity.py tests/test_gate_races.py)`. Run the soak below for review, then the live smoke. Require one accepted answer across two processes, same-status file edits detected, no second lead, no premature pass and exactly three attempts in the three-round exhaustion fixture.

### Phase 3 · Factory, Objectives, Rotation and bounded Loops

Migrate straight pipelines and acyclic plans first, then parallel patterns, bounded back-edges, v2 gates and finally daemon loops. Use separate flags. Extend the contract before admitting v2, live retries, non-review resume and loop invocations. Validate unique IDs, existing dependencies, cycle bounds, finish policy and budgets at compile time. Stop generating or parsing `<role>-<n>` on new runs. Keep stable node IDs and separate round, branch and attempt counters. Preserve legacy IDs for historical playback.

Use `Send()` for ready work subject to seat reservations. Merge outputs by branch key, accept identical duplicates and surface conflicting receipts. Scope boolean OR failure reduction to one attempt group. Join all required successes once, including uneven-depth diamonds. Replace unconditional `run_step` success with verified exit and artifact contracts. Bound retries by per-node attempts, backoff, wall time and remaining cost. Reconcile a dead child without a marker. On quota exhaustion checkpoint handoff, close or detach the confirmed old worker safely, reserve the eligible replacement and resume only that step. Unknown spend under a hard cap blocks admission. Preserve scheduled-run opt-out and app-closed behavior.

**Gate.** Run `(cd app && swift test --filter FactoryGraphTests)` and `(cd orchestration && uv run pytest -q tests/test_factory_v2.py tests/test_objective_rotation.py tests/test_loop_adapter.py)`. Soak all five patterns, nested conditions, gate timeout, failed finish, duplicate worker, lost marker, retry exhaustion, concurrent app/daemon fires and no-seat rotation. Require identical selected edges, budgets and final evidence, no repeated successful sibling and one launch per claimed fire. Smoke a real two-step dependency and a failed check in isolation.

### Phase 4 · Event-driven progress and RunReplay

Use `app/roofd/Sources/roofd/Events.swift` and `app/roofd/Sources/roofd/Daemon.swift` as producers. Follow `events.jsonl` with a file watcher and durable cursor. Current kind/session/time fields need stable producer event IDs, attempt correlation and a terminal receipt with exit status and sealed artifact digest. Emit receipt after atomic verdict publication. Drain complete lines, persist before advancing the cursor, deduplicate rotated overlap and reconcile gaps against daemon state and durable artifacts. Wake a serialized thread worker for each relevant event. Use deadline timers for timeouts and one recovery scan on restart or gaps.

A done or exit signal alone cannot certify a verdict. Once terminal receipts cover every supported producer, classify missing sealed evidence immediately and remove the 90 s grace, settle delay and 3 s graph ticks in `app/Sources/OneRoof/AppModel.swift`. Replace blocking wait polling from `app/roofd/Sources/roofd/SessionCtl.swift` for migrated steps. Retain unrelated housekeeping, legacy consumers and phone transport until independently replaced.

Feed `app/Sources/OneRoofCore/Graph/RunReplay.swift` and `app/Sources/OneRoofWorkbench/Overlays/RunReplay.swift` directly from a read-only SQLite snapshot. Materialize a versioned relational checkpoint view via the sidecar's saver reader, keyed by thread, namespace and checkpoint ID with parent, step, node, branch, timing, wire, status and sanitized evidence references. Backfill missing rows from history after crashes. Swift reads the projection without interpreting Python serialization. Map stable IDs onto the Factory canvas, handle forks and unknown versions explicitly. Playback has no executor.

**Gate.** Run `(cd app && swift test --filter RunReplayCheckpointTests)` and `(cd orchestration && uv run pytest -q tests/test_event_recovery.py)`. Inject partial lines, truncation, rotation, duplicate exits, publication races and daemon restarts. Require one transition per receipt, no graph polling, zero launches during replay and matching canvas history after reopening. Measure local event-to-decision p95 below one second excluding agent runtime as a proposed cutover target.

### Phase 5 · Localhost export and optional retirement

Use `app/Sources/OneRoofCore/Graph/Graph.swift` for Studio identity and the canonical recipe or design for semantics. Export a schema-versioned manifest, normalized graph, role and tool capability references, budgets, gate definitions, compiler lock, fixture inputs and generated Python entry point exposing the compiled StateGraph. Keep layout optional. Resolve workspace, executor, policy and DB at launch. Exclude machine paths, credentials, session history and executable content from untrusted imports. Validate custom nodes against an installed adapter registry. Block unsupported nodes with precise diagnostics and keep export coverage incomplete until every supported Studio and Factory construct round-trips.

Provide a standalone runner with scripted mode and a local deployment binding to loopback only. Live mode requires an authorized local executor and visible daemon sessions. Use the same compiler, reducers, interrupt IDs, invocation and resume protocol as the desktop. Start a fresh thread by default. Transfer an active run only with a quiesced source, consistent backup, compatible versions, verified effects and exclusive ownership transfer.

**Gate.** Run `(cd app && swift test --filter GraphExportTests)` and `(cd orchestration && uv run pytest -q tests/test_localhost_export.py)`. In a clean environment with Swift absent, load every exported fixture, compare graph digest, branches, outputs and gates to desktop, restart the localhost process mid-interrupt and resume once. Verify a missing executor fails closed. Require a successful rollback drill and two consecutive release cycles with no unexplained parity differences, duplicate effects or lost decisions before considering removal of any native loop. Retain native operation wherever the sidecar remains optional and preserve old-row readers.

## Soak and live proof

Add the following harnesses before their respective cutovers. These commands define future acceptance tests. Run the first for Phase 2 and the second from Phase 3 onward.

```sh
(cd orchestration && uv run pytest -q tests/test_parity_soak.py -k review)
(cd orchestration && uv run pytest -q tests/test_parity_soak.py)
```

Use 1,000 deterministic seeds per flow with shuffled completions, repeated receipts, crash points before and after launch acknowledgement and gate commit, stale evidence and exhausted seats. Compare native recorded traces with both opt-in engines (OpenAI Agents SDK and LangGraph) by logical outcome, required roles, side-effect count, selected wires and remaining budgets. Follow with a 24-hour shadow soak. Require zero unexplained mismatches, duplicate writes, hidden children or metered fallbacks. Report sample counts, latency, memory, store growth and seat minutes against Phase 0. An empty soak cannot pass.

For the live smoke use a disposable Git repository, isolated daemon profile, explicitly eligible subscription seats and a bounded task. Observe `roof events` and the One Roof tree. Launch a lead and two reviewers through the picker, force one finding then a pass, restart the sidecar at Inbox, edit a tracked file without changing its status and confirm stale approval fails. Review again and race two approvals. Confirm one terminal receipt, matching child IDs, no orphan reservations and zero additional edits. Repeat with no eligible seats and with the SDK flipped during a gate. Record evidence without raw prompts. A scripted demo cannot satisfy this gate.

## Risk and rollback matrix

| Risk or trigger | Containment and recovery | Proof before re-enable |
|---|---|---|
| Missing, incompatible or damaged sidecar | Develop with frozen `orchestration/uv.lock` and `orchestration/pyproject.toml`. Distribute a versioned, signed and notarized optional runtime with a relocatable interpreter and bundled environment. Test clean offline installation and each supported architecture. Probe versions before admission. Keep the previous compatible runtime. | Native launch works without Python. Reject modified executables and unsupported protocols. Restore a pending gate with the pinned build. |
| Bridge crash, disk full or locked SQLite | Stop new effects, preserve files and receipts, recover the last consistent checkpoint and reconcile daemon intent before continuing. Never reset storage automatically. | Kill at each effect boundary and verify no repeated launch or missing decision. |
| Concurrent Inbox, stale diff or delayed mobile command | Claim by revision, check evidence again, expire obsolete cards and retain decision receipts. | Two clients produce one transition. An old answer cannot unlock a later gate. |
| Seat exhaustion, runaway fan-out or missing fences | Enforce global and per-lead limits before Send, queue eligible work and block unfenced reviewers. No automatic API substitution. | Reconcile reservations and visible children after cancellation, rotation and restart. |
| Event or replay regression | Disable event admission for affected runs, reconcile from durable receipts and restore the compatible graph driver under one lease. Disable replay independently. | Gap and overlap tests pass with identical checkpoint order. |
| Parity regression or operator rollback | Flip to `native` immediately for new runs. Disable affected graph admissions, checkpoint or pause existing threads and allow already running effects to settle. Keep graph-owned rows excluded from native ticks. | Start a native run with the sidecar absent, restore the pinned runtime and resume the original thread exactly once. |

**Zero-loss rollback means preserving ownership and evidence.** Do not translate an in-flight Python stack into a guessed Swift phase. If the sidecar is unavailable, show the last confirmed state and a pending recovery action. Keep the database, evidence, bindings and decision receipts intact. Resume with a compatible runtime or explicitly close and fork from verified outputs after all effects are reconciled. Re-enable one flow at a time after its gate passes.
