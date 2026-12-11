# One Roof help: agent design (who plans, who works, who decides)

**Status:** LIVE (next release, 2.2.0) · **Date:** 2026-12-10

> **One line:** every system you design has an agent architecture you can see and run: a planner splits the work,
> workers do one part each, an adjudicator decides with evidence, and an orchestrator runs it all as a DAG.

## See the architecture: Agents › Architecture

Open **Agents** (Check) and the **Architecture** tab. For the open project (the Proposal desk example when the open one
has no system recipe with stages) you see:

- **Orchestrator** (code): runs the plan, starts steps when their inputs are ready, retries, stops at a budget.
- **Planner**: turns the request into parts. The Proposal desk's planner writes a section plan.
- **Workers**: one part each. A worker marked **× per part** runs once per planned part (the section writer).
- **Adjudicators**: the code checks first, then the rubric critic. They decide accept, revise once, or a person.
- **People**: the gates (sign-off, open questions).

The **Vendor renewals** example (2.2.1, in the app at `Contents/Resources/examples/vendor-renewals`; choose it under
DESIGNING) shows a different shape: an escalation ladder with no planner. Code splits the fee schedule out, a fast
reader reads the terms, code proves every value against its quote and applies the floors, a strong reader re-reads only
the terms that failed, code prices the schedule and decides by policy, and every recommendation waits at procurement's
approval gate before one write to the contract register. Run request r01 in Factory › Agent run and read Escalations;
its seeded adjudicator cases are in `agent-design/seeded-disagreements.json`.
- **Live DAG**: the plan drawn as columns; after a run each step shows done, escalated or skipped, its tier (L1, L2,
  L3) and whether its answer was recorded, cached or code.
- **Contracts**: each role's inputs and outputs with their types, its budget, where it escalates, and its stop rule.

## Run it: Factory › Agent run

Open **Factory** (Check) and the **Agent run** tab. Pick a request (the ones the recordings cover come first), set the
lanes (how many steps may run at once) and press **Run on the emulator** (⌘↩). Nothing is sent to a model: code runs for
real and every model answers from the example's recordings, which are hand-written stand-ins.

| Section | What it shows |
|---|---|
| **Timeline** | every step and part on a clock, against the same steps one after another |
| **Escalations** | calls per tier, the saving against all calls on L3, and every climb |
| **Adjudicator** | each decision, its rule and the evidence |
| **Context packs** | what each step was given, its pack version, what is pinned and what is "data now" |
| **Staging** | the run folder: request, each step's output and pack, final outputs; **Show in Finder** |
| **Insights** | findings across every run's calls (repeats, unused results, slow or failing tools, what to cache) |
| **Labels** | what is real and what is not in this run |

**Seed a contract fault (fixture)** breaks the first model worker's cheap-tier answer on purpose, so you can watch the
step climb to L3 and the adjudicator decide. **Run** the same request twice to see the cache serve the model steps
(L1). **Forget the cache** clears it.

## What is real and what is not

- Model answers: recorded stand-ins, labelled; no model is called.
- Timings: a nominal latency model (the emulator has no recorded model timings).
- Cost: price-index units by the model's cost tier, never dollars.
- Tokens: estimated (characters / 4).

## Where it is kept

Each run is a folder under One Roof's data folder: `agent-design-runs/<project>/<run>/` (manifest, the request, every
intermediate by content hash, each step's output and pack, final outputs, the DAG's events, `calls.jsonl`,
`decisions.jsonl`). The pack cache is `agent-design-runs/<project>/pack-cache.json`.

Design: `docs/architecture/agent-design/01_agent-design.md`.
