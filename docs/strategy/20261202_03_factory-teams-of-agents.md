# Factory: teams of agents for a kind of task, run on real work

**Status:** STRATEGY DRAFT · **Date:** 2026-12-02 · **Workstream:** CMN-FOCUS-20261207 (group 6, Agents and Factory) · **Owner:** gaurav · **Linear:** LAB-2360 (plan; decisions LAB-2411–2415), LAB-2362 (v0 MVP; LAB-2416–2424), project LAB-ONEROOF-FACTORY (v1–v3; LAB-2425–2439 + moved LAB-1245, LAB-2330, LAB-198, LAB-1246), LAB-2363 (release)

> **One line:** Factory is where you **design a team of agents for a kind of task and run it on real work**. A recipe names the roles, which agent and model plays each, the pattern they work in, the finish line and the budget. **Run on a task** turns the recipe into a plan that One Roof's existing objectives engine already knows how to run. Agents tells Factory who is good at what; every Factory run adds evidence back to Agents.

## 1. Why this, and why now

Today almost everything is done by one agent at a time, mostly Claude, chosen by habit. The owner's ask (AGENT FACTORY, 2026-10-31): "create purpose-built teams of agents optimized for specific tasks … pull from Codex, from Claude, and from open-source models … instead of just doing everything with Claude." Three things go wrong with one agent doing everything:

- **It marks its own homework.** A reviewer from the same agent and model shares the same blind spots. LAB-1245 asks for the tool to enforce a different reviewer.
- **It is expensive.** Opus does research and docs that a cheaper agent does as well.
- **It runs out.** One subscription's 5-hour and weekly limits stop the work.

A team of different agents with a fixed way of working, a finish line and a budget fixes all three, and it can be repeated.

## 2. Factory vs Agents vs Evals vs Loops vs Objectives

| | What it is | Question it answers |
|---|---|---|
| **Agents** | The performance record (strategy `20261202_02`) | Who is good at what, on our work? |
| **Evals** | The exams | How does a model score on a fixed test? |
| **Factory** | **The playbook and the production line** | Which team, working how, should do this kind of task, and run it now |
| **Objectives** (exists, in Projects/Home) | A one-off goal: a planner session writes a fresh plan, the owner approves, One Roof runs the steps | How do I get this one thing done? |
| **Loops** (exists) | Work that runs by itself on a schedule, with a check and stop rules | What should keep happening every night? |

**How they connect:**

- A **recipe is a reusable plan template**. An objective's plan is written fresh each time; a recipe's plan comes from the recipe. Both run on the same engine.
- Factory **asks Agents** who should fill each role (from evidence, later); every run **writes work records** to Agents.
- A recipe that proves itself (enough runs, high pass rate, steady cost) can be **promoted to a Loop**.
- Evals can test a recipe against a fixed set of tasks before it is trusted (agent-sxs skill).

## 3. What exists today (the head start)

| Piece | Where | State |
|---|---|---|
| **Recipe format** v1: roles (agent, model, one-line job, folders it may write), pattern, finish line (a command that exits 0, result to QA / PR / report), budget (minutes, dollars, rounds, parallel ≤ 3) | `app/Sources/OneRoofCore/AgentRecipe.swift` (LAB-2329, shipped) | Done, with validation in plain words ("a checker on the same agent and model as the maker") |
| **Five built-in recipes**, one per pattern | same file; listed in `docs/help/18_the-rail-and-planned-places.md` | Done |
| **Recipe library** on the Factory page; own recipes as JSON files; Copy as JSON; Reload | `V2PlannedPlaces.swift` `FactoryLibrary` (LAB-2330 first cut) | Done; **Run on a task** is a disabled button |
| **Objectives engine**: plan of steps (agent, account, model, depends, done_when, prompt), owner approves, steps start as sessions in dependency order with a step cap, `.done` / `.failed` markers, plan editing | `OneRoofCore/Objectives.swift`, `AppModel+Objectives.swift`, `PlanPanelView.swift` | Done and in use |
| **Router**: kind → ordered agent choices, reordered by budget, skips seats near their 5-hour or weekly limit, keeps a review off the writer's vendor | `OneRoofCore/Router.swift` (kinds today: research, code, review, docs) | Done; rules are hand-written |
| **Rotation**: a step whose seat nears its limit writes a handoff and restarts on the router's next choice | `AppModel+Objectives.swift` `rotateIfNeeded` | Done |
| **Worktrees and lanes**: `wt-new.sh` / `wt-land.sh`, fleet guard (max 3 lanes) | `_common/scripts/` | Done |

**What is missing** is the part between a recipe and a plan, the pattern's control flow (send back to the maker, repeat until green, judge, split and merge), running the finish line, enforcing the budget, and the run history.

## 4. The three things a recipe defines (unchanged from the 2026-11-19 design)

1. **The team:** roles (planner, builder, reviewer, tester, researcher, writer …), which agent and model plays each, the folders each may write, the one-line job.
2. **The pattern:** how the roles work together.

| Pattern | Flow | Control flow needed |
|---|---|---|
| Pipeline | planner → builder → tester → writer | **Straight line** (the engine runs it today) |
| Maker → checker | maker → checker → back to the maker until the checker passes | One round is a straight line; **more rounds need a back edge** |
| Two answers → judge | first and second in parallel → judge picks or combines | **Straight line** with two parallel steps (depends) |
| Loop until the check passes | builder → check → builder … | **Repeat** until the finish line or the budget |
| Fan-out → merge | splitter → workers in parallel worktrees → merger | **Dynamic**: the number of parts is known only after the splitter |

3. **The finish line and budget:** a command that exits 0 when done, where the result goes, and the minutes, dollars, rounds and parallel parts it may spend.

## 5. How a run works

```
 Factory › recipe › Run on a task
        │  task: a Linear ticket (default) or a typed ask; repo; worktree
        ▼
 Compile  recipe + task  →  plan (one step per role, in the pattern's order, each with prompt, agent, model, depends)
        │  empty roles filled by the Router (later: by Agents' evidence)
        ▼
 Owner approves the plan        (the same plan screen objectives use; edit any step)
        ▼
 Objectives engine runs the steps as sessions in a worktree (rotation, step cap, markers)
        │  pattern controller: send back / repeat / judge / split, within the budget
        ▼
 Finish line: run the check → result to QA (evidence comment) / PR / report
        ▼
 Run record: recipe, task, steps, agents and models, cost, rounds, pass or fail  →  recipe page history  →  Agents
```

**Role prompts** are built from the recipe (the role's one-line job), the task (ticket title, description, done-when), the pattern's handoff from the previous role (a short handoff file), and the finish line. The checker and judge get a fixed instruction set (what to check, how to answer pass or fail with reasons) so their verdict can be read by One Roof.

**Safety:** every run is approved by the owner first (until a decision says otherwise); runs happen in a worktree, never on the main working branch directly; lanes respect the fleet guard; the budget stops the run with a report instead of overspending.

## 6. What the Factory place shows

1. **Library** (exists): built-in and own recipes, each with its one line (pattern · agents · budget) and whether it can run.
2. **A recipe's page:** roles and who plays each, the pattern drawn as steps, finish line, budget, and **past runs** (task, result, cost, rounds, time) with pass rate and cost per pass.
3. **New recipe / Edit:** a form over the recipe format (start from a built-in), with the plain-words validation; saves the JSON file.
4. **Run on a task:** pick a ticket or type an ask → see the compiled plan → approve → watch it run (sessions open in Sessions) → result.
5. **A run's page:** each step, its session, handoffs, the checker's or judge's verdicts, cost, the finish line result.

## 7. The plan: MVP first, then grow

| Stage | What ships | Proof it is done |
|---|---|---|
| **v0 · Run a recipe (MVP for Monday, LAB-2362)** | Recipe page; New and Edit; compile recipe + task → plan for the **straight-line patterns** (pipeline, maker → checker one round, two answers → judge); approve and run on the objectives engine; checker and judge verdicts read; finish line check and result to QA / PR / report; run records and history on the recipe page; built-in recipes reviewed against the agents this Mac has signed in | A real ticket is done end to end by a two-agent recipe (Claude builds, Codex checks) from the Factory, owner only approving; tests; screenshots light and dark |
| **v1 · Patterns that repeat and split** | Maker → checker for several rounds; loop until the check passes; fan-out → merge (splitter writes the parts, workers in worktrees ≤ 3 lanes, merger checks the whole); budget enforcement (minutes, dollars, rounds) with a stop report; structured handoffs between roles; a run's page | Each of the five patterns completes a real task; a run that hits its budget stops and reports |
| **v2 · Smart staffing** | Roles filled from Agents' evidence (AG2.1) instead of fixed choices ("auto" role); one list of kinds shared by Router, Agents and Factory; "which recipe fits this ticket?"; compare two recipes on the same task (agent-sxs); recipe stats (pass rate, cost per pass) next to single-agent runs of the same kind | A recipe with "auto" roles picks agents with cited evidence; a comparison of two recipes on 5 tasks is shown |
| **v3 · Production line** | Promote a proven recipe to a Loop; start recipes from a Linear label or the Inbox; share recipes (export, import, the kit library); team recipes (ties to team-scale delivery, T1) | A promoted recipe runs as a loop for 3 nights in shadow, then live |

**What v0 deliberately leaves out:** multi-round and repeating patterns, fan-out, budget enforcement beyond a warning, smart staffing, promotion to loops.

**In Linear (2026-12-02):**

| Stage | Where | Issues |
|---|---|---|
| Decisions (§ 9) | CMN-FOCUS-20261207, under LAB-2360, Day 2 | FD1 engine LAB-2411 · FD2 approval LAB-2412 · FD3 Monday scope LAB-2413 · FD4 what a task is LAB-2414 · FD5 built-in team LAB-2415 |
| v0 MVP | CMN-FOCUS-20261207, under LAB-2362 | recipe page LAB-2416 · new/edit LAB-2417 · compile LAB-2418 · verdicts LAB-2420 · built-ins LAB-2423 (Day 3) · run on a task LAB-2419 · finish line LAB-2421 · run records LAB-2422 · proof LAB-2424 (Monday) |
| v1 · Patterns that repeat and split | LAB-ONEROOF-FACTORY | LAB-2425–2430, LAB-1245, LAB-2330 |
| v2 · Smart staffing | LAB-ONEROOF-FACTORY | LAB-2431–2435, LAB-198, LAB-1246 |
| v3 · Production line | LAB-ONEROOF-FACTORY | LAB-2436–2439 |

## 8. Risks and how we handle them

| Risk | Handling |
|---|---|
| Agents talk past each other (lost context between roles) | Short structured handoff file per role; the next role's prompt includes it; v1 makes the format strict |
| A checker rubber-stamps | Different agent and model enforced (exists); fixed checker instructions; the checker must cite evidence; Agents measures checker catch rate later |
| Runaway cost or loops | Budget per run; rounds cap; v0 warns, v1 stops; owner approves every run |
| Too many parallel sessions (the Mac hung on 28 Nov) | Fleet guard lanes (max 3); one simulator rule; fan-out only in v1 |
| Two agents edit the same files | One worktree per run; parallel workers get their own worktrees and the merger lands them |
| A recipe names an agent that is signed out | Validation at run time; Router fills from the next choice; the plan screen shows it before approval |

## 9. Open questions for the owner

1. **The engine:** run recipes on the existing objectives engine (proposed), or build a separate runner?
2. **Approval:** owner approves every run's plan (proposed for now), or proven recipes run without asking later?
3. **Monday scope:** the three straight-line patterns (proposed), or fewer (maker → checker only) to leave time for Agents?
4. **What a task is:** a Linear ticket only (proposed default), or also a typed ask with no ticket?
5. **Built-in team:** the built-ins use Gemini as a judge and Kimi as a fixer; Gemini shows "off" on this Mac. Swap to agents that are signed in, or keep and sign Gemini in?

## 10. Related

- Focus tracker: `_common/docs/strategy/20261202_00_focus-tracker-ready-for-monday.md` (group 6)
- Agents strategy: `docs/strategy/20261202_02_agents-performance-record.md`
- Original design (owner, 2026-11-19): `labs/labs-docs/projects/lab-oneroof-enhancements/20261119_01_one-roof-roadmap-left-rail-and-agent-factory.md`
- Code: `OneRoofCore/AgentRecipe.swift`, `OneRoofCore/Objectives.swift`, `OneRoofCore/Router.swift`, `OneRoof/AppModel+Objectives.swift`, `OneRoof/UI/V2/V2PlannedPlaces.swift`
- Skills: `plan-objective` (planner format), `agent-sxs` (compare recipes), `loop-author` and `loop-shadow` (promotion to loops), `run-agent` (headless agents)
