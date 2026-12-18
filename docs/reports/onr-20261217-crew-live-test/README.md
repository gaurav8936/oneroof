# Live crew test · 2026-12-17 · dev 2.2.6-dev.16+fcc2b315

**What:** the first run of `tools/crew-live-test.py` (ONR-147): real One Roof sessions started through the request
folder, checked against what the owner sees. **Result: 41 of 43 checks passed.** One failure was a mistake in the test,
and the other found a real defect, ONR-161, which is fixed on live in `bdb4af13`.

## Results

| Case | What it runs | Passed | Notes |
|---|---|---|---|
| C1 | Claude lead · 2 reviewers on standby · 2 managed subagents · cap 2 | 15 / 16 | The test expected a Claude subagent; a Claude lead may delegate only to other families (Codex, Antigravity), so the lead used Codex twice. Test fixed. |
| C2 | Antigravity lead · the same crew (the owner's earlier test) | 17 / 18 | The lead never received its verdict and so never ended: ONR-161 (below). |
| C3 | Open-weight lead · OpenCode on Fireworks GLM | 5 / 5 | Screen up in **7.2 s** (was 82 s). Asked nothing. Finished its task. |
| C4 | Session scheduled 3 minutes out | 4 / 4 | Started by itself at its time and ran its brief. |

## What passed, per fix

| Fix | Evidence from the run |
|---|---|
| ONR-115 companions start with the lead | Both reviewers were on screen 4 s after the lead, before any change (C1, C2). |
| ONR-151 IDs | The first turn's `trace_id` was recorded. Each subagent printed `ONEROOF_RUN_ID` equal to the id its More information pop-up shows (4 of 4 subagents). |
| ONR-144/145 subagents stay, named | Both subagents were in the lead's record with their tasks, and were still listed (2 of 2) after they finished. |
| ONR-146 subagents run commands | The Claude subagent ran `git status` without being refused (C2). |
| Cap | The third subagent was refused (C1, C2). |
| ONR-152 review while at rest | Round 1 started 15 s after the commit and went to the standby companions; no new reviewer sessions (C1, C2). |
| ONR-141 / ONR-143 / ONR-138 open-weight | 7.2 s to screen, no permission prompt, no stop note (C3). |
| ONR-111 scheduling | Started on time and ran its brief (C4). |

## Defects the run found

- **ONR-161: Antigravity sessions never received queued messages.**
  - roofd reported them as "working" while they sat at their prompt (silent for 25 minutes, ready).
  - So C1's standby Antigravity reviewer never got round 1, and C2's Antigravity lead never got its verdict.
  - Fixed: an Antigravity session that is ready and silent for 60 s counts as at its prompt.
- **ONR-161: worktree sessions were reviewed in the main checkout.**
  - A lead started in a worktree had its standby brief and review targets pointing at the main checkout.
  - So another session's uncommitted edit there was reviewed as its work.
  - Fixed: the worktree only; the main checkout only when the session wrote files there.
- **ONR-129: two sessions with the same project tag claimed each other's commits.** The `One-Roof-Thread` commit trailer fixes this once the owner's commit-hook script is installed.

## Test fixes (in `bdb4af13`)

- Subagents come from each lead's allowed list.
- C3 and C4 end their own sessions, because a session may close only itself and what it started.
- Worktree paths are made absolute.
- The verdict-delivered check reads the lead's queue, because the lead's screen always mentions "verdict".

## Rerun · 20:18 · dev 2.2.6-dev.17+723d3004 (includes ONR-161)

| Case | Passed | Notes |
|---|---|---|
| C1 | 16 / 17 | **Both reviewers answered**, the Antigravity one included (it received round 1: ONR-161 fixed). It reviewed only the worktree commit (scope fix). The one miss was a test gap: Antigravity's headless mode prints only its final reply, so its run ID was not on screen. Subagents now put the RUN= line in their reply. |
| C2 | 17 / 17 | Antigravity lead with a Claude and a Codex subagent. Round 1 started at once, and both verdicts came back. |

**Found by the rerun (ONR-163):** a lead is told to stop and wait for the review result, but a PASS, or findings on the last allowed round, sent it nothing. Both leads waited forever, which is the "static" crew the owner saw. Fixed in `88d4a94f`: every settled round now tells the lead how it ended.

**Reviews of the suite (Codex rounds 2 and 3, forwarded by the ONR-149 lane), fixed in `953fd590` and `88d4a94f`:**
- The cache copy now stages every file before publishing.
- The timings are now completion-driven: copy plus OpenCode start takes 0.99 s.
- Delivery needs proof, not just an empty queue.
- A failed `roof ls` is never read as "nothing running".
- The first subagent proves `git status` succeeded by writing a marker.
- Another worktree's write is not a main-checkout write.

## Final run · 22:55 · dev 2.2.6-dev.19+fbe807b2 (everything from tonight) · 45 / 46

| Case | Passed | Notes |
|---|---|---|
| C1 | 17 / 18 | Claude lead, two fenced reviewers (Antigravity PASS; Codex's session closed without a verdict, near its weekly limit). The one miss: the lead had already ended itself, so the "could not finish" outcome had no lead to reach. That is test timing, not a delivery bug. |
| C2 | 18 / 18 | Antigravity lead, Claude and Codex subagents: review back and forth, outcome delivered, the lead and its crew closed. |
| C3 | 5 / 5 | Open-weight GLM lead on Fireworks: up in seconds, asked nothing, finished. |
| C4 | 5 / 5 | Scheduled session started on time, ran its brief, ended itself. |

Fixed between runs and proven here: ONR-163 (outcome to the lead), ONR-165 (fenced reviewers only), ONR-166 (reviewer outage),
ONR-168 (Claude review fixes) and ONR-171 (reused reviewers can write their verdicts). The run held the install lock (ONR-170).

Follow-up: ONR-173. Sessions a lead starts (QA runs) are not yet tied to it.
