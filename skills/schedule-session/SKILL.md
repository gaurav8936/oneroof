---
name: schedule-session
description: Schedule a NEW One Roof session for one task at a clock time ("schedule this for 11 pm tonight"), from the start of a session or in the middle of one. Writes a self-contained brief (objective, context from the current session, done-when, what is already approved, first step = where-are-we), creates the session in One Roof with a lead (Claude by default) and a reviewer from another family, shown as "Scheduled · 11:00 PM", started by One Roof at that time. Use whenever the owner asks to schedule, park for later, or run something tonight.
---

# schedule-session: a new session, started later by One Roof

The owner says "schedule this for 11 pm" (or "run the production release tonight"). You do not do the task now. You
write a brief that a fresh session can act on with no other context, and One Roof creates that session, marks it
**Scheduled · 11:00 PM**, and starts it at that time. Works from the start of a session or in the middle of one: when
called mid-session, the brief carries everything the task needs from this session.

Needs One Roof open on this Mac (it reads the request; check with the command in step 4, which says so if it is not).

## Steps

1. **Settle the four facts** from the owner's words (ask only if one is genuinely missing):
   - **When:** a clock time today or, if it has passed, tomorrow: `23:00`, `11pm`, `11:30 PM`.
   - **What:** one task, with its Linear issue if there is one (e.g. `ONR-110`).
   - **Where:** the repo folder it works in (default: the current repo). Never a new repo (Rule 8).
   - **Who:** lead agent (default **Claude**, on its first seat); reviewer **auto** (another family, e.g. Codex for a
     Claude lead), an agent name, or `none`.

2. **Write the brief** to `<repo>/scratchpad/scheduled/<YYYYMMDD-HHMM>_<slug>.md` (scratchpad is git-ignored, so
   private context is safe there). Use this shape, plain words, short lines:

   ```
   # <Task name> · scheduled for <time> on <date> · <issue>

   ## First
   Run the where-are-we skill for <repo> (no transcript needed), then read this brief again.

   ## Objective
   <one paragraph: what to do and why now>

   ## Context from the session that scheduled this
   <what was decided, what is done, exact branch/commit/version, links; enough to act with no other context>

   ## Approved already (do not ask again)
   <e.g. "Owner approved the production release on <date>: ship with the <skill> skill">
   Anything not listed here: stop and ask the owner on Slack instead of doing it.

   ## Done when
   <checkable end state>

   ## Report
   Send the owner a Slack milestone message when you start and when you finish (or are blocked), opening with <issue>.
   ```

3. **Show the owner** the brief's path and its Objective and Done-when lines in your reply, so they can edit the file
   before the start time (the session reads the file when it starts).

4. **Schedule it** (from this skill's folder):
   ```bash
   python3 <this-skill>/schedule.py --at 23:00 --name "<Task name>" \
     --brief-file <repo>/scratchpad/scheduled/<file>.md --folder <repo> \
     --issue <KEY> --workstream <PROJECT-CODE> --reviewer auto --done-when "<one line>"
   ```
   It prints the app's answer. `"ok": true` and "Scheduled … for 11:00 PM today" means done; anything else says why
   (One Roof not open, an agent turned off, a bad time) and nothing was scheduled.

5. **Wake the Mac:** the command also writes `wake-<date>.sh` next to the brief. Waking needs the owner's password, so
   never run it yourself: give the owner the one line it printed (`bash <path>`) to run in the macOS Terminal app. The
   `!` prefix in an agent session cannot ask for a password, so `sudo` fails there. Without it, a Mac asleep at the
   start time runs nothing; One Roof then shows the session as missed with "run now?".

6. **Tell the owner** in two or three short lines: the session's name, "Scheduled · <time>" in the session list (and
   Board › Tonight), the brief's path, the wake line, and that they can reschedule, start now or cancel from the row.
   Add a comment to the Linear issue with the same facts.

## Rules

- **One task per scheduled session.** Two tasks: two sessions, two briefs.
- **Nothing beyond what is approved.** A scheduled session runs unattended: the brief lists exactly what the owner
  approved (with the date); everything else waits for the owner.
- **Do not start the work now** and do not start the session yourself; One Roof starts it at the time.
- **Briefs never go in a public repo's tracked files.** Keep them in `scratchpad/`.
