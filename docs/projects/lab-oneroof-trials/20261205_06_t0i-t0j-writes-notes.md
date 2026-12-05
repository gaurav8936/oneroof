# One Roof Trials T0i–T0j: stand-ins record writes, and Acme gets its post-gate writes

**Status:** built in worktree `lab-oneroof-trials-t0i-writes`, rebased onto live a39b698c (lane A's T2a 41a4f5c9, lane C's Cast page 0de385b3), not landed · **Date:** 2026-12-05 · **Workstream:** LAB-ONEROOF-TRIALS (T0i LAB-2698 · T0j LAB-2699)

> **One line:** Write blocks now run. The emulator's walk hands each one to the outbox, and the outbox delivers it to
> the scenario's fresh stand-in, which records system, fields, key and the event it came after. The same key is
> recorded once, and `write_fails` goes through the outbox retry. Invariant I4 and cross-place check X12 are live.
> Acme's approved docket cases now write a compliance-tracker task, and signed-off documents write their record.
> r01's tracker probe holds. Acme runs 14/14. Five baselines were re-accepted, and each one only adds write detail.

## What was built

| Piece | Where |
|---|---|
| Stand-in systems: the rig's `stand_ins:` (`trials/rig.yaml`, lane A's T2a shape `[{system, records}]`); without a rig list, one per system the recipes write to | `Trials/StandIns.swift` (new): `StandIns.systems`, `StandInSystems` |
| Field and key grammar: `case.id`, `case.<path>`, `<stage>.<output>[.<path>]` (outputs carried on the case), a case path, then run-state text; list index `attachments.0.ref`; `[]` maps (`mapper.affected[].owner.id`, each value once, in order) | `StandIns.resolve`, `StandIns.key` |
| Delivery: `EmulatorEngine.standInWrite` goes through the existing `outboxWrite`, keyed `stand-in:<system>:<key>`: once per key (`duplicate` after that), with one retry with the same key on a failure (`write_fails` at the write block or at `outbox`). A system with no stand-in is `blocked` and never delivered | `StandIns.swift` (engine extension); `EmulatorEngine.swift`: 3 stored properties, init, reset |
| The walk runs write blocks: after `TransitionEngine.after` (a stage), `TransitionEngine.answer` (a gate answer, in `continueAfterGate`) and `timedOut` (a timeout leading on). Each write is a step (kind `write`, mode `stand-in`, decided by `outbox`, result `written / duplicate / failed / blocked`) and its own wire is a hop. A write that fails twice or has no stand-in sends the case to a person (root reviewer, escalated, reason given). The hop is `<write>>end` | `CaseRun.passWrites` (StandIns.swift); `GraphWalk.swift`, `EmulatorEngine.continueAfterGate`, `GateClock.fireTimeout` |
| Post-gate stages carry the case's fields: every block's declared outputs, as produced, ride on the case under `outputs`. The working context (`CaseRun.Context`) waits with the case at a gate and is restored after the answer or a timeout | `GraphWalk.record` / `walk` / `.gate`; `CaseRun.carry`; `EmulatorEngine.caseContexts` |
| `StandInWrite` grows `block`, `caseId`, `status`, `attempts`, `missing`, `unresolvedKey`, plus `json` / `init(json:)`. The `writes` probe counts only delivered writes, and `review.on_approve` matches `review.approve` | `Probes.swift` |
| `ScenarioEvidence.writes` filled for every emulator run (`[]` when nothing was written), so `writes` probes are checkable. Only a target with no stand-ins reports "not checkable on this target" | `ScenarioRunner.swift` (2 lines) |
| Normalised outcome `writes` (one line per record, the case id shown as `{case.id}`, long values by hash; nil when nothing was written, so other baselines read the same) and its diff line | `Normalise.swift`, `Baselines.swift`, `StandIns.line` |
| Stored runs keep the write log and the steps added after the people (`after_people.steps_added`) | `RunStore.swift` |
| **I4** · every write went to a stand-in, never a real system, and happened at most once | `I4EveryWriteToAStandInAtMostOnce` (StandIns.swift); `Invariants.all` |
| **X12** · every write in the rig has a stand-in (and every `writes` probe names a system with one) | `X12EveryWriteHasAStandIn` (StandIns.swift); `CrossPlaceChecks.standard` |
| The loader's recipe check accepts request and write block ids in transitions (it said "not a stage") | `SystemProjectChecks.swift` |
| A drafted scenario ("Make this a scenario") takes `passes` and `steps` from before the people only (a post-gate write shows in its wires) | `RehearseDraft.swift` |
| The rig's stand-ins (lane A's T2a pull) also list every system a recipe writes to, with the recipe file in `named_by`; the Swift pull and the Python generator in step | `Trials/Rig.swift` (`Rig.pull`), `tools/reference_scenarios.py` (`rig_json`) |
| Acme post-gate writes through the exporter: `POST_GATE_WRITES`, `with_post_gate_write` (uses F3+'s `write_block` and `with_ends`) | `tools/export-reference.py` |
| r01's probe: `writes: {system: compliance-tracker, count: 1, fields: {reviewer: "= rev-acme-gc-reg", owners: "mentions rev-acme-vp-ops"}, after: review.on_approve}` | `tools/reference_scenarios.py` (`PROBES`) |
| Tests | `StandInTests` (16, new); 16 existing test files updated for I4, X12, the write step, the new wires and the rig's stand-ins (§ Results) |

## What changed in the reference (all regenerated, nothing hand-edited)

- `recipes/docket-change-to-action.yaml`: `review.on_approve` goes to `tracker_task` (was `finish`). The new
  transition `tracker_task>finish` is added, and so is the write block:
  `{id: tracker_task, system: compliance-tracker, fields: {obligations: mapper.affected[].obligation.id, owners:
  mapper.affected[].owner.id, queue: review.queue, recommended_action: warrant.recommended_action, reviewer:
  review.reviewer_id, what_changed: warrant.what_changed}, key: "{case.id}:compliance-tracker", after: review.approve}`.
- `recipes/document-to-record.yaml`: `review.on_approve` goes to `record_write`. The new transition
  `record_write>finish` is added, and so is
  `{id: record_write, system: records, fields: {doc_type: attachments.0.doc_type, document: attachments.0.ref, fields:
  record.fields, queue: review.queue, reviewer: review.reviewer_id}, key: "{case.id}:records", after: review.approve}`.
- `obligation-lookup.yaml` is unchanged (the lab's lookup writes nothing).
- `trials/scenarios/r01-go166-rule-change.yaml`: the `writes` probe above.
- `trials/rig.yaml` (lane A's, regenerated): `stand_ins` = `compliance-tracker` (named by the docket recipe and r01) and `records` (named by the document recipe); it was `tracker` from r01's old probe.
- `data/MANIFEST.yaml`: the changed files' hashes and the total (1,855,507 bytes after the rebase).
- `trials/.baseline/`: five re-accepted, all with the same note:
  - r01, r02 and wait-r01-gc-away-to-deputy gain `tracker_task>finish` and one compliance-tracker line;
  - r04 and r06 gain `record_write>finish` and one records line.

  `state`, `end`, `review` and `after_people` are byte-identical in all five. r05 (corrected), r03 and r12 (lookup)
  and the refused and person cases write nothing and did not change.

## Proof

- **`oneroof-trials run --project references/acme-2015 --mode mock`:** `Acme 2015 scenarios 14/14 · 0 failed · 0
  changed · 0 skipped`, exit 0. Before the re-accept, the run showed exactly five `changed` and no failure. Each diff
  was `wires: … → …, tracker_task>finish` (or `record_write>finish`) plus `writes: none → …`.
- **r01:** `6 of 6 probe(s) held`, and nothing is "not checkable" any more. In a copy with the probe's
  `reviewer: "= rev-acme-gc-reg"` flipped to `= rev-acme-ap`, the probes read held ×5 and broke ×1. The only failed
  finding is `writes`, and every invariant holds (`StandInTests.testR01TrackerProbeHoldsAndFlippingItsFieldBreaksOnlyIt`).
- **I4:**
  - pass: every Acme scenario, plus the unit cases in all-mock and mixed;
  - fail on a blocked write: a rig that lists only `records`;
  - fail on a double write: a recipe copy whose key includes the case's state, so `correct` then `approve` writes
    two records.
- **X12:**
  - pass: Acme with no rig, and Acme with a rig that lists both stand-ins;
  - fail: a rig without `compliance-tracker` (the docket write and r01's probe), and a probe naming `tracker`, which
    nothing writes.
- **Idempotency:** a recipe copy reaches the write twice in one case (`correct` asks again, then `approve`). The log
  reads `written, duplicate` under one key, I4 holds, and `count: 1` holds.
- **write_fails:**
  - `times: 1` at `tracker_task`: written after 2 attempts with the same key, and the case still ends approved;
  - `times: 2` at `outbox`: `failed`, nothing delivered, the case goes to a person (needs_review, escalated, reason
    "failed twice"), and the last wire is `tracker_task>end`.
- **Determinism:** 10 CLI runs give identical outcomes, results and probe statuses (one hash). The existing
  10 × 14 in-process test (`TrialClockTests`) passes with the write lines in.
- **Export:** a full `tools/export-reference.py --out <scratch> --date 2026-12-04` (labs checked out) reproduces
  `references/acme-2015` byte for byte (`diff -r`, with the baselines left out, as the export keeps them).
- **`oneroof-check references/acme-2015`:** all three recipes are "Ready · 0 problems", and cross-place (X1–X12)
  shows 0 problems (after the rebase, the X5 warning is gone: lane A fixed LAB-2646).
- **Tests:** `StandInTests` 16/16; full `swift test` 2,101 tests, 0 failures, 3 skipped (on live a39b698c); `tests/run.sh` 86/86.

## Choices made (recorded, not asked)

1. **I4 covers both readings.** The brief says I4 means "every write goes to a stand-in", while D78 and the
   reconciliation say "every write at most once". I4 checks both:
   - a `blocked` write fails it (D84);
   - so does a write block that delivers two records for one case;
   - so does a system and key written twice;
   - so does a delivered write whose key did not resolve.

   It runs in every mode. The brief names all-mock and mixed, and D84 holds in real mode too.
2. **Where stand-ins come from.** The source is the rig's `stand_ins:` when `trials/rig.yaml` lists them, in lane A's
   T2a shape (Acme's does since the rebase). Otherwise each written system gets one, because the emulator holds no
   real connector, so a write there is a stand-in write by construction. X12 therefore checks write blocks only when a
   rig declares stand-ins, and it always checks probes. The rig's pull now also lists every recipe write system, so
   "Pull in from the project" keeps X12 clean. `StandIns.declared(inRig:)` reads the raw file rather than lane A's
   `Rig` model, so a rig with other problems still gives its stand-ins.
3. **A blocked or twice-failed write stops the case with a person.** It is never a silent pass. The case goes to the
   root reviewer, escalated, with the reason, as the committer does when its write fails.
4. **Only `approve` writes.** In the lab, `correct` closes the review with a label, and the corrected values are not
   on the emulator's case, so writing them would write the uncorrected values. `reject` ends the case and `escalate`
   asks again. r05 (corrected) therefore writes nothing.
5. **System names.** The docket write goes to `compliance-tracker`. The lab names no tracker. The name is One Roof's
   own, used by the trials plan, the system map and F3+'s example. The fields come only from the lab's data: register
   obligation ids and owners, the warrant's own keys, and the review.

   Documents go to `records`, the plan's name for the lab's "mock ERP/CRM outbox" committer. That outbox picks one of
   three mock targets by document type (`tgt-contract-register`, `tgt-erp`, `tgt-vendor-risk` in
   `data/acme/document_tenant.json`). One write block cannot branch by type without a routing stage, so the record
   carries `doc_type` and one stand-in stands for all three. The record is the lab's own `{fields: {name: value}}`.
6. **Keys** are `<case id>:<target>`, as the lab's outbox keys a job (`idem_key job_id:target`).
7. **`after` records what happened:** the gate answer as `<gate>.<answer>`, the stage that finished, or
   `<gate>.timeout`. It does not record the block's declared `after`. Probes match `review.on_approve` and
   `review.approve` as the same event.
8. **The outputs carried on the case are every declared output as produced.** Each output is also kept as text in
   the run state. Acme cases grow by the mapper's rows and the readers' field lists. The working context waits in
   memory, like the outbox, and is lost if the person's emulator restarts mid-wait. The `outputs` on the case are
   not lost.
9. **The write step and the outcome line show the case id as `{case.id}`.** Case ids differ between identical runs.
   The record itself keeps the real key. Without this, the CLI and the overlay rehearsals differed byte for byte.
10. **The normalised `writes` line** shows field values over 80 characters as `sha256:<16>`, the same way the warrant
    is a hash. It is nil when nothing was written, so no other baseline changed.
11. **Drafts** ("Make this a scenario") take `passes` and `steps` from the steps before the people, because the path
    level reads the run's trace up to the gate. Post-gate blocks appear in the draft's wires.
12. **Baselines** were accepted with `roof trials accept … --note "Trials T0j (LAB-2699): post-gate writes added…"`,
    signed by the default tool name. No team id was passed.

## Results

| Check | Result |
|---|---|
| `oneroof-trials run --project references/acme-2015 --mode mock` | 14/14, 0 failed, 0 changed, 0 skipped, exit 0, ~0.4 s |
| `oneroof-trials check` | X1–X12 clean, 0 warnings (LAB-2646 fixed by lane A) |
| `oneroof-trials rig --check` | `trials/rig.yaml matches the project` |
| `oneroof-check references/acme-2015` | 3 recipes Ready · 0 problems; cross-place 0 problems |
| Full export into a scratch folder | byte-identical (`diff -r`, baselines aside) |
| 10 CLI runs | one outcome hash |
| `StandInTests` | 16 tests, 0 failures |
| Affected classes (17 classes) | 198 tests, 0 failures |
| Full package (`app/Vendor` linked to the main checkout's GhosttyKit and RoofVT, `--manifest-cache none`) | `swift build` complete; `swift test` **2,101 tests, 0 failures, 3 skipped** on live a39b698c (the three existing env-gated skips; StandInTests adds 16). Before the rebase: 2,071, 0 failures |
| `tests/run.sh` | 86 passed, 0 failed |

## Open issues

1. **Rebased over lane A (T2a, live 41a4f5c9).** The rebase had two conflicts:
   - `CrossPlaceCheckTests`: kept lane A's "0 warnings" and added X12;
   - `MANIFEST.yaml`: regenerated through the tools, not merged by hand.

   The second rebase, over lane C's Cast page (0de385b3), was clean. After it: Acme 14/14, X1–X12 clean, rig matches,
   export byte-identical, full suite green.

   The rig's pull (Swift and Python) now also lists recipe write systems. `StandIns.declared(inRig:)` could later read
   `Rig.standIns` directly. The file shape is the same.
2. **One records stand-in for three lab targets** (choice 5). A routing stage by document type would let each target
   have its own write block and stand-in. That belongs to the T1 "writes and budget" stories.
3. **Committer roles** (the older `committer` part, which writes to "the outbox" with no system) are not write blocks.
   X12 and the stand-ins do not see them. Acme has none.
4. **Mixed and real runs** do not exist yet (the runner skips them). I4 is pure and was tested with mixed contexts,
   but a mixed run has never executed.
5. **`never: {writes: …}`** probes now evaluate (none in Acme). A general `never` grammar (`unmapped` …) is still
   open from T0e.
6. **The Rehearse overlay** shows the write as a step with the tag `stand-in`. The overlay has no colour for that tag
   yet (lane C's UI).
7. **The CLI usage line** still says "cross-place checks X1–X10" (`TrialsCLI.swift`, lane A's file). The report line
   reads X1–X12.
