# Crew: a lead, companions that check its work, subagents that share it

**Date:** 2026-12-16 · **Status:** accepted (owner, 2026-12-16: "build all three, test after each") · **Issues:** ONR-83, ONR-84, ONR-85, ONR-86, ONR-87

## Context
New Session offered two controls that looked related and were not:
- **Subagent delegation** (Solo · Up to 2 · 3 · 5) appeared only on Auto. It wrote one sentence into the opening message naming Codex, Antigravity and Kimi as helpers the lead *may* use. Nothing enforced it, and no lead ever used it: Claude's own built-in subagents (Opus, Haiku) were always one step away and unlimited. Those were the only subagents the Subagents tab ever showed.
- **Adversarial review loop** (≤ 3 rounds, two reviewers) was One Roof's own process. It counted rounds for the whole session and switched off for good after the first pass or "Needs decision". Because worktrees were mapped to the main checkout, a session that committed only in `<repo>/.worktrees/<unit>` was never seen to change at all (ONR-83).

The owner's intent (2026-12-16): a review agent is created with every session, from a different model, and stays alive with it; the user may add more agents alongside it; any coding agent, open-weight models included, can fill any slot; the design must generalize.

## Decisions
1. **Terms.** The **lead** is the session's agent. **Subagents** work *for* the lead: they get a piece of the job, report back, and end. **Companions** work *alongside* the lead: they stay for the whole session and check what it produces. "Reviewer", "verifier", "test writer" and similar are a companion's **role**.
2. **Any coding agent in any slot.** Lead, companion and subagent are each an agent plus a model (Claude, Codex, Antigravity, Kimi, Gemini, or an open-weight model through OpenCode or Goose).
3. **Companions.** On by default: one reviewer from a different vendor than the lead. The user can switch it off or add more, each with a role and a trigger: on the plan, after each change, or at the end. Roles are config (instructions, trigger, verdict shape) in `Resources/agent-routing/roles.json`, so a new role needs no code. Companions are a list, not a number.
4. **Changes and rounds.** A *change* is new work by the session since the last review: its own commits (subject carries its ticket, or its workstream tag when it has no ticket) in any repository or linked worktree it works in, plus files changed since it started. Files that were already there when it started are not its work. **Rounds per change** caps how often one change goes back and forth before the owner decides. After a pass or a "Needs decision" the loop keeps watching and reviews the next change (ONR-83).
5. **Subagents.** **Off**: the agent keeps its built-in subagents, unlimited, as today. **Managed**: One Roof switches the built-in subagent tool off (Claude: deny the Task/Agent tool in the session's settings; an agent with no off switch gets the cap in its instructions and any helper started outside the tool is flagged). It then gives the lead one **delegate** tool (MCP): agent, task, folder. Each call starts a child session in its own worktree and returns the report and diff. The tool refuses calls past the cap. Allowed agents include Claude models, so nothing is lost. **Pick** lets the lead choose from the allowed set; **Auto** (later) routes each piece with the existing task routing.
6. **Two numbers, both enforced:** the subagent cap (managed mode) and the rounds per change. Companions never count against the subagent cap.
7. **Screens.**
   - New Session: a Companions row and a Subagents row on every tab (Auto, Closed-Weight, Open-Weight).
   - Session list: one row per companion (role · agent, what it is doing now, latest verdict), not one row per round. Subagent rows show only while running, then fold into a count. "Needs decision" shows on the lead's card.
   - A **Crew** tab replaces Subagents (and absorbs the Agents tab, ONR-46). It shows the lead with both counters, the companions and the subagents, live, with the timeline and the all-sessions view kept.

## Order
1. ONR-83: the change-based, worktree-aware review loop (this record's decision 4).
2. Finish the open-weight work (ONR-78, 79, 81, 82, 80), land it, and ship a dev release.
3. ONR-85: one Crew setup per session with roles in config. ONR-86: managed delegation. ONR-87: the screens. Each step lands and ships on its own, tested after each.

QA of this feature runs separately afterwards, as a QA project in One Roof's QA place. The owner will review that plan first.

## Consequences
- Sessions saved before keep working: the new fields are optional, and a session saved mid-review continues its change.
- "Off" is the only end state of the review loop. Closing the session still stops it, and Pause still applies.
- The old fields (adversarial review on/off, two reviewers, second reviewer, max subagents) migrate into the Crew setup in ONR-85.
