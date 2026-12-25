# One Roof baseline validation, 2026-12-17

**Status:** DONE · **Date:** 2026-12-17 · **Workstream:** ONR-BUGS-AND-ASKS

> **One line:** every fix and feature of the 2026-12-17 baseline was tested in real One Roof sessions on the dev build `2.2.6-dev.13+0e455aad`; the headline features pass (companions start with their lead, leads start in Auto, reviewers are reused, the helper cap holds, everything closes with its lead, scheduling runs by itself), and testing found and fixed six more bugs, including a P0 freeze.

## What was tested, and how

Sessions were started the way the iPad and the `schedule-session` skill start them (the app's request folder), watched through the session store and `roofd`, and judged by checks written before the run. Test sessions worked only in two throwaway worktrees of this repo; nothing they committed was landed.

| Test | What it proves | Result |
|---|---|---|
| **T1** crew standby | ONR-115 companions start with the lead · ONR-112 the lead starts in Auto · ONR-108 the companion runs in its fence · round 1 reuses the standby reviewer · a verdict comes back | **Pass** on everything it claims: the Codex reviewer existed **3 s** after the lead, before any change, inside its companion fence; the lead launched with `--permission-mode auto`; round 1 went to that same reviewer session (no second reviewer row); a verdict came back. See *Found* for what it reviewed. |
| **T2** work elsewhere | ONR-116 a lead started at `~/Projects` (not a repo) that commits elsewhere with `git -C` is reviewed | **Pass**: standby reviewer at launch, the commit was found, round 1 ran in the standby reviewer and returned a verdict. |
| **T3** helpers | ONR-121 `roof` is on the session's PATH · ONR-86 the helper cap (2) holds · ONR-117 helpers and `roof session run` children close with the lead | **6/6**: `roof` found; a sleeper and two Codex helpers started; the third delegate was refused ("at most 2 helpers"); the lead ended itself; every child closed within about 80 s. |
| **T4** scheduling | ONR-111 the `schedule-session` command schedules a new session; it shows as scheduled; One Roof starts it by itself; it runs its brief | **6/6**: scheduled for 2:08 PM, stored, not running before its time, started by One Roof at **14:08:27**, printed its brief's line, and the schedule recorded the run. |
| **T6** keep data | ONR-101 every Claude account keeps conversations forever; telemetry keeps spans | **2/2**: all six Claude homes at `cleanupPeriodDays = 36500`. |
| **T7** Rule 8 | agents cannot create a git repo | **2/2**: `git init` and `gh repo create` refused (exit 65). |

Builds: the release smoke passed every unit test and 14 of 18 gesture journeys on each build; the four drag and swipe journeys (G6, G7, G10, G17) fail identically on the build that was already installed, so they are this Mac, not the code (ONR-107).

## Found by testing, and fixed

| Issue | What happened | Fix |
|---|---|---|
| **ONR-122 (P0)** | A red foundations check opened a **modal dialog**, which stopped every timer in the app: no requests, no review loops, no standby companions, and a scheduled 11 PM run would have waited all night. The red check itself came from One Roof's trust entries being read as MCP "drift" in Codex's config. | Launches nobody is watching start anyway with a notice; owner launches ask in a window sheet. The MCP check accepts other tables after its block. |
| **ONR-121** | The delegation instructions name `roof session delegate`, but no session had a `roof` command. | `roofd` answers as `roof`; every session has it on its PATH. |
| ONR-111 | The `schedule-session` command looked for the app in the release data folder and said One Roof was closed. | It uses the app's own folder; its test now runs under controlled variables (a review finding). |
| ONR-118 | A request for "up to 1 helper" (a choice New Session offers) was read as off. | Requests accept 1, 2, 3 or 5. |
| ONR-116 | A session started inside a worktree was watched in the main checkout. | The worktree itself is a review target. |
| Workspace hook | A Stop hook scanned every repo inside each session's turn; five copies ran at once and kept leads "working" for up to 10 minutes, which also held their reviews. | The hook claims the hour, runs one scan at a time, detached (and, after a review finding, really scans). |

## Still open

- **ONR-129:** reviews count other sessions' commits as this session's when they share a repo or project code. In this run the standby reviewers reviewed the day's other landings instead of the one-line test commits. Proposal: mark each agent commit with its session and review only those.
- **ONR-107:** four gesture journeys fail on this Mac.
- The last fixes (ONR-116 worktree target, the helper cap of 1, the schedule test) are on the live branch after `0e455aad`; they ship with the next release.

## Evidence

Run logs, results and every check's evidence are kept outside the repo, in the session scratchpad (`scratchpad/validation/`, git-ignored). The test plan for a person is `docs/projects/onr-scope/test-plan-20261217.md`.
