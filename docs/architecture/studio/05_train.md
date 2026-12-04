# Train: jobs, datasets and the model registry, inside the data boundary

**Status:** AS BUILT (2.0.13) · **Date:** 2026-12-03 · **Linear:** LAB-2481 (stage 5, 14 capabilities) · **Overview:**
`00_studio-overview.md`

> **One line:** Train closes the loop from the system's own record back into better models. You start a **training
> job** from one of five templates, on a **dataset version** (its files' content hash), **where its data class allows**,
> with a **budget** that stops it. Finished jobs are compared side by side and **registered** as model versions with
> their lineage. Ship takes models only from the registry. The cases to label next and the record export come from
> the connected system.

Screenshots: `design/screens/20261203_studio-current-state/09_train-*.png`.

## 1. Why Train lives in the studio, not the runtime

The runtime serves customers and records everything. Training is studio work: it uses that record, needs compute the
runtime shouldn't share, and has to respect where the customer's data may go. On Acme Lab all 14 Train capabilities
are provided by One Roof; the system contributes its record, cases and review verdicts.

## 2. What the place shows

| Card | What |
|---|---|
| **New training job** | template, title, command, folder, dataset, data class, target, minutes and dollar budget; the problems list; **Start on this Mac** |
| **Jobs** | status, time, metrics; **A** / **B** to compare two; **Register model** on a finished job |
| **Comparison** | settings, data, metrics (union of names), time and cost, differences marked |
| **Datasets** | name + **Add files…** → a dataset version |
| **Model registry** | every version with its dataset, job, exam numbers and parent |
| **Label next (active learning)** | the system's cases ranked by how much a label is worth |
| **Export the record** | the system's work records as scrubbed, de-duplicated JSON lines |
| Capabilities | the stage's 14, all One Roof |

## 3. Job templates

`JobTemplate.all` (`StudioTrain.swift`): each template starts from the project's own script, with `{placeholders}`
to fill.

| Template | Capability | Command shape | Note |
|---|---|---|---|
| Classic model (classifier, cross-encoder, reranker) | Classic ML | `python train.py --task cross-encoder --data {dataset} --out {out}` | CPU is enough for small models (24 min for the 3-way cross-encoder) |
| Fine-tune (SFT, full or LoRA) | Pre-training and fine-tuning | `python finetune.py --base {base} --data {dataset} --lora --out {out}` | after the data fixes; GPU |
| Continued domain pre-training | Pre-training and fine-tuning | `python pretrain.py --base {base} --corpus {dataset} --out {out}` | largest cost; last resort |
| Preference / RL from reviewer verdicts | Preference and RL | `python preference.py … --reward verifiable` | rewards: the citation verifies, the field matches |
| Distil and quantise | Distil and quantise | `python distil.py --teacher {base} … --export int8` | int8 / 4-bit export for CPU serving |

A job reports numbers by printing `METRIC name=value` lines; One Roof reads them from the output (`TrainJob.metrics`).
No SDK, no tracking server: any script in any language works.

## 4. The data boundary

**`DataBoundary.allowed(dataClass)`** decides where a dataset may be trained:

| Data class | This Mac | Hosted GPU | Inside the customer |
|---|---|---|---|
| public, synthetic | ✓ | ✓ | ✓ |
| confidential | ✓ | ✕ | ✓ |
| restricted, or anything unknown | ✕ | ✕ | ✓ |

An unknown class is treated as restricted: the safe default. The rule is enforced when the job is created
(`TrainJob.problems`), so a job that breaks it can't start.

## 5. A job's life

```
draft → (problems empty) → running → done | failed | stopped
```

**`problems`** (Start stays off until there are none):

- a command, with no `{placeholders}` left;
- the target allowed for the data class;
- a minutes budget; a dollar cap for a hosted GPU;
- the folder exists;
- for a target other than this Mac: "runs from its own console for now: copy the command".

**`TrainRunner.run`** runs the command in its folder through the same shell helper as the Factory's finish line, with
the budget as the timeout. Exit 0 → `done`; exit 124 (timed out) → `stopped`; anything else → `failed`. The output's
tail and its metrics are kept. Jobs live in `studio-train/jobs.json`.

## 6. Datasets

**`DatasetVersion.make`** hashes every file's bytes in path order, then takes the sha256 of those hashes, so the version
*is* its content: the same files always give the same id, and any change gives a new one. It records the item count
(lines in `.jsonl` files), the data class and the **held-out kinds**: kinds kept out of training so generalisation is
tested honestly (the blueprint's *Hard negatives, held-out types*). Kept in `studio-train/datasets.json`.

## 7. Comparison and the registry

- **`Comparison.of(a, b)`**: one row per setting, data, metric (the union of both jobs' names), time and cost, with
  `differs` marked. It answers "what changed, and did it help?"
- **`ModelRegistry`** (`studio-registry.json`): `register(name:artifact:dataset:job:exams:)` adds the next version of a
  model, with its **parent** being the previous version. `lineage(id)` walks back to the first. Each version keeps its
  dataset id, its job, and its exam numbers.
- **Ship takes models only from the registry** (*Pinned models*, `06_ship.md`).

## 8. From the system: label next and the record

**`ActiveLearning.queue(cases:work:)`** ranks the connected system's cases by how much a label is worth:

| Priority | Case | Why |
|---|---|---|
| 0 | a person's decision was not "approve" | the system was wrong: the strongest signal |
| 1 | routed to a person | the system wasn't sure enough |
| 2 | waiting for a reviewer | unlabelled work in the queue |

**`RecordExport`** pulls `GET /record/work?limit=2000` and writes one JSON line per work record:

- **De-duplicated:** the same id, or the same content without an id, is kept once; the count dropped is shown.
- **Scrubbed** in every string field, however deep: email addresses → `[email]`, account numbers (IBAN shape) →
  `[account]`, phone numbers → `[phone]`.

## 9. Capabilities (stage 5, 14)

All 14 are provided by One Roof: Training jobs, Experiment comparison, Active learning, Hard negatives and held-out
types, Classic ML, Pre-training and fine-tuning, Preference and RL, Distil and quantise, Record export, Dataset
versions, GPU and CPU compute, Model registry, Compute budgets, Data boundary.

## 10. Decisions

| Decision | Why |
|---|---|
| Jobs are the project's own scripts; metrics are printed lines | no lock-in to a training framework or tracking server |
| A dataset version is its content hash | reproducible: what trained a model can always be checked |
| The data boundary is checked before a job exists | the rule can't be skipped by mistake |
| Unknown data class = restricted | fail safe |
| Only this Mac starts jobs today | other targets need their own credentials and consoles; copying the command is honest |
| Export scrubs personal data on the way out | the record leaves the runtime only without it |

## 11. Open items

- Starting jobs on a hosted GPU or inside the customer from One Roof (today: copy the command).
- Dollar cost is recorded only when a job reports it; GPU-hour pricing per target isn't built.
- The scrubber is pattern-based. A customer with other identifiers (case numbers, national ids) needs their patterns
  added, and that per-customer list isn't built yet.

## 12. Code

`OneRoofCore/StudioTrain.swift`, `OneRoof/UI/V2/V2Studio.swift` (`StudioTrain`). Tests: `StudioTests`.
