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
bash "$HERE/run-app.sh" "$APP" "$HERE/journeys/ui-gestures.txt" "$OUT/ui" "$OUT/profile" 600
python3 "$HERE/functional.py" "$OUT/ui" ui
