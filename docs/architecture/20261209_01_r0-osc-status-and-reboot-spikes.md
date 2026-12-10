# R0 spikes: OSC 7501/7577 and roofd after a reboot

**Status:** Done (measured) · **Date:** 2026-12-09 · **Workstream:** LAB-ONEROOF-STUDIO (LAB-2930, LAB-2931)

> **One line:** Ghostty's parser drops OSC 7501 before RoofVT sees it, so the holder needs its own byte scanner; Codex, Antigravity and Kimi already contain an OSC 7501 emitter while Claude and Gemini do not; and after a crash or reboot a restarted roofd sees zero sessions, so resume must come from the app's sqlite rows.

Plan: `docs/projects/lab-oneroof-studio-rex/README.md` (R0).

## 1. Does an unknown OSC reach RoofVT? No.

Ghostty v1.3.1's OSC prefix parser (`src/terminal/osc.zig:637-641`, the pinned tree under `labs-data/oneroof/ghostty`) accepts only `7;` (pwd) and `77…` after a leading `7`:

```zig
.@"7" => switch (c) {
    ';' => self.writeToFixed(),
    '7' => self.state = .@"77",
    else => self.state = .invalid,
},
```

`ESC ] 7501 ; …` turns the parser `invalid` at the `5`, and `end()` returns null (`osc.zig:691-695`), so `Stream.oscDispatch` never calls the handler. The app's libghostty has the same parser and no unknown-OSC callback (`GhosttyRuntime.swift:122-190`).

**Decision for R1 (LAB-2922):** scan the PTY bytes in the holder before `rvt_feed`, with a small streaming scanner that keeps state across reads (an OSC can be split between two reads). Patching Ghostty is out: it is pinned and shared with GhosttyKit.

## 2. Which agents emit OSC 7501 / 7577 today

Searched each installed agent's install tree for the literal bytes (2026-12-09):

| Agent | Install | `]7501;` | `7577;` | Note |
|---|---|---|---|---|
| Claude Code 2.1.287 | Homebrew cask | no | no | One Roof already gets exact states from Claude hooks (`roofd report`) |
| Codex | npm `@openai/codex` (Rust binary) | **yes** | no | strings show `]7501;state=` `;app=codex` `;kind=`, next to iTerm2's `]21337;status=` |
| Gemini CLI | npm bundle | no | no | |
| Antigravity (`agy`) | `~/.local/bin/agy` | **yes** | no | |
| Kimi | `~/.kimi-code/bin/kimi` | **yes** | yes (in session logs only) | |
| OpenCode, Goose | not installed | n/a | n/a | |

A start-up probe of Codex in a pty (no prompt sent, to spend nothing) showed no OSC 7501 at start-up with or without Rex-like variables, so it reports on state changes during a turn. The scanner handles it whenever it appears. Record the first real sightings in the R1 QA note.

**OSC 7577 (Program Resume):** no agent emits it natively; Rex resumes Claude through its own hook. **Recommendation:** don't adopt OSC 7577 now. R1 resume works from the app's own record (`conversationId`, `agentArgs`, `permissionMode` in `sessions.sqlite`), which needs no cooperation from agents. Revisit if agents start emitting it.

## 3. roofd after a reboot (stand-in, measured)

A throwaway daemon with its own `ROOFD_DIR` (never the live sessions), using the installed 2.1.5 `roofd`:

1. `roofd daemon`, then two sessions (`zsh -f`, `sleep 600`): `list` shows 2 sessions.
2. `kill -9` of the daemon and both holders (what a reboot does).
3. Files left: `r0a.lock r0a.sock r0b.lock r0b.sock roofd.lock roofd.sock`.
4. A new `roofd daemon`: `list` shows **0 sessions**; the stale `*.sock` files are swept (`Daemon.swift:43,59-71`); the `*.lock` files remain (harmless).

So, confirming the code read: nothing re-spawns, and holder scrollback, cwd and title are lost (memory only, `Holder.swift:59`). The app keeps each row in `sessions.sqlite` and marks rows whose `runtimeId` is gone as `.exited` (`Board.swift:149,174`). **R1 resume (LAB-2921) therefore starts from `.exited` rows that have a `conversationId`.**
