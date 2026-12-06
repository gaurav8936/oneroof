# One Roof studio: design documents

This folder is the single home for the design of One Roof as the studio for agent systems: the six stages of *The
Agent System Blueprint* (Intake, Factory, Agents, Evals, Train, Ship) as built in One Roof 2.0.12–2.0.15. New
design documents for these places go here.

| # | Document | Covers | Status |
|---|---|---|---|
| 00 | [The studio](00_studio-overview.md) | connecting a system, the snapshot, capabilities and evidence, coverage, stored files, performance, releases | as built |
| 01 | [Intake](01_intake.md) | try a request, controls, use cases, the contract designer and its scoring | as built |
| 02 | [Factory](02_factory.md) | recipes, runs on a task, five patterns, fan-out, verdicts, handoffs, rollback, the review queue | design + as built § 11 |
| 03 | [Agents](03_agents.md) | the performance record, work records, the matrix, agent definitions, model catalogue | design + as built § 12 |
| 04 | [Evals](04_evals.md) | system exams, Wilson intervals, the metrics library, the gate | as built |
| 05 | [Train](05_train.md) | job templates, the data boundary, datasets, comparison, the model registry, label next, record export | as built |
| 06 | [Ship](06_ship.md) | package checks, promotion, deploys, bundles and rollback | as built |
| 07 | [**Design reference** (4 Dec)](07_design-reference.md) | **the redesign: studio designs systems; Acme 2015 reference; the emulator; four levels per place; recipes v2; D1–D20; build plan E0–E8 (2.0.16)** | design, supersedes 00–06 framing |
| 08 | [**Trials** (4 Dec)](08_trials.md) | **the whole system end to end: SANDBOX rail, rig, scenarios with probes, cast rules, invariants I1–I7, cross-place checks X1–X12, trial sets, impact, efficacy, coverage, faults, the real-mode Ship gate; `trials/` files; D70–D89** | design, supersedes the Scenarios § 22 draft |

## Screenshots

Every place in the current build, daylight plus midnight for the six studio places:
`design/screens/20261203_studio-current-state/` (the `design/` folder is local to this Mac; its README lists each
file). File names follow the rail order, `NN_<place>-<look>.png`:

| NN | Place | NN | Place |
|---|---|---|---|
| 01 | Home | 08 | Evals |
| 02 | Inbox | 09 | Train |
| 03 | Sessions | 10 | Loops |
| 04 | Projects | 11 | Trace |
| 05 | Intake | 12 | Resources |
| 06 | Factory | 13 | Ship |
| 07 | Agents | 14 | Learn |

## Related

- User guide: `docs/help/19_the-studio.md`, and the rail in `docs/help/18_the-rail-and-planned-places.md`
- Build plan and status: `docs/strategy/20261203_01_one-roof-studio-build-plan.md`
- Performance: `docs/reports/20261203_01_studio-and-2.0.12-performance.md`
- Other One Roof architecture: the files one level up in `docs/architecture/`
- Linear: project LAB-ONEROOF-STUDIO (stages LAB-2477–2482), LAB-ONEROOF-FACTORY, LAB-ONEROOF-AGENTS
