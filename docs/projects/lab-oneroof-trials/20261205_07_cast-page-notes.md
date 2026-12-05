# Trials T2g the Cast page, and the T1 follow-ups: notes for review

**Status:** built in worktree `lab-oneroof-trials-t2g-cast-page` (branch `wt/lab-oneroof-trials/t2g-cast-page`), not landed · **Date:** 2026-12-05 · **Workstream:** LAB-ONEROOF-TRIALS (T2g: LAB-2709 · T1 follow-ups: LAB-2739)

> **One line:** Trials › Cast is built. It shows one card per person in `trials/cast.yaml`, with names and role cards
> from `team.yaml`. Rules are rows you can drag, where order means first match. Pickers come from the gate's declared
> answers and the case's fields, and timing shows on the virtual clock. Each person has a mode: Script, Pause and ask me,
> or Record my answers. A gap callout reads coverage from the latest stored run, and saving goes through a codec that
> keeps key order. Stored runs are pruned to the newest 50 plus the runs baselines came from. In Failure replayed, the
> actual path turns red after the divergence, and Open in Intake selects the block.

## What was built

| Piece | Where |
|---|---|
| `CastMode` (script · pause · record), `CastQuestion`, `CastAsker`, `CastGate` (gates merged across recipes: answers, shows, timeout), `CastField` | `app/Sources/OneRoofCore/Trials/CastEditing.swift` (new) |
| `CastDocument`: reads `trials/cast.yaml` and writes it back with the header comment, key order (who, plays, mode, answers_after, rules, no_match, note, then unknown keys), one flow map per rule, and unknown keys kept. Acme round-trips byte for byte. A reference is refused. Also holds `record(_:answer:)` | same file |
| `CastCoverage`: which rule answered which stored scenario, who appears where, and the gaps (rule no scenario uses · answer no rule gives · gate nobody plays) | same file |
| `mode:` on a cast person (parsed, schema enum) | `CastRules.swift` (+12 lines), `Resources/schemas/cast.schema.json` |
| Runner: a person in pause or record mode asks `ScenarioRunner.asker`. With no asker (CLI, CI) the scenario fails with `CastMode.refusal`. Each answer now records `by` (script · cast · owner) and, for the cast, `rule` and `rule_when` | `ScenarioRunner.swift` (+30 lines, all inside `answerGates` plus one property and one call argument) |
| Pruning stored runs (LAB-2739) | `Trials/RunStorePrune.swift` (new), 1 line in `RunStore.store` |
| The page model: draft, undo, revert, save, moves, pickers, timing, re-run offer, paused run, recording | `OneRoofWorkbench/Trials/CastPageModel.swift` (new) |
| The page: team and case-field palette, cards with draggable rule rows and a drop row, gap callouts, inspector (facts, virtual clock, who answers, rule editor, why scripted), run bar (gaps, Run with pauses, Save the cast) | `OneRoofWorkbench/Trials/CastPage.swift` (new) |
| Place: the Cast tab is built, Build opens its first built tab, `runAll(cast:asker:done:)`, the cast model made when the tab opens | `TrialsPlaceModel.swift`, `TrialsPlaceView.swift` |
| F4 overlay option `redAfterDivergence` (off by default) and `hopsBeforeDivergence`. The wires layer draws later hops in the error ring colour only when the option is on | `Overlays/RehearseOverlayModel.swift` (+9), `Overlays/RehearseOverlayViews.swift` (+3) |
| Open in Intake selects the block: `TrialsOpenRequest.intent` and `useCase`, and F5's `IntakeBuildModel.focus(step:intent:useCase:)`, called by the app host | `TrialsPlaceModel.swift`, `Build/IntakeBuildModel.swift` (+22), `OneRoof/UI/V2/V2Trials.swift` (+2) |
| Tests | `Tests/OneRoofWorkbenchTests/CastPageTests.swift` (12, new); `TrialsPlaceViewTests` updated (Cast built, Build opens Cast, the open request carries intent and use case) |

The Acme reference was not changed, and nor were `tools/reference_scenarios.py` or the exporter.

## Proof

- **CastPageTests** (12 tests, 0 failures):
  - **Reorder changes the outcome:** VP Asset gets a second rule, `always → reject`. Below `always → approve` it never
    answers, and r02 passes. Dragged to the top, r02 is answered `reject` and no longer passes, with a different
    outcome. The page then offers "Re-run the 1 trial VP Asset Management … appears in". Undo restores the order.
  - **The re-run offer** stores run #2 (`only r02…`, trigger "… (not saved)") with the draft rules, and the page reads
    coverage from it.
  - **Pause and ask me fails in the CLI with its reason:** the copy is saved with `mode: pause` for VP Asset, and
    `roof trials run` returns non-zero at 13/14. r02's line reads: "cast: rev-acme-vp-asset is set to Pause and ask me
    at review, and a run outside the app never pauses, so this scenario fails. Answer it in Trials › Cast, or set
    rev-acme-vp-asset to Script." A runner without an asker gives the same finding.
  - **A paused run in the app waits for the owner.** The run stops at review. The question carries the gate's declared
    answers (`approve, correct, reject, escalate, none`) and the case fields, with `warrant.citations` first. The owner
    answers approve, run #2 stores `by: owner`, and no rule is written.
  - **Record turns answers into rules:** Director, Compliance is set to Record, and the paused run asks at r03 and
    r12. The two answers become two rules above the old one: `warrant.citations = 5`, `warrant.citations = 7`,
    `always`. Saved and set back to Script, the CLI passes r03 and r12 on the recorded rules. Recording the same answer
    again changes nothing; a different answer replaces the recorded rule.
  - **The gap callout matches a hand count on Acme** (below).
  - **Saving:** Acme's `cast.yaml` parses and writes back byte-identical. The reference refuses to save ("read-only
    reference: make your own copy") and stays untouched. A copy's edit changes only General Counsel's lines: one added
    (`answers_after: 2h`) and one changed (`>= 2`), with the header kept. The saved file reads back through `Cast.load`
    with no problems.
  - **Timing:** "answers after 2 h (clock fast-forwards)". The gate reminds at +72h, and then Director, Regulatory
    Affairs takes the case at +144h (the root reviewer, as T0h decided for General Counsel). At 96h the person is
    "reminded first". "two hours" is refused.
  - **Pickers:** the answers are the gate's own, plus `none`. Fields come from the person's reads, then the stored
    cases' gate fields and run-state outputs; long text is left out.
  - **Pruning:** six stored runs. r03's baseline is re-accepted just after run #2, so `baselineRuns = [2]`, and
    `prune(keep: 3)` removes #1 and #3, leaving #2, #4, #5 and #6. The default keep is 50, and
    `ONEROOF_TRIAL_RUNS_KEEP` overrides it.
  - **Red after the divergence, and Open in Intake:** in the replay of r03 (threshold lowered), the overlay has
    `redAfterDivergence`. Two wires before the recogniser stay green and the rest are red. A plain `RehearseOverlayModel`
    has the option off, with `hopsBeforeDivergence == nil`, so Rehearse looks as before. The open request names
    `reg_change_assess` (the near miss) and `regulatory_dockets`. `IntakeBuildModel.focus` selects the card on the
    Contract board, the lane for `intake.decision`, and the Input gate tab for `intake.input_gate`.
- **Gap hand count on Acme** (run #1, all 14 scenarios). Counted independently with a short Python pass over the stored
  run JSON and the cast file:
  - 13 rules in all. The cast answered with 6 of them: VP Asset (r02), Director, Compliance (r03, r12), CISO then
    Director, Regulatory Affairs (r04), AP (r05) and Procurement (r06).
  - r01 and the deputy story script their own people.
  - **7 rules are used by no scenario:** General Counsel's two, and the single rule each of VP Rates, VP Operations,
    Environment, Controller and CRO.
  - No declared answer lacks a rule, and nobody is missing from `review`.
  - The page shows exactly these 7 gaps. This is the handoff's own example, "No scenario uses General Counsel →
    reject", on real files.
- **Snapshots** (light and dark), in `app/build/test-artifacts/trials/` (gitignored):
  - `trials-4-cast-{light,dark}.png`. Compared by eye with `04_cast.png`: the place header with Cast selected, the file
    line with its counts, two columns of cards (person glyph, name, role · plays · in n scenarios), rule rows with
    coloured answer pills (send back is amber, escalate blue), the dashed "+ drop a rule" row, the ⏱ timing line, the
    gap cards with "Draft a scenario ›", and the inspector. The inspector shows Plays, Reads, Rules, "If no rule
    matches: fail the scenario" in red, Timing, Who answers, and the Why scripted box. The run bar at the bottom is
    dark amber with the gap count, Run with pauses and Save the cast.
  - `trials-3-failure-replayed-red-{light,dark}.png`: the replay with the path red after the recogniser.
- **Full package and Acme run:** see Final counts below.

## Choices made (recorded, not asked)

1. **The mode is stored as `mode: script | pause | record`** on the person; absent means script. It is written only
   when not script, so existing files do not change.
2. **Pause and Record both stop the run.** Record also writes the answer as a rule. Without an asker (the CLI, CI, and
   the Overview's Run all) the scenario fails with the reason. Runs that pause start from the Cast page ("Run with
   pauses", or in code `runPaused`). They run one scenario at a time, and their default set is the scenarios those
   people appear in.
3. **A scenario's own `people:` still beats the cast** (D47). A pause-mode person who is scripted in a story is not
   asked.
4. **What a recorded rule matches:** `when` uses the fields the person's rules already read, at the case's values. If
   the rules read nothing, it uses the first field the gate shows (lists by their count, e.g.
   `warrant.citations = 5`). Recorded rules go above the existing ones in the order they were recorded, and are marked
   `recorded: true`. A rule recorded again with the same `when` replaces the earlier one.
5. **Coverage keys a rule by its condition and answer**, not its index, so dragging rules does not lose their counts.
   Runs now store `rule` and `rule_when` with every cast answer. For runs stored before this change, the first answer's
   rule is worked out again from the case.
6. **Gap kinds:** a rule no stored scenario used; a declared gate answer no rule of the gate's players gives; a gate
   nobody plays. Unused-rule gaps need a stored run. The other two do not.
7. **Case fields offered:** what the gate `shows` (a map's scalar keys one level down, lists by their count), then
   run-state outputs, then `use_case`, `recipe`, `review.escalated`, `review.queue` and `intake.decision`. Text longer
   than 40 characters is skipped.
8. **Matcher input:** a number, `true`/`false`, an operator (`>= 1`), `a, b` (one of), `present` / `absent`, else
   text.
9. **Timing:** `answers_after` for the person, and optionally per rule. Reminder and deputy come from the gate's
   `timeout` (`72h, remind` → reminder at +72h, deputy at +144h, per T0h). The deputy is `team.yaml` `escalates_to`,
   else the root reviewer. Both are shown, not edited here: they belong to the recipe and the team registry.
10. **The left palette** lists the team and the case fields, not the handoff's shared BLOCKS palette (Inputs ·
    Expectations · Steps), which belongs to Scenarios (T2). Tapping a team person adds them; tapping a field adds a
    rule on it. "Import from Intake approvals" is left out.
11. **Drag and drop:** a rule row drags onto another row (insert there) or onto the drop row (end). Dropped on another
    person's card, it is copied. Each row also has VoiceOver Move up / Move down, and the inspector has ↑ ↓ buttons.
12. **The re-run offer** appears after any change to a person. It runs the scenarios that person appears in (latest
    stored run, plus stories that script them) with the draft rules, and stores the run with "(not saved)" in its
    trigger when the draft is unsaved.
13. **Build opens its first built tab:** Cast, while Rig and Scenarios are still to come. It reverts to Rig by itself
    once Rig is built.
14. **Pruning:** the newest 50 runs per project, plus each run a current baseline was accepted from. Baselines do not
    name a run, so "accepted from" means the newest run stored at or before `accepted_at` whose outcome for that
    scenario equals the baseline. Pruning runs after every store. `ONEROOF_TRIAL_RUNS_KEEP` overrides 50.
15. **Red after the divergence:** wires from the divergent step on are drawn in the error ring colour. The chips keep
    F4's colour.
16. **Open in Intake picks** the scored intent nearest the threshold (the near miss) for recogniser steps, and the
    case's use-case lane for decision, allow-list, refused and person steps. The input gate opens the Input gate tab.
17. **"Send back"** is the page's label for `correct` (the handoff's wording); the file keeps `correct`.

## Open issues

- **Overview's Run all does not pause** for a person in pause or record mode. It fails them, as the CLI does. Wiring
  Run all to the Cast page's asker is a small follow-up if the owner wants it.
- **Lane A's `ScenarioRunner.swift`** touches different lines (rig, I5). Mine are inside `answerGates`, one property
  and the call argument. Expect no conflict, or a trivial one.
- **The handoff's four people** (General Counsel, compliance desk, deputy GC, owner away) are TR-21 content (Acme M1).
  The page shows Acme's 12 real people. Nothing was added to the reference.
- **"Draft a scenario ›"** from a gap is shown greyed. Drafting comes with Coverage (T5).
- **The person-level "answers after" picker** sits in the rule editor, so it shows only when a rule is selected.
- **Reminders and deputy are read-only here.** Per-gate `reminders: n` or a named `deputy:` is a recipe-format change
  (T0h open issue 2).
- **The app was not launched** (house rule). The app target builds, and the page is covered by workbench snapshot
  tests.

## Final counts
- **Full package** (`app/Vendor` linked to the main checkout's GhosttyKit and RoofVT, `--manifest-cache none`, under the
  shared build lock, `-j 2`): `swift build` is clean; `swift test` gives **2,067 tests, 0 failures, 3 skipped** (the
  same three print-only smoke tests).
- **New tests:** `CastPageTests` 12. `TrialsPlaceViewTests` 3, updated.
- **`oneroof-trials run --project references/acme-2015 --mode mock`:** **14/14 · 0 failed · 0 changed · 0 skipped**,
  0.42 s, exit 0. `oneroof-trials check` is clean apart from the known recordings notes.
- **Snapshots:** `trials-4-cast-{light,dark}.png` and `trials-3-failure-replayed-red-{light,dark}.png` in
  `app/build/test-artifacts/trials/`. The replay snapshot stands on the divergence step, so only the hops up to the
  recogniser have fired. The red shows once you step past it; `testTheReplayTurnsRedAfterTheDivergence…` checks this
  at the end of the run.
