# One Roof as the studio — build plan

**Date:** 2026-12-03 · **Status:** ACTIVE · **Priority:** 1 of 2 (owner 2026-12-03: build out One Roof first, then Lab 5's hosted service) · **Linear:** project LAB-ONEROOF-STUDIO (LAB-2477–2482)

## 1. What this is

*The Agent System Blueprint* (`_common/blogs/20261203_exams-records-and-crews/index.md`, published 2026-12-03) defines a framework of six stages — **Intake, Factory, Agents, Evals, Train, Ship** — and a capability map of **85 capabilities** (§ "Framework capabilities"). One Roof is the studio where systems like Lab 5 are designed, proven and shipped. This build gives One Roof every capability in that map, stage by stage.

The rail already has the places for it: Work · Build · Run, with Intake as a new place (LAB-2452, ships in 2.0.12). Today Agents and Factory are planned places (`labs/oneroof/app/Sources/OneRoof/UI/V2/V2PlannedPlaces.swift`); Train and Ship too.

## 2. The six stages

| Stage | Issue (milestone) | Capabilities | What One Roof gains | Feeds from |
|---|---|---|---|---|
| 1 Intake | LAB-2477 (S1) | 15 | use cases, intent classification, channels, restrictions, customer controls, input safety | LAB-2453 (the Intake place) |
| 2 Factory | LAB-2478 (S2) | 15 | recipes (crew patterns: pipeline, maker → checker, two answers → judge, loop, fan-out), runs, code vs small model vs language model per step | LAB-ONEROOF-FACTORY · `20261202_03_factory-teams-of-agents.md` · focus group 6 (FA0.1–FA0.9, LAB-2416–2424) |
| 3 Agents | LAB-2479 (S3) | 14 | the performance record: one row per step, cost, latency, reviewer verdicts, "did it hold" | LAB-ONEROOF-AGENTS · `20261202_02_agents-performance-record.md` · focus group 6 (LAB-2361) |
| 4 Evals | LAB-2480 (S4) | 13 | golden sets, exams with Wilson intervals, old vs new version, the judge on a sample | — |
| 5 Train | LAB-2481 (S5) | 14 | data from the record, fine-tuning, domain pre-training, learning from reviewers, model registry | — |
| 6 Ship | LAB-2482 (S6) | 14 | package manifest, signing, hosted or on-site install, per-customer upgrades and rollback | Lab 5 package (`labs/acme-lab/packaging/`) |

Each issue lists its capabilities as a checklist (name, layer, where it runs, what it is, and how Acme Lab shows it). The capability map in the post is the definitive list.

## 3. Order

1. **Finish focus group 6 first** (Agents and Factory v1, LAB-2360–2363 and FA0.1–FA0.9): it is the start of stages 2 and 3.
2. **Stages 1–3** (Intake, Factory, Agents): what everything else reads from.
3. **Stage 4** (Evals): proves a recipe before it ships.
4. **Stages 5–6** (Train, Ship): close the loop and hand off to Lab 5's hosted service (LAB-ACME, focus group 7, priority 2).

Within a stage: the capabilities that Acme Lab already shows working go first — copy the behaviour into One Roof, then generalise.

## 4. Rules

- One worktree per unit when lanes run in parallel; every commit names its ticket.
- One Roof ships only through the install runbook (`_common/scripts/release/oneroof-install.sh`, `_common/docs/runbooks/20261022_01_one-roof-install-and-run-the-right-version.md`); never move the installed app aside.
- Redesigns never lose data or features (memory: redesign rules). Real data, no placeholder text.
- Every step: a Linear comment, a Slack milestone (`~/.claude/slack-bot/notify-self.sh "LAB-ONEROOF-STUDIO · …"`), and this page updated.

## 5. Status (2026-12-03, evening)

**Built:** every stage has its place in One Roof, driving a connected system (Acme Lab on this Mac first) and showing
its capabilities with evidence. Probed on Acme Lab: **77 of 85 provided**: 42 proved live on the system, 35 provided
by One Roof itself; 1 unproven; 7 missing in the engine, each with its ticket.

| Stage | Provided | Live on Acme Lab | One Roof | Unproven / missing (ticket) |
|---|---|---|---|---|
| 1 Intake (LAB-2477) | 15/15 | 14 | 1 | — |
| 2 Factory (LAB-2478) | 12/15 | 8 | 4 | Retrieval unproven (the sibling labs run in stub mode); Outbox and idempotency (LAB-2472); Circuit breakers (LAB-2488) |
| 3 Agents (LAB-2479) | 14/14 | 7 | 7 | — |
| 4 Evals (LAB-2480) | 12/13 | 6 | 6 | Drift monitoring (LAB-2470) |
| 5 Train (LAB-2481) | 14/14 | 0 | 14 | — (jobs start on this Mac; other targets: copy the command) |
| 6 Ship (LAB-2482) | 10/14 | 7 | 3 | Canary and shadow, Signing and SBOM (LAB-2472); Migrations (LAB-2489); Compliance (LAB-2475) |

**Releases:** 2.0.12 (Factory runs recipes, Agents keeps the record, rail) released and installed; 2.0.13 (the studio)
in its release chain. Performance: `docs/reports/20261203_01_studio-and-2.0.12-performance.md`.

**Left for One Roof:** FA0.9 (a real ticket run end to end from the Factory, owner approving), screenshots of the
studio places in the three themes, and the Factory v1 items (fan-out → merge, a run's page). **Left for the engine
(LAB-ACME, priority 2):** the seven missing capabilities above.
