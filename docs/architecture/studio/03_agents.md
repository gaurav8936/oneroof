# Agents: the performance record of every agent and model on our own work

**Status:** DESIGN (2026-12-02) + AS BUILT § 12 (2.0.12–2.0.15) · **Date:** 2026-12-03 · **Workstream:** CMN-FOCUS-20261207 (group 6, Agents and Factory) · **Owner:** gaurav · **Linear:** LAB-2360 (plan; decisions LAB-2366–2371), LAB-2361 (v0 MVP; LAB-2372–2382), project LAB-ONEROOF-AGENTS (v1–v3; LAB-2383–2401), LAB-2325 (Agents spike)

> **One line:** the Agents place in One Roof is a **performance record**, not a list: a local database of every piece of work an agent and model did for us, on our projects and data, with what it cost, whether it worked and how much of the owner it needed, so we can say with evidence **which agent and model is good for which kind of task**. Evals are the exams; Agents is the job record; Factory is the playbook that staffs teams from that record.

## 1. Why this, and why now

We run five agents (Claude on two accounts, Codex, Kimi, Gemini/Antigravity, plus open agents like OpenCode and Goose) across many models, on hundreds of tasks a week. Today we choose who does what by habit and by what has limits left. Nobody can answer, with numbers:

- Which agent and model fixes our Swift bugs best? Writes our docs best? Does deploys without breaking things?
- What did a shipped feature cost, per agent and model, in dollars and in subscription limits?
- Which one needs the owner least: fewest permission asks, corrections and redirects?
- Is a new model better than the old one **on our work**, not on a public leaderboard?

A list of agents and their status (the top-bar badges `C1 47% · week`, `CX 4% · 5h`, `GM off`, `AG ready` …) answers "who is available". It does not answer "who is good at what". That is the job of the Agents place.

## 2. Agents vs Evals vs Factory: three different jobs

| | **Evals** (exists) | **Agents** (this doc) | **Factory** (next) |
|---|---|---|---|
| Analogy | The exam | The job performance record | The playbook and the staffing desk |
| Question | How does a model score on a fixed test? | How has each agent and model actually done on our real work? | Which team of agents should do this kind of task, and how do they work together? |
| Data | Public benchmarks (MMLU, MathQA, Humanity's Last Exam …) and our own project evals | Every real session, ticket, commit, review, loop run and cost, on our projects | Recipes (roles, pattern, finish line, budget) and their runs |
| Conditions | Controlled: same questions for everyone | Real life: different tasks, messy, but it is the work we actually do | Uses Agents' record to pick who plays each role |
| Output | A score per benchmark | A "good for" profile per agent and model, per kind of task | A recipe run, which then becomes new rows in the Agents record |

**How they connect:**

- Agents **reads** Evals results as one input (an "exam score" column next to the job record), but is not limited to them.
- Factory **reads** Agents to staff a recipe ("the best reviewer for Swift bug fixes under $2"), and every Factory run **writes back** to Agents.
- Agents **feeds** Evals: a real task an agent failed becomes a candidate golden task for our project evals.

## 3. The unit we measure: a work record

Everything rests on one row: **one piece of work, by one agent and model, on one task**.

A work record holds:

| Part | What it is | Example |
|---|---|---|
| **Who** | Agent runtime, account, model (and model version), sub-agents and their models | Claude Code · C1 · claude-opus-5-5, 2 Haiku sub-agents |
| **What** | The task: ticket, repo, kind of task, size, risk | LAB-2364 · oneroof · bug fix · Swift · small |
| **How it went** | Started, ended, active time, tool calls, files and lines changed, chapters | 48 min, 132 tool calls, 4 files |
| **What it cost** | Tokens per model, dollars, share of the subscription limit used | 3.1 M tokens, $6.40, 4% of C1's week |
| **Owner effort** | Permission asks, owner messages, corrections, redirects, review comments | 3 asks, 2 corrections |
| **Result** | Finished? Passed QA first time? Merged and shipped? Reverted, reopened or bug filed later? | QA passed first time, shipped, not reopened in 14 days |

The kind of task is what makes "good for what" possible, so it gets its own list (§ 5).

## 4. What we measure: the metrics

No single magic score. Six families, each shown on its own, then combined only where it helps.

| Family | Metrics | Where the data comes from (today) |
|---|---|---|
| **1. Did it finish?** | finished · stalled · abandoned · crashed · hit a usage limit · logged out | roofd sessions and `history_sessions`; agent transcripts; usage badges |
| **2. Was it accepted?** | QA passed first time · PR merged · loop outcome approved vs rejected · CI green on first push | Linear state history (QA → Shipped or back); Woodpecker; loop ledger `outcomes` |
| **3. Did it stick?** | not reverted, not reopened, no follow-up bug linked within 14 days; follow-up fix commits on the same lines | git (reverts, later commits on the same lines via `attributions`); Linear relations |
| **4. How much of the owner did it need?** | permission asks · owner messages per hour · corrections and redirects · review comments per 100 lines | `decisions` (asks and answers); transcripts (owner turns); `review_comments` |
| **5. What did it cost?** | tokens per model · dollars · share of 5-hour and weekly limits · cost per shipped ticket | transcripts (Claude `~/.claude/projects`, Codex `~/.codex/sessions`, Kimi); `subagents.tokens`; loop `runs.cost_usd`; the cost-ledger skill |
| **6. How fast?** | wall time · active time · time to first useful commit · time from start to QA | sessions, `chapters`, git, Linear |

**Derived views** (computed, never stored as truth): success rate (2 and 3 together), owner-effort score, cost per success, and **value per dollar**: successes per $100.

**Fairness rules** (real work is not a controlled test):

1. **Compare within a kind of task**, never across. A Claude score on hard Swift work is not compared with a Kimi score on easy docs.
2. **Show the sample size** on every number. Below 5 work records, show "not enough yet" instead of a rank.
3. **Model versions are separate rows.** A new model starts a new record; it does not inherit the old one's.
4. **Show the spread, not just the average**: the typical case and the worst 10%.
5. **Size and risk adjust**: compare small with small, large with large.

## 5. Kinds of task: the list that makes "good for what" possible

Two levels: a short fixed list of **kinds**, and free **tags** under them.

| Kind | Examples |
|---|---|
| Build | new feature, new screen, new endpoint |
| Fix | bug fix, crash, regression |
| Change | refactor, migration, upgrade, rename |
| Test | write tests, fix flaky tests, eval harness |
| Review | code review, second opinion, verify a claim |
| Research | look up facts, prices, compare options |
| Write | docs, strategy, handoffs, blog, copy |
| Design | UI, mockups, visual polish |
| Data and ML | data pipelines, training, analysis |
| Ops | deploy, CI, infra, release, cleanup |
| Plan | break down work, estimate, triage |

**Tags** add the detail: repo, language (Swift, Python, TypeScript …), product (One Roof, Agent Air …), size (small, medium, large), risk (low, touches prod).

**How a task gets its kind:** first from Linear (the Type label, project and team), then from the repo and files changed, then a cheap model reads the session's first ask and suggests a kind the owner can correct with one click. A corrected kind is kept as a teaching example for the classifier.

## 6. The store: a performance database we design

A local database on this Mac, **separate from roofd's session store**, so collecting never slows or risks live sessions.

- **Where:** `~/Library/Application Support/OneRoof/agents.db` (SQLite, the same engine One Roof uses everywhere).
- **Shape:** facts are **added, never edited** (append-only). A correction is a new row that supersedes the old one, so history is never lost.
- **Fed by collectors**, one per source, each re-runnable and safe to run twice:

| Collector | Reads | When |
|---|---|---|
| Sessions | roofd store: sessions, `history_sessions`, `chapters`, `subagents`, `decisions`, `attributions`, `review_comments` | live, as sessions end |
| Transcripts | Claude, Codex and Kimi session files: tokens per model, owner turns, tool calls | as sessions end, plus nightly |
| Linear | ticket kind, labels, project, state history (QA passed, reopened) | nightly |
| Git | commits with ticket keys, reverts, later fixes on the same lines | nightly |
| CI and deploy | Woodpecker pass or fail per push | nightly |
| Loops | loop ledger `runs` and `outcomes` | nightly |
| Limits | the usage badges: share of 5-hour and weekly limits | every few minutes (already measured) |
| Evals | benchmark and project-eval results | when an eval run finishes |

**Main tables:**

| Table | One row per |
|---|---|
| `agents`, `accounts`, `models` | agent runtime; signed-in account and plan; model and version |
| `tasks` | a task (Linear ticket, or an untracked session's ask), with kind and tags |
| `work_records` | one agent and model doing one piece of one task (the unit in § 3) |
| `signals` | one measured fact: (work record, metric, value, source, when) |
| `outcomes` | what happened later: QA passed, merged, reverted, reopened, bug linked |
| `eval_results` | an imported benchmark or project-eval score, per model |
| `kind_labels` | the owner's corrections of a task's kind (teaching examples) |

**The hard part is joining.** A session must be tied to a task, and a task to commits and outcomes. The keys we already have: the ticket key in every commit message (`LAB-2364 · […]`), the `[Claude]`/`[Codex]` prefix and Agent label on tickets, session names, worktree branch names, and roofd's session id written into `attributions`. Work with no ticket still counts, under an "untracked" task made from the session's first ask.

**Privacy and size:** the database keeps numbers, ids and short summaries, never full transcripts or code. It stays on this Mac, like roofd's store. It is not pushed or synced.

## 7. What the Agents place shows

1. **Roster strip** (exists today as the top-bar badges): who is signed in, limits left. It stays at the top of the page.
2. **The matrix:** kind of task (rows) × agent and model (columns). Each cell shows success rate, cost per success, owner effort, and how many records it rests on. The best cell in each row is marked, but only when there is enough data.
3. **An agent's page:** its profile ("good for", "avoid for"), trends over time, cost, limits, recent work records, how its models compare, and any exam scores from Evals beside the job record.
4. **A work record's page:** the full row from § 3, with links to the session, ticket, commits and review.
5. **Ask it:** "who should fix a Swift bug under $3?" gives a ranked answer with the reason and the evidence. Factory asks the same question when it staffs a recipe.

## 8. The plan: MVP first, then grow

| Stage | What ships | Proof it is done |
|---|---|---|
| **v0 · Backfill (MVP for Monday)** | `agents.db` with collectors for sessions, Claude and Codex transcripts, Linear and git; **backfill the last 30 days**; kinds from Linear labels plus repo; families 1, 2, 3 and 5 (finish, accepted, stuck, cost). The Agents place shows the roster strip, the matrix and an agent's page from real data | The matrix fills with real numbers for at least 4 kinds of task and 3 agents, every number with its sample size; tests; screenshots light and dark |
| **v1 · Live** | Collectors run as sessions end and nightly; owner effort (family 4) and speed (family 6); the model-based kind classifier with one-click correction; work record pages | Yesterday's work appears by 08:00 without anyone running anything |
| **v2 · Recommend** | "Ask it" answers; profiles ("good for", "avoid for"); trends by model version; Evals results beside the job record | The answer to "who should do X" cites at least 5 records |
| **v3 · Close the loops** | Factory reads it to staff recipes and writes its runs back; failed real tasks become candidate project evals | A Factory run's records appear in the matrix |

**What v0 deliberately leaves out:** live collection, the kind classifier, quality judged by a model, Kimi and Gemini transcripts (added in v1 when their file formats are read), and recommendations.

**In Linear (2026-12-02):**

| Stage | Where | Issues |
|---|---|---|
| Decisions (§ 10) | CMN-FOCUS-20261207, under LAB-2360, Day 2 | AD1 kinds LAB-2366 · AD2 success LAB-2367 · AD3 cost LAB-2368 · AD4 backfill LAB-2369 · AD5 model-judged quality LAB-2370 · AD6 where it lives LAB-2371 |
| v0 MVP | CMN-FOCUS-20261207, under LAB-2361 | store LAB-2372 · collectors: sessions LAB-2373, Claude LAB-2374, Codex LAB-2375, Linear LAB-2376, git LAB-2377 · join LAB-2378 · metrics LAB-2379 · prices LAB-2380 · backfill LAB-2381 · Agents page LAB-2382 (Monday) |
| v1 · Live | LAB-ONEROOF-AGENTS | LAB-2383–2392 |
| v2 · Recommend | LAB-ONEROOF-AGENTS | LAB-2393–2397 |
| v3 · Close the loops | LAB-ONEROOF-AGENTS | LAB-2398–2401 |

## 9. Risks and how we handle them

| Risk | Handling |
|---|---|
| Unfair comparisons (the hard tasks went to one agent) | The fairness rules in § 4: within a kind, by size, sample size shown, spread shown |
| Bad joins (a session tied to the wrong ticket) | Join only on explicit keys; anything unsure goes to "untracked" rather than to a guess; join rate shown on the page |
| Too little data per cell | Show "not enough yet"; roll up to the kind when tags are too thin |
| Measuring what is easy, not what matters | Results (accepted, stuck) weigh more than activity (lines, tool calls); activity is never ranked on its own |
| Transcript formats change | One collector per source, each with its own tests and a "last read OK" line on the page |
| Cost drift (prices change) | Prices are stored with a date; dollars are recomputed from tokens, never typed in |

## 10. Open questions for the owner

1. **The kinds list (§ 5):** keep these 11, or add or merge some?
2. **What counts as success for you?** Proposed: QA passed first time and not reopened or reverted within 14 days. Stricter or looser?
3. **Subscription vs dollars:** for Claude and Codex on plans, rank cost by share of the weekly limit, by dollar equivalent, or both?
4. **Backfill window:** 30 days (proposed), or back to when roofd's history starts?
5. **Should model-judged quality** (a second model grades a diff or a doc) come in v1, or stay out until results-based metrics prove too thin?
6. **Where it lives:** One Roof only (proposed), or also published as a read-only page in the Zibajoon console later?

## 11. Related

- Focus tracker: `_common/docs/strategy/20261202_00_focus-tracker-ready-for-monday.md` (group 6)
- Factory: `02_factory.md` (same folder)
- Rail and Factory design (owner, 2026-11-19): `labs/labs-docs/projects/lab-oneroof-enhancements/20261119_01_one-roof-roadmap-left-rail-and-agent-factory.md` ("Agents is the roster, Factory is the playbook")
- Planned-place copy today: `app/Sources/OneRoofCore/Look.swift` (`PlannedPlaceCopy`)
- Data already recorded: `app/Sources/OneRoofCore/SessionStore*.swift`, `app/Sources/OneRoofCore/LoopLedger.swift`
- Skills that help: `cost-ledger` (cost from usage), `agent-sxs` (controlled side-by-side, the bridge between Evals and Agents), `regression-corpus` (real failures → golden tasks)

## 12. As built (2.0.12–2.0.15)

The sections above are the design as planned on 2026-12-02. This section records what shipped, and where it differs.
Screenshots: `design/screens/20261203_studio-current-state/07_agents-*.png`.

### 12.1 What shipped against the plan

| Plan | Shipped | Difference |
|---|---|---|
| v0 store `agents.db` (SQLite) | a JSON cache, `agents-records.json`, re-reading only transcript files whose size or modification time changed | the append-only SQLite store waits until the record outgrows the cache |
| v0 collectors: sessions, Claude, Codex, Linear, git | **Claude Code and Codex transcripts** from every account folder (`~/.claude*/projects`, `~/.codex*/sessions`), joined to Linear tickets by key | git and roofd session joins are still to come |
| v1 Kimi and Gemini transcripts | **Kimi Code** (`~/.kimi*/sessions/<workdir>/<session>/agents/main/wire.jsonl`, LAB-2388, 2.0.15) | Gemini / Antigravity stores SQLite with binary blobs; not read until the format is known (LAB-2388 stays open for it) |
| v1 live collection by 08:00 | **collection every 30 minutes while One Roof runs**, first 2 minutes after launch (LAB-2383, 2.0.15) | no separate nightly job; One Roof is always running on this Mac |
| v0 kinds from Linear labels | `TaskKind.guess(ask:linearType:)`: the Linear Type label plus the first ask, deterministic | the model classifier with one-click correction is LAB-2386 |

### 12.2 The work record

**`WorkRecord`** (`OneRoofCore/AgentRecords.swift`): one per transcript session.

| Field | How it is read |
|---|---|
| agent, account, model | the folder and the model with most output tokens |
| kind | `TaskKind` (11 kinds: build, fix, change, test, review, research, write, design, data and ML, ops, plan) |
| active minutes | time with activity; gaps over 5 minutes don't count |
| first ask | the owner's first message, shortened; harness hook output stripped (`stripHooks`) |
| tickets | tracker keys in asks and replies (2–5 capitals, dash, 1–5 digits), minus standards that look like keys (ISO, UTF, SHA, GPT…) |
| tokens per model | input, cache read, cache write, output |
| owner turns | how many times the owner wrote |
| ended on answer | the transcript ends on the agent's own answer, not a pending tool call or an unanswered ask |

A transcript with no owner ask isn't work and makes no record. Unknown lines are skipped, so a format change drops
fields rather than crashing.

### 12.3 The matrix

**`AgentMatrix.build(records, ticketState)`**: rows are kinds, columns are `agent · model` (busiest first). Each
cell: records, finished (ended on answer), **accepted** (ticket reached QA or Shipped, of those whose ticket state is
known), median tokens, median active minutes, owner turns per record.

**Fairness rule:** below **5 records** (`minRecords`) a cell says "not enough yet" instead of ranking. The best cell in
a row is marked only among cells with enough records.

### 12.4 The studio side (stage 3)

Under the record, the Agents place shows the connected system's side:

- **Agent definitions** (`AgentDefinition`): One Roof's own agents (the harnesses on this Mac) and the system's
  agents, one per distinct agent and model in its recipes' roles. Each has model, serving, harness, tools,
  instructions and permissions.
- **Model catalogue** (`ModelCatalogue`): every model the system's controls allow, sorted into **Closed** (hosted
  API through the gateway), **Open-weight** (own GPU: vLLM, llama.cpp), **Classic** (CPU, ONNX) and **Code and rules**
  (in process), with the data classes each may see.
- **The system's record**: its own work records per step (`GET /record`, `/record/work`).

### 12.5 Capabilities (stage 3, 14)

On Acme Lab: **14 of 14 provided, 7 live, 7 One Roof**. Live from the system: Model catalogue, Tools and context,
Closed models, Classic models, Work records, Reviewer verdicts, Cost and limits. One Roof: Agent definitions,
Harnesses, Routing by evidence, Open-weight models, Model gateway, Inference serving, Identity and permissions. The
engine's own model gateway is LAB-2468; until then One Roof's hosted connections provide it.

### 12.6 Code

`OneRoofCore/AgentRecords.swift`, `OneRoofCore/StudioChecks.swift` (`AgentDefinition`, `ModelCatalogue`),
`OneRoof/UI/V2/V2Agents.swift` (`AgentRecordCenter`, `AgentsRecordView`), `OneRoof/UI/V2/V2Studio.swift`
(`StudioAgents`). Tests: `AgentRecordsTests`, `StudioTests`.


## 13. Agent design (2.2.0, LAB-2966 · LAB-2973)

**Agents › Architecture** shows each system's agent architecture, derived from its recipe and agents: the orchestrator
(code), the planner, worker subagents (one per part when a worker takes the planner's scope list), adjudicators (code
checks first, then the rubric) and the people at the gates, each with its typed contract (ports, result values, budget,
tools, stop rule, where it escalates), and the live DAG with each step's state, tier and mode after the last run.
Code: `OneRoofCore/AgentDesign/` (`AgentRoles.swift`, `ContextPacks.swift`, `DagRunner.swift`, `RunStaging.swift`,
`ToolTiers.swift`, `ToolInsights.swift`, `Adjudicator.swift`, `DesignRun.swift`). Design:
`docs/architecture/agent-design/01_agent-design.md`.
