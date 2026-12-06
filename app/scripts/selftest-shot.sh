#!/usr/bin/env bash
# Capture One Roof in-process (no screen takeover): scripts/selftest-shot.sh <name> [VAR=value ...]
# Uses a scratch store, the demo sessions, no Keychain (ONEROOF_NO_KEYCHAIN=1, LAB-2251), and quits after the snapshot. Output: $OUT_DIR/<name>.png/.json/.txt
# SHOT_TIMEOUT=<seconds> (default 60) gives a slow page longer before the app is stopped (QA m13: Real history's
# X-ray over 60 days takes about 80 s).
set -euo pipefail
cd "$(dirname "$0")/.."
NAME="$1"; shift
OUT_DIR="${OUT_DIR:-/tmp/oneroof-shots}"
mkdir -p "$OUT_DIR/store-$NAME"
# ONEROOF_SHOT_APP: another bundle to capture (the test suite's --app); default this checkout's build.
BUNDLE="${ONEROOF_SHOT_APP:-$PWD/build/One Roof.app}"
APP="$BUNDLE/Contents/MacOS/OneRoof"
env ONEROOF_NO_KEYCHAIN=1 ONEROOF_STORE="$OUT_DIR/store-$NAME/sessions.sqlite" ONEROOF_SELFTEST_DEMO=1 ONEROOF_SELFTEST_QUIT=1 \
    ONEROOF_SELFTEST_OUT="$OUT_DIR/$NAME" "$@" "$APP" >/dev/null 2>&1 &
PID=$!
TIMEOUT="${SHOT_TIMEOUT:-60}"
for _ in $(seq 1 "$TIMEOUT"); do kill -0 $PID 2>/dev/null || break; sleep 1; done
kill $PID 2>/dev/null || true
# The run had its own roofd (ROOFD_DIR under /tmp, set by the app): stop it so test daemons never pile up.
bash scripts/stop-test-roofd.sh "$(dirname "$BUNDLE")" >/dev/null 2>&1 || true
# Launching registered the test bundle with Launch Services; launchd resolves the roofd background item by bundle id, so
# drop it again or launchd may start roofd from this build instead of the installed app.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$BUNDLE" 2>/dev/null || true
ls -la "$OUT_DIR/$NAME.png" 2>/dev/null || echo "no capture for $NAME"
