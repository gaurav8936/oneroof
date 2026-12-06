# Studio V2: Scenarios, open questions and the recipe file format

**Status:** ACCEPTED · **Date:** 2026-12-04 · **Workstream:** LAB-ONEROOF-STUDIO (milestone "V2 · Building with blocks")

> **One line:** The owner accepted every recommendation from the 4 Dec V2 research and the Scenarios design: the system test is called Scenarios, runs tiered, uses a shared cast; § 18's seven questions are answered; recipe files stay JSON in `.yaml` with notes in a sidecar.

> **Superseded in part (2026-12-04)** by `20261204_02_trials-decisions.md`: D45 → D70 (the place is Trials, the group
> SANDBOX); D46's Ship part ("real required at Ship") → D77; D49's "no rates or intervals" → D80; D53's "path by
> majority" → D77 (all 3 runs agree). System rules R1–R6 are now invariants I1–I7 (D78). The rest stands.

Accepted by the owner on 2026-12-04 ("go with the recommendations"). Detail and reasons: `docs/projects/lab-oneroof-studio-v2/` (02 Scenarios design, 04 gap analysis, 06 build plan).

## Scenarios (the system test) — D45–D60

All sixteen decisions in § 22.12 of `20261204_02_scenarios-system-test-design.md` are accepted as written. The three the owner was asked:

| # | Decision | Linear |
|---|---|---|
| D45 | The place is called **Scenarios** (copy: "the system test"); rail under the line: Emulator · Scenarios · Learn | LAB-2532 |
| D46 | **Tiered running:** on every save, cross-place checks X1–X10 plus the impacted scenarios in all-mock; mixed and real only on demand; real required at Ship | LAB-2533 |
| D47 | **Shared cast** `scenarios/cast.yaml` (people from `data/register/reviewers.json`) with inline per-scenario overrides | LAB-2534 |
| D53 | Real mode runs **N = 3**; outcome and rules must hold 3/3, path by majority; disagreement = *unsteady* and blocks Ship | LAB-2535 |
| D68 | **Check-number clash:** canvas checks keep **C1–C17** (design, issues and Ship refer to them); One Roof's own functional test categories become **T1–T8** | LAB-2536 |

## V2 § 18 open questions — D61–D67 (LAB-2530)

The gap analysis proposed these as D45–D51; renumbered here because the Scenarios design already uses D45–D60.

| # | Question | Decision |
|---|---|---|
| D61 | Two-row fold | Keep two rows up to about 10 blocks; longer recipes collapse groups into frames (parts) instead of adding rows; horizontal scroll allowed; user-placed positions beat Tidy |
| D62 | Sub-recipes | Yes: a pattern frame saves as a versioned part `parts/<id>.yaml`, used as `part@vN`; using links it, "Detach" copies it |
| D63 | System map editing | Structure read-only; settings editable on the map (mock / real / command, data-class zones, triggers); double-click opens the owning workbench in a split view |
| D64 | Comments on blocks | Per-block notes in `*.notes.json` keyed by stable block id, shown as a badge and exported into the PR description; discussion stays in the PR and Linear |
| D65 | Custom gate checks | Regex and field rules first-class; code only as a `command` check on the plug-in slot contract with fixtures that must pass; no inline Swift or JS |
| D66 | Record badges | Shown for system agents too, only at n ≥ 5 per kind of task, always with n; "best" only when its interval clears the runner-up's |
| D67 | Layout sidecar | Commit `*.layout.json` (positions, frames, ghosts) with stable key order; zoom, scroll, collapsed state and selection in an ignored `.oneroof/view.json` |

## Recipe file format for F0a — D69 (LAB-2582)

**Decision:** recipe and project files **stay JSON inside `.yaml` files** (what Acme 2015 and `RecipesV2.save` write today). The V2 § 13.3 rule "comments preserved" is dropped for these files; human notes live in the `*.notes.json` sidecar (D64). F0a adds typed ports, declared output values, the full condition grammar and stable wire ids **inside the same JSON**. Hand-written YAML-syntax recipes still load, and F0's ordered tree keeps their comments when they are saved.

**Why:** lowest risk (one writer, already round-trips byte for byte in F0, matches the Python exporter), clean diffs, nothing new to parse in the runtime; notes in a sidecar are readable by agents and survive any re-save.

**Rejected:** a comment-preserving YAML emitter for every file (a second writer to keep in step with the exporter and the runtime, for comments that few people write).
