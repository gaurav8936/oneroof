#!/usr/bin/env bash
# ONR-IPHONE · iPad parity tour: every rail place of the iPad shell, one screenshot each, in ONE iPad simulator paired
# with this Mac's helper.
#   bash ios/Tests/pad-tour.sh [out-dir]        out-dir (default ios/build/pad-tour) is resolved from where you run it;
#                                              each run writes into a fresh <out-dir>/<timestamp>/ (nothing is deleted)
#   PT_PLACES="Tools,Experiments" bash ios/Tests/pad-tour.sh   only those rail titles (each must exist, or it fails)
#   PT_TEST=test_tabs bash ios/Tests/pad-tour.sh   the tabs added in 1.4.0 (QA › Run, Train › Router, …), tabs.txt
#   PT_TEST=test_parked bash ios/Tests/pad-tour.sh the BUILD tabs added in 1.4.1 (Architecture, Evals › Models, …), parked.txt
# Exit 0 only when the build and the UI test pass and every place was reached and saved.
set -euo pipefail
CALLER="$PWD"
IOS="$(cd "$(dirname "$0")/.." && pwd)"
ROOT="${1:-$IOS/build/pad-tour}"
case "$ROOT" in /*) ;; *) ROOT="$CALLER/$ROOT" ;; esac
OUT="$ROOT/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$OUT"
cd "$IOS"
DEVICE="${DEVICE:-iPad Pro 13-inch (M5)}"
UDID=$(xcrun simctl list devices available | grep -F "$DEVICE (" | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')
[ -n "$UDID" ] || { echo "no simulator named $DEVICE" >&2; exit 1; }
LINK=$(bash ../bridge/pair.sh --link)
[ -n "$LINK" ] || { echo "no pairing link (is the helper running? bridge/install.sh)" >&2; exit 1; }
LINK=$(/usr/bin/python3 -c 'import sys,urllib.parse as u
p=u.urlparse(sys.argv[1]); q=dict(u.parse_qsl(p.query)); h=q.get("h","").split(",")
q["h"]=",".join(["127.0.0.1"]+[x for x in h if x and x!="127.0.0.1"]); print(p._replace(query=u.urlencode(q, quote_via=u.quote)).geturl())' "$LINK")
xcodegen generate >/dev/null
export PATH=/usr/bin:/bin:/usr/sbin:/sbin:$PATH
if ! xcodebuild -project OneRoofPhone.xcodeproj -scheme OneRoofSimBattery -destination "platform=iOS Simulator,id=$UDID" \
     -derivedDataPath build/sb-dd -clonedSourcePackagesDirPath build/spm build-for-testing > "$OUT/build.log" 2>&1; then
  grep -E "error:" "$OUT/build.log" | head -20; echo "✗ build failed (log $OUT/build.log)" >&2; exit 1
fi
set +e
TEST_RUNNER_PT_PAIR="$LINK" TEST_RUNNER_PT_OUT="$OUT" TEST_RUNNER_PT_PLACES="${PT_PLACES:-}" \
xcodebuild -project OneRoofPhone.xcodeproj -scheme OneRoofSimBattery -destination "platform=iOS Simulator,id=$UDID" \
  -derivedDataPath build/sb-dd -clonedSourcePackagesDirPath build/spm test-without-building \
  -only-testing:OneRoofUITests/PadTour/${PT_TEST:-test_tour} > "$OUT/xcodebuild.log" 2>&1
rc=$?
set -e
[ -f "$OUT/tour.txt" ] && cat "$OUT/tour.txt"
[ -f "$OUT/tabs.txt" ] && cat "$OUT/tabs.txt"
echo
echo "screenshots: $OUT"
REPORT="$OUT/tour.txt"; [ "${PT_TEST:-test_tour}" = test_tabs ] && REPORT="$OUT/tabs.txt"; [ "${PT_TEST:-}" = test_parked ] && REPORT="$OUT/parked.txt"
if [ $rc -ne 0 ] || [ ! -f "$REPORT" ] || grep -q '^MISSING\|^FAIL\|^BLANK\|^NOROW\|^NOTAB\|^PARTIAL' "$REPORT"; then
  grep -E "error:|failed|XCTAssert" "$OUT/xcodebuild.log" | head -10
  echo "✗ tour failed (xcodebuild exit $rc; log $OUT/xcodebuild.log)" >&2; exit 1
fi
echo "✓ tour passed"
