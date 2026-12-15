# Reviewers stay with the conversation; reviewers end with their parent, however it ended

**Status:** accepted (owner, 2026-12-15) · **Date:** 2026-12-15 · **Workstream:** ONR-REVIEW-SESSIONS · **Issues:** ONR-56, ONR-62, ONR-55

> **One line:** one reviewer session per (primary session, reviewer agent) for the whole conversation, and every reviewer or helper closes when its parent ends, by any path.

Supersedes two parts of [20261214_01_review-sessions.md](20261214_01_review-sessions.md): "one reviewer thread per task" and "closing a parent closes its reviewers" (which only covered the Mac's own buttons).

## Context
On 2026-12-15 the owner saw three Codex reviewer sessions pile up under one primary, and four reviewers keep running after their parent was closed.
- Reviewers were reused only within one review run. A new run, three rounds used (`contextFull`) or the same findings twice (`deadlock`) opened a new session.
- The ONR-47 cascade ran only from the Mac's Close popover, Decisions, Inbox, Remove and Delete forever. An agent that exited (`/exit`, the iPhone's power button, a bridge close, a crash) left its reviewers running, shown indented under an unrelated row.

## Decisions
1. **Reviewer continuity (ONR-56).** The reviewer for an agent is looked up across every run of the primary: the newest live one on record, then any live review child of that agent (`ReviewSessionPolicy.standingReviewer`). Rounds used and repeated findings no longer open a new session. A new reviewer session opens only when: there is none yet, the reviewer ended, a different agent is wanted, the scope changed, or the owner asks for a fresh reviewer.
2. **End with the parent, any path (ONR-62).** Every 15 s, `ParentEndedSweep` closes the agent subtree of a parent whose agent has been gone for 60 s. An idle parent still has its agent and never counts. Plain terminals are never swept. Nothing is swept while the restart offer is open.
3. **No false nesting (ONR-55).** A row is drawn indented only under a parent that is on the list.

## Consequences
- Reviewer context can grow long. If that becomes a problem, the owner's "fresh reviewer" button is the remedy, not an automatic respawn.
- A reviewer still working when its coder exits is closed after the 60 s grace. The owner chose that.
