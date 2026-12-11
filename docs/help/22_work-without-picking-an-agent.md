# One Roof help: Work without picking an agent

**Status:** LIVE (next release, 2.2.0) · **Date:** 2026-12-10

> **One line:** **+ New › Work…** takes the work in your words. One Roof splits it into steps and gives each step an agent, an account and a model, with the reason. You can change any of them. Start runs as a dry run unless you untick it. While the work runs, One Roof watches every step and closes sessions early, so each subscription goes further.

## Plan the work

1. Click **+ New** in the toolbar and choose **Work…** (or **File › New Work…**).
2. Type what you want done. Put separate parts on separate lines, or join them with "then":
   *Fix the login crash, then add a test, then update the docs.*
3. Optionally fill in **Done when**, **Where** (the repo) and **Budget**.
4. Press **Plan it** in the **Work planner** window. The plan shows straight away:
   - **Steps.** Each step has a kind (code, review, docs …) and shows which step it waits for.
   - **A review.** When a step changes code, One Roof adds a review by an agent from another vendor.
   - **Who and why.** Each step shows the agent, account and model it got, and why:
     - its place in the routing rules;
     - how much of its windows is used;
     - how much of its week would go unused;
     - its record on that kind of work;
     - which seats were skipped.

The routing rules are One Roof's `agent-routing/routing.json`. Put a copy in `~/.config/oneroof/agent-routing/` to change the order. These rules decide every pick, so the same work, accounts and usage always give the same plan. If the on-device model is running (Settings › On-device model), it checks each step's kind afterwards. A step whose kind changes gets a new pick, and the plan says "rules + on-device kinds".

### How the planner chooses

- **The rules first.** Each kind of work has a list of agents. The planner takes the first agent on the list that it can use, with the Budget applied: Light moves Opus last, and Whatever it takes puts Opus first.
- **Skipped seats.** It skips accounts that are not signed in or not installed. It also skips seats above their limit: 90% of the 5-hour window or 95% of the week (the 5-hour limit is Settings › Seats & accounts › Hand off before a limit). Every skip is listed in the reason.
- **Use it or lose it.** When an agent has several accounts, the planner spreads the plan across them. Between two accounts with the same load, it picks the one that would otherwise waste more of its week before the window resets.
- **Reviews.** A review never goes to the vendor that wrote the code.

## Change who does a step

Each step has **Change ▾**. It lists every account the rules allow, best first, and then every other account you can use. Picking one **pins** that step, and planning again keeps the pin. To undo it, choose **Back to the planner's pick**.

## Start it

- **Dry run.** Dry run is on by default. One Roof lists what it would start, on which account and in which permission mode, and starts nothing, so no quota is spent.
- **Start for real.** Untick Dry run and press **Start**. The plan runs as an objective, so it shows in Objectives and its sessions show in Sessions:
  - Steps start in order, at most three at a time.
  - Each step starts in **your permission mode for its agent** (Settings › Permissions).
  - Each step uses the account the plan gave it.
  - One Roof never answers an agent's permission prompt.

## Quota

The **Quota** tab lists every account on this Mac:

- whether it is signed in;
- the windows its plan meters;
- for each window: the share used, when it runs out at the current pace (or how much will go unused when it resets), and how much will be used by tonight.

Usage is read every 30 seconds from each account's own files. One Roof keeps 8 days of readings in `usage-history.json` in its data folder. It checks its forecasts against those readings and shows the error, for example "forecast error so far: ±2.1 pts over 40 checks". Each row also shows the account's rules, models, record and cost. Subscriptions are flat, so a step's cost is the share of a window it uses.

## Lifecycle: watch and close early

The **Lifecycle** tab lists every step of the work you started, and what One Roof does about each:

| State | What One Roof does |
|---|---|
| working | watches it; **Watch** opens its session |
| needs you | nothing: it is waiting for you, and One Roof never answers an agent's permission prompt |
| done-when reached | **Close early**: the step wrote its done marker, so the session is closed to free its account |
| stalled | **Close early**: no activity for 20 minutes and no done marker. Closing pauses the work; approve it again to restart the step |
| window nearly spent | the step writes a handoff at its next stop and moves to another account |

Closing early asks first. Tick **Close early without asking** to let One Roof close finished and stalled sessions by itself. Every change is written to the log under the list.
