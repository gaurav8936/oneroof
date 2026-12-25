#!/usr/bin/env bash
# LAB-2356 · install roof-bridge as a login item (launchd user agent) so the One Roof iPhone app can reach this Mac.
# Copies roof_bridge.py, standalone.py (LAB-2749: the built-in backend for Macs without One Roof) and roof-phone
# (LAB-2750) to ~/Library/Application Support/One Roof/bridge/ (never runs from a git checkout), links roof-phone into
# ~/.local/bin, writes the agent, (re)starts it and checks /health. Idempotent: run it again after changing the files.
# 0.7.0 also copies procs.py, tmuxsrc.py and tabs.py (tmux sessions, Terminal/iTerm2 tabs: LAB-2751, LAB-2773).
# 0.8.0 copies roofkeys.py and builds roof-seal (CryptoKit, for per-device keys: LAB-2776) with swiftc -O from
# seal/roof-seal.swift (or roof-seal.swift next to this file); a prebuilt roof-seal next to this file is used as is.
# Without either, the helper runs in token mode only and says so in /api/hello. 0.9.0 also copies roofrelay.py (LAB-2807).
# 0.12.0 copies machine.py and runplace.py (the iPad's Resources, the localhost list, Loops, Trace, Ship: LAB-ONEROOF-IPAD v3).
# 0.23.1 adds GET /api/mac/requests/<op>: a read-only status for one iPad operation (ONR-105 review R4).
# 0.23.2 (ONR-154) passes the iPhone's Crew on with session.new (crew, companions, helpers, issue) and lists the
# Mac's companion roles in GET /api/mac/actions.
# 0.23.0 copies macrequests.py (ONR-98: Go on / Stop reviews, rename, stickers, attach issue, a session started with
#        review, Work plan / Start, all done by the One Roof app through its phone-requests folder).
# 0.22.0 copies buildparked.py and buildparked.json (ONR-100: Agents › Architecture, Evals › Models, Intake › Examples and
#        Preview, Emulator › The system / dataset / endpoints, BUILD › Capabilities).
# 0.21.0 copies sessionplus.py, deskplus.py, runplus2.py, buildmore.py, workplus.py (iPad catch-up to Mac 2.2.6, ONR-92:
#        session tabs and View, Inbox/Flashback/usage, Trace/Ship/Loops/Resources, QA › Run/Router/Agent runs, Use Cases/New Session).
# 0.20.0 copies buildplus.py (the iPad's Tools, Experiments and Settings › Connectors: ONR-IPHONE iPad parity).
# 0.16.0 copies nothing new (studio.py, sandbox.py: decide a case, start a trial).
# 0.15.0 copies parity.py (the iPad's Settings panes and Workbench map: LAB-ONEROOF-IPAD v6).
# 0.14.0 copies sandbox.py (the iPad's SANDBOX places: Emulator, Trials, Learn: LAB-ONEROOF-IPAD v5).
# 0.13.0 copies studio.py (the iPad's BUILD places: Intake, Factory, Agents, Evals, Train: LAB-ONEROOF-IPAD v4).
# 0.11.0 copies desk.py (the iPad's Home, Projects and loop items: LAB-ONEROOF-IPAD).
# 0.10.0 copies artifacts.py and roof-share (Files on the phone: LAB-2825..2827) and links roof-share into ~/.local/bin.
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
  [ -L "$HOME/.local/bin/roof-share" ] && rm -f "$HOME/.local/bin/roof-share"
  echo "roof-bridge removed (token kept in ~/.config/oneroof/bridge-token)"
  exit 0
fi

SRC="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$DEST" "$HOME/Library/LaunchAgents" "$HOME/.local/bin"
for f in roof_bridge.py standalone.py procs.py tmuxsrc.py tabs.py roofkeys.py roofrelay.py artifacts.py desk.py machine.py runplace.py browse.py studio.py sandbox.py parity.py buildplus.py sessionplus.py buildmore.py buildparked.py buildparked.json macrequests.py deskplus.py runplus2.py workplus.py roof-phone roof-share; do
  [ -f "$SRC/$f" ] || { echo "missing $SRC/$f" >&2; exit 1; }
  cp "$SRC/$f" "$DEST/$f"
done
chmod 755 "$DEST/roof-phone" "$DEST/roof-share"
SEALSRC=""
for c in "$SRC/seal/roof-seal.swift" "$SRC/roof-seal.swift"; do [ -f "$c" ] && { SEALSRC="$c"; break; }; done
if [ -n "$SEALSRC" ] && PATH=/usr/bin:/bin swiftc -O -o "$DEST/roof-seal.new" "$SEALSRC" 2>/dev/null; then
  mv -f "$DEST/roof-seal.new" "$DEST/roof-seal"   # a running helper keeps the old binary until it restarts
  cp "$SEALSRC" "$DEST/roof-seal.swift"
elif [ -x "$SRC/roof-seal" ]; then
  cp "$SRC/roof-seal" "$DEST/roof-seal"
else
  rm -f "$DEST/roof-seal.new"
  echo "note: could not build roof-seal (needs swiftc: xcode-select --install); per-device keys are off, the token link still works"
fi
ln -sf "$DEST/roof-phone" "$HOME/.local/bin/roof-phone"
ln -sf "$DEST/roof-share" "$HOME/.local/bin/roof-share"   # 0.10.0 (LAB-2827)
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
