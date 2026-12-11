# Decision: Flashback's session archive and nightly run live on the Mac

**Status:** DECIDED (owner, 2026-12-10: "Mac only") · **Date:** 2026-12-10 · **Workstream:** LAB-ONEROOF-v2.2.0 · **Linear:** LAB-2960 (umbrella LAB-2953)

> **One line:** Option A. The session archive, the nightly digest, the learnings ledger and the drift rules all live in One Roof's Application Support folder on the Mac, and a One Roof loop builds the digest. Nothing is uploaded.

## Context

Home › Flashback (LAB-2953) needs a durable record of every agent session, because the agents' own transcripts rotate and move. It also needs a nightly run that turns the last 24 hours into a digest Home can read at once. The question was where those two live.

## Options

| Option | For | Against |
|---|---|---|
| **A. Mac only** | simplest; private by construction; no new service | one Mac's view only; iPad and iPhone see it only through the bridge |
| B. Mac archive, digest mirrored to a hosted tenant | the digest reachable away from the Mac | another copy to secure; waits on the mirror agent |
| C. Archive hosted (redacted transcripts uploaded) | several Macs or a team later | transcripts leave the Mac |

## Decision

**A**, by the owner. In detail:

- **Where:** `~/Library/Application Support/One Roof/flashback/` holds:
  - `archive.sqlite`: one row per session, with a pointer to the transcript, never a copy
  - `digest/<yyyy-mm-dd>.json`
  - `learnings.json`
  - `rules.json`: the drift rules, yours to edit
- **Who runs it:**
  - The app archives new transcripts every 15 minutes, reading them only.
  - The `flashback-nightly` loop (Mine, roofd, 05:00) runs the bundled `oneroof-flashback digest`. The app registers the loop once, and it can be run now from Loops.
- **Redaction:** keys, tokens, passwords in URLs, private keys and emails are taken out before anything is stored. This sits behind a small protocol (`FlashbackRedacting`), so the observability lane's `Redactor` can replace the built-in patterns.
- **Retention:**
  - The archive keeps its rows; it holds pointers and short text, not transcripts.
  - Digests and the ledger are kept.
  - The proposed 90-day transcript and 30-day scrollback retention does not apply, because nothing is copied. Revisit it if scrollback snapshots are added (LAB-2954 follow-up).
- **Cost:** the digest is deterministic and free. The optional model summary has a hard cap of $0.25 a night (`FlashbackCostCap`), and it is not connected in 2.2.0.
- **Not in 2.2.0:** iPad and iPhone reading the digest through the bridge, and mirroring the digest to a hosted tenant (option B). Both are tracked as follow-ups.

## Consequences

- One Mac's work only: sessions run on another machine are not in the digest.
- Privacy holds by construction: the public repo carries only code and synthetic golden days.
