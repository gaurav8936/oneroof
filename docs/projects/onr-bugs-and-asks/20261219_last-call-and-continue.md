# Last call and continue: close a session, start the next one with the same setup

**Date:** 2026-12-19 · **Issue:** ONR-202 · **Status:** live on 2.2.6-dev.26+e9350800; proved end to end 2026-12-19 (dry run + one real continuation)

> **One line:** "last call and continue N" runs a full last call, then One Roof starts the next session with this session's setup and the handoff as its brief; the new session may continue N − 1 more times, the last one ends with a plain last call, so a chain always ends.

## What the owner asked for (2026-12-19)

> "A skill that you can initiate from a session like this, and it will create a new session. It'll invoke the last call
> and then create the next session with specific instructions or leftover tasks from this session, and effectively
> just continue on … I should be able to specify, let's say, 3 times, which means that the next session also will
> invoke the last call and continue, and the session after that. That way, it doesn't become indefinite."

Also: the new session copies the current one's setup (lead agent, subagents, companions …), and the owner can name a
different lead or reviewer.

## How it works

| Piece | Where | What it does |
|---|---|---|
| The skill | `labs/labs-agentic-engineering/content/cards/rhythms/last-call-and-continue/` | Settle N and overrides → run `last-call` in full → dry run → start → report |
| The command | `labs/oneroof/bridge/continue_session.py` | Checks the handoff (non-empty, inside `~/Projects`), N in 1..10, builds the opening message, sends `session.continue` for `$ONEROOF_SESSION` |
| The request | `bridge/macrequests.py` → `~/Library/Application Support/One Roof/phone-requests/` | The same folder the iPhone and iPad use; the app must be open |
| The app action | `app/Sources/OneRoof/AppModel+PhoneRequests.swift` · `continueSessionFromRequest` | Finds the session (app id or runtime id), applies overrides, pins the engine, starts the session (or answers a dry run) |
| The rules | `app/Sources/OneRoofCore/SessionContinuation.swift` | What is copied, what starts fresh, refusals, the chain bound, the summary line |

**Copied (the setup):** lead agent, seat, model, open-weight connection, permission mode and flags, extra arguments,
folder, workstream, issue(s), tags; the review loop (reviewer and its model, second reviewer, rounds, timeout), the
Crew (companions), helpers (cap, roster, metered setting) and the engine.

**Started fresh (the run):** the opening message (points at the handoff), rounds and review phase, baselines and
fingerprints, verdicts, engine decisions and notices, written files, queued messages, the conversation.

**Overrides:** `--lead` (+ `--lead-model`, `--seat`): everything tied to the old lead is chosen again (seat, model,
permission mode, helper roster). `--reviewer` (+ `--reviewer-model`) or `--no-review`. `--name`.

**Refused:** an empty handoff, a lead that would review itself (or be its own second reviewer), an agent turned off in
Settings, a missing folder, N outside 1..10.

## The chain

`--times N` = sessions still to come, counting the one being started. The new session's opening says either
"run last-call-and-continue with --times N−1 when the work is done" or, at 0, "run a plain last call; do NOT continue".
Its notes record the same ("Chain: it may continue 2 more times …" / "this is the last session"). The count only goes
down and is capped at 10 in both the command and the app.

## Evidence

- `SessionContinuationTests`: 10 passed (copy, fresh run, new lead, reviewer override and review off, self-review
  refused, empty opening refused, chain bounded and recorded, names, summary).
- `bridge/tests/test_continue_session.py`: 9 passed (helper allow-list, chain arithmetic for every N, the opening at
  N−1 > 0 and at 0, overrides, a stand-in app end to end, refusals that never write a request).
- Landed: One Roof `6fceb597`, card `d8abc66e`. The skill is linked in all 15 agent skills folders.
- **Live (2026-12-19, dev.26+e9350800, installed with the full smoke: unit 910 s, gestures 37/37):** `app.json` offers
  `session.continue`. A dry run from the ONR-176 lead session returned "Would start … · continued: lead Claude · Claude1 ·
  reviewer Antigravity, 3 rounds per change · 1 companion · engine langgraph · permissions auto". A real continuation
  (`--times 1`, a small test brief) started `roof-1b31d354` "ONR-202 chain test": stored as Claude · Claude1 · permission
  auto · same folder · reviewer agy · 3 rounds · engine langgraph · 1 companion · phase awaitingDeliverable · round 0;
  notes "Chain: this is the last session; it ends with a plain last call"; One Roof launched its Antigravity reviewer
  session (`roof-0fe60da3`) by itself.

## Open items

- **ONR-204:** the card's narration (pending with the other moved cards; the OpenAI key is at its spend limit).
- `bridge/tests/test_runplace.py::Loops::test_list_merges_one_roof_and_kit_with_week` fails on the untouched checkout
  too; unrelated to this work.
