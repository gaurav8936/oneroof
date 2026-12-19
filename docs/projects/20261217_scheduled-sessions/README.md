# Scheduled sessions: a new session for one task, started later by One Roof

**Status:** SHIPPED (dev) · **Date:** 2026-12-17 · **Workstream:** ONR-BUGS-AND-ASKS (ONR-111)

> **One line:** any agent, at the start of a session or in the middle of one, can ask One Roof for a NEW session that starts by itself at a clock time ("11pm"): the `schedule-session` skill writes the brief, the app saves the session as "Scheduled · 11:00 PM", and the schedule starts it with the brief as its opening message.

## Why

Follow-on work with no reason to run now (the owner's example: tonight's production release) should run in a quiet period, as its own session, with everything it needs written down. Before this, only a person could plan a session for later (New Session › Save for tonight, Board › Tonight), and only at a fixed 2:00 AM.

## How it works

1. **The skill** (the `schedule-session` card: `labs-agentic-engineering/content/cards/rhythms/schedule-session/SKILL.md`, moved there by ONR-203): settles when, what, where and who (lead Claude by default, a reviewer from another family), and writes a self-contained brief in the repo's `scratchpad/scheduled/` (git-ignored): first step where-are-we, objective, context from the calling session, what is already approved, done-when, Slack reporting.
2. **The request** (`bridge/schedule_session.py` → `bridge/macrequests.py`): writes `session.schedule` into the app's request folder (`~/Library/Application Support/One Roof/phone-requests/`, the same path the iPad uses) and waits for the answer. Arguments: agent, folder, name, prompt (points at the brief, and carries it when short), at, review/reviewer, issue, workstream, doneWhen.
3. **The app** (`AppModel+PhoneRequests.swift` `scheduleSessionFromRequest`): reads the time with `ScheduleTime.parse` ("23:00", "2300", "11pm", "11:30 PM"), saves a new session through the same code as a session started from the iPad (crew included), and schedules it as a one-off at the next occurrence of that time. The row reads **Scheduled · 11:00 PM** (`ScheduleClock.rowLabel`) and sits in Board › Tonight, where the owner can change the time, start it now or remove it.
4. **At the time**, the existing scheduler starts it (the app while it is open, or roofd with Settings › Allow scheduled runs on). The session is marked as one nobody is watching (ONR-122), so a red foundations check never stops it on a dialog.
5. **Waking the Mac** needs the owner's password: the command writes a one-line `wake-<date>.sh` next to the brief (`sudo pmset schedule wake`, five minutes before); the owner runs it. An asleep Mac runs nothing and the row shows the run as missed.

## Decisions

- **Name:** `schedule-session`. **Brief:** shown to the owner in the reply (path, objective, done-when) and editable until the start; the session reads the file when it starts.
- **Defaults:** Claude lead on its first seat, a reviewer from another family; `--reviewer none` for none.
- **Times only, not dates:** one-offs at the next occurrence of a clock time (today, or tomorrow if it has passed). Dates are a later step.
- **Guardrails:** one task per session; the brief lists exactly what the owner approved, with its date; anything else waits for the owner.

## Proof

- Unit: `ScheduleSessionTests` (time parsing, today/tomorrow, the row label, the action), `bridge/tests/test_schedule_session.py` (the command against a stand-in app, the app folder under controlled variables).
- Live (2026-12-17, dev `2.2.6-dev.13+0e455aad`): scheduled for 2:08 PM, not running before, started by One Roof at 14:08:27, ran its brief, schedule recorded the run (`docs/reports/onr-20261217-baseline-validation/`).
- First real use: the ONR-110 production release, scheduled for 23:00 on 2026-12-17.
