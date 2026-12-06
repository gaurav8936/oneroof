# One Roof's functional test suite

**Status:** SPEC + BUILD (2026-12-04) · **Project:** LAB-ONEROOF-TESTS · **Asked by the owner:** "a comprehensive test
suite … a project of its own … all the different categories of tests … part of the deployment process … functional
tests, especially as we get through these advanced features around emulators", results published as a page.

> **One line:** one command, `app/scripts/oneroof-test --suite suite`, runs every functional category of One Roof (not
> performance), writes `results.json` and a report page, and runs in every release's gate next to the journeys, so a
> release cannot ship with a broken studio, emulator, recipe or package.

## 1. What exists (before this project)

| Asset | What | Where it runs |
|---|---|---|
| 1,537 XCTests in 160 classes | pure logic in OneRoofCore | CI (Woodpecker `test`, `test-mac`) on every PR |
| 18 journeys, ~345 checks | the app driven through its in-app self-test: windows, sessions, Focus, resize, Needs you, catalog | the release gate (`oneroof-test --suite functional`) |
| perf | gestures and budgets, A/B with the previous release | the release gate (`--suite perf`), relaxed and documented |
| release-check | no workspace names, no tracker data, no secrets, bundled content | the release build |
| install verify | 7 checks that the release is downloadable everywhere and running on the Mac | after release |

Gaps: nothing exercises the **studio places on the emulator** end to end, nothing checks every place **renders** in both
looks, the emulator's **scenarios** (each sample request's decision, traces, exams, D18) are only partly covered, and
there is **no single report** across categories.

## 2. Categories

Every test belongs to one category; the report counts per category.

| # | Category | What it proves | How |
|---|---|---|---|
| C1 | **Core logic** | the pure logic (sessions, board, stickers, rail, layout, loops, evals, Linear, captions …) | `swift test`, classes not in C2–C5 |
| C2 | **Studio logic** | capabilities and evidence, intake contract, exams and intervals, package checks, promotion (D18), training, projects, New system | `swift test`: Studio*, IntakeContract*, Exam*, Promotion*, SystemProject*, NewSystem*, Reference* |
| C3 | **Emulator** | the engine matches the labs (conformance fixtures), serves the endpoint contract, slots refuse what they must | `swift test`: Emulator* |
| C4 | **Emulator scenarios** (new) | every Acme 2015 sample request ends with its expected decision; routed cases run their crew; every trace step is labelled real or mock with who decided; exams run with `mode: emulator (mock)` and never open the gate; recordings never invent; reset clears state; a copied project runs the same | `swift test`: EmulatorScenarioTests |
| C5 | **Recipes and Factory** | recipe v2 parse, validate, transitions decided by code, gates, v1 equivalence, verdicts, handoffs, fan-out, discard | `swift test`: Recipe*, Factory*, AgentRecipe* |
| C6 | **Journeys** | the app, driven: windows, sessions, Focus, resize, Needs you, catalog (the existing 18 journeys) | `oneroof-test --suite functional` |
| C7 | **Places render** (new) | each of the 15 places opens in the V2 window in daylight and midnight, the capture is not blank, and the studio places show their stage question with the emulator as the target | self-test captures, image and text checks |
| C8 | **Package** (new) | the bundle carries the reference (manifest valid, public/synthetic only, under 10 MB), the version matches, release-check passes, no product or workspace names in the executables | `tools/release-check.sh`, manifest check on the bundle |

Performance is deliberately **not** a category here: it stays in the gate's perf suite, relaxed and documented.

## 3. The runner

`app/scripts/test/suite.py` (called by `oneroof-test --suite suite`):

1. **C1–C5:** `swift test` once (or reuses a given log), parses every `Test Case '-[Class test]' passed|failed`, files
   each class under its category by name, keeps the failure messages.
2. **C6:** reads the functional suite's results when it ran in the same `oneroof-test` call (otherwise marked "not run
   here" with the reason).
3. **C7:** captures each place with the self-test (`ONEROOF_SELFTEST_UI2=1`, place, look) on the given app, checks the
   image exists, is not one colour, and for the studio places that the window text carries the place's question.
4. **C8:** runs `tools/release-check.sh` on the bundle and the reference manifest check.
5. Writes `results.json` (per category: passed, failed, skipped, the failures with their messages, the time) and
   `report.html` (one page: the verdict, a row per category, every failure, how to run it again) to the out folder.

Exit 0 when every category passes; 1 on any failure. A category that cannot run on this machine (no bundle, no Xcode) is
reported as "not run" with the reason and fails the gate, never silently passes.

## 4. In the release process

- The gate (`_common/scripts/release/oneroof-release-fast.sh`) runs `--suite functional,suite,perf` instead of
  `functional,perf`: functional failures stop the release; perf stays relaxed and documented (owner, 2026-12-03).
- The report goes with the release record: `scratchpad/test-runs/<version>-gate-…/suite/report.html`, and is published
  as a page after the run.
- CI keeps running C1–C5 on every PR (unchanged).

## 5. Publishing results

Each full run's `report.html` is published as a private page and opened. Later: a Results tab in One Roof (Trace or
Evals) reading `results.json` (tracked as a follow-up; the owner said offline publication is fine for now).

## 6. Done when

- `oneroof-test --suite suite` runs all eight categories on the 2.0.16 build and writes the report.
- C4 and C7 exist and pass on 2.0.16 (or their failures are filed as defects).
- The release gate runs the suite.
- The first report is published and opened.
