# Review sessions: one reviewer thread per task, two reviewers by default, closing a parent closes its reviewers

**Date:** 2026-12-14 · **Status:** accepted (owner asked for the design to be decided and built) · **Issues:** ONR-44, ONR-45, ONR-46, ONR-47, ONR-48

## Context
The adversarial review loop (LAB-3139, ONR-19) opened a new reviewer session every round, took a lot of room in the session list, and left its reviewers running when the coder's session was closed. The owner asked (2026-12-14) for: reviews that fold away, a view of how the agents connected, closing a parent to close its reviewers, clear rules for when a review needs its own session, and two different agents reviewing at the same time.

## Decisions
1. **One reviewer thread per task (ONR-44).** Round after round, the same reviewer session gets the next round's prompt in its live conversation. A new reviewer session opens only when one of these holds, checked in this order, and the reason is recorded on the round:
   - you asked for a fresh reviewer (popover: "Fresh reviewer next round");
   - first round of the task;
   - the previous reviewer session ended;
   - a different reviewer agent was chosen;
   - the work under review changed scope;
   - the reviewer already did 3 rounds (`ReviewSessionPolicy.maxRoundsPerReviewerSession`, fresh context);
   - the same findings came back twice (deadlock: a fresh judge).
2. **Two reviewers by default (ONR-48).** New Session's "Two reviewers" is on by default. The second reviewer is a vendor different from the coder and from the first reviewer (Codex, Claude, Antigravity, Kimi order), else the round runs with one. Both review at the same time, each writing its own verdict file. The round is FINDINGS if either found something, ERROR if either failed, PASS only when both passed; findings at the same `file:line` from both are named at the top of the merged verdict.
3. **Closing a parent closes what it started (ONR-47).** The owner's own Close (confirm dialog, ⌘W, Decisions, Inbox) and Delete stop the review loop and end every live agent session under it (reviewers, helpers, theirs). The dialog names them. Plain terminals stay (they are the owner's shells). The quiet rules (idle close, close finished) never cascade, because a reviewer may still be working after its coder went idle.
4. **Reviews fold (ONR-45).** In the session list, a parent's review sessions fold to one line ("Reviews · n sessions · round r/m · VERDICT"), open on click, and the choice is remembered. In the review popover each round is one line, opening to its summary and each reviewer's verdict and session note.
5. **Agent Analysis (ONR-46).** An "Agents" tab beside the Viewer (shown when the session is part of a tree) opens the tree from its root (primary → helpers → reviewers, with role, agent, status and rounds) and a timeline (started, review asked, verdict, findings sent back). Built from the live board and the root's review rounds by `AgentTrace`; nothing is invented.

## Consequences
- Old sessions decode unchanged (new fields are optional); a session saved before this has one reviewer and no per-reviewer records.
- A reused reviewer can look "done" for a moment after the new round is sent; a reviewer counts as finished without a verdict only 90 s after the round started.
- Code: `app/Sources/OneRoofCore/ReviewSessions.swift` (pure, 15 tests in `ReviewSessionsTests`), `AppModel+ReviewOrchestrator.swift`, `AppModel.swift` (cascade), `V2SessionColumn.swift` (fold), `V2SessionTabs.swift` (popover, Agents tab), `AgentAnalysisView.swift`.
