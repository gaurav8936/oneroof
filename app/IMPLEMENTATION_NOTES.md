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
