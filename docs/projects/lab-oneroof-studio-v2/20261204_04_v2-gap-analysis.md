# One Roof studio V2 "building with blocks": gap analysis

**Date:** 2026-12-04 · **Project:** LAB-ONEROOF-STUDIO · **Read-only research**, nothing in any repo changed.

**Sources read:** `design/handoffs/20261204_redesign_v2/design-reference-v2.md` (all 724 lines), V1 `docs/design-reference.md`
(all 854 lines), the README, all 18 V2 screen images (each place viewed in full, plus the contact sheet), the V1
contact sheet, the blueprint's capability tables (`_common/blogs/20261203_exams-records-and-crews/index.md`, 85
capabilities in 6 stages + 11 cross-cutting), the build plan (`docs/strategy/20261203_01_one-roof-studio-build-plan.md`),
and the 2.0.16 code: `app/Sources/OneRoofCore/{RecipeV2,SystemProject,SystemProjectChecks,StudioChecks,NewSystem}.swift`,
`OneRoofCore/Emulator/*`, `OneRoof/UI/V2/{V2RecipeEditor,V2StudioPlaces,V2StudioFrame,V2Emulator,V2NewSystem}.swift`,
and `references/acme-2015/`.

---

## 0. The five findings that matter most

1. **The file format cannot yet hold what the canvas draws.** V2 § 13 says "the canvas reads and writes the same YAML
   as V1". In 2.0.16 it can't, for four reasons:
   - **The files are JSON.** Every `*.yaml` in `references/acme-2015/` holds JSON. `RecipesV2.save` writes pretty JSON
     with sorted keys. `ProjectYAML` is a read-only YAML subset that throws comments away. V2's rule "comments preserved
     where the block still exists" (§ 13.3 rule 2) can't be met.
   - **Ports have no types.** A stage's `inputs`/`outputs` are free strings (`docket.old`, `provisions`). Nothing says
     a port is of type `pairs`, `changes`, `citations` and so on. Decision D25 ("wrong wiring is impossible") needs a
     port-type registry that doesn't exist.
   - **Outputs don't declare their values.** No stage declares an enum such as the guard's `kind ∈ {material, inserted,
     …}`. The condition picker (§ 6.2) and check C9 ("every declared value has a path") have nothing to read.
   - **The condition language is too small.** `TransitionCondition` has only `output / equals / present / verdict /
     roundsLeft`. § 15 needs `in`, `not`, `compare`, `budgetLeft`, `gateAnswer`, `all` and `any`. Acme 2015's system
     recipes don't use conditions at all: every transition is `when: {step: done}`.
2. **The emulator doesn't run the graph.** `CaseRun` runs a system recipe's roles "in stage order". It picks each part
   by a hard-coded `kind` switch (16 kinds); any other kind returns *"no emulator part plays X yet: skipped"*. So
   Rehearse can't light a conditional or send-back path, and a block a designer invents can't run at all.
   `TransitionEngine`, which does follow transitions, is wired only to builder runs. **Rehearse (F4) depends on a graph
   executor that V2's plan doesn't list.**
3. **More than half the blueprint has no full visual configuration.** Of the 85 capabilities, V2 configures **37 fully**
   on a canvas and **27 partly** (shown, but the key settings are still in a form or in YAML), and **21 not at all**
   (table in § 1). The holes cluster in four places:
   - **Infrastructure and governance:** tenancy, gateway, circuit breakers, workers, secrets, signing, migrations,
     canary, compliance.
   - **The people model:** team, roles, review-queue design.
   - **Environments and promotion policy.**
   - **Drift and shadow.**
4. **There is no team, no secrets and no environments model.** Checks C8 ("every gate names a person or role") and
   § 15 `CheckContext.team` assume a team registry. Today a gate's `asks` is free text ("the owning reviewer"), and
   reviewers live only in `data/register/reviewers.json`. Secrets exist only as env *names* in `package/manifest.yaml`.
   Targets are `StudioSystem` rows with no per-environment configuration.
5. **There is no undo, no `@Observable` and no drag-and-drop machinery to reuse.** The app has no `UndoManager` use
   anywhere and uses `ObservableObject`. Drag uses legacy `onDrag`/`NSItemProvider`; there's no `Transferable`. It
   compiles in Swift 5 language mode on macOS 14. It does have pieces worth keeping: `RiverCanvas` (one `Canvas` for
   many marks), `FlowRow` (a `Layout`), `BoardView` (lanes with drop), `StageChain`, `RoleChip`/`RoleLegend`, `CapMap`
   and the validators (`RecipeV2.problems`, `SystemProjectChecks.check*`, `PackageChecks`, `PromotionGate`).

---

## 1. Coverage matrix: 85 capabilities → V2 workbench → 2.0.16 code

**V2 visual** (what the canvas lets you configure):

| Mark | Meaning |
|---|---|
| **Yes** | a block, slot, frame, wire or dial in a V2 screen configures it |
| **Part** | shown on the canvas, but the key settings are not drag-and-drop or are missing |
| **None** | no V2 screen configures it |

**2.0.16 code:**

| Mark | Meaning |
|---|---|
| **E** | the emulator implements it (LIVE · EMULATOR) |
| **S** | the studio edits or shows it from project files |
| **P** | probed on a connected target only |
| **M** | missing (ticket given) |

Status comes from build plan § 5 plus a read of the code.

⚑ = no visual configuration (flagged). ◐ = partial.

### Stage 1 · Intake (15)

| # | Capability | V2 workbench / block | V2 visual | 2.0.16 code |
|---|---|---|---|---|
| 1 | REST API | Contract board: the `request` data block (label only) | Part ◐ | E (POST /intake) |
| 2 | Upload · mailbox · webhook | `request` block's sub-label "email · upload" | Part ◐: no channel blocks or settings | S (channels list in New system), P |
| 3 | Intent classifier | Contract board: recogniser block, intent cards, confidence dial | Yes | E, S (IntakeContract scoring, Examples) |
| 4 | Use-case registry | Contract board lanes | Yes | S, E |
| 5 | Routing | intent → recipe / person / refuse wires | Yes | E |
| 6 | Small intent model | recogniser block shows "Haiku 4.5 · mock"; no refinement slot or threshold | Part ◐ | E (mock / plug-in) |
| 7 | OCR and layout | none (only `text_vs_scan` in the gate strip) | **None ⚑** | E (quality from recording) |
| 8 | PII detector | Input gate strip: "personal data" check | Yes | E (patterns) |
| 9 | Request schemas | none | **None ⚑** | S (`IntakeRequest`) |
| 10 | Audit log | none (Check only) | **None ⚑** (retention and fields not configurable) | E |
| 11 | Tenancy and auth | none | **None ⚑** | P |
| 12 | File store | none | **None ⚑** | E (hash dedupe) |
| 13 | Input safety gate | Input gate strip, custom check | Yes | E (12 checks) |
| 14 | Restrictions as code | restriction lock card, "always" wire, C3 | Yes | E, S |
| 15 | Customer controls | Intake palette "Controls" (approval limit, budget, data class) | Part ◐: kill switch, allowed models, per-use-case toggles and floors-only-tighten not drawn | S (`controls.defaults.yaml`, ControlsCard) |

### Stage 2 · Factory (15)

| # | Capability | V2 workbench / block | V2 visual | 2.0.16 code |
|---|---|---|---|---|
| 16 | Recipe definitions | Factory Designer, Library, Empty recipe | Yes | S (RecipeV2 text editor; JSON) |
| 17 | Review queues | person block ("a review queue with names") | Part ◐: no queue designer (members, SLA, per-field / per-change, answers) | E (review + /decision) |
| 18 | Connectors | write block (black) "through the outbox" | Part ◐: target system, field mapping and credentials not configurable | M-ish (mock CRM/ERP in lab) |
| 19 | Orchestration engine | implicit in wires; no retries or timeouts per block | Part ◐ | builder: TransitionEngine; system: **stage-order only** |
| 20 | Pattern library | palette Patterns, pattern frames | Yes | S (5 `RecipePattern`s) |
| 21 | Validators and guards | engine-part blocks (guard) | Part ◐: which rules a guard applies isn't editable | E |
| 22 | Citation verifier | engine part | Yes | E |
| 23 | Models per role | inspector "Plays it" picker | Yes | S, E |
| 24 | Retrieval | `shortlist` block "BM25, top 5" | Part ◐: method (BM25 / vector / hybrid) and k not editable | E (BM25); unproven on lab |
| 25 | Case store | none | **None ⚑** | E (in memory, per project) |
| 26 | Outbox and idempotency | write block | Part ◐: idempotency key and retry not shown | **M** (LAB-2472) |
| 27 | Workers and queues | none (sync / async lane, chunk size) | **None ⚑** | P |
| 28 | Circuit breakers | none | **None ⚑** | **M** (LAB-2488) |
| 29 | Budgets per run | budget frame | Yes | S (RecipeBudget) |
| 30 | Rollback | none on canvas | **None ⚑** | builder rollback only |

### Stage 3 · Agents (14)

| # | Capability | V2 workbench / block | V2 visual | 2.0.16 code |
|---|---|---|---|---|
| 31 | Agent definitions | Agent builder, six slots | Yes | S (`agents/*.yaml`) |
| 32 | Model catalogue | Agent palette "Models" (read-only list) | Part ◐: no workbench for `models.yaml` | S |
| 33 | Harnesses | Harness slot | Yes | S |
| 34 | Tools and context | Context slot, palette "Tools and context" | Yes | S |
| 35 | Routing by evidence | "best" badges in the builder palette | Part ◐: no "pick by record within budget" rule block | S (record) |
| 36 | Closed models | Models palette | Yes | S |
| 37 | Open-weight models | Models palette | Yes | S |
| 38 | Classic models | Models palette | Yes | S |
| 39 | Work records | none (Check) | Part ◐ (recipe `record:` not drawn) | S, E |
| 40 | Reviewer verdicts | person → `label` port → Train | Part ◐ | E |
| 41 | Model gateway | none (keys, fallback order, spend ceilings) | **None ⚑** | P |
| 42 | Inference serving | Model slot inspector "Serving" (read-only) | Part ◐ | S (plug-in slots) |
| 43 | Identity and permissions | Permissions slot | Yes | S |
| 44 | Cost and limits | palette "Daily dollar cap per agent" | Yes | S |

### Stage 4 · Evals (13)

| # | Capability | V2 workbench / block | V2 visual | 2.0.16 code |
|---|---|---|---|---|
| 45 | Exam runner | golden set → exam block | Part ◐: when it runs (on save, nightly, CI) isn't configurable | E (ExamRunner) |
| 46 | Results with intervals | bars panel under the graph | Yes | E (Wilson) |
| 47 | Metrics library | bar blocks name a metric | Part ◐: no metric picker block or definition | S (StudioMetrics) |
| 48 | Model as judge | Judge agent type exists in Agents; not a grader block in Evals | Part ◐ | E (judge mock) |
| 49 | Regression gates | bar gates; Ship exam bar | Yes | S (PromotionGate) |
| 50 | Public benchmarks | none | **None ⚑** | P |
| 51 | Golden sets | Golden set builder | Yes | S |
| 52 | Built by construction | synthetic generator source | Yes | S |
| 53 | Adversarial items | adversarial template source | Yes | S |
| 54 | Shadow and A/B | only "second model on the slot" on samples | **None ⚑** for live shadow | P |
| 55 | Drift monitoring | none | **None ⚑** | **M** (LAB-2470) |
| 56 | Synthetic ≠ real | 80 % cap, reported apart | Yes | S |
| 57 | Calibration | none (no ECE bar) | Part ◐ (a bar block could carry ECE) | S (`StudioMetrics.ece`) |

### Stage 5 · Train (14)

| # | Capability | V2 workbench / block | V2 visual | 2.0.16 code |
|---|---|---|---|---|
| 58 | Training jobs | Training pipeline | Yes | S (StudioTrain, jobs) |
| 59 | Experiment comparison | Compare tab (Check), "Compare" button | Part ◐ | S |
| 60 | Active learning | "label next · disagreements first" block | Yes | S |
| 61 | Hard negatives, held-out types | hard-negatives block; held-out types not chosen anywhere | Part ◐ | S |
| 62 | Classic ML | method rung | Yes | S |
| 63 | Pre-training and fine-tuning | fine-tune rung; no domain pre-training rung | Part ◐ | S |
| 64 | Preference and RL | rung | Yes | S |
| 65 | Distil and quantise | rung | Yes | S |
| 66 | Record export | data block | Yes | S |
| 67 | Dataset versions | data blocks carry no version pin | Part ◐ | S (`datasets.yaml`) |
| 68 | GPU and CPU compute | rung says CPU/GPU; no compute-target picker (this Mac / Modal / HF / customer) | Part ◐ | S (target `thisMac`) |
| 69 | Model registry | registry block | Yes | S |
| 70 | Compute budgets | cost per rung shown; no budget frame on the pipeline | Part ◐ | S (job budget minutes) |
| 71 | Data boundary | **not drawn on the pipeline** | **None ⚑** (critical: a training job's data class vs compute location) | S (StudioTrain boundary) |

### Stage 6 · Ship (14)

| # | Capability | V2 workbench / block | V2 visual | 2.0.16 code |
|---|---|---|---|---|
| 72 | Package manifest | Package composer | Yes | S |
| 73 | Install script | "Download install.sh" button | Part ◐ (pre-flight and smoke steps not configurable) | S |
| 74 | Control-plane console | none | **None ⚑** | P |
| 75 | Promotion rules | gates + "after staging" ghost wire | Part ◐: soak time, approvers, freight order not configurable | S (PromotionGate) |
| 76 | Canary and shadow | none | **None ⚑** | **M** (LAB-2472) |
| 77 | Migrations | none | **None ⚑** | **M** (LAB-2489) |
| 78 | Pinned models | pinned-parts lane | Yes | S |
| 79 | Configuration and secrets | package check "no secrets" only | **None ⚑** (no per-target config or secret binding) | S (env names only) |
| 80 | Images and charts | images in the pinned lane | Yes | S |
| 81 | Hosted on hypothesys.ai | staging target block | Yes | P |
| 82 | On the customer's premises | customer VM target block | Yes | S (install.sh) |
| 83 | Signing and SBOM | none | **None ⚑** | **M** (LAB-2472) |
| 84 | One-step rollback | none on the composer (Deploys tab is Check) | **None ⚑** | P |
| 85 | Compliance and agreements | none | **None ⚑** | **M** (LAB-2475) |

### Tally

| Stage | Yes | Part | None |
|---|---|---|---|
| Intake (15) | 6 | 4 | 5 |
| Factory (15) | 5 | 6 | 4 |
| Agents (14) | 8 | 5 | 1 |
| Evals (13) | 6 | 4 | 3 |
| Train (14) | 7 | 6 | 1 |
| Ship (14) | 5 | 2 | 7 |
| **Total (85)** | **37** | **27** | **21** |

**21 have no visual configuration and 27 are partial.**

**The 21 with no visual configuration:**

| Stage | Capabilities |
|---|---|
| Intake | OCR and layout · Request schemas · Audit log · Tenancy and auth · File store |
| Factory | Case store · Workers and queues · Circuit breakers · Rollback |
| Agents | Model gateway |
| Evals | Public benchmarks · Shadow and A/B · Drift monitoring |
| Train | Data boundary |
| Ship | Control-plane console · Canary and shadow · Migrations · Configuration and secrets · Signing and SBOM · One-step rollback · Compliance |

**Do all 21 need a canvas?** No. Eight are infrastructure with only a few settings, and a **settings card on a block's
inspector** is enough:

- file store
- case store
- audit log
- request schemas
- OCR
- control-plane console
- compliance (a checklist with evidence)
- public benchmarks (a source block in Evals is enough)

The other 13 (rollback counts twice: a case and a release) change the *shape* of the system and deserve a visual (§ 2 below):

- tenancy
- workers and queues
- circuit breakers
- rollback (case and release)
- gateway
- shadow and A/B
- drift
- data boundary
- canary
- migrations
- secrets
- signing

### Across every stage (11, not counted in the 85)

| Capability | V2 coverage | Gap |
|---|---|---|
| Security | C2, C5, Permissions slot | no attack-surface view; no "least privilege" check across agents |
| Tenancy | none | per-tenant overlay on the system map |
| Audit trail | none | audit is runtime; the studio should show *which* events a design emits |
| Observability and traces | Rehearse step list, emulator trace | no trace → block mapping beyond the emulator; no live trace overlay on a connected target |
| Cost accounting | budget frames, "$ a case" | no project-wide cost roll-up (cost mix bar exists per recipe type only) |
| Versioning | version label in the toolbar | **no diff of graphs, no history, no "what changed" outside Ship** |
| Encryption and keys | none | BYOK per target in the secrets workbench |
| Incident response | none | out of studio scope (link to runbook) |
| Backups and recovery | none | out of studio scope (target settings) |
| Compliance | none | evidence checklist (Ship) |
| Data residency | C2 only (model level) | **a data-boundary map**: data classes × where they may flow (models, compute, targets) |

---

## 2. Configuration still done by forms, YAML or hand, and how to make it drag-and-drop

Every proposal uses V2's own vocabulary: palette, block, slot, frame (pattern / budget / lane), wire, condition chip,
ghost, token, dial, inspector, run bar. They add one new frame kind (**zone**: a region with a policy, such as a data
boundary or an environment) and one new block kind (**secret / config**: a key-shaped block).

| # | Configuration | How it is done in V2 / 2.0.16 | Proposed visual interaction | Where |
|---|---|---|---|---|
| 1 | **Budgets** | budget frame label; values typed in the inspector | **Budget frame with dials**: drag the frame's corner to include blocks; a **budget dial** per axis (minutes, $, rounds, parallel) on the frame edge, with today's spend as a filled arc in In flight. Drop a "per day" budget block onto a lane in Intake for the daily cap. Nested frames must fit inside their parent (new check C13). | Factory, Intake, Train, Agents |
| 2 | **Model pins** | "Plays it" dropdown; C11 "pin current" | **Drag a model version chip from the palette (Models › registry, versions as stacked chips) onto a block's Model slot.** A pinned block shows a pin glyph; an unpinned one shows a ghost pin. A **"Bump all to latest passing"** action in the run bar opens a diff (§ 5 E1). | Factory, Agents, Ship |
| 3 | **Data classes** | text in the inspector; C2 | **Data-class zones**: each class (public / synthetic / confidential / restricted) is a coloured *zone* frame on the system map and on recipes. Data blocks carry a class badge; a wire that leaves a zone for a block whose model may not see it turns red (C2 generalised). Drag a data-class chip onto a lane or data block to set it. | System map, Intake, Train, Agents |
| 4 | **Team, people, roles** | gate `asks:` free text; reviewers in `data/register/reviewers.json` | **New Team workbench** (an Org chart canvas). People are person blocks; **role cards** (General Counsel, VP Rates, …) are frames that people are dropped into. A gate or person block's **Who slot** takes a role card dragged from the palette (never a free name), so C8 resolves. Approval limits sit on the role card as a dial. | New place under WORK › Projects or Intake › Team |
| 5 | **Schedules and triggers** | recipe `sources: [intake]` / `[linear, typed-ask]`; loops have their own setup | **Trigger blocks** (a new "starts" palette section): Intake request, Linear label, schedule (a clock block with a cron dial and a human sentence "weekdays 07:00"), webhook, file dropped in folder, record threshold ("when 50 new verdicts" → Train), exam failed. A trigger wires into a recipe's request port or a pipeline's first block. | Factory, Train, Evals (exam runner), Ship (nightly package) |
| 6 | **Secrets and connectors** | env names in `package/manifest.yaml`; Keychain for plug-in slots | **Connector blocks** (CRM, ERP, document store, Linear, mail) with a **Key slot**. Drag a **secret block** (key glyph, value never shown, stored by reference: Keychain locally, cluster secret per target) onto it. A write block's inspector shows a **field-mapping strip**: drag the record's fields onto the connector's fields. The package check "no secrets in images" becomes visual: secret blocks may only sit in the Environments lane, never in Pinned parts (new check C14). | Factory (writes), Ship, new Environments |
| 7 | **Environments and targets** | "Running on" picker; staging / customer VM target blocks | **Environments workbench**: a **promotion path** drawn left to right (emulator → staging → prod / customer VM), each environment a *zone* holding its config blocks (secrets, model gateway, compute, data residency region, tenant). Drag a package version onto a zone to stage it (promotion is permission, not deployment: V1 § 4.3). | Ship (new tab "Path") |
| 8 | **Plug-in slots** | emulator Endpoints tab: Mock / Real / Command segmented control | **Drag a source onto the block's Plays-it slot**: a model file (Finder drag of `.onnx` / `.gguf` via `dropDestination(for: URL.self)`), a hosted model chip, or a command block. The conformance fixtures run as a **progress ring** on the block; it turns real only at 12/12. | System map, Designer, Agents |
| 9 | **Eval bars** | bar blocks; values typed | **A bar dial on the bar block**: drag the dashed bar line on the interval strip (the strip under the graph is already drawn); the gate re-scores live with the current interval and says "passes / not proven / fails". A metric chip dragged from a **Metrics palette** (F1, recall, ECE, silent errors, out-of-scope recall, judge agreement) sets what the bar measures. | Evals |
| 10 | **Promotion rules** | two gates + ghost "after staging" wire | **Condition chips on the promotion wires**, picked like recipe conditions: `exam real-mode passes`, `staging soaked ≥ 24 h`, `approved by <role card>`, `canary error ≤ x`. A **canary block** (a split icon with a % dial) between staging and prod. A **rollback wire** (dashed, reverse) always drawn back to the previous freight; it cannot be deleted (C15). | Ship › Path |
| 11 | **Prompts / instructions** | Instructions slot shows "warrant.md · 41 lines"; edited as a file | **Prompt as blocks**: the Instructions slot opens a *prompt strip*: sections (role, rules, output format, examples) as reorderable cards. **Context chips** (verified citations, register lookup) dragged into the prompt become typed variables the canvas checks against the agent's ports. Any edit makes a new agent version (V1 § 8.3). A side-by-side "run on 12 samples" reuses D38's compare. Text stays the truth (`prompts/*.md` with front matter). | Agents |
| 12 | **Tool permissions** | Permissions slot (black block), palette "Writes to its case only", "Data classes" | **Permission tiles**: a grid of what the agent may *read*, *write*, *call* (rows) × resources (case, register, worktree, network, connectors) (columns). Drag a resource chip into the read or write row. A tile that exceeds the recipe's write block or the data zone is red. Least privilege is shown as a count ("touches 3 of 11"). | Agents |
| 13 | **Customer controls** | palette Controls; `controls.defaults.yaml` | **A controls panel as a strip of switches and dials** on the Contract board's lanes: each use-case lane has an on/off switch at its head; thresholds are the confidence dial; **floors-only-tighten** is drawn as a stop mark on each dial that the customer's dial can't pass (C16). | Intake |
| 14 | **Review queues** | person block | **Queue block with slots**: Who (a role card), Shows (drag ports: warrant, citations, fields), Answers (chips: approve / correct / reject / escalate, each wired out), SLA (a clock dial; timeout wire). Per-field vs per-change is a toggle on the incoming wire. | Factory |
| 15 | **Orchestration (retries, timeouts, sync / async)** | not shown | **Badges on a block**: a retry badge (↻ n) and a timeout badge (⏱) set by scrubbing. Async blocks sit in an **async lane** frame with a chunk-size dial ("8 pages, 1 overlap"). | Factory |
| 16 | **Circuit breakers and gateway fallback** | not shown | A **breaker** small block on any wire to a hosted model (⚡ glyph; "opens after 3 rate limits in 60 s"); a **fallback ladder** on the Model slot: drag a second model under the first. | Agents, Factory |
| 17 | **Retrieval** | shortlist block | **Retrieval block with method chips** (BM25 / vector / hybrid) and a k dial; drag an index (data block) into its Index slot. | Factory |
| 18 | **Training compute and data boundary** | not drawn | **Compute zone** on the pipeline: drop the method rung into a zone (This Mac, Modal, HF, customer). A zone whose location isn't allowed for the data class refuses the drop (C2 for training, new C17). | Train |
| 19 | **Dataset versions, held-out types** | not drawn | Data blocks carry a **version chip** (`v3 · sha…`); **held-out** is a lane in mix + split: drag operator or type chips into the held-out lane. | Train, Evals |
| 20 | **Drift and shadow** | not drawn | A **watch block** (eye glyph) attached to any block on a connected target: picks a drift metric and a bar. A **shadow block** placed beside an incumbent (same ports, dashed): "runs beside, judged, never ships". | Evals, System map |
| 21 | **Input gate custom checks** | rule form | Keep the rule form for regex and field rules. A code check is a **command block** (§ 4, Q5). | Intake |
| 22 | **Recipe settings** (name, purpose, finish line, writes to) | inspector form on the empty recipe | Fine as a form (identity metadata). Make the **finish line** a block with its command visible and a timeout badge, which V2 already does partly. | Factory |

**Keep as forms (on purpose):** names, one-sentence purposes, keyword lists, the six questions in New system, and
example editing. These are words, not structure. The rule of thumb: **anything that is a relation (who → what, what
flows where, what may touch what) is drawn; anything that is a word is typed.**

---

## 3. Places and screens missing from V2

V2 has **18 screens** (15 place screens and 3 reference pages). V1 has **32 screens**. The Build side of each V1
screen:

| V1 screen | Its job | V2 Build covers it? | Note / proposal |
|---|---|---|---|
| Main (studio overview) | the idea | Yes: V2Main | — |
| IntakeHome | question + picture | Check only (kept) | fine |
| IntakeContract | menu, restrictions, floors, gate | **Yes**: Contract board + Input gate | floors-only-tighten not drawn (§ 2 #13) |
| IntakeDesigner (Examples) | examples scored | Part: run bar replays samples | **Missing: an example editor on the intent card** (yes / near-miss / no as three drop lanes, drag a sample between them) |
| IntakeRequest (Preview) | one request through 5 steps | Part: Rehearse is drawn for Factory only | **Add Rehearse overlay to the Contract board** (same overlay, intake graph) |
| IntakeCapabilities | cap map | Check | — |
| FactoryHome | crews + work in flight | Library + In flight | — |
| FactoryRecipe (v2 editor) | stages, transitions, gates | **Yes**: Designer, wire, empty recipe | — |
| FactoryRun | one run | Part: In flight shows tokens | **Missing: a Run replay overlay** (a finished run's path lit, like Rehearse, from the run record) |
| FactoryCase | one case + review | Part | **Missing: Review queue designer** (§ 2 #14) |
| FactoryCapabilities | cap map | Check | — |
| AgentsHome (builders' record) | record | Check; feeds "best" badges | — |
| AgentsAgent (six parts) | one agent | **Yes**: Agent builder | — |
| AgentsRecord | work record | Check | — |
| AgentsSystem (Models) | catalogue, mock / plug-in | **No Build** | **Missing: Model catalogue workbench** (models as blocks in kind lanes, data-class zones, serving, gateway fallback ladders, cost tier) |
| AgentsCapabilities | cap map | Check | — |
| (Agent types) | — | V2AgentTypes reference page | needs a Build: **custom agent type editor** (declare ports and a rule), later |
| (Evals pages, as built) | exams, bars | Golden set builder | **Missing: Exam-run workbench** (which sets × which versions × when: trigger blocks; judge grader block; benchmark source) |
| TrainHome | the loop | Check | — |
| TrainJob (New job) | template, data boundary | Pipeline (no boundary) | **add compute / data zones** |
| TrainCompare | two runs | Check | fine; add "open both on canvas" |
| TrainRegistry | registry, label next | Part | **Missing: Labelling queue** (label-next as a queue workbench, same as Review queue) |
| TrainCapabilities | cap map | Check | — |
| ShipHome (path) | path, way back | **No Build** | **Missing: Promotion path / Environments workbench** (§ 2 #7, #10) |
| ShipPackage | checks | Composer | — |
| ShipPromote | every reason when blocked | Part: run bar | Path workbench covers it |
| ShipDeploys | deploys, rollback | **No Build** | Path workbench: rollback wire, freight history as tokens |
| ShipCapabilities | cap map | Check | — |
| EmulatorHome | what runs | System map | — |
| EmulatorSystem | the project | System map | — |
| EmulatorDataset | files with class and source | **No Build** | **Missing: Dataset board** (files as data blocks in class zones; drag a file in from Finder to add a sample; MANIFEST written for you) |
| EmulatorEndpoints | mocks, slots | System map inspector | — |
| EmulatorCase (Run a case) | step through | Rehearse (Factory) | system-level Rehearse on the map |
| EmulatorCapabilities | all 85 | Check | **upgrade: capability coverage overlay on the system map** (each block lit by the capabilities it exercises) |

**New workbenches to add (not in V1 or V2):**

| # | Workbench | Why | Priority |
|---|---|---|---|
| W1 | **Team and roles** | C8 and `CheckContext.team` need it; gates, queues and approval limits all reference it | must |
| W2 | **Environments and promotion path** (Ship › Path) | secrets, config, canary, rollback, promotion rules, residency: 7 flagged capabilities | must |
| W3 | **Connectors and secrets** (a palette and inspector section shared by Factory writes and Ship) | connectors, outbox, secrets | must |
| W4 | **Model catalogue** (Agents › Models Build) | catalogue, gateway, serving, breakers | should |
| W5 | **Review / labelling queue designer** | review queues, reviewer verdicts, active learning | should |
| W6 | **Data boundary map** (an overlay on the system map, plus Train zones) | data boundary, residency, tenancy | must (overlay), should (Train zones) |
| W7 | **Exam schedule / Exam runs** (Evals) | exam runner triggers, judge, benchmarks, drift, shadow | should |
| W8 | **Triggers** (a palette section, not a place) | schedules and starts for recipes, pipelines, exams, packages | should |
| W9 | **Parts library** (Factory › Parts) | sub-recipes with version pins (Q2) | should |
| W10 | **Graph diff / history** (any workbench, toolbar "History") | versioning across stages | must |
| W11 | **Harness hooks** (not a place; see § 6) | the separate Harness design must be able to drive every workbench headless | must (as hooks) |

---

## 4. Recommended answers to V2 § 18's open questions

| # | Question | Recommendation | Why (one line) |
|---|---|---|---|
| 1 | Two-row fold | **Keep the two-row fold up to about 10 blocks; beyond that, collapse groups into frames (sub-recipes) rather than add rows; allow horizontal scroll, never more than two rows.** User-placed positions always win over Tidy. | Two rows read as "forward, then return"; three or more rows lose that shape. Long recipes are a sign a part wants extracting. |
| 2 | Sub-recipes | **Yes: a pattern frame can be saved as a versioned part (`parts/<id>.yaml`, pinned `part@v3`); using a part links it; "Detach" copies it.** | The Library already shows "the guard is used by 2 recipes". Ship needs pins for everything it packages, and shared fixes should land once. |
| 3 | System map editing | **Structure read-only, settings editable on the map**: mock / real / command, data-class zones, triggers and tokens. Double-click opens the owning workbench in place (a split view, not a navigation). | One file has one editor, so the YAML diffs stay attributable. Settings that only exist at system level belong on the map. |
| 4 | Comments on blocks | **Per-block notes in the layout sidecar's companion (`*.notes.json`, keyed by stable block ID), shown as a badge, and exported into the PR description; threaded discussion stays in the PR and Linear.** | Notes travel with the design and agents can read them; building a threads system is not worth it while the team is one person and two agents. |
| 5 | Custom gate checks in code | **Regex and field rules first-class; code only as a `command` check using the plug-in slot contract (one JSON in, one out), with fixtures that must pass. No inline Swift or JS.** | It reuses the existing `Slots.swift` command contract and conformance discipline, and needs no script runtime inside the app. |
| 6 | Palette record badges | **Show for system agents too, but only at n ≥ 5 per kind of task ("not enough yet" below), always with n, and "best" only when its interval doesn't overlap the runner-up's.** | It matches principle 4.2.9 and D39's interval rule; a badge from 3 cases is luck. |
| 7 | Layout sidecar in git | **Commit `*.layout.json` (positions, frames, ghosts, notes) with stable key order; keep per-user view state (zoom, scroll, collapsed, last selection) in an ignored `.oneroof/view.json`.** | Reviewers and agents need the same picture in a PR; zoom and scroll are personal and would churn diffs. |

---

## 5. Extensions to make it comprehensive (must / should / later)

| # | Extension | What | Priority |
|---|---|---|---|
| E1 | **Graph diff and versioning** | Any workbench: "Compare with v3": added blocks green, removed red ghosts, changed wires amber, changed conditions shown as chip diffs; the same diff renders in Ship's "What changed since 0.4.0". Built on stable block IDs (already required by § 13.3). | **must** |
| E2 | **Undo / history** | One `UndoManager` per open file across Graph and YAML (§ 13.3 rule 5). Named history entries ("moved matcher", "wired guard → mapper"). No undo exists in the app today. | **must** |
| E3 | **File format v3** | Typed ports (a port-type registry), declared output values, the full condition grammar (`in`, `not`, `compare`, `all`/`any`, `gateAnswer`, `budgetLeft`), stable IDs on wires; a comment-preserving YAML emitter *or* an explicit decision to keep JSON in `.yaml` files and drop "comments preserved". | **must** (blocks F0) |
| E4 | **Graph executor in the emulator** | Run system recipes by transitions (reuse `TransitionEngine`), step by step, each step keyed by block ID; a generic **command block** so designer-invented code parts run. | **must** (blocks F4) |
| E5 | **Search** | `⌘K` over blocks *across the project* ("where is the guard used", "every block on a hosted model", "every unpinned model"). Queries reuse `CanvasCheck` predicates. | **must** |
| E6 | **Minimap** | A bottom-right overview for graphs over about 30 blocks; problem dots on it. | should |
| E7 | **Reusable parts / sub-recipes** | Q2; a Parts palette section with version chips. | should |
| E8 | **Templates marketplace** | Recipe types and agent types as files (`templates/`), import / export as a folder; later a shared catalogue on zibajoon.com. Start with **local export / import** only. | should (local), later (shared) |
| E9 | **Import from existing code** | (a) Import a lab's `labs-core` pipeline or a LangGraph / CrewAI / Warp Factory Blueprint file → draft graph with ghosts for unknowns. (b) "Draw this repo" by a builder crew (Claude drafts, Codex checks) that proposes a graph as a diff. | should (Warp blueprint import), later (others) |
| E10 | **Multi-user comments** | Q4 notes now; threads later only if a second person joins (matches the branching model's "team of 2+" flip). | later |
| E11 | **Performance at scale** | The 200-block / 300-wire budget is V2's; add a **level-of-detail** rule (below 50 % zoom blocks render as labels only; below 30 % frames only) and **virtualised block views** (only visible blocks are real views). See `swiftui-canvas-research.md`. | must (budget), should (LOD) |
| E12 | **Capability overlay** | Toggle on any canvas: each block shows which of the 85 capabilities it exercises; the stage's capability map becomes a *legend* of the canvas. | should |
| E13 | **Cost and latency projection** | A live run bar figure: projected $ a case and p50 time from the record's per-block numbers × the graph's paths (weighted by rehearsal path frequencies). | should |
| E14 | **Lint fixes as one click** | Every check has a `Fix` (§ 8). Add **"Fix all safe"** with a diff preview. | should |
| E15 | **Copy / paste across workbenches and as YAML** | Paste a block set as YAML into a PR comment and back. | later |
| E16 | **Agent-type and port-type editor** | Declare a new agent type with its ports and rule (a rule = a `CanvasCheck` from a small set of templates). | later |
| E17 | **Presentation mode** | A read-only, annotated walk through a graph for customers (Learn lessons can reuse it). | later |

---

## 6. Hooks V2 must leave for the Harness (end-to-end system test place)

The Harness is designed elsewhere; V2 should not block it. Leave these:

1. **Stable IDs everywhere.** Block, wire, frame and sample IDs are stable across sessions and edits. These are the
   handles the Harness asserts on. Never derive them from positions or labels.
2. **Headless workbench API.** Every run-bar action (Check, Rehearse sample n, Run all, Save, Freeze, Promote-to-
   emulator) callable without UI from `OneRoofCore` (a `WorkbenchCommands` protocol), and from the CLI (`oneroof
   check <project>`, `oneroof rehearse <recipe> --sample 03 --json`).
3. **Checks as a library and a CLI.** C1–C12 (and the new C13–C17) as pure functions over `Graph` + `CheckContext`
   (already in § 15). Expose them as JSON output so the Harness can gate on them.
4. **Expected vs actual per sample.** Each sample request carries `expected` (already in `data/requests/*.json`). Keep
   Rehearse's verdict machine-readable: `{sample, path: [blockIDs], outcome, expected, pass}`.
5. **Trace → block mapping.** `GET /emulator/trace/{case}` steps must carry the block ID (today: role name), so a
   Harness run on a *connected* target can light the same canvas.
6. **An event stream.** Canvas edits, check results, rehearse steps and in-flight token moves are published on one
   observable stream (`AsyncStream<WorkbenchEvent>`). The Harness subscribes; the UI is just one subscriber.
7. **Deterministic layout.** Tidy layout is deterministic (same graph → same positions), so screenshot tests in the
   Harness are stable.
8. **Accessibility identifiers.** Every block view, port and run-bar control has an `accessibilityIdentifier` equal to
   its stable ID (XCUITest and the Harness's UI driver both use them).
9. **Scenario files.** Room in the project layout for `harness/` (scenarios across intake → factory → ship), referenced
   by the system map as a "scenarios" lane. Designed by the Harness work, reserved here.
10. **Target-agnostic runs.** Rehearse and In flight go through `SystemClient`, never directly into the engine, so the
    Harness can run the same scenario on the emulator and on staging.
