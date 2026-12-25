# Review rounds start only for the session's own work

**Date:** 2026-12-19 · **Issue:** ONR-210 · **Status:** fixed in a worktree (`afd44844`), not landed yet

> **One line:** a review round used to start whenever any file changed after the session launched, in any repo the
> session reached. Now only the session's own files and commits count, so a scan's reports or another session's
> edits never start one.

## What the owner saw (2026-12-19)

The ONR-176 lead session got more than 50 identical "Round 1/3 — PASS" reviews in a row. Each one was a full
Antigravity run, and each reviewer said nothing from this session had changed. There were three triggers:

| Trigger | Example |
|---|---|
| Files another process wrote | launchd's daily security scan wrote JSON under `_common/security/reports/<stamp>_dast-daily/` |
| Another session's commits | `_common` `56dac90`, `1540513`, `b4bacf7`; AE `e09d37d9` |
| A round with no visible change | round 19 |

## Why it happened

`inspectGitDiff` (`app/Sources/OneRoof/AppModel+ReviewOrchestrator.swift`) treated every tracked or untracked file
modified after launch as the session's work, in every repo the review covered. The session had written a handoff in
`_common`, so `_common` was covered, and every new scan report changed the fingerprint. Another session's
uncommitted edits counted too. When that session committed, they left the diff, the fingerprint changed again, and
a new round started.

## The rule now (`ReviewTargets.Ownership`, `ownPaths`, `SessionWork`)

| Repo | Uncommitted files that count |
|---|---|
| The linked worktree the session started in | every file changed since launch (nobody else writes there) |
| The shared checkout the session started in | the files One Roof saw it write; every changed file only when it saw none (an agent whose edits it cannot read) |
| Any other repo (a file written there, a commit there) | only the files it wrote |

The session's own commits (by ticket, workstream or thread trailer) start a round in every repo, as before. The
start repo's baseline at round 0 uses the same rule, so the first comparison is like for like.

**Trade-off:** if a session in a shared checkout edits a file with a shell command, after One Roof has seen it write
other files, that file is reviewed only once it is committed. One Roof cannot tell a shell edit from another
process's edit.

## Evidence

- `ReviewOwnWorkTests`, 8 tests:
  - which repos count as the session's own
  - scan reports ignored, while the session's handoff still counts
  - each start-folder case
  - path normalisation
  - a real git repo (the done-when): after a PASS, a scan report → no change; another session's commit → no change;
    the session's own commit → change
- Existing review suites still pass: ReviewTargets, ReviewPerChange, ONR19ReviewAndRoute and ReviewGate (34 tests).
- Full app suite: see the landing commit.

## Open items

- Round 19 (no change anywhere) has no proven cause. The most likely cause is the same foreign-file churn. Watch for
  it after this ships.
