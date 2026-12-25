#!/usr/bin/env bash
# ONR-37 · iPhone/iPad DEV release: the committed live branch (<you>/live) → TestFlight, one command, no Xcode window.
#   bash ios/dev-release.sh            # build + upload + wait until TestFlight has processed it
#   bash ios/dev-release.sh --no-wait  # stop after the upload
#   bash ios/dev-release.sh --dry-run  # build the archive only, no upload
# Dev vs prod (owner 2026-12-14): this is the fast path (the owner taps Update in TestFlight, "Owner" group gets every
# build). The App Store release (notes, screenshots, submit for review) is a separate, later prod step.
# Builds from `git archive <you>/live -- ios` (never dirty files), stamps a fresh build number in that copy only
# (nothing is committed), signs automatically with the App Store Connect API key from ~/.config/oneroof/sign.env.
set -euo pipefail
WAIT=1; UPLOAD=1
for a in "$@"; do case "$a" in --no-wait) WAIT=0;; --dry-run) UPLOAD=0; WAIT=0;; *) echo "unknown flag $a"; exit 2;; esac; done

REPO="$(cd "$(dirname "$0")/.." && pwd)"
# ONR-88: the local "<you>/live" branch, found here (no login name in the repository); ONEROOF_IOS_REF overrides.
# Review R11: exactly one candidate, or the override; none or several stop here (before any archive or upload).
if [ -n "${ONEROOF_IOS_REF:-}" ]; then
  REF="$ONEROOF_IOS_REF"
else
  CANDIDATES="$(git -C "$REPO" for-each-ref --format='%(refname:short)' 'refs/heads/*/live')"
  case "$(printf '%s' "$CANDIDATES" | grep -c . || true)" in
    1) REF="$CANDIDATES" ;;
    0) echo "dev-release: no <you>/live branch here; set ONEROOF_IOS_REF" >&2; exit 2 ;;
    *) echo "dev-release: several live branches ($(echo $CANDIDATES)); set ONEROOF_IOS_REF to the one to ship" >&2; exit 2 ;;
  esac
fi
SHA="$(git -C "$REPO" rev-parse --short=8 "$REF")"
BUILD="$(date +%Y%m%d%H%M)"
STATE="$HOME/.local/state/oneroof-ios"; mkdir -p "$STATE"
W="$STATE/work/$BUILD"; rm -rf "$W"; mkdir -p "$W"
LOG="$STATE/dev-release-$BUILD.log"
T0=$(date +%s)
say() { echo "[$(( $(date +%s) - T0 ))s] $*" | tee -a "$LOG"; }

# shellcheck disable=SC1090
set -a; source "$HOME/.config/oneroof/sign.env"; set +a
KEY="${ONEROOF_NOTARY_KEY:?}"; KEY_ID="${ONEROOF_NOTARY_KEY_ID:?}"; ISSUER="${ONEROOF_NOTARY_ISSUER:?}"
[ -f "$KEY" ] || { echo "API key file missing: $KEY"; exit 1; }
AUTH=(-authenticationKeyPath "$KEY" -authenticationKeyID "$KEY_ID" -authenticationKeyIssuerID "$ISSUER")

[ "$(xcode-select -p)" = /Applications/Xcode.app/Contents/Developer ] || { echo "xcode-select must point at full Xcode"; exit 1; }

say "source $REF @ $SHA → $W"
git -C "$REPO" archive "$REF" ios | tar -x -C "$W"
cd "$W/ios"
VERSION="$(sed -n 's/^ *MARKETING_VERSION: "\(.*\)"/\1/p' project.yml | head -1)"
sed -i '' "s/CURRENT_PROJECT_VERSION: \"[0-9]*\"/CURRENT_PROJECT_VERSION: \"$BUILD\"/" project.yml
say "One Roof iOS $VERSION ($BUILD) from $SHA"
xcodegen generate >>"$LOG" 2>&1

# Reuse the package cache between runs (SwiftTerm is pinned).
SPM="$STATE/spm"; mkdir -p "$SPM"
ARCHIVE="$STATE/archives/OneRoof-$VERSION-$BUILD.xcarchive"; mkdir -p "$STATE/archives"
say "archive …"
PATH=/usr/bin:/bin:/usr/sbin:/sbin:$PATH xcodebuild -project OneRoofPhone.xcodeproj -scheme OneRoofPhone \
  -configuration Release -destination 'generic/platform=iOS' -clonedSourcePackagesDirPath "$SPM" \
  -derivedDataPath "$STATE/dd" -archivePath "$ARCHIVE" -allowProvisioningUpdates "${AUTH[@]}" archive >>"$LOG" 2>&1 \
  || { tail -40 "$LOG" | grep -E 'error|failed' | head -20; say "✗ archive failed (log $LOG)"; exit 1; }
say "archive ok"

# Gotcha 20261204: the shipped Info.plist must allow plain http only through NSAllowsArbitraryLoads.
PL="$ARCHIVE/Products/Applications/One Roof.app/Info.plist"
ATS="$(plutil -extract NSAppTransportSecurity json -o - "$PL" 2>/dev/null || echo '{}')"
[ "$ATS" = '{"NSAllowsArbitraryLoads":true}' ] || { say "✗ ATS keys are $ATS (expected only NSAllowsArbitraryLoads)"; exit 1; }

if [ "$UPLOAD" = 0 ]; then say "dry run: archive at $ARCHIVE"; exit 0; fi

# Manual signing with the local Apple Distribution certificate + App Store profiles (the API key's role has no
# cloud-managed certificates). asc-profiles.py installs them; exit 3 = the owner must make them once (it says how).
if ! python3 "$REPO/ios/asc-profiles.py" | tee -a "$LOG"; then
  say "✗ App Store profiles missing (see above). One-off fallback for THIS build: open \"$ARCHIVE\" → Distribute App → App Store Connect → Upload"
  exit 3
fi
cat >"$W/ExportOptions.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>teamID</key><string>NP93NS36XB</string>
  <key>destination</key><string>upload</string>
  <key>signingStyle</key><string>manual</string>
  <key>signingCertificate</key><string>Apple Distribution</string>
  <key>provisioningProfiles</key><dict>
    <key>io.github.gaurav8936.oneroof.ios</key><string>One Roof App Store app</string>
    <key>io.github.gaurav8936.oneroof.ios.notify</key><string>One Roof App Store notify</string>
    <key>io.github.gaurav8936.oneroof.ios.widgets</key><string>One Roof App Store widgets</string>
  </dict>
  <key>manageAppVersionAndBuildNumber</key><false/>
  <key>testFlightInternalTestingOnly</key><false/>
</dict></plist>
EOF
say "upload …"
PATH=/usr/bin:/bin:/usr/sbin:/sbin:$PATH xcodebuild -exportArchive -archivePath "$ARCHIVE" \
  -exportOptionsPlist "$W/ExportOptions.plist" -exportPath "$W/export" -allowProvisioningUpdates "${AUTH[@]}" >>"$LOG" 2>&1 \
  || { grep -E 'error|Error' "$LOG" | tail -15; say "✗ upload failed (log $LOG)"; exit 1; }
say "uploaded $VERSION ($BUILD)"
echo "$(date '+%F %T') $VERSION $BUILD $SHA uploaded" >>"$STATE/dev-releases.txt"

if [ "$WAIT" = 1 ]; then
  say "waiting for TestFlight processing (usually 5–15 min) …"
  if python3 "$REPO/ios/asc-build-state.py" --build "$BUILD" --wait 1800 2>&1 | tee -a "$LOG" | tail -1 | grep -q VALID; then
    say "✓ $VERSION ($BUILD) is ready in TestFlight — tap Update in the TestFlight app"
  else
    say "⚠ not VALID yet; check App Store Connect › TestFlight"
  fi
fi
MSG="[ONR-IPHONE] iPhone dev build $VERSION ($BUILD) from $SHA uploaded to TestFlight in $(( ($(date +%s) - T0) / 60 )) min."
[ -x "$HOME/.claude/slack-bot/notify-self.sh" ] && "$HOME/.claude/slack-bot/notify-self.sh" "$MSG" >/dev/null 2>&1 || true
say "done · log $LOG"
