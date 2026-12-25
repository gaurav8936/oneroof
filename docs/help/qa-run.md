# QA › Run

QA has three modes: **Check** (what the last runs say), **Build** (the rig, scenarios, cast, suites, faults) and **Run** (⌘3). Run tests One Roof itself: a QA plan is run by a fresh agent in a new session, and its results come back here.

## Plans

A plan is a list of scenarios tied to a **project** (Linear code, e.g. `ONR-BUGS-AND-ASKS`), an **initiative** and the **issues** it checks. Each scenario has an area (open-weight, keys, resume, review-loop, …), the steps a tester follows, what passing looks like, the evidence to capture, and whether the tester may change anything (by default it only reads and observes).

Plans live in One Roof's own folder, `~/Library/Application Support/One Roof/qa/plans/`. One Roof ships with plans (`Resources/qa/plans` in the app) and copies each one there the first time; a plan you edit there is never overwritten by a newer app.

## Run in a new session

**Run in a new session** starts the plan's tester (Claude by default) as a new session at `~/Projects`. It starts with no context from the session that built the work, which is the point. It shows in **Sessions** like any other session, named `QA: <plan>` and tagged `qa-run:<run id>`, so you can watch it, talk to it or close it. Its opening message is the plan: the context, every scenario, where to write results, and the rules:
- never push, merge, deploy or delete;
- no paid model calls unless a scenario says so;
- never read or print a key;
- files go only under `scratchpad/qa-runs/<run id>/`.

The tester appends one line per scenario to `qa/runs/<run id>/results.jsonl`:

```json
{"scenario":"keys-01","verdict":"pass","summary":"Fireworks key missing shown with Add key; Launch off","evidence":"texts dump line 41","at":"2026-12-16T22:10:00Z"}
```

Verdicts: **pass**, **fail**, **blocked** (it could not run here: say why, e.g. Accessibility not allowed) and **skipped**. A later line for the same scenario replaces the earlier one (a re-test).

## Results

Results lists every run, newest first, with its tally (✓ passed, ✕ failed, ● blocked, ⏱ still to go), and refreshes every few seconds while you watch. Filter by **project**, **initiative**, **plan**, **area** and **verdict**. A run shows each scenario's result with its area and issue. **Open its session ↗** goes to the tester's session in Sessions.

## Driving the app

Testers drive the running app through the macOS Accessibility API with `app/scripts/ax-drive.swift` (`menus`, `menu`, `texts`, `tree`, `press`), aimed at One Roof's pid so your own keyboard focus is never taken. One Roof needs Accessibility permission (System Settings › Privacy & Security › Accessibility) for those scenarios. Without it they come back **blocked** with that reason.

**More than one window.** QA runs open their own **QA** window, and ax-drive aims at the window titled "One Roof", else the first one. Set `AX_WINDOW="QA"` (or any window title) to aim at a specific window, and bring it forward first with `menu "Window" "QA"`. A locked screen shows no windows at all, so scenarios that click need the Mac unlocked.

**A lead inside a worktree.** New Session cannot pick a worktree folder. A scenario that needs a review in a throwaway worktree starts its lead with `python3 app/scripts/qa-start-lead.py <engine> <worktree>`. That is the same `session.new` request the iPad sends, and the session shows in One Roof like any other.
