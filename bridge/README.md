# roof-bridge

A small HTTP and WebSocket front for roofd, so the One Roof iPhone app (`../ios/`) can list, start, read and answer sessions on this Mac. It's a single Python file with no dependencies, run with `/usr/bin/python3`.

- `install.sh`: copies `roof_bridge.py` to `~/Library/Application Support/One Roof/bridge/` and (re)starts the launchd agent `io.github.gaurav8936.oneroof.bridge` on port 3972. The log is `bridge.log` in the same folder.
- `pair.sh`: shows the pairing QR code (`--link` prints the link). The link carries this Mac's addresses (name.local, LAN IP, Tailscale IP) and the token (`~/.config/oneroof/bridge-token`).
- Routes:
  - `/health` (no token)
  - `/api/hello` (returns the Mac's addresses since 0.3.0)
  - `/api/sessions`: since 0.4.0 the Mac's own Sessions list (LAB-2514). Rows from `sessions.sqlite` joined to roofd
    `list` on `herdrAgent`, with the Mac's name, group (pinned · needsYou · active · next · planned · exited · dnu), tier
    (now · parked · shipped), stickers, project (`workstream`), caption, seat badge and place. Day-old exited rows are
    counted in `older` and sent only with `?older=1` (keeps the 3 s poll ~10 KB on cellular).
  - `/api/seats` (0.4.0): the Mac's New session cards (AgentAccounts.effective: Claude1, Claude2, Codex1, Kimi1, …,
    Terminal). `POST /api/sessions` takes `seat` and launches it as the Mac does: account env (`CLAUDE_CONFIG_DIR`,
    `CODEX_HOME`, …), model/args from settings, permission flags (LAB-2516). The seat of a phone-started session is kept in
    `~/Library/Application Support/One Roof/bridge/phone-seats.json`.
  - `/api/projects`
  - `/api/sessions/:id/{screen,input,interrupt,close}`
  - `GET /api/sessions/:id/terminal`: a WebSocket, attached to the session as roofd's viewer
- Runbook: `../docs/runbooks/20261204_01_iphone-app-bridge-build-upload-and-away-from-home.md`
