#!/usr/bin/env bash
# LAB-ONEROOF-IPAD · run One Roof for iPad in ONE iPad simulator, paired with the helper on this Mac.
#
#   bash ios/pad-sim.sh                 build, install, launch (paired with this Mac's helper on 127.0.0.1)
#   bash ios/pad-sim.sh --no-build      install and launch the last build
#   PLACE=needsYou bash ios/pad-sim.sh  start on a place (PadPlace raw value: sessions, needsYou, files, macs, loops…)
#   OPEN=roof-1234abcd bash ios/pad-sim.sh   open that session at launch
#   EXTRA="-padLayout Grid" bash ios/pad-sim.sh   more launch arguments (-padProject CODE, -padInboxTab Loops, -OneRoofPalette YES)
#   ROOF_BRIDGE_PORT=3976 bash ios/pad-sim.sh  pair with a test helper on another port (bridge/README.md § test copy)
#   SHOT=/path/shot.png bash ios/pad-sim.sh  take a screenshot SHOT_AFTER seconds (default 8) after launch
#   bash ios/pad-sim.sh --stop          shut the simulator down (do this when done: one simulator, swap is tight)
#
# The pairing link carries the helper's token: it is made here at each run and never written to disk.
# Needs the helper running (bridge/install.sh). Machine rule: one simulator at a time; check swap first.
set -euo pipefail
cd "$(dirname "$0")"
DEVICE="${DEVICE:-iPad Pro 13-inch (M5)}"
BUNDLE=io.github.gaurav8936.oneroof.ios   # LAB-2877: one universal app
UDID=$(xcrun simctl list devices available | grep -F "$DEVICE (" | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')
[ -n "$UDID" ] || { echo "no simulator named $DEVICE" >&2; exit 1; }

if [ "${1:-}" = --stop ]; then xcrun simctl shutdown "$UDID" 2>/dev/null || true; echo "stopped $DEVICE"; exit 0; fi

if [ "${1:-}" != --no-build ]; then
  xcodegen generate >/dev/null
  PATH=/usr/bin:/bin:/usr/sbin:/sbin:$PATH xcodebuild -project OneRoofPhone.xcodeproj -scheme OneRoofPhone \
    -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath build/pad-dd -clonedSourcePackagesDirPath build/spm \
    build 2>&1 | grep -E "error:|BUILD (SUCCEEDED|FAILED)"
fi
APP="build/pad-dd/Build/Products/Debug-iphonesimulator/One Roof.app"
[ -d "$APP" ] || { echo "no build at $APP" >&2; exit 1; }

xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b >/dev/null
xcrun simctl terminate "$UDID" "$BUNDLE" 2>/dev/null || true
xcrun simctl install "$UDID" "$APP"

# This Mac's pairing link, with 127.0.0.1 first (the simulator shares the Mac's network).
LINK=$(bash ../bridge/pair.sh --link)
LINK=$(/usr/bin/python3 -c 'import sys,urllib.parse as u
p=u.urlsplit(sys.argv[1]); q=dict(u.parse_qsl(p.query)); port=q["hosts"].split(",")[0].rsplit(":",1)[1]
q["hosts"]="127.0.0.1:"+port+","+q["hosts"]; print("oneroof://pair?"+u.urlencode(q,quote_via=u.quote,safe=""))' "$LINK")
ARGS=(-OneRoofPair "$LINK")
[ -n "${PLACE:-}" ] && ARGS+=(-padPlace "$PLACE")
[ -n "${OPEN:-}" ] && ARGS+=(-OneRoofOpen "$OPEN")
# shellcheck disable=SC2206
[ -n "${EXTRA:-}" ] && ARGS+=($EXTRA)   # more launch arguments, e.g. EXTRA="-padLayout Grid -OneRoofPalette YES"
xcrun simctl launch "$UDID" "$BUNDLE" "${ARGS[@]}" >/dev/null
open -a Simulator --args -CurrentDeviceUDID "$UDID" 2>/dev/null || true
echo "One Roof for iPad running on $DEVICE ($UDID)"
if [ -n "${SHOT:-}" ]; then
  sleep "${SHOT_AFTER:-8}"
  xcrun simctl io "$UDID" screenshot "$SHOT" >/dev/null && echo "screenshot: $SHOT"
fi
