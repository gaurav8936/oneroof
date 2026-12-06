# V2 F8 · New system: notes for review

**Status:** built in worktree `lab-oneroof-studio-v2-f8-new-system` (branch `wt/lab-oneroof-studio/v2-f8-new-system`, not landed) ·
**Date:** 2026-12-05 · **Workstream:** LAB-ONEROOF-STUDIO · **Issues:** LAB-2526 (design reference V2 § 11.1, D43)

> **One line:** six plain questions draw a first system graph (labelled with the archetype it chose, a reason on
> every block, ghost blocks for missing answers), and Create project writes a complete system folder that passes
> `oneroof-check`, whose answer-6 draft trials load and are skipped, and whose samples rehearse end to end on the
> emulator's stand-in recordings. It builds on 2.0.16's E8 questionnaire rather than replacing it.

## What was built

| Piece | Where |
|---|---|
| The six questions, the answers, the archetype choice, the drawn graph (blocks, wires, ghosts, reasons, cards) | `app/Sources/OneRoofCore/NewSystemPlan.swift` (`NewSystemQuestion`, `SixAnswers`, `NewSystemArchetype`, `NewSystemLock`, `NewSystemPlan`) |
| Create project | `app/Sources/OneRoofCore/NewSystemCreate.swift` (`NewSystem.create`, `NewSystemCreated`) |
| Headless: `roof new-system --answers F [--plan] [--out DIR]` | `app/Sources/oneroof-new-system/main.swift`, a new executable target in `Package.swift`, a `new-system` case in `bin/roof`, 3 checks in `tests/run.sh` |
| The page (questions left, first draft right, cards, "why this block") | `app/Sources/OneRoofWorkbench/Build/NewSystemViews.swift` (`NewSystemModel`, `NewSystemPage`) |
| App host | `app/Sources/OneRoof/UI/V2/V2NewSystem.swift`: + New › New System… now opens the V2 page; Create project, Start from Acme 2015 instead; the 2.0.16 form stays as "Classic form…" |
| Tests | `OneRoofCoreTests/NewSystemV2Tests` (11), `OneRoofWorkbenchTests/NewSystemViewTests` (5, with snapshots) |

What Create project writes (on top of E8's `NewSystem.draft`, which still runs first: copy, customer words in
`system.yaml`, golden sets emptied, conformance and REFERENCE.md removed):

- `intake/`: intents and use cases trimmed to the archetype's intents plus the restricted floor (`vendor_bank_change`,
  `payment_request`) and `out_of_scope`; routed intents and use cases point at the new recipes; one **lock intent**
  (`lock_<slug>`, decision person, restricted, high risk, in a new restricted use case `locks`) and one
  `never-<slug>` restriction per "never" answer; a **data-class rule** (restriction + `allowed_models.restricted =
  [rules]`) for a "never" about data leaving; `rules.json` trimmed, each lock gets a phrase rule.
- `recipes/`: one per answer pattern, the bytes of `RecipeTypes.file` (F3, format 3).
- `agents/`: only the agents those recipes play plus `intent-refiner`, each with its § 9 type; recordings, eval sets
  and train jobs of dropped agents go.
- `team.yaml` from the people in answer 3, and `data/register/reviewers.json` rebuilt from it (`TeamRegistry.reviewersRegister`), since the engine routes from the register.
- `models.yaml` with only the models named (each keeps its `versions`), pinned in `package/manifest.yaml`.
- `package/manifest.yaml` skeleton: name, `0.1.0`, customer, pins, the exams the kept agents sit, the reference images/env/install as stand-ins.
- `trials/cast.yaml` from the team; `trials/scenarios/draft-rNN.yaml` from answer 6 (below).
- `new-system.json`: the answers, archetypes, recipes, every block's reason, the ghosts and the drafts.
- `system.yaml`: `archetypes`, `purpose`, `data_classes`, `drafted_by`, and `writes` from answer 4.

## Choices made (no QA pause; each is a default the reviewer can flip)

1. **Archetypes = the three system recipe types with stand-in recordings** (Rule change → action, Documents → record,
   Lookup, no model), so every new project rehearses at once. Two answers → judge and the builder types are not offered
   by New system (no recordings for their agents); they stay in the Factory's "Start from a type".
2. **Answer 2 decides the archetype; answer 1 only when answer 2 is empty.** Matching is deterministic whole-word cues
   (no model; app rule § 6). Every archetype a text points at becomes a recipe ("one recipe per answer pattern"):
   the screen's "Does it matter to us, and which duty does it change" gives Rule change → action **and** Lookup (from
   "which duty"). Strongest first; ties in the order rule change, documents, lookup. Nothing matched → Documents →
   record, labelled "GUESSED", with a ghost "decide" block.
3. **Recipe ids are the type ids** (`rule-change-to-action`, `documents-to-record`, `lookup-no-model`); the person
   renames in the Factory. Role names stay the engine kinds so the emulator runs them unchanged.
4. **The contract keeps the reference's intent ids and scoring rules** for the archetype (they are what the stand-in
   samples are scored against); routable use-case descriptions are rewritten from answers 1–3. Data classes per use
   case stay the reference's (public dockets, confidential documents) until the person sets theirs in Intake: forcing
   one class made C2 refuse open-weight models.
5. **Locks:** a "never" that mentions data leaving (restricted data, hosted, cloud, outside, personal data, …) is a
   data-class rule; every other "never" is a restriction card backed by a real lock intent with a phrase rule
   (first content words, e.g. "legal advice"), so the F5 contract board shows it as a lock and a matching request goes
   to a person. The reference's floor restrictions are kept when their intents are kept.
6. **team.yaml:** the first person named is the owning reviewer (register root: covers every category, doc type and
   reason, so every case reaches them); the others are escalation, and the root escalates to the second. The role card
   aliases "the owning reviewer" so the recipe types' review gate resolves. Nobody named → one "Owning reviewer" to
   rename. Timing words ("before anything is written") are split off and kept as the sign-off's "when".
7. **Answer 6 → the first trial set:** one draft per stand-in sample whose intents the new contract keeps (rule desk:
   r01, r02, r03, r12, r10, r11; documents: r04–r11). Each is drafted by F4's path: `Rehearse.rehearse` on a probe
   scenario, then `Rehearse.draft`, so the expectations are what the emulator really did with the recordings. Ghost
   marking is F4's (`ghost: true`, a comment header, tags `[draft, new-system]`, `traces.source: {kind: new-system,
   ref: "answer 6 · data/requests/rNN.json"}`). Ids `draft-rNN`; titles name the reference scenario they stand in for.
   The number in answer 6 ("40 past cases") is shown on the card, not invented into cases. No answer 6 → no drafts and
   a ghost "exam" block.
8. **Answer 4 has no file form for a write block** (F3 open issue), so it goes into `system.yaml` `writes` (what,
   label, where, through outbox, after sign-off, idempotency key) and the black "write" block on the graph.
9. **The page is a window, not a Studio place**: + New › New System… already opened a window in 2.0.16. Header tabs:
   Start a system · Shape language (greyed) · Agent types (F5's gallery) · Recipe types (F3's gallery). "EXAMPLE DATA"
   chip = runs on stand-ins.
10. **The first draft is the system shape** (request → input gate → intent → the recipe's decisive blocks → sign-off
    → write, locks under the intent, exam), not each recipe's full graph; the full recipes open in the Factory.
    Layout is a fixed grid (no Tidy); wires are drawn by a small canvas of their own because `BoardCanvas` only draws
    left-to-right wires (BoardCanvas is reused for the blocks, unchanged).
11. **A headless command** (`oneroof-new-system`, `roof new-system`) was added so the proof runs from scripted answers
    and so CI can make projects; it is the same `NewSystem.create`.
12. **The 2.0.16 form is kept** (Classic form…), and `NewSystemAnswers` / `NewSystem.draft` / `NewSystemTests` are
    unchanged.

## Proof

- **Scripted answers → a project that rehearses a sample end to end:**
  `testANewProjectRehearsesASampleEndToEndOnTheStandInRecordings` (r01 on `rule-change-to-action`: cutter → … →
  router → review, matcher and interpreter `mock`, 0 hosted calls, General Counsel approves, matches).
  CLI: `roof new-system --example --out …` then `oneroof-trials rehearse rule-change-to-action --project … --sample r01`
  → 11 steps, `✓ matches`, exit 0.
- **`oneroof-check` clean:** rule desk "clean, 1 warning" (X5 warrant-writer recordings answer only by request id,
  LAB-2646, the same known warning Acme has); vendor desk (documents), deadline desk (lookup) and a project with no
  answers: clean, 0 warnings. Test: errors 0 and every warning is X5.
- **Drafts load and are skipped; a live draft runs:** `oneroof-trials run --mode mock` → "0/6 · 0 failed · 0 changed ·
  6 skipped"; with `ghost: true` deleted from all six → "6/6 · 0 failed"; documents 8/8, lookup 4/4. Tests:
  `testCreateProjectFromScriptedAnswersIsCleanAndItsDraftTrialsLoadAndAreSkipped`, `testADraftMadeLiveRunsAndPasses`.
- **Acme unchanged:** `oneroof-trials run --project references/acme-2015 --mode mock` → 13/13, 0 failed, 0 changed
  (also `testAcmeIsUnchanged`). No reference file was edited.
- **Full package and suite:** see the final section.

## Snapshots (gitignored, `app/build/test-artifacts/new-system/`, light and dark)

| File | Shows |
|---|---|
| `f8-new-system-screen-{light,dark}.png` | screen 00-4's answers (answer 6 empty): rule change + lookup, two locks, General Counsel, tracker task, ghost exam, red "Answer 6 is empty" card |
| `f8-new-system-why-{light,dark}.png` | all six answered, "does it matter" selected: "WHY THIS BLOCK", agent type Matcher, `agents/matcher.yaml` |
| `f8-new-system-empty-{light,dark}.png` | nothing answered: every ghost, the guessed archetype, the red cards |
| `f8-new-system-documents-{light,dark}.png` | a documents desk: read → prove → strong reader, two locks, AP lead |

Compared with screen 00-4 by eye: same layout, wording and block shapes. Differences: the extra lookup recipe (from
"which duty"), a name/customer row above question 1, the header's trailing pickers as text, and "first trials" drawn
as a finish-shaped block (Trials' probe kind is not a `BlockKind`).

## Open issues

- The lock intents' phrase rules are a first guess (first content words); a "never" phrased as a verb only ("approve
  anything") gives a broad phrase. The F5 board's example lanes are where to tune them.
- Stand-in samples outside the archetype stay in `data/requests` (and in `data/MANIFEST.yaml`, which no longer matches
  the edited files; `checkManifest` is a reference check and not run on projects).
- Rehearse uses the saved files only; the page has no in-window Rehearse button (open the project's recipe in the
  Factory's Rehearse tab, or `roof trials rehearse`).
- New system offers three archetypes; more need stand-in recordings first (Two answers → judge).
- The intent block's sub shows the first intent id; with several recipes it names only the first.
- Lane A (Trials T0e–T0h) may add fields to scenarios; the drafts go through `ScenarioCodec.yaml`, so they follow.

## Full package and suite

- `swift build` with the app target (`app/Vendor` symlinked to the main checkout's GhosttyKit and RoofVT,
  `--manifest-cache none`): **Build complete**.
- `swift test`: **1,961 tests, 0 failures, 3 skipped** (the existing env-gated skips). F8 adds 16
  (NewSystemV2Tests 11, NewSystemViewTests 5). `tests/run.sh`: 85 passed, 0 failed (3 new for `roof new-system`).
- `oneroof-trials run --project references/acme-2015 --mode mock`: 13/13, 0 failed, 0 changed; `oneroof-check
  references/acme-2015`: clean, 1 warning (the known X5, LAB-2646).
