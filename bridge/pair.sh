#!/usr/bin/env bash
# LAB-2356 · pair an iPhone with this Mac: shows a QR code. Point the iPhone's Camera at it and tap "Open in One Roof".
# The link carries this Mac's addresses (its .local name, its Wi-Fi address, its Tailscale address if any) and the
# bridge token. Anyone with the link can drive your sessions: don't share the picture.
#   bash bridge/pair.sh            QR in the terminal + a PNG opened in Preview
#   bash bridge/pair.sh --link     print the link only
set -euo pipefail
PORT="${ROOF_BRIDGE_PORT:-3972}"
TOKEN=$(/usr/bin/python3 "$HOME/Library/Application Support/One Roof/bridge/roof_bridge.py" --print-token 2>/dev/null \
  || /usr/bin/python3 "$(dirname "$0")/roof_bridge.py" --print-token)
NAME=$(scutil --get ComputerName 2>/dev/null || hostname -s)
HOSTS=()
LOCAL=$(scutil --get LocalHostName 2>/dev/null || true); [ -n "$LOCAL" ] && HOSTS+=("$LOCAL.local:$PORT")
for IF in en0 en1; do IP=$(ipconfig getifaddr "$IF" 2>/dev/null || true); [ -n "$IP" ] && HOSTS+=("$IP:$PORT"); done
TS=$( (command -v tailscale >/dev/null && tailscale ip -4 2>/dev/null) || \
      (/Applications/Tailscale.app/Contents/MacOS/Tailscale ip -4 2>/dev/null) || true)
[ -n "$TS" ] && HOSTS+=("$(echo "$TS" | head -1):$PORT")
JOINED=$(IFS=,; echo "${HOSTS[*]}")
ENC() { /usr/bin/python3 -c 'import sys,urllib.parse;print(urllib.parse.quote(sys.argv[1],safe=""))' "$1"; }
LINK="oneroof://pair?hosts=$(ENC "$JOINED")&token=$(ENC "$TOKEN")&name=$(ENC "$NAME")"

if [ "${1:-}" = --link ]; then echo "$LINK"; exit 0; fi
curl -fsS "http://127.0.0.1:$PORT/health" >/dev/null 2>&1 || echo "⚠ roof-bridge is not running: bash $(dirname "$0")/install.sh" >&2
echo "Pairing $NAME (${JOINED})"
if command -v qrencode >/dev/null; then
  qrencode -t ANSIUTF8 "$LINK"
  PNG="${TMPDIR:-/tmp}/oneroof-pair.png"
  qrencode -s 12 -m 2 -o "$PNG" "$LINK" && open -a Preview "$PNG"
  echo "Scan with the iPhone Camera, tap 'Open in One Roof'. Then close Preview (the picture holds the token)."
else
  echo "$LINK"
  echo "(brew install qrencode for a QR code)"
fi
