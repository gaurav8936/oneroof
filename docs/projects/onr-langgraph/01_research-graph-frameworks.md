# Graph frameworks for One Roof’s coding sessions

**Status:** Research · **Date:** 2026-12-17 · **Workstream:** ONR-LANGGRAPH

> **One line:** Keep CLI execution in roofd and test LangGraph on one bounded Factory review loop where a restart must preserve the exact pending decision.

ONR-123 · Related work the Zibajoon blog post

## Decision and evidence

The decisive test is what happens when a reviewer finishes, the Mac restarts and someone clicks Approve twice. The cockpit must show the evidence they actually reviewed, restore the pending gate and advance once. A transcript alone cannot establish those facts. A graph checkpoint supplies the control position. One Roof still has to establish what happened in the terminal.

**Recommendation.** Keep the Swift recipe as the authoring format. Compare a small native transition function against a local LangGraph worker using identical recorded sessions. Choose LangGraph if parallel recovery, nested gates and branching history justify shipping another runtime. Choose Pydantic AI for Python components that need validated model responses and typed tools. A graph of CLI calls requires neither a model API nor an agent SDK. Keep simple interactive sessions on their existing path.

### Version baseline

Public package and documentation snapshots checked 2026-12-17. Dates below identify observed releases. Documentation links are rolling. Examples are design sketches reviewed against the APIs, without an installed integration test or performance measurements.

| Component | Observed release | Evidence |
|---|---|---|
| LangGraph Python | 1.3.4 · Dec 16 | [PyPI](https://pypi.org/project/langgraph/1.3.4/) · [MIT core](https://github.com/langchain-ai/langgraph/blob/main/LICENSE) |
| LangGraph JS / TypeScript | 1.8.1 · Dec 14 | [Package release](https://github.com/langchain-ai/langgraphjs/releases/tag/%40langchain%2Flanggraph%401.8.1) · [repository and licence](https://github.com/langchain-ai/langgraphjs) |
| Pydantic AI and pydantic-graph | 2.82.0 · Dec 16 | [Release](https://github.com/pydantic/pydantic-ai/releases/tag/v2.82.0) · [graph distribution](https://pypi.org/project/pydantic-graph/2.82.0/) |
| OpenAI Agents SDK for Python | 0.27.0 · Dec 9 | [PyPI](https://pypi.org/project/openai-agents/0.27.0/) |
| Claude Agent SDK for Python | 0.2.199 · Dec 17 | [Release](https://github.com/anthropics/claude-agent-sdk-python/releases/tag/v0.2.199) |

Pin the chosen runtime, saver and serialization dependencies together. Core MIT licensing does not establish hosted service terms, model access or CLI entitlements.

## LangGraph from a recipe to a running thread

[Python Graph API](https://docs.langchain.com/oss/python/langgraph/graph-api) and [JS Graph API](https://docs.langchain.com/oss/javascript/langgraph/graph-api) share the following execution model.

1. Declare channels in a state schema. A Python TypedDict gives static shape. Validate terminal data at ingress. A node reads a snapshot and returns a partial update. An ordinary field takes one replacement per step. Two simultaneous writers to it can fail.
2. Attach a reducer to each shared field. Python Annotated binds the merge function. The add_messages reducer appends new message IDs and replaces matching IDs, useful for corrections. Give messages stable IDs. Plain list addition preserves duplicates and makes ordering observable. Keep approvals and evidence separate from chat.
3. Add sync or async nodes and connect START to the first one. A conditional edge chooses destinations after the node updates state. Command can combine updates with routing. A static outgoing edge can still fire alongside dynamic routing, so avoid defining both for an exclusive decision.
4. Compile with a saver. Invoke a thread for each run. Use a compiled [subgraph](https://docs.langchain.com/oss/python/langgraph/use-subgraphs) directly for shared channels or call through an adapter to translate private schemas. Keep team transcripts private and return a verdict plus evidence references. Decide whether a team needs memory across calls before giving it persistent shared state.

### What is deterministic?

The [Pregel runtime](https://docs.langchain.com/oss/python/langgraph/pregel) uses bulk synchronous parallel steps. It selects runnable tasks, runs them against the prior snapshot and applies writes at a barrier. Siblings cannot read each other’s provisional updates. The next step sees merged values. A slow sibling delays the barrier. Execution ends when no work remains or a limit or error stops it.

For fixed inputs, pure routing and stable merges, the same evidence yields the same decision. Wall time, model samples, terminal output and external writes remain variable. Prefer associative, commutative merges for unordered evidence and idempotent merges for duplicate delivery. Reject conflicting results for a single immutable key. Sort before rendering. A reducer cannot undo a second process launch.

~~~text
START -> maker -> dispatch -- Send per reviewer --> check A --+
                         |                                   +-> decide
                         +------------------------> check B --+     |
                  +-------------------------------------------------+
                  v
           all passed? -- yes --> Inbox gate --> approve / reject --> END
                  |
                  no --> round < 3 ? --> maker
                              else   --> exhausted --> END
~~~

### Python sketch with a real barrier and an interrupt

The fake checks fail once. Each round gets a fresh evidence namespace. All workers have one step, so a single downstream decision sees that wave’s updates. For unequal branch lengths use an explicit join or collect the expected completion IDs before proceeding.

~~~python
from typing import Annotated, Literal, TypedDict
from langgraph.graph import StateGraph, START, END
from langgraph.types import Send, interrupt, Command
from langgraph.checkpoint.sqlite import SqliteSaver

def merge(a: dict[str, bool], b: dict[str, bool]) -> dict[str, bool]:
    if any(a[k] != b[k] for k in a.keys() & b.keys()):
        raise ValueError("conflicting review")
    return a | b

class State(TypedDict):
    round: int
    checks: Annotated[dict[str, bool], merge]
    status: str

roles = ("build", "tests")

def maker(s: State):
    return {"round": s["round"] + 1, "status": "checking"}

def dispatch(s: State):
    return [Send("check", {"role": r, "n": s["round"]}) for r in roles]

def check(job):
    key = f"{job['n']}/{job['role']}"
    return {"checks": {key: job["n"] > 1}}

def route(s: State) -> Literal["gate", "maker", "exhausted"]:
    n = s["round"]
    if all(s["checks"][f"{n}/{r}"] for r in roles):
        return "gate"
    return "maker" if n < 3 else "exhausted"

def gate(s: State):
    reply = interrupt({"round": s["round"], "checks": s["checks"]})
    return {"status": "approved" if reply == "approve" else "rejected"}

g = StateGraph(State)
g.add_node("maker", maker)
g.add_node("check", check)
g.add_node("decide", lambda s: {"status": "reviewed"})
g.add_node("gate", gate)
g.add_node("exhausted", lambda s: {"status": "exhausted"})
g.add_edge(START, "maker")
g.add_conditional_edges("maker", dispatch, ["check"])
g.add_edge("check", "decide")
g.add_conditional_edges("decide", route)
g.add_edge("gate", END)
g.add_edge("exhausted", END)

cfg = {"configurable": {"thread_id": "fresh-demo-42"}, "recursion_limit": 32}
with SqliteSaver.from_conn_string("reviews.sqlite") as saver:
    app = g.compile(checkpointer=saver)
    paused = app.invoke({"round": 0, "checks": {}, "status": "new"}, cfg)
    assert paused["__interrupt__"]
    # Simulate a verified Inbox response on the same thread.
    done = app.invoke(Command(resume="approve"), cfg)
    assert (done["round"], done["status"]) == (2, "approved")
~~~

Use a new ID for a new run. The recursion limit counts graph steps, so it provides a final safety stop independent of the business limit. Validate a nonempty, unique reviewer set at compile time. An empty Send list could leave no scheduled decision. In production key evidence by run, artifact digest, round and reviewer, and quarantine missing or malformed evidence.

The equivalent TypeScript boundary uses StateSchema and Zod. This minimal fragment demonstrates a replacement channel and an exclusive edge. For concurrent writers use ReducedValue or the message-specific MessagesValue. Use new Send for dynamic jobs and new Command with a resume value for a pending interrupt.

~~~typescript
import { StateGraph, StateSchema, START, END } from "@langchain/langgraph"
import { z } from "zod"

const State = new StateSchema({ round: z.number().int() })
const graph = new StateGraph(State)
  .addNode("attempt", s => ({ round: s.round + 1 }))
  .addEdge(START, "attempt")
  .addConditionalEdges("attempt", s => s.round < 3 ? "attempt" : END,
                       ["attempt", END])
  .compile()
await graph.invoke({ round: 0 })
~~~

### Persistence, human input and live views

[Persistence](https://docs.langchain.com/oss/python/langgraph/persistence) stores snapshots at step boundaries and pending task writes so a successful sibling can survive another sibling’s failure. SQLite suits a local single-writer pilot. Use the separate SQLite saver package. Postgres supports a shared service with connection pooling, initial setup, migrations, retention, backups and access control. Use async savers for async execution. Choose synchronous durability when a following effect must wait for the prior checkpoint to persist. Measure the latency. A thread ID groups history, a checkpoint ID selects a point and namespaces distinguish nested execution.

[Interrupts](https://docs.langchain.com/oss/python/langgraph/interrupts) suspend with a serializable payload. Rebuild the same compatible graph after restart and resume on the same thread. The interrupted node starts again from its beginning. Keep writes before interrupt idempotent, preserve the order of multiple interrupt calls and avoid swallowing the interrupt in a broad catch. For simultaneous gates pair each interrupt ID with its own answer. Revalidate the reviewer and artifact before applying a decision.

[Time travel](https://docs.langchain.com/oss/python/langgraph/use-time-travel) can select a historical snapshot and execute its successors again. Updating historical state creates a branch. Downstream tools may run again and approvals can be requested again. Provide three separate controls for inspecting a record, resuming a pending run and forking a sandbox experiment. Only the first is inherently read-only.

| [Stream mode](https://docs.langchain.com/oss/python/langgraph/streaming) | What arrives | Cockpit use |
|---|---|---|
| values | Full state after steps | Rebuild a small inspector |
| updates | Node deltas | Animate completed blocks |
| messages | Instrumented model chunks with metadata | Token view for model calls |
| custom | Application events from a writer | Sanitized CLI progress, queue position and heartbeats |

PTY bytes need an adapter. After reconnect load durable state and replay sequenced daemon events. Never accept a progress event as a verdict.

### Coordination patterns

| Pattern | Control policy | Failure to prevent |
|---|---|---|
| Supervisor | Validate the proposed next role against an allowlist and remaining work | Routing forever between specialists |
| Hierarchical teams | Parent delegates to a subgraph with a narrow result schema and deadline | Leaking context or multiplying worker budgets at each level |
| Maker and checker | Separate sessions inspect the same immutable revision, with failure reasons returned to the maker | Reviewing an obsolete diff or trusting self-approval |
| Fan-out and fan-in | Send one job per independent check and require the expected key set | Passing on a partial quorum or exhausting CLI seats |
| Bounded review | Count substantive revisions separately from transport retries and stop on repeated unchanged evidence | Spending all rounds on a transient disconnect |

## Pydantic AI and pydantic-graph

An [Agent](https://ai.pydantic.dev/agents/) is a reusable specification for a model interaction. Agent[Deps, Output] connects the dependencies a caller supplies to the value it receives. [RunContext](https://ai.pydantic.dev/dependencies/) supplies tools with the dependencies for that invocation. Inject a read-only evidence reader or a test double. Keep service handles out of the prompt and serialized graph state.

[Structured output](https://ai.pydantic.dev/output/) can use tool calls, native provider schemas or a prompted format depending on model support. Invalid arguments and output validation failures can trigger corrective model turns within the configured retry budget. Use an output validator and ModelRetry for recoverable semantic mistakes. Fail closed when retries run out. A valid object can still make a false claim, so compare its evidence to the daemon’s independent checks.

~~~python
from dataclasses import dataclass
from pydantic import BaseModel, ConfigDict, Field
from pydantic_ai import Agent, RunContext, ModelRetry

@dataclass(frozen=True)
class Evidence:
    revision: str
    summary: str
    tests_passed: bool

class Verdict(BaseModel):
    model_config = ConfigDict(strict=True, extra="forbid")
    revision: str
    passed: bool
    reason: str = Field(min_length=1)

reviewer: Agent[Evidence, Verdict] = Agent(
    deps_type=Evidence, output_type=Verdict, retries=2,
    instructions="Read the evidence tool and assess this revision.",
)

@reviewer.tool
def evidence(ctx: RunContext[Evidence]) -> str:
    return f"{ctx.deps.revision} tests={ctx.deps.tests_passed} {ctx.deps.summary}"

@reviewer.output_validator
def validate(ctx: RunContext[Evidence], v: Verdict) -> Verdict:
    if v.revision != ctx.deps.revision or (v.passed and not ctx.deps.tests_passed):
        raise ModelRetry("Check the revision and test result again.")
    return v

async def assess(item: Evidence, model: str) -> Verdict:
    result = await reviewer.run("Review", deps=item, model=model)
    return result.output
~~~

Calling assess uses the selected model and may incur API charges. For a CLI result call Verdict.model_validate_json on a framed response, then enforce the same revision and test invariants in ordinary code. This path needs only Pydantic. It does not invoke the agent or automatically retry.

[Toolsets](https://ai.pydantic.dev/toolsets/) group tools so callers can select a capability set per role. An [MCP integration](https://ai.pydantic.dev/mcp/overview/) can expose server tools through that interface. Restrict what a checker can invoke, namespace ambiguous names and bound server startup and call duration. Tool discovery does not grant permission to edit a worktree.

### Three ways to delegate

| [Multi-agent approach](https://ai.pydantic.dev/multi-agent-applications/) | Who decides and who returns? | Example |
|---|---|---|
| Agent as tool | A model requests a tool. Its implementation awaits a specialist and returns a small result to the original agent. | Ask a documentation specialist for affected symbols. Propagate shared usage accounting. |
| Programmatic handoff | Host code examines a typed result, selects the next agent and chooses the history it sees. | Route a failing test to the maker with only the failing log excerpt. |
| Graph orchestration | Code declares legal successors and termination. Each node can run an agent, a deterministic check or neither. | Require both a test check and a human gate before acceptance. |

### A typed cycle without a model

In [pydantic-graph](https://ai.pydantic.dev/graph/) a dataclass carries the inputs for one visit. GraphRunContext carries shared state and dependencies. Return annotations expose allowed successors. The returned instance chooses the actual edge. End carries the final value. Version 2 uses GraphBuilder to assemble the executable graph. This fixture consumes recorded checks and returns a terminal reason.

~~~python
from __future__ import annotations
from dataclasses import dataclass
from pydantic_graph import BaseNode, End, GraphBuilder, GraphRunContext, StepContext

@dataclass
class Review(BaseNode[None, object, str]):
    checks: tuple[bool, ...]
    attempt: int = 1

    async def run(self, ctx: GraphRunContext[None, object]) -> Review | End[str]:
        if not self.checks:
            return End("missing evidence")
        if self.checks[0]:
            return End("ready for approval")
        if self.attempt >= 3:
            return End("exhausted")
        return Review(self.checks[1:], self.attempt + 1)

builder = GraphBuilder(input_type=tuple[bool, ...], output_type=str)

@builder.step
async def begin(ctx: StepContext[None, None, tuple[bool, ...]]) -> Review:
    return Review(ctx.inputs)

builder.add_reachable(Review)
builder.add(builder.edge_from(builder.start_node).to(begin))
reviews = builder.build()
# In an async test
# assert await reviews.run(inputs=(False, True)) == "ready for approval"
~~~

Both libraries support cycles and diagrams. Pydantic’s class signatures make small state machines easy to navigate with a type checker. Its builder also supports parallel paths, joins and reducers. LangGraph’s channel updates, checkpoint history and interrupt protocol make a suspended parallel cycle easier to inspect and resume across processes. Mermaid output in either ecosystem describes possible paths. Dynamic fan-out counts, actual decisions, layout, collapsed teams and editor undo belong in the cockpit. Avoid reconstructing editable recipes from rendered Mermaid.

### Waiting, failures and observability

- [Deferred tools](https://ai.pydantic.dev/deferred-tools/) can return pending requests to the application. Persist message history, call IDs and decisions, then supply correlated results on continuation. Inline handling works for short waits. A deferred tool request alone does not capture every surrounding graph branch.
- [Durable execution](https://ai.pydantic.dev/durable_execution/) integrates with Temporal, DBOS and Prefect among other engines. Temporal suits an existing workflow worker fleet with durable waits and activity retries. DBOS is worth testing where database-backed execution already exists. Prefect fits teams already operating flows and tasks. Check which model calls and tools each integration journals, how it handles cancellation and what happens to the surrounding Python code. A separately launched CLI needs its own reconciliation in every case. Adding an engine solely for a local approval brings worker lifecycle, storage and upgrade obligations.
- Stream incremental text or structured output with run_stream and consume run_stream_events for finer event handling. Mark partial objects as provisional. Enforce validation on the finished result. [Logfire](https://ai.pydantic.dev/logfire/) and OpenTelemetry instrumentation can relate model, tool and nested agent spans. Correlate on opaque run and node IDs. Exclude prompts, terminal contents and file bodies from exported telemetry by default.

## Graph-first designs and lab agent SDKs

Pydantic AI belongs in the graph column here when paired with an explicit application graph. On its own it also runs a model-directed tool loop. Either SDK can sit inside a graph node. The architectural choice is which layer owns the next business transition.

| Concern | LangGraph | Pydantic AI + graph | OpenAI Agents SDK | Claude Agent SDK |
|---|---|---|---|---|
| Control | Explicit edges, conditional routing, Send | Typed successors, steps and joins | Runner loops over tools and handoffs, host can sequence runs | Claude Code harness chooses tools and subagents within host policy |
| State | Channel snapshots by thread | Typed context, node inputs, message history | Local context, session history and paused RunState | Session transcript, harness context and external workspace |
| Restart | Saver plus compatible graph | Host persistence or durable engine | Save and restore paused RunState, separately manage conversation history | Resume or fork session history, reconcile workspace separately |
| Human input | Interrupt at an arbitrary node | Deferred tools or explicit workflow wait | Tool approvals can survive process exit with serialized state | canUseTool callback waits for a response. Persist external business gates separately |
| Model routing | Select an adapter per node | Provider abstraction with typed output contracts | Provider interface and alternative models, with feature differences | Closely coupled to Claude’s harness even with different hosting options |
| Testing and replay | Inject fake nodes, inspect snapshots, fork history | Fake dependencies, validate types, replay recorded inputs | Stub models and tools, assert handoff and guardrail events | Fixture session events, hooks and isolated filesystem tests |
| Observability | State streams, task events, optional LangSmith tracing | Logfire or OpenTelemetry plus graph events | SDK traces for runs, tools, handoffs and guardrails | SDK messages and hooks, host correlates cross-session operations |

Sources checked on the report date include OpenAI’s [agents](https://openai.github.io/openai-agents-python/agents/), [approval lifecycle](https://openai.github.io/openai-agents-python/human_in_the_loop/), [models](https://openai.github.io/openai-agents-python/models/) and [tracing](https://openai.github.io/openai-agents-python/tracing/), and Claude’s [SDK overview](https://code.claude.com/docs/en/agent-sdk/overview), [subagents](https://code.claude.com/docs/en/agent-sdk/subagents), [permission callback](https://code.claude.com/docs/en/agent-sdk/user-input) and [sessions](https://code.claude.com/docs/en/agent-sdk/sessions).

An OpenAI tool approval can also bubble out of a nested agent-as-tool run. Restore the outer run after the decision. If that is the only missing capability, test the SDK’s existing pause mechanism first. Likewise, a Claude session can retain conversational context while a separate checkout changes underneath it. Recheck the revision on resume.

### What migration actually changes

Consider a Runner that asks a lead to hand off to a maker, delegates a review as a tool and uses a guardrail before a privileged action. Preserve the lead’s discretion inside a planning node. Move the mandatory review and approval sequence into code.

| Existing construct | Graph design | New responsibility |
|---|---|---|
| Runner entry and max turns | START, versioned state and terminal reasons | Set separate model, review, wall-clock and concurrency limits |
| Handoff | Validated role and conditional edge | Project only relevant context and reject illegal routes |
| Agent as tool | Keep local if atomic, extract a node or subgraph if independently resumable | Define timeouts, partial failure and result ownership |
| Guardrail | Input validator, edge predicate and enforcement at the actual effect | Preserve tool-level checks inside opaque SDK calls |
| Conversation session | Reference to session plus typed workflow facts | Decide which facts survive compaction and schema upgrades |
| Approval callback | Persisted gate bound to a specific action and revision | Authenticate the answer, expire stale requests and handle duplicate delivery |
| Retry loop | Checkpoint plus bounded retry policy | Distinguish a failed request from an effect whose outcome is unknown |

Start by capturing representative SDK traces. Extract pure decisions and compare their routes against those traces offline. Wrap the unchanged SDK run as one node, then split only at independent failure or approval boundaries. Drain old runs on their original graph version. Roll back by routing new runs to the old path while retaining pending gates and their versioned readers.

It becomes easier to explain why a review repeated, enforce prerequisites and test every exit without model calls. It becomes harder to evolve persisted types, control context transfer, debug two nested loops and recover external effects. Skip migration for one interactive coding session, a short linear script or an independently resumable SDK approval that already meets the requirement.

## One Roof implementation boundary

Existing code provides three useful anchors. [FactoryDesign.swift](../../../app/Sources/OneRoofCore/Graph/FactoryDesign.swift) edits conditions, retry settings and review queues. [LoopEngine.swift](../../../app/roofd/Sources/roofd/LoopEngine.swift) already runs scheduled rounds in an isolated worktree while the app is closed. [RunReplay.swift](../../../app/Sources/OneRoofCore/Graph/RunReplay.swift) reconstructs a finished path from records without executing it. These are integration points. The following protocol is proposed.

~~~text
Swift Studio / Factory                    Inbox
  versioned recipe                    decision + gate ID
          |                                  |
          v                                  v
  compiler and validator ---------> workflow owner <----> checkpoint store
                                          |
                              durable request / result
                                          |
                                          v
                              roofd session registry
                                          |
                 Claude / Codex / Antigravity / Gemini / Kimi
                                          |
                          isolated worktree + evidence
~~~

**One scheduler per run.** For a graph-owned recipe, roofd owns PTY lifetime, admission and observation. The graph alone chooses successors. Disable independent loop advancement for that run. A native implementation can instead put the transition function in the daemon. Never have Swift and a worker both resume the same gate.

**Compile the canvas.** Freeze a recipe hash and map stable block IDs to operations, ports to validated data contracts, conditions to predicates, review queues to gates and folded teams to subgraphs. Reject unreachable gates, ambiguous defaults, missing joins, unsupported predicates and cycles without a bound. Keep positions and presentation in Swift. Store the selected wire ID with each decision so the same overlay can show recorded and live paths.

**Preserve seat economics.** Treat a seat as eligible only when the signed-in CLI and plan permit the requested operation. A covered call can have zero incremental API spend while still consuming quota, wall time and a concurrent seat. Queue when capacity is exhausted. Require explicit opt-in and a budget for metered fallback. A provider name in an SDK cannot establish subscription eligibility. Track these separately for every adapter.

| Proposed record | Minimum durable fields |
|---|---|
| Run | run ID, recipe hash, schema version, graph version, checkpoint reference, remaining rounds, deadline |
| Invocation | stable operation ID, block ID, branch, round, input digest, workspace ID, seat class, session ID, sequence cursor, status |
| Evidence | artifact digest, base revision, check name, exit status, immutable result reference |
| Gate | gate ID, interrupt ID, run and revision, requested action, allowed reviewers, expiry, decision and receipt |

### Crash-safe dispatch and Inbox contract

The following is transactional pseudocode. The daemon must be able to look up an operation by a caller-supplied key for automatic recovery to be safe.

~~~text
op = hash(run, recipe, block, branch, round, inputDigest)
transaction:
    insert request(op, pending) if absent
    enqueue dispatch(op) if absent
worker:
    claim op with a lease
    existing = roofd.lookup(op)
    if existing is active: attach from saved cursor
    if existing is finished: return validated receipt
    if outcome is uncertain: stop for reconciliation
    if confirmed never started: roofd.start_once(op, isolatedWorkspace)
on answer:
    verify actor, expiry, action, current digest and pending interrupt
    transaction:
        change pending gate to answered only if still pending and digest matches
        enqueue resume(gate, decision) only if the change succeeded
    single run owner checks current interrupt before delivering the answer
    record consumed receipt after checkpoint advancement
~~~

A unique request row alone leaves a crash window between spawning a process and recording its identity. Reconcile against daemon records and workspace evidence. Where the adapter cannot establish whether it started, surface an unknown outcome in Inbox. Never repeat an edit on the strength of a lost acknowledgement. Separate read-only reviews from writers and isolate concurrent writers in distinct worktrees. A prompt returning is a signal to run a check. Require a validated receipt before advancing.

Distinguish a CLI permission prompt from a Factory decision. A live CLI may still occupy a seat while waiting. Prefer a completed artifact and a released seat before a long workflow gate. If a PTY dies during a tool prompt, invalidate the old permission request. An approval of a reviewed diff cannot authorize an unrelated terminal command.

### Pilot and decision criteria

Use one maker, two independent reviewers, three rounds and one Inbox gate. Feed the native Swift reference, LangGraph with local SQLite and optionally a typed Python graph the same recorded events. A Python worker adds packaging, signing, lifecycle and schema compatibility work on macOS. A JS worker has similar distribution costs. Measure cold start, idle memory, checkpoint latency, restore time, state growth and occupied seat minutes on the target Mac.

| Injected condition | Required observation |
|---|---|
| Reviewers finish in reverse order, one receipt repeats | Same selected wire and one result per reviewer |
| Two reviewers disagree or one times out | No approval until policy is satisfied, explicit retry or failure reason |
| All rounds fail | Exactly three maker attempts and an exhausted terminal record |
| Kill worker after launch and before acknowledgement | Reattach or surface uncertainty, zero duplicate edits |
| Restart during approval, then double-click | Same evidence and one accepted transition |
| Change the diff or answer from an obsolete canvas | Stale decision rejected and fresh review required |
| Lose all eligible seats | Visible queue and zero automatic API charges |
| Reopen a completed run or upgrade mid-gate | Read-only playback launches nothing, pending run resumes on a compatible version |

Adopt LangGraph only if these invariants hold and its recovery features remove enough custom orchestration to justify the measured cost. If the Swift reference passes with a small transition table, keep it. If the primary defect is malformed reviewer output, start with a schema and deterministic checks. That improvement is independent of the runtime decision.
