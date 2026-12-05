#!/usr/bin/env bash
# LAB-2356 · install roof-bridge as a login item (launchd user agent) so the One Roof iPhone app can reach this Mac.
# Copies roof_bridge.py, standalone.py (LAB-2749: the built-in backend for Macs without One Roof) and roof-phone
# (LAB-2750) to ~/Library/Application Support/One Roof/bridge/ (never runs from a git checkout), links roof-phone into
# ~/.local/bin, writes the agent, (re)starts it and checks /health. Idempotent: run it again after changing the files.
# 0.7.0 also copies procs.py, tmuxsrc.py and tabs.py (tmux sessions, Terminal/iTerm2 tabs: LAB-2751, LAB-2773).
# Path-agnostic: it only needs these files next to itself, so a downloaded copy installs the same way.
#   bash bridge/install.sh            install or update
#   bash bridge/install.sh --remove   stop and remove (roof-phone uninstall does the same)
set -euo pipefail
LABEL=io.github.gaurav8936.oneroof.bridge
DEST="$HOME/Library/Application Support/One Roof/bridge"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
PORT="${ROOF_BRIDGE_PORT:-3972}"
DOMAIN="gui/$(id -u)"

if [ "${1:-}" = --remove ]; then
  launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
  rm -f "$PLIST"
  [ -L "$HOME/.local/bin/roof-phone" ] && rm -f "$HOME/.local/bin/roof-phone"
  echo "roof-bridge removed (token kept in ~/.config/oneroof/bridge-token)"
  exit 0
fi

SRC="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$DEST" "$HOME/Library/LaunchAgents" "$HOME/.local/bin"
for f in roof_bridge.py standalone.py procs.py tmuxsrc.py tabs.py roof-phone; do
  [ -f "$SRC/$f" ] || { echo "missing $SRC/$f" >&2; exit 1; }
  cp "$SRC/$f" "$DEST/$f"
done
chmod 755 "$DEST/roof-phone"
ln -sf "$DEST/roof-phone" "$HOME/.local/bin/roof-phone"
case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) echo "note: add ~/.local/bin to your PATH to run roof-phone" ;; esac
/usr/bin/python3 "$DEST/roof_bridge.py" --print-token >/dev/null   # makes the token on first install

cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array>
    <string>/usr/bin/python3</string><string>$DEST/roof_bridge.py</string><string>--port</string><string>$PORT</string>
  </array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>10</integer>
  <key>StandardErrorPath</key><string>$DEST/bridge.log</string>
  <key>StandardOutPath</key><string>$DEST/bridge.log</string>
</dict></plist>
PLIST

launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
sleep 1
launchctl bootstrap "$DOMAIN" "$PLIST"
for _ in 1 2 3 4 5 6 7 8 9 10; do
  curl -fsS "http://127.0.0.1:$PORT/health" >/dev/null 2>&1 && { echo "roof-bridge running on :$PORT ($LABEL)"; exit 0; }
  sleep 1
done
echo "roof-bridge did not answer on :$PORT — see $DEST/bridge.log" >&2
exit 1
