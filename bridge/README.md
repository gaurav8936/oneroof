# roof-bridge

A small HTTP and WebSocket front for roofd, so the One Roof iPhone app (`../ios/`) can list, start, read and answer sessions on this Mac. It's a single Python file with no dependencies, run with `/usr/bin/python3`.

- `install.sh`: copies `roof_bridge.py` to `~/Library/Application Support/One Roof/bridge/` and (re)starts the launchd agent `io.github.gaurav8936.oneroof.bridge` on port 3972. The log is `bridge.log` in the same folder.
- `pair.sh`: shows the pairing QR code (`--link` prints the link). The link carries this Mac's addresses (name.local, LAN IP, Tailscale IP) and the token (`~/.config/oneroof/bridge-token`).
- Routes:
  - `/health` (no token)
  - `/api/hello` (returns the Mac's addresses since 0.3.0)
  - `/api/sessions`: since 0.4.0 the Mac's own Sessions list (LAB-2514). Rows from `sessions.sqlite` joined to roofd
    `list` on `herdrAgent`, with the Mac's name, group (pinned · needsYou · active · next · planned · exited · dnu), tier
    (now · parked · shipped), stickers, project (`workstream`), caption, seat badge and place. Day-old exited rows are
    counted in `older` and sent only with `?older=1` (keeps the 3 s poll ~10 KB on cellular).
  - `/api/seats` (0.4.0): the Mac's New session cards (AgentAccounts.effective: Claude1, Claude2, Codex1, Kimi1, …,
    Terminal). `POST /api/sessions` takes `seat` and launches it as the Mac does: account env (`CLAUDE_CONFIG_DIR`,
    `CODEX_HOME`, …), model/args from settings, permission flags (LAB-2516). The seat of a phone-started session is kept in
    `~/Library/Application Support/One Roof/bridge/phone-seats.json`.
  - `/api/projects`
  - `/api/sessions/:id/{screen,input,interrupt,close}`
  - `GET /api/sessions/:id/terminal`: a WebSocket, attached to the session as roofd's viewer
- 0.5.0 routes (all need the token; JSON unless noted):
  - Push alerts (LAB-2658): `POST /api/devices` `{token, env: sandbox|production, name?, liveActivityToken?, kinds?:
    {needsYou, finished}}` → `{ok, devices}`; `POST /api/devices/remove` `{token}`; `GET /api/push` → `{enabled, reason?,
    devices}`. Devices live in `bridge/devices.json` (0600). Push needs `~/.config/oneroof/apns.env` (`APNS_KEY_ID`,
    `APNS_KEY_PATH` to the .p8, optional `APNS_TEAM_ID`, `APNS_TOPIC`); without it push is off and says why. A watcher
    thread diffs the board every 2 s: needs-you → "<name> needs you" (category `QUESTION`, `{sid, choices}`), Working →
    idle → "<name> finished"; a Live Activity token gets `{needs, working, top}` updates and `end` after 60 s idle. The
    JWT is signed with `openssl` and sent with `curl --http2 -K -` (secrets on stdin, never argv); one log line per push.
  - `GET /api/sessions/:id/question` (LAB-2659) → `{text, choices: [{label, text, key?, safe, freeText?}]}`; send a
    choice with `POST …/input {text, key}`. Claude/Kimi/Antigravity menus answer with the digit (Kimi adds Enter), Codex
    with its own key (`y`, `p`, `esc`), `(y/n)` prompts with y/n + Enter. `safe` only for plain yes/no/once.
  - `GET /api/sessions/:id/changes` (LAB-2661) → `{repo, branch, files: [{path, status, added, removed}]}`;
    `GET …/changes/file?path=` → `{path, diff, binary, truncated}` (vs HEAD, untracked as all-added, 200 KB cap, 400 for
    a path outside the repo). Read only (`GIT_OPTIONAL_LOCKS=0`).
  - `GET /api/search?q=` (LAB-2664) → `{results: [<board row> + {hit: {where: name|workstream|tag|caption|screen, snippet}}]}`.
  - `GET /api/sessions/:id/context` (LAB-2665) → `{workstream, objective, team, project?, tickets: [{key, title, status,
    project, url}], linear}`; `GET /api/issues?project=&q=` → `{issues: […]}` (open issues, 30 max). `POST /api/sessions`
    also takes `issue` ("Work on KEY: title" leads the prompt, label defaults to the key) and `workstream` (kept as
    `ws:<id>` in phone-seats.json). The Linear key never leaves the Mac; answers are cached 60 s.
  - `GET /api/sessions/:id/ports` (LAB-2666) → `[{port, command, pid}]`; `POST /api/preview {port}` → `{url, port,
    target, idleMinutes}`: a proxy on 3980–3999 to `127.0.0.1:<port>` (HTTP and WebSocket). The URL's `?k=` is traded
    for an HttpOnly `orpk` cookie on first visit; closes after 30 min idle.
  - `GET /api/sessions/:id/timeline[?since=<id>]` (LAB-2677) → `{agent, started, elapsed, turns, steps, last,
    milestones: [{id, kind, title, at, seconds, steps: [{id, kind, title, at, ok}]}]}` from the Claude or Codex
    transcript. `since` sends only what follows (the milestone holding it comes back `partial` with its newer and
    still-pending steps). `GET …/timeline/steps/<id>` → `{id, kind, title, at, ok, text}` (a milestone id gives the prompt).
  - `POST /api/sessions/:id/attach[?type=1]` (LAB-2682): the raw image as the body (`image/png|jpeg|heic|gif`, 20 MB
    max) → `{path, bytes, typed}`, saved to `~/Library/Caches/OneRoof/pastes/phone-<stamp>-<n>.<ext>` (HEIC → PNG);
    `type=1` types the path and a space into the session (no Enter).
  - Board rows gain `needsYou` (true even when pinned) and `elapsed` (seconds).
- Tests: `python3 -m unittest discover -s bridge/tests` (fixtures are real screens, redacted).
- Runbook: `../docs/runbooks/20261204_01_iphone-app-bridge-build-upload-and-away-from-home.md`


### 0.5.1 · the conversation itself (LAB-2684, LAB-2685)

`GET /api/sessions/<id>/conversation?m=<milestone>&around=2&compact=1` → `{agent, total, first, last, milestones: [{id, kind, title, at, text, items: [{id, kind, title, at, ok, text?}]}]}`: a window of turns around `m` with the prompt and replies in full. `compact=1` (default) leaves tool text out; the phone fetches a step with `/timeline/steps/<id>` when tapped.


### 0.6.0 · Without One Roof (LAB-2749, LAB-2750)

The bridge no longer needs One Roof. When roofd's socket (`$ROOFD_DIR/roofd.sock`) is missing or does not answer, or
when `ROOF_BACKEND=standalone` is set, the bridge serves the same API from its own built-in backend
(`standalone.py`, installed next to `roof_bridge.py`), so the iPhone app works unchanged.

- **The seam.** Every caller still uses `roofd(method, params)`. It now goes to a backend: `RoofdBackend` (One Roof's
  daemon, as before) or `StandaloneBackend` (`standalone.Engine`). Both answer roofd's methods (hello, list, create,
  info, read, input, seen, signal, close) with the same JSON shapes (Holder.info()), and both give each session a viewer
  socket that speaks roofd's holder frames. `terminal()` and the WebSocket pump did not change.
- **Built-in sessions.** One pty per session (`pty.fork`, `TERM=xterm-256color`), running the command (default: the
  login shell). A reader thread keeps a 512 KB scrollback ring, which a new viewer gets replayed, and a plain-text
  screen for `read` (escapes stripped, last 2,000 lines). Status is `working` while output arrives and `idle` after
  3 s of quiet. An agent session whose screen shows a menu is `blocked`, with the question (LAB-2659's parser). Every
  attached viewer gets the live bytes, and input from any of them goes to the pty. Resize uses `TIOCSWINSZ`: an attached
  terminal (`roof-phone`) sets the size, and the phone sets it only when no terminal is attached. Exited sessions stay
  listed for an hour or until closed. Sessions live only while the helper runs. `standalone-sessions.json` in the
  support folder records them.
- **Backend modes.** `ROOF_BACKEND=auto` (the default) uses roofd when it answers, else the built-in backend.
  `ROOF_BACKEND=standalone` always uses the built-in backend. `ROOF_BACKEND=roofd` never starts it (the 0.5 behaviour).
  With roofd running, sessions started by `roof-phone` still come from the built-in backend: `list` merges them with
  roofd's, and calls for their ids go to the built-in backend. One Roof's Mac app does not show them.
- **What degrades.** `/health` and `/api/hello` report `backend: "roofd"|"standalone"`. `/api/hello` also reports
  `linear: true|false`, which is true only when a Linear key is configured. In standalone mode `roofd` is null and
  `sessions` is the built-in count. With no `sessions.sqlite` the board has only live rows. Seats fall back to the
  default list. `/api/issues` returns `{issues: [], linear: false, message}` when there is no Linear key, and context
  returns `linear: false`. Timeline and conversation work when the agent's own transcript can be found (Claude and
  Codex, by folder and start time), and otherwise return empty. Without `~/Projects`, `/api/projects` offers the home
  folder and new sessions may start anywhere inside it.
- **Control socket.** `<support>/bridge/helper.sock` (0600) speaks roofd's control protocol, one JSON line out and one
  back. Session viewer sockets are in `<support>/bridge/s/<id>.sock`. When those paths would pass macOS's 104-byte socket
  limit, both move to `/tmp/roof-helper-<uid>-<hash>/`. `ROOF_HELPER_DIR` overrides the folder. If another helper
  already answers on the socket, it is left alone. On SIGTERM the bridge ends its sessions and removes its sockets.

#### roof-phone (the CLI)

`install.sh` copies `roof-phone` next to the bridge and links it as `~/.local/bin/roof-phone`. It also copies
`standalone.py`. The installer is path-agnostic: it needs only the three files beside it.

```
roof-phone run [--name N] [--cwd D] [-d] [cmd...]   start cmd (none = your login shell) and attach this terminal
roof-phone ls                                       the helper's sessions
roof-phone attach [id]                              attach (none = the most recent session)
roof-phone pair [--port P] [--no-qr]                pairing QR (with qrencode) or the oneroof://pair link
roof-phone status                                   helper running? version, backend, addresses, session count
roof-phone serve [--port P]                         run the bridge in this terminal (not installed)
roof-phone shell-init [zsh|bash]                    print the opt-in shell hook (0.7.0, see below)
roof-phone uninstall [--all]                        stop and remove the login item and the installed files;
                                                    the token and data stay unless --all
```

- **Detach.** Press Ctrl-\ then d. The session keeps running, and `roof-phone attach` brings it back. Ctrl-\ twice
  sends one Ctrl-\.
- **Attaching.** `run` and `attach` put the terminal in raw mode and send its size at the start and on SIGWINCH. They
  exit with the session's exit status, or 128 + the signal number. A quoted single argument (`roof-phone run "claude
  --resume"`) runs through `$SHELL -l -c`. The session gets this terminal's environment.
- **Always the helper.** `run` uses the built-in helper even when One Roof is running, so a Mac with only Claude in a
  terminal can be driven from the phone.
- **Pairing.** `pair` prints the link that `pair.sh` builds, with this Mac's addresses and the token. The link gives full
  control of your sessions, so don't share it.

### 0.7.0 · Any terminal (LAB-2751, LAB-2773, LAB-2774, LAB-2775, LAB-2752)

The phone now lists every terminal on the Mac, not only One Roof's and roof-phone's sessions: tmux sessions,
Terminal.app tabs and iTerm2 sessions join the same list, and every per-session route works on them by id.

- **One list, with a badge (T7).** Every row and `GET /api/sessions/:id` carries `source`: `oneroof` · `roof-phone`
  (the built-in helper) · `tmux` · `terminal` · `iterm`, and `stream: true|false`, true when a real byte stream exists
  (the terminal WebSocket works). `live` on a board row keeps its meaning (open, so openable on the phone); a tab is
  `live: true, stream: false`. Ids: `tmux:<server>:<session>` (`tmux:<server>:~<n>` when the name has characters a URL
  would mangle) and `tab:terminal:<window id>:<tab index>`, `tab:iterm:<session id>`. Calls are routed by prefix
  (`roofd()` → `SourceBackend`), whatever the backend mode, so they also work next to One Roof.
- **tmux (T3, `tmuxsrc.py`).** Found on PATH or in /opt/homebrew/bin, /usr/local/bin (launchd's PATH is thin). Lists
  the default server's sessions (`ROOF_TMUX_SERVERS=default,other` adds `-L` servers; `ROOF_TMUX=0` turns tmux off),
  one `list-panes -a` per server, cached 2 s; each session is its active window's active pane. Read: `capture-pane -p -J
  -S -<n>`. Input: `send-keys -l` for text, `send-keys -H` for control bytes (Enter, Esc, arrows, Ctrl-C). Status:
  `working` when the window had output in the last 3 s (or an agent's screen changed), `blocked` when an agent's screen
  shows a menu (LAB-2659's parser). Interrupt sends Ctrl-C. **Close only detaches**: the bridge's viewers end and the
  user's tmux session is never killed. **Live**: a second tmux client on a pty, `attach-session -t $n -f ignore-size`,
  framed like roofd's viewer socket over a socketpair. Nothing is typed into that client: keys go through send-keys into
  the pane, so they never reach tmux's key bindings (no prefix key from the phone). `read-only` is not used because tmux
  then refuses send-keys from outside ("client is read-only"). With ignore-size, the phone never resizes the window while
  the user has a client attached; with no other client attached, tmux sizes the window to the phone until the user
  attaches again.
- **Terminal.app and iTerm2 tabs (T5, `tabs.py`).** Through `osascript` with a 5 s timeout, one listing per running app
  every 2 s at most. An app is asked only while its process runs (`pgrep`), and the scripts begin with `if application
  … is not running then return`, so listing never launches anything. Terminal: window id, tab index, `tty`,
  `custom title`, `processes`, `busy`, `contents`. Read is `contents` (visible) up to 60 lines, else `history`. iTerm2:
  session `id`, `name`, `tty`, `is processing`, `contents`. The agent comes from the processes on the tab's tty (ps), its
  folder from `lsof`. No byte stream: `stream: false`, and the terminal WebSocket answers at once with `{"type":
  "error", "code": "no_stream"}` (the phone polls `/screen`). **Typing**: iTerm2 `write text … newline false` types the
  text as is (Enter included). Terminal.app has only `do script`, which always submits a whole line, so the bridge holds
  text until Enter arrives (or 1 s passes) and sends it as one line. Ctrl-C (key or interrupt) is SIGINT to the tab's
  foreground process group. Esc, arrows and Shift-Tab cannot reach a Terminal.app tab. Close never closes a tab. Tabs
  that only show a tmux client or `roof-phone attach` are left out (they are listed under their own source).
  **Permission**: macOS asks once ("… wants to control Terminal"); until that is allowed, osascript fails with -1743 (or
  blocks on the dialog and times out). Then there are no tabs, `/api/hello` says `permissions: {"terminalTabs":
  "needs-permission"}`, and the bridge leaves that app alone for 30 s before asking again. `ROOF_TABS=0` turns tabs
  off, and `ROOF_TAB_APPS=terminal` limits the apps.
- **Shell hook (T6, opt in).** `roof-phone shell-init [zsh|bash]` prints a snippet. Add `eval "$(roof-phone
  shell-init)"` to `~/.zshrc` yourself (the bridge never edits rc files). Every new interactive terminal then runs inside
  a helper session (`roof-phone run --hook`), live on the phone. The hook skips a shell that is already a helper session
  (`ROOF_PHONE_SESSION`, set by the built-in backend), a One Roof session (`ONEROOF_SESSION`, `ROOF_SESSION`), tmux or
  screen (`TMUX`, `STY`), SSH, Emacs, a shell with no tty, a non-interactive shell, or `ROOF_PHONE_OFF=1`. When the helper
  is not running, `run --hook` exits 75 with no output and the plain shell carries on. Detaching (Ctrl-\ d) exits 76, and
  the plain shell carries on there too. When the session's shell exits, the outer shell exits with it, so the tab closes
  as usual.
- **Agent extras without One Roof (T4).** For tmux panes, tabs and built-in shells where an agent was started by hand,
  the bridge names the agent from the processes on the tty or under the session's pid (`claude`, `codex` also when
  node runs it, `kimi`, `gemini`, …), with its start time and folder. `find_transcript` then uses the agent's start
  (`agentStarted`) instead of the session's. With no One Roof record, it also accepts the newest transcript written
  since the agent started (Claude `~/.claude*/projects/<cwd>/`, Codex `~/.codex*/sessions/…` with the same cwd), so
  timeline, conversation and question work for these sessions. A built-in shell running an agent becomes `blocked` when
  the agent shows a menu.
- **`/api/hello`** adds `sources` (what this Mac offers right now, e.g. `["oneroof", "roof-phone", "tmux",
  "terminal"]`) and `permissions: {terminalTabs: ok | needs-permission | not-running | off}`.
- **Files.** `procs.py` (one `ps` of the terminal processes, cached 2 s; `lsof` for folders), `tmuxsrc.py` and `tabs.py`
  sit next to `roof_bridge.py`. `install.sh` copies them, and `roof-phone uninstall` removes them. Tests:
  `tests/test_sources.py` uses fakes for tmux, osascript and ps, plus real-tmux tests on a private `-L` socket (skipped
  without tmux).
