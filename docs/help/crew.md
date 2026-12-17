# Crew: companions and subagents

Every agent session has a **crew**: the **lead** (the session's agent), **companions** that check its work, and **subagents** that share it. Any coding agent can fill any slot.

## Companions

A companion stays with the session and checks what it produces. New Session's **Companions** row (on Auto, Closed-Weight and Open-Weight) starts with a reviewer from a different vendor than the lead, and a second reviewer when "Two reviewers" is on. **+ Add companion** adds one more, as any role on any coding agent:

| Role | What it checks | When |
|---|---|---|
| Reviewer | what is wrong with each change | after each change |
| Verifier | the session's own claims (tests, done-when), by running them | after each change |
| Test writer | which important behaviours have no test | after each change |
| Security reviewer | secrets, unsafe input, new dependencies, permissions | after each change |
| Plan reviewer | the plan, before code (recorded now; runs once the plan hook lands) | on the plan |

Roles are defined in `agent-routing/companions.json`; your own copy in `~/.config/oneroof/agent-routing/companions.json` wins, so you can add a role without changing One Roof.

**Ask me after N rounds on one change.** A round is one back-and-forth on one change: the companions check it, the lead fixes what they found. After N rounds with findings still open, that change comes to you (Needs decision); the next change starts fresh. The companions keep watching for the whole session.

## Subagents

- **Off** (default): the agent starts its own helpers (Claude's built-in subagents), as many as it decides.
- **Managed**: One Roof is the only way helpers start. The lead runs `roof session delegate --agent codex[:model] [--cwd <worktree>] -- "<task>"`; One Roof checks the agent is allowed and the session is under its cap, starts the helper headless as a child session, and prints its id (`roof session wait <id> --for-exit`, then `roof session capture <id>` for its report). Claude's own subagent tool is switched off; for agents whose CLI has no such switch, the cap is in their brief.

## The Crew tab

A session's **Crew** tab shows the lead with "Subagents n of cap" and "Change k · round r of N", each companion with what it is doing now and its latest verdict, then the subagent cards. In Sessions › All sessions, **View** opens a finished session on this tab without starting anything.
