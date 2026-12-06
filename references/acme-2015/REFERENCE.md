# Acme 2015: the reference system

A small, frozen, read-only snapshot of Acme Lab (Lab 5), the lab's fictitious utility Acme Power & Light, taken for
One Roof 2.0.15 and shipped inside One Roof so every studio place has a real system to show, the emulator has
something to run, and anyone can learn how an agent system fits together. Exported 2026-12-04 by
`tools/export-reference.py` from the labs' own code and data (read-only).

## What is in it

| Part | Count |
|---|---|
| Use cases | 4: regulatory dockets (change to action, obligation and deadline questions), documents (contract, SOC 2, invoice), restricted finance (a person or refused), out of scope |
| Intents | 9, out_of_scope included |
| Restrictions | 3: never move money · never change payment details · every case ends with a person |
| Recipes | 3: docket-change-to-action (8 roles), document-to-record (5), obligation-lookup (2) |
| Sample requests | 12 (`data/requests/`, each with the lab's own decision as `expected`) |
| Register obligations | 34 (those the reference dockets touch) |
| Golden sets | intents 40 · dockets 12 (NERC held out) · documents 12 (adversarial included) |

## People (`team.yaml`)

`team.yaml` is the team: 12 people (fictitious roles, not real people) on 5 role cards, each with who it escalates to and what it covers. Recipes' review gates ask a role card by name; Trials' cast (`trials/cast.yaml`) and every `people:` line name only people on it. The engine still reads `data/register/reviewers.json`, which One Roof rebuilds from `team.yaml`. Trials acceptances are signed by a team id; `signers:` adds `owner` (Project owner), a generic id with no personal name (`roof trials accept … --by owner`).

| Role card | People | Approves up to |
|---|---|---|
| Root reviewer (`regulatory-root`) | 1 | none |
| Obligation owner (`obligation-owner`) | 5 | none |
| Field owner (`field-owner`) | 3 | invoice_usd 25,000 |
| Escalation reviewer (`escalation`) | 3 | none |
| Owning reviewer (`owning-reviewer`) | 9 | none |

## Recordings (every model answer the emulator replays)

| Role | Answers |
|---|---|
| `fast-reader` | 35 |
| `intent-refiner` | 0 |
| `judge` | 0 |
| `matcher` | 527 |
| `strong-reader` | 7 |
| `warrant-writer` | 7 |

- **matcher**: genuine answers of Energy Lab 2's cross-encoder (`cross-encoder:ed-minilm-l6-3way`, int8, 23 MB), run on this machine at
  export over every provision pair the shortlist produced for the 12 reference dockets. Key:
  `sha256(span_hash(old provision) + "|" + span_hash(new provision))`, where `span_hash` is the labs-core
  normaliser (collapse whitespace, unify quotes and dashes, drop ligatures, lower-case) and sha256.
- **fast-reader / strong-reader**: Document Lab's captured answers for the reference documents it holds, recorded
  in **stub mode** (`version: stub`). Key: `sha256(sha256(file bytes) + "|" + field name)`. Documents without a
  capture have no recording: the step escalates to a person, as the agent definition says (`on_missing`).
- **warrant-writer**: the lab's template answer (stub mode). Key (LAB-2646): for a docket, the docket pair it was
  written for, `sha256("docket|" + sha256(v1.txt) + "|" + sha256(v2.txt))`, so any request about that docket finds
  it by content; for a lookup or document case, the lab's own facts (`sha256` of the normalised what/who/action).
  `on_missing: fallback-template`: the template is never silent (LAB-2760). It is always marked as a template; when
  the writer fails (down, an error, an empty answer) it also says that no warrant was written and why, and the case
  leaves by the writer's error output to the escalation reviewer. A recording gap keeps its path (declared, I5).
- **intent-refiner, judge**: none. The lab ran with these models off; a miss keeps the rules score (refiner) or
  escalates (judge). Plug in a real model to produce answers.

A mock with no recording never invents an answer (principle 4.2.6).

## Conformance fixtures (`conformance/`)

Inputs and the labs' own outputs, for the emulator's real-code parts to be tested against:
`intent_scoring` and `routing` (acme-lab intake), `input_gate` and `injection_pii` (labs-core gate),
`fingerprints` (normaliser, span hash), `citations` (citation verifier), `passages_bm25`, `guard` (Energy Lab 2
numbers guard), `dockets/<id>.json` (cutter, shortlist and the full alignment per docket) and `cases.json`
(each routed sample request run end to end in stub mode).

## Data classes

Only `public` (published regulatory text) and `synthetic` (generated vendor documents, the fictitious register,
everything written for the reference). `data/MANIFEST.yaml` lists every file with its sha256, size, class, source
and licence; the build refuses anything else.

## File format

Every `.yaml` file is written in **JSON syntax** (JSON is valid YAML 1.2): one parser reads the whole project.
`.jsonl` files hold one JSON object per line. Hand-written projects may use the same subset.

## Refreshing

`python3 tools/export-reference.py` (needs `labs/acme-lab`, `labs/energy-lab-2` and `labs/labs-core` checked out,
each with its `.venv`). A refresh is a new version (`acme-2016`, with One Roof 2.0.16, if it changes).
