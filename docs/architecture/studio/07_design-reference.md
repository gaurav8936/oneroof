# One Roof studio: the design reference

**Status:** DESIGN (2026-12-04) · supersedes the framing of `00`–`06` in this folder where they differ (those stay the
record of what was built in 2.0.12–2.0.15) · **Project:** LAB-ONEROOF-STUDIO · **Owner:** gaurav · **Design canvas:**
<https://claude.ai/artifact/Ss6B4bXXWtd7beC7URum33>

> **One line:** One Roof is the studio where agent systems are **designed**, proved and packaged. Its six Build and Run
> places follow the six stages of *The Agent System Blueprint*. It ships with a **reference system, Acme 2015**, and an
> **emulator** that runs it on a reference dataset, so every place has something real to show, every design can be
> previewed, and anyone can learn how the pieces fit, without a live runtime and without the labs on hypothesys.ai.

---

## 0. How to use this document

This is the single reference for the studio's design: the thinking, the concepts, the architecture, every decision and
the detailed design of each place. It is written for people and for coding agents (Claude Code, Codex) who will build
it.

- **Authority.** Where this document and the as-built documents (`00_studio-overview.md` to `06_ship.md`) disagree on
  *intent*, this document wins. Where they describe *what exists in code today*, they are the record; read them for
  type names and file paths.
- **Words.** Section 3 defines every term. Use those words in code, UI copy and tickets. Two words are easy to
  confuse: *blueprint* (the six-stage framework, § 3.1) and *recipe* (a crew's definition, § 9).
- **Status marks.** Each part is marked **AS BUILT** (exists in 2.0.15), **CHANGE** (exists, changes here) or **NEW**
  (does not exist yet).
- **What not to do** is listed in § 4.3. Read it before writing code.

---

## 1. Summary

1. **One Roof designs systems; it does not stand in front of one.** The 2.0.13–2.0.15 studio was built as a console
   that connects to a running runtime (Acme Lab on `localhost:8113`) and reads its endpoints. That is useful, but it is
   a QA and operations posture. The studio's real job is to let a person design a *new* agent system: its contract,
   its crews, its agents, its exams, its training and its package.
2. **The thing you edit is a system project**: a folder of files (contract, recipes, agent definitions, golden sets,
   datasets, package manifest). A running system is a **target** the design is previewed or deployed on.
3. **One Roof ships a reference: Acme 2015.** A small, representative, frozen snapshot of Acme Lab (Lab 5), versioned
   with the app, read-only, with a reference dataset. It is a case study and a teaching system, not the product.
4. **One Roof ships an emulator.** It runs any system project (Acme 2015 by default) on its dataset, through the same
   endpoints a real runtime serves. **Code parts run for real; every model is mocked** from recorded answers, with a
   slot to plug in a real model. Nothing heavy ships.
5. **The emulator is a place, not a black box.** A new rail group under Ship holds **Emulator** and **Learn**. Build
   places use the emulator as their default target.
6. **Every place works the way Evals does**: four levels (the stage's question and one picture; one tab per job; one
   item in full; the stage's capability map with evidence).
7. **Recipes grow to match and exceed Warp's Factory Blueprints** (stages, transitions, human gates, a lead role,
   work in flight), while keeping what makes ours different: transitions decided by code, verdict files, budgets that
   stop a run, a finish line with an exit code, a run record, rollback, and a rehearsal on the emulator first.

---

## 2. How we got here (the thinking, in order)

This section records the reasoning so an agent can understand *why*, not only *what*.

1. **The six stages.** Gaurav's framework, *The Agent System Blueprint* (agentair.ai, 1 Dec 2026), names six stages
   that happened in every one of five labs: Intake, Factory, Agents, Evals, Train, Ship. It defines 85 capabilities
   across six layers and three planes (studio, runtime, training system). The framework, *all six stages together*,
   is the blueprint; no single stage is.
2. **The first studio (2.0.13–2.0.15)** gave each stage a place in One Roof's rail. Each place connected to Acme Lab,
   read its endpoints, and marked its capabilities LIVE, ONE ROOF, UNPROVEN or MISSING with evidence. It worked, but the
   pages were long single lists, unlike Evals, which is organised as a question, a picture and levels you go into.
3. **The first redesign attempt (4 Dec, canvas pages 01–03)** restructured the places like Evals. It kept the
   connected-runtime frame: "Try a request" sent a real request to Acme Lab and showed every step. Gaurav's correction:
   *One Roof is the studio, not a runtime.* Sending real requests to a system is testing, not designing.
4. **The IDE analogy.** An IDE's main object is the source; running, debugging, testing and packaging are tools
   around it. One Roof's source is the system's design. A connected runtime is a run target (an "attach to process"),
   not the home screen.
5. **The emulator question.** To preview a design you need something that behaves like the runtime, with data. Two
   options: re-implement runtime rules inside the studio (fast, but it drifts into a second runtime), or run the
   real logic locally on a dataset the project owns. We chose a third, concrete form (§ 5.4): an emulator inside
   One Roof that serves the runtime's own endpoint contract, runs the exact, cheap code parts for real (held to the
   labs' behaviour by conformance fixtures), and answers every model call from recordings.
6. **Acme is a case study, not the product.** Docket change-to-action and document-to-record are Acme's use cases.
   The studio must design *new* systems. Acme becomes a reference project, like the sample app that ships with an SDK.
7. **Separate the labs from the reference.** The labs on hypothesys.ai (Energy Lab 1 and 2, Document Lab, Acme Lab)
   are live systems in their own repos. The reference is a copy made for One Roof: frozen, small, safe to ship,
   refreshed only on purpose. Name: **Acme 2015** (snapshot taken for One Roof 2.0.15).
8. **No heavy models in the app.** Shipping a 23 MB cross-encoder (and more) is not sustainable. The emulator mocks
   every model from recorded answers and offers a slot to plug in a real one. For the reference dataset, mocks are
   exact, because the inputs are known.
9. **Where it lives.** Not in Build (designing), not in Run (real systems operating), not under Test (Evals is the
   exam). The emulator is a working reference you learn from and design against: it sits with Learn, under a line
   below Ship.
10. **Warp's Factory Blueprints (Dec 2026)** formalise a software factory as stages, semantic transitions and human
    gates. Our recipe is the closest parallel. Decision: the recipe takes everything they have and keeps what makes
    ours safer (§ 9, § 10).

---

## 3. Concepts and vocabulary

### 3.1 The framework

| Term | Meaning |
|---|---|
| **The Agent System Blueprint** (the *system blueprint*) | Gaurav's framework: six stages, 85 capabilities, six layers, three planes. Always the whole framework. Never a single file or workflow. |
| **Stage** | One of six: 1 Intake (the contract), 2 Factory (the crew), 3 Agents (what does the work), 4 Evals (the exam), 5 Train (the improvement), 6 Ship (package and deploy). |
| **Capability** | One of 85 technical parts a stage is built from (§ appendix C). Each has a stage, a layer and where it runs. |
| **Layer** | Interfaces, Logic, Models, Data, Infrastructure, Governance: the rows of the capability map. |
| **Plane** | Where a capability runs: the **studio** (One Roof), the **runtime** (serves live requests), the **training system** (offline compute), the **exam harness**, the **release path**. |
| **The two loops** | *Evals ⇄ Train*: nothing a training round produces is trusted until it passes the exam again. *Ship → Agents*: what the system does at the customer flows back into the record, then into exams and training. |

### 3.2 The studio's objects

| Term | Meaning |
|---|---|
| **System project** (NEW) | A folder holding one agent system's design: contract, recipes, agent definitions, exams, datasets, package manifest (§ 5.2). What the studio edits. |
| **Archetype** (NEW) | A starting shape for a new system. Two from the labs: **Documents** (extract → prove → apply rules → route) and **Rule change** (compare → interpret → decide). |
| **Reference** (NEW) | A read-only system project shipped inside One Roof for learning and as a starting point. Today: **Acme 2015**. |
| **Reference dataset** (NEW) | The data a reference project ships with: register, requests, documents, dockets, golden sets with answer keys, model recordings. Public or synthetic only. |
| **Target** (CHANGE) | Where a design runs: the **emulator** (always available) or a **connected system** (staging, hosted, a customer VM). Replaces "the selected system". |
| **Emulator** (NEW) | One Roof's local stand-in for a runtime. Serves the runtime endpoint contract for any system project. Real code, mocked models. |
| **Mock** (NEW) | A model's answer taken from a recording, never computed. Always labelled `mock` in the UI. |
| **Plug-in slot** (NEW) | A per-role switch that replaces a mock with a real model: a local file, a hosted API key, or a command. |
| **Labs** | The live systems on hypothesys.ai in their own repos: Energy Lab 1, Energy Lab 2, Document Lab, One Roof Lab, Acme Lab (Lab 5). Not shipped with One Roof. |

### 3.3 Work and crews

| Term | Meaning |
|---|---|
| **Recipe** | A crew's definition: stages and roles, who plays each, the pattern, transitions, gates, finish line, budget. (Not called a "blueprint".) |
| **Builder recipe** | A recipe whose crew builds software, including One Roof and system projects (Claude builds, Codex checks). Runs on the objectives engine as sessions in a worktree. |
| **System recipe** | A recipe inside a system project: the crew that serves the customer (matcher → guard → mapper → warrant writer). Runs in the emulator or a runtime. |
| **Role** | A named job in a recipe, played by **code**, a **small trained model**, or a **language model**. |
| **Pattern** | Pipeline; maker → checker; two answers → judge; loop until the check passes; fan-out → merge. |
| **Stage (in a recipe)** | A named step with inputs, outputs and an assigned role or group (§ 9). Distinct from a blueprint stage. |
| **Transition** | A rule that moves work between recipe stages, decided by code (§ 9.3). |
| **Gate** | A pause until a named person answers (§ 9.4). |
| **Lead** | The role that coordinates a run and talks to the person where the work came from (Warp: *foreman*). |
| **Run** | One execution of a recipe on one task. Writes a run record. |
| **Verdict file** | `VERDICT: PASS|FAIL` plus reasons (and `PICK:` for a judge). Anything else is not a verdict. |
| **Handoff** | Four required headings: Did · Files · How to check · Left. |

### 3.4 Evidence and measurement

| Term | Meaning |
|---|---|
| **LIVE / ONE ROOF / UNPROVEN / MISSING** | Capability status on a target. LIVE only from the target's own answers. On the emulator, LIVE reads **LIVE · EMULATOR**. |
| **Work record** | One piece of work by one agent and model on one task (our record) or one step of one case (a system's record). |
| **Rate** | `k of n` with its 95% Wilson interval. Shown as `92% (85–96%, n=152)`. |
| **Golden set** | Exam items with known answers. Synthetic and real are never pooled. |
| **Mode** | How a number was produced: `stub`, `emulator (mock)`, `real`. Shown on every exam run. |

---

## 4. Principles

### 4.1 From the labs (unchanged)

1. Cite or don't claim. 2. The fingerprint is the verifier; the model is not. 3. Deterministic guards can only
escalate. 4. Escalate rather than guess. 5. Controls and floors only tighten. 6. Cheapest thing that does it well;
exact things in code. 7. Escalate per field, not per document. 8. Unmapped is a finding, not a drop. 9. The write is the
point of no return: outbox, idempotency, rollback. 10. Errors are never swallowed. 11. Report intervals, and keep
synthetic and real apart. 12. Every case ends with a person.

### 4.2 For the studio (new)

1. **Design first.** Every place opens on what you are designing. Running and connecting are tools inside it.
2. **The project is files.** A design is a folder of readable files, versioned in git, reviewed like code.
3. **The reference is a reference.** Acme 2015 teaches and seeds; it is never the subject of the UI copy.
4. **Nothing is a black box.** The emulator shows what it computes, what it replays, and why.
5. **Mocks say so.** A mocked answer is labelled everywhere it appears, including exam results (`mode: emulator`).
6. **No silent fabrication.** A mock with no recording returns "no recording" and the step escalates or uses its
   fixed fallback. The emulator never invents a model's answer.
7. **Code decides transitions.** Prose describes a transition; code decides it (§ 9.3).
8. **One primary action per screen.** Blocked actions stay visible, disabled, with every reason listed.
9. **Every number carries its n**, and exam rates carry their interval. Below 5 records: "not enough yet".
10. **Who plays a role is always visible**: code, small model, language model, and whether it is mocked.

### 4.3 What not to do

- Do not ship model weights in the app bundle. Recordings and plug-in slots only.
- Do not re-implement a runtime rule anywhere except the emulator's engine, and only with conformance fixtures.
- Do not let the emulator call the network unless a plug-in slot is switched on by the user.
- Do not put customer data, restricted or confidential, in a reference dataset.
- Do not call a recipe a "blueprint".
- Do not mark anything LIVE from One Roof's own computation.
- Do not push, merge or deploy from the studio. Promotion is permission, not deployment.

---

## 5. Architecture

### 5.1 The planes, with the studio and emulator placed

```
 ┌──────────────────────────────── One Roof (the studio, this Mac) ───────────────────────────────┐
 │  System project (files)  ──edit──  Build places: Intake · Factory · Agents · Evals · Train   │
 │          │                                       Run places: Ship (package, promote)            │
 │          │ load                                                                                 │
 │          ▼                                                                                      │
 │  EMULATOR (in-process)  ── same endpoint contract ──▶  SystemClient  ◀── any target             │
 │   real code roles · recorded model answers · plug-in slots · reference dataset                  │
 └──────────────────────────────────────────────────────────────────────────────────────────────────┘
                                   │ package (Ship)                    ▲ record (Agents)
                                   ▼                                   │
     Runtime targets: hosted staging / production (hypothesys.ai) · customer VM · a lab on this Mac
     Training system: jobs started from Train; results to the model registry
```

The studio never sits in the path of a live request. The emulator is a runtime stand-in that only the studio calls.

### 5.2 The system project (NEW)

A system project is a folder (normally a git repo or a folder within one). Layout:

```
<system>/
  system.yaml                 name, version, customer, archetype(s), data classes, one-line purpose
  intake/
    use_cases.json            runtime shape (as exported by the contract designer today)
    intents.json              runtime shape
    contract.json             the designer's own file (threshold, keywords, examples)
    restrictions.yaml         rules no request can override, each with its intent ids and reason
    controls.defaults.yaml    the floors a customer may tighten, never lower
    input_gate.yaml           which of the 12 checks run, their limits, their order
  recipes/<id>.yaml           system recipes, recipe v2 format (§ 9)
  agents/<id>.yaml            agent definitions: the six parts (§ 8.3)
  models.yaml                 the model catalogue: id, kind, cost tier, serving, data classes allowed
  evals/
    sets/<set>.yaml           golden set definition: source, construction, must_pass bars
    items/<set>.jsonl         items with answer keys
  data/
    register/                 the customer's obligations, owners, projects (or synthetic stand-ins)
    requests/*.json           sample requests per channel
    documents/, dockets/      sample inputs
    recordings/<role>.jsonl   model recordings for the emulator (§ 6.4)
    MANIFEST.yaml             every file: hash, data class, source, licence
  train/
    datasets.yaml             dataset versions (content hashes)
    jobs/                     job definitions
  package/
    manifest.yaml             engines, pinned images, env names, exams that must pass, install
```

Rules:

- **Opening a project** = choosing a folder. The reference ships inside the app bundle and opens read-only.
- **"Copy to a new project"** writes the reference to a folder you choose and opens it read-write.
- **Validation runs as you type** in each place (contract checks, recipe checks, manifest checks). The existing
  checks in `IntakeContract.swift`, `AgentRecipe.swift`, `StudioChecks.swift` become the project's validators.
- **CHANGE:** today "nothing the studio writes goes into the system's repo except a contract export". In the
  project model the repo *is* what you edit. Ship still never deploys.

### 5.3 Targets (CHANGE)

`StudioSystem` and `SystemClient` stay. A target is a `StudioSystem` plus a kind:

| Kind | Address | Notes |
|---|---|---|
| `emulator` | `http://127.0.0.1:<port>` served by One Roof | always present, always first; serves the open project |
| `connected` | any address, optional bearer token | staging, hosted, customer VM, a lab on this Mac |

The header shows **Designing:** the open project (e.g. *Acme 2015 · reference · read-only*) and **Running on:** the
target (*Emulator* or a connected system). Every place reads through `SystemClient` exactly as today, so pages do not
care which target answers. Evidence from the emulator is labelled LIVE · EMULATOR.

### 5.4 The emulator (NEW)

**Decision:** an in-process Swift engine in `OneRoofCore`, served on a loopback port, speaking the runtime endpoint
contract (appendix A). It loads the open system project.

| Part | Runs how | Detail |
|---|---|---|
| Request schema checks | real | `IntakeRequest` (AS BUILT) |
| Input gate (12 checks) | real, lightweight | type, size, integrity, encryption (PDFKit), active content, duplicate (hash), text vs scan, document type (rules), injection and hidden-text patterns, personal-data patterns, page limit. OCR quality: from the recording when the file is a scan. |
| Intent scoring | real | the keyword rule (0.6 / 0.45, noisy-or), already in `IntakeContract.swift` |
| Small intent model (refinement) | mock or plug-in | recordings keyed by request text |
| Restrictions, controls, routing | real | from `restrictions.yaml`, `controls.defaults.yaml`, the live `/control` state |
| Provision cutter and fingerprints | real | section structure and normalised-text hashes |
| Keyword shortlist | real | BM25 over provisions |
| Matcher (cross-encoder) | mock or plug-in | recordings keyed by (old fingerprint, new fingerprint) |
| Guard | real | durations, percents, money, cadence, duty words, negation; escalate only |
| Namer, mapper, router | real | rules; register lookup by old section address; owner by category |
| Citation verifier | real | re-fetch span from the dataset, normalise, compare fingerprint |
| Readers (fast, strong, on-site) | mock or plug-in | recordings keyed by (document hash, page window, field) |
| Interpreter / warrant writer | mock or plug-in | recordings keyed by case; fixed template fallback when no recording |
| Independent judge | mock or plug-in | recordings keyed by case |
| Case store, record, audit | real | in memory, persisted per project under `emulator-state/`; reset clears it |
| Exams | real | runs golden items through the engine, scores with `StudioMetrics`, `mode: emulator` |
| Package, deploys | real | reads `package/manifest.yaml`; deploys list is empty for the emulator |

**Why this shape.** Code parts are cheap, exact and the most instructive; they run for real. Models are what make
shipping heavy and results variable; they replay. Running the actual labs-core (Python) would need a Python stack and
model weights on every Mac.

**Drift control.** Every real code part has **conformance fixtures** exported from labs-core at snapshot time: inputs and
the labs' outputs. `EmulatorConformanceTests` must pass for each fixture. A change in labs-core's rule appears as a
failing fixture at the next refresh, not as silent drift.

**Process model.** One emulator per open project, started lazily by the first studio call, stopped when the project
closes. Loopback only. Port chosen at start and shown in the Emulator place. State is per project and resettable.

**Emulator-only endpoints** (appendix A): reset, seed, recordings listing, plug-in slots, step trace.

### 5.5 Plug-in slots (NEW)

Each model role in a project has a slot, off by default:

| Slot kind | How | Example |
|---|---|---|
| `local-file` | a model file plus a runner One Roof already has (llama-server for GGUF; ONNX/CoreML runners later) | the 23 MB int8 cross-encoder downloaded by the user |
| `hosted` | a provider and a key from the Keychain | Claude Haiku for the warrant writer |
| `command` | any executable that reads one JSON request on stdin and writes one JSON answer on stdout | `python matcher.py` from the lab repo |

When a slot is on, the step's answer is computed, labelled **real**, and (optionally) recorded as a new recording so
the run can be replayed later. Data-class rules apply: a hosted slot is refused for a role that sees restricted data.

### 5.6 The reference pipeline: labs → Acme 2015 (NEW)

```
labs/acme-lab (live)  ──export-reference.py──▶  references/acme-2015/  ──PR, reviewed──▶  One Roof repo
                         picks the teaching cut       system project + dataset
                         records model answers        + recordings + conformance fixtures
                         exports conformance fixtures + REFERENCE.md (what, from where, when)
```

- The export runs in the lab repo, against the lab running in real mode where possible, so recordings are genuine
  model outputs, each stamped with model id, version and date.
- The result is committed to One Roof's repo under `references/acme-2015/` and bundled at build time.
- A refresh is a new version (`acme-2016` with One Roof 2.0.16, if it changes). Old versions are not kept in the
  bundle; the project files carry `reference: acme-2015` so a copied project knows its origin.

### 5.7 Data boundary for references

Only `public` and `synthetic` data in a reference. Every file in `data/MANIFEST.yaml` names its class and source. The
build fails if any file is `confidential`, `restricted` or unclassified.

---

## 6. Acme 2015: the reference system

### 6.1 What it is

**Acme 2015** is a small, representative snapshot of Acme Lab (Lab 5): the fictitious utility Acme Power & Light,
answering to CPUC, FERC, CAISO, NERC and CARB. Taken for One Roof 2.0.15. Read-only. Two use cases end to end, one per
archetype.

### 6.2 The teaching cut

| Part | In Acme 2015 | Left out (stays in the lab) |
|---|---|---|
| Use cases | 4: regulatory dockets (change to action), regulatory questions, documents (contract, SOC 2, invoice), vendor payments (restricted, a person) | none |
| Intents | 9, plus out_of_scope | none |
| Restrictions | never move money · never change payment details · every case ends with a person | none |
| Controls | stop switch, refinement off, route ≥ 0.85, restricted ≥ 0.6, auto_commit false, invoice_usd 25,000, daily $4, per case $0.50, data classes | none |
| Recipes | `docket-change-to-action` (6 roles), `document-to-record` (5 roles), `obligation-lookup` (2 roles) | Energy Lab 2's full Layer Map |
| Docket flow | CPUC General Order 166, 2021 → 2022 (31 → 32 provisions, 81 comparisons, 17 changes that matter, 4 obligations hit, 13 unmapped) | the 6,269-instrument corpus |
| Document flow | Willowmere SOC 2 Type II report, invoice INV-2025-0042, one vendor contract | the 288 + 70 document runs |
| Register | the obligations, owners and projects these two flows touch, plus the 7 reviewer roles | the full register |
| Requests | about 12: each channel, the two-intent "bank details" message, an out-of-scope one ("weather in Fresno"), a restricted one ("pay this today") | live traffic |
| Golden sets | small, versioned: intents (~40 items incl. multi, restricted, ambiguous, out of scope), docket pairs (~12, with held-out operators marked), documents (~12, including 2–3 adversarial: encrypted, injected, duplicate) | the 33,307 training pairs |
| Recordings | every model answer needed to run the above end to end | — |
| Size budget | under 10 MB in total | — |

Exact item counts are set at export (`REFERENCE.md` records them). The bars in `package/manifest.yaml` mirror Acme
Lab's (`docket_f1 ≥ 0.85`, `key_field_hallucination ≤ 0.01` with upper bound, `intent_out_of_scope_recall ≥ 0.99`),
and exam screens always state that small reference sets give wide intervals.

### 6.3 What it teaches (and Learn's hooks)

Each is a Learn lesson that opens the Emulator at the right place:

1. One request, five steps: the bank-details message splits into a routed part and a person.
2. The input gate holds an injected invoice (4-point white text).
3. Code proves, the model phrases: a SOC 2 field with its citation rung.
4. The guard overrules the model: "45 days → 75 days" recorded as *equivalent 0.97*, escalated by the guard.
5. Unmapped is a finding: 13 GO 166 changes touch nothing on the register.
6. An exam with an interval: why a 12-item set cannot prove a 1% rate.
7. Promotion blocked: a bar with no data fails.

### 6.4 Recordings format

`data/recordings/<role>.jsonl`, one line per answer:

```json
{"role":"matcher","key":"sha256:<input fingerprint>","input_ref":"dockets/go166#3.2.1↔3.2.1",
 "output":{"label":"material","score":0.91},
 "recorded_from":{"lab":"energy-lab-2","model":"ed-minilm-l6-3way","version":"int8-23MB","date":"2026-12-04"}}
```

Keys are content hashes of the normalised input, so a recording matches the same input whatever its file name. A miss
returns `{"recording":"none"}`; the engine then applies the role's `on_missing` rule (fallback template, escalate to a
person, or fail the step), declared in the agent definition.

---

## 7. The rail and the frame

### 7.1 The rail (CHANGE)

```
WORK    Home · Inbox · Sessions · Projects
BUILD   Intake · Factory · Agents · Evals · Train
RUN     Loops · Trace · Resources · Ship
─────── (a line)
LEARN   Emulator · Learn
        Settings (foot)
```

Read top to bottom, the rail is still the life of an agent system; the line marks where learning and rehearsal begin.

### 7.2 The frame every place uses

- **Rail** (above).
- **Header** (CHANGE): place title and **+ New**; then one row with the place's tabs on the left and, on the right,
  **Designing:** the project and **Running on:** the target, with Refresh (hover: median and slowest time per
  endpoint). It replaces the repeated "What is here", "Today, use", tickets and system bar blocks.
- **Content:** stage eyebrow ("Stage 1 of 6 · Build · the contract"), place name with a count line, up to three
  actions (one primary), then the stage's question as the headline.
- **Status bar** (AS BUILT): seats and limits, roofd, the Mac, Inbox, Tonight.

### 7.3 Four levels in every place

| Level | What | Model |
|---|---|---|
| 1 · Overview | the stage's question; one picture of the stage for this project; three questions, each with today's answer and Open › | Evals today |
| 2 · Sections | one tab per job in the place | header tabs |
| 3 · Items | one case, run, record, model, draft: every step, its evidence, the action that moves it on | breadcrumb back |
| 4 · Capabilities | the stage's capabilities by layer; click one for what it is, where it runs, the evidence on this target | shared `CapMap` |

---

## 8. The places

Each place: the question, what you design there (files), what you preview (on the emulator), what you read from a
connected target, the tabs, and what changes from the as-built screens and the 4 Dec canvas.

### 8.1 Intake: the contract

**Question:** *What is this system for, what is this request asking, and is it allowed?*

**You design:** `intake/` (use cases, intents with keywords and examples, restrictions, control floors, input gate).

**Picture (Overview):** one request, five steps: arrive → safe to read → intent → allowed → decision. Each step shows
who plays it (code / small model) and the project's settings for it. On the emulator, each step also shows how the
project's sample requests fall (for Acme 2015: 5 routed, 2 to a person, 2 refused).

**Three questions:** Is the menu right? · Would every example be recognised? · Does the gate hold on our samples?

**Tabs:**

| Tab | Level | What |
|---|---|---|
| Overview | 1 | the picture and three questions |
| The contract | 2 | the menu (use cases and their intents), restrictions, control floors, input gate settings. Editable. |
| Examples | 2 | every example of every intent scored with the runtime rule: recognised / best guess / missed; fix in place |
| Preview | 3 | pick a sample request (or type one) → run it on the emulator → the five steps with evidence. A debugging tool, not the hero. |
| Capabilities | 4 | 15 |

**Changes:** "Try a request" becomes **Preview** and runs on the emulator by default. The contract designer is no
longer a separate tool; it is the place. Audit moves to the Emulator place and to connected targets.

### 8.2 Factory: the crews

**Question:** *Which crew does each job, and how?*

**You design:** `recipes/` in the project (system crews) and builder recipes in One Roof's recipe library.

**Picture:** two halves, always labelled: **The system's crews** (this project's recipes, each role coloured code /
small model / language model, with *mock* marks on the emulator) and **Our builder crews** (recipes that build software,
including this project). Plus a **work-in-flight board**: runs by stage, waiting at gates, stuck.

**Three questions:** Which recipe fits this kind of job? · What is waiting at a gate? · Does each crew pay for strength
only where needed?

**Tabs:** Overview · Recipes (the editor, § 9) · Runs (work in flight and history) · Cases (the system's cases on the
target, with the review queue) · Capabilities (15).
2.2.0 adds **Agent run** (LAB-2968/2973): the system run through the DAG runner on the emulator, with its timeline,
escalations (L1/L2/L3), adjudicator decisions, context packs, staging and insights
(`docs/architecture/agent-design/01_agent-design.md`).

**Changes:** recipes gain stages, transitions, gates and a lead (§ 9). The overview adds the work-in-flight board.
The review queue stays, under Cases, and works on the emulator too.

### 8.3 Agents: what does the work

**Question:** *What does the work, and how well did it do?*

**You design:** `agents/` (each agent's six parts) and `models.yaml` (the catalogue).

**The six parts** of an agent definition:

```yaml
id: warrant-writer
model: claude-haiku-4-5          # from models.yaml
serving: gateway                 # hosted | gateway | inference-server | onnx-cpu | in-process
harness: labs-core-reasoner
tools_context: [frames, evidence, citations]
instructions: prompts/warrant.md # versioned; a change is a new agent version
permissions: {writes: [case], reads: [case, register], data_classes: [public]}
emulator: {mock: recordings/warrant-writer.jsonl, on_missing: fallback-template}
```

**Picture:** the record: kind of task × agent and model, each cell with its n. Two records, labelled: **the
system's record** (from the target: per step, `decided_by`) and **our builders' record** (Claude Code, Codex, Kimi
transcripts, AS BUILT).

**Three questions:** Who should play this role? · How much of a person did it need? · What did it cost?

**Tabs:** Overview · Architecture (2.2.0, LAB-2966/2973: orchestrator, planner, workers, adjudicators and gates, each
role's contract, the live DAG) · Agents (definitions, the six parts) · Work records · Models (catalogue: closed,
open-weight, classic, code and rules; data classes; plug-in slots) · Capabilities (14).

**Changes:** separates builder and system agents everywhere. Shows mock / real per role.

### 8.4 Evals: the exam (AS BUILT design kept)

Evals keeps its current design; it is the pattern for the others. Additions:

- System exams run on the **target**; on the emulator they are labelled `mode: emulator (mock)` and are never
  mixed with real-mode results.
- Golden sets are project files (`evals/`), editable here; Intake's examples flow into the intake set.

### 8.5 Train: the improvement

**Question:** *How does the weak part get better?*

**You design:** `train/` (datasets, jobs) and the model registry entries for this project.

**Picture:** the improvement loop (the record finds the weak spot → train one round → the exam decides → ship, then
watch) with the project's model history; for Acme 2015, the matcher's rounds (fingerprints F1 0.47 and 100% false
alarms → fine-tuned 0.857 and 2.7% → plus guard 0.885; real regulations 0.71 alone).

**Three questions:** What should we label next? · Did the last round help by more than the noise? · Where may this
data go?

**Tabs:** Overview · New job (templates, cheapest first; data boundary) · Compare · Registry and label next ·
Capabilities (14).

**Emulator link:** a registered model can be plugged into the emulator slot for its role, so the next exam runs it
(`mode: real` for that role).

### 8.6 Ship: package and deploy

**Question:** *How does the proven version reach the customer?*

**You design:** `package/manifest.yaml`.

**Picture:** package → exam gate → staging → production or customer VM, and the way back (the previous bundle).

**Three questions:** May this version move? · Is the package clean? · How far is the way back?

**Tabs:** Overview · Package (checks) · Promote (every reason when blocked) · Deploys and rollback · Capabilities (14).

**Emulator link:** the emulator can install the project's own package (smoke test on the emulator) before any real
target.

### 8.7 Emulator: the place (NEW)

**Question:** *How does a whole agent system work, piece by piece?*

**Tabs:**

| Tab | Level | What |
|---|---|---|
| Overview | 1 | what is loaded (Acme 2015 or the open project), running or stopped, port, mode per role (real code / mock / plug-in); Start, Reset; three questions: What happens to a request? · What is real and what is mocked? · What would change with a real model? |
| The system | 2 | the loaded project in full, read-only for a reference: contract, recipes, agents, exams, manifest; **Copy to a new project** |
| The dataset | 2 | register, requests, documents, dockets, golden sets and keys, recordings; each file with class and source |
| Endpoints and mocks | 2 | every endpoint served; per role: computed or recorded; recording coverage; plug-in slots |
| Run a case | 3 | pick a request, run it, step through: input, output, `decided_by`, real / mock, time; jump to the place that designs that step |
| Capabilities | 4 | which of the 85 the loaded project exercises on the emulator |

**Rules:** the place shows the open project; with none open it shows Acme 2015. Every screen carries the
**Reference · Acme 2015** or project label and the mock legend.

### 8.8 Learn (CHANGE)

Learn moves under the line with the Emulator. Lessons can carry an **Open in Emulator** link that loads a case at a step
(§ 6.3). Learn content stays content; the Emulator is where it runs.

### 8.9 New system (NEW, proposed)

The front door to designing a system: **+ New › System**. A short guided questionnaire drafts the first project:

1. Who is the customer, and who regulates them?
2. What arrives (documents, rule changes, questions), and through which channels?
3. Which archetype(s): Documents, Rule change, both, or blank?
4. What must the system never do? (seeds restrictions)
5. Which data classes, and where may each go? (seeds the data boundary and the model catalogue)
6. Who reviews what? (seeds owners and review queues)

Answers produce `system.yaml`, a draft contract, archetype recipes, empty golden sets and a manifest. A builder crew
(Claude drafts, Codex checks) can fill the drafts; the person reviews them as a diff. The new project opens on the
emulator with synthetic stand-ins until real samples are added.

---

## 9. Recipes v2: all of Warp's, and more

### 9.1 What a recipe defines

A recipe defines a crew for a kind of job: **stages** (with inputs, outputs and who plays each), **groups**, a
**lead**, **transitions**, **gates**, the **pattern** (a preset of stages and transitions), the **finish line**, the
**budget**, where work **comes from**, and how a run is **recorded**. One format for builder and system recipes; the
runner differs (objectives engine and worktrees for builders; the emulator or a runtime for system crews).

### 9.2 Format

```yaml
recipe: build-and-check
version: 3                       # a run keeps the version it started with
kind: builder                    # builder | system
pattern: maker-checker           # preset; stages and transitions below may extend it
lead: lead                       # the coordinating role (Warp: foreman)
sources: [linear, typed-ask]     # where work comes from; later: slack, inbox, automation
roles:
  lead:    {by: model, agent: claude-code, model: claude-sonnet}
  maker:   {by: model, agent: claude-code, model: claude-opus, writes: [worktree]}
  checker: {by: model, agent: codex, writes: ["<run>/checker.verdict"], independent_of: maker}
stages:
  - id: triage
    role: lead
    inputs: [ticket.title, ticket.description]
    outputs: [scope, done_when]
    procedure: procedures/triage.md
  - id: build
    role: maker
    inputs: [scope, done_when, last_verdict.reasons]
    outputs: [handoff]
  - id: check
    role: checker
    inputs: [handoff, done_when]
    outputs: [verdict]
transitions:
  - from: triage
    to: build
    when: {output: done_when, present: true}
    says: "The ticket says what done means."
  - from: triage
    to: spec_gate
    when: {output: scope, equals: large}
    says: "Large work needs an approved spec first."
  - from: check
    to: build
    when: {verdict: FAIL, rounds_left: true}
    says: "Send back with the checker's reasons."
  - from: check
    to: finish
    when: {verdict: PASS}
gates:
  - id: spec_gate
    asks: owner
    shows: [scope, plan]
    answers: [approve, change, cancel]
    on_change: triage
    on_cancel: end
    timeout: {after: 24h, then: remind}
finish_line:
  check: "make check"
  timeout: 15m
  result: qa                      # qa | pr | report
budget: {minutes: 90, dollars: 15, rounds: 3, parallel: 1}
record: {to: agents, handoff: required}
rehearse: emulator                # system recipes: run on the emulator before real work
```

### 9.3 Transitions are decided by code

A transition's `when` is a condition on declared outputs, verdicts, budgets or gate answers, evaluated by One Roof.
`says` is the prose shown to people and to agents. Warp's transitions are prose conditions read by an agent; ours are
not, because in regulated work a rule that can be talked past is not a rule (principle 4.1.6). An agent may *propose*
an output value (e.g. `scope: large`); code decides what that value means for the path.

### 9.4 Gates

A gate pauses the run until a named person or role answers. It declares who answers, what they see, the allowed
answers, where each answer goes, and what happens on timeout. Gates appear on the run page, in One Roof's Inbox
("Waiting on you"), and in the tool the work came from (a Linear comment today). Built-in gates: **plan approval**
(AS BUILT, every run) and **merge** (always the team's, never One Roof's).

### 9.5 Work in flight

The Factory overview shows a board: one column per stage of the recipes in use, cards for runs, gate columns
highlighted, with counts and age. Measured per recipe and per stage: time in stage, time waiting at gates, rework rate
(send-backs per run), pass rate, dollars per pass, budget stops. Bottlenecks are the stages where time or rework is
highest, shown with n.

### 9.6 Comparison with Warp's Factory Blueprints

| Warp Factory Blueprints (Dec 2026) | One Roof recipe v2 |
|---|---|
| Stages, each with a worker (agent, model, harness, tools, environment) | Stages with roles; a role is an agent definition (six parts) or code or a small model |
| Groups of stages coordinated by one worker | `groups` (same) |
| Foreman drives the workflow, reports where work started | `lead` role; reports in Linear today, Inbox always |
| Inputs and outputs per stage; outputs feed transitions | same, declared and type-checked |
| Procedures | `procedure` file per stage |
| Transitions: prose conditions, chosen by an agent | **conditions decided by code**, prose in `says` |
| Revisions and skipping | send-back and skip transitions (same) |
| Gates pause for a person; spec approval, questions, merge | same, plus timeouts and declared outcomes; plan approval on every run |
| Live view of work at each stage, where it piles up | work-in-flight board with time-in-stage and rework, with n |
| Scorers, benchmarks, self-improvement PRs | Evals (exams, intervals), Agents (record), Train; failures become golden items and labels |
| Definitions as code, reviewed in PRs; work keeps its starting version | same |
| Shared templates across an organisation | built-in recipes, "New from this", recipe export/import |
| — | **verdict files**: a checker that writes none fails the run |
| — | **budgets that stop** a run (minutes, dollars, rounds, parallel) |
| — | **finish line** with an exit code |
| — | **rollback** (discard worktree and branch; outbox and rollback for system writes) |
| — | **who plays a role**: code, small model or language model, with cost tiers |
| — | **rehearsal on the emulator** before real work |
| — | the same format designs the **system's own crews**, not only software delivery |

Sources: Warp blog, "Factory Blueprints: a new format for defining software factories as code"; Warp docs, "How
factories work"; GitLab handbook, "Software Factory Configuration" (fixed stages with checkpoints).

---

## 10. Positioning

The software-factory category (Warp, GitLab, Factory.ai and others) automates **delivering software**: issue to merged
pull request. One Roof's builder recipes compete there, and recipe v2 closes the gap.

One Roof's distinct ground is **designing the agent systems a customer runs**: an intake contract with restrictions in
code, crews where most roles are code and small models, a performance record with reviewer verdicts as labels, exams
with intervals and synthetic kept apart from real, training inside the data boundary, and a package that installs on
the customer's machine. The emulator and the Acme 2015 reference make that teachable and rehearsable on a laptop.

---

## 11. Decisions

| # | Decision | Why | Rejected |
|---|---|---|---|
| D1 | The studio designs systems; runtimes are targets | the studio must prove and package designs, not stand in front of one system | studio as a console for one runtime |
| D2 | A system project is a folder of files in git | reviewable, versioned, readable by agents | a database inside One Roof |
| D3 | Ship a reference, **Acme 2015**, read-only, versioned with the app | every place has something real to show; learning; a starting point | depending on the live labs |
| D4 | The reference is a teaching cut, under 10 MB, public or synthetic data only | sustainable to ship; safe | all of Acme |
| D5 | The emulator is in-process Swift serving the runtime's endpoint contract | no Python or weights on every Mac; pages unchanged via `SystemClient` | bundling labs-core; Docker |
| D6 | Code parts run for real; every model is mocked from recordings | exact parts teach; models are heavy and variable | simulating models; shipping models |
| D7 | Conformance fixtures hold emulator code to labs-core | drift shows up as a failing test | trusting a port |
| D8 | Plug-in slots: local file, hosted key, command | a real model when wanted, nothing by default | one fixed model runtime |
| D9 | A mock with no recording never fabricates | principle "errors are never swallowed" | generic placeholder answers |
| D10 | Emulator and Learn sit under a line below Ship | it is a reference to learn and rehearse on, not Build, Run or Test | under Build; under Evals |
| D11 | Every place follows Evals' four levels | the one place that already works | long single pages |
| D12 | Builder and system crews and records are always separated in the UI | they are different products | one mixed list |
| D13 | Recipes take every Warp Blueprint feature; transitions decided by code | parity plus safety | prose transitions |
| D14 | "Blueprint" means only the six-stage framework | avoid confusion with Warp's term | renaming recipes to blueprints |
| D15 | Evidence on the emulator reads LIVE · EMULATOR; exam mode `emulator (mock)` | numbers never mistaken for real | treating emulator as LIVE |
| D16 | Evals keeps its current design | it is the pattern | — |
| D17 | Visual standard: One Roof's current look (SF, blue primary, rounded cards, LIVE/ONE ROOF/UNPROVEN/MISSING tags) | continuity with the app | the Agent Air marketing system |
| D18 | Exam results in emulator mode rehearse the promotion gate but never open it; only real-mode results count | mocked models cannot prove a release | letting emulator passes promote |
| D19 | The Header carries **Designing** (the project) and **Running on** (the target) on every place | the project/target split must be visible everywhere | a per-place system bar |
| D20 | Factory shows builder crews and system crews side by side, never mixed; Agents splits "our builders' record" from "the system's record" | they are different products with different evidence | one list |

---

## 12. Open questions

1. **Label.** "Acme 2015" was read as "taken for One Roof 2.0.15". Confirm the label, or use "Acme 2.0.15".
2. **Project home.** Do system projects live in their own repos, or under one `systems/` folder in the labs repo?
3. **WORK › Projects vs system projects.** Keep "Projects" for work items and put system projects behind the header's
   **Designing** picker, or merge them?
4. **Connected targets in Build.** Should Build places show a connected target at all, or only the emulator, leaving
   connected systems to Run (Ship, Trace)?
5. **Recording on plug-in.** When a real model is plugged in, should its answers be saved as recordings automatically?
6. **New system questionnaire** (§ 8.9): build now, or after the emulator?
7. **Second reference.** Add a non-utility reference (a bank's covenant desk or a vendor security desk) to test that
   the studio is general?

---

## 13. Build plan

Each phase has a proof. Phases are ordered so that each one is useful alone.

| Phase | What ships | Proof it is done |
|---|---|---|
| **E0 · The reference** | `references/acme-2015/` in the One Roof repo: system project files, dataset, recordings, conformance fixtures, `REFERENCE.md`; `export-reference.py` in the lab repo | the folder validates; size under 10 MB; MANIFEST has only public/synthetic |
| **E1 · The engine** | `OneRoofCore/Emulator/`: loader, real code parts, recordings, case store, record, audit, exams; loopback server; emulator-only endpoints | `EmulatorConformanceTests` pass; every Acme 2015 request runs end to end; `SystemSnapshot.take` against the emulator answers every endpoint |
| **E2 · The place** | rail line, Emulator and Learn under it; the Emulator place's six tabs | screenshots light and dark; a case steps through with real / mock marked |
| **E3 · Targets** | header with Designing / Running on; emulator as default target in Build places; LIVE · EMULATOR | each Build place renders on the emulator with no runtime running |
| **E4 · Projects** | open a folder; Copy reference to a new project; validators per place | Acme 2015 copied, edited, and the change shows on the emulator |
| **E5 · Recipes v2** | format, validator, runner support for stages, transitions, gates, lead; work-in-flight board | a builder recipe with a spec gate runs end to end; a system recipe rehearses on the emulator |
| **E6 · Place redesigns** | Intake, Factory, Agents, Train, Ship in the four levels (§ 8) | every place opens on its question; capability maps by layer |
| **E7 · Plug-in slots** | local file, hosted, command; data-class checks | the cross-encoder via `command` produces `mode: real` answers |
| **E8 · New system** | the questionnaire and archetype drafts | a new project from the Documents archetype runs a sample request on the emulator |

Tests to add: `EmulatorConformanceTests`, `EmulatorEndpointTests`, `ReferenceManifestTests`, `RecipeV2Tests`,
`TargetTests`, plus the release gate's open/fling/reopen for the Emulator place.

---

## 14. The design canvas

<https://claude.ai/artifact/Ss6B4bXXWtd7beC7URum33>

All screens are clickable in Play: rail, header tabs, breadcrumbs, Open › buttons and cards link between artboards.
Values marked **Example data** are illustrative; everything else comes from the as-built documents, the Acme Lab
screenshots of 3 Dec, or the blueprint post.

| Page | Screens (4 Dec, final) | Notes |
|---|---|---|
| 00 · The studio | the overview: the idea, the four levels, every place with its question, picture and tabs, the frame, the rules, the two loops | start here |
| 01 · Intake | Overview · The contract · Examples · Preview · Capabilities | design frame (§ 8.1); Acme 2015 opens read-only with Copy to a new project |
| 02 · Factory | Overview (builder and system crews, work in flight) · Recipe (v2 editor: stages, transitions, gates) · Run · Case · Capabilities | § 8.2, § 9 |
| 03 · Agents | Overview (our builders' record) · Agent (six parts, profile, ask) · Work record · Models (catalogue, system agents, mock/plug-in) · Capabilities | § 8.3 |
| 05 · Train | Overview (the loop, the matcher round by round) · New job (templates, data boundary) · Compare · Registry and label next · Capabilities | § 8.5 |
| 06 · Ship | Overview (the path, the way back) · Package · Promote · Deploys and rollback · Capabilities | § 8.6 |
| 07 · Emulator | Overview (what runs: real code, mock, plug-in) · The system · The dataset · Endpoints and mocks · Run a case · Capabilities (all 85) | § 8.7 |
| Shared components | Rail (with the line and LEARN group) · Header (tabs, Designing, Running on) · StatusBar · CapMap (per stage, selectable) | reused by every screen |

---

## Appendix A · Endpoint contract (runtime and emulator)

| Call | Purpose |
|---|---|
| `GET /health` | answers if up; version |
| `POST /intake` | a request (channel, sender, text, attachments as `content_b64`) → intents with scores, decision, reason, restrictions hit, controls applied, `input_safety.checks`, file hashes, document reader verdict, case id |
| `GET /intake/use-cases`, `GET /intake/intents` | the menu and the intent catalogue |
| `GET /control`, `PUT /control` | the customer's controls; a PUT carries only the changed key |
| `GET /audit?limit=` | newest entries |
| `GET /cases?limit=`, `GET /cases/{id}` | case summaries; one case with steps, citations, review, warrant |
| `POST /cases/{id}/run` | run the routed recipe |
| `POST /cases/{id}/decision` | approve, correct, reject or escalate, with reviewer |
| `GET /factory/recipes` | the system's recipes as it runs them |
| `GET /record`, `GET /record/work?limit=` | the record by kind and role; work records |
| `GET /evals`, `POST /evals/{set}`, `GET /evals/runs/{id}` | sets with bars and last run; run a sample; one run's items |
| `GET /package`, `GET /package/bundle`, `GET /deploys` | manifest, bundle bytes, where it runs |
| **Emulator only** | |
| `POST /emulator/reset` | clear state; reload the project |
| `GET /emulator/status` | project, version, port, per-role mode |
| `GET /emulator/recordings` | per role: count, coverage of the dataset's inputs |
| `PUT /emulator/slots/{role}` | switch a role to mock, local-file, hosted or command |
| `GET /emulator/trace/{case}` | every step: input, output, `decided_by`, real or mock, time |

## Appendix B · Files and types (where they go)

| Path | Role |
|---|---|
| `references/acme-2015/` | the reference project and dataset (bundled) |
| `OneRoofCore/Emulator/EmulatorEngine.swift` | loads a project; runs requests and cases |
| `OneRoofCore/Emulator/EmulatorServer.swift` | loopback HTTP, endpoint contract |
| `OneRoofCore/Emulator/Roles/*.swift` | input gate, scoring, guard, cutter, verifier, mapper, router |
| `OneRoofCore/Emulator/Recordings.swift` | recording lookup by content hash; `on_missing` |
| `OneRoofCore/Emulator/Slots.swift` | plug-in slots |
| `OneRoofCore/SystemProject.swift` | project model, loader, validators |
| `OneRoofCore/RecipeV2.swift` | recipe v2 format and validator (extends `AgentRecipe.swift`) |
| `OneRoof/UI/V2/V2Emulator.swift` | the Emulator place |
| `OneRoofCore/Studio.swift` | `StudioSystem` gains `kind: emulator | connected` |

## Appendix C · The 85 capabilities by stage (status on Acme Lab, 3 Dec)

| Stage | Capabilities | Live · One Roof · Unproven · Missing |
|---|---|---|
| 1 Intake | REST API; Upload · mailbox · webhook; Intent classifier; Use-case registry; Routing; Small intent model; OCR and layout; PII detector; Request schemas; Audit log; Tenancy and auth; File store; Input safety gate; Restrictions as code; Customer controls | 14 · 1 · 0 · 0 |
| 2 Factory | Recipe definitions; Review queues; Connectors; Orchestration engine; Pattern library; Validators and guards; Citation verifier; Models per role; Retrieval; Case store; Outbox and idempotency; Workers and queues; Circuit breakers; Budgets per run; Rollback | 8 · 4 · 1 · 2 |
| 3 Agents | Agent definitions; Model catalogue; Harnesses; Tools and context; Routing by evidence; Closed models; Open-weight models; Classic models; Work records; Reviewer verdicts; Model gateway; Inference serving; Identity and permissions; Cost and limits | 7 · 7 · 0 · 0 |
| 4 Evals | Exam runner; Results with intervals; Metrics library; Model as judge; Regression gates; Public benchmarks; Golden sets; Built by construction; Adversarial items; Shadow and A/B; Drift monitoring; Synthetic ≠ real; Calibration | 6 · 6 · 0 · 1 |
| 5 Train | Training jobs; Experiment comparison; Active learning; Hard negatives and held-out types; Classic ML; Pre-training and fine-tuning; Preference and RL; Distil and quantise; Record export; Dataset versions; GPU and CPU compute; Model registry; Compute budgets; Data boundary | 0 · 14 · 0 · 0 |
| 6 Ship | Package manifest; Install script; Control-plane console; Promotion rules; Canary and shadow; Migrations; Pinned models; Configuration and secrets; Images and charts; Hosted on hypothesys.ai; On the customer's premises; Signing and SBOM; One-step rollback; Compliance and agreements | 7 · 3 · 0 · 4 |

Missing items are engine work in LAB-ACME: drift monitoring (LAB-2470), outbox and idempotency and canary/shadow and
signing/SBOM (LAB-2472), compliance (LAB-2475), circuit breakers (LAB-2488), migrations (LAB-2489). On the emulator,
a capability the engine implements reads LIVE · EMULATOR; one it does not stays MISSING with the same ticket.
