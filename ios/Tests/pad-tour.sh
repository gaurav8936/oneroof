#!/usr/bin/env bash
# ONR-IPHONE · iPad parity tour: every rail place of the iPad shell, one screenshot each, in ONE iPad simulator paired
# with this Mac's helper.  bash ios/Tests/pad-tour.sh [out-dir]   (PT_PLACES="Tools,Experiments" for a few)
set -euo pipefail
cd "$(dirname "$0")/.."
DEVICE="${DEVICE:-iPad Pro 13-inch (M5)}"
UDID=$(xcrun simctl list devices available | grep -F "$DEVICE (" | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')
OUT="$(cd "${1:-build/pad-tour}" 2>/dev/null && pwd || (mkdir -p "${1:-build/pad-tour}" && cd "${1:-build/pad-tour}" && pwd))"
rm -f "$OUT"/*.png "$OUT/tour.txt"
LINK=$(bash ../bridge/pair.sh --link)
LINK=$(/usr/bin/python3 -c 'import sys,urllib.parse as u
p=u.urlparse(sys.argv[1]); q=dict(u.parse_qsl(p.query)); h=q.get("h","").split(",")
q["h"]=",".join(["127.0.0.1"]+[x for x in h if x and x!="127.0.0.1"]); print(p._replace(query=u.urlencode(q)).geturl())' "$LINK")
xcodegen generate >/dev/null
export PATH=/usr/bin:/bin:/usr/sbin:/sbin:$PATH
xcodebuild -project OneRoofPhone.xcodeproj -scheme OneRoofSimBattery -destination "platform=iOS Simulator,id=$UDID" \
  -derivedDataPath build/sb-dd -clonedSourcePackagesDirPath build/spm build-for-testing 2>&1 | grep -E "error:|BUILD|TEST BUILD" || true
TEST_RUNNER_PT_PAIR="$LINK" TEST_RUNNER_PT_OUT="$OUT" TEST_RUNNER_PT_PLACES="${PT_PLACES:-}" \
xcodebuild -project OneRoofPhone.xcodeproj -scheme OneRoofSimBattery -destination "platform=iOS Simulator,id=$UDID" \
  -derivedDataPath build/sb-dd -clonedSourcePackagesDirPath build/spm test-without-building \
  -only-testing:OneRoofUITests/PadTour/test_tour > "$OUT/xcodebuild.log" 2>&1 || true
cat "$OUT/tour.txt" 2>/dev/null || { tail -30 "$OUT/xcodebuild.log"; exit 1; }
echo "screenshots: $OUT"
