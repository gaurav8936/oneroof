# One Roof Trials T2a, T0k and LAB-2646: the rig file, I5 strict, warrant recordings by content

**Status:** built in worktree `lab-oneroof-trials-m1-rig-i5-recordings` (not landed) · **Date:** 2026-12-05 · **Workstream:** LAB-ONEROOF-TRIALS (T2a LAB-2705 · T0k LAB-2700 · LAB-2646)

> **One line:** Each project now has a `trials/rig.yaml` (model, codec, schema, and "Pull in from the project" as
> `roof trials rig --pull`), whose clock `today:` feeds the document rules. An all-mock run now fails on a missing
> recording that nobody declared. The warrant writer's recordings are keyed by the docket pair they were written for,
> so an inline request about a reference docket gets the recorded warrant. Acme runs 14/14 with 0 changed, and
> `oneroof-check` gives 0 warnings.

## What was built

| Piece | Where |
|---|---|
| **LAB-2646.** `Recordings.docketKey(old:new:)` = `sha256("docket|<sha256 v1>|<sha256 v2>")`. The interpreter looks for a recording by its exact facts first (what a plug-in slot records), then by the docket pair. The request id is a documented fallback that only `POST /emulator/seed` sets | `Emulator/Recordings.swift`, `Emulator/CaseRun.swift` (`interpreter`) |
| `EmulatorEngine.tagRequest` and its call in `EmulatorTarget.intake` are removed. Trials never tags a case now | `Emulator/EmulatorEngine.swift`, `Trials/ScenarioTarget.swift` |
| The exporter rekeys the warrant rows. The two docket warrants (r01 GO 166, r02 GO 174) get the docket key and `input_ref: {docket, old, new}`. The five non-docket warrants (r03–r06, r12) keep the lab's own facts as their content key, with `input_ref: {facts_of}`. No row is added or removed, and every output is unchanged | `tools/export-reference.py`, `references/acme-2015/data/recordings/warrant-writer.jsonl`, `REFERENCE.md` |
| X5 gets a `docket` keying. Each sample's docket must be covered; inline requests are checked at run time (by I5). The coverage line reads "2 of 2 dockets". The request-keyed warning path stays for projects whose recordings are still request-keyed | `Trials/CrossPlaceFacts.swift`, `Trials/CrossPlaceChecks.swift` |
| **T0k.** `RuleContext.declaredMisses` and `RuleContext.declaredMisses(project:faults:expectedSteps:)`. A miss is declared by an agent's `emulator.no_recordings` (and the recipe blocks that agent plays), by a fault's `at`, or by `path.steps.<block>.mode: no recording`. I5 in all-mock fails each undeclared `no recording` step, each undeclared fixed-template answer, and an undeclared refinement miss, each with one line that names the block and the three ways to declare it. Mixed and real runs keep the said-out-loud rule | `Trials/Invariants.swift`, `Trials/ScenarioRunner.swift` |
| Acme: r04 declares its strong-reader gap (see choice 6) | `tools/reference_scenarios.py` (`HAND["r04"]`), `references/acme-2015/trials/scenarios/r04-soc2-stale-review.yaml` |
| **T2a.** `Rig` model: places (contract, recipes, model slots, package), sources, cast bindings, stand-ins, clock (`mode`, `start`, `today`) and invariants I1–I7 on/off. Unknown keys are kept | `Trials/Rig.swift` (new) |
| `RigCodec`: JSON inside `.yaml` (D69), written in the exporter's style. Decoding refuses bad values with one message per problem | `Trials/Rig.swift` |
| `Rig.pull(project)` is "Pull in from the project". `tools/reference_scenarios.py` `rig_json` writes the same bytes at export | `Trials/Rig.swift`, `tools/reference_scenarios.py` |
| `roof trials rig [--pull [--dry-run] \| --check]` shows the rig, pulls it in, or checks it for drift (exit 1 names the drifted parts) | `Trials/RigCLI.swift` (new); one dispatch line and one usage line in `TrialsCLI.swift`; `bin/roof` comment |
| X9 schema `rig` for `trials/rig.yaml`, `.yml` and `.json` (additive; X9 picks it up from the folder) | `Resources/schemas/rig.schema.json` (new) |
| The runner reads the rig. `EmulatorTarget` sets `VirtualClock(start:)` and `engine.today` from `clock`. `DocumentRules.apply(now:)` gets `engine.today ?? Date()`. The runner skips any invariant the rig switches off | `Emulator/EmulatorEngine.swift` (`today`), `Emulator/CaseRun.swift` (`rules`), `Trials/ScenarioTarget.swift`, `Trials/ScenarioRunner.swift` (`rig`) |
| Acme's `trials/rig.yaml`, written by the exporter (`write_scenarios`), with its manifest entry | `references/acme-2015/trials/rig.yaml`, `data/MANIFEST.yaml` |
| The model compare in the agent builder labels a docket-keyed row by its docket, and a facts-keyed row by its request | `Build/AgentBuilder.swift` (2 lines) |
| Tests: `RigTests` (8), `I5StrictTests` (6), `WarrantContentKeyTests` (4), plus the updates listed in § Results | `app/Tests/OneRoofCoreTests/` |

## Proof

- **`oneroof-trials run --project references/acme-2015 --mode mock`:** `Acme 2015 scenarios 14/14 · 0 failed · 0
  changed · 0 skipped`, exit 0, about 0.4 s. No baseline was re-accepted. r01, r02 and the wait story still show the
  interpreter as `mock` / `recording` with the same warrant hash, now found by content.
- **`oneroof-check references/acme-2015`:** `clean, 0 warning(s)`. The X5 warning (LAB-2646) is gone, and the
  coverage line says `warrant-writer: 2 of 2 dockets the scenarios send are recorded (7 recordings)`.
- **`oneroof-trials rig --check --project references/acme-2015`:** matches the project. `RigTests` shows that
  `Rig.pulledText(Acme)` equals the committed file byte for byte, that decode → encode is byte-identical, and that the
  schema validates it.
- **I5:** with the matcher's recordings hidden, r02 fails I5 with one line: `matcher had no recording, and the miss is
  not declared (all-mock): declare it with matcher's emulator.no_recordings, a fault at matcher, or
  path.steps.matcher.mode: no recording`. Declaring the miss by an expected step, by the agent or by a fault makes it
  pass. Taking r04's declaration away fails I5 on the strong reader.
- **Inline request (LAB-2646):** "General Order 166 has a 2022 revision…", with no attachment and no sample id, gets
  the lab's recorded GO 166 warrant (`mode: mock`, `decided_by: recording`). GO 167, a docket the lab wrote no warrant
  for, gets the fixed template, and I5 strict fails it as undeclared.
- **`today:` feeds the document rules:** an Acme copy with a `max_age_days: 365` SOC 2 rule reads "10 days old" with
  `today: 2025-07-01` and "530 days old" with `today: 2026-12-03`, whatever the real date is. Acme itself has no age
  rule, so r04 is unchanged (0 changed).
- **Export:** `tools/export-reference.py --out <scratch> --date 2026-12-04` reproduces `references/acme-2015` byte for
  byte (`diff -r` is empty apart from the kept `trials/.baseline`). 184 files, 1.85 MB.
- **Full package:** see § Results.

## Choices made (recorded, not asked)

1. **The warrant writer's content key is the docket pair, not the facts text.** The lab's facts (acme-lab
   `factory.py`) and the emulator's facts (`DocketFlow.facts`) are different strings for the same docket. They
   differ in version labels ("2021-07-28-166 → …" against "old → new"), in the top provisions and impact kinds, in the
   projects list, and in the escalation wording. A key over the lab's facts never matches. A key over the emulator's
   facts would claim the recording answered an input it was never recorded on. Both systems agree on the docket pair
   bytes, and the pair is what the warrant is about. So the key is a content hash of the pair, computed from the
   files on both sides. Making the emulator copy acme-lab's Acme-specific sentences was rejected: it would change the
   generic template for every project.
2. **Lookup order in the interpreter:** exact facts first (so a slot's own recordings still win), then the docket
   pair, then the request id. The request id is the documented fallback for request-keyed files, set only by
   `POST /emulator/seed`. A fault or a slot error never falls through to a recording.
3. **The five non-docket warrant rows are kept,** keyed by the lab's own facts (`input_ref: {facts_of: rNN}`). The
   emulator's lookup and document flows never call the writer, so these rows are inert today. Deleting them would
   drop real lab answers, and keeping them invents nothing.
4. **`tagRequest` is removed**, not just left unused: content keys cover every Acme case, and nothing else called it.
5. **What counts as a declared miss.** The miss is declared when any of the step's block id, role or agent is
   declared. An agent's `no_recordings` also declares the recipe blocks it plays. A fixed-template answer counts as
   a miss (it is one: no recording answered), so `on_missing: fallback-template` alone does not declare it. The
   refinement step is declared by `intent-refiner`, `refinement`, or a fault or expected step there.
6. **r04's strong-reader gap is real and declared.** The fast reader flags `period_end` (confidence 0.70 < 0.95,
   validation `period_end_within_12_months`), and the recipe asks the strong reader for it. Document Lab escalated no
   field of `soc2-stale-0001` in its capture, so no strong-reader answer exists. The miss sends the field to a person,
   which is what the story teaches. It is declared as `path.steps.strong_reader.mode: no recording`, with a comment
   saying why. No recording was made. Taking the declaration away fails I5 (a test).
7. **I5 strict applies to all-mock only.** Mixed and real keep the said-out-loud rule: a real slot may legitimately
   return nothing, and those modes are T7.
8. **Rig contents (T2a, model only):**
   - Places: the contract (use-case and intent ids), every recipe file (id, file, version, use case), every agent the
     emulator mocks or that declares no recordings (model, the package's pin, `mock`, `on_missing`,
     `no_recordings`, and the map ids it plays: `<recipe>/<block>`, or `intake.refinement` for an intent
     recogniser), and the package (name, version).
   - Sources: the sample requests.
   - Cast: who plays which gates, read from `trials/cast.yaml`.
   - Stand-ins: every system a story's `writes` probe (or `expect.outcome.writes`) names, with the files that name
     it. For Acme that is `tracker`, from r01. T0i makes stand-ins record writes.
   - Clock: `virtual`, `start` 2015-01-01T00:00:00Z (`VirtualClock.epoch`), and `today` from the register profile's
     `eval_reference_date` (Acme: 2026-12-03, acme-lab's own reference date). Without a profile, `today` is null,
     which means the real date.
   - Invariants: I1–I7 all on. I4 is listed although it runs only from T0i.
9. **No `records` stand-in for Acme yet.** The plan's M1 content names "tracker and records". Nothing in Acme names
   a records system today, so pull does not invent one. It arrives when T0i or T2h adds the writes.
10. **The rig is JSON in `.yaml` (D69), in a fixed key order,** so the Swift pull and the Python exporter write the
    same bytes. Optional keys appear only when set, except `pin`, `clock.start` and `clock.today`, which are written
    as `null` so a missing pin reads as missing.
11. **The runner reads only `clock` and `invariants`.** Places, sources, stand-ins and cast bindings are for the
    workbench (T2b), X11/X12 (T2d) and `--check`. Switching an invariant off removes it from the run's rules. Nothing
    in Acme switches one off.
12. **`today` is held for the run.** It is a calendar date. People's virtual hours do not move it. A rig with
    `clock.mode: wall` reads and checks, but a Trials run stays on the virtual clock for now: all-mock must be
    deterministic (D76). Wall time for people is a real-mode question (T7).
13. **`roof trials rig --pull` refuses on a read-only project and on the old `scenarios/` layout.** `--dry-run`
    prints the file instead. `--check` compares the decoded rig with a fresh pull and also the bytes: formatting-only
    drift is named as such.
14. **The CLI is in its own file** (`RigCLI.swift`, an extension like `RehearseCLI`). That keeps the edit to
    `TrialsCLI.swift` at two lines, since lane C works near it.
15. **`rig.layout.json` is not written.** Positions belong to the workbench (T2b). The existing `layout` schema
    already covers `trials/*.layout.json`.

## Results

| Check | Result |
|---|---|
| `oneroof-trials run --project references/acme-2015 --mode mock` | 14/14, 0 failed, 0 changed, 0 skipped, exit 0 |
| `oneroof-check references/acme-2015` / `oneroof-trials check` | clean, 0 warnings (X5 LAB-2646 gone) |
| `oneroof-trials rig --check --project references/acme-2015` | matches the project, exit 0 |
| `tools/export-reference.py` into a scratch folder | byte-identical to `references/acme-2015` (`diff -r`, baselines aside) |
| `RigTests` · `I5StrictTests` · `WarrantContentKeyTests` | 8 · 6 · 4 tests, 0 failures |
| Full package (`app/Vendor` linked to the main checkout's GhosttyKit and RoofVT, `--manifest-cache none`, under the shared build lock) | `swift build` clean; `swift test` **2,039 tests, 0 failures, 3 skipped** (the three print-only smoke tests) |
| Tests changed for the new behaviour | `InvariantTests` (misses pass in mixed, or when declared, in all-mock), `CrossPlaceCheckTests` (no Acme warning; the warning path tested on a request-keyed copy), `TrialsCLITests` (the "changed" story declares its reader gaps), `ScenarioBaselineTests` (finds r01's row by docket), `IntakeAgentsBuildTests` (the model compare labels a docket row by its docket), `TrialsLayoutTests` (after migrate, `rig --pull` writes the reference's rig) |
| `tests/run.sh` | not run in this lane: the auto-mode classifier refused the command. Run it before landing |

## Open issues

1. **The warrant writer's facts and the lab's facts differ** (choice 1). The emulator's fallback template is not the
   lab's warrant for the same docket. If fidelity per slot (T5e) needs it, port the lab's version labels
   (`meta.old.version_id`) and the projects list into `DocketFlow.facts`, without the Acme-specific wording.
2. **Request-keyed recordings elsewhere.** A project whose recordings are still request-keyed (`input_ref.request`)
   keeps the X5 warning, and in Trials it now gets the template, which I5 strict fails. Trials no longer tags cases.
   New-system projects write no request-keyed rows today; if one ever does, rekey it by content or declare the gap.
3. **Lane B (write blocks get a file form) and T0i stand-ins:** when recipes gain write blocks with a `system`,
   `Rig.pull` and `rig_json` should add those systems to `stand_ins` (`named_by` the recipe file). This is a small
   addition in both places, left out because lane B is still changing that format.
4. **X11/X12 (T2d)** should read `places.recipes` and `stand_ins` from the rig. `roof trials rig --check` already
   names drifted places.
5. **README status row** for these phases is not added (lane C may edit the same table). Add it when landing.
6. **Commits:** the three items share files (`CaseRun.swift`, `ScenarioRunner.swift`, `reference_scenarios.py`,
   `MANIFEST.yaml`), so the code is one commit that lists all three keys, and these notes are a second commit.
