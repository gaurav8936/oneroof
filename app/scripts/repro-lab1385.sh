#!/usr/bin/env bash
# repro-lab1385.sh — LAB-1385: a saved caption "step 1 of 1000000000000000" quit the app (exit 6, no crash report).
# The Plan panel built one step row per step, so showing that session there trapped (libghostty's handler exits 6).
#
#   scripts/repro-lab1385.sh <One Roof.app> [store.sqlite]   → "UP after 20s" (fixed) or "QUIT exit=<n>" (bug)
#
# Isolated copy: re-identified bundle, scratch home, own ROOFD_DIR, a copy of the store (default: the perf profile)
# with one session given the bad caption. A self-test script selects it and opens the Plan panel.
# The installed app, its roofd and the real store are never touched. Exit: 0 up · 1 quit · 2 usage.
set -uo pipefail
SRC=${1:?usage: repro-lab1385.sh <One Roof.app> [store.sqlite]}
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
MAIN="$(cd "$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir)/.." && pwd)"
STORE_SRC=${2:-$MAIN/scratchpad/perf-profile/sessions.sqlite}
[ -f "$STORE_SRC" ] || { echo "no store at $STORE_SRC" >&2; exit 2; }
W=$(mktemp -d /tmp/or1385.XXXX); APP="$W/One Roof.app"; H="$W/home"; RD="$W/rd"
mkdir -p "$H/Library/Preferences" "$RD"; chmod 700 "$RD"
ditto "$SRC" "$APP"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier io.github.gaurav8936.oneroof.repro" "$APP/Contents/Info.plist"
codesign --force --deep -s - "$APP" >/dev/null 2>&1
BIN="$APP/Contents/MacOS/OneRoof"

# One session (a copy of the newest, renamed) with the caption the local model wrote.
S=13851385-0000-4000-8000-000000001385; NAME="LAB-1385 repro"
cp "$STORE_SRC" "$W/store.sqlite"
python3 - "$W/store.sqlite" "$S" "$NAME" <<'PY'
import json, sqlite3, sys
db, sid, name = sys.argv[1:]
c = sqlite3.connect(db)
_, js, upd = c.execute("select id, json, updated from sessions order by updated desc limit 1").fetchone()
d = json.loads(js); d["id"] = sid; d["name"] = name
c.execute("insert or replace into sessions values (?,?,?)", (sid, json.dumps(d), upd))
c.execute("insert or replace into captions values (?,?,?,?,?,?,?)", (sid, "Exited", 1, 1000000000000000, None, upd, "model"))
c.commit()
PY
printf 'wait 3\nselect %s\nwait 1\nmenu View/Toggle Plan Panel\nwait 2\npanels\n' "$NAME" > "$W/script.txt"

env ONEROOF_FRESH_PROFILE=1 ONEROOF_STORE="$W/store.sqlite" ONEROOF_SELFTEST_SCRIPT="$W/script.txt" \
    ONEROOF_SELFTEST_OUT="$W/st" ONEROOF_SELFTEST_DEMO=0 ROOFD_DIR="$RD" CFFIXED_USER_HOME="$H" \
    "$BIN" > "$W/stdout.txt" 2>&1 &
pid=$!; for _ in $(seq 20); do sleep 1; kill -0 $pid 2>/dev/null || break; done
if kill -0 $pid 2>/dev/null; then echo "UP after 20s"; r=0; kill $pid 2>/dev/null; sleep 2; kill -9 $pid 2>/dev/null
else wait $pid; echo "QUIT exit=$?"; r=1; fi
ROOFD_DIR="$RD" "$APP/Contents/MacOS/roofd" stop >/dev/null 2>&1
echo "work dir: $W"; exit $r
