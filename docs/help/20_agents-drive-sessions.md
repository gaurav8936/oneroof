# One Roof help: agents drive sessions, exact status, resume after a restart

**Status:** LIVE (next release) · **Date:** 2026-12-09

> **One line:** agents can open their own side sessions (a dev server, a test watcher), wait for them, read them and close them with `roof session`; programs that report their own status show it exactly; after the Mac restarts, One Roof offers to bring your agents back in the same conversation.

## Goal

An agent shouldn't need you to open a terminal for it, and you shouldn't have to rebuild your sessions after a restart. These features come from comparing One Roof with Rex, a terminal from the Ghostty team (`docs/reports/20261209_01_one-roof-vs-rex-feature-comparison.md`).

## Agents drive sessions: `roof session`

Inside any One Roof session an agent can run:

| Command | What it does |
|---|---|
| `roof session run --label web -- npm run dev` | starts a side session; it shows in One Roof **under the agent's row** |
| `roof session wait web --for-port` | waits until it listens on a port, and prints the port |
| `roof session wait web --for-text "ready"` · `--for-idle` · `--for-exit` | waits for text on its screen, for quiet, or for its end |
| `roof session capture web` | reads its screen |
| `roof session send web q --submit` | types into it |
| `roof session kill web` | ends it |
| `roof session ls` · `info web` | lists sessions, or shows everything about one |

**What an agent may change:** only its own session and the sessions it started. Typing into or closing any other session is refused (exit code 5) and never done quietly. Reading is always allowed. Agents learn all this from the `oneroof-session` skill and a line at the start of every Claude session. `roof install` puts both in place.

`roof api list` and `roof api describe <name>` print every command and method with its parameters and an example.

## What happened, as a stream: `roof events`

`roof events` prints what happens in your sessions as it happens:

- a session started;
- its status changed (working, needs you, done);
- a program reported its progress;
- a port opened or closed;
- a session ended.

Add `--json` for scripts, `--session web` for one session, or `--kind session.port` for one kind.

**Loops can start on these.** In a loop's trigger, choose **session.exited**, **session.blocked**, **session.done** or **session.port**. These fire only while Settings › Allow scheduled runs is on.

## Links a program opens land in the Viewer

`gh auth login --web`, a dev server that opens its own page, and Python's `webbrowser` all go to the **session's Viewer** instead of a separate browser window. If One Roof isn't open, they go to your default browser as before. To keep your own browser for a session, start it with `ONEROOF_KEEP_BROWSER=1`.

A link like `oneroof://web?url=http://localhost:3000&session=web` opens a page in a session's Viewer.

## Exact status from programs that report it

Some programs say what they're doing through the open Program Status Protocol (OSC 7501): Codex, Antigravity and Kimi do today. One Roof then shows their exact state (working, needs you on a permission or a question, done, failed) and their own words and progress on the row ("Running tests · 42%"). It doesn't have to guess from the screen. A plain terminal running such a program (a build, a deploy) gets a status too.

## After a restart: Resume sessions

When the Mac restarts, its running sessions stop. Next time One Roof opens, it shows **Resume sessions**, listing the agents the restart cut off:

- **Claude and Codex** continue the same conversation, with the same seat, folder and arguments.
- **Other agents** start again in their folder.
- **Untick** any you don't want back.
- **Full permission:** a session that ran in Full comes back in **Manual** unless you tick **Keep Full** on its row.
- **Closed on purpose:** sessions you closed before the restart are never offered.
- **Once only:** the list is offered once per restart.

## Terminal keys

| Keys | What they do |
|---|---|
| ⇧⌘↑ / ⇧⌘↓ | jump to the previous / next shell prompt |
| ⌘↑ / ⌘↓ | the top / the live bottom (unchanged) |
| ⌥⌘[ / ⌥⌘] | Back / Forward through the sessions you looked at in this window |

Each terminal now keeps 32 MB of scrollback (was 8 MB). A full one uses about 37 MB of memory.

## Your own ⌘K actions

Put a script in `~/.config/oneroof/actions/`, make it executable (`chmod +x`), and give it a name in its first lines:

```sh
#!/bin/zsh
# title: Open a PR for this branch
# description: gh pr create --fill
gh pr create --fill
```

It shows in ⌘K. Choosing it types the script into the selected session's run terminal, in its repo. One Roof never presses Return for you: you read the command and press Return yourself.
