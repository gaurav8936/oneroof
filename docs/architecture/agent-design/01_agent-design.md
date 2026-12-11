# Agent design: roles, contracts, context, the DAG, staging, tiers, insights, the adjudicator

**Status:** built in 2.2.0 (unreleased), owner review pending · **Date:** 2026-12-10 · **Issues:** LAB-2961 (parent),
LAB-2966–2973 · **Decision:** `docs/decisions/20261210_04_agent-design-architecture.md` · **Help:** `docs/help/25_agent-design.md`

> **One line:** a system designed in One Roof now has an agent architecture you can see and run: an orchestrator runs
> the plan as a DAG, a planner splits the work, worker subagents do one part each, an adjudicator decides quality calls
> with evidence, and people answer at the gates. Every role has a typed contract, every step a context pack and a staged
> run folder, every call a tier, and every run feeds insights.

The issue asked for this doc in `labs-docs/architecture/`. It lives here, next to the code it describes, because the
oneroof repo is where the contracts are built and tested; labs-docs links to it.

## 1. Where this sits

Today (before 2.2.0) One Roof described *what* a system does (the recipe's stages, transitions and gates) and *who*
plays each role (agents/*.yaml: model, serving, harness, tools and context, instructions, permissions). It did not say
how the parts relate as an agent system: who plans, who decides, what a step is given, where data lives between steps,
and what a call should cost. The emulator walked a case one block at a time.

Three patterns are in use today, and the design keeps what each does well:

| Pattern | Who plans | Who decides | How work moves | What it lacks |
|---|---|---|---|---|
| **Claude Code subagents** | the main agent, in its head | the main agent | the parent pastes a brief; the child returns text | no contract, no budget per child, results pasted into context |
| **plan-objective skill** | a planning step writes steps with agent, model, deps, done-when | the owner, at review | a JSON plan; steps start when deps are done | no runtime: the plan is a document |
| **Factory recipes** | the recipe author | code from declared outputs; gates for people | stages and transitions; fan-out → merge in worktrees | no typed contract per role, no per-step budget, no tiering |

The agent design takes the plan-objective skill's DAG, the Factory's code-decided transitions and gates, and the
subagent idea of one brief per part, and adds the missing pieces: contracts, packs, staging, tiers and an adjudicator.

## 2. Roles (LAB-2966)

| Role | Played by | Inputs | Outputs | Budget | Tools | Stop rule | Decides |
|---|---|---|---|---|---|---|---|
| **Orchestrator** | code (the DAG runner) | the request | the run (events, outputs, checkpoint) | the recipe's minutes; the sum of its steps' cost | DagRunner, RunStaging, ContextPacks | every reachable step done, a step escalates, or the run budget is spent | what runs next, retries, when a budget stops the run |
| **Planner** | a model (task type `plan`) or a `planner`/`splitter` role | the request's facts, the playbook | a **scope** list (one item per part) and open points | its cost tier × ~4k tokens; 60 s | its agent's context files | every part has a plan item, or escalate | the parts and what each must say |
| **Worker** | code or a model | its declared inputs (a fan-out worker: one scope item) | its declared outputs and a result | per its tier; 1 retry | its command or context files | its outputs are filled (ok) or it returns escalate | nothing beyond its own part |
| **Adjudicator** | code checks first (`checks`, `guard`, `verifier`), then a model rubric (`critique`, `judge`) | the outputs to judge, the evidence | a decision: accept, revise once, or a person | one pass | the rubric, the code checks | one pass; never blocks on its own score | accept, revise once, or hand to a person |
| **Person** | the reviewer at a gate | what the gate shows | an answer | the gate's timeout | Inbox | the answer | sign-off and anything handed up |

The kind of each recipe role is derived (`AgentArchitecture.kind`): `by: person` → person; task type `plan` or role
`planner`/`splitter` → planner; task type `critique`/`judge` or role `critic`, `judge`, `checker`, `checks`, `tester`,
`guard`, `verifier` → adjudicator; everything else → worker. A worker whose input is a planner's `scope` output runs
once per item (**fan-out**), and the runner joins the parts' outputs in order.

### Contracts

Each role's contract (`RoleContract`) lists its input and output ports with their types (`label`, `fields`, `record`,
`document`, `scope`, `result`, `request`), the result values it may answer, its budget, tools, data classes, stop rule
and where it escalates (the recipe's transition on `escalate`, else the first gate). The runner checks both sides on
every step: `checkInputs` (every required port present with its shape) and `checkOutput` (a declared result value;
every declared output present with its shape when the result is `ok`). `AgentArchitecture.derive` also checks the wiring:
an input no step produces, no worker, no adjudicator, an escalation to nowhere.

### How a subagent is briefed and what it returns

A worker is briefed with its **context pack** (section 3): its agent's instructions, its pinned context files, its tools,
and references to the staged inputs it declares, never the whole run state. A fan-out worker also gets its one scope
item. It returns `{result, outputs}`, the outputs written once to staging and passed on by reference.

### How failures move up

1. A step that breaks its contract or fails is **retried within its budget**, one tier up the ladder (section 5).
2. Still broken: the step **escalates**; the runner stops starting steps and skips what depends on it.
3. The **adjudicator** takes the evidence (the contract issues, the code checks, the rubric) and decides: revise once,
   or a **person**. A step that answers `escalate` on a path the recipe carries on from (a critic's low score) is
   evidence for the adjudicator, not a stop.

## 3. Context preparation (LAB-2967)

A pack (`ContextPack`) is built per step:

| Item | Source | Fetched | Freshness |
|---|---|---|---|
| instructions | `agents/<id>.yaml` | pre-fetched | pinned by hash |
| context files | the agent's `tools_context` paths (the price list, the brand template) | pre-fetched | pinned by hash; re-read when the hash changes |
| tools | the role's commands | pre-fetched | pinned |
| staged inputs | the run's staging, by reference | on demand | **data now**: this run's values only |
| (ttl items) | a live list that changes on its own | on demand | re-read after its ttl |

The pinned items come first, so they are a **cacheable prompt prefix**. The pack's **version** is the hash of its
items' hashes; every step records the version it used (`steps/<step>/pack.json`, and the run manifest's `packs`).
`PackCache` keeps answers keyed by step, pack version and input hash: the same step with the same pack and inputs is
served from the cache (an L1 call) while every item is fresh. **Forget the cache** in the app clears it.

What counts as "data now": anything produced in this run (the request, every upstream output). It is never reused
across runs, unlike pinned files, which are reused while their hash holds.

## 4. The execution model (LAB-2968)

| Shape | When | Runs on |
|---|---|---|
| **Pipeline** | each step feeds the next; nothing to run side by side | the DAG runner (degenerate) or the transition engine |
| **DAG** | independent steps can run side by side, parts fan out and join, nothing goes back | the DAG runner |
| **Loop** | a transition goes back to an earlier step (revise until a check passes; a free agent loop) | the transition engine, bounded by rounds; never the DAG runner |

`DagPlan.from(recipe:)` takes every success transition (`ok`) between two stages and every `waits_for` as an edge; an
edge back to an earlier stage makes the plan a loop. Escalate edges go to gates and the adjudicator, not into the DAG.

The runner (`DagRunner`): nodes start when every dependency is done; at most `maxParallel` at once; a fan-out node
spawns one task per scope item and joins them in order; a broken contract or failure is retried within the node's
budget (one tier up); per-node budgets (seconds, cost units) are checked and an overrun is recorded; the run budget
stops new starts; a **checkpoint** (each finished node's outputs) resumes a run without re-running those steps. The
clock is virtual: each step's seconds come from its executor, so runs are deterministic and wall time is comparable with
the same steps run one after another (`serialSeconds`).

## 5. Data staging (LAB-2969)

```
<app support>/agent-design-runs/<project>/<run id>/
  manifest.json              run, project, recipe, request, shape, status, pack versions, labels
  inputs/request.json        the request, normalised once
  refs/<sha>.json            every intermediate, content-addressed, stored once
  steps/<step>/pack.json     the pack the step used
  steps/<step>/output.json   {result, outputs: {port: {ref, bytes, class}}}
  steps/<step>/parts/<id>/   a fan-out part's answer and pack
  outputs/html.html …        final outputs, written once
  dag.json                   events on the virtual clock
  calls.jsonl                tool calls with tier
  decisions.jsonl            the adjudicator's decisions
```

Write-once is enforced (`RunStaging.writeOnce`: the same bytes again is fine, different bytes is an error). A step reads
a staged port only when its class is one the step's agent may see (`read(port:by:allowed:)`). The measured saving is
"declared reads by reference" against "every step carries the whole run state".

## 6. Tiered tool calls (LAB-2970)

| Tier | What | Starts here |
|---|---|---|
| **L1** | code, a lookup, a cache hit | code roles; any step whose pack and inputs are cached |
| **L2** | a cheap model or retrieval | models with catalogue cost tier `lowest`/`low` |
| **L3** | a strong model, an outside system, a person | models with cost tier `medium`/`high`; people |

A call climbs only when its tier fails its check (the contract); after L3 the adjudicator and then a person decide.
Cost is in **price-index units** by catalogue cost tier (`lowest` 0.1, `low` 1, `medium` 3, `high` 15 per 1k tokens),
never quoted dollars. The baseline is the same calls all on L3 (code steps too, as if a strong model did them).
`TierSavings` reports calls and share per tier, escalations, cost and the saving.

Observability (LAB-2996) owns the span schema. Calls go through the `ToolCallSink` protocol: the run folder
(`calls.jsonl`) and, since LAB-2996 landed on the live branch, `SpanToolCallSink`, which records each call as an
`execute_tool <tool>` span (system `agent-design`, one trace per run) with `oneroof.tool.tier`, the escalated-from tier,
cost units against L3, mode, input hash and whether the result was used, so runs show in Trace › Traces. The spans are
laid out on the run's virtual clock from its real start (`oneroof.clock`). Insights over coding agents' spans and a
weekly report remain (LAB-3031).

## 7. Insights from tool calls (LAB-2971)

`ToolInsights.of(calls)` reads recorded calls (one run or many) and names findings with their evidence and a suggested
change: **repeat** (same tool, same input, one run), **unused** (a result no later step read), **slow** (far over the
run's median call, or over 30 s), **failing**, **failure signature** (a failure followed by an escalation), **move to
L1** (the same input asked again in later runs on a paid tier), **lower tier keeps failing** (calls that climbed).

## 8. The adjudicator (LAB-2972)

Called when subagents disagree, a confidence or rubric score is below the floor, a step breaks its contract after its
retries, or an action is high-stakes. Rules, in order, code first:

1. **Code checks**: any failure → revise the step once; failing again → a person.
2. **Disagreement**: only one claim's evidence passes → that one; else the leader by the margin (0.15) above the floor
   (0.7) → that one; else a person.
3. **Floor**: a confidence under 0.7 or a rubric criterion under 3 → a person.
4. **High stakes**: an action outside the system (a write, a send) → a person signs off.
5. Otherwise accept.

Every decision is logged with its rule, reason and evidence (`decisions.jsonl`). Agreement with a person is measured on
seeded disagreements (`examples/proposal-desk/agent-design/seeded-disagreements.json`, 12 cases). **Those labels are
the lane's stand-ins, not the owner's**: the measured agreement (12 of 12) shows the rules do what they say, not that
they agree with the owner. Owner labels are a follow-up issue.

## 9. In the studio (LAB-2973)

| Part | Where |
|---|---|
| Orchestrator, planner, workers, adjudicators, gates; contracts | **Agents › Architecture** |
| The live DAG (states after the last run) | Agents › Architecture and **Factory › Agent run** |
| Running the system through the DAG runner on the emulator | Factory › Agent run (**Run on the emulator**) |
| Timeline against serial; escalations and savings; decisions; packs; staging; insights | Factory › Agent run sections |
| Context packs and staging per step | Factory › Agent run (packs, staging); the run folder in Finder |
| Tiers on tool blocks; role kinds on canvas blocks; DAG in the canvas | follow-up issues (section 11) |

## 10. Measured on the Proposal desk (p01, emulator, recorded stand-ins)

Numbers from `AgentDesignTests` and the app (2026-12-10). Model answers are the example's hand-written stand-ins,
timings come from a nominal latency model, tokens are estimates (characters / 4); all three are labelled in the app.

| Measure | Value |
|---|---|
| Shape | DAG: classify ∥ extract → match (join); writer fans out over 8 planned sections |
| Wall against serial (3 lanes) | 43.8 s against 63.7 s, 1.45× (nominal latency) |
| Calls per tier (first run) | L1 code 3 · L2 5 · L3 10 (8 of them the writer's parts) |
| Cost against all-L3 | 31.7 of 43.6 units on the first run (27 % saved); the same request again: all 18 calls on L1 (code or the pack cache), 100 % saved |
| Seeded contract fault | classify's L2 answer drops `kind`, the retry climbs to L3, the adjudicator accepts the retry's answer with the first tier's failure as evidence |
| Adjudicator | the clean run ends at **a person signs off** (the outbox write is high stakes), with the HTML checks and rubric as evidence |
| Staging | declared reads by reference: 5,462 tokens against 11,438 carrying the whole run state (52 % fewer, estimates) |
| Context packs | 7,176 tokens across the steps, 1,834 of them a cacheable pinned prefix, against 17,923 carrying every file and the run state |
| Accuracy against all-L3 | **not measured**: on recordings every tier plays the same answer; needs real-mode runs (follow-up) |

## 11. What is left (build issues LAB-3031–3035, sub-issues of LAB-2973)

- Insights over every span (coding agents' transcripts as well as studio runs) and a weekly report (LAB-3031;
  LAB-2971's done-when). The span adapter itself is built.
- Real-mode runs (plug-in slots) to measure accuracy against all-L3, and packs against no packs on accuracy.
- Owner labels for the seeded disagreements; measure agreement with the owner.
- The canvas: role kinds on blocks, tier on tool blocks, the DAG drawn in the Factory designer, pack and staging
  settings per block in the recipe file format.
- The emulator's own walk to run side by side through the DAG runner (today the emulator walks one block at a time and
  the DAG runner replays its answers).
