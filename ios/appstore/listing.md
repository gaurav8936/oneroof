# One Roof for iPhone · App Store listing (LAB-2746)

Draft for App Store Connect app "One Roof Sessions" (6842314793). Paste field by field. Limits in brackets.

## Name [30]
One Roof: Agents on Your Mac

## Subtitle [30]
See and answer your AI agents

## Promotional text [170]
Your coding agents keep working while you're away from the Mac. See which one needs you and answer it with one tap. No account, no cloud server.

## Keywords [100]
claude,codex,ai agent,terminal,coding,remote,mac,developer,ssh,tmux,approve,cli,llm

## Description [4000]
Coding agents like Claude Code and Codex run for an hour, then stop and wait for an answer. One Roof puts every terminal session on your Mac in your pocket: agents and plain shells alike.

SEE WHO NEEDS YOU
• Every session on your Mac in one list, the ones waiting for you on top
• Answer an agent's question with one tap: Yes, Yes and don't ask again, or tell it what to do
• Face ID before anything risky, like a command that deletes files

REVIEW AND STEER
• Watch any session live, scroll smoothly, type or speak a prompt
• Saved commands and a key bar with Esc, Tab, Ctrl and arrows
• See what changed: the files and the diff; long-press a line to tell the agent what to fix
• A conversation rail on the right edge: slide to any earlier turn and jump straight to it
• A compact view that hides code until you want it; replies read aloud
• Attach screenshots and photos to a prompt

ANY TERMINAL
• Sessions from the One Roof Mac app, tmux, Terminal and iTerm tabs, or anything you start with roof-phone run
• Works on home Wi-Fi, and anywhere with Tailscale
• Open the app a session is building, right on the phone
• Pair more than one Mac and see one list; search across every session

PRIVATE BY DESIGN
Your iPhone talks only to a small helper you install on your own Mac. There is no account, no server of ours and no analytics.

Setup takes a minute: install the helper with one command, scan a QR code. Or tap Try the demo to look around first.

## What's New (first release)
First release.

## URLs
- Support: https://gaurav8936.github.io/oneroof/iphone/
- Privacy policy: https://gaurav8936.github.io/oneroof/iphone/privacy.html
- Marketing: https://gaurav8936.github.io/oneroof/

## Category
Primary: Developer Tools · Secondary: Productivity

## Age rating
4+ (no objectionable content; user-generated content: none shown from other people; unrestricted web access: NO — the
preview opens only the user's own Mac's dev server).
Check against the questionnaire: "Unrestricted Web Access" — the dev-server preview is a WKWebView limited to the Mac's
proxied ports; answer No.

## App Privacy ("nutrition label")
Data Not Collected. (Pairing token, settings stay on device; content goes only to the user's Mac; push tokens go to
the user's own Mac, which calls APNs with the user's own key.)

## Export compliance
Uses only exempt encryption (HTTPS/standard OS crypto, no proprietary algorithms). ITSAppUsesNonExemptEncryption = NO
in Info.plist (check it is set; add if not).

## Screenshots
6.9-inch (1320×2868) and 6.5-inch (1284×2778), taken in Try the demo:
1. List with "Fix the checkout tests · needs you" on top — caption "See who needs you, at a glance"
2. Question card with the three buttons — "Answer with one tap"
3. Live terminal (Fix the checkout tests) — "Watch it work, live"
4. Conversation rail with the preview bubble — "Jump to any turn"
5. Changes → diff of total.ts — "See exactly what changed"
6. Settings › Look grid — "Six looks, like the Mac"

## App Review notes [4000]
One Roof is a remote for coding-agent sessions running on the user's own Mac. It connects to a small helper the user
installs on their Mac (https://gaurav8936.github.io/oneroof/iphone/); there is no server or account.

To review without a Mac: on the first screen tap "Try the demo". It pairs with a built-in demo Mac (no network) with
three sessions. Suggested path: open "Fix the checkout tests" → answer the question with "Yes" → ⋯ › Changes → tap a
file for the diff → slide a finger along the right edge for the conversation rail and let go to jump to that turn →
Settings › Look. Starting new sessions and the dev-server preview need a real Mac and are disabled in the demo. This version
sends no push notifications.

Why NSAllowsArbitraryLoads: the app connects only to the helper on the user's own Mac, by its local network address
(e.g. 192.168.1.20:3972, MacBook-Pro.local:3972) or its Tailscale address (100.x.y.z). These are private addresses
with no public certificate, so App Transport Security can't apply; the app never loads web content from the internet
(the dev-server preview shows the user's own Mac's local server).

Sign-in: none required.
