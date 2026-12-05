# One Roof for iPhone · gap analysis, feature set, and direct vs relay (5 Dec 2026)

Owner asks (5 Dec): the blog is too small and too wordy; it needs code, specifics and visuals; a real gap analysis with
detailed examples; a feature set built from it; any terminal session, not just agent sessions; and an honest look at a
relay server on our own infrastructure versus the phone talking straight to the Mac, with a security value proposition.
Linear: LAB-ONEROOF-IPHONE milestones M7 (blog v2), M8 (any terminal), M9 (secure everywhere), M10 (polish).

## 1 · Gap analysis: where we are behind, with examples

Each gap names who does it better, a concrete example, and the fix (feature id in § 2).

| # | Gap | Who does it better, and how | Example of the gap today | Fix |
|---|---|---|---|---|
| G1 | **Reaching the Mac away from home needs Tailscale** | Claude Remote Control, Codex, Happy: work on any network out of the box (their relay) | On a hotel Wi-Fi without Tailscale on the phone, the app says "Can't reach your Mac" | S3 relay (fallback), S1 direct stays first |
| G2 | **Push alerts can't work for App Store users** | Every App Store competitor sends push from its own server | Push needs the app's APNs key. Only the app's publisher has it, so a stranger's Mac cannot sign alerts for our app. Today it works only because the owner's Mac holds the owner's key | S4 push relay (content-free, encrypted payloads) |
| G3 | **Plain HTTP + one shared token** | Happy: end-to-end encryption; Termius/Blink: SSH keys | On café Wi-Fi with a LAN address, the token and screen text cross the network in clear; a lost phone can't be revoked alone | S1 per-device keys + encrypted channel, S2 revoke |
| G4 | **Only sessions the helper owns** | Termius + tmux: any shell; Jump: the whole screen | Claude already running in an iTerm tab you opened this morning doesn't show on the phone | T5 Terminal.app + iTerm2 tabs, T3 tmux, T6 shell hook |
| G5 | **Setup takes Terminal** | Codex: scan a QR shown by the Mac app | A new user must paste a curl command and run `roof-phone pair` | P5 helper menu-bar app with the QR, or One Roof's Settings |
| G6 | **Diffs are read-only** | Happier: inline diff comments; GitHub mobile: review | Seeing a wrong line in a diff, you can't say "change this line" from the diff | P2 tap a diff line → comment sent to the session |
| G7 | **Voice is dictation only** | Happier/Omnara: a voice conversation with the agent | Walking, you can dictate a prompt but not hear what the agent said | P3 read-aloud of replies + hands-free answer |
| G8 | **No key bar or saved commands** | Termius: snippets, a full key row (Esc, Tab, Ctrl, arrows) | Sending Ctrl-C or Tab to a shell is fiddly; repeating `npm test` means retyping | P1 key bar + snippets |
| G9 | **Approvals have no second factor** | Banking-style apps gate actions with Face ID | Anyone holding an unlocked phone can approve "rm -rf" from the alert | S5 Face ID for risky answers + an audit log on the Mac |
| G10 | **iPhone only, Mac only** | Termius/Blink: iPad; Happy: Android, web | No iPad layout; no Linux host | P6 iPad split view; Linux host later (the helper is Python) |
| G11 | **No history replay** | asciinema-style players | "What did it do overnight?" means scrolling a terminal | P4 replay a session's last hour as a timeline |
| G12 | **No file look-up** | Termius SFTP, Happier file browser | Can't open a file the agent mentions | P7 read-only file viewer from the session's folder |

Where we are ahead (keep and show in the blog with examples): every agent and account side by side; Needs-you across all of
them; Linear context; dev-server preview; several Macs; a conversation map that jumps into the real transcript; nothing of
ours in the path by default.

## 2 · Feature set (for the owner to approve; ✅ = start now, ◻ = needs the owner's call)

**M8 · Any terminal, any agent** (a general way to talk to your terminal; One Roof sessions marked as such)
- ✅ T3 tmux sessions: list, read, type, live (LAB-2751).
- ✅ T5 Terminal.app and iTerm2 tabs: list every open tab, read its text, type into it. Terminal.app through AppleScript
  (`contents of tab`, `do script … in tab`), iTerm2 through its AppleScript (`text of session`, `write text`). Read and type,
  not a true live stream (polled every second), labelled "Terminal tab". macOS asks once for Automation permission
  ("roof-bridge wants to control Terminal"); without it these tabs simply don't show.
- ✅ T6 shell hook: one line in `~/.zshrc` (`eval "$(roof-phone shell-init)"`) so every new terminal is a helper session,
  fully live; off by default, opt in.
- ✅ T4 agent extras without One Roof (questions, conversation map from the agent's own transcript) (LAB-2752).
- ✅ T7 one list: badges `One Roof` · `roof-phone` · `tmux` · `Terminal` · `iTerm` so you know where each came from.

**M9 · Secure everywhere**
- ✅ S1 per-device keys and an encrypted direct channel: QR carries the Mac's public key; each phone gets its own key;
  every frame sealed (see § 3.4). Replaces the shared token.
- ✅ S2 devices list on the Mac and the phone; revoke one phone.
- ✅ S5 Face ID for risky answers and commands; every phone action written to an audit log on the Mac.
- ◻ S3 relay on our servers, end-to-end encrypted, used only when direct fails (§ 3). Needs the owner's yes: it adds a
  server we run.
- ◻ S4 push relay for App Store users (§ 3.3). Needs the owner's yes; without it App Store users get no alerts.

**M10 · Polish**
- ✅ P1 key bar (Esc, Tab, Ctrl, arrows, ⌃C) and saved snippets.
- ✅ P2 comment on a diff line → sent to the session as a prompt with file:line.
- ✅ P3 read-aloud replies (on-device speech), hands-free yes/no.
- ◻ P4 replay, P6 iPad, P7 file viewer (later).
- ✅ P5 pairing QR from One Roof's Settings and a tiny helper menu-bar item (no Terminal for setup).

**M7 · Blog v2** (§ 4).

## 3 · Direct to the Mac, or through a server of ours?

### 3.1 · What each path is

- **Direct (today):** phone → the Mac's address (home Wi-Fi, or Tailscale) → helper. Nothing else in the path.
- **Relay:** phone → our server ← Mac. The Mac keeps one outbound connection open to the relay (no ports opened at
  home); the phone connects to the relay; the relay forwards frames between them.
- **Hybrid (recommended):** direct first, relay only when direct fails, like Tailscale's DERP fallback.

### 3.2 · Pros and cons

| | Direct | Relay of ours |
|---|---|---|
| Works on any network | ✗ needs the same Wi-Fi or Tailscale | ✓ anywhere with internet |
| Setup | QR + (away) Tailscale on both | QR only |
| Who could see the data | nobody but the two devices | the relay, **unless** end-to-end encrypted |
| Push for App Store users | ✗ impossible (§ 3.3) | ✓ the relay holds the APNs key |
| Latency | lowest at home | one extra hop (≈ 20–60 ms in-region) |
| Cost and ops | none | a small service, monitoring, abuse limits, uptime |
| Attack surface | the Mac's port on the LAN | a public endpoint + the Mac's outbound link |
| Legal | none | we hold metadata (who, when, how much); a privacy policy and data-retention rules |
| Mac asleep | unreachable | unreachable too (the relay can't wake it); same |

### 3.3 · The finding that decides it: push

An alert to an iPhone must be signed with the APNs key of the app's publisher. Today the owner's Mac signs with the owner's
key, which is fine for one person. A stranger who downloads the app from the App Store can't have that key, and we must not
hand it out. So **for App Store users, push alerts require a server of ours** (or no alerts at all). The fix keeps it
private: the Mac sends the relay only `{device, kind: needsYou|finished, sealed}`, where `sealed` is the alert text
encrypted with a key only the phone has; a Notification Service Extension on the phone decrypts it before showing it.
Apple and our server see "an alert for device X", never "Claude wants to run rm -rf".

### 3.4 · The security design (the value proposition)

**"Your terminal, on your phone, and nobody in between can read it, not even us."**

1. **Pairing = key exchange.** The QR carries the Mac's public key (X25519) and a one-time pairing code. The phone makes
   its own key pair in the Secure Enclave-backed Keychain and sends its public key; the Mac shows "Allow iPhone of …?"
   and the user confirms on the Mac. No shared secret ever crosses the network.
2. **Every frame sealed end to end** (Noise-style handshake: X25519 → HKDF → ChaCha20-Poly1305, fresh keys per
   connection, counters against replay). Same encryption on the direct path and the relay, so the relay is a dumb pipe
   that sees only ciphertext, sizes and timing.
3. **Per-device keys, revocable.** The Mac lists paired phones; revoke one and its key stops working at once (G3).
4. **Least privilege per device:** read-only, answer-only, or full control; per-session "view only".
5. **Face ID for risky actions:** answering "always allow", commands the risk check flags (`rm -rf`, `git push --force`,
   `sudo`, curl | sh) need Face ID on the phone (G9).
6. **Audit log on the Mac:** every phone action (who, what, when, from which address) in
   `~/Library/Application Support/One Roof/bridge/audit.log`; the phone can show it.
7. **The relay holds nothing worth stealing:** no screen text, no keystrokes, no tokens. It stores device routing ids and
   APNs device tokens; logs keep counts, not content; open source and self-hostable (`docker run oneroof/relay`).
8. **Rate limits and abuse controls** on the relay; the Mac only ever connects out.

Crypto on the helper: Python 3.9's standard library has no X25519/ChaCha20. Options: (a) ship the helper's crypto as a
small Swift binary (`roof-seal`) built with CryptoKit, matching the phone's CryptoKit exactly; (b) vendor the
`cryptography` wheel. Recommendation: (a), so both ends use Apple's audited CryptoKit and the helper stays dependency-free.

### 3.5 · Recommendation

Build S1 + S2 + S5 now (they make direct secure; no server needed). Propose S3 + S4 to the owner as one decision:
"run an end-to-end encrypted relay on our cluster, direct first, relay as fallback, push through it for App Store
users". Without S4 the App Store version has no alerts, which is the app's first reason to exist, so the honest answer is
that the App Store release needs the relay.

## 4 · Blog v2 plan (M7)

Problems the owner saw: tiny text in the wide figures (the roadmap's labels shrink to ~7 px when a 1,200-wide SVG is
drawn 760 wide); walls of bullets in "Where One Roof is different / behind" with no visual; the landscape table is static;
low contrast in the landscape chart; no code; vague claims.

1. **Readable figures:** redraw every SVG at a 960 viewBox with body text ≥ 15 px and labels ≥ 13 px at column width;
   check each at 760 px and on a phone width.
2. **Landscape walkthrough:** a ```gg-diagram``` step-through (or ```gg-air``` `stack`) that takes the reader through the
   table one product at a time: what it is, what sits in between, what the phone sees, and how One Roof differs, ending
   on One Roof's square. Keep the table under it for reference.
3. **"Different" and "behind" as visuals:** a side-by-side card figure per point (One Roof vs the closest rival, a concrete
   example each); "behind" becomes the gap table from § 1 with the fix and status per row.
4. **Code:** real snippets: the pairing link and QR; `roof-phone run claude`; the helper's question parser and a
   `/api/sessions/<id>/question` reply; the Mac signing its own APNs JWT (openssl, secrets on stdin); the sealed-frame
   format; the risky-command check from CleanCommand.swift.
5. **Specific examples:** each claim gets a worked example (the hotel Wi-Fi case, the iTerm tab case, the rm -rf approval
   case), each with what happens today and after the fix.
6. **More of what worked:** more phone-screen figures (owner liked them): the key bar, the diff comment, the Face ID
   approval, the devices list.
7. **Contrast:** the landscape chart's pale chips get darker fills and ink (WCAG AA ≥ 4.5:1).
8. **New sections:** "Any terminal, not just agents" and "Direct, relay, and why nothing in between can read it".

Stays `status: draft`; the daily pass (LAB-2742) keeps it current; publish only on the owner's word.

## 5 · Release roadmap (owner, 5 Dec: ship 1.0 as it stands, then tighten the design)

| Release | What | Status | Linear |
|---|---|---|---|
| **1.0 · As it stands** | Everything built through iPhone 0.4.4 + helper 0.7.0: any terminal, one-tap answers, Face ID for risky answers, steer (snippets, diff comments, read-aloud), conversation rail, three looks, demo mode, public first run. **No alerts** (plain build, no push capability): the app doesn't ask for notification permission. | Built (1.0.0, 202612050940). Left: support/privacy/installer live on the public site (needs a push of `site/` + `bridge/` to main), screenshots from demo mode, listing in App Store Connect, Submit | LAB-2790, LAB-2746, LAB-2748 |
| **1.1 · Keys and alerts** | Per-phone keys + sealed frames (S1), revoke (S2), audit log + Mac-side risky flag (S5), **alert server** for App Store users with content-free sealed alerts (S4) | S1/S2/S5 being built (helper 0.8.0); S4 waits on the owner | LAB-2776, 2777, 2778, 2780 |
| **1.2 · Anywhere** | End-to-end encrypted **relay**, direct first (S3); pairing QR from the Mac without Terminal (P5) | Waits on the owner | LAB-2779, LAB-2784 |
| **1.3 · Depth** | Session replay, iPad layout, read-only file viewer, Linux host | Later | (to file) |

**Design to tighten before 1.1/1.2 are built** (one review doc, LAB-2791): the threat model (lost phone, hostile Wi-Fi,
compromised relay, stolen APNs key), the handshake and frame format as one spec shared by the direct path and the relay,
the relay's hosting (cluster, domain, rate limits, retention), the alert server's data (device token, kind, sealed text)
and its failure behaviour, and what the App Store build claims at each release.
