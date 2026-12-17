# Crew case study: does a lead with companions and managed subagents beat one agent working alone?

**Status:** FINAL (171 graded runs; 21 Kimi runs could not run: quota) · **Date:** 2026-12-17 · **Workstream:** ONR-99 (ONR-BUGS-AND-ASKS)

> **One line:** on 11 hard tasks graded by hidden tests, today's strong coding agents finish alone, so One Roof's Crew added about 2× time and 2–5× tokens with no measurable quality gain (0 of the 84 runs that were actually reviewed improved within the run, 1 got worse); its real value was elsewhere: real-but-untested defects, a spec contradiction, and a second chance for a model that stalls.

## 1. The question

One Roof runs every session as a **Crew** (decision `docs/decisions/20261216_01_crew-lead-companions-subagents.md`): a **lead**, **companions** that check its work (by default a reviewer from another vendor; verifier, test writer and security reviewer are other roles), and **subagents** that share the work (managed: One Roof's delegate tool with an enforced cap). The old model was one agent with its own built-in subagents, no reviewers and no companions.

Does the Crew produce better work, for which kinds of task, and at what cost?

## 2. Method

- **Harness** (`tools/crewbench/`, this repo). It replays One Roof's own protocol without a screen: the reviewer prompt, the strict `VERDICT: PASS|FINDINGS` file and the fix message sent into the lead's live conversation (ported from `SessionOrchestration.swift`), at most 3 rounds per change, then "needs decision". A lead that changed nothing triggers no review, as in One Roof. Managed subagents use `cb-delegate`, a stand-in for `roof session delegate` (allowed agents, enforced cap, one worktree per helper).
- **Setups.** `solo` = the old model. `reviewer` = one reviewer from another vendor. `crew` = reviewer + verifier from another vendor, plus managed subagents (cap 2).
- **Leads.** Claude Code (Opus 5.5), Codex CLI, Antigravity, Kimi Code (k3.1-pro), and GLM-5.3-Flash on Fireworks through OpenCode. Closed models ran on subscriptions. Fireworks spend for the whole study: **$7.38**.
- **Scoring.** Hidden tests the agents never see, run twice: after the lead's first turn (what solo would have shipped) and at the end. So every Crew run also measures its own within-run lift. Comparisons are paired by task, lead and trial (wins / losses / ties), never one average.
- **Tasks (11, three tiers).** Every reference solution passes 100% of its hidden tests; every starter fails most of them.
  - *Well specified (6):* semver resolver, 6-bug hunt in a job queue, multi-currency ledger feature with undo, single-flight cache concurrency, file-share security hardening, cron with daylight-saving rules. 62–80 hidden tests each.
  - *Oracle-graded, hard (3):* a regex engine checked against `re`, decimal arithmetic checked against `decimal`, the `format()` mini-language. 112–115 tests each, including thousands of differential fuzz cases; a good first attempt by the task author scored 59–72%.
  - *No oracle (2):* a 25-criterion product ticket in prose on an existing 3,300-line, 27-module app; and a research brief from a 35-document corpus with traps (a corrected email, superseded pricing, an exception clause), every claim cited.
- **Runs.** 171 graded runs: Claude and Codex × solo / reviewer / crew on every task (2 trials for solo and crew), Antigravity and GLM × solo / crew, Kimi where quota allowed, plus reviewer variants (an open-weight reviewer, a same-family reviewer).

## 3. Results

### 3.1 Quality: strong leads were already at the ceiling

| Tier (Claude + Codex leads) | Solo: all hidden tests passed | Reviewer | Crew |
|---|---|---|---|
| Well specified | 24/24 | 11/12 | 24/24 |
| Oracle-graded, hard | 11/12 | 6/6 | 12/12 |
| No oracle | 8/8 | 4/4 | 8/8 |

- **Within the same run, companions raised the hidden score 0 times in the 84 runs that were actually reviewed** (62 crew, 22 reviewer). One reviewer run got worse. Another 5 crew runs (all GLM-5.3-Flash) were never reviewed: the lead stalled and changed nothing, and One Roof reviews only a change.
- **Paired with solo** (by assigned setup, all 67 crew and 22 reviewer runs): crew 3 wins, 1 loss, 63 ties; reviewer 1 win, 1 loss, 20 ties. The four crew differences and the reviewer win were already there after the lead's *first* turn (another trial, or GLM stalling on one side). The reviewer loss is the only difference made by a review: both Claude security runs scored 80/80 after the first turn, and the reviewed one ended at 71/80.
- **The one loss.** On the security task, Claude's fix of a reviewer finding reopened two holes its first attempt had closed (symlink escape, CR/LF in a download header): 80/80 → 71/80. Rounds 2 and 3 checked only the new findings and did not notice.

### 3.2 What companions actually found

- **Findings were mostly real.** In a random sample of 12 Codex findings on Claude's work, hand-checked against the specs: 5 real and spec-backed, 6 real but exotic (550-deep JSON, 5,000-digit numbers, 28-digit sums, float rounding at an exact boundary), 1 outside the graded scope, **0 false positives** (`findings-sample.md`). The hidden tests missed them because ordinary use never reaches those corners.
- **A real spec contradiction.** On the ticket task a Codex reviewer showed that acceptance criterion 4 ("at all times qty == reserved + shipped + backordered + cancelled") conflicts with the hidden test for draft lines. The test was amended to accept both readings and every run rescored.
- **Reviewer behaviour depends on the pairing.**

| Lead ← reviewer | Findings | Ran out of rounds ("needs decision") |
|---|---|---|
| Claude ← Codex (33 runs) | 314 | 18 |
| Codex ← Claude (33 runs) | 55 | 1 |
| Claude ← Claude, same family (6 runs) | 6 | 0 |
| Claude ← GLM-5.3, open-weight (6 runs) | 0 | 0 (it passed everything; 1 run wrote no verdict) |

Leads accepted almost every finding: in 55 fix turns answering Codex, Claude called a finding a false positive 3 times.

### 3.3 Weaker and open-weight leads

- **GLM-5.3-Flash** solved hard tasks when it got started (regex 113/113, decimal 112/112), but often spent its whole 32k output budget reasoning and wrote nothing (6 of 9 solo runs, 5 of 9 crew runs). Because One Roof reviews only a change, a stalled lead gets no review. In one run that started before this rule, the review of an unchanged repo worked as a "continue" and took GLM from 1/76 to 76/76: the second chance mattered, not the findings.
- **Antigravity** passed everything alone (11/11) and in crew (11/11). It was the only lead that used managed subagents, in 7 of 11 crew runs, and always the same way: it delegated an adversarial audit of its own work to Codex. It used a helper as an extra reviewer, never to split the work.
- **Kimi** passed 3 of 5 solo and 3 of 3 crew runs before its subscription stopped it. One run uses most of a 5-hour quota window, so 21 Kimi runs could not be done.

### 3.4 Cost and time

| Lead | Median minutes solo → crew | Tokens per run solo → crew | API-equivalent $ solo → crew (22 runs each) |
|---|---|---|---|
| Claude | 3.2 → 6.8 (2.2×) | 1.0M → 3.8M | $27.62 → $86.10 (CLI list price; billed to the subscription) |
| Codex | 2.2 → 4.7 (2.1×) | 0.33M → 1.7M | Codex reports tokens only |
| Antigravity | 10 → 15.2 (1.5×) | 2.0M → 4.9M | — |

Claude and Codex never used a subagent (built-in or managed) on these tasks: each task fits in one agent's head.

## 4. Why: the mechanism

A companion helps only when the lead cannot see its own mistake. These tasks gave strong leads every way to see their mistakes: a precise spec, runnable tests and, on the hard tier, a runnable oracle (`re`, `decimal`, `format()`) to fuzz against. With an executable check in hand, a second reader has nothing measurable left to catch. Even the two no-oracle tasks were small enough to read whole. What remained for companions was what no check covers: contradictions in the spec, untested corners, and a lead that stopped.

## 5. Threats to validity

- Tasks are at most 4k lines and one hour. Long-horizon work (many sessions, a real repository, days) is not measured, and that is where a second reader is most likely to pay.
- Hidden tests undercount real findings outside them (§3.2).
- Trials: 2 per cell for strong-lead solo and crew; 1 elsewhere.
- Quota stopped runs several times (Claude slot 2 at 01:36, Kimi repeatedly). Interrupted runs were discarded and rerun, never scored. Kimi coverage is thin.
- Runs were plain processes, not One Roof sessions: launching them with `roof session run` coincided with `roofd` restarting twice (2026-12-16 22:30), so the harness stayed off the daemon. The protocol is ported verbatim; the app's UI and timing are not exercised.
- GLM's results are dominated by stalls, which vary from run to run.

## 6. Recommendations for One Roof

1. **Make companions a choice by risk, not a default.** For well-specified work with tests, a reviewer from another vendor costs about 2× time and 2–5× tokens for no measured gain. Default it on for security-sensitive or unverified work, and off for well-tested routine changes.
2. **After every fix round, re-run the first round's checks, not only the new findings.** That would have caught the security regression (a verifier that re-runs the whole suite plus the earlier repros).
3. **Add a stall watchdog.** When a lead ends a turn with no change, send one "continue". This is cheap, and it is the only intervention that moved a score in this study.
4. **Prefer an executable check to a second opinion.** Give the lead the oracle or test suite and a verifier role that runs it. Keep the adversarial reviewer for what cannot be executed (specs, security reasoning).
5. **Tune reviewer pairing.** Codex is a strict reviewer (it exhausts rounds on real but exotic cases); Claude is lenient (it ran out of rounds once, on the research brief); the open-weight reviewer rubber-stamped. Consider a cap on exotic findings, or a "severity" field so the lead fixes what matters and the owner decides the rest.
6. **Managed subagents need tasks big enough to split.** No strong lead delegated. Antigravity used delegation as a self-review, which argues for a "reviewer on demand" tool.

## 7. Reproduce

```bash
cd tools/crewbench
python sched.py <matrix.json> --lanes 4      # runs (restartable; quota-interrupted runs are left unrecorded)
python report.py E1 E2 E3 E4 E5               # tables (results.md is this output)
python regressions.py E1 E2 E3 E4 E5          # which fix round lost which tests
python rescore.py <task> "<why>"              # after amending a hidden test
```

Data (task bank with hidden tests and references, every run's repo, transcripts and verdicts): the crewbench data folder (`$CREWBENCH_DATA`, outside the repo, never committed). Full tables: `results.md`. Finding sample: `findings-sample.md`.
