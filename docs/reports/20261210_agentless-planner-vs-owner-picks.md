# Report: the work planner against the owner's own picks

**Date:** 2026-12-10 · **Issue:** LAB-2979 (umbrella LAB-2962) · **Status:** first evaluation (a replay), before agentless becomes the default

> **One line:** on 127 of the owner's past agent sessions, the work planner would have picked the same agent 38% of the time. The only kind where both picks have enough records to compare is code, and there the two are about equal on quality. Everywhere else the data is too thin, or it is mostly Claude, so the planner cannot be called better yet. Agentless stays opt-in (dry run by default) until a real side-by-side run says otherwise.

## Method

- **No agent-sxs results.** There are no agent-sxs result sets on this Mac, so the same tasks have never been run with both picks. This first evaluation is a **replay**.
- **Data.** It uses One Roof's own work records (AgentRecords): one record per Claude, Codex or Kimi session over the last 30 days, with the kind of task, tokens, active minutes, and whether the session ended on the agent's answer.
- **Grouping.** Each record's kind is mapped to a routing kind, and the records are grouped by it.
- **The planner's pick.** For each kind, it is the first agent in the routing rules that is signed in on this Mac. Quota is left out because past windows are not known.
- **Quality:** the finish rate (the session ended on the agent's answer).
- **Cost:** median tokens. Subscriptions are flat, so tokens stand in for the share of a window used.
- **Time:** median active minutes.
- **What each side means.** "Owner" is every record in the kind, whatever the owner picked. "Planner" is only the records where the owner happened to pick the planner's agent.
- **Too few records.** A side with fewer than 5 records gets no verdict.
- **Reproduce.** Run `ONEROOF_WORKEVAL_OUT=<file> swift test --filter AgentlessTests/test_2979_report` from `app/`. It prints aggregates only: no asks, repos or ticket keys.
- **Rules used:** One Roof's own `app/Resources/agent-routing/routing.json`. This Mac has no override.

## Results

Records: 127 agent sessions from 2026-11-02 to 2026-12-10. The planner picks the same agent as the owner on 48 of 127 (38%).

| Kind | Records | Owner's picks | Planner | Same | Owner finish | Planner's agent finish (n) | Median tokens owner / planner | Median active min owner / planner | Verdict |
|---|---|---|---|---|---|---|---|---|---|
| review | 41 | claude 36, codex 4, kimi 1 | codex | 4 | 76% | 100% (4) | 1727132 / 0 | 4.1 / 0.0 | not enough records for codex on review (4) |
| code | 32 | claude 25, codex 6, kimi 1 | claude | 25 | 75% | 72% (25) | 949813 / 2993301 | 2.3 / 3.9 | about equal quality |
| docs | 19 | claude 17, codex 1, kimi 1 | kimi | 1 | 68% | 0% (1) | 44198067 / 2666532 | 41.5 / 12.4 | not enough records for kimi on docs (1) |
| design | 14 | claude 8, kimi 4, codex 2 | claude | 8 | 50% | 63% (8) | 39284840 / 131567092 | 47.6 / 122.0 | planner's pick finished more often |
| research | 9 | claude 5, codex 2, kimi 2 | kimi | 2 | 56% | 0% (2) | 268423 / 0 | 1.7 / 1.7 | not enough records for kimi on research (2) |
| chore | 8 | claude 8 | claude | 8 | 50% | 50% (8) | 115470123 / 115470123 | 95.5 / 95.5 | same pick |
| test | 4 | claude 4 | codex | 0 | 75% | – (0) | 120035067 / – | 146.5 / – | not enough records for codex on test (0) |


## What it says

- **Code: about equal.** The owner picks Claude for code, and so does the planner (Opus first). Both finish about 75% of the time.
- **The planner sends work away from Claude:**
  - reviews to Codex;
  - docs and research to Kimi;
  - tests to Codex.

  The owner almost always keeps that work on Claude (36 of 41 reviews, 17 of 19 docs). Codex and Kimi have 0–4 records each in those kinds, so there is no evidence either way yet. This is exactly what a side-by-side run should settle.
- **Design: unclear.** Design shows the planner's pick (Claude) finishing more often (63% against 50%). But the "owner" side includes 4 Kimi and 2 Codex design sessions, so this mostly says that Claude did better than the other agents on design here, on 8 records.
- **Data quality limits all of this.**
  - **Codex** records often have no model or token count ("no reply"). The transcript format seems to have changed, which is why Codex shows 0 tokens.
  - **Kimi:** none of its 9 records ended on an answer, which looks like a reading problem, not 9 failures.
  - **Tokens.** The token medians include cache reads, so long Claude sessions dominate them.
  Both readers need fixing before costs can be compared fairly.

## Verdict and next steps

- **Not proven.** The planner is not yet shown to be "at least as good as the owner's picks" (LAB-2962's bar). It matches on code, the biggest kind with evidence. Elsewhere there is not enough data, mainly because the owner rarely used Codex or Kimi for those kinds.
- **Keep agentless opt-in.** Agentless stays opt-in, and Start is a dry run by default.
- **Follow-up: agent-sxs run.** Run agent-sxs on 10 real tasks per kind (review, docs, research, test), the owner's pick against the planner's, 3 trials each, scored on finish, tokens and minutes. Re-run this report after a week of agentless work.
- **Follow-up: transcript readers.** Fix the Codex and Kimi transcript readers (model, tokens, finish) so the replay compares like with like.
