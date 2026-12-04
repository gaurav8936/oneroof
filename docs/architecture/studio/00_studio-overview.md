# The studio: how One Roof designs, proves and ships an agent system

**Status:** AS BUILT (One Roof 2.0.12–2.0.15) · **Date:** 2026-12-03 · **Project:** LAB-ONEROOF-STUDIO · **Linear:**
LAB-2477 (Intake), LAB-2478 (Factory), LAB-2479 (Agents), LAB-2480 (Evals), LAB-2481 (Train), LAB-2482 (Ship)

> **One line:** *The Agent System Blueprint* describes an agent system in six stages and 85 capabilities. One Roof is
> the studio for such a system: each stage is a place in the rail. Each place **drives a connected system** (its
> runtime) and **shows its share of the 85 capabilities, each with the evidence that it is there**.

This document covers what the six stages share: the connection to a system, the snapshot, the evidence rules, the
blueprint data, where things are stored, and how the studio is measured. Each stage then has its own document in this
folder.

## 1. The idea

An agent system has two halves:

- **The runtime** serves customers. It takes requests in, runs teams of agents on them, records every step, runs
  its exams, and is packaged and installed. The first runtime is **Acme Lab**, the lab's fictitious utility, in
  `labs/acme-lab`.
- **The studio** is where people build that system: they design its intake contract, its recipes and its agents,
  prove it with exams, train its models, and ship it. That studio is One Roof.

One Roof never imitates a runtime. It reads the runtime's own endpoints, writes to it only through its documented
calls (controls, reviews, exam runs, bundles), and adds what a studio has and a runtime doesn't: recipe design and
runs on our own work, the agents' performance record, metrics with intervals, training jobs, the model registry, and
promotion rules.

## 2. The six stages and where they live

| Stage | Rail place | Design doc | What the place does | Screenshot |
|---|---|---|---|---|
| 1 Intake | BUILD › Intake | `01_intake.md` | try a request, use cases and intents, customer controls, audit, design a contract | `05_intake-*.png` |
| 2 Factory | BUILD › Factory | `02_factory.md` | recipe library, runs on a task, the system's review queue and cases | `06_factory-*.png` |
| 3 Agents | BUILD › Agents | `03_agents.md` | the performance record, agent definitions, model catalogue | `07_agents-*.png` |
| 4 Evals | BUILD › Evals | `04_evals.md` | System exams: golden sets, metrics with intervals, the gate | `08_evals-*.png` |
| 5 Train | BUILD › Train | `05_train.md` | jobs, datasets, model registry, label next, record export | `09_train-*.png` |
| 6 Ship | RUN › Ship | `06_ship.md` | package checks, promotion, deploys, bundles | `13_ship-*.png` |

Screenshots of every place, taken from the current build, are in the design folder:
`design/screens/20261203_studio-current-state/` (see its README for the list).

The rail groups: **WORK** (Home, Inbox, Sessions, Projects), **BUILD** (Intake, Factory, Agents, Evals, Train),
**RUN** (Loops, Trace, Resources, Ship, then Learn as the list's last place). Settings sits in the foot.

## 3. Connecting a system

**`StudioSystem`** (`OneRoofCore/Studio.swift`) is a runtime One Roof can talk to: an id, a name, a base address, an
optional token, and where it runs in words ("this Mac", "hosted (staging)", "customer VM").

- The built-in system is **Acme Lab on this Mac**, `http://localhost:8113` (`docker compose up -d` in its repo). It
  is always in the list.
- **Add a system** adds another by address. A hosted runtime takes a token, sent as `Authorization: Bearer …`.
- Systems are kept in `studio-systems.json` in One Roof's data folder.

**`SystemClient`** makes the calls. Its rules:

| Rule | Why |
|---|---|
| Synchronous, always called off the main thread | the UI never waits on a network call |
| Every call timed into `calls` (method, path, status, ms, bytes) | the studio's own performance record (§ 7) |
| A timeout per call | a dead system shows as unreachable, never as a hang |
| Redirects are not followed | a hosted runtime answers a missing sign-in with a redirect; showing it as itself beats following it to a login page |
| `transport` hook for tests | tests answer calls without a network |

**`JSONValue`** reads any answer without a schema. Systems differ: a missing field is nil, never a crash.
`at("input_safety.checks")` walks a dotted path.

## 4. The snapshot

**`SystemSnapshot.take`** reads every read endpoint once and keeps what answered:

```
/health  /intake/use-cases  /intake/intents  /control  /audit?limit=20  /cases?limit=50
/factory/recipes  /record  /record/work?limit=200  /evals  /package  /deploys
```

Then it fetches **one full case**: the newest case that ran past intake (has steps). Case summaries leave out the
steps, citations and review, so that's where the evidence for several Factory capabilities comes from.

A snapshot holds `bodies` (path → answer), `failures` (path → error in plain words), `lastIntake` (the newest answer
from *Try a request*, if any) and `sampleCase`. `reachable` means `/health` answered.

**`StudioCenter`** (`OneRoof/UI/V2/V2Studio.swift`) is shared by every studio view: which system is selected, its last
snapshot and the newest intake answer. Writes go through one path that runs the call off the main thread, hands back
the answer or the error in plain words, then refreshes the snapshot so the page shows the system's new state.

**The system bar** at the top of each studio place shows which system is selected, whether it answers, **Refresh**,
and **Add a system**. Hovering over Refresh shows the median and slowest time per endpoint.

## 5. Capabilities and their evidence

**`Blueprint.swift`** holds all 85 capabilities. It is generated by `scratchpad/studio/gen.py` from the stage issues
LAB-2477–2482, which hold the definitive list from the blueprint post. Each `Capability` has its stage, name, layer,
where it runs, what it is, how Acme Lab shows it, where you use it in One Roof, and a list of **evidence**.

**Evidence kinds** (`CapabilityEvidence`):

| Kind | Holds when |
|---|---|
| `endpoint(path)` | the system's endpoint answered |
| `field(path, field)` | the answer at `path` has `field` (dotted), not null |
| `mentions(path, words)` | the answer at `path` contains one of the words |
| `intake(field)` | the newest intake answer has `field` (needs one *Try a request*) |
| `caseMentions(words)` | the newest full case mentions one of the words |
| `studio(feature)` | One Roof itself provides it (the feature is named) |
| `missing(ticket)` | the system lacks it; the ticket that adds it |

**Status rule** (`Capability.status(in:)`): try the evidence in order; the first one that holds decides.

- A system probe that holds → **LIVE**, with the proof in words ("GET /evals answers", "case C-104 shows citation").
- A `studio` entry → **ONE ROOF**.
- Nothing held and a `missing` entry exists → **MISSING**, naming the ticket.
- Nothing held and an `intake` probe exists with no intake tried → **UNPROVEN**, "try a request in Intake to prove it".
- Otherwise → **UNPROVEN**, "no evidence on this system".

**The invariant:** nothing is marked LIVE without evidence from the system itself. A capability can list a system
probe *and* a studio feature; the order decides which one is reported, so a system that does it itself is credited
first.

**`CoverageCount`** counts per status for a stage. The place header shows it (for example "14 live · 1 One Roof").

**The capability list** at the foot of each studio place shows each capability with its tag. Clicking one shows what
it is and how Acme Lab shows it.

### Coverage on Acme Lab (2026-12-03)

77 of 85 provided: 42 proved live on the system, 35 by One Roof; 1 unproven; 7 missing in the engine.

| Stage | Provided | Live | One Roof | Unproven / missing (ticket) |
|---|---|---|---|---|
| 1 Intake | 15/15 | 14 | 1 | none |
| 2 Factory | 12/15 | 8 | 4 | Retrieval unproven (sibling labs run as stubs); Outbox and idempotency (LAB-2472); Circuit breakers (LAB-2488) |
| 3 Agents | 14/14 | 7 | 7 | none |
| 4 Evals | 12/13 | 6 | 6 | Drift monitoring (LAB-2470) |
| 5 Train | 14/14 | 0 | 14 | none |
| 6 Ship | 10/14 | 7 | 3 | Canary and shadow, Signing and SBOM (LAB-2472); Migrations (LAB-2489); Compliance (LAB-2475) |

The seven missing capabilities are engine work in Acme Lab (project LAB-ACME), not One Roof work.

## 6. What One Roof keeps

All of it lives in One Roof's data folder (`Workspace.appSupport`):

| File | What | Doc |
|---|---|---|
| `studio-systems.json` | connected systems | this doc |
| `studio-perf.json` | every system call's time, per path | § 7 |
| `recipes/` | recipes (JSON, one per file) | `02_factory.md` |
| `factory-runs/` | one JSON record per Factory run | `02_factory.md` |
| `agents-records.json` | the work-record cache | `03_agents.md` |
| `studio-train/jobs.json`, `datasets.json` | training jobs and dataset versions | `05_train.md` |
| `studio-registry.json` | the model registry | `05_train.md` |
| `studio-bundles/<system>/` | downloaded install bundles, by version | `06_ship.md` |

Nothing the studio writes goes into the system's repo except a contract export, and only to a folder you choose.

## 7. Performance

- **Every system call is timed.** `StudioPerf` keeps the times per path in `studio-perf.json`. The system bar shows
  the median and slowest time per endpoint. Numbers: `docs/reports/20261203_01_studio-and-2.0.12-performance.md`.
- **The release gate** measures every place's open, fling and reopen gestures. The studio places are in the gate from
  2.0.13 on. The owner's rule for this build (2026-12-03): thresholds are relaxed, every number is documented, and a
  release stops only when a number is far out of range.

## 8. Code map

| File | Role |
|---|---|
| `OneRoofCore/Studio.swift` | JSONValue, StudioSystem(s), SystemClient, SystemSnapshot, Capability, CoverageCount |
| `OneRoofCore/Blueprint.swift` | the 85 capabilities (generated) and `Blueprint.stages` |
| `OneRoofCore/StudioChecks.swift` | intake request checks, Rate, metrics, exams, package checks, promotion gate, agent definitions, model catalogue |
| `OneRoofCore/IntakeContract.swift` | the intake contract designer's logic |
| `OneRoofCore/StudioTrain.swift` | compute targets, data boundary, job templates, datasets, jobs, registry, record export, label next, bundles |
| `OneRoofCore/Factory.swift`, `AgentRecipe.swift` | recipes, runs, fan-out, handoffs |
| `OneRoofCore/AgentRecords.swift` | transcripts → work records → the matrix |
| `OneRoof/UI/V2/V2Studio.swift` | every studio view (system bar, capability list, the six stages' sections, contract designer) |
| `OneRoof/UI/V2/V2PlannedPlaces.swift` | Factory library, run list, recipe editor; places' own pages |
| `OneRoof/UI/V2/V2Agents.swift` | the Agents matrix |
| `OneRoof/AppModel+Factory.swift` | the Factory run loop (ticks, worktrees, delivery) |

Tests: `StudioTests`, `IntakeContractTests`, `FactoryTests`, `AgentRecordsTests`, `AgentRecipeSaveTests`,
`RailPlacesTests` (full suite 1453 green at 2.0.15).

## 9. Releases

| Version | What it added |
|---|---|
| 2.0.12 | Factory runs recipes on tasks; Agents keeps the record; the rail regrouped (WORK / BUILD / RUN) |
| 2.0.13 | The studio: every Build place drives Acme Lab; 85 capabilities with evidence |
| 2.0.14 | All five recipe patterns run, fan-out → merge included; a run's page; Loops by category; studio places no longer marked planned |
| 2.0.15 | Intake contract designer; structured handoffs; live Agents collection plus Kimi transcripts; Learn under Ship |

The user guide for all of this is `docs/help/19_the-studio.md`; the rail is `docs/help/18_the-rail-and-planned-places.md`.

## 10. Decisions

| Decision | Why |
|---|---|
| One Roof reads the runtime's endpoints; it never re-implements runtime behaviour | the studio must prove the system, not itself |
| LIVE only from the system's own answers | a coverage number has to be believable |
| Systems are pluggable by address and token | the same studio works for Acme Lab on this Mac, a hosted runtime, a customer VM |
| Metrics are recomputed by One Roof from counts, with intervals | never just the system's word (see `04_evals.md`) |
| Restricted data never leaves the customer | enforced at job creation (see `05_train.md`) |
| Capabilities the engine lacks are tracked in the engine's project, not faked in the studio | honest coverage; LAB-ACME owns them |

## 11. Open items

- **FA0.9 (LAB-2424):** a real ticket run end to end from the Factory with the owner approving. It needs the owner.
- **Engine gaps** (LAB-2470, 2472, 2475, 2488, 2489) are in LAB-ACME.
- **Retrieval** shows as unproven until the sibling labs run for real rather than as stubs.
- **A hosted system** (Lab 5's hosted service) gets added once it exists; nothing in the studio is Acme-specific.
