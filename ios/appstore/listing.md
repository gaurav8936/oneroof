# One Roof for iPhone · App Store listing (LAB-2746; 1.1 draft LAB-2807)

Draft for App Store Connect app "One Roof Sessions" (6842314793). Paste field by field. Limits in brackets.
**1.1 draft (LAB-2807):** alerts for everyone through our alert server (text sealed to the phone's key), works anywhere
(relay fallback, end to end sealed), per-phone keys, revoke and the activity log. Fields below are the 1.1 text; the
1.0 text is in git history. The privacy page (site/iphone/privacy.html) says the same and must be live before 1.1 is
submitted.

## Name [30]
One Roof: Agents on Your Mac

## Subtitle [30]
See and answer your AI agents

## Promotional text [170]
Your coding agents keep working while you're away. Get an alert when one needs you and answer it with one tap, from anywhere. No account, end to end encrypted.

## Keywords [100]
claude,codex,ai agent,terminal,coding,remote,mac,developer,ssh,tmux,approve,cli,llm

## Description [4000]
Coding agents like Claude Code and Codex run for an hour, then stop and wait for an answer. One Roof puts every terminal session on your Mac in your pocket: agents and plain shells alike.

SEE WHO NEEDS YOU
• An alert the moment an agent needs you or finishes, with Allow and Deny right on the alert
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
• Works anywhere: straight to your Mac on home Wi-Fi or Tailscale, and through our end-to-end encrypted relay everywhere else
• Open the app a session is building, right on the phone
• Pair more than one Mac and see one list; search across every session

PRIVATE BY DESIGN
Your iPhone talks to a small helper you install on your own Mac. Each iPhone gets its own key when you pair; every request, every frame of the live terminal and the text of every alert is sealed so only your Mac and your iPhone can read it. When your iPhone can't reach the Mac directly, and for alerts, our relay passes the sealed bytes along without being able to read them. See and remove paired iPhones from the Mac or the app, and review every iPhone action in the Mac's activity log. No account, no analytics.

Setup takes a minute: install the helper with one command, scan a QR code. Or tap Try the demo to look around first.

## What's New (1.1)
• Alerts: know the moment a session needs you or finishes; answer from the alert (risky commands still ask for Face ID in the app)
• Works anywhere: when your Mac isn't reachable directly, One Roof connects through an end-to-end encrypted relay
• Every iPhone has its own key; see and remove paired iPhones, and view your Mac's activity log in Settings
• Needs the Mac helper 0.9 (roof-phone pair again to switch an older pairing to keys)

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
Data Not Collected (1.1 too: keep the answer). Reasoning to check against Apple's definition ("collect" = transmitted
off the device in a way that lets us or third parties access it beyond what is needed to service the request in real
time): keys and settings stay on the device; session content goes to the user's Mac, through the relay only sealed (we
can't read it); the push token goes to the user's Mac (sealed) and, with each alert, through the relay to APNs, which
keeps nothing on disk and never logs tokens (relay/README.md § Logs). Owner: confirm before submitting.

## Export compliance
1.0: only exempt encryption (HTTPS / OS crypto). ITSAppUsesNonExemptEncryption = NO in Info.plist.
**1.1, owner to decide before submitting:** the app now encrypts its own traffic end to end with standard algorithms
(X25519, HKDF-SHA256, ChaCha20-Poly1305) through Apple's CryptoKit, for the user's own data in transit, not proprietary
crypto. Apple's questionnaire treats "standard encryption algorithms instead of, or in addition to, Apple's OS
encryption" differently from HTTPS-only; the mass-market exemption (EAR 740.17(b)(1)) most likely applies, which may
need the annual self-classification report. Info.plist still says NO; answer the questionnaire in App Store Connect
and change the key if the answer is Yes.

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
Settings › Look. Starting new sessions and the dev-server preview need a real Mac and are disabled in the demo.
Alerts (1.1): the user's Mac sends them through our alert server (relay.zibajoon.com) to APNs; the alert text is
encrypted to the phone's key and a Notification Service Extension shows it. The demo sends no alerts.

Why NSAllowsArbitraryLoads: the app connects to the helper on the user's own Mac, by its local network address
(e.g. 192.168.1.20:3972, MacBook-Pro.local:3972) or its Tailscale address (100.x.y.z). These are private addresses
with no public certificate, so App Transport Security can't apply; the app never loads web content from the internet
(the dev-server preview shows the user's own Mac's local server). The relay (1.1) is reached over TLS (wss://), and
everything the app sends directly or through it is additionally encrypted end to end.

Sign-in: none required.
