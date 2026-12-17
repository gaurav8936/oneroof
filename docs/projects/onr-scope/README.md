# Agent trust and fences: no agent waits on a prompt, and every agent stays in its own space

**Status:** SCOPE (owner priority, 2026-12-17) · **Date:** 2026-12-17 · **Workstream:** ONR-SCOPE (ONR-BUGS-AND-ASKS)

> **One line:** One Roof answers each tool's "trust this folder?" question itself, and starts every agent without permission prompts but fenced by role: leads and helpers may do anything inside their own working copy; companions may read the work they check and write only into their own scratch folder.

## 1. Why

- On 2026-12-16 two companions (Codex, Antigravity) sat all night on "trust this folder?" and never reviewed anything; a third (Kimi) failed silently. The owner found them in the morning (ONR-104).
- The same companions looked at the wrong folders (`_common`, another session's iPad worktree). With write access they could have changed another session's work.
- On 2026-12-17 a helper started with `roof session run` stopped on the same prompt at once.
- Today the flags are uneven. Normal sessions: Claude `--permission-mode auto`, Kimi `--yolo`, Antigravity `--dangerously-skip-permissions` (`Session.swift:25-29`). Delegated helpers: Claude `acceptEdits`, Codex `--sandbox workspace-write`, Kimi `--yolo` (`Delegation.swift:16-18`). Some agents are fenced, some are not, and nothing answers the trust prompt.

## 2. The rule

Two separate settings, always set together by One Roof, never left to a person at a prompt:

1. **Trust.** One Roof registers the folder it launches an agent in as trusted, in that tool's own trust list, before launch. It does this only for folders it created or chose for that agent (a session folder, a worktree, a scratch folder), never for arbitrary paths.
2. **Fence by role.** Every agent runs with no permission prompts, inside a fence:

| Role | Reads | Writes | Runs commands | Network |
|---|---|---|---|---|
| Lead | its session folder | its session folder / worktree | yes, inside it | as today |
| Helper (subagent) | its own worktree | its own worktree only; the lead merges it | yes, inside it | as today |
| Companion (reviewer, verifier, test writer, security) | the lead's change (read-only) | its own scratch folder only (notes, test scripts, verdict) | yes, read-only on the lead's tree | off by default |

"Don't ask, just go" without a fence is never used. A tool that cannot be fenced may not fill a role that needs one (see §4).

## 3. What exists to build on

- Per-tool trust lists (seen on this Mac): Claude `~/.claude*/.claude.json` (`projects[path].hasTrustDialogAccepted`, per account), Codex `~/.codex/config.toml` (`[projects."<path>"] trust_level`), Gemini and Antigravity `~/.gemini/trustedFolders.json`, Kimi `~/.kimi-code/workspace-trust/`.
- Fences the tools already have: Codex `--sandbox read-only | workspace-write` and `--ask-for-approval never`; Claude `--permission-mode` plus allowed/disallowed tools and added directories; Gemini/Antigravity `--sandbox` and plan mode; Kimi plan mode. Exact flags are verified per tool in phase 1, not assumed.
- `PermissionMode.swift` already maps modes to flags per agent, and `Decisions.swift` already recognises prompts on a session's screen.

## 4. Scope

**In:**
1. **Trust registry.** Before any launch (session, helper, companion), add the launch folder to the tool's trust list; remove entries for throwaway folders when they are cleaned up. One function per tool, each with a test against a temporary home folder.
2. **Role profiles.** A profile table (role × tool → flags + folders) replaces the scattered defaults in `Session.swift`, `Delegation.swift` and the companion launcher. Companions get read-only flags plus a scratch folder per companion per change (`<session data>/companions/<id>/<change>/`).
3. **Companion target = the session's own change** (ONR-104): the review runs on the session's own commits/worktree, never the folder the session happened to start in.
4. **Stuck-prompt watchdog.** If any launched agent still shows a trust or permission prompt after 20 seconds, One Roof turns it into an Inbox card (and phone notification) naming the session, and marks the companion "waiting for you" on the lead's card. Nothing waits silently.
5. **Unfenceable tools.** If a tool has no read-only mode, it may still be a companion only inside an OS-level fence (macOS `sandbox-exec` profile: read the lead's tree, write the scratch folder); until that exists, the New Session screen says it cannot be a companion.
6. **Visible everywhere.** Each agent's role, fence and trust state shows on its row and in the Crew tab ("Reviewer · Codex · read-only · scratch: …").

**Out (later):** network policy per role; secrets redaction; Linux/Windows sandboxes.

## 5. Phases (each lands and ships as a dev release on its own)

1. **Verify flags + trust registry.** For Claude, Codex, Antigravity, Gemini, Kimi, OpenCode: the exact read-only and workspace-write flags, and the trust-list write, proven by a launch that starts with no prompt (one test per tool, temporary home).
2. **Role profiles + scratch folders.** Companions read-only with scratch; helpers fenced to their worktree; leads unchanged except trust.
3. **Companion target fix** (ONR-104) and the **stuck-prompt watchdog**.
4. **OS fence** for tools without a read-only mode; UI labels.

## 6. Done when

- Starting a Crew session with Codex, Antigravity and Kimi companions in a brand-new folder shows no trust prompt anywhere, and every companion writes its verdict.
- A companion that tries to edit the lead's file is refused by its fence (test), and its scratch file exists.
- A helper cannot write outside its worktree (test).
- A forced prompt (a tool with an unregistered folder) becomes an Inbox card within 30 seconds.
- Every agent row shows its role, fence and trust state.

## 7. Questions for the owner

1. Should companions have network access (web search for a security reviewer), or none by default? (Proposed: none.)
2. Should One Roof also pre-trust the main `~/Projects` repos for leads, or only the session's own folders? (Proposed: only folders it launches into.)
3. Is Kimi acceptable as a companion only behind the macOS fence, or should it be blocked as a companion until it has a read-only mode? (Proposed: behind the fence.)
