# Review dialogue: a standing reviewer, a two-way thread, and findings every agent can see

**Status:** Proposed · **Date:** 2026-12-13 · **Workstream:** ONR-19

> **One line:** Turn the adversarial review from three one-shot handoffs into one ongoing conversation between the coder and a single reviewer per session, re-armed for each deliverable, with findings saved where every agent already looks.

## Why

Round 1 of the first live run (session 1218C015, 13 Dec) showed four gaps on top of the six fixed in `ae162f68`:

1. **The reviewer never started by itself.** roofd typed the prompt into Codex and sent Enter 0.15 s later. Codex most likely took the burst as a paste, so Enter became a new line. The retry 45 s later typed the whole prompt again. The owner had to press Enter (about 100 s idle).
2. **It's one-shot, not a dialogue.** Each round is a new reviewer with no memory. The only channels are the opening prompt, `verdict.md`, and findings typed into the coder (cut at 4,000 characters). The coder can't ask for a review or dispute a finding.
3. **The limit is per session.** A PASS, or 3 rounds, ends the loop for the whole session, so later deliverables are never reviewed.
4. **Findings are lost.** `scratchpad/` is git-ignored, so no other agent or later session ever sees them.

## What changes

### 1 · Messages that always submit (roofd, `Holder.deliverOpening`, and the same path for `send`)
- Send multi-line text as one bracketed paste (`ESC[200~ … ESC[201~`).
- Press Enter only after the paste is echoed, with a wait that grows with the text's length (at least 0.5 s).
- Count it as sent only when the agent's status turns `working`.
- On a retry, send **Enter only**. Never type the text a second time.
- **Done when:** a 3–6 KB prompt starts Codex, Claude and Kimi with no key pressed, 10 times out of 10, and roofd's trace shows a single copy of the text.

### 2 · One standing reviewer per coding session
- The first review starts a reviewer session as today. Later rounds are sent into that **same** session with `roof session send`, so it remembers what it found.
- If the reviewer exited or ran out of context, start a new one with the thread (below) as its opening.
- **Done when:** round 2's reviewer quotes round 1's findings by number without reading `verdict.md` itself.

### 3 · A two-way thread
- `review-loops/<session>/thread.md` is append-only, one entry per message: `REQUEST`, `FINDINGS`, `REPLY` (fixed / false positive, with `file:line` evidence), `RECHECK`, `PASS`.
- **The coder can ask for a review.** New `roof review request "<what to check>"` triggers a round on demand, instead of only after a turn with a diff.
- **The coder can reply.** `roof review reply <n> fixed|false-positive "<evidence>"` goes to the same reviewer, which confirms or holds each item.
- Findings sent to the coder are a short list plus the thread's path. No more 4,000-character cut.
- **Done when:** a test session shows request → findings → a reply disputing one item → the reviewer accepting it → PASS, all in one thread.

### 4 · A round limit per deliverable
- A deliverable is the coder's change since the last PASS (the baseline fingerprint from `ae162f68` moves forward at each PASS).
- After a PASS, the loop re-arms for the next deliverable instead of ending.
- The round limit applies to each deliverable. There is also a total cap per session (default 9) so a long session can't run up quota.
- **Done when:** a session with two separate changes gets two reviews, each with its own round count.

### 5 · Findings every agent can see
- **Linear:** when a round ends, One Roof posts the verdict summary and the thread's path as a comment on the session's issue (when the session has one).
- **The start-of-session brief:** adds "Open review findings on this repo" (unresolved items from any session, with the issue key), so a new Codex or Kimi session sees them before touching the code.
- **Gotchas:** a finding marked as "recurring" becomes `docs/gotchas/<date>_<symptom>.md` in that repo. Agents already read these.
- **Done when:** a new Kimi session in `labs/oneroof` shows an open finding from a Codex review in its first screen.

## Order and size

| Step | What | Size | Depends on |
|---|---|---|---|
| A | 1 · messages that always submit | small (roofd + tests) | — |
| B | 4 · limit per deliverable | small (core state + tests) | `ae162f68` |
| C | 2 + 3 · standing reviewer + thread + `roof review` | medium | A |
| D | 5 · Linear comment + brief + gotchas | medium | C |

Each step ships as its own dev release, after the Hermes session's release has finished. Never push or merge without the owner.

## Out of scope

- **Forcing a cap on the helpers the lead launches.** For now the label tells the truth (`ae162f68`); a hard cap would be a separate issue.
- **Reviewers running open-weight models.** That waits until the price-check unblock is confirmed.
- **Sharing memory between agents.** Every agent keeps its own memory; the thread, Linear and gotchas are the shared layer.
