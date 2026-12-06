# V2 F5 · Intake and Agents Build: notes for review

**Status:** built in worktree `lab-oneroof-studio-v2-f5-intake-agents` (branch `wt/lab-oneroof-studio/v2-f5-intake-agents`, not landed) ·
**Date:** 2026-12-04 · **Workstream:** LAB-ONEROOF-STUDIO · **Issues:** LAB-2523, LAB-2618 – LAB-2623, LAB-2642

> **One line:** Intake and Agents now have Check | Build (⌘1 / ⌘2), like the Factory. Intake Build is a contract board
> (lanes, intent and lock cards, a confidence dial with stop marks, use-case switches), an input gate strip (reorder,
> note / hold / block, your own rule, field or command checks), examples in three drop lanes and Intake Rehearse. Every
> change replays the twelve Acme samples through the emulator's own intake. Agents Build is an agent builder: six slots
> round the agent, a type picker, a side-by-side model compare with C2 on the Model slot, a prompt strip and permission
> tiles. Saves lay new values over the existing JSON-in-`.yaml` files (D69), so untouched keys keep their order and
> formatting; the reference stays read-only.

## What was built

| Area | Where |
|---|---|
| Contract board core (LAB-2618): lanes, cards, locks, targets, dial floors, use-case switches, propose-and-check (C3, C16) | `OneRoofCore/Build/IntakeBoard.swift` |
| Input gate strip core (LAB-2619): order, modes, custom rule / field / command checks, D37, D65, applying the strip to the gate's answer, cost estimate | `OneRoofCore/Build/InputGateStrip.swift` |
| Replay and Intake Rehearse (LAB-2621): the samples through a throwaway `EmulatorEngine`, outcomes vs `expected`, parts per intent, the step model | `OneRoofCore/Build/IntakeReplay.swift` |
| Examples in three lanes (LAB-2620): `moveExample`, `scoredExamples`, `examplesVerdict` | `IntakeBoard.swift` |
| Agent builder core (LAB-2622, LAB-2623, LAB-2642): six slots, type picker, C2 on the Model slot, compare, pick, prompt strip, chips, permission tiles, versioned save | `OneRoofCore/Build/AgentBuilder.swift` |
| Saving into existing files (D69) | `OneRoofCore/Build/ProjectEdits.swift` (`DocTree.merge` over the file as written) |
| Checks, additive | `Checks/ChecksC1toC12.swift` (C3 also reads `intents.json`: a lock wired to a recipe), `Checks/ChecksC13toC17.swift` (C16: an intent's dial stops at the floor), `Checks/CheckContextModels.swift` (`IntakeModel.runtimeIntents`, `Intent.recipe`, `Intent.threshold`) |
| Emulator, additive | `Emulator/Roles/IntakeRoles.swift` (an intent's own `threshold` replaces the project's), `Emulator/EmulatorEngine.swift` (`inputGateFilter`, nil by default) |
| Workbench shell and board canvas | `OneRoofWorkbench/Build/BuildShell.swift` (`PlaceBuildHeader`, `BuildShell`, `BuildPalette`, `BoardCanvas`, run bar, inspector parts, `StopDial`) |
| Intake Build views and model | `OneRoofWorkbench/Build/IntakeBuildModel.swift`, `IntakeBuildViews.swift` |
| Agents Build views and model, agent types gallery | `OneRoofWorkbench/Build/AgentBuilderViews.swift` |
| App host (F3's pattern) | `OneRoof/UI/V2/V2IntakeAgentsBuild.swift` (`PlaceBuildCenter`, `PlaceBuildPage`, `PlaceModeSwitch`); 8 lines in `V2StudioPlaces.swift` |
| Tests | `OneRoofCoreTests/IntakeAgentsBuildTests.swift`, `OneRoofWorkbenchTests/IntakeAgentsBuildViewTests.swift` |

## Choices made (no QA pause; each is a default the reviewer can flip)

### Host and shell

1. **Same host as F3.** `PlaceBuildCenter` keeps Intake's and Agents' mode (`intake.mode`, `agents.mode` in
   `UserDefaults`) and one model per open project; `V2StudioPlaces` gets a branch and the Check page's leading
   Check | Build switch (8 lines). ⌘1 / ⌘2 are hidden view shortcuts, as in F3.
2. **These boards are laid out by their place, not by Tidy.** The contract board stacks lanes top to bottom with one
   row per card, the strip is a snake of six per row, and the builder places six slots round the agent. They are drawn
   with F1's block shapes (`BlockFace`) on a small `BoardCanvas`, not the recipe `WorkbenchModel`, because none of
   them is a recipe graph and their edits are not graph edits. Pan and zoom are a plain scroll view.
3. **Header tabs.** Intake: Contract board · Input gate · Examples · Rehearse. The screen's "Preview" becomes Rehearse;
   the run bar's "Preview a request" opens it. Agents: Agent builder · Agent types; Record and Models are greyed, and
   stay in Check (V1 pages).
4. **Snapshots** draw the same views with `interactive: false`. The dial, switches and segmented choices are drawn by
   hand, because ImageRenderer cannot draw platform controls.

### Contract board (LAB-2618)

5. **The truth is `intake/intents.json`**, which the runtime reads. An edit to an intent is mirrored into
   `intake/contract.json` when that file has the same intent, so the two stay in step. New keys on an intent are
   `threshold` (the dial), `near_misses` and `negatives` (example lanes, written only when they hold something), and
   `who` (the person target). The schemas allow unknown keys, so `oneroof-check` reads them.
6. **Lock cards** are intents whose decision is not `route`, intents a restriction names, or intents in a restricted
   use case. A lock's wire says "always" (red), as on the screen.
7. **Refusals.** Every edit is proposed on a copy of the files and runs C3 and C16 there; a new error refuses the edit
   in the check's words, and nothing changes. **A stricter route (to a person or a refusal) is never refused**, even
   when C3 then flags it (a person intent inside a routed use case). The run bar shows that problem until the card
   moves to a restricted lane (see open issues).
8. **C3, extended additively:** an intent in `intents.json` or `contract.json` that a restriction names, or that sits
   in a restricted use case, must not have `decision: route`. Its fix is "Wire it to a person / a refusal" (safe).
9. **The confidence dial (C16).** Its range is the project's floor (`intent_threshold` as the customer's controls
   apply it, 0.85 on Acme) to 0.99 for a routable card, and 0.30 to `restricted_threshold` (0.60) for a lock (lower
   catches more). The stop mark is drawn at the floor. Below the floor is refused. C16 is also extended to flag an
   intent `threshold` below the floor (or a lock's above its ceiling) in a hand-edited file. The screen's 0.78 cannot
   occur on Acme, whose floor is 0.85.
10. **The decider honours an intent's own `threshold`** (two lines in `IntakeRoles.swift`). Acme has none, so its
    outcomes are unchanged.
11. **Use-case switches write the customer's `intake/controls.yaml`**: off writes `false`; on removes the key, so the
    default applies. Turning on a use case the defaults keep off is refused (C16). Restricted lanes have no switch.
    The replay lays the customer's controls over the defaults, as the runtime does.
12. **The replay** runs every `data/requests/*.json` sample through a throwaway `EmulatorEngine` (no state folder),
    so outcomes are the emulator's own, never invented. A sample matches when the decision, the intents present and,
    when routed, the recipe equal its `expected`. Acme: "12 Acme 2015 samples against this board: 7 routed · 2 to a
    person · 3 refused — same as the contract expects". (The screen's 6 · 4 · 2 is example data.)
13. **Approval limit row** shows the controls' `invoice_usd` for document cards and "none · a gate inside the recipe"
    for the others. The limit is edited in the controls, not on the card.
14. **New intents** still start in Check › Design a contract; the palette's Intent explains this. Lock, Hand to a
    person and Refuse dropped on a card (or clicked with a card selected) re-route it.

### Input gate strip (LAB-2619, D37, D65)

15. **The file stays `intake/input_gate.yaml`.** Order is the `checks` order. A mode is written as `on_fail` only
    when it differs from the check's own behaviour. Custom checks carry `custom: true` with `runs: rule | field |
    command`, `look_at`, `pattern`, `field`, `in`, `command`, `fixtures`, `intent` (scope) and `label`.
16. **Own behaviour** of a built-in: a failure blocks, a warning holds for a person, and personal data notes. That is
    what the emulator's gate does, so an unmodified strip changes no outcome (tested). Built-ins can be moved or set
    to block / note / hold, never removed (D37). Removing one is refused with that sentence.
17. **Applying the strip.** The emulator's gate still runs every check, and a new `inputGateFilter` hook on
    `EmulatorEngine` (nil by default, set only on the replay's throwaway engine) rewrites its answer with the strip's
    modes and runs your checks. Order cannot change an outcome (any block blocks), so a reorder's re-run reports
    "same outcomes" plus the **estimated** per-request cost. That cost uses a fixed per-check table in
    `GateCheck.costs`, counted until the first check that blocks. It is labelled "(estimate)", never presented as a
    measurement.
18. **Custom checks (D65).** A rule is a regular expression on the subject and body, the first page (~2,000
    characters of each attachment's text layer), both, the sender, or attachment names. A field rule tests channel,
    sender, sender domain or attachment kind. A command runs on the plug-in slot contract (JSON on stdin, `{"pass":
    bool}` on stdout, 5 s timeout, no shell). It is accepted only with at least one passing and one failing fixture,
    each giving its expected answer. A pattern that does not compile, or a command with no executable ("inline code
    is not allowed"), is refused. A check scoped to an intent runs only when that intent's score reaches its
    threshold. A new check goes after the last built-in.
19. **"Drop here · was step N"** is a ghost for the last moved check, as on the screen. The run bar says "Order
    changed" with the re-run line, Undo, and Save the gate (disabled on the read-only reference).

### Examples in three lanes (LAB-2620)

20. **Scoring uses the runtime's own scorer** (`IntentScorer`, keyword and pattern rules) on the edited intents.
    - Yes agrees when the example reaches this card's threshold.
    - Near miss agrees when it does not land here (it goes to a neighbour or a person).
    - No agrees when this intent stays below its threshold.

    The card shows "n of n yes-examples land here; …" in green or red. Examples drag between lanes, and a context menu
    is the keyboard path.

### Intake Rehearse (LAB-2621)

21. **Reuses F4's model of a rehearsal** (chips, ◀ Step / Step ▶ / Run all, lit path, dimmed rest, a token on the
    current block, expected vs actual), but with an intake step model (`IntakeRehearsal`) over the replay's outcome,
    since F4's `RehearseSession` walks recipes. Steps: request → gate → recogniser → each present intent → its target.
    **r09 splits**: `doc_invoice_process → document-to-record` (the routed part) and `vendor_bank_change → a person`.
    The case decision stays `person`, as the contract expects. A gate refusal stops at the gate (r08 →
    `refuse`).

### Agent builder (LAB-2622, LAB-2623, LAB-2642)

22. **Opens on the project's interpreter** (warrant-writer on Acme, as screen 03-1). "Open another agent" switches.
    The palette lists models from `models.yaml` with their allowed classes, harnesses and tools found in the
    project's agents, eval sets and permission presets.
23. **Type picker = the 14 types of § 9** (`AgentType.all.prefix(14)`). A type the agent's inputs do not fit is shown
    greyed, and picking it is refused: "refused: an Interpreter takes citations: this agent has no citations input
    (add it in Context first)". `any` fits everything.
24. **C2 on the Model slot** runs the canvas check itself on every recipe role the agent plays, with the candidate
    model swapped in. It also checks the model's allowed classes against the agent's `permissions.data_classes`.
    Picking a model that fails is refused. **On Acme, Qwen3 fails for warrant-writer because the customer's controls
    do not allow it for public data**, so Kimi K3 is the open-weight example. The screen's "Drop Qwen3-1.7B" line
    names the first catalogue model whose classes fit.
25. **Compare (D38)** shows both models with kind, cost tier and data check, then the agent's recorded samples (7 for
    warrant-writer). The candidate has no recordings, so its column says so ("switch on a plug-in slot to run it for
    real") instead of inventing a reply. Nothing changes until "Pick". A pick also writes the `model` of every recipe
    role the agent plays, so the agent file and recipes stay in step.
26. **"Cost a case"** shows the registry's cost tier, not a dollar figure: there is no per-case cost in the files, and
    the screen's ~$0.004 would be invented.
27. **Prompt strip.** Sections are `## ` headings, else lines, else the clauses of one sentence (split on `;` and `. `).
    They are written back in the same style. Sections are numbered by place, so ids change after a move. Chips are
    `{{name}}` or `{{name:type}}`:
    - a name that is an input port resolves to its type, and a declared type must match or widen (`verified →
      citations` passes; `affected:warrant` fails);
    - a tools-and-context item resolves to "context";
    - anything else is red.

    `instructions` that names a `.md` file in the project is read and written there.
28. **An edit makes a new version** on save. `version` goes up by one, and the earlier text is appended to
    `instructions_history` in the agent file itself. It is not a sidecar under `agents/`, because the X checks read
    every file there as an agent. A save with no prompt edit keeps the version.
29. **Permission tiles.** Read and write × resources (the agent's reads and writes, its recipes' writes, plus case,
    register and outbox), and call × tools. Calls default to the tools-and-context list; switching one off writes
    `permissions.calls`.
    - **The recipe's writes** are the outputs of every stage the agent plays (names and types), plus `case` (each step
      writes its work record) and the recipe's `record.to`.
    - A write tile outside that set is red, with the reason.
    - An agent in no recipe has nothing to compare with, so no tile is red.
30. **Exam slot.** An empty exam is the slot's problem, "missing" in red, as on the screen (C12's wording; a warning in
    Agents, an error in Ship).

### Saving (D69)

31. **`ProjectEdits.save`** lays the new value over the file as written (`DocTree.merge`). Keys keep their order,
    untouched values keep their formatting, and a file is written only when its bytes change. Setting one dial adds
    one line to `intents.json` and one to `contract.json`. The read-only reference refuses with "copy it to a new
    project".

### One existing test changed

32. `CrossPlaceCheckTests.testTheLoaderAndOneroofCheckShowTheCrossPlaceSection` hand-edits `payment_request` to
    `decision: route` and asserted that `oneroof-check` without the cross-place section is clean. C3 now reads
    `intents.json` too (choice 8), so that edit is C3's error there. The test now asserts that no X problem is
    reported and that the only error is C3. This is the one deliberate behaviour change to existing code.

## Proof

- **New tests:** `IntakeAgentsBuildTests` 25 and `IntakeAgentsBuildViewTests` 10, all passing.
  - The board: C3 refuses a lock wired to a recipe; C16 stops the dial at the floor; switches; a raised dial sends r03
    to a person.
  - Examples re-score live.
  - The replay: 12 samples, 7 · 2 · 3, the same as the contract expects.
  - Intake Rehearse: r09 splits; r08 stops at the gate.
  - The strip:
    - D37;
    - a reorder re-runs the samples with the same outcomes and less estimated time;
    - noting the injection checks lets r07 through;
    - a native strip changes nothing;
    - a scoped rule, a field rule and a command check with fixtures (D65);
    - save.
  - The builder:
    - six slots;
    - the type picker refuses an Interpreter without citations;
    - C2 on the Model slot;
    - the compare, and a pick followed into the recipe;
    - the prompt strip makes v2;
    - chips are type-checked;
    - red tiles;
    - save.
  - Save keeps order and formatting; the reference is read-only.
- **Full package** with the app target (`app/Vendor` symlinked to the main checkout's GhosttyKit and RoofVT,
  `--manifest-cache none`), after rebasing onto the live branch at 2336d85a (Trials T0): **Build complete**.
  `swift test`: **1,945 tests, 0 failures, 3 skipped** (the existing env-gated skips). F5 adds 35. The first full run
  had 1 failure (choice 32), fixed by that test's update.
- **Acme unchanged:** `oneroof-trials run --project references/acme-2015 --mode mock` gives 13/13, 0 failed,
  0 changed. `oneroof-check references/acme-2015` is clean, with 1 warning (the known X5 / LAB-2646). No reference file
  was edited.

## Snapshots (gitignored, `app/build/test-artifacts/intake-agents/`, light and dark)

| File | Shows | Compared with |
|---|---|---|
| `f5-contract-board-*` | the contract board | screen 01-1 |
| `f5-input-gate-*` | prompt_injection moved, the docket-number rule scoped to `reg_change_assess`, the ghost, "Order changed" | screen 01-2 |
| `f5-agent-builder-*` | warrant-writer with an empty Exam slot, one problem | screen 03-1 |
| `f5-agent-compare-*` | Kimi K3 side by side | |
| `f5-agent-prompt-strip-*` | sections and chips, one red | |
| `f5-agent-permissions-*` | write register in red | |
| `f5-agent-types-*` | the agent types | screen 00-2 |
| `f5-examples-*` | the three lanes | |
| `f5-intake-rehearse-r09-*` | the split lit | |

Compared by eye with `screens-v2`: same layout, wording and shape language. The differences are:

- Acme's real data: four lanes and nine cards, 0.85 instead of 0.78, 7 · 2 · 3, and a gate order that follows Acme's
  file.
- No rail (the snapshots are the workbench module; the app adds the rail).
- The header's pickers stand in as text.

## Open issues

- **Moving a card to another lane** (changing its use case) is not built. A routable intent handed to a person stays
  in its routed lane and C3 flags it until it is moved by hand (choice 7).
- **New intents and new use cases** are made in Check › Design a contract, not on the board.
- **Approval limit, budget and data class** palette items open the lane's inspector; they are not edited by drag.
- **Gate cost** is a fixed estimate table, not a measurement. A real per-check timing would need the gate to report
  its own times.
- **The model fallback ladder** on the Model slot (named in the plan row, not in items 37–43) is not built.
- **Compare runs nothing for real**: the candidate's column says it needs a plug-in slot. A "run both for real" button
  that switches a slot on is a later step (F12 gateway).
- **Agents "Compare with vN"** (version diff) is drawn disabled; `instructions_history` holds the text for it.
- **Undo** is the workbench's own (hidden ⌘Z and the run bar), not the Edit menu's window undo manager; F3 has the same
  limit.
- **Linear and Slack** were left to the coordinating session.
