# One Roof for iPhone

The sessions on your Mac, on your phone. See them, start one and answer it. The app talks to roof-bridge on your Mac (`../bridge/`) over home Wi-Fi or over Tailscale when you're away. Nothing goes through a server.

- Build, upload to TestFlight, and the away-from-home check: `../docs/runbooks/20261204_01_iphone-app-bridge-build-upload-and-away-from-home.md`
- Code: `OneRoofPhone/`
  - `Bridge.swift`: pairing, addresses, HTTP and WebSocket client
  - `LiveTerminal.swift`: the SwiftTerm live terminal
  - `SessionView.swift`, `SessionsView.swift`, `NewSessionView.swift`, `PairView.swift`, `App.swift`
- Project: `project.yml` (run `xcodegen`). SwiftTerm is pinned to 1.18.0 because 1.19+ adds a build plugin that needs interactive validation.
- Tracker: Linear LAB-2356 (F1) and its sub-issues.
