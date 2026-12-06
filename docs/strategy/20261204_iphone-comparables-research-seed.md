# One Roof for iPhone: comparable products (research input, NOT verified)

**Status:** input for LAB research issue (see Linear, CMN-FOCUS-20261207 · F1). The owner pasted this on 4 Dec 2026. It's raw input and nothing here has been checked: verify every product, claim, price and link live before quoting any of it (rule: verify before quoting).

## Products and features to check

| Product | What it claims (unverified) | Features worth checking for the One Roof iPhone app |
|---|---|---|
| Happier / Happy Coder | Open-source companion app for iPhone, end-to-end encrypted (AES-256-GCM). Reaches agents on the Mac (Claude Code, Codex, Grok, Gemini, Cursor, OpenCode, Copilot) through a relay or Tailscale. Start sessions with `happy` / `happy codex` as a wrapper. | Push notifications for approvals and completion, diff review, voice, QR or CLI pairing, a relay (no Tailscale needed), encryption |
| Lumzoi Desk | Remote access to the Mac's terminal, desktop and dev server. The shell stays alive on the Mac for up to 7 days if the phone loses signal (Mac set not to sleep). | Dev-server preview on the phone, long-lived sessions, desktop view |
| Claude Code `/remote-control` + Claude app (Code tab) | Pick up the running Claude Code session from the Claude iPhone app; can be on by default via `/config`. | First-party take-over of a running session, approvals |
| Codex in the ChatGPT desktop app + ChatGPT iPhone app | Settings → Connections → Control this Mac or PC, scan a QR code, pick the Mac on the phone. Attaching to a `codex` started in a terminal is unverified. | QR pairing, choosing the Mac |
| Termius + Tailscale + tmux | SSH from the iPhone into the Mac and attach to the same tmux session. Works for any CLI agent and survives phone disconnects. | Survives disconnects, works with any agent, key bar |
| Jump Desktop | Remote control of the Mac's existing windows (Warp, Cursor, VS Code) from the iPhone. | Catch-all for sessions started without remote access in mind |

## Questions the research must answer

1. Where One Roof is different or better:
   - one place for every agent (Claude, Codex, Kimi, Gemini …) with status ("Needs you", "Working");
   - sessions keep running in roofd whether or not anything is attached;
   - the phone is a second screen beside the Mac, not a take-over;
   - nothing goes through a server, the Linear/projects context, starting a session in a project from the phone.
2. Where it's worse or missing something:
   - push notifications;
   - a relay so it works without Tailscale;
   - encryption beyond Tailscale's WireGuard (the bridge speaks plain http with a token);
   - diff review, voice, approvals UI;
   - App Store availability.
3. Which features to bring into the iPhone app, ranked by value / effort. Turn each into a Linear issue.
4. Feeds the blog post (how the setup was done) and the App Store listing copy.
