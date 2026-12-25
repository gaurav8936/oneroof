# Rex learnings: build plan (agents drive One Roof)

**Status:** Plan, owner review · **Date:** 2026-12-09 · **Workstream:** LAB-ONEROOF-STUDIO (milestone "R · Rex learnings")

> **One line:** Close the ten gaps the Rex comparison found in five phases (R0 measure, R1 know and survive, R2 agents drive, R3 react and open, R4 owner tools), each built on code One Roof already has, with every Mac phase landing in a ~17:00 batch release.

- Research: LAB-2919 · `docs/reports/20261209_01_one-roof-vs-rex-feature-comparison.md`
- Issues: LAB-2920–2929 (gaps) · LAB-2930, LAB-2931 (spikes)
- Code facts below come from a read of `app/` at `3a2a131a` (2026-12-09). Per house rule, a code read is "unproven": R0 measures the two facts the plan leans on.

---

## 1. What already exists (the plan builds on these)

| Need | Already in One Roof | Where |
|---|---|---|
| A control channel to sessions | roofd control socket `roofd.sock` (one JSON line in, one out) and a holder socket per session (binary frames) | `app/roofd/Sources/roofd/Wire.swift:6-37,151-206` |
| A CLI for sessions | `roofd list · info · read <id> [lines] · input <id> <text> [--submit] · create --id … -- argv · close · attach · report · issue` | `app/roofd/Sources/roofd/main.swift:42-178` |
| Session context inside a session | `ONEROOF_SESSION`, `ONEROOF_ROOFD`, `ONEROOF_ROOFD_BIN`, `ONEROOF_AGENT` | `Holder.swift:159-166` |
| A request queue from a session to the app | `issue` op: the holder queues requests (≤ 50), the app polls `info` every 3 s and acts | `Holder.swift:776-785`, `AppModel+Work.swift:330-367` |
| What a session was | `sessions.sqlite`: agent, account (seat), repo, sticker, `permissionMode`/`permissionFlags`, `agentArgs`, `model`, `conversationId`/`conversationPath` | `SessionStore.swift`, `Session.swift:174-245` |
| Claude resume | conversation id from the transcript or the screen hint; `SessionCatalog.resume` (Claude only) | `ClaudeResume.swift`, `SessionCatalog.swift:87-92` |
| Status signals | Claude hooks (`roofd report`) > screen scrape > output activity | `StatusEngine.swift:3-73` |
| A VT parser inside roofd | RoofVT (Zig, wraps ghostty-vt); intercepts title + queries | `app/roofd/RoofVT/src/roofvt.zig:9-71` |
| Event-triggered loops | `LoopTrigger.onEvent(String)`; events are files `<loops>/.events/<epoch>-<event>.json`, read on roofd's 30 s tick | `Loops.swift:11-43`, `LoopStore.swift:434-450`, `LoopEngine.swift:49-55` |
| Outside → app IPC | `oneroof://` links (session, objective, view, open file, new) | `RoofLink.swift`, `AppDelegate.swift:16-19` |
| CLI front door | `bin/roof` (bash `case` dispatch, execs bundled binaries) | `bin/roof:230-288` |
| Skills to every agent home | `roof sync-skills` → `tools/sync-skills.sh` | `tools/sync-skills.sh:5-20` |
| Tests | `RoofdTests` (starts a real daemon in /tmp), `OneRoofCoreTests` (StatusEngineTests, ClaudeResumeTests, SessionCatalogTests …) | `app/Package.swift:47,138` |

**Corrections to the comparison report found by this read:**
1. `roofd issue` does **not** go through the Inbox; the app applies it to Linear directly (`AppModel+Work.swift:330-367`). The inventory's claim was wrong. R2 must not copy that pattern for writes into other sessions.
2. Rex #1 is smaller than "L": roofd already has most verbs. Re-sized to **M**.
3. After a reboot, holders die, nothing re-spawns, rows with a `runtimeId` become `.exited` (`Board.swift:149,174`). Holder scrollback, cwd and title are memory-only (`Holder.swift:59`). R0 confirms this by measurement.

---

## 2. Phases

Order: measure first, then the cheapest high-value Mac work, then the agent surface, then the rest. Each phase is a batch for the ~17:00 Mac release (owner rule), released with `oneroof-install.sh` and verified per runbook.

### R0 · Measure (spikes, no release) — LAB-2930, LAB-2931
- **LAB-2930 roofd after a reboot.** A real reboot, or `kill -9` of every holder plus a relaunch as a stand-in. Record which rows, stickers, seats, `conversationId`s and permission modes survive and what the app shows. Write `docs/architecture/20261210_01_roofd-after-reboot.md`.
- **LAB-2931 OSC 7501 / 7577.**
  - Check each agent (claude, codex, gemini, agy, kimi, opencode, goose) for OSC 7501 or OSC 7577 output, using the raw stream (⌘R) or `roofd read`.
  - **Key risk to settle:** does ghostty-vt's stream hand RoofVT an unknown OSC number, or is it dropped before `Handler.vt`? If it's dropped, R1's parser needs a pre-scan of the PTY bytes in the holder instead.
- **Exit:** both notes written; R1 designs updated.

### R1 · Know and survive (one Mac batch) — LAB-2922, LAB-2921, LAB-2927 (part 1)
1. **OSC 7501 status (LAB-2922).**
   - Parse it in RoofVT (`roofvt.zig` `Handler.vt`), or with a holder byte pre-scan if R0 says so. Export it as `rvt_take_status`.
   - The holder puts the latest record in `info["program_status"]`, the way it does `issues`.
   - StatusEngine adds it as the top signal: `program_status > hooks > scrape > activity`. `blocked(kind=permission|question)` raises the Inbox row, and `progress` shows on the row.
   - Answer the `OSC 7501;?` probe.
   - Tests: a RoofdTests fixture that prints the sequences; StatusEngineTests for each state; the heuristics stay unchanged when no OSC 7501 is sent.
2. **Resume after a reboot (LAB-2921).**
   - On launch, if any `.exited` rows have a `conversationId`, show one sheet: "Resume N sessions", with a checkbox per row showing agent · seat · repo · sticker.
   - Resume through `SessionCatalog.resume`, extended to Codex (`codex resume <id>`). To do that, record the Codex session id the way `rememberConversations` does for Claude (find where the Codex CLI writes its session id).
   - Gemini, OpenCode and the rest come back as a shell in the repo.
   - Safety, from Rex's rules:
     - never auto-resume; the owner ticks the rows;
     - never resume twice;
     - drop `--print`-style flags;
     - a row whose `permissionMode` is Full or `permissionFlags` holds a skip-permissions flag resumes in **Manual** unless the owner ticks "keep Full" on that row.
   - Tests: SessionCatalogTests (Codex), a resume-sheet model test, and a flag-filter test.
3. **Ergonomics, part 1 (LAB-2927).**
   - **Jump to prompt:** bind Ghostty's prompt-jump action to ⌘↑/⌘↓ (today they scroll to top/bottom in `V2Layout.swift:107-110`; move those to ⌥⌘↑/↓ after checking KeymapV2 for clashes). This relies on OSC 133, which the session's zsh integration already sends.
   - **Bigger scrollback:** raise `Holder.scrollbackBytes` from 8 MB to 32 MB only after a measurement: 10 busy sessions, holder RSS against the 1 GB watchdog warning. Record the numbers in the CHANGELOG.
- **Exit:** the release installed and the **mac** line verified. Owner QA: reboot, resume, see a precise "blocked on permission" state.

### R2 · Agents drive One Roof — LAB-2920, LAB-2924, LAB-2925
1. **`roof session` (LAB-2920, now M).**
   - Add a `bin/roof` arm that runs the bundled `roofd` with these verbs:
     - `ls --json` (exists as `list`)
     - `info`
     - `capture <s> [--lines N] [--json]` (exists as `read`)
     - `send <s> <text> [--submit]` (exists as `input`)
     - `run [--label L] [--cwd D] -- argv` (exists as `create`, plus a label)
     - `kill <s>` (exists as `close`)
     - `wait <s> --for-text RE | --for-port | --for-idle | --for-exit [--timeout]` (**new**: polls `read`/`info` and the port probe the Viewer already uses)
   - Defaults to `$ONEROOF_SESSION` for "this session".
   - **Showing a new session in the app.** The `create` op makes a holder the app doesn't know about. Add a holder op `spawnRequest`, queued like `issue`. The app polls it and makes a real row as a child of the caller (`parentSessionId`), so it shows under the caller and in the Subagents trace.
   - **Safety:** `send`/`kill` into a session the caller didn't create (not its own and not a child) raises an **Inbox ask** and waits. It never auto-approves. That differs from `roofd issue` on purpose.
   - Exit codes copy Rex's: 0 ok, 2 bad input, 3 not found, 4 roofd unreachable, 5 denied, 130 interrupted.
   - Tests: a RoofdTests case per verb, and a test that a `send` into another session raises an ask.
2. **Skill + hook (LAB-2924).**
   - A `oneroof-session` skill (SKILL.md) synced by `roof sync-skills` to every seat. (ONR-203: now the `oneroof-session` card in the agentic-engineering kit, installed by `ae init`.)
   - A SessionStart hook line: "You are in One Roof session <name> (<id>) in <repo>; use `roof session` …", added to the kit hook beside the session-orientation hook.
   - Prove it with a fresh Claude seat and a fresh Codex seat.
3. **Self-describing API (LAB-2925).**
   - A JSON Schema plus an example for each `roof session` verb and each roofd control method, kept in `app/roofd/Sources/roofd/Schemas/`.
   - `roof api list|describe|call`.
   - A test fails when a method has no schema.
- **Exit:** a Claude session opens a side session running `npm run dev`, waits for the port, reads it, and kills it, with no person involved. A `send` into the owner's session shows an Inbox ask.

### R3 · React and open — LAB-2923, LAB-2926
1. **Events (LAB-2923).**
   - The holder already knows exit, title, pwd and output; the app already knows status, ports (Viewer probe) and commits (CommitWatch).
   - `roof events [--session S] --json` streams them from a new daemon method `events`, which holders feed.
   - **Loops reuse the existing file events:** roofd writes `<loops>/.events/<epoch>-session.<kind>.json` for `session.exited`, `session.blocked`, `session.port`, so `LoopTrigger.onEvent` works unchanged. The known-events list grows (`Loops.swift:42`).
   - The 30 s tick is fine for loops; the CLI stream is live.
2. **`BROWSER=roof-open` (LAB-2926).**
   - The holder env adds `BROWSER=<bundled roof-open>`.
   - `roof-open <url>` sends a holder op `openURL`, queued like `issue`; the app polls it and calls `openInWebViewer(url, session:)`.
   - Also add `oneroof://web?session=<id>&url=<u>`, which opens a page only and never runs anything.
   - Check `gh auth login --web` and `python -m webbrowser`.
   - Design it so the iPad/iPhone proxy path (LAB-2893) can reuse the same op.
- **Exit:** a loop fires on `session.exited`; a sign-in started inside a session finishes in its Viewer.

### R4 · Owner tools and the strategic call — LAB-2928, LAB-2927 (part 2), LAB-2929
1. **⌘K actions from scripts (LAB-2928).**
   - Scripts in `~/.config/oneroof/actions/*.sh|*.py`, each with a header (`# title:`, `# description:`, `# run-in: session|terminal`). `AppDelegate.paletteItems()` loops over the folder and `add(...)`s each one.
   - Shortcut binding goes in Settings › Shortcuts. No Lua.
2. **Ergonomics, part 2 (LAB-2927).** Vim copy mode, back/forward across sessions (a focus history in AppModel), a Quick Terminal drop-down (an NSPanel with a hotkey, plus the option to hide it from screen sharing via `sharingType = .none`), and importing Ghostty and iTerm themes into Looks.
3. **Remote hosts (LAB-2929, Decision).** Owner call, with the Runbay overlap stated: build in One Roof (roofd on a Linux box over SSH or Tailscale), leave it to Runbay, or not now.

---

## 3. Order, sizes, releases

| Phase | Issues | Size | Release | Depends on |
|---|---|---|---|---|
| R0 | 2930, 2931 | S + S | none | — |
| R1 | 2922, 2921, 2927a | M + M + S | Mac batch after 2.1.6 (2.1.7 or 2.2.0) | R0 |
| R2 | 2920, 2924, 2925 | M + S + M | next Mac batch | R1 (status feeds `wait --for-idle`) |
| R3 | 2923, 2926 | M + S | next Mac batch | R2 (shares holder request queue) |
| R4 | 2928, 2927b, 2929 | M + M + decision | when picked | — |

**Out of scope:** Lua config, multi-user/shared servers, MDM device policy, universal clipboard and iOS key-bar features.

**Risks:**
- ghostty-vt may drop unknown OSCs (R0 settles this).
- A larger scrollback raises memory per session (measure before raising).
- Resume could bring back a Full-permission session silently (blocked by the Manual-by-default rule).
- `roof session send` could be used to push input into the owner's session (blocked by the Inbox ask).
- Parallel sessions on the same repo: build each phase in its own worktree (`wt-new.sh`), land with `wt-land.sh`.

---

## 4. Outcome (built 2026-12-09, worktree `wt/lab-oneroof-studio/rex`)

| Phase | Issue | State | What was built | Tests |
|---|---|---|---|---|
| R0 | LAB-2930, LAB-2931 | QA | Measured: Ghostty drops OSC 7501 (holder scanner needed); Codex/agy/Kimi emit it; after a crash roofd lists 0 sessions | `docs/architecture/20261209_01_r0-osc-status-and-reboot-spikes.md` |
| R1 | LAB-2922 | QA | OSC 7501 scanner/records in the holder, top StatusEngine signal, row caption with message and progress | ProgramStatusTests 18, ProgramStatusHolderTests 2 |
| R1 | LAB-2921 | QA | Resume sheet after a restart: live-set snapshot by boot time, Claude/Codex conversations, Full → Manual unless kept | RebootResumeTests 7 |
| R1 | LAB-2927 (part 1) | QA | ⇧⌘↑/⇧⌘↓ jump to prompt; scrollback 8 → 32 MB (measured ≈ scrollback + 5 MB) | V2LayoutTests |
| R2 | LAB-2920 | QA | `roof session` (= `roofd ctl`): ls/info/capture/send/run/kill/wait; children adopted under their parent; writes outside own tree refused (exit 5) | SessionCtlTests 4, BoardChildSessionTests 2 |
| R2 | LAB-2924 | QA | `oneroof-session` skill (synced by `roof install`) + SessionStart line inside a session | tests/run.sh 89/89 |
| R2 | LAB-2925 | QA | `roof api list/describe/call`, a schema for every method, checked both ways | ApiSchemaTests 4 |
| R3 | LAB-2923 | QA | `roof events` (events.jsonl), port scan every 3 s while followed, loop events while scheduled runs are on | EventsTests 2 |
| R3 | LAB-2926 | QA | `BROWSER=roof-open` → the session's Viewer; default browser after 4 s; `oneroof://web` | OpenURLTests 2, OpenRequestTests 2 |
| R4 | LAB-2928 | QA | ⌘K actions from `~/.config/oneroof/actions/` (typed into the run terminal, never run) | ScriptActionsTests 2 |
| R4 | LAB-2927 (part 2) | partly | Back/Forward through looked-at sessions (⌥⌘[ / ⌥⌘]) | SelectionHistoryTests 2 |
| R4 | LAB-2929 | owner | Remote hosts: One Roof or Runbay, a decision for the owner | |

**Changed from the plan:**
- Jump to prompt is on ⇧⌘↑/⇧⌘↓, because ⌘↑/⌘↓ are LAB-1363's top/bottom and ⌥⌘ arrows are pane focus.
- Cross-session writes are refused instead of raising an Inbox ask (LAB-2932).
- Port events arrive within ~3 s, not 2 s.
- OSC 7577 is not adopted, because no agent emits it.

**Split off and tracked:** LAB-2932 (Inbox ask), LAB-2933 (vim copy mode), LAB-2934 (Quick Terminal), LAB-2935 (theme import), LAB-2936 (keys for ⌘K actions).

**Help page:** `docs/help/20_agents-drive-sessions.md`.
