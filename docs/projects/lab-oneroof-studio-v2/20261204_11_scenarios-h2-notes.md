# Scenarios H2: command line, outputs, baselines, CI (working notes)

**Status:** H2 built in worktree `lab-oneroof-studio-scenarios-h2` (not landed) · **Date:** 2026-12-04 ·
**Workstream:** LAB-ONEROOF-STUDIO · H2a–H2d = LAB-2550–LAB-2553, plus LAB-2645 and LAB-2580 (SCN-T3)

> **One line:** `oneroof-scenarios` (and `roof scenarios`) runs the Acme 2015 suite headless, 12/12 in about half a
> second, writes JSON, JUnit and a Factory verdict, and compares every outcome with an accepted baseline in
> `scenarios/.baseline/`; Woodpecker `test-mac` runs it, and suite C4 shows "Acme 2015 scenarios 12/12".

## What was built

| Piece | Where |
|---|---|
| The runner as a library (arguments, commands, exit codes, budget, printing) | `app/Sources/OneRoofCore/Scenarios/ScenariosCLI.swift` |
| The executable (forwards to `ScenariosCLI`) | `app/Sources/oneroof-scenarios/main.swift`, product `oneroof-scenarios` in `Package.swift` |
| `--json`, `--junit`, `--verdict` | `app/Sources/OneRoofCore/Scenarios/ScenarioReport.swift` |
| Baselines, the outcome diff, *changed* | `app/Sources/OneRoofCore/Scenarios/Baselines.swift`; `ScenarioResult.changed`, `ScenarioRun.baseline`/`baselineDiff` in `ScenarioRunner.swift` |
| `roof scenarios <command>` | `bin/roof` (forwards; `tests/run.sh` checks the exit code and arguments pass through) |
| Seeded baselines, 12 | `references/acme-2015/scenarios/.baseline/<id>.json` |
| CI step | `.woodpecker/test-mac.yaml` step `scenarios` |
| C4 reads the JSON | `app/scripts/test/suite.py` (`--scenarios FILE`, or it runs the CLI) |
| r05 reader recording (LAB-2645) | `references/acme-2015/data/recordings/fast-reader.jsonl` (+10 rows), `tools/reference_document_capture.py`, `tools/reference-captures/doc_inv-copperleaf-0001.json`, `tools/export-reference.py` |
| Empty recordings declared (LAB-2580) | `references/acme-2015/agents/{intent-refiner,judge}.yaml` `emulator.no_recordings`, and the export |

Commands: `run` and `accept` work. `check` (H3), `impact` (H6), `draft` (H5/H7), `estimate` (H7), `--mode mixed|real`
(H7), `--target <URL>` (H8), `--slots` (H7) and `--runs N>1` (H7) print "not yet" with the phase and exit 2. They never
run something else in their place.

## Proof

- `swift run oneroof-scenarios run --project ../references/acme-2015 --mode mock` (from `app/`): **12/12, exit 0**, about 0.4–0.5 s.
- A copy of the reference with r01's warrant-writer recording changed by one word: `r01-go166-rule-change: changed:
  warrant text changed (979b448e → a6af56de)`, **exit 1**, verdict `VERDICT: FAIL` with that line. `accept
  r01-go166-rule-change --note "…"` writes only that baseline (the diff shows the new `warrant_hash`, note and date),
  and the next run is **12/12, exit 0**. The same is a unit test (`ScenarioBaselineTests`).
- Exit codes tested in `ScenariosCLITests`: 0 (the suite), 1 (a flipped expectation, a changed outcome, a scenario file
  that will not load, an unreadable baseline), 2 (ten usage errors and nine "not yet" cases), 3 (over a seconds budget,
  from the command line and from `scenarios/suite.yaml`).
- `Verdict.parse` reads the verdict file in the pass, fail, changed and over-budget cases. JUnit parses as XML with the
  right counts; a change is `<failure type="changed">` with the diff in its body.
- **Full package** (app, `roofd`, `oneroof-scenarios`, with `app/Vendor` linked to the main checkout's frameworks):
  `swift build` clean; `swift test` **1,635 tests, 0 failures, 3 skipped** (the three print-only smoke tests that skip
  by design: `LoopSplitTests.test_proofOnACopyOfARealLoop`, `LoopsV7RealDataSmoke.testPrintRealRows`,
  `ResourceNumbersTests.testPrintThisMac`). New: `ScenariosCLITests` 10, `ScenarioBaselineTests` 7. `tests/run.sh`
  77 passed, 0 failed.
- One existing test needed a change: `EmulatorScenarioTests.testModelStepsAreRecordingsNeverInventions` listed the
  step modes it accepts, and the r05 recording reaches one no sample reached before: the strong reader `skipped` ("no
  field needs a second read", `CaseRun`). A skipped step is now allowed only when its result is `skipped` too.
- `suite.py --scenarios <json>` puts "Acme 2015 scenarios 12/12" in C4's note, one test row per scenario; on a changed
  run it shows "Acme 2015 scenarios 11/12 (1 changed)" and fails C4 with the line.

## Decisions taken (recorded, not asked)

1. **The CLI lives in OneRoofCore** (`ScenariosCLI`); `main.swift` is one line. Tests call exactly the code CI runs,
   with the output, the current folder and the clock passed in.
2. **Exit codes.** 0 = every scenario passed or was skipped, and every file loaded. 1 = a fail, a change, a file that
   would not load (scenario or baseline). 2 = usage, environment, or a "not yet". 3 = over budget, and **3 wins over 1**:
   a stopped suite is not a finished one. **Skipped does not fail** the exit code (it is listed in the JSON and the
   JUnit); the design's skipped "counts as not passed" is honoured by the summary (`11/12` when one is skipped).
3. **Budget.** `--budget-usd` / `--budget-seconds`, else `scenarios/suite.yaml` `budget.<mode>`. With a budget the
   scenarios run one after another so the meter can stop between two; the scenario that crossed the line counts, the rest
   are skipped "over budget: the suite stopped". Spending exactly the budget is not over. Without a budget they run in
   parallel as before.
4. **Baseline file** = the design's `Baseline` (§ 22.13): `{outcome: NormalisedOutcome, accepted_at, accepted_by, note,
   project_hash}`, pretty, sorted keys, final newline. `project_hash` is information only (never compared). Its folder
   starts with a dot, so `SystemProject.load` and the manifest checks skip it: no manifest entries, no hash churn.
5. **No baseline yet** = judged on expectations alone; the run passes, the JSON says `baseline: none`, and the console
   lists those scenarios. **A failed or skipped run is not compared** (a failure says more than a change).
6. **Accept.** `accept ID… | --all --note "why" [--by NAME]`. The note is required (blank refused). A failed or changed
   run against its *expectations* is refused (exit 1, nothing written): accepting never edits an expectation. A skipped
   scenario is refused when named, and passed over with `--all`. An unchanged outcome keeps the file as it is (no date
   churn). A read-only project (a reference opened from the app bundle) is refused. `--by` defaults to
   `roof scenarios accept`, never the user name: the files are in a public repo and `release-check` scans for names.
7. **Outcome diff order** is the order the case met things: intake (decision, intents, use case, recipe, reason), then
   the steps in order (block, result, mode, decided_by; "no longer runs" / "new step"), then where it ended (state, end,
   review queue / reviewer / escalated), citations, the warrant hash (8 hex each side), dollars. Line one is the first
   divergence, used in the console, the verdict and the JUnit message.
8. **`--changed PATH…`** runs every selected scenario and says so in `notes` (impact is H6). The design allows "all"
   under 200 scenarios.
9. **`--only`** matches ids and tags, comma-separated; a word that matches nothing is a usage error (exit 2), so a typo
   never passes an empty suite.
10. **`--runs N`**: 1 is accepted; more is "not yet" (it is a real-mode setting, H7). `--token-env` is accepted and
    unused (it pairs with a URL target).
11. **Verdict** lists fails, changes, unloadable files and the budget stop. Skipped scenarios are not reasons. After the
    reasons comes a blank line and the summary (not a `- ` line, so `Verdict.parse` ignores it).
12. **JUnit**: one suite named `<project name> scenarios (<mode>, <target>)`, `classname` `scenarios.<project id>`; fail
    → `failure type="fail"` with every failed expectation and rule; changed → `failure type="changed"` with the diff;
    skipped → `<skipped>`; an unloadable file → its own test case with `<error type="load">`.
13. **`roof scenarios`** runs `ONEROOF_SCENARIOS_BIN`, else the newer of `app/.build/{release,debug}/oneroof-scenarios`,
    else `swift run --package-path app oneroof-scenarios`. It does not bundle the executable into the app (open issue 3).
14. **Woodpecker step** `scenarios` depends on `swift` (reuses its build, avoids two SwiftPM builds fighting over
    `.build`) and runs on success *or* failure of `swift`, so a red unit run still shows which stories broke. Its
    outputs go to the workspace root (`scenarios-junit.xml`, `scenarios.json`, `scenarios.verdict`).
15. **suite.py C4** keeps its unit-test classes and adds one row per scenario (`cls: scenarios`); its note gains the
    summary. Without `--scenarios` it runs the CLI itself after `swift test` (cheap: the build is warm).
16. **LAB-2645 (r05 recording): derived, not invented.** The reference's reader recordings are Document Lab's answers in
    stub mode, which acme-lab captured for four documents. `tools/reference_document_capture.py` runs the same Document
    Lab pipeline in the same mode on the same bytes (`sha256 bf9503d3…`), and **first re-captures two documents acme-lab
    did capture** (adv-inject-inv-0001, ctr-msa-0001): its rows equal the reference's existing rows exactly (10/10, 12/12)
    or it refuses. The trimmed capture sits in `tools/reference-captures/`, and `export-reference.py` reads it when
    acme-lab has none, so a fresh export keeps the rows. Result: r05's reader answers from its recording (10 fields,
    `ok`), the prover and rules pass, the strong reader is skipped, and the case waits in `ap`, **not escalated**: the
    lab's golden case for r05 (`conformance/cases.json`) exactly. The manifest source line says where the rows came from.
17. **LAB-2580 (SCN-T3): declared, not filled.** The lab ran with the intent refiner and the judge off, so there is
    nothing faithful to record. Each agent file now says so in `emulator.no_recordings` (a sentence), beside its existing
    `on_missing`; the export writes the same. X5 (H3) should treat a role with `no_recordings` as a declared gap, not a
    hole. The issue's done-when ("X5 green with `llm_refinement` on") waits for X5.
18. **`export-reference.py` keeps `scenarios/.baseline/`** across its `rmtree`: accepted baselines are decisions people
    made, not export output.

## Open issues

1. **Woodpecker's JUnit view is unverified.** The step writes `scenarios-junit.xml`; whether ci.zibajoon.com shows it
   as a test report was not checked (no push, no pipeline run from this lane). The console output and the exit code
   gate the step either way.
2. **The first CI run of the step** has not happened (never pushed). It needs the darwin agent and runs after `swift`.
3. **`oneroof-scenarios` is not in the app bundle.** `roof scenarios` from an installed One Roof without a checkout
   falls back to `swift run`. Add it to `bundle.sh` (and `release-check`) when the place (H4) needs it.
4. **Baselines are outcome-level until H1** lands wires and rounds. When H1 adds fields to `NormalisedOutcome`, every
   baseline reads as *changed* once: H1 should re-accept the suite (`roof scenarios accept --all --note "H1: wires and
   rounds join the outcome"`) in the same change. Adding optional fields decodes old files fine.
5. **H1 and this lane both edit `ScenarioRunner.swift`** (here: the `changed` case and two stored properties with
   defaults). The rebase in `wt-land.sh` should be small; whoever lands second resolves it in their worktree.
6. **`skipped` and the exit code.** Today a skip never fails the run. If Ship (H8) needs "skipped counts as not passed"
   to block, that belongs in the Ship gate, not the CLI exit code (recorded so the choice is visible).
7. **`suite.py --skip`** quirk (unchanged): skipping C1 marks C1–C5 "skipped on request", while C4's scenarios still
   run unless `c4` is in the list; the note then reads "skipped on request · Acme 2015 scenarios 12/12".
8. LAB-2580's done-when needs X5 (H3). LAB-2645 is done; the H0 note's finding 3 is resolved.
9. `doc-check.sh` flags this file "not in a docs tier" only because it sits under `.worktrees/`; it lands in
   `docs/projects/`, a tier.

## Rebase onto F0a format v3 (75e1edb)

- `export-reference.py`, the two agent files and `MANIFEST.yaml` were taken from F0a, then H2's changes re-applied on
  F0a's structure: the capture fallback, the fast-reader source line, keeping `scenarios/.baseline`, and
  `none=`/`emulator.no_recordings` in `reference_agents()`. The agent files and manifest were regenerated with
  `--recipes-only` (the recipes and the other 14 agents came out byte-identical to F0a's; a second run changes nothing).
- **A full export** (`tools/export-reference.py --out <scratch>`, the labs run) now reproduces the committed reference
  byte for byte, `scenarios/.baseline` included. It surfaced two gaps, both fixed: `REFERENCE.md` still counted 25
  fast-reader rows (35), and the export's "every file is in the manifest" check failed on the kept baselines (it now
  skips hidden files, like `SystemProjectChecks.allFiles`).
- F0a moved no outcome: 12/12 against the seeded baselines, so nothing was re-accepted.
- After the rebase: ScenariosCLI 10, ScenarioBaseline 7, ScenarioRunner 6, ScenarioCodec 5, ScenarioDeterminism 1,
  SystemRule 7, EmulatorConformance 11, EmulatorEndpoint 20, EmulatorScenario 9, EmulatorSlots 7, PromotionEmulator 1,
  ReferenceManifest 6, FormatV3 14, RecipeV2 20, GraphRoundTrip 15: 139 tests, 0 failures (154 with the wider
  `SystemProject|Reference` filter).
