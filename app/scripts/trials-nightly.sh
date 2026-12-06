#!/usr/bin/env bash
# LAB-2727 · Trials T6c · The nightly trial set (design 08_trials § 5.5, § 11; plan T6). The check of the
# `trials-nightly` loop (app/Resources/trials/trials-nightly.loop.yaml), run at 02:00:
#
#   for each project: every set in trials/suites.yaml whose trigger is `nightly` (T3; Acme's is Faults), all-mock,
#   stored as a run under the set's name, so the Trials badge and the Overview's safe-under-faults tile read it. A
#   project with no suites file runs its fault stories (tag `fault`) as the `faults` set.
#
#   exit 0  every story held, or failed only where its file names a filed finding (`finding: {issue: LAB-…}`): an
#           unsafe result is tracked as a Bug, never quietly accepted (TR-39), so it does not fail the night again.
#   exit 1  a story failed with no filed finding (a new regression or a new unsafe path): the loop reports it.
#   exit 2  usage, or no oneroof-trials to run.
#
# It never holds a save (the Faults set holds only the badge), never writes to a project file, never pushes.
#   trials-nightly.sh [--dry-run] [<project> …]   (default: TRIALS_NIGHTLY_PROJECTS, colon-separated, else Acme)
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DRY=0
if [ "${1:-}" = "--dry-run" ]; then DRY=1; shift; fi
if [ $# -gt 0 ]; then PROJECTS=("$@")
elif [ -n "${TRIALS_NIGHTLY_PROJECTS:-}" ]; then IFS=: read -r -a PROJECTS <<< "$TRIALS_NIGHTLY_PROJECTS"
else PROJECTS=("$HERE/references/acme-2015"); fi

ROOF=(bash "$HERE/bin/roof" trials)
OUT="$(mktemp -d "${TMPDIR:-/tmp}/trials-nightly.XXXXXX")"
trap 'rm -rf "$OUT"' EXIT
worst=0
for p in "${PROJECTS[@]}"; do
  [ -f "$p/system.yaml" ] || { echo "trials-nightly: no system project at $p" >&2; worst=2; continue; }
  # The nightly sets (T3's suites.yaml is JSON inside .yaml, D69); none → the fault stories as `faults`.
  sets="$(python3 - "$p" <<'PY'
import json, sys, pathlib
f = pathlib.Path(sys.argv[1]) / "trials/suites.yaml"
try:
    d = json.loads(f.read_text(encoding="utf-8"))
except Exception:
    print("faults:--only fault"); sys.exit(0)
out = [f"{s['id']}:--set {s['id']}" for s in d.get("sets", []) if s.get("trigger") == "nightly" and s.get("mode", "mock") == "mock"]
print("\n".join(out) if out else "faults:--only fault")
PY
)"
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    set_id="${line%%:*}"; sel="${line#*:}"
    report="$OUT/$(basename "$p")-$set_id.json"
    # shellcheck disable=SC2206
    cmd=("${ROOF[@]}" run --project "$p" --mode mock $sel --trigger "nightly · 02:00" --json "$report" --quiet)
    if [ "$DRY" = 1 ]; then echo "would run: ${cmd[*]}"; continue; fi
    "${cmd[@]}"; code=$?
    if [ ! -f "$report" ]; then echo "trials-nightly: $(basename "$p") · $set_id: no report (exit $code)" >&2; worst=2; continue; fi
    python3 - "$p" "$report" "$set_id" <<'PY'
import json, sys, pathlib, re
root, report, set_id = pathlib.Path(sys.argv[1]), json.loads(pathlib.Path(sys.argv[2]).read_text()), sys.argv[3]
rows = report.get("scenarios") or report.get("results") or []
def finding(sid):
    for folder in ("faults", "scenarios"):
        f = root / "trials" / folder / f"{sid}.yaml"
        if f.exists():
            m = re.search(r"^finding:\s*\{issue:\s*([A-Z]+-\d+)", f.read_text(encoding="utf-8"), re.M)
            return m.group(1) if m else None
    return None
failed = [r for r in rows if r.get("result") == "fail"]
known = [(r["id"], finding(r["id"])) for r in failed if finding(r["id"])]
new = [r["id"] for r in failed if not finding(r["id"])]
passed = sum(1 for r in rows if r.get("result") == "pass")
print(f"trials-nightly · {root.name} · {set_id}: {passed}/{len(rows)} held"
      + (f" · known findings: " + ", ".join(f"{i} ({k})" for i, k in known) if known else "")
      + (f" · NEW failures: " + ", ".join(new) if new else ""))
sys.exit(1 if new else 0)
PY
    rc=$?
    [ $rc -gt $worst ] && worst=$rc
  done <<< "$sets"
done
exit $worst
