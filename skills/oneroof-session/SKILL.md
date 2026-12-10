---
name: oneroof-session
description: Drive One Roof sessions from inside one, with `roof session`. Start a side session (a dev server, a test watcher), wait until it is ready, read its screen, type into it, and end it. Use when a task needs a long-running process next to you, or the output of another session you started.
---

# oneroof-session: drive One Roof sessions

You are running inside a One Roof session when `ONEROOF_SESSION` is set: that is your session's id. `roof session` (the same as `roofd ctl`) lets you open and use other sessions, the way a person opens a new terminal tab.

## Commands

| Command | What it does |
|---|---|
| `roof session ls [--json]` | every session: id, label, agent, status, parent |
| `roof session run --label dev [--cwd DIR] -- npm run dev` | start a session as **your child**; prints its id |
| `roof session wait dev --for-port` | wait until it listens on a TCP port; prints the port |
| `roof session wait dev --for-text "ready in"` | wait until its screen matches a regular expression |
| `roof session wait dev --for-idle` / `--for-exit` | wait until it is quiet, or until it ends |
| `roof session capture dev [--lines 60] [--json]` | read its screen |
| `roof session send dev "q" [--submit]` | type into it (`--submit` presses Enter) |
| `roof session kill dev` | end it |
| `roof session info dev` | everything roofd knows about it |

`<s>` is an id, a label, or `self`. Every `wait` takes `--timeout SEC` (default 300).

## Rules

- **Clean up what you open:** `kill` every session you started before you finish, unless the owner asked you to leave it running.
- **You may change only your own session and the ones you started.** `send` or `kill` on any other session exits 5 ("not yours"). Do not work around it: ask the owner. Reading (`capture`, `info`, `ls`) is always allowed.
- Sessions you start show in One Roof under your row, so the owner sees them.
- Prefer `wait` over `sleep`: it returns as soon as the thing happens.

## Exit codes

0 ok · 1 failed · 2 usage · 3 no such session (or a label naming several) · 4 roofd not reachable · 5 not yours to change · 124 timed out

## Example: run the app, check it, stop it

```sh
roof session run --label web -- npm run dev
port=$(roof session wait web --for-port --timeout 120)
curl -s "http://localhost:$port/health"
roof session capture web --lines 40     # read the server log if the check failed
roof session kill web
```
