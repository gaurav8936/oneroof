#!/usr/bin/env bash
# ONR-158 · the iPhone's Crew walk (UITests/PhoneCrew.swift) in ONE iPhone simulator, against the app's demo Mac.
#   bash ios/Tests/phone-crew.sh [out-dir]     screenshots + crew.txt in <out-dir>/<timestamp>/ (default ios/build/phone-crew)
# Exit 0 only when the build and every step pass.
set -euo pipefail
CALLER="$PWD"
IOS="$(cd "$(dirname "$0")/.." && pwd)"
ROOT="${1:-$IOS/build/phone-crew}"
case "$ROOT" in /*) ;; *) ROOT="$CALLER/$ROOT" ;; esac
OUT="$ROOT/$(date +%Y%m%d-%H%M%S)"; mkdir -p "$OUT"
cd "$IOS"
DEVICE="${DEVICE:-iPhone 17}"
UDID=$(xcrun simctl list devices available | grep -F "$DEVICE (" | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')
[ -n "$UDID" ] || { echo "no simulator named $DEVICE" >&2; exit 1; }
xcodegen generate >/dev/null
export PATH=/usr/bin:/bin:/usr/sbin:/sbin:$PATH
if ! xcodebuild -project OneRoofPhone.xcodeproj -scheme OneRoofSimBattery -destination "platform=iOS Simulator,id=$UDID" \
     -derivedDataPath build/sb-dd -clonedSourcePackagesDirPath build/spm build-for-testing > "$OUT/build.log" 2>&1; then
  grep -E "error:" "$OUT/build.log" | head -20; echo "✗ build failed (log $OUT/build.log)" >&2; exit 1
fi
set +e
TEST_RUNNER_CR_OUT="$OUT" xcodebuild -project OneRoofPhone.xcodeproj -scheme OneRoofSimBattery -destination "platform=iOS Simulator,id=$UDID" \
  -derivedDataPath build/sb-dd -clonedSourcePackagesDirPath build/spm test-without-building \
  -only-testing:OneRoofUITests/PhoneCrew/test_crew > "$OUT/xcodebuild.log" 2>&1
rc=$?
set -e
xcrun simctl shutdown "$UDID" 2>/dev/null || true   # one simulator, shut when done
[ -f "$OUT/crew.txt" ] && cat "$OUT/crew.txt"
grep -E "Executed|error:|failed" "$OUT/xcodebuild.log" | tail -5
echo "screenshots: $OUT"
exit $rc
