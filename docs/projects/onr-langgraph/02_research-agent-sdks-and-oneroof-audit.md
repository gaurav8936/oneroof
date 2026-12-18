# Agent SDKs vs. One Roof's Orchestration Layer: Research & Code Audit (ONR-124)

**Status:** Research & Audit · **Date:** 2026-12-17 · **Workstream:** ONR-LANGGRAPH

> **One line:** One Roof already copies the OpenAI Agents SDK's ideas (a lead, agents as tools, a bounded review loop) and already has most of a graph engine (`TransitionEngine`, `DagRunner`, the Factory canvas, a LangGraph importer). But its control flow is split across at least six hand-written state machines, all driven by one 1-second timer and by files on disk. The migration should merge them into one checkpointed graph runtime with LangGraph semantics. It should not add a vendor SDK.

Linear: ONR-124 (project ONR-LANGGRAPH), cross-linked to the Zibajoon blog post.
Companion docs in this folder: `01_*` (Research Subagent 1, if present). This is `02`.

---

## 0. How to read this document, and what was verified

| Part | Source | Verified how |
|---|---|---|
| §3–§5 One Roof audit | The code in this worktree (branch `wt/onr-langgraph/graph-migration`, HEAD `d3e3face`) | Every finding cites `repo-relative/path:line`, read on 2026-12-17 |
| §1–§2 SDK deep dives, §6 graph-framework facts | Public docs of each SDK | **Not re-checked live on 2026-12-17.** WebSearch and WebFetch were refused in this session (a researcher subagent was refused too). These sections are written from the SDKs' public documentation as of mid-2026. Version numbers are left out on purpose. Every fact marked ⚑ must be checked against the URL in §8 before the Zibajoon blog post quotes it. |

Following the house rule (*a code-read risk is "unproven" until a test or soak shows it*), every bug or friction point in §5 is labelled **Proven** (the code itself shows it, e.g. two copies of the same logic) or **Unproven** (found by reading the code; needs a test). None is given a severity of "High".

---

## 1. OpenAI Agents SDK (`openai-agents`)

### 1.1 Core primitives

| Primitive | What it is | Notes |
|---|---|---|
| `Agent` | An LLM with `instructions`, `tools`, `handoffs`, an optional `output_type` (a structured final answer), a `model`, and `input_guardrails` / `output_guardrails` | A plain dataclass. Cloning an agent with `.clone()` is common. |
| `Runner` | Runs the agent loop: `Runner.run()` (async), `run_sync()`, `run_streamed()` | `max_turns` caps the loop and raises `MaxTurnsExceeded` ⚑ |
| **Handoffs** | Another agent listed in `handoffs=[…]`. The model sees it as a tool named `transfer_to_<agent_name>`. Calling it **switches the active agent**, and the conversation continues under the new one | `handoff()` adds `on_handoff`, `input_type` and `input_filter` (for example, removing tool calls from the history it passes on) |
| **Agents as tools** | `agent.as_tool(tool_name=…, tool_description=…)`: the parent calls a specialist as a nested run and **keeps control**. Only the specialist's final output comes back | This is the "manager" pattern. Handoffs are the "decentralised" pattern |
| `InputGuardrail` / `OutputGuardrail` | Functions (often a small agent) that return `GuardrailFunctionOutput(tripwire_triggered=…)`. A trip raises `InputGuardrailTripwireTriggered` / `OutputGuardrailTripwireTriggered` | Input guardrails run only for the *first* agent; output guardrails only on the *final* output. Input guardrails run alongside the agent by default (newer releases let them block first ⚑). Newer releases also add **tool guardrails** ⚑ |
| `RunContextWrapper[T]` | Local, typed context (a dependency-injection bag) passed to tools, hooks and guardrails. **Never sent to the LLM** | This is the only state the SDK keeps besides the conversation |
| **Sessions** | Automatic conversation memory across runs: `SQLiteSession`, plus other backends (SQLAlchemy, Redis, OpenAI Conversations) ⚑ | Memory means *message history*, not workflow position |
| **Tracing** | On by default. Every run, LLM call, tool call, handoff and guardrail is a span exported to the OpenAI Traces dashboard. `add_trace_processor()` adds other backends; an environment variable turns it off ⚑ | Very good observability out of the box, tied to OpenAI's dashboard |
| **MCP** | `MCPServerStdio`, `MCPServerSse`, `MCPServerStreamableHttp`, plus `HostedMCPTool` (the Responses API calls the server) ⚑ | Tool lists can be cached and filtered |
| **LiteLLM layer** | `LitellmModel` / the `litellm/<provider>/<model>` prefix runs non-OpenAI models through LiteLLM ⚑ | Still API keys and per-token billing |
| Human-in-the-loop / durability | Newer releases add tool approval with a serialisable run state that can be resumed ⚑. Temporal ships an OpenAI Agents SDK integration for durable runs ⚑ | Without these, a run is an in-process `await` |

### 1.2 Mental model

**The model decides the control flow.** `Runner` loops: call the LLM, then:

- final output → stop;
- a handoff → swap the active agent;
- tool calls → run them, append the results, loop again.

`max_turns` is the only hard limit. The *graph* of who can talk to whom is fixed by the `handoffs` and `as_tool` lists, but **which edge is taken, and how often, is decided by the model at run time**. Guardrails sit on the run's edges (the first input and the final output) as checks that can trip. State is (a) the message history (in memory or a Session) and (b) a `RunContextWrapper` object the developer controls. **No first-class "where am I in the workflow" state exists** to checkpoint.

### 1.3 Strengths

- Very little surface: three ideas (agent, tool, handoff) cover most multi-agent shapes.
- Built-in, zero-config tracing with handoff and guardrail spans.
- `as_tool()` is the cleanest way to say "a manager stays accountable and calls specialists".
- Guardrails make "check the output before it leaves" a named, testable part.
- Python and TypeScript versions; MCP built in; non-OpenAI models through LiteLLM.

### 1.4 Failure modes at scale

| Failure mode | Why it happens | Effect on a One Roof–style workload |
|---|---|---|
| **Hidden control flow** | Routing lives in prompts and the model's tool choices; nowhere in code says "after review FAIL go to fix" | A review → fix → review cycle cannot be read, linted or diffed. It can only be seen in traces afterwards |
| **Non-deterministic loops** | Only `max_turns` bounds the loop, counting *every* turn, not "rounds of review on this change" | It cannot express "at most 3 review rounds *per change*, then ask the owner" (One Roof's ONR-83 rule). A runaway critique loop ends with an exception, not a decision |
| **Hard to resume a workflow after a crash** | A run is an `await` in one process. Sessions keep messages, not the node you were at. Resuming needs the newer run-state feature or Temporal ⚑ | One Roof's runs last hours (coder turns, reviewer rounds, nightly loops) and outlive app restarts. An in-process loop is the wrong unit |
| **API-key billing** | Every model call is a metered Platform API call, including through LiteLLM | It cannot drive the flat-rate subscriptions One Roof is built around (Claude Max, ChatGPT/Codex plans, Kimi Code, Antigravity), as noted in `docs/architecture/20261212_session-orchestrator-and-adversarial-review.md:23` |
| **Agents are API calls, not CLIs** | An SDK `Agent` is a model plus tools. It is not a long-running coding CLI with its own terminal, permission prompts and worktree | One Roof's units are *sessions* (PTYs held by `roofd`). Wrapping each CLI as a "tool" hides the terminal, the very thing the owner watches |
| **Tracing is tied to one vendor** | The default exporter is OpenAI's dashboard | One Roof's own Subagents / Review / Inbox views would duplicate it |

---

## 2. Claude Agent SDK (Anthropic)

### 2.1 Core primitives

| Primitive | What it is | Notes |
|---|---|---|
| **Claude Code as a library** | Renamed from the "Claude Code SDK" in 2025. Packages `claude-agent-sdk` (Python) and `@anthropic-ai/claude-agent-sdk` (TS). **It spawns and drives the Claude Code runtime underneath** ⚑ | You get Claude Code's whole harness (tool loop, context compaction, permission engine) |
| `query()` | Async iterator over typed messages (assistant, tool use, result with cost and usage). Python also has `ClaudeSDKClient` for interactive two-way sessions ⚑ | Options: system prompt (incl. the `claude_code` preset), `allowed_tools`/`disallowed_tools`, `cwd`, `model`, `max_turns` |
| **Built-in tools** | Read, Write, Edit, Bash, Glob, Grep, WebFetch, WebSearch, the Task/Agent subagent tool, todo tools ⚑ | Coding-grade tools for free; no tool schema to write |
| **Hooks** | Callbacks on lifecycle events: `PreToolUse`, `PostToolUse`, `UserPromptSubmit`, `Stop`, `SubagentStop`, `PreCompact`, and (TS more fully than Python) `SessionStart`/`SessionEnd`/`Notification` ⚑ | A `PreToolUse` hook can deny or rewrite a tool call. A `Stop` hook can block stopping and push the agent on |
| **Permissions** | Modes `default`, `acceptEdits`, `plan` (read-only planning), and a mode that skips every prompt. Plus a `canUseTool` / `can_use_tool` callback that allows, denies or rewrites each call ⚑ | Fine-grained, in-process policy |
| **Subagents** | Declared with `agents={name: AgentDefinition(description, prompt, tools, model)}` and called through the Task/Agent tool. Each has **its own context window**; only its final message returns to the parent ⚑ | Subagents do not nest further ⚑ |
| **Sessions** | `resume=<session_id>` continues a past conversation; `fork_session` / `forkSession` branches it ⚑ | Conversation-level resume, stored as Claude Code transcripts |
| **MCP** | External servers (stdio / SSE / HTTP) and **in-process SDK MCP servers** (`create_sdk_mcp_server` + `@tool`) ⚑ | Custom tools run in your own process |
| **Skills** | `SKILL.md` folders, loaded when `setting_sources`/`settingSources` includes the project or user settings, and called through the Skill tool ⚑ | The same skills One Roof's kit already syncs |
| Auth & providers | Anthropic API key, or Amazon Bedrock / Google Vertex. Anthropic's docs say third-party products should not offer claude.ai-subscription login for their own agents unless approved ⚑ | Built for API billing; One Roof instead drives the **CLI** under the owner's own subscription |

### 2.2 Mental model

**A single-vendor agent loop with rich hooks and subagent delegation.** One Claude loop owns control flow (the model decides, as in the OpenAI SDK). The harness wraps it: hooks see and can veto every step, the permission engine gates every tool, compaction keeps the context alive, and subagents give the lead isolated helpers. Control flow is still *model-driven inside one process*. The developer's levers are **intercepting** (hooks, `canUseTool`) and **resuming** (session IDs), not **drawing edges**.

### 2.3 Strengths

- The strongest coding harness available as a library: the same tools and compaction as Claude Code.
- Hooks give deterministic checkpoints *inside* a model-driven loop. A `Stop` hook is effectively a "don't finish until X" guardrail.
- `canUseTool` is the right shape for a supervisor UI (One Roof's Inbox).
- Session resume and fork are real conversation-level persistence.
- In-process MCP servers mean no extra processes for custom tools.

### 2.4 Failure modes for One Roof

| Failure mode | Detail |
|---|---|
| **Tied to Anthropic** | Subagents are Claude subagents. A Codex, Kimi, Gemini or Antigravity helper cannot be an `AgentDefinition`. One Roof's whole point is cross-family crews (`app/Sources/OneRoofCore/SessionOrchestration.swift:328-336`: the reviewer *must* be another vendor family) |
| **Subagent state is hidden** | A subagent's inner turns exist only in transcripts. The parent sees the final message. One Roof's rule is the opposite: every helper is a visible session (`app/Sources/OneRoofCore/Delegation.swift:3-9`; ONR-115 standby companions at `app/Sources/OneRoof/AppModel+ReviewOrchestrator.swift:53-78`) |
| **Mixed-vendor crews are hard to orchestrate** | Nothing in the SDK can say "Claude leads, Codex reviews, Kimi verifies, at most 3 rounds per change", because only one vendor's loop exists |
| **Workflow position is not durable** | `resume` restores a *conversation*, not "round 2 of change 3, waiting on reviewer B". The same gap as §1.4 |
| **Billing model** | Built for API keys / Bedrock / Vertex. One Roof's $0-marginal subscription seats run the *CLI*, not the SDK |
| **One Roof already overrides its subagents** | Managed delegation turns Claude's own subagent tool *off* with `--disallowedTools Task Agent` (`app/Sources/OneRoofCore/Delegation.swift:42-45`), so `roof session delegate` is the only way to start a helper. The SDK's subagent model is exactly what One Roof replaces |

---

## 3. One Roof today: what mirrors which SDK primitive

The design doc says it directly: *"One Roof mirrors OpenAI Agents SDK primitives (Lead Orchestrator, Agents-as-Tools multi-model delegation with a subscription-first billing guard, and a bounded cross-family adversarial review loop) natively over `roofd`"* (`docs/architecture/20261212_session-orchestrator-and-adversarial-review.md:5`, decision at `:21-25`).

> **"Mirrors" means imitates, not uses (2026-12-17).** One Roof has no dependency on the OpenAI Agents SDK: no Swift package and no Python package. The SDK's ideas were re-implemented in Swift. That native engine stays the default in the three-way switch (native · OpenAI Agents SDK · LangGraph); see [00_three-way-engine-switch.md](00_three-way-engine-switch.md).

### 3.1 Lead orchestrator ≈ `Agent` + `Runner`

- The "lead" is an ordinary One Roof session (a CLI agent in a `roofd` PTY). Its orchestration state hangs off the session as `Session.orchestration: SessionOrchestration?` (`app/Sources/OneRoofCore/Session.swift:216`), a ~30-field Codable struct (`app/Sources/OneRoofCore/SessionOrchestration.swift:114-165`).
- Auto routing (`Router.suggest`) picks the lead (`autoRouted`, `routingReason` at `SessionOrchestration.swift:115-116`). This plays the part of a triage agent's handoff, except **code** makes the choice before launch, not the model.
- There is no `Runner` loop object. The "runner" is the app's 1-second heartbeat (§4.1).

### 3.2 Delegation roster ≈ `agent.as_tool()`

- `DelegationSlot` is "one authorized helper coding agent/model in a session's Agents-as-Tools delegation pool" (`app/Sources/OneRoofCore/SessionOrchestration.swift:87-111`).
- `OrchestrationPlanner.buildDelegationRoster` puts subscription seats first, ordered other-vendor-first, and adds metered OpenCode/hosted models only when `allowMeteredAPI` is set: the **billing guard** (`SessionOrchestration.swift:339-404`).
- **The "tool" is a prompt.** In the default mode (Crew subagents `off` / "Model") the roster is *advice* added to the lead's opening message (`SessionOrchestration.swift:407-425`): *"delegate via `run-agent` / `roof session` …"*. Nothing enforces it.
- **Managed mode (ONR-86) is the real `as_tool()`:** one door, `roof session delegate --agent A[:model] -- <task>` (`app/roofd/Sources/roofd/SessionCtl.swift:122-200`). It checks the Crew policy (`app/Sources/OneRoofCore/Delegation.swift:25-40`), reserves a slot in a file-locked lifetime ledger (`Delegation.swift:112-189`), starts the helper headless (`Delegation.swift:12-23`) as a *child session*, and returns its id. The lead then calls `roof session wait <id> --for-exit` and `roof session capture <id>` (`Delegation.swift:95-105`). That is exactly `as_tool()`: call, block, read the final output, with the helper visible as a session.

### 3.3 Bounded adversarial review loop ≈ `OutputGuardrail` + `max_turns`

- `ReviewLoopPhase`: `inactive · awaitingDeliverable · reviewing · fixing · passed · needsDecision · paused` (`app/Sources/OneRoofCore/SessionOrchestration.swift:6-33`), annotated *"Mirrors OpenAI Agents SDK bounded review-guardrail loops"* (`:5`).
- The bound is **per change** (`roundLimit`, `roundsThisChange`, `canStartReviewRound` at `SessionOrchestration.swift:155, 167-168, 283-286`). This is stricter and more useful than `max_turns`.
- The guardrail's "tripwire" is a structured verdict file (`VERDICT: PASS|FINDINGS` + `SUMMARY:`), parsed strictly (`SessionOrchestration.swift:481-506`). A malformed verdict is `.error` and never passes.
- Unlike an SDK output guardrail, a FINDINGS verdict does not raise. It **routes back** to the coder (`coderFixPrompt`, `SessionOrchestration.swift:516-533`; sent at `app/Sources/OneRoof/AppModel+ReviewOrchestrator.swift:639-649`). That is a conditional edge, not a tripwire.

### 3.4 Crew (ONR-85) ≈ roles a graph would declare

`CrewSetup` = lead + companions (role-tagged checkers) + subagent policy (`app/Sources/OneRoofCore/Crew.swift:99-143`). Companion triggers are `plan`, `eachChange` and `end`, but **only `eachChange` runs**. `plan` and `end` are "recorded but say 'not run yet'" (`Crew.swift:11-29`). In graph terms, these are edges whose source events (plan written, session done) have no node to fire them yet.

---

## 4. Every hand-written state machine, polling loop and coordination mechanism

### 4.1 The heartbeat: one timer drives every orchestrator

`app/Sources/OneRoof/AppModel.swift:298-317`: one `Timer` fires every 1 s, and modulo arithmetic spreads about fifteen subsystems across it:

| Cadence | Calls | Line |
|---|---|---|
| every 3 s | `tickObjectives`, `tickFactory`, `deliverPendingMessages`, `applyIssueRequests`, `tickAdversarialReviewLoops` | `AppModel.swift:303` |
| every 30 s | `tickSchedules` (app-side), `refreshSeats`, `checkRoofdOwner` | `:304, :306, :308` |
| every 15 s | `closeChildrenOfEndedParents` (ONR-62), `refreshLoopInbox` | `:312-313` |
| every 60 s | idle/orphan sweeps, `tickCommitWatch` | `:307, :309` |
| every 1 s | `tickPhoneRequests` (ONR-98) | `:311` |

Every orchestrator is therefore a **"look at the world, decide, act" function run on a timer, on the main actor**, re-reading its state from scratch each tick. Nothing is event-driven: no orchestrator wakes because a reviewer *finished*; it notices up to 3 s later (or 90 s later, see §5).

### 4.2 Inventory

| # | Machine | States / transitions | Driven by | State lives in | Coordination medium |
|---|---|---|---|---|---|
| 1 | **Review loop** (LAB-3139, ONR-19/44/48/65/67/83/108/115/116) | 7 phases (`SessionOrchestration.swift:6-14`). Transitions written in **7+ places**: `beginRound` (`:177-183`), `ownerSendsFindingsOn` (`:187-193`), `phaseOnResume` (`:197-204`), `phaseAfter` (`:219-225`), `startAdversarialReviewRound` sets `.reviewing` (`AppModel+ReviewOrchestrator.swift:564`), the poll sets `phaseAfter` (`:635`), pause/resume (`:165-175`), stop (`:177-187`) | 3 s tick (`AppModel+ReviewOrchestrator.swift:14-32`) | `Session.orchestration` (SQLite session store) + **process-static** dictionaries `reviewDiffChecksInFlight` (`:11`), `worktreeScanAt` (`:312`), `workspaceRepoCache` (`:341`) | `verdict.md` / `verdict-<agent>.md` files under a scratchpad review-loops folder (`:479-498`). Readiness = "reviewer finished, or file untouched for 10 s" (`SessionOrchestration.swift:510-514`) plus a 90 s grace (`AppModel+ReviewOrchestrator.swift:575, 588`) plus a 15 min reviewer timeout (`app/Sources/OneRoofCore/ReviewHold.swift:8-11`) |
| 2 | **Objectives / plan runner** | `Objective.Status`: `draft → planning → review → running → done / failed` (`app/Sources/OneRoofCore/Objectives.swift:6`). Step states `waiting / ready / running / done / failed` derived each tick (`Objectives.swift:159-166`) | 3 s tick (`app/Sources/OneRoof/AppModel+Objectives.swift:93-118`) | `Objective` rows (store) | The planner writes a Markdown plan with an `oneroof-plan` JSON block (`Objectives.swift:127-137`). Steps report through **marker files** `<step>.done` / `<step>.failed` (`Objectives.swift:176-196`; prompt at `AppModel+Objectives.swift:182`) |
| 3 | **Rotation** (inside Objectives) | `rotating[step]` → handoff file appears → close, re-route, restart (`AppModel+Objectives.swift:136-173`) | same tick | `Objective.rotations/rotating` (`Objectives.swift:25-27`) | `<step>.handoff` file + a message typed into the live agent (`:169-171`) |
| 4 | **Factory v1** (recipes) | `FactoryRun.Status` `review/running/passed/failed/stopped/waitingGate` (`app/Sources/OneRoofCore/Factory.swift:71-83`). `FactoryRunner.decide` → `wait / addRound / split / runFinishLine / end / gate` (`Factory.swift:281-363`) | 3 s `tickFactory` (`app/Sources/OneRoof/AppModel+Factory.swift:201-283`) | JSON per run (`Factory.swift:420-441`) **and** the Objective it compiles into | Compiles into an **Objective plan**. Rounds are new steps `<role>-<n>` **appended** to the plan (`Factory.swift:189-200, 376-381`; `AppModel+Factory.swift:228-233`). Verdicts in `<step>.verdict`, handoffs in `<step>.handoff.md`, fan-out parts in `parts.json` |
| 5 | **Factory v2 / `TransitionEngine`** | A real declarative engine: stages, transitions with conditions (`output`, `verdict`, `rounds_left`, `budget_left`, `gate_answer`, `all/any`), joins (`waits_for`), gates, budget (`app/Sources/OneRoofCore/RecipeV2.swift:916-1014`) | `FactoryRunnerV2.decide` in the same 3 s tick (`Factory.swift:637-697`) | `FactoryRun.V2Info.state: RecipeRunState` (`Factory.swift:121-140`; `RecipeV2.swift:919-944`) | Still compiles each stage into **Objective plan steps** and still waits on marker files |
| 6 | **`DagRunner`** (agent design) | DAG with fan-out/join, retries, tier climbing, budget, **checkpoint/resume** (`app/Sources/OneRoofCore/AgentDesign/DagRunner.swift:3-11, 206-226, 250-272`) | Called from Agent Design rehearsal (`app/Sources/OneRoofCore/AgentDesign/DesignRun.swift:203, 242`) | `DagCheckpoint` | **Virtual clock, staged executors: it does not drive live sessions** |
| 7 | **Loops** (LAB-677) | `LoopDecision`: `wait / runCheck / startRound(n) / needsYou / done / stop` (`app/Sources/OneRoofCore/Loops.swift:365-412`). Pure controller; limits on rounds, time and "same failure N times" (`:399-405`) | **roofd** 30 s thread (`app/roofd/Sources/roofd/Scheduler.swift:30-37, 50`) → `LoopEngine.tick` (`app/roofd/Sources/roofd/LoopEngine.swift:22-43`) | Loop JSON + `rounds.jsonl` + outcome ledger (`LoopEngine.swift:115-120, 156-168`) | Holder socket `info` probes (`LoopEngine.swift:72-77`), a check command's exit code, the loop worktree |
| 8 | **Schedules** (LAB-23/254, ONR-111) | `Schedule`: `tonight / nightly / every(minutes)` (`app/Sources/OneRoofCore/Schedules.swift:8-14`); `ScheduleClock.action` → `run / missed / nothing` (`:156-159`) | **Two copies:** roofd `Scheduler.tick` every 30 s (`Scheduler.swift:47-96`) *or* app `tickSchedules` (`app/Sources/OneRoof/AppModel+Engines.swift:286-311`), switched by `roofdRunsSchedules` | Session store schedule rows | `.every` schedules on a live session type the message again: **two copies** of `loopRound` (`Scheduler.swift:100-119`; `AppModel+Engines.swift:169`) |
| 9 | **Crew standby companions** (ONR-115) | Once per session: `standbyStartedAt == nil` → start the missing companions (`AppModel+ReviewOrchestrator.swift:17-21, 56-78`) | review tick | `standbyStartedAt` (`SessionOrchestration.swift:150`) | Visible child sessions; the first round reuses them (ONR-56 reuse decision at `AppModel+ReviewOrchestrator.swift:512-544`) |
| 10 | **Pending-message delivery** | Messages queued while the agent is busy, sent when `Session.canDeliver` (`AppModel+ReviewOrchestrator.swift:657-668`; `app/Sources/OneRoof/AppModel+Work.swift:456-459`) | 3 s tick | `Session.pendingMessages` | Typing into the PTY through `runtime.submit` |
| 11 | **Phone requests** (ONR-98) | Request → in flight → result / expired (`app/Sources/OneRoofCore/PhoneRequests.swift:3-8, 169-171`) | **1 s** tick (`app/Sources/OneRoof/AppModel+PhoneRequests.swift:7-28`) | A folder of JSON files + `app.json` heartbeat | Files; nothing happens while the app is closed (`PhoneRequests.swift:7-8`) |
| 12 | **Delegation ledger** | reserve → confirm / release, with `AfterFailedStart` `started / neverStarted / unknown` (`app/Sources/OneRoofCore/Delegation.swift:71-89, 165-188`) | Each `roof session delegate` call | One JSON per lead under `flock` (`Delegation.swift:150-163`) | File lock + `roofd` list polling, 6 tries × 0.5 s (`app/roofd/Sources/roofd/SessionCtl.swift:181-188`) |
| 13 | **Parent-ended sweep** (ONR-62) | Children close when their parent ends | 15 s tick (`AppModel.swift:312`; `AppModel.swift:1569`) | — | `parentSessionId` links |
| 14 | **`roof session wait`** | Busy-poll `info` / `read` every 250 ms until text, port, idle or exit (`app/roofd/Sources/roofd/SessionCtl.swift:231-276`) | The caller's process | — | `roofd` socket |

**Count:** at least **six separate "repeat until a check passes" implementations**:

1. the review loop (per-change rounds);
2. Factory v1 `makerChecker` / `loopUntilCheck` (`Factory.swift:342-349, 366-374`);
3. `TransitionEngine`'s `rounds_left` (`RecipeV2.swift:994`);
4. Loops' `LoopController` (`Loops.swift:396-411`);
5. `Schedule.every` live rounds (`Scheduler.swift:100-119`);
6. `DagRunner` back-edges (`DagRunner.swift:3-6, 55-57`).

There are also **four separate "wait for a session to finish" signals**:

1. `item.status == .done` on the app side (`AppModel+ReviewOrchestrator.swift:277`);
2. marker files (`Objectives.swift:176-196`);
3. holder `info` probes (`LoopEngine.swift:72-77`);
4. `roof session wait` (`SessionCtl.swift:231`).

---

## 5. Pain points and concrete bugs/friction from the imperative state machines

### 5.1 Structural (Proven: visible in the code as written)

1. **Phase transitions are scattered.** `reviewPhase` is assigned in `SessionOrchestration.swift:192, 269` and in `AppModel+ReviewOrchestrator.swift:169, 171, 180, 564, 635`. The legal transitions are spread across `phaseAfter`, `phaseOnResume`, `manualRound`, `canStartReviewRound` and guard clauses like `[.awaitingDeliverable, .fixing, .passed, .needsDecision].contains(...)`, repeated at `AppModel+ReviewOrchestrator.swift:19` and `:294`. No transition table exists to lint, draw or test as a whole. Review rounds R2–R11 in the comments (e.g. `SessionOrchestration.swift:153-160, 185-186, 195-196`) are mostly fixes to edge transitions.
2. **Schema drift through optional fields.** `SessionOrchestration` has 13 or more fields documented as "nil on sessions saved before ONR-xx" (`SessionOrchestration.swift:130-165`). Parallel legacy paths remain (`reviewerAgent`/`dualReview`/`secondReviewerAgent` vs `crew`, `CrewSetup.from` at `Crew.swift:125-137`). In `startAdversarialReviewRound`, the agents are picked by **two code paths** (`AppModel+ReviewOrchestrator.swift:460-478`).
3. **Patterns don't compose.** Each repeat-until-pass loop (§4.2) has its own counter, cap, send-back prompt and verdict format:
   - review: `VERDICT: PASS|FINDINGS` (`SessionOrchestration.swift:474-477`);
   - Factory: `VERDICT: PASS|FAIL` + `PICK:` (`Factory.swift:269-273`);
   - Loops: a check's exit code.

   Reusing "maker → cross-family checker, 3 rounds" inside a Factory recipe *and* as a session's Crew *and* as a nightly Loop means three implementations.
4. **Factory rounds are plan surgery, not graph edges.** Repeating patterns are run by **appending** new `PlanStep`s with ids `<role>-<n>` to the Objective (`Factory.swift:189-200, 376-381`; `AppModel+Factory.swift:228-233, 271-274`) and flipping `o.status` back to `.running`. The run's position is therefore encoded in step-id suffixes. `FactoryRunner.decide` recovers the last checker by rebuilding the id string (`Factory.swift:340`), and the role by splitting on `-` (`Factory.swift:310, 335`).
5. **Two engines run in the same field.** Factory v2 already has a declarative `TransitionEngine` (`RecipeV2.swift:946`), but it can only run by compiling stages into Objective steps and waiting on Objective marker files (`Factory.swift:655-672`). The graph engine sits on top of the plan runner instead of replacing it.
6. **The best engine isn't live.** `DagRunner` has retries, tier climbing, joins and **checkpoint/resume** (`DagRunner.swift:7-10, 206-226, 266-272`), but it runs on a virtual clock with staged executors (`DesignRun.swift:242`). The live paths (Objectives, Factory) have **no retries**: one failed step fails the whole objective (`Objectives.swift:192`), and the Factory turns that into `end(.failed)` (`Factory.swift:327-330, 656-659`).
7. **Schedules exist twice.** Firing logic is in both roofd (`Scheduler.swift:47-96`) and the app (`AppModel+Engines.swift:286-311`), and `loopRound` exists in both (`Scheduler.swift:100`; `AppModel+Engines.swift:169`). Only a settings flag keeps them from both firing (`Scheduler.swift:4-7`).
8. **Process-static orchestration state.** `reviewDiffChecksInFlight`, `worktreeScanAt` and `workspaceRepoCache` are `static var`s on `AppModel` (`AppModel+ReviewOrchestrator.swift:11, 312, 341`). They are lost on restart and invisible to replay. This is fine for de-duplication, but it shows the orchestrator has no state model to put them in.
9. **Coordination through files with timing rules.** Verdict files (10 s settle, 90 s grace, 15 min hold), `.done/.failed/.handoff` markers, `parts.json`, phone-request JSON, and a `flock` ledger. Each has its own "is it complete yet?" rule, and none produces an event.
10. **A workspace path is hard-coded.** The review workspace is built as `projectsFolder + "labs/oneroof/scratchpad/review-loops/<id>"` (`AppModel+ReviewOrchestrator.swift:65, 479-480`). The public app's review loop is tied to one workspace layout. Objectives, by contrast, use `Workspace.sharedRoot` / `appSupport` fallbacks (`Objectives.swift:84-87`).
11. **The architecture doc no longer matches the code.** `docs/architecture/20261212_session-orchestrator-and-adversarial-review.md:48-50` says `passed` / `needsDecision` "stop loop" / "halt the loop deterministically". Since ONR-83, both *settle one change and keep watching*, and only `inactive` is terminal (`SessionOrchestration.swift:27-32`; `AppModel+ReviewOrchestrator.swift:23-25`). The doc's state list also leaves out `paused`.
12. **"Read-only reviewer" depends on prompt and mode unless fences are on.** Without ONR-108's fences, the reviewer runs in `.auto` permission mode (`AppModel+ReviewOrchestrator.swift:103-104`), and read-only is only Rule 1 of its prompt (`SessionOrchestration.swift:467`). With fences on, a fence is applied (`:105-111`), and an agent that can't be fenced (Kimi) is skipped with a reason (`:494-497`).
13. **Delegation is only advice in the default mode.** With Crew subagents `off`, the roster is prompt text (`SessionOrchestration.swift:412-425`). Only managed mode enforces a cap, and only Claude's built-in subagent tool can be switched off (`Delegation.swift:42-45`). Other vendors' built-in helpers are "flagged" after the fact (`Delegation.swift:8-9`).
14. **Crew triggers are declared but not wired.** `plan` and `end` companions are stored but never run (`Crew.swift:13-18, 28`).

### 5.2 Runtime risks (Unproven: found by reading the code; each needs a test or soak before a fix)

| # | Risk | Evidence | Test that would prove or clear it |
|---|---|---|---|
| U1 | **An objective step whose session dies without writing a marker stays `.running` forever.** `PlanRunner.state` is `.running` whenever `stepSessions[step]` is set and no result exists (`Objectives.swift:161-166`). `tickObjectives` has no liveness check (`AppModel+Objectives.swift:103-112`). v1 Factory runs only end through the minutes budget (`Factory.swift:322-324`) | Code path | Start a one-step objective, kill the agent's PTY before it writes `.done`, and watch the step/run state for one budget period |
| U2 | **The Factory dollar budget is not enforced while a run is live.** v1 `decide` checks only minutes (`Factory.swift:322`); its plan note honestly says so (`Factory.swift:222`). v2 checks `state.dollars = run.dollars ?? 0` (`Factory.swift:643`), but `run.dollars` is "nil = not measured yet" (`Factory.swift:114-115`). So v2's note "The run stops when either runs out" (`Factory.swift:618`) holds only once cost is measured | Code path | A v2 run with a $0.01 cap and an unmeasured agent: does it stop on dollars? |
| U3 | **Pausing a review may eat into the reviewer timeout.** `.paused` skips polling (`AppModel+ReviewOrchestrator.swift:28-29`). On resume, `age` is measured from `round.startedAt` (`:581`) against `ReviewHold.limit` (`ReviewHold.swift:10-11`), so a long pause can make the next poll `stopWaiting` at once | Code path | Pause during `.reviewing` for longer than the limit, resume, and check whether the reviewer is marked "not waited for" |
| U4 | **A finished reviewer is noticed up to ~90 s late.** "Finished without a verdict" requires `age > 90 s` (`AppModel+ReviewOrchestrator.swift:575, 588`), plus the 10 s settle for an open reviewer (`SessionOrchestration.swift:510-514`) | Code path | Time from verdict write → coder receives findings, measured over 20 rounds |
| U5 | **The worktree scan can starve the trigger.** For a session with a ticket or workstream key, every 30 s `maybeTriggerAdversarialReview` runs a workspace-wide git scan and **returns** without checking for a deliverable (`AppModel+ReviewOrchestrator.swift:224-247`). On those ticks no round can start, and the cost grows with the number of repos | Code path | Measure the trigger delay and the git process count with 10 keyed sessions and 50 repos |
| U6 | **Two-answers-judge and pipeline fail with no retry or send-back.** Any FAIL ends the run (`Factory.swift:350-353`) | Code path (by design in v1) | — (a design choice to revisit, not a bug) |
| U7 | **Parallel plain edges in an imported LangGraph are not parallel.** `TransitionEngine.after` takes the *first* transition that holds (`RecipeV2.swift:1010-1011`). The importer flags this as an unknown rather than guessing (`app/Sources/OneRoofCore/Graph/CodeImport.swift:504-506`) | Code path | Import a two-branch fan-out graph and run it |

### 5.3 Why this is hard to replay or resume

- No orchestrator writes **"state before → event → state after"** records. The review loop keeps `rounds[]` (results), Loops keep `rounds.jsonl` (results), and Factory v2 keeps `spans` (timings). None keeps a checkpoint you could restart from at a given step. `RunReplay` explicitly **reconstructs** a path from the run record and re-runs nothing (`app/Sources/OneRoofCore/Graph/RunReplay.swift:3-9`).
- After an app restart, the review loop rebuilds its world from the session row plus git plus files on disk on the next tick. That works because every tick is idempotent, but it means resuming is a *re-derivation*, not a *restore*, and each new edge case (ONR-19, 65, 83, 116) needed a new derivation rule.

---

## 6. What One Roof already has on the graph side

| Asset | What it is | Path |
|---|---|---|
| **Graph model** | Blocks with typed ports, wires with conditions, frames (budget / pattern / lane / zone), roles, ghosts. *"A view of the file, never a second source of truth"*, with a codec and a layout sidecar | `app/Sources/OneRoofCore/Graph/Graph.swift:3-11, 156-317, 406-415` |
| **Recipe v2 + `TransitionEngine`** | Declarative stages and transitions, conditions with `all/any`, joins (`waits_for`), human gates with timeouts, `rounds_left`, budgets. **Code decides; `says` is only text** | `app/Sources/OneRoofCore/RecipeV2.swift:916-1014` |
| **`DagRunner`** | DAG execution with fan-out/join, retries, contracts, budgets, **checkpoint + resume**, event log | `app/Sources/OneRoofCore/AgentDesign/DagRunner.swift:3-11, 206-272` |
| **LangGraph import** | Reads `StateGraph`, `add_node`, `add_edge`, `add_conditional_edges` (with route maps), START/END, `set_entry_point`, `interrupt_before` (→ person gates). Flags fan-out, unpinned models, loops with no limit and missing budgets as *unknowns*, never guessed | `app/Sources/OneRoofCore/Graph/CodeImport.swift:3-22, 392-528` |
| | Other formats it reads: crew YAML (`CrewReader`) and lab pipelines | `CodeImport.swift:533-602` |
| | Limits: regex-based; `add_sequence`, `set_conditional_entry_point` and `add_node_with_retry` are listed as ignored (`:446`); `Send` and `Command` are not read at all. **Import only; no export** | |
| **Factory canvas** | Designer edits as single undo steps, wire inspector (`WireReading`), collapsible frames (D61), block evidence, Library cards with shared parts | `app/Sources/OneRoofCore/Graph/FactoryDesign.swift:3-7, 334-670` |
| **Run replay** | A finished run's path drawn on its canvas, step by step, from the record | `app/Sources/OneRoofCore/Graph/RunReplay.swift:3-9, 52` |
| **Agent recipes v1** | Five patterns (`makerChecker`, `pipeline`, `fanOutMerge`, `twoAnswersJudge`, `loopUntilCheck`) with role rules and `mustDiffer` | `app/Sources/OneRoofCore/AgentRecipe.swift:9-63, 130-158` |
| **`roofd` control plane** | `roof session ls / info / capture / send / run / delegate / kill / wait / api / events` with exit codes and ownership rules (writes only to yourself and your children) | `app/roofd/Sources/roofd/SessionCtl.swift:5-34, 60-99` |
| | `roof` on every session's PATH | `app/roofd/Sources/roofd/RoofCommand.swift:3-33` |
| | Events stream (`events.jsonl`) | `SessionCtl.swift:288-300` |
| | Self-describing API (`roof api list/describe/call`) | `SessionCtl.swift:352-370` |
| **Daemon-side loop engine** | Loops run in `roofd` with One Roof open or closed, in their own worktree, with a ledger | `app/roofd/Sources/roofd/LoopEngine.swift:4-13` |

**Takeaway:** One Roof has the **model** (Graph / RecipeV2), a **live-ish engine** (`TransitionEngine`), a **checkpointing engine** (`DagRunner`, offline only), an **importer** (LangGraph → recipe), and an **executor** (`roofd` sessions + `roof session`). What is missing is **one runtime** that:

- runs on events from `roofd` instead of 3 s polls;
- checkpoints after every node;
- treats the review loop, Crew, Objectives, Loops and Schedules as *graphs* instead of six bespoke machines.

---

## 7. Synthesis: mapping table and migration plan

### 7.1 Primitive mapping (for the Zibajoon blog post and the migration)

Graph column: **LangGraph** (`StateGraph`) · **Pydantic AI** (`pydantic-graph`). ⚑ = check the API name against current docs (§8).

| Concept | OpenAI Agents SDK | Claude Agent SDK | One Roof today (Swift) | Graph equivalent |
|---|---|---|---|---|
| Unit of work | `Agent` | `query()` / `ClaudeSDKClient` session | A `roofd` session (CLI agent in a PTY) | A **node** whose body is `roof session run/delegate` → `wait --for-idle/--for-exit` → `capture` · Pydantic: a `BaseNode.run()` |
| Loop driver | `Runner.run` + `max_turns` | The Claude Code harness loop | 1 s `Timer` in `AppModel.swift:298-317` + roofd 30 s thread | The graph executor's super-steps; `recursion_limit` (LangGraph ⚑) · `Graph.run/iter` (Pydantic ⚑) |
| Workflow state | Message history + `RunContextWrapper` | Transcript + hook-side state | `SessionOrchestration` (`SessionOrchestration.swift:114-165`), `Objective`, `FactoryRun.V2Info`, `RecipeRunState` | Typed **State** schema with reducers (`Annotated[list, add]`) · Pydantic: the `state` dataclass on `GraphRunContext` |
| Persistence / resume | `Session` (messages); durable via run state ⚑ / Temporal ⚑ | `resume` / `fork_session` (conversation) | Re-derived each tick from rows + git + files (§5.3); `DagCheckpoint` offline only | **Checkpointer** (`SqliteSaver`/`PostgresSaver`, `thread_id`) after every super-step; time travel (`get_state_history`, `update_state`) ⚑ · Pydantic: state persistence (`FileStatePersistence`) ⚑ |
| Manager calls a specialist | `agent.as_tool()` | Task/Agent subagent | `DelegationSlot` roster (prompt) / `roof session delegate` (managed) | A node that delegates and waits; or a **subgraph** node |
| Control transfer | Handoff `transfer_to_<x>` | — (subagent returns) | Auto-routing before launch; rotation on quota (`AppModel+Objectives.swift:136-173`) | `Command(goto=…, update=…)` from a node, or a conditional edge on a `route` output ⚑ |
| Output check | `OutputGuardrail` tripwire | `Stop` / `PostToolUse` hook | Adversarial review verdict (`SessionOrchestration.swift:436-506`) | A **reviewer node** writing `verdict` to state + `add_conditional_edges("review", route, {"pass": "settled", "findings": "fix", "cap": "ask_owner"})` |
| Input check | `InputGuardrail` | `UserPromptSubmit` / `PreToolUse` hook | Foundations gate before objectives (`AppModel+Objectives.swift:106-109`); billing guard (`SessionOrchestration.swift:339-404`) | An entry guard node, or a conditional edge from `START` |
| Bounded loop | `max_turns` | `max_turns` | `roundLimit` per change (`SessionOrchestration.swift:155, 283-286`); `budget.rounds`; `limits.maxRounds` (`Loops.swift:400`) | A back-edge guarded by a state counter (`rounds_this_change < limit`), as `TransitionEngine`'s `rounds_left` already does (`RecipeV2.swift:994`) |
| Human approval | Tool approval / interruptions ⚑ | `canUseTool` callback | `needsDecision` → Inbox; Factory v2 gates (`Factory.swift:644-652, 700-711`) | `interrupt()` inside a node + `Command(resume=answer)`; `interrupt_before=[…]` (already imported as gates: `CodeImport.swift:444-445, 508-514`) ⚑ · Pydantic: end the run, persist, resume |
| Parallel fan-out | Parallel tool calls | Several subagents | Fan-out parts in worktrees (`AppModel+Factory.swift:238-259`); dual reviewers (ONR-48) | **`Send(node, payload)`** per part / per reviewer; join on a reducer ⚑ |
| Join | — | — | `waits_for` (`RecipeV2.swift:54, 1068-1085`); `ReviewMerge.combine` | A node with several incoming edges (runs once all have written); reducer merges verdicts |
| Retry | Model retries | — | None live (one failed step fails the objective, `Objectives.swift:192`); `DagRunner` retries offline | A per-node `RetryPolicy` (LangGraph ⚑) / Pydantic node retries ⚑ |
| Scheduling | — | — | `Schedule` + two schedulers (§4.2 #8); Loops triggers (nightly / quiet / event) | Stays **outside** the graph: a trigger that calls `graph.invoke(thread_id=…)`. LangGraph Platform cron ⚑ is not needed; `roofd` stays the clock |
| Observability | Built-in tracing → OpenAI dashboard | Message stream + hooks | Subagents trace, review popover, Agent Analysis, `roof events` | Checkpoint history = trace; LangSmith optional ⚑. One Roof should **draw its own checkpoints on the Factory canvas** (extending `RunReplay`) |
| Tools / MCP | Function tools, MCP servers | Built-in tools, MCP, SDK MCP | The CLIs' own tools; `roof api` | Unchanged: nodes drive CLIs; the CLIs keep their own tools and MCP |
| Multi-vendor | LiteLLM (API keys) | Anthropic / Bedrock / Vertex | **Every subscription CLI** (Claude, Codex, Antigravity, Kimi, Gemini) + hosted open-weight models | Vendor-neutral: a node is "start this CLI session". **Keeps the $0-marginal subscription model** |

### 7.2 One Roof constructs → graph shapes

| One Roof construct | As a graph |
|---|---|
| Review loop (`ReviewLoopPhase`) | `coder → detect_change → [Send(review, r) for r in companions] → merge_verdicts →{pass: settled, findings & rounds_left: send_fix → coder, findings & !rounds_left: interrupt(owner)}`; `settled → detect_change` (watch the next change, the ONR-83 rule). Pause = interrupt; Stop = end the thread |
| Crew standby (ONR-115) | Companion nodes started at graph start (a `START` fan-out); their sessions are reused across rounds (ONR-56) |
| Crew `plan` / `end` triggers | Two edges that are missing today: `lead.plan_written → plan_review`, `lead.done → end_review`. Adding them is a graph edit, not new Swift |
| Managed delegation | `delegate(agent, task)` node with the ledger cap as a **state reducer** (count of helpers) instead of a `flock`ed JSON file |
| Objectives | The planner node writes the plan → **compile the plan into a graph** (steps = nodes, `depends` = edges) → run with a concurrency cap of 3 (`AppModel+Objectives.swift:7`) |
| Rotation | A node-level "quota near limit" interrupt → `Command(goto=same_step, update={agent: next})` with the handoff path in state |
| Factory v1 patterns | Five small graph templates (the canvas already has `PalettePatterns.swift`). `makerChecker`/`loopUntilCheck` = back-edge with `rounds_left`, no step-id suffixes |
| Factory v2 recipes | Already graphs. Run `TransitionEngine` semantics directly on the runtime instead of compiling to Objective steps |
| Loops | `check → (pass: done | fail & limits ok: round → check | limits hit: stop)`, triggered by `roofd`'s clock/quiet/event (unchanged), checkpointed per round |
| `Schedule.every` live rounds | Either a Loop with no check, or retired in favour of Loops (removes the duplicated `loopRound`) |
| Phone requests | Stay an adapter: the iPad's actions become `resume` / `update_state` calls on a thread (approve a gate, stop a loop) |

### 7.3 Recommended migration path

**Constraint first.** The app's stack rule is *"No new dependencies"*, with optional helpers *"never linked"* (`app/CLAUDE.md` §3). Embedding Python LangGraph in the app would break it. So:

1. **R1: one Swift graph runtime in `OneRoofCore` (recommended core).**
   - Merge `TransitionEngine` (conditions, gates, budgets) and `DagRunner` (fan-out/join, retries, checkpoint) into one `GraphRuntime` with LangGraph semantics: typed state with reducers, nodes, conditional edges, `Send`-style fan-out, interrupts, and a checkpoint per super-step in the existing SQLite store, keyed by a thread id (session id / run id).
   - Node executors call `roofd` (`run`, `delegate`, `wait`, `capture`).
   - Move execution into **`roofd`** next to `LoopEngine`, so graphs run with the app closed. The app becomes a viewer and controller.
2. **R2: events instead of polls.** Have `roofd` emit `session.idle`, `session.exited`, `file.written(verdict)` on `events.jsonl` (`SessionCtl.swift:288-300` already follows it), and step the runtime on those events. This removes the 3 s tick and the 90 s grace (U4).
3. **R3: migrate one machine at a time behind the same UI.** Suggested order, smallest blast radius first:
   - (a) the review loop (the biggest gain; it already has strict verdict parsing to reuse);
   - (b) Factory v1 → v2 templates on the runtime;
   - (c) Objectives;
   - (d) Loops (already pure; mostly a re-host);
   - (e) remove the app-side scheduler copy.

   Keep the stored `SessionOrchestration` readable during the move, so old sessions still decode.
4. **R4: LangGraph interop, kept optional.** Keep the importer, and add **export** (recipe → `StateGraph` Python), so a One Roof crew can be run or tested in LangGraph and the blog post can show the same graph in both. A Python LangGraph or Pydantic-graph *sidecar runner* is an option for people who want LangSmith. It runs like `llama-server` today: a separate process, never linked.
5. **R5: write an ADR** in `docs/decisions/` ("One graph runtime in roofd; LangGraph semantics, not the LangGraph dependency"), and update `docs/architecture/20261212_…` (finding §5.1 #11).

**Why not adopt an SDK as the runtime:** both SDKs (§1.4, §2.4) put control flow inside the model's loop in one vendor's process, bill per API token, and hide sub-agents. One Roof's value is the opposite: visible sessions, any vendor's subscription CLI, and deterministic bounds. The SDKs are good **vocabulary** (lead, agents as tools, guardrail) for the blog, but they are not the engine.

### 7.4 Angle for the Zibajoon blog post

- **Thesis:** "Agent SDKs put the workflow inside the model's loop. Long-running, multi-vendor crews need the workflow *outside* the model, as a graph you can see, cap and resume."
- **Evidence from a real product:** One Roof grew six repeat-until-pass loops and four "is it finished?" signals in Swift, each correct after many review rounds, and none composable (§4.2, §5.1). The fix is not a better prompt; it is a graph.
- **Concrete before/after:** the review loop as ~8 scattered phase writes (§5.1 #1) vs. a 6-node graph with one conditional edge.
- **Mapping table:** §7.1, trimmed to the OpenAI / Claude / Graph columns.
- **Caveat to state honestly:** LangGraph-style graphs add up-front design and a checkpoint store. For a single-agent chat assistant, an SDK loop is simpler and fine.

---

## 8. Facts to re-check before publishing (⚑ items)

Web access was refused in this session, so these were **not** checked on 2026-12-17. Primary sources to fetch:

- OpenAI Agents SDK:
  - https://openai.github.io/openai-agents-python/ (agents, handoffs, tools → agents as tools, guardrails, sessions, tracing, MCP, models/litellm, human-in-the-loop, running agents/`max_turns`)
  - https://pypi.org/project/openai-agents/ (version)
- Temporal integration: https://docs.temporal.io (OpenAI Agents SDK integration)
- Claude Agent SDK:
  - https://docs.claude.com/en/docs/agent-sdk/overview and its subpages (hooks, permissions, subagents, sessions, MCP, skills)
  - https://pypi.org/project/claude-agent-sdk/
  - https://www.npmjs.com/package/@anthropic-ai/claude-agent-sdk
- LangGraph: https://docs.langchain.com/oss/python/langgraph/ (graph API, persistence/checkpointers, interrupts, `Command`, `Send`, durable execution, time travel, `recursion_limit` default, `RetryPolicy`; the 1.0 release note)
- Pydantic AI: https://ai.pydantic.dev/graph/ and https://ai.pydantic.dev/durable_execution/overview/

Specific claims most likely to have changed: guardrail parallel/blocking options and tool guardrails (OpenAI); Session backends list; run-state resume / tool approval; Claude SDK hook list per language and the subagent-nesting rule; LangGraph's default `recursion_limit`; Pydantic durable-execution backends.
