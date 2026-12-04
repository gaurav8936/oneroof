# One Roof for iPhone

The sessions on your Mac, on your phone. See them, start one and answer it. The app talks to roof-bridge on your Mac (`../bridge/`) over home Wi-Fi or over Tailscale when you're away. Nothing goes through a server.

- Build, upload to TestFlight, and the away-from-home check: `../docs/runbooks/20261204_01_iphone-app-bridge-build-upload-and-away-from-home.md`
- Code: `OneRoofPhone/`
  - `Bridge.swift`: pairing, addresses, HTTP and WebSocket client
  - `LiveTerminal.swift`: the SwiftTerm live terminal
  - `SessionView.swift`, `SessionsView.swift`, `NewSessionView.swift`, `PairView.swift`, `App.swift`
- What the app shows (0.3.2, needs bridge 0.4.0; an older bridge still works with the old list):
  - two tabs: **Sessions** (agents) and **Terminals** (shells) (LAB-2515)
  - each list is the Mac's own: filter chips All · Need you · Active · Exited; Needs you, Pinned, Active by tier
    (Now · Parked · Shipped), Next, Planned, Exited; rows with the seat badge (C1, C2, CX, AG, >_), caption, stickers and
    project; day-old exited rows behind "N older sessions" (LAB-2514)
  - New session offers the Mac's seats; New terminal starts a shell (LAB-2516)
  - live terminal: a drag scrolls (alternate screen → wheel events or arrow keys, as the Mac's scroll wheel does); a
    keyboard-down button while the keyboard is up; ⋯ → History as text (2000 lines, select and copy) (LAB-2512, LAB-2513)
- Project: `project.yml` (run `xcodegen`). SwiftTerm is pinned to 1.18.0 because 1.19+ adds a build plugin that needs interactive validation.
- Tracker: Linear LAB-2356 (F1) and its sub-issues.
