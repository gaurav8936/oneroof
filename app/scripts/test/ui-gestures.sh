#!/usr/bin/env bash
# ui-gestures.sh — LAB-3094: the UI gesture journeys (journeys/ui-gestures.txt) on a test copy of One Roof.
#
#   app/scripts/test/ui-gestures.sh <One Roof.app> [out dir]
#
# Real press-drag-release, two-finger scroll, pinch and key chords on every place, each followed by a CHECK on what it
# did (a column's width, a list's offset, the canvas's zoom, a block's position). Same isolation as every journey
# (run-app.sh: a profile copy, its own roofd, env -i). Exit 0 every check passed · 1 a check failed · 2 no app/profile.
set -u
APP=${1:?usage: ui-gestures.sh <One Roof.app> [out dir]}
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT=${2:-$(mktemp -d "${TMPDIR:-/tmp}/oneroof-ui.XXXX")}
mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd)"
[ -f "$OUT/profile/sessions.sqlite" ] || bash "$HERE/make-profile.sh" "$OUT/profile" || exit 2
# A TEST COPY, re-identified as oneroof-test makes it (io.github.gaurav8936.oneroof.perf), so nothing the run remembers
# (a place's Check | Build, a column's width) lands in the owner's own preferences.
COPY="$OUT/app/One Roof.app"; rm -rf "$OUT/app"; mkdir -p "$OUT/app"
ditto "$APP" "$COPY" || exit 2
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier io.github.gaurav8936.oneroof.perf" "$COPY/Contents/Info.plist"
codesign --force --deep -s - "$COPY" >/dev/null 2>&1
# The copy's defaults domain is shared with oneroof-test's copies: put it back as it was after the run.
D=io.github.gaurav8936.oneroof.perf; PREFS="$OUT/prefs-before.plist"
defaults export "$D" "$PREFS" >/dev/null 2>&1 || rm -f "$PREFS"
restore() {
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$COPY" 2>/dev/null
  if [ -f "$PREFS" ]; then defaults delete "$D" >/dev/null 2>&1; defaults import "$D" "$PREFS"; else defaults delete "$D" >/dev/null 2>&1; fi
}
trap restore EXIT
bash "$HERE/run-app.sh" "$COPY" "$HERE/journeys/ui-gestures.txt" "$OUT/ui" "$OUT/profile" 600
python3 "$HERE/functional.py" "$OUT/ui" ui
