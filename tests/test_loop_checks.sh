#!/usr/bin/env bash
# oneroof · tests for tools/loop-checks/oneroof-bugs-open.py, the Linear half of the nightly-bugs loop check (LAB-2314).
#   bash tests/test_loop_checks.sh   (exit 0 = all pass; offline, reads a fixture instead of Linear)
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OPEN="$ROOT/tools/loop-checks/oneroof-bugs-open.py"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/loop-checks-test.XXXXXX")"; trap 'rm -rf "$TMP"' EXIT
fails=0
ok()  { printf '  ok   %s\n' "$1"; }
bad() { fails=$((fails + 1)); printf '  FAIL %s\n' "$1"; }
expect() { local name="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$name"; else bad "$name"; fi; }

# A Backlog bug blocked by an open issue (LAB-2225 by LAB-2243), a bug with two labels, a bug whose blocker is done,
# a Backlog task, and a bug already in QA.
cat > "$TMP/issues.json" <<'EOF'
[
 {"identifier":"LAB-2225","state":{"type":"backlog"},"labels":{"nodes":[{"name":"Bug"}]},
  "inverseRelations":{"nodes":[{"type":"blocks","issue":{"identifier":"LAB-2243","state":{"type":"backlog"}}}]}},
 {"identifier":"LAB-2314","state":{"type":"backlog"},"labels":{"nodes":[{"name":"Claude"},{"name":"Bug"}]},
  "inverseRelations":{"nodes":[]}},
 {"identifier":"LAB-9001","state":{"type":"backlog"},"labels":{"nodes":[{"name":"Bug"}]},
  "inverseRelations":{"nodes":[{"type":"blocks","issue":{"identifier":"LAB-9000","state":{"type":"completed"}}},
                               {"type":"related","issue":{"identifier":"LAB-8999","state":{"type":"backlog"}}}]}},
 {"identifier":"LAB-2320","state":{"type":"backlog"},"labels":{"nodes":[{"name":"Task"}]},"inverseRelations":{"nodes":[]}},
 {"identifier":"LAB-2331","state":{"type":"started"},"labels":{"nodes":[{"name":"Bug"}]},"inverseRelations":{"nodes":[]}}
]
EOF
out="$(python3 "$OPEN" --fixture "$TMP/issues.json")"
expect "a bug with more than one label (Claude,Bug) counts" grep -qE '^open: .*LAB-2314' <<<"$out"
expect "a bug whose blocker is done counts" grep -qE '^open: .*LAB-9001' <<<"$out"
expect "a bug blocked by an open issue is not open" sh -c "! grep -qE '^open: .*LAB-2225' <<<\"\$1\"" _ "$out"
expect "it is listed as blocked, with its blocker" grep -qx 'blocked: LAB-2225 (by LAB-2243)' <<<"$out"
expect "tasks and bugs past Backlog are left out" sh -c "! grep -qE 'LAB-2320|LAB-2331' <<<\"\$1\"" _ "$out"

printf '[{"identifier":"LAB-1","state":{"type":"backlog"},"labels":{"nodes":[{"name":"Bug"}]},"inverseRelations":{"nodes":[{"type":"blocks","issue":{"identifier":"LAB-2","state":{"type":"started"}}}]}}]' > "$TMP/only-blocked.json"
out="$(python3 "$OPEN" --fixture "$TMP/only-blocked.json")"
expect "only blocked bugs: the open line is empty" grep -qx 'open: ' <<<"$out"

echo ""
[ "$fails" = 0 ] && echo "all loop-check tests pass" || { echo "$fails failed"; exit 1; }
