#!/usr/bin/env bash
# oneroof-bugs-check.sh — the check for the One Roof loop "oneroof-nightly-bugs" (LAB-1371).
# Run from the repo root (or the loop worktree). Exit 0 only when all of these hold:
#   1. swift build passes in app/ (the app, OneRoofCore and roofd)
#   2. swift test passes in app/
#   3. Linear shows no issue of type Bug in state Backlog in ONR-BUGS-AND-ASKS or LAB-BUGS-AND-ASKS (the old
#      One Roof bugs project, renamed 2026-12-15), except one an open issue blocks
# Each failure prints one line saying what failed; the loop hands that output to the next round.
# ONEROOF_BUGS_CHECK_PERF=1 also runs app/scripts/perf/perf-check.sh (minutes; off by default).
set -uo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
LT="${LT:-$HOME/Projects/_common/scripts/linear/lt.py}"
LOG="$(mktemp -t oneroof-bugs-check)"; FAIL=0
fail() { echo "FAIL: $*"; FAIL=1; }

# LAB-3162: with xcode-select on the Command Line Tools (no XCTest), `swift build --build-tests`
# fails "unable to resolve module dependency: 'XCTest'". Use Xcode's toolchain when the active one has no XCTest.
if [ -z "${DEVELOPER_DIR:-}" ] && ! ls "$(xcode-select -p 2>/dev/null)"/Platforms/MacOSX.platform/Developer/Library/Frameworks/XCTest.framework >/dev/null 2>&1 \
   && [ -d /Applications/Xcode.app/Contents/Developer ]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
  echo "note: active developer dir has no XCTest; using $DEVELOPER_DIR"
fi

if (cd "$REPO/app" && swift build --build-tests) >"$LOG.build" 2>&1; then echo "ok: build"
else fail "build — $(grep -m1 'error:' "$LOG.build" || tail -1 "$LOG.build")"; fi

if [ $FAIL -eq 0 ]; then
  if (cd "$REPO/app" && swift test --skip-build) >"$LOG.test" 2>&1; then echo "ok: tests"
  else fail "tests — $(grep -E "error: -\[|failed \(" "$LOG.test" | head -3 | tr '\n' ' ')"; fi
fi

if [ "${ONEROOF_BUGS_CHECK_PERF:-0}" = 1 ] && [ $FAIL -eq 0 ]; then
  if bash "$REPO/app/scripts/perf/perf-check.sh" >"$LOG.perf" 2>&1; then echo "ok: perf"
  else fail "perf — $(tail -1 "$LOG.perf")"; fi
fi

if out="$(LT="$LT" python3 "$REPO/tools/loop-checks/oneroof-bugs-open.py" 2>&1)"; then
  # LAB-2314: a Bug that an open issue blocks is listed, not failed on (it stopped every night on LAB-2225).
  printf '%s\n' "$out" | sed -n 's/^blocked: /note: blocked, not the loop'"'"'s to fix: /p'
  open="$(printf '%s\n' "$out" | sed -n 's/^open: //p')"
  if [ -n "$open" ]; then fail "Bugs still in Backlog in ONR-/LAB-BUGS-AND-ASKS: $open"; else echo "ok: no Bug in Backlog"; fi
else fail "Linear — could not read the bug projects: $(printf '%s' "$out" | tail -1)"; fi

rm -f "$LOG" "$LOG".*
exit $FAIL
