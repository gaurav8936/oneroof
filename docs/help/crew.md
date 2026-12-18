# Crew: companions and subagents

Every agent session has a **crew**: the **lead** (the session's agent), **companions** that check its work, and **subagents** that share it. Any coding model can fill any slot: a subscription agent (Claude, Codex, Kimi, Antigravity, Gemini) or an open-weight model run through OpenCode. Operators such as Hermes act in the world rather than write code, so they never fill a companion or helper slot; New Session lists them under their own **Operators** heading.

## Choosing a crew in New Session

New Session has one **Crew** card: four presets and a one-line summary of who checks the work, after how many rounds it comes to you, and how subagents work.

| Preset | What happens |
|---|---|
| **Solo** | nobody checks the work |
| **Reviewed** (default) | a reviewer, and a second one, each from a different vendor than the lead |
| **Reviewed + verified** | the reviewers, plus a Verifier on a third vendor that re-runs the session's own claims |
| **Team** | the reviewers, plus up to 3 helpers started only through One Roof |

Hover a preset to see the agents it will use for your lead. **Edit crew…** opens the **Crew** screen; any change there shows the preset as **Custom** (Reset goes back to the preset).

## The Crew screen

Three sections, one job each:

- **Companions.** One row per companion: its role and what it checks, the agent (a menu; never the lead's own), and ✕ to remove it. **Add reviewer** adds a reviewer on the next vendor not already there. **Add another role…** opens a card for each role; a click adds it on a free agent, which you can change in its row.
- **Review rounds.** "Ask me after 1 · 2 · 3 · 5 rounds on one change."
- **Subagents.** Model or Manual (One Roof · soon). In Manual: the cap and the agents the lead may use.
- Every agent menu is grouped: **Subscriptions**, then **Open-weight** (each model from New Session's Open-Weight list, run on OpenCode with your saved provider key).

## Companions

A companion stays with the session and checks what it produces. Roles:

| Role | What it checks | When |
|---|---|---|
| Reviewer | what is wrong with each change | after each change |
| Verifier | the session's own claims (tests, done-when), by running them | after each change |
| Test writer | which important behaviours have no test | after each change |
| Security reviewer | secrets, unsafe input, new dependencies, permissions | after each change |
| QA tester | uses the change as a person would: runs it and tries the done-when | after each change |
| Docs checker | help pages, changelog and comments still match the code | after each change |
| Performance reviewer | repeated work, blocking calls, unbounded growth | after each change |
| UX & accessibility reviewer | clarity, crowding, labels, keyboard and VoiceOver on the screens touched | after each change |
| Plan reviewer | the plan, before code (recorded now; runs once the plan hook lands) | on the plan |
| Wrap-up checker | done-when met, tests green, docs and tracker updated (recorded now; runs once the end hook lands) | at the end |

An open-weight companion always runs fenced: it reads the lead's work, writes only its own scratch folder and the review's verdict folder (a macOS write fence), runs only read-only shell commands, and has no web tools (OpenCode's own permission rules). Goose cannot be a companion or a helper yet (no fenced headless run).

Each agent fills at most one per-change role in a session. Roles are defined in `agent-routing/companions.json`; your own copy in `~/.config/oneroof/agent-routing/companions.json` wins, so you can add a role without changing One Roof.

**Ask me after N rounds on one change.** A round is one back-and-forth on one change: the companions check it, the lead fixes what they found. After N rounds with findings still open, that change comes to you (Needs decision); the next change starts fresh. The companions keep watching for the whole session.

## Subagents

- **Model** (default): the agent starts its own helpers (Claude's built-in subagents), as many as it decides.
- **Manual**: you choose the agents and the cap; One Roof is the only way helpers start.
- **One Roof** (coming next): like Manual, but One Roof picks the agent for each piece of work.
- In Manual, the lead runs `roof session delegate --agent codex[:model] [--cwd <worktree>] -- "<task>"`; One Roof checks the agent is allowed and the session is under its cap, starts the helper headless as a child session, and prints its id (`roof session wait <id> --for-exit`, then `roof session capture <id>` for its report). Claude's own subagent tool is switched off; for agents whose CLI has no such switch, the cap is in their brief.
- An open-weight helper: `--agent opencode` (the model chosen on the Crew screen) or `--agent opencode:<provider/model>`, e.g. `opencode:fireworks-ai/accounts/fireworks/models/glm-5p3-flash`. It runs `opencode run` fenced to its `--cwd` worktree (writes nowhere else, no web tools, no helpers of its own); One Roof refuses it when the model is not on the Open-Weight list or no key for its provider is saved.

## The Crew tab

A session's **Crew** tab shows the lead with "Subagents n of cap" and "Change k · round r of N", each companion with what it is doing now and its latest verdict, then the subagent cards. In Sessions › All sessions, **View** opens a finished session on this tab without starting anything.

## When companions start

Companions start **with the lead**: the moment a session with a crew starts, each companion opens on standby under it in the session list and waits. When the lead makes its first change, that change goes to the same companion session, and every later round continues there.

One Roof reviews the work wherever the session does it: the folder it started in, any repo it moves into, and any workspace repo where it commits with the session's project code. Until there is something to check, the Crew tab says the companions are waiting and why. Helpers the lead starts with `roof session run` or `roof session delegate` end with the lead, like its companions.

