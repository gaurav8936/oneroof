# roof-bridge

A small HTTP and WebSocket front for roofd, so the One Roof iPhone app (`../ios/`) can list, start, read and answer sessions on this Mac. Python standard library only, run with `/usr/bin/python3`; since 0.8.0 its crypto comes from a small CryptoKit co-process (`seal/roof-seal.swift`, see § 0.8.0).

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

### 0.8.0 · Keys, revoke, audit (LAB-2776, LAB-2777, LAB-2778)

Each iPhone gets its own key; requests and the live view are sealed end to end; the Mac lists and revokes phones and
keeps a log of every phone action. Design: `docs/strategy/20261205_01_iphone-gaps-features-and-relay.md` § 3.4. The
relay (S3/S4) is not built: this is the direct path only, with the same frames a relay would carry.

**Decisions** (recorded here; the recommended ones from the design brief):

1. **Crypto on the Mac = CryptoKit, through `roof-seal`.** Python 3.9's standard library has no X25519 or
   ChaCha20-Poly1305. `seal/roof-seal.swift` is one Swift file (CryptoKit only) that `install.sh` builds with
   `swiftc -O` (the Command Line Tools ship swiftc). The helper runs it once as a **co-process** (`roof-seal serve`,
   one JSON object per line on stdin/stdout, a lock around each call, restarted if it dies), so a terminal frame costs a
   pipe round trip, not a process start. HKDF-SHA256 is done in Python (`hmac`, RFC 5869; a test checks RFC case 1 on
   both ends). No roof-seal (no swiftc): token mode only; `/health` and `/api/hello` say `auth: ["token"]` and
   `keysNote` says why.
2. **Consent = the one-time code.** `roof-phone pair` shows the code only in the QR on this Mac's screen, it works
   once and for 10 minutes, and it travels sealed to the Mac's key. A valid code therefore adds the device at once (no
   y/N prompt on the Mac, which a launchd helper has no terminal for); `roof-phone pair` waits and prints "Paired
   'iPhone' (id) …", and `roof-phone devices` / the phone's Paired iPhones list show it.
3. **One sealed tunnel for HTTP, not per-route sealing.** Every request is `POST /api/s` with the real method, path
   (with its query: search text, session ids) and body inside the ciphertext, so the network sees only sizes and timing.
   The helper opens it and runs the inner request through the same `route()` as before, so every route works sealed.
4. **Fresh keys per WebSocket**, derived from the session and a channel id the phone picks, with implicit in-order
   counters, so a dropped, replayed or reordered frame fails its tag and ends the stream.
5. **Token pairing keeps working for one release** (`auth: ["token","keys"]`). `ROOF_BRIDGE_AUTH=keys` refuses the
   token now. `roof-phone pair --token` prints the older link. The phone uses keys whenever its pairing has a Mac key.
6. **The device key is a Keychain key**, not a Secure Enclave key: the Enclave does P-256 only, and the phone and Mac
   both speak X25519. It is `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` (not in backups, not on a new phone).

**Files.** The Mac's key pair: `~/.config/oneroof/bridge-key` (0600, JSON `{v, priv, pub}`, base64url). In
`~/Library/Application Support/One Roof/bridge/`: `paired-devices.json` (0600: id, name, public key, added, lastSeen,
lastAddr), `pair-codes.json` (0600: SHA-256 of each live code and its expiry, never the code), `audit.log` (0600,
JSON lines, rotates to `audit.log.1` at 5 MB), `roof-seal`, `roofkeys.py`. `roof-phone revoke` runs in another process:
it edits `paired-devices.json` under a lock, and the helper re-reads that file on every request and once a second, so
the revoked phone's sessions and WebSockets end within a second (its push registrations are dropped too).

**Byte format** (`b64u` = base64url without padding; `‖` = concatenation; seal = ChaCha20-Poly1305, output
ciphertext ‖ 16-byte tag; nonce(n) = 4 zero bytes ‖ n as big-endian uint64; HKDF = HKDF-SHA256(ikm, salt, info, len);
M = the Mac's static X25519 key, D = the phone's, E = ephemeral keys):

- **Pairing link**: `oneroof://pair?v=2&hosts=<a:3972,b:3972>&name=<Mac>&mk=<b64u M>&code=<code>` (code = 16 random
  bytes, base64url).
- **`POST /api/pair`** (no auth) `{"v":2, "e": b64u E_p, "box": b64u box}`;
  `k = HKDF(DH(E_p, M), E_p ‖ M, "oneroof/2 pair", 32)`; `box = seal(k, nonce 0, aad "oneroof/2 pair",
  {"code", "device": b64u D, "name"})` → `200 {"ok", "device": <id>, "name": <Mac>}`; `403 code` (expired / used),
  `400 seal` (sealed to another Mac's key), `503 no_keys`. Device id = first 12 hex digits of SHA-256(D).
- **`POST /api/session-key`** (no auth) `{"v":2, "device": id, "e": b64u E_p, "proof": b64u}`:
  `h0 = SHA256("oneroof/2 hs" ‖ D ‖ M ‖ E_p)`, `es = DH(E_p, M)`, `ss = DH(D, M)`,
  `proof = seal(HKDF(es ‖ ss, h0, "proof", 32), nonce 0, aad h0, {"ts": unix seconds})` (only D's holder can make it;
  ±5 min clock; the same E_p twice is refused). The Mac makes E_m and a 16-byte session id `sid` (b64u) and replies
  `{"sid", "e": b64u E_m, "ttl": 3600, "confirm"}` with `h1 = SHA256(h0 ‖ E_m ‖ sid)`,
  `c2s ‖ s2c ‖ kc = HKDF(es ‖ ss ‖ DH(E_p, E_m) ‖ DH(D, E_m), h1, "oneroof/2 session", 96)`,
  `confirm = seal(kc, nonce 0, aad h1, "ok")` (proves the Mac holds M). Refusals: `401 revoked` (unknown or removed
  device), `401 proof`, `401 clock`, `401 replay`. Up to 8 sessions per device; the oldest goes first.
- **Sealed request** `POST /api/s`, `Authorization: Roof <sid>`, body = `seq (8 bytes, big-endian) ‖ seal(c2s,
  nonce(seq), "oneroof/2 req " ‖ sid, header ‖ "\n" ‖ inner body)`, header = JSON `{"m": method, "p": path?query,
  "t": content type}`. seq starts at 1 and only grows; the Mac accepts each seq once within a 1024 window (requests to
  several addresses may arrive out of order), and only after the tag verifies. **Response** `200
  application/octet-stream`: `seal(s2c, nonce(seq of the request), "oneroof/2 res " ‖ sid, {"s": status, "t": type} ‖
  "\n" ‖ body)`: bound to its request, so a response cannot be swapped between requests. Outer refusals (plain JSON):
  `401 session` (unknown or expired: make a new session; the phone does this once, silently), `409 replay`, `400 seal`,
  `413 size`.
- **Sealed live view** `GET /api/s/terminal` (WebSocket), `Authorization: Roof <sid>`, `X-Roof-Channel: b64u(16 random
  bytes)` (once per session). `kout ‖ kin = HKDF(c2s ‖ s2c, channel, "oneroof/2 ws", 64)` (phone→Mac, Mac→phone).
  Every message is one binary frame `seal(k, nonce(n), "oneroof/2 ws " ‖ sid, kind ‖ payload)` with n counting from 0
  per direction (never sent). kind 1 = JSON control (the same messages as `/api/sessions/:id/terminal`), kind 2 =
  terminal bytes. The phone's first message is kind 1 `{"type":"open","id","cols","rows"}`, so the session id is never
  in the URL.

**Routes.** `GET /api/devices/paired` → `{devices: [{id, name, added, lastSeen, lastAddr, current}], you, keys}`
(`current` = the asking iPhone). `POST /api/devices/paired/revoke {id}` → `{ok, revoked, self}`: a phone may revoke
others or itself. `GET /api/audit?limit=N` (1–500, default 100) → `{entries}` newest first. `/health` and `/api/hello`
add `auth`; `/api/hello` adds `keysNote` and `you`.

**Audit log (S5).** One JSON line per phone action: `{ts, device, name, addr, action, session, summary}`. Actions:
`pair`, `create`, `input`, `answer` (the phone marks answers to a question), `interrupt`, `close`, `attach` (live view
opened), `detach` (closed, with the number of inputs typed: keystrokes in the live view are not logged one by one),
`image`, `preview`, `revoke`. Typed text is cut to 80 characters; keys, codes and tokens are never written. A phone on
the token pairing shows as `token`; `roof-phone revoke` as `mac`.

**Risky questions (S5, with the phone's Face ID gate).** `GET /api/sessions/:id/question` adds `risky: true` when the
screen above the menu (or a y/n prompt) names a risky command: CleanCommand.isRisky's list (sudo, rm -rf, git push,
git reset --hard, mkfs, dd if=) plus curl|sh, wget|sh, chmod -R 777, git clean -f, DROP TABLE/DATABASE/SCHEMA, TRUNCATE
TABLE and a fork bomb. Then every choice except a no / Esc is `safe: false`, and the push alert uses category
`QUESTION_RISKY` (Open and Deny, no Allow), so a yes is given in the app behind Face ID.

**roof-phone.** `pair` (v2 link + wait; `--token`, `--no-wait`), `devices`, `revoke <id|id prefix|name>`,
`audit [--tail N]`; `status` adds the pairing modes and the number of keyed iPhones; `uninstall --all` also removes the
Mac key.

**Tests.** `tests/test_keys.py` (34; the crypto ones build roof-seal into a temp folder, skipped without swiftc):
pairing codes (single use, expiry, hash only on disk), HKDF RFC vector, replay window, handshake refusals (not paired,
clock, replayed handshake, a key that isn't the device's), sealed request/response binding, replay over HTTP, a forged
counter, revoke from another process, session expiry, WebSocket channels, the real Handler on an ephemeral port (pair,
handshake, sealed calls, revoke → 401, a sealed WebSocket closed by a revoke, a refusal keeping a kept-alive connection
in step), audit lines and rotation, risky questions and the push category. The phone side: `ios/Tests/run.sh` runs
`seal_tests.swift`, the app's own `BridgeClient`/`Seal.swift` against a throwaway helper on `127.0.0.1:3978` (pair v2
from a real `roof-phone pair` link, sealed calls, a sealed live view with `URLSessionWebSocketTask`, a refused session
made again, devices, audit, revoke).

### 0.9.0 · Relay fallback and sealed alerts (LAB-2807, iPhone 1.1)

Away from home without Tailscale, the iPhone reaches this Mac through the relay (`relay.zibajoon.com`, `relay/` in this
repo, `relay/README.md` for its protocol); alerts reach every iPhone through the relay's alert server, their text sealed
to that iPhone's key. Design: `docs/strategy/20261205_01_iphone-gaps-features-and-relay.md` § 6.

**Decisions** (recorded here; the recommended ones):

1. **One outbound connection, the same Handler.** `roofrelay.RelayLink` keeps one WebSocket to
   `wss://<relay>/v1/mac` (stdlib RFC 6455 client over `ssl` + `socket`), answers the relay's challenge with the proof
   that it holds M (HMAC over X25519(M, the relay's ephemeral key)), and reconnects with backoff (1 s doubling to 60 s
   plus jitter, reset after 5 minutes up; a refused hello, close 4001, waits 10 minutes; another helper holding the
   id, 4009, at least 30 s). Each phone stream is served by the real `Handler` on one end of an in-process socket pair
   (client address `relay`), so a relayed request runs exactly the code of a direct one, audit and revoke included.
2. **Only the sealed protocol through the relay.** On a relayed stream the helper answers `/api/pair`,
   `/api/session-key`, `/api/s`, `/api/s/terminal` and `/health`; everything else (the token routes) gets
   `403 {"code":"relay"}`. The token never crosses the relay.
3. **Our own stream layer, not the relay README's proposal.** The relay moves opaque payloads of at most 16 KB, so the
   phone and the helper chunk messages (a sealed image upload is far bigger) and give each request an id (several in
   flight on one stream, answered out of order). Byte layout below; the relay never parses it.
4. **Relay on by default with keys.** Setting: `ROOF_RELAY` (env) wins: `off`, a host (`relay.example.com` →
   `wss://`), or a full `ws://`/`wss://` URL (tests); else the first line of `~/.config/oneroof/relay` (same forms;
   the helper never writes it); else `relay.zibajoon.com`. No keys mode (no roof-seal) → no relay (only the sealed
   protocol may use it).
5. **Alerts: local signing first, then the relay.** With `~/.config/oneroof/apns.env` the helper signs and sends to
   Apple itself, exactly as before (Live Activity included). Without it, and with the relay connected and holding a
   push key (`ready.push`), each alert goes as a `push` control message: `kind` `needsYou`/`finished`, `category`
   `QUESTION`/`QUESTION_RISKY`, the device token and `env` the phone registered (through the sealed channel), and
   `sealed` = the alert sealed to that phone's device key. No `sid` is sent (it can name a project); it is inside
   `sealed`. Phones paired with the token have no device key, so they get no relayed alerts. Live Activity updates
   need the Mac's own key (iOS renders their content; it cannot be sealed).

**Pairing link and hello.** `oneroof://pair?v=2&…&relay=<host>` (the helper's setting; a full URL in tests). `/api/hello`
adds `relay` (host or null) and `relayUp`; `/health` adds `relay: {host, connected, error, push}`; `/api/push` adds
`via` (`mac` · `relay` · null). The phone keeps the relay with the pairing and follows `/api/hello` if it changes.

**Byte format** (stream layer, phone ↔ helper, inside the relay's payloads):

- payload = `flag (1 byte: 1 = more chunks follow, 0 = last) ‖ chunk` (chunk ≤ 15 KB); message = the chunks joined =
  `kind (1 byte) ‖ body`.
- `1 REQ` phone → Mac: `id (u32be) ‖ {"m","p","h":{header: value}} ‖ "\n" ‖ body`: one HTTP request (only
  `Authorization`, `Content-Type`, `X-Roof-Channel` are passed on). `2 RES` Mac → phone: `id ‖ {"s","t"} ‖ "\n" ‖
  body`: its answer (the sealed response, or the plain JSON refusal).
- `3 WSOPEN` phone → Mac: `{"p":"/api/s/terminal","h":{"Authorization":"Roof <sid>","X-Roof-Channel":"<b64u>"}}`;
  `4 WSOK` Mac → phone; `5 WSMSG` both ways: one sealed live-view frame, byte for byte as on the direct WebSocket;
  `6 WSCLOSE` both ways: `{"s": status}` (a refused open carries the HTTP status and error; 0 = closed after opening).
  Frames the phone sends before `WSOK` wait on the Mac until the live view is open.
- The phone opens one stream for requests and one per live view (the relay allows 4 per Mac).

**Sealed alert.** `sealed = b64u(E ‖ ChaCha20-Poly1305(k, nonce 0, aad "oneroof/2 push", JSON))`,
`k = HKDF-SHA256(X25519(E, D), E ‖ D, "oneroof/2 push", 32)`, E fresh per alert, D = the phone's device key from
`paired-devices.json`. JSON `{v, kind, title, body, sid, category, mac, choices?, risky?}`. The phone's Notification
Service Extension (`ios/OneRoofNotify/`) opens it with D from the shared Keychain group and shows the real text; if it
can't, the relay's generic "A session needs you" stays.

**Files.** `roofrelay.py` (installed next to `roof_bridge.py`); no new state on disk.

**Tests.** `tests/test_relay.py` (13) against `tests/fake_relay.py` (an in-process relay that checks the proof of M):
setting forms, chunking, masking, the hello (and a helper without M refused), sealed calls and a request larger than a
frame through the relay with nothing readable crossing it, token routes refused, a sealed live view (frames sent before
WSOK kept, typing, revoke closes it), a refused live view, reconnect after the relay drops the Mac, the push box
(Python both ways, a stranger's key can't open it), and the watcher sending sealed alerts through the relay without
`apns.env` (token-mode registrations skipped, 410 drops the token). Phone side: `ios/Tests/run.sh` (`relay_tests.swift`:
fallback order, stream layer, relay links, the extension's decrypt; `seal_tests.swift`: the app's `BridgeClient` with
every address dead, through the fake relay to a real helper: sealed hello, input, screen, live view, a 40 KB request,
and the push box Python ↔ Swift).

### 0.10.0 · Files on the phone (LAB-2825, LAB-2826, LAB-2827, iPhone 1.2)

The files your agents make on this Mac (a PDF report, a spreadsheet, a deck, charts) listed on the phone and opened
there. The file stays on the Mac; the phone fetches it, sealed like any other call, only when you open or share it.
Code: `artifacts.py` (finding, checking, chunking, thumbnails) and the Files glue in `roof_bridge.py`.

**How a file is found** (all read-only; only files made or changed after the session started):

1. **agent** — a path the agent wrote or named in its transcript (any folder: the repo, `~/Downloads`, `/tmp`). Paths
   without spaces; relative paths are resolved against the session's folder. Images you pasted into the session
   (`~/Library/Caches/OneRoof`) are your input, not its output, and committed pictures (app icons, screenshots in git)
   are assets: both are left out. Committed documents (PDF, sheets, docs, decks) stay.
2. **folder** — a new document under the session's folder that git does not track (scripts the agent ran). A git repo
   is scanned 5 levels deep, any other folder 2 levels (`~/Projects` holds every repo); hidden and build folders
   (`node_modules`, `.git`, `build`, `DerivedData`, …) are skipped; at most 6,000 entries per scan.
3. **shared** — `roof-share <file> [--note "…"]` (installed into `~/.local/bin`): one line in
   `~/Library/Application Support/One Roof/bridge/shared.jsonl`. It belongs to the session in `ROOF_SESSION`, else
   the newest session whose folder holds the current folder, else it is listed on its own ("From a terminal"). This
   is the only source that sends an alert.

Kinds: PDF, sheets (xlsx, xls, csv, tsv, numbers), docs (docx, pages, rtf, epub), slides (pptx, key), images, video,
audio, zip. Text kinds (md, txt, json, html, …) only when shared (a repo is full of them). **Never listed or served:**
`~/.ssh`, `~/.gnupg`, `~/.aws`, `~/.config`, `~/.kube`, `~/.docker`, Keychains, Mail, Messages, Cookies,
`Library/Developer`, One Roof's own support folder, any admin-access folder, `secret(s)`, `.claude*`, `.codex*`, `.kimi*`,
`.gemini*` folder, and names that look like keys or tokens (`.p8`, `.pem`, `.env`, `id_rsa`, `*token*`, `*secret*`,
`*password*`, …). Symlinks are resolved first, so a link can't reach a blocked file.

**Routes** (token or sealed; through the relay inside `/api/s` like everything else):

- `GET /api/files` → `{files: [file], sessions}`: every session active in the last 3 days (at most 30), one entry per
  file (best source wins: shared > agent > folder), newest first, at most 300. The first scan of every session can
  take seconds, so the helper warms it 3 s after start and then answers from the last scan, rescanning behind it when
  that is older than 20 s.
- `GET /api/sessions/<id>/files` → `{files, session}`: one session's.
- file = `{id (20 hex), name, path (~/…), ext, kind, mime, size, modified, version ("<size>-<mtime_ns>"), source,
  sid, note, sessionName, sharedAt?}`.
- `GET /api/files/<id>` → the file's entry now (404 `{"code":"gone"}` when it moved or was deleted).
- `GET /api/files/<id>/content?offset=&length=` → `{offset, length, size, version, data (base64), done}`; length
  default 384 KB, at most 1 MB. Only ids the index has listed are served. Through the relay, files over **25 MB** are
  refused (413 `{"code":"relay_size"}`; the relay carries 50 MB a day per Mac); direct and Tailscale have no cap; an id can be fetched for 6 hours after it was last listed, re-checked by the rules it was listed by
  (500 MB max). The first chunk writes one `file` line to the audit log.
- `GET /api/files/<id>/thumb?size=` → `{id, png (base64) | null}`: the Mac's Quick Look picture (`qlmanage -t`),
  cached in `~/Library/Caches/OneRoof/thumbs` by file version.

**Alert.** A new line in `shared.jsonl` sends `📄 <name>` with the note (or "From <session>") to every iPhone that
registered with `kinds.file` on (the default); category `FILE`, payload `{sid, file}`. Through the relay it goes as
kind `file` (the relay shows "A file is ready"; the real text is sealed); a relay older than that answers `bad_kind`
and the helper sends it again as `finished` (the sealed text is the same). The watcher seeds the line count on its
first beat, so old shares never alert.

**Tests.** `tests/test_files.py` (24): path finding (absolute, `~`, relative, JSON-escaped), the blocked folders and
names, a symlink out, incremental transcript reads, the folder scan (skipped folders, tracked files dropped, shallow
outside git), source ranking, only listed ids served, chunks round trip, the relay cap, roof-share (CLI, refusals,
owner by `ROOF_SESSION` and by folder), the alert (kinds respected, once only, sealed through the relay) and the
`bad_kind` fallback. Phone side: `ios/Tests/run.sh` (`demo_mac_tests.swift`: the list decodes, a PDF downloads in
chunks byte for byte into the cache, filters, day groups, folder folding).

### 0.10.1 · The terminal size follows whoever types (LAB-2841, iPhone 1.2, roofd in the next Mac release)

Before, opening or scrolling a session on the phone squeezed the Mac's terminal to phone width: the phone sent its
size on attach and whenever its view settled (keyboard up or down), and the holder applied it while the phone watched.
Owner's choice (option A): **the size follows whoever is typing.**

- **Watching never resizes.** Attaching, reading, scrolling and the keyboard coming or going leave the session at the
  Mac's size. The phone is told that size and fits it to its screen (smaller text, down to 6 pt, then a sideways pan).
- **Typing takes it.** The phone's first real keystroke or paste (not the wheel/arrow bytes a drag on the alternate
  screen sends) takes the size: the helper sends the phone's own fitted size to the holder just before the bytes. While
  the phone holds the size, its view changes (keyboard, rotation, text size) go through, as before.
- **The Mac takes it back** on its next keypress in that session, when it re-attaches (the pane is shown again), or
  when the phone leaves. The replies a terminal sends by itself (device attributes, cursor position, colour and mode
  reports, focus out) are not keypresses; a focus-in (`ESC [ I`, the pane clicked, when the program asked for focus
  events) is. While the phone holds the size, a Mac window resize is kept and applied when the Mac takes it back.

**Protocol.**

- Phone → helper: `follow=1` in the token WebSocket's query, or `"follow": true` in the sealed `open` message. Input
  from a drag carries `"scroll": true`. Resizes are sent as before (the phone's own fitted size); the helper keeps them
  and applies one only when the phone types (or holds the size).
- Helper → phone: `{"type": "size", "cols", "rows", "yours"}` right after `welcome` (before the redraw) and whenever
  the size or its holder changes.
- Helper → holder: the viewer hello carries `"follow": true` and no size. A holder that knows the rule (roofd in the
  next Mac release, the built-in backend, the tmux mirror) answers with `cols`, `rows`, `follow: true`, `yours` in its
  welcome and sends a new frame **0x88 size** `{cols, rows, yours}` to follow viewers when the size or its holder
  changes. Its rule: a follow viewer's RESIZE takes the size; the primary's next keypress gives it back (the primary's
  last size, its resizes are kept meanwhile); the holder leaving gives it back. roofd's `info` gains `cols` and `rows`.
- Old viewers (no `follow`) get exactly the old rule (LAB-2356) from every holder.

**Every pairing works.**

| Phone | Helper | Holder | What happens |
|---|---|---|---|
| 1.2 | 0.10.1 | roofd with LAB-2841 | The full rule above. |
| 1.2 | 0.10.1 | roofd before LAB-2841 | The helper does the rule: the size comes from the session's tty (`ps -o tty=` and `TIOCGWINSZ`), the phone takes it on typing, but keeps it **until it leaves** (an old holder can't tell the helper about the Mac's keys), and an old holder ignores the Mac's own resizes while any viewer is attached. If the tty can't be read, the phone's size is used at once, as before. |
| 1.2 | 0.10.1 | built-in (roof-phone) | The full rule; `roof-phone attach` is the primary. |
| 1.2 | 0.10.1 | tmux | The phone mirrors the window at its size (window plus status lines, followed every second) and never changes it, typing or not: tmux's `ignore-size` and `window-size latest` only count the user's own clients. |
| 1.2 | 0.10.0 or older | any | No `size` message: the phone works as before (its size while it watches). |
| 1.1 | 0.10.1 | any | No `follow`: as before. |

**Tests.** `tests/test_follow_size.py` (9): attach, scroll and keyboard don't resize; the phone's typing takes the
size and keeps it while it types; a Mac terminal reply doesn't take it back, a Mac keypress does; the phone leaving
gives it back; an old phone (no follow) as before; an older roofd (emulated: hello without a size, the size goes to the
phone before the redraw, typed bytes follow the resize); no readable tty falls back to the phone's size; the reply
filter; the tty read on a real session; a real tmux window keeps its size. roofd: `RoofProtocolTests`
(`testFollowViewerTakesTheSizeOnlyByTypingAndTheMacTakesItBack`, `testOlderViewerStillTakesTheSizeWhileItWatches`,
`testMacKeypressIsNotATerminalReply`).

### 0.11.0 · The iPad's desk: Home, Projects, the Inbox's loop items (LAB-ONEROOF-IPAD v2)

New routes for One Roof for iPad (`../ios/OneRoofPad`), in `desk.py` (read-only views of what the Mac already keeps),
behind the same auth and through the relay's sealed tunnel like every other route. An older helper answers 404 and
the iPad says it needs 0.11.0.

| Route | Returns | Reads |
|---|---|---|
| `GET /api/home` | the front page: `lead` story (a session waiting → loops failed in the last day → loop outcomes to decide → the Mac short of memory → a quiet desk), the other `stories`, `counts`, `needsYou` / `working` / `finished` rows, `loops` (last 24 h: runs, ok, failed, spend, failed loops), `mac` (memory free %, swap, disk) | the board, the loops ledger, `memory_pressure`, `sysctl vm.swapusage`, `statvfs` |
| `GET /api/inbox/loops` | loop outcomes with status `staged` (waiting for a decision), newest first | `<shared>/loops/ledger.sqlite` (read-only) |
| `GET /api/decided?days=7` | loop outcomes decided in the window | the same ledger |
| `GET /api/roadmap[?team=LAB]` | Linear teams with their open projects (started, planned, backlog, paused): code, status, health, progress %, target, lead; the team with the newest project update first | Linear, with the Mac's key |
| `GET /api/roadmap/<CODE>` | one project: milestones (progress %) with their open issues (key, title, state, labels, assignee) | Linear |
| `GET /api/issues/<KEY>/states` | the states the issue's team has, in Linear's order | Linear |
| `POST /api/issues/<KEY>/state {"state": "QA"}` | moves the issue (the one write here); audited as `issue-state` | Linear |

The ledger is `$ONEROOF_SHARED/loops/ledger.sqlite` (default `~/Projects/_common/loops/ledger.sqlite`, the folder One
Roof's Workspace.sharedRoot uses).

**A test copy next to the real helper** (how the iPad's v2 pages were tried, 2026-12-07): `ROOF_PUSH=off` (new in
0.11.0) keeps a second helper from sending alerts; with `ROOF_RELAY=off` it does not take the relay link either:

```bash
ROOF_RELAY=off ROOF_PUSH=off ROOF_TMUX=0 ROOF_TABS=0 ROOF_HELPER_DIR=/tmp/helper-test \
  /usr/bin/python3 bridge/roof_bridge.py --port 3976 --host 127.0.0.1
ROOF_BRIDGE_PORT=3976 bash ios/pad-sim.sh      # the iPad simulator paired with it
```

Code: `desk.py`, the routes in `roof_bridge.py` (search `0.11.0`). Tests: `tests/test_desk.py` (a temporary ledger and a
fake Linear; no network).

### 0.17.0 · The Viewer through this Mac (LAB-2891, LAB-2892)

The iPhone and iPad Viewer (a browser inside the session) load pages THROUGH this Mac, so a page keeps its real
address and every request leaves from the Mac: a UI on :5173 calling its API on :8000 works, and so does a host only
this Mac's VPN reaches. `browse.py` holds the pure parts (printed addresses, offers, proxy requests); `test_browse.py`
runs the proxy end to end on loopback.

- `POST /api/browse` → `{host, port, user, password, idleMinutes}`: starts (or reuses) one authenticated HTTP proxy on
  3940–3949 (CONNECT for https, http and WebSockets; absolute-form http too). The password is new each time the proxy
  starts; it stops after 30 minutes with nothing open. Through the relay: `409 {"code":"relay"}` (pages need the
  same network or Tailscale; the relay carries only the sealed API).
- `GET /api/sessions/<id>/viewer` → `{offers: [{url, source: server|printed, command}]}`: the session's listening
  servers (as `ports`) first, at the newest printed address on that port, then the other addresses it printed.
- **WebKit never sends localhost / 127.0.0.1 / [::1] to a proxy** (measured 2026-12-08 on macOS 15 WebKit: it
  connects directly, which on a phone is the phone). The app asks for `mac.localhost` instead (and a page script
  rewrites the page's own fetch, XMLHttpRequest, WebSocket and EventSource calls to localhost); the proxy connects
  `mac.localhost` and its subdomains to this Mac's localhost. A server with a strict CORS or Host allow-list that
  names only `localhost` sees `mac.localhost` and may refuse; `*.localhost` is allowed by Vite, webpack and Django's
  debug defaults.
- The proxy never reaches the helper's own port or itself.

### 0.16.0 · Actions from the iPad: decide a case, start a trial (LAB-2884, LAB-2886)

Writes ask for Face ID on the iPad and are audited.

| Route | What |
|---|---|
| `POST /api/studio/cases/<id>/decision {decision: approve\|correct\|reject\|escalate, system?}` | the Factory review queue's answer, the same call the Mac makes (`POST /cases/<id>/decision`, reviewer "One Roof reviewer (iPad)"); audited `case-decide`. The queue now lists only cases still waiting (needs review, held, escalated) |
| `POST /api/trials/run {project?, set?}` | `oneroof-trials run --mode mock --target emulator --trigger "One Roof for iPad"` in the background (mock only: no model called, nothing spent); the run is stored like the Mac's and shows in Trials; audited `trials-run` |

### 0.15.0 · The iPad's full parity: Settings panes and the Workbench map (LAB-ONEROOF-IPAD v6)

`parity.py`, read-only.

| Route | What |
|---|---|
| `GET /api/mac-settings` | the Mac app's preferences (`defaults export io.github.gaurav8936.oneroof`, key `settings`) grouped into the Mac's twelve Settings panes; keys that look like secrets are left out and secret fields inside values show `•••`. Changing a setting stays on the Mac (the app owns the domain and writes it back whole) |
| `GET /api/workbench[?project=]` | the system map of a system project (Acme 2015 by default): intake's steps, then each recipe's stages, gates (people), writes and finish as blocks and its transitions as wires, from `recipes/*.yaml`; read-only like the Mac's map |

Tests: `tests/test_parity.py`.

### 0.14.0 · The iPad's SANDBOX places (LAB-ONEROOF-IPAD v5)

`sandbox.py`, read-only. The emulator runs inside the Mac app and trials start there; the iPad reads what they saved.

| Route | What |
|---|---|
| `GET /api/emulator` | every system project (the installed app's `Resources/references`, else the repo's): name, customer, purpose, regulators, use cases, recipes, data counts; with the emulator's saved state (`emulator-state/<id>/state.json`): cases (state, run mode, ms, cost, steps), the audit trail, eval runs |
| `GET /api/trials[?key=&n=]` | stored trial runs (`trial-runs/<key>/<n>.json`) per project, newest first, and one run (the newest by default): its counts and every scenario and fault with result, baseline change and failed expectations |
| `GET /api/learn` | the Agentic Engineering catalog (the kit's `content/catalog.json`, else the app's saved copy): bands, tracks, every active card; `web` is the shared Learn page (radio, writing, player) |

Tests: `tests/test_sandbox.py`.

### 0.13.0 · The iPad's BUILD places (LAB-ONEROOF-IPAD v4)

`studio.py`. All read-only: starting a Factory run, an eval run or a training job, and editing recipes or the contract, stay on the Mac (they open sessions and worktrees there). `?system=<id>` picks a system; otherwise the first one that is up (Acme Lab on localhost:8113, then the saved ones in `studio-systems.json`).

| Route | What |
|---|---|
| `GET /api/studio/intake[?system=]` | the systems (up or not, health) and the chosen one's contract: use cases, intents, data classes, control (`/intake/use-cases`, `/intake/intents`, `/control`); a note when none is running |
| `GET /api/studio/factory[?system=]` | the recipe library (the five built-ins of `AgentRecipes.builtIn`, then `~/Library/Application Support/OneRoof/recipes/*.json`), each with its pattern, agents and stats (runs, pass rate, $ per pass); past runs (`factory-runs/*.json`) and in flight; with a system up, its cases and review queue |
| `GET /api/studio/agents[?days=30]` | the performance record from `agents-records.json`: the kind × agent·model matrix (records, finish rate, median tokens and active minutes, owner turns, best column with ≥ 5 records) and the newest 60 records |
| `GET /api/studio/evals` | `evals/evals.db`: counts by status, the newest 80 runs with their scores, the newest result per task and model; `evals/catalog.json`: the benchmarks by group |
| `GET /api/studio/train` | `studio-train/jobs.json`, `datasets.json` and `studio-registry.json` (the model registry) |

Tests: `tests/test_studio.py` (also checks the built-in recipe ids still match the Swift).

### 0.12.0 · The iPad's RUN places and every localhost server (LAB-ONEROOF-IPAD v3)

`machine.py` (the Mac itself) and `runplace.py` (Loops, Trace, Ship). Writes ask for Face ID on the iPad and are audited.

| Route | What |
|---|---|
| `GET /api/localhost[?chrome=1]` | every server listening on this Mac's loopback or all addresses (this user's; AirPlay/Continuity left out): port, process, the session that started it, web or not, HTTP status, page title. `chrome=1` adds the Chrome tabs on localhost (AppleScript; the first time macOS asks to allow the helper to control Chrome). Open one with the existing `POST /api/preview {port}` (LAB-2863 / LAB-2864) |
| `GET /api/resources` | memory, swap, disk; One Roof itself; each session's processes; apps by memory; the biggest processes with `canEnd` |
| `POST /api/resources/end {pid}` | SIGTERM, never One Roof, roofd, this helper, system folders, protected apps or another user's (the Mac's ResourceMonitor rule); audited `end-process` |
| `GET /api/loops` | every loop: One Roof's own (`<shared>/loops/<id>/loop.json` + state.json) and the kit's (`python -m ae.loops list --json` in the kit repo), with family, schedule, state, last result, its last 7 days and staged outcomes |
| `POST /api/loops/<name>/run\|pause\|resume\|stop\|on\|off` | as the Mac does it: kit run = `ae.loops run <name> --scheduled` in the background; One Roof loops = state.json under the loop's `.lock` (roofd acts on its 30 s tick); kit on/off = `ae.loops on\|off` |
| `POST /api/loops/outcomes/<id> {status: approved\|rejected, reason?}` | the ledger write `ae loops ledger --decide` makes; a commit or PR is approved only on the Mac (tests + judge first) |
| `GET /api/trace/history?days=&q=&kind=` · `/api/trace/actions` · `/api/trace/cost` | sessions.sqlite moments (feed, history_events, decisions) with names; answered decisions and always-allow rules; loop spend by loop and by day |
| `GET /api/ship` | the studio's systems (Acme Lab on localhost:8113, saved ones): up, health, package, deploys, evals. Promote stays on the Mac |

Not through the relay yet: a localhost page opens through the preview proxy, which needs home Wi-Fi or Tailscale.
Tests: `tests/test_machine.py`, `tests/test_runplace.py`.

### 0.24.0 · iPhone windows and session activity

Run `bash bridge/install.sh` from the checkout on the paired Mac to update the login
helper. This restarts the helper and keeps pairing. The app needs no Mac production release.
GET /api/sessions optionally includes ordered windows (id, name, older) and windowId on
mapped rows. GET /api/sessions/{id}/subagents may include live descendant processes
(pid, executable name and elapsed time). Missing fields mean unavailable data.
