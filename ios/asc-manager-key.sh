#!/bin/bash
# ONR-232 · Owner, once: give the App Store scripts an App Manager API key (the notary key is Developer: it uploads
# builds but App Store Connect refuses "create App Store version" with HTTP 403 "The API key in use does not allow
# this request").
#   1. App Store Connect › Users and Access › Integrations › App Store Connect API › Team Keys › +
#      name "One Roof App Store", access App Manager › Generate › Download the AuthKey_<KEYID>.p8 (one download only).
#   2. bash ~/Projects/labs/oneroof/ios/asc-manager-key.sh ~/Downloads/AuthKey_<KEYID>.p8
#   3. Put the same .p8 in personal Bitwarden (item "Apple ASC App Manager key", the file as an attachment or note).
# It copies the key to ~/.config/oneroof/ (0600), writes ONEROOF_ASC_KEY / _KEY_ID to sign.env (same issuer as the
# notary key), then proves it with a read. No value is printed.
set -euo pipefail
p8="${1:?usage: asc-manager-key.sh <path to AuthKey_KEYID.p8>}"
[ -f "$p8" ] || { echo "✗ no file $p8"; exit 1; }
kid="$(basename "$p8" .p8)"; kid="${kid#AuthKey_}"
[[ "$kid" =~ ^[A-Z0-9]{10}$ ]] || { echo "✗ can't read the key id from $(basename "$p8") (want AuthKey_XXXXXXXXXX.p8)"; exit 1; }
dir="$HOME/.config/oneroof"; env="$dir/sign.env"; dest="$dir/asc-app-manager-$kid.p8"
install -m 0600 "$p8" "$dest"
tmp="$(mktemp)"; grep -v -E '^\s*(export\s+)?ONEROOF_ASC_(KEY|KEY_ID|ISSUER)=' "$env" > "$tmp" || true
printf 'ONEROOF_ASC_KEY="%s"\nONEROOF_ASC_KEY_ID="%s"\n' "$dest" "$kid" >> "$tmp"
install -m 0600 "$tmp" "$env"; rm -f "$tmp"
echo "✓ App Manager key $kid saved ($dest) and named in sign.env"
python3 "$(dirname "$0")/asc-screenshots.py" list --version 1.2 >/dev/null && echo "✓ App Store Connect answers with the new key" \
  || { echo "✗ App Store Connect refused the new key: check the key id and that it is a Team key"; exit 1; }
