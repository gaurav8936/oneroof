# The studio: design, prove and ship an agent system

One Roof is the studio where agent systems are **designed**, proved and packaged. *The Agent System Blueprint* describes
such a system in six stages (Intake, Factory, Agents, Evals, Train, Ship) and 85 capabilities; each stage is a place in
the rail. Since 2.0.16 the studio designs a **system project** (a folder of files) and previews it on the **emulator**,
a whole agent system running on this Mac. A real runtime is a target you can also connect, not the home screen.

## The header: Designing and Running on

Every studio place has the same header row: the place's **tabs** on the left and, on the right:

- **DESIGNING:** the system project you are working on. One Roof ships a reference, **Acme 2015** (a small, frozen copy
  of Acme Lab with a public and synthetic dataset), which opens read-only. **Copy to a new project** writes it to a
  folder you choose and opens the copy, yours to edit. Two example desks ship beside it and open read-only the same
  way: **Vendor renewals** (a contract up for renewal becomes renew, renegotiate or terminate, approved by procurement)
  and **Proposal desk** (a sales request becomes a reviewed HTML proposal). With the reference's Documents → record and
  Rule change → action, these are the four desks of the guide; in the app they sit in
  `One Roof.app/Contents/Resources/examples/` (2.2.1). **Open a project folder…** opens any folder with a
  `system.yaml`. **+ New › System…** drafts a new one (below).
- **RUNNING ON:** where the design runs: the **Emulator** (always first) or a connected system (staging, hosted, a
  customer VM, a lab on this Mac; **Add a system…** takes an address and, for a hosted one, a token).
- **Refresh** reads every endpoint again; hover it for each call's median and slowest time.

## Every place in four levels

Each place works the way Evals does:

| Level | What |
|---|---|
| **1 · Overview** | the stage's question; one picture of the stage for the open project; three questions, each with today's answer and **Open ›** |
| **2 · Tabs** | one per job in the place |
| **3 · An item** | one case, run, record, model: every step, its evidence, the action that moves it on (a breadcrumb leads back) |
| **4 · Capabilities** | the stage's capabilities by layer (Interfaces, Logic, Models, Data, Infrastructure, Governance); click one for what it is, where it runs, and the evidence on this target |

Capability tags: **LIVE** (proved by the target's own answers; on the emulator it reads **LIVE · EMULATOR**),
**ONE ROOF** (the studio provides it), **UNPROVEN**, **MISSING** (with the ticket that adds it). Nothing is marked live
from One Roof's own computation.

Who plays a role is always shown: **code**, a **small trained model** or a **language model**, and a dashed **mock** mark
when its answer is a recording.

## The places

| Place | Question | Tabs |
|---|---|---|
| **Intake** | What is this system for, what is this request asking, and is it allowed? | Overview (one request, five steps: arrive, safe to read, intent, allowed, decision) · The contract (use cases, intents, controls, the contract designer, audit) · Examples (every example scored with the runtime's rule: recognised, best guess, missed) · Preview (run a request on the target, every step with evidence) · Capabilities |
| **Factory** | Which crew does each job, and how? | Overview (our builder crews and the system's crews, side by side, never mixed; work in flight) · Recipes (recipe v2 library and editor, the recipe library, the system's recipes) · Runs (work in flight by stage, gates, every run) · Cases (the review queue and every case) · Capabilities |
| **Agents** | What does the work, and how well did it do? | Overview (the record: kind of task × agent and model) · Agents (the six parts of each) · Work records (our builders' record and the system's record, kept apart) · Models (the catalogue and plug-in slots) · Capabilities |
| **Evals** | Is it good enough? | unchanged; **System exams** run on the target. On the emulator they are labelled `mode: emulator (mock)` and never mixed with real results |
| **Train** | How does the weak part get better? | Overview (the loop: find, train, exam, ship; model history) · New job (templates, cheapest first; the data boundary) · Compare · Registry and label next · Router (2.2.0: the per-step model router trained from Experiments, its exam and fitness record) · Capabilities |
| **Ship** | How does the proven version reach the customer? | Overview (package → gate → staging → the customer, and the way back) · Package · Promote · Deploys and rollback · Capabilities |

**Promotion is permission, not deployment.** A version may move only when every exam with a bar passes on
**real-mode** results and the package is clean. Exams run on the emulator use recorded model answers: they rehearse
the gate but never open it.

## The Emulator (LEARN, under the line below Ship)

The emulator runs the open project (Acme 2015 when none is open) on its dataset, through the same endpoints a real
runtime serves. **The exact parts run for real** (request schema, the input gate's 12 checks, intent scoring,
restrictions and controls, the cutter and fingerprints, the keyword shortlist, the guard, the mapper and router, the
citation verifier); **every model answers from a recording** made in the lab. A model with no recording never invents
an answer: the step uses its fixed fallback or goes to a person, and says so. Nothing leaves this Mac.

| Tab | What |
|---|---|
| Overview | what runs: each pipeline with real code, recordings and plug-ins marked; three questions; lessons that open here |
| The system | the loaded project in full, with the validators' findings per place; **Copy to a new project** |
| The dataset | every file with its data class, size and source (a reference ships only public and synthetic data) |
| Endpoints and mocks | every endpoint served; each role computed or recorded, with recording coverage; plug-in slots |
| Run a case | pick a sample request (or type one), run it, step through: input, output, who decided, real or mock, time; jump to the place that designs the step |
| Capabilities | which of the 85 the project exercises on the emulator |

**Plug-in slots** (Agents › Models, or Endpoints and mocks) switch one model role from its recording to a real model:
a **command** (any program that reads one JSON request on stdin and writes one JSON answer), a **hosted** model (its key
from the Keychain; refused for a role that sees restricted or confidential data), or a **local model file**. Its answers
are labelled real.

## Recipes v2 and gates

A recipe defines a crew: **stages** (each with its role, inputs and outputs), **groups**, a **lead**, **transitions**,
**gates**, the pattern, the finish line, the budget and where work comes from. Transitions are decided by code from the
stages' declared outputs, verdicts, rounds and gate answers; the words in `says` explain them. A **gate** pauses a run
until a named person answers; gates waiting on you show in **Inbox** and on Factory's work-in-flight board, answered in
place. Recipes are files in the recipes folder (JSON or YAML); built-in ones open with **New from this**.

## New system

**+ New › System…** asks six questions (the customer and regulators; what arrives and through which channels; the
archetypes, Documents or Rule change; what the system must never do; the data class; who reviews what) and drafts a
project from the reference's archetype parts: the contract, the archetype's crews, your restrictions and data class,
empty golden sets to fill, and the package manifest. It opens under DESIGNING and runs on the emulator at once, with
the reference's synthetic samples as stand-ins until you add real ones.

## What One Roof keeps

Systems in `studio-systems.json`; call timings in `studio-perf.json`; your projects' list in the app's preferences;
emulator state per project under `emulator-state/` (Reset clears it); jobs and datasets in `studio-train/`; the registry
in `studio-registry.json`; bundles in `studio-bundles/`, all in One Roof's data folder. The design reference is
`docs/architecture/studio/07_design-reference.md`.
