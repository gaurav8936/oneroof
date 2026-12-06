#!/usr/bin/env bash
# LAB-2658 · One-time: let this Mac send alerts to the One Roof iPhone app through Apple's push service (no server).
#   1. developer.apple.com → Certificates, IDs & Profiles → Keys → + → name "One Roof push", tick
#      "Apple Push Notifications service (APNs)" → Continue → Register → Download (AuthKey_XXXXXXXXXX.p8, once only).
#   2. bash ~/Projects/labs/oneroof/bridge/setup-push.sh ~/Downloads/AuthKey_XXXXXXXXXX.p8
# Copies the key into $ONEROOF_KEY_DIR (default ~/.config/oneroof/keys, 0600), writes ~/.config/oneroof/apns.env, restarts the bridge,
# and prints whether the bridge now sends alerts. Never prints the key. Safe to run again.
set -euo pipefail
p8="${1:-}"
[ -f "$p8" ] || { echo "Usage: bash $0 ~/Downloads/AuthKey_XXXXXXXXXX.p8"; exit 1; }
name=$(basename "$p8")
key_id="${2:-$(echo "$name" | sed -nE 's/^AuthKey_([A-Z0-9]{10})\.p8$/\1/p')}"
[ -n "$key_id" ] || { echo "Can't read the key id from $name; pass it as the second argument."; exit 1; }
openssl pkey -in "$p8" -noout 2>/dev/null || { echo "$name is not a valid .p8 key."; exit 1; }
dest_dir="${ONEROOF_KEY_DIR:-$HOME/.config/oneroof/keys}"
mkdir -p "$dest_dir"
dest="$dest_dir/oneroof_apns_AuthKey_${key_id}.p8"
cp "$p8" "$dest"
chmod 600 "$dest"
mkdir -p "$HOME/.config/oneroof"
cat > "$HOME/.config/oneroof/apns.env" <<CFG
APNS_KEY_ID=$key_id
APNS_TEAM_ID=NP93NS36XB
APNS_KEY_PATH=$dest
APNS_TOPIC=io.github.gaurav8936.oneroof.ios
CFG
chmod 600 "$HOME/.config/oneroof/apns.env"
launchctl kickstart -k "gui/$(id -u)/io.github.gaurav8936.oneroof.bridge" 2>/dev/null || true
sleep 2
T=$(cat "$HOME/.config/oneroof/bridge-token")
echo "Key $key_id installed. Bridge push state:"
curl -s -H "Authorization: Bearer $T" localhost:3972/api/push; echo
echo "You can delete $p8 from Downloads now (a copy is in $dest_dir)."
