# roof-bridge

A small HTTP and WebSocket front for roofd, so the One Roof iPhone app (`../ios/`) can list, start, read and answer sessions on this Mac. It's a single Python file with no dependencies, run with `/usr/bin/python3`.

- `install.sh`: copies `roof_bridge.py` to `~/Library/Application Support/One Roof/bridge/` and (re)starts the launchd agent `io.github.gaurav8936.oneroof.bridge` on port 3972. The log is `bridge.log` in the same folder.
- `pair.sh`: shows the pairing QR code (`--link` prints the link). The link carries this Mac's addresses (name.local, LAN IP, Tailscale IP) and the token (`~/.config/oneroof/bridge-token`).
- Routes:
  - `/health` (no token)
  - `/api/hello` (returns the Mac's addresses since 0.3.0)
  - `/api/sessions`, `/api/projects`
  - `/api/sessions/:id/{screen,input,interrupt,close}`
  - `GET /api/sessions/:id/terminal`: a WebSocket, attached to the session as roofd's viewer
- Runbook: `../docs/runbooks/20261204_01_iphone-app-bridge-build-upload-and-away-from-home.md`
