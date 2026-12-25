# Implementation notes

Deviations from the UI v2 packet and decisions made while building (app/CLAUDE.md §2). Newest first.

## ONR-109 · Session agents in four groups (owner 2026-12-17)

What: every agent that belongs to a session sits in up to four groups, in this order, each closed by default with a
count, a one-word state and a summary: Companions · Subagents · Helpers · Background. Empty groups are not shown. The
session card (Sessions list) and the Crew tab draw the same groups.

Code:
- `Sources/OneRoofCore/SessionAgentGroups.swift`: the pure model (`SessionAgentGroups.build`) and the rules below.
- `Tests/OneRoofCoreTests/SessionAgentGroupsTests.swift`: 13 tests (each group, the helper-vs-background rule, the
  screen parse, order, empty groups, remembered open keys).
- `Sources/OneRoof/UI/V2/V2SessionAgentGroups.swift`: `SessionAgentGroupsView` and the AppModel glue.
- `V2SessionColumn.swift` (card footer) and `V2SessionViews.swift` (Crew tab, `CrewHeader` and `CrewGroupsOnly`).

How each group is detected:
- **Companions**: card: the review-tagged child sessions listed in the same section (as ONR-66's pill counted, review
  R3), state from `ReviewHold.state`. Crew tab: the Crew's companion lines (`CrewSummary`), state from verdict + "now";
  a line opens its latest review session of that agent, else the lead.
- **Subagents · Auto**: the lead's own subagent traces (`model.subagents[id]`, Subagents.swift), parents before their
  children (a subagent's own subagent one level deeper). Inferred (non-Claude) children count as Auto too.
- **Subagents · Managed**: child sessions labelled `delegate-<agent>-<n>` (`Delegation.isDelegated`); a delegate's own
  delegates show one level deeper. "n of cap" when the Crew's subagents are managed.
- **Helpers**: any other child session whose program is an agent.
- **Background**: other child shells adopted from the runtime (started with `roof session run`), plus monitors and
  background shells the lead's caption reports ("1 monitor still running", "2 background shells", "3 background
  tasks"; parsed only while the lead is live). The caption is what the card already shows; One Roof has no other view
  of the agent's own background jobs.

Helper-vs-background rule (`SessionAgentGroups.kind(ofChild:)`): review-tagged → Companions; `delegate-…` → Subagents;
`session.agent.isAgent`, or a shell whose name or terminal title starts with an agent program (claude, codex, kimi,
gemini, agy, opencode, goose; `VAR=x`, env/exec/npx/bunx/nohup/time skipped, path reduced to its name) → Helpers;
another adopted shell → Background; a terminal the owner opened from the session (not adopted) → no group (it stays
a Shell tab).

Decisions:
- The card's Companions group replaces ONR-66's "▾ N reviewers/companions" pill. Opening it shows the same reviewer
  tree under the card (rows, REVIEWER tag, PASS / FINDINGS / no answer badges, click to open), so nothing is lost.
  Its default changes from open (ONR-66) to closed, per this ask. The old `v2ClosedReviewFolds` key is no longer read.
- Open groups are remembered in `UserDefaults` key `v2SessionAgentGroupsOpen` as newline-separated
  `<place>|<session>|<group>` keys; card and Crew tab remember separately.
- The Crew tab keeps its lead line, the "No companions" line and the subagent cards below; the groups sit between.
  A session with no Crew now shows its groups there too (`CrewGroupsOnly`).
- Clicking a session member selects it (as a companion row does); an Auto subagent opens its trace on the Crew tab.
- Colours: ThemeTokens only (accentText, statusDone, needsText, text2/3, separator, selection); glyphs ▸ ▾ ↳ only.

Not verified: no self-test capture or visual check in Daylight / Graphite / Midnight was run for this change.

# One Roof app · implementation notes

Deviations, decisions and unverified points (app/CLAUDE.md: "Deviations: IMPLEMENTATION_NOTES.md").

## ONR-108 · No waiting: trust and fences (2026-12-17)

Scope: `docs/projects/onr-scope/README.md` (owner decisions §2, §8).

### What was built

- **Setting** `AppSettings.noWaitingTrustAndFences` (default false, decoded with a default). Settings › Agents › "Trust and fences" toggle "No waiting: trust and fences". Off = the launch paths take exactly today's branches (every new code path is behind the flag, except the watchdog).
- **Trust registry** `OneRoofCore/AgentTrust.swift`. Called before every app launch (`AppModel.launch`, which normal sessions and companions both go through) for the folder the process starts in, and by `roof session delegate` (roofd) for a helper's `--cwd`, when the lead was launched with the setting on (env `ONEROOF_NO_WAITING=1`).
- **Role fences** `OneRoofCore/RoleProfile.swift` (lead / helper / companion × agent). Companions start in `<session data>/companions/<companion id>/` (`Session.workFolder`; session data = `<projects>/labs/oneroof/scratchpad/review-loops/<lead id>/`, where the verdict already lives; the verdict path is unchanged).
- **Stuck-prompt watchdog** `OneRoofCore/StuckPrompt.swift` + `EngineHub.watchStuckPrompts` (always on). One Inbox card (a `Decision` with pattern prefix `stuck:`, Inbox kind `.waiting`, no buttons, ↩ does nothing) per wait over 20 s; leaves when the prompt does; companion shows "waiting for you" on the lead's Crew tab.
- **Labels**: fence on the pane header meta line, the Plan panel facts ("Fence") and the Crew tab (chips), only when the setting is on.

### Decisions

1. **Companions start in their scratch folder, not the lead's tree.** Every tool's "workspace" (the folder its sandbox lets it write) is then the scratch folder; the lead's tree is read by absolute path (the reviewer prompt gets a fence brief naming both). This also means trust is registered for the scratch folder, a folder One Roof created (owner decision 2), not for the lead's repo.
2. **Codex companion uses `--sandbox workspace-write` (workspace = scratch), not `--sandbox read-only`.** Read-only would stop it writing its verdict file. Flags: `--cd <scratch> --sandbox workspace-write --ask-for-approval never --add-dir <round folder>`. The sandbox keeps the network off by default.
3. **Claude companion uses `--permission-mode dontAsk`** (works in an interactive session: anything not allowed is refused, never asked) with `--allowedTools Read Glob Grep LS Edit(//<scratch>/**) Edit(//<round>/**)` + read-only `Bash(git diff*)`-style rules, `--disallowedTools NotebookEdit WebFetch WebSearch`. Plan mode was rejected: it ends on an "approve the plan?" prompt, which would wait. Claude 2.1.332 warns that `Write(path)` rules are ignored and `Edit(path)` covers every file-editing tool, so only `Edit(...)` rules are passed.
4. **Antigravity companion**: `--dangerously-skip-permissions --sandbox --add-dir <scratch> --add-dir <round> --settings {"permissions":{"deny":["write_file(<lead>)"]}}`.
5. **Gemini CLI companion**: `--approval-mode yolo --sandbox --include-directories <round>` (seatbelt default profile: writes only in the project folder = scratch, temp and included folders). Its sandbox keeps network on (the CLI itself runs inside it and needs its API).
6. **Kimi is blocked as a companion and as a helper while the setting is on** (owner decision 3; `--yolo` is unfenced). A macOS `sandbox-exec` fence was not attempted in this phase. A blocked companion's slot records an ERROR verdict with the reason; the Crew line shows "cannot be fenced"; the delegate door refuses with the reason.
7. **Helpers**: flags unchanged (Claude `acceptEdits`, Codex `workspace-write`, Gemini `auto_edit`, Antigravity `accept-edits`); the fence is the delegate door's `--cwd` (the worktree), plus trust for it.
8. **Leads**: flags unchanged; trust only. Fence label "session folder".
9. **Antigravity's trust list is `~/.gemini/antigravity-cli/settings.json` → `trustedWorkspaces`**, not `~/.gemini/trustedFolders.json` as the scope assumed (that file is Gemini CLI's). Matched to what is on this Mac.
10. Trust writers never create a missing Claude / Antigravity settings file (the tool's first run does), never overwrite an owner's `untrusted` (Codex) or `DO_NOT_TRUST` (Gemini), skip Codex files that keep projects as inline tables, and write only if the file did not change between read and write (Claude rewrites `.claude.json` while it runs). JSON files are rewritten through `JSONSerialization` (content kept; key order not).

### Verified on this Mac (2026-12-17)

- Trust file formats: Claude `projects[path].hasTrustDialogAccepted` (`~/.claude.json` for the first account, `$CLAUDE_CONFIG_DIR/.claude.json` for others); Codex `[projects."<path>"] trust_level = "trusted"`; Gemini `trustedFolders.json` `{path(lower-cased on darwin): "TRUST_FOLDER"|"TRUST_PARENT"|"DO_NOT_TRUST"}` (read from the CLI's `normalizePath` / `isPathTrusted`); Antigravity `trustedWorkspaces`; Kimi `workspace-trust/wd_<slug>_<sha256[:12]>` = `{"root","trustedAt"(ms)}` (key rule read from the kimi binary's `encodeWorkDirKey`; the test reproduces three file names Kimi wrote here; Kimi also finds a record by its `root` when the name differs).
- Flags exist in `--help`: Claude 2.1.332 `--permission-mode dontAsk`, `--allowedTools`, `--disallowedTools`, `--add-dir`; Codex 0.177.4 `-C/--cd`, `-s workspace-write`, `-a never`, `--add-dir`; Antigravity `--sandbox`, `--settings`, `--add-dir`, `--dangerously-skip-permissions`.
- Fence behaviour, one headless run each in a scratch folder: **Codex** (`codex exec -C <scratch> --sandbox workspace-write`): write to scratch ok, write to the lead folder "Operation not permitted", network off. **Claude** (`claude -p`, the companion flags): Write to lead refused, Write to scratch done, `touch` in lead refused, no prompt. **Antigravity** (`agy -p`, the companion flags): write_file to lead refused by the deny rule, scratch write done, `touch` in lead "Operation not permitted".

### Unverified

- The same flags in an **interactive** session started by roofd (the runs above were print/exec mode). Codex `-a never` is interactive-only (not passed to `exec`).
- That a registered folder really skips each tool's trust prompt in a live launch (formats match existing entries; no tool was launched interactively).
- Gemini CLI companion fence (Gemini is off by default; not run).
- Whether Antigravity's `--settings` `permissions` replaces or merges the owner's own allow/deny lists for that session.
- Claude Bash rules with a `*` in the middle (`Bash(git -C * diff*)`): accepted, matching not exercised.
- The watchdog's trust-prompt texts were read from each CLI's binary/bundle and the scope; only Claude's appears in an existing test fixture. The watchdog reads screens every 5 s per session, only while the session is not working (or in its first 3 minutes).

### Not done in this phase

- Trust for roofd-scheduled launches (Tonight / loops: roofd cannot read the app's settings) and for `roof session run` (arbitrary commands).
- Removing trust entries when throwaway folders are cleaned up.
- A macOS `sandbox-exec` fence for Kimi; New Session sheet note (the Settings note and the Crew line say why instead).
- ONR-104 companion-target fix (scope §5 item 3) is separate.
