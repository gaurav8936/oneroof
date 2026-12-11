# Decision: agentless work, a deterministic work planner on top of the Objectives runner

**Date:** 2026-12-10 · **Issues:** LAB-2962 (umbrella), LAB-2974–2979 · **Status:** accepted (2.2.0)

## Context

The owner wants "agentless sessions": he states the work and a planning agent allocates it across Claude, Codex and Kimi. The planner should make the most of each subscription and close sessions early. One Roof already has most of the parts:

- accounts (AgentAccounts, LAB-1999);
- routing rules (`agent-routing/routing.json`) and the Router;
- a usage feed read every 30 s (Usage.all);
- a record of past work (AgentRecords);
- the Objectives runner (PlanRunner), which starts steps in dependency order, reads `.done` markers and rotates a step to another seat when its window fills;
- the on-device classifier (LocalModel).

## Decisions

1. **The work planner is deterministic.** It lives in OneRoofCore as `WorkPlanner` and `Allocator` and has XCTests.
   - The same objective, rules, accounts and usage always give the same plan, so it shows instantly.
   - A model is optional. After the plan is on screen, the on-device classifier (the existing LocalModel pattern) may re-read each step's kind. Only the steps whose kind changes are re-allocated.
   - The planner never asks a cloud model to plan. The existing New Objective (a visible Claude planner session) stays for work that needs real thinking.
2. **The names avoid a clash.** The agent-design lane's "planner" role orchestrates a system's own steps. This planner allocates agents to work, so it is called WorkPlanner / Allocator.
3. **No second source of truth.** The registry (`AgentRegistry`) is rebuilt on demand from what One Roof already has:
   - accounts from AgentAccounts;
   - rules from routing.json;
   - usage from the same feed the rail's consumption card uses;
   - strengths from the AgentRecords cache.
   The only new store is `usage-history.json`: 8 days of readings, one every 5 minutes, used for the forecast.
4. **The allocation policy, in order:**
   - **Rules.** Take the rule order for the step's kind, with the Budget applied (as the Router does).
   - **Review vendor.** A review avoids the vendor of the steps it checks.
   - **Unavailable seats.** Skip accounts that are not signed in, not installed, or near their limit.
   - **Lanes.** Spread steps across an agent's accounts.
   - **Use it or lose it.** Prefer the account that would leave more of its week unused at its reset.
   - **Tie-break.** Then the emptier account.
   Every pick carries its reason in words, and every override is a pin that survives planning again.
5. **Forecast.** The pace is the change over the recent samples in the current window: the last 3 h for the 5-hour window, 24 h for the week. With no history, the pace is the average since the window opened. A backtest over the history reports the forecast's mean error, which is the check for LAB-2975's "within 10%".
6. **Running work reuses the Objectives runner.** "Start" creates an objective with `agentless = true`, approved at once. For such an objective:
   - **Permission mode.** Steps start in the owner's chosen permission mode per agent (Settings › Permissions). Classic objective steps keep their own Manual / Auto-approve switch.
   - **Accounts.** Steps keep the planned account for every agent that can have several accounts (Codex2 …), not only Claude.
7. **Lifecycle.** `WorkLifecycle` decides and WorkCenter acts:
   - **Done-when reached:** close early.
   - **Stalled** (quiet 20 min, no marker): close early and pause the objective, so nothing restarts the step by itself.
   - **Window nearly spent:** hand off, using the runner's existing rotation.
   - **Needs you:** do nothing. One Roof never answers an agent's permission prompt.
   Closing early asks for confirmation unless the owner ticks "Close early without asking" (stored in UserDefaults `work.closeEarlyWithoutConfirm`).
8. **Dry run is the default** (UserDefaults `work.dryRun`). It lists what would start, on which account and in which mode, and spends nothing.
9. **The UX is a window of its own,** like New system, opened from **+ New › Work…** and **File › New Work…**. It has three tabs, Plan, Quota and Lifecycle, so the lifecycle can stay open next to the sessions.

## Not done here (tracked)

- **Session spans.** Spans from the observability lane's span API are not wired yet; the API had not landed when this lane ran. The lifecycle log is in memory for now.
- **agent-sxs trials.** The evaluation (LAB-2979) replays the owner's past picks from AgentRecords, because no agent-sxs results exist on this Mac. A real side-by-side run (the same tasks, several trials per pick) is a follow-up.
- **A week of real work.** "A week of real work mostly agentless" (LAB-2962's done-when) needs the owner's use.
