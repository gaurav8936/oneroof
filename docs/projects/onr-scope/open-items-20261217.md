# ONR-BUGS-AND-ASKS: open items at session close (2026-12-17)

Pick-up list for the next session, written by the owner's request at session close. Installed on the Mac: One Roof **2.2.6-dev.11+7440d6c2** (Stage 1 only; Stage 2 not run).

## Next session: the two owner asks

1. **(ONR-112) Move "No waiting: trust and fences" to Settings › Permissions.** Today it sits at the bottom of **Settings › Seats & accounts** (section "Trust and fences", `app/Sources/OneRoof/UI/SettingsView.swift`, inside `agents`, tab index 2). The owner could not find it there. Move the section to the `permissions` page (tab index 9), keep it off by default, update the scope doc §2 (it says "Settings › Agents"), and ship a dev release.
2. **Scheduling a session**: the owner will describe it at the start of the session. The existing issue is ONR-111 ("Scheduled sessions: a 'Scheduled' status and scheduling at any time"). Read it first and treat the owner's description as the spec.

## ONR-108 trust and fences: shipped, not proven live

The setting (`Settings.noWaitingTrustAndFences`, default `false`), the trust registry (`AgentTrust.swift`), role fences (`RoleProfile.swift`) and the stuck-prompt watchdog (`StuckPrompt.swift`, always on) shipped in commit 32eaee76. Unit tests pass. Still open:

- **(ONR-113) Live check:** with the setting on, start a Codex and an Antigravity reviewer in One Roof; confirm neither stops at "trust this folder?" and both run inside their fence. Not done yet.
- The Gemini CLI fence is untested.
- Helpers started with `roof session run` don't get the trust step.
- Trust entries One Roof adds are never removed when a session ends.
- The flags inside roofd interactive sessions are unverified.

## ONR-109 session agent tree: shipped, not looked at

The left session list shows each session's agents as a tree (commit 7440d6c2, per `design/screens/20261217_session-agent-tree/mockup.html`). Open:

- **(ONR-114) Owner visual check** against the mockup. Agents must not take desktop screenshots.
- Tree rows don't show an age ("11m") like the mockup does.

## Parked by the owner ("circle back later")

- **Review R1 and R2 findings** on the Crew case study (ONR-99 / VLN-177).
- **Atlas fix 4c7a081** ("84 reviewed runs"): branch `vln-177-review-r1`, worktree `veylan/veylan-data/wt-crew-r1`. It is now pushed to VeylanAI as a branch; it has no PR and is not deployed.

## Standing rules from this session

- **Visible:** every agent run is a visible One Roof session, never a hidden background process (ONR-103; memory `feedback_everything_visible_in_one_roof`).
- **Never approve:** agents never approve trust or permission prompts for the owner.
- **Layman:** answers to the owner are in layman's terms and short paragraphs.
