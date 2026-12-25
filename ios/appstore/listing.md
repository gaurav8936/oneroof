# One Roof Sessions · App Store listing (LAB-2746; 1.1 LAB-2807; 1.5.1 ONR-232)

The App Store Connect app "One Roof Sessions" (6842314793): ONE universal record for iPhone and iPad (bundle
io.github.gaurav8936.oneroof.ios, TARGETED_DEVICE_FAMILY 1,2; on an iPad the app shows the iPad shell, `OneRoofPad/`).
Limits in brackets. **These fields are what 1.5.1 ships (ONR-APPSTORE-01, 24 Dec 2026).** `ios/appstore-submit.py
--listing ios/appstore/listing.md` writes Promotional text, Description, Keywords and App Review notes from this file
into the version it submits, so edit them here, never only in App Store Connect. Earlier text (1.0, 1.1, 1.2) is in
git history.

## Name [30]
One Roof Sessions

(App Store Connect app info. The 1.0 draft name "One Roof: Agents on Your Mac" was never used.)

## Subtitle [30]
See and answer your AI agents

## Promotional text [170]
Your coding agents keep working while you're away from the Mac. See which one needs you, answer with one tap, or start one with a crew. Now on iPad too.

## Keywords [100]
claude,codex,ai agent,terminal,coding,remote,mac,developer,ssh,tmux,approve,cli,llm,ipad

## Description [4000]
Coding agents like Claude Code and Codex run for an hour, then stop and wait for an answer. One Roof puts every terminal session on your Mac on your iPhone and iPad: agents and plain shells alike.

SEE WHO NEEDS YOU
• Every session on your Mac in one list, the ones waiting for you on top
• Answer an agent's question with one tap: Yes, Yes and don't ask again, or tell it what to do
• An alert when a session needs you or finishes
• Face ID before anything risky, like a command that deletes files

START AND STEER
• Start a session on any of your Mac's agents and models, alone or with a crew: reviewers, a verifier and helpers
• See each companion's work and verdict, who started whom, and review rounds folded under their session
• Browse by your Mac's windows, with each session's companions, subagents and background work
• Watch any session live, type or speak a prompt; a swipe scrolls, Back to bottom brings you home
• Read the whole conversation of Claude, Codex, Antigravity and Gemini CLI sessions
• See what changed: the files and the diff; long-press a line to tell the agent what to fix
• Attach screenshots and photos to a prompt; saved commands and a key bar with Esc, Tab, Ctrl and arrows

FILES AND PAGES FROM YOUR MAC
• The PDFs, spreadsheets, decks and images your agents make, listed by session and day; open and share them
• Viewer: a browser inside a session that opens pages through your Mac, so its localhost servers and VPN sites work

ON IPAD
• The Mac app's sidebar and places: Home, Inbox, Sessions, Projects and more, a grid of live terminals and ⌘K
• Act on the Mac from the iPad: go on or stop reviews, rename a session, attach a Linear issue, plan new work

ANY TERMINAL
• Sessions from the One Roof Mac app, tmux, Terminal and iTerm tabs, or anything you start with roof-phone run
• Works on home Wi-Fi, with Tailscale, or anywhere through the end-to-end sealed relay
• Pair more than one Mac and see one list; search across every session
• Five looks: Ink, Graphite, Night, Lagoon and Indigo

PRIVATE BY DESIGN
Your iPhone or iPad talks to a small helper on your own Mac. There is no account and no analytics. Away from home, an optional relay we run passes along data sealed end to end with keys only your device and your Mac hold; it cannot read it. Alerts work the same way: the alert server and Apple see only "A session needs you".

Setup takes a minute: One Roof for Mac 2.2.6 or later, then scan a QR code. Or tap Try the demo to look around first.

## What's New (1.5.1)
`ios/release-notes/1.5.1-app-store.txt`: everything since 1.2, the last App Store version (1.4.0 to 1.5.1 went to
TestFlight only). The per-build TestFlight notes are the other files in `ios/release-notes/`.

## URLs
- Support: https://gaurav8936.github.io/oneroof/iphone/
- Privacy policy: https://gaurav8936.github.io/oneroof/iphone/privacy.html
- Marketing: https://gaurav8936.github.io/oneroof/

## Category
Primary: Developer Tools · Secondary: Productivity

## Age rating
**1.5.1 (ONR-232): Unrestricted Web Access = YES.** The Viewer (LAB-2892, `OneRoofPhone/SessionViewer.swift`) is a
browser with an address bar: any address the user types opens through the Mac's proxy, so it is no longer limited to
the Mac's own dev servers. Apple asks apps with a general browser to say so; the rating goes up, which costs a
developer tool nothing, and answering No risks a rejection. `appstore-submit.py --web-access yes` sets it on the
editable app info. Everything else stays None / No (no user-generated content from other people, no messaging,
no ads). 1.0 to 1.2 answered No: then the preview opened only the Mac's proxied ports.

## App Privacy ("nutrition label")
Data Not Collected (unchanged through 1.5.1). Reasoning against Apple's definition ("collect" = transmitted off the
device in a way that lets us or third parties access it beyond what is needed to service the request in real time):
keys and settings stay on the device; session content, crews, the Mac's windows and Viewer pages go between the
device and the user's own Mac, through the relay only sealed (we can't read it); the push token goes to the user's Mac
(sealed) and, with each alert, through the relay to APNs, which keeps nothing on disk and never logs tokens
(relay/README.md § Logs). The privacy page (`site/iphone/privacy.html`) says the same and covers iPad.

## Export compliance
1.0: only exempt encryption (HTTPS / OS crypto). ITSAppUsesNonExemptEncryption = NO in Info.plist.
**1.1 (decided 6 Dec), unchanged through 1.5.1:** still exempt. All of the app's own end-to-end encryption (X25519,
HKDF-SHA256, ChaCha20-Poly1305) goes through Apple's CryptoKit, which Apple counts as encryption within the operating
system, the same category as HTTPS through URLSession. ITSAppUsesNonExemptEncryption stays NO, so App Store Connect asks
nothing and no documentation is needed. Sources (checked 6 Dec 2026): Apple's ITSAppUsesNonExemptEncryption
documentation; guides that list CryptoKit with CommonCrypto and Keychain Services as OS-provided encryption. Revisit
only if the app ever ships its own crypto code (not CryptoKit).

## Screenshots
For 1.5.1, use the sets ONR-231 (lane C) made in Try the demo on 24 Dec 2026, in `design/store/20261224_appstore-1.5/`
(git-ignored design folder):
- iPhone 6.9-inch (APP_IPHONE_67, 1320×2868), `iphone/01…05`: sessions list, live terminal with the question card, New
  Session with a crew, Subagents and helpers, Edit crew. They replace the 9 on-device APP_IPHONE_61 shots from 1.0/1.2
  (IMG_5565…5574, before 1.4).
- iPad 13-inch (APP_IPAD_PRO_3GEN_129, 2064×2752), `iPad/01…05`: sessions and live terminal, grid of live terminals,
  Inbox, ⌘K, Files. Apple requires an iPad set now that the app is universal.
Upload after `appstore-submit.py --prepare`: `python3 ios/asc-screenshots.py upload --display-type APP_IPHONE_67 --dir
design/store/20261224_appstore-1.5/iphone --replace --submit`, then the same with `APP_IPAD_PRO_3GEN_129` and `.../iPad`.
`ios/asc-screenshots.py list` shows every set of the editable version. Needs the App Manager key (`ios/README.md`).

## App Review notes [4000]
One Roof is a remote for coding-agent sessions running on the user's own Mac. It connects to a small helper that comes with One Roof for Mac (https://gaurav8936.github.io/oneroof/iphone/); there is no server or account. One app for iPhone and iPad: on an iPad it shows the iPad layout (a sidebar with the Mac app's places).

To review without a Mac: on the first screen tap "Try the demo". It pairs with a built-in demo Mac (no network) with three sessions. Suggested path on iPhone: open "Fix the checkout tests", answer the question with "Yes", then ⋯ › Changes and tap a file for the diff, then Settings › Look. On iPad the same demo opens in the iPad layout: pick Sessions in the sidebar. Starting new sessions (and crews), the Viewer and the iPad's actions on the Mac need a real Mac; in the demo they say so.

Alerts: the user's Mac sends them through our alert server (relay.zibajoon.com) to APNs; the alert text is encrypted to the device's key and a Notification Service Extension shows it. The demo sends no alerts.

Viewer: a browser inside a session. Every page it opens is fetched by the user's own Mac through the helper's proxy (so the Mac's localhost servers work); the app itself loads nothing from the internet directly. We answered Unrestricted Web Access = Yes because the address bar takes any address.

Why NSAllowsArbitraryLoads: the app connects to the helper on the user's own Mac, by its local network address (e.g. 192.168.1.20:3972, MacBook-Pro.local:3972) or its Tailscale address (100.x.y.z). These are private addresses with no public certificate, so App Transport Security can't apply. The relay is reached over TLS (wss://), and everything the app sends directly or through it is additionally encrypted end to end.

Sign-in: none required.
