#!/usr/bin/env bash
# Port rehearsal (ONR-LANGGRAPH · ONR-195): drop libs/oneroof-graphs into a throwaway, LOCAL copy of Veylan's
# agents repo and run that repo's own commands on it. Nothing is committed or pushed, and the copy is removed at the
# end (pass --keep to inspect it).
#
#   bash orchestration/scripts/veylan-port-rehearsal.sh [--keep]
#   ONEROOF_GRAPHS_TEST_POSTGRES_URL=postgresql://postgres:pw@localhost:55432/postgres bash …   # adds the Postgres run
#
# Checks, in Veylan's own terms (their AGENTS.md):
#   1. `uv lock` changes none of Veylan's locked versions (only adds packages)
#   2. their CI test command passes on the member's own dependencies, on their locked langgraph
#   3. their ruff (check + format) and pyright pass from inside their tree, with their per-file rules
set -euo pipefail
KEEP=0; [ "${1:-}" = "--keep" ] && KEEP=1
AGENTS="${VEYLAN_AGENTS_DIR:-$HOME/Projects/veylan/agents}"
WT="${VEYLAN_REHEARSAL_DIR:-$HOME/Projects/veylan/veylan-data/wt-onr-port-rehearsal}"
LIB="$(cd "$(dirname "$0")/../libs/oneroof-graphs" && pwd)"
MARK=(-m "not eval and not slow" -q -p no:cacheprovider)

[ -d "$AGENTS/.git" ] || [ -f "$AGENTS/.git" ] || { echo "no Veylan agents checkout at $AGENTS" >&2; exit 1; }
[ -e "$WT" ] && { echo "$WT already exists; remove it first: git -C $AGENTS worktree remove --force $WT" >&2; exit 1; }

cleanup() { [ "$KEEP" = 1 ] || git -C "$AGENTS" worktree remove --force "$WT" >/dev/null 2>&1 || true; }
trap cleanup EXIT

git -C "$AGENTS" worktree add --quiet --detach "$WT" HEAD
echo "rehearsal copy: $WT (Veylan agents @ $(git -C "$WT" log --oneline -1 | cut -c1-60))"
rsync -a --exclude __pycache__ --exclude .pytest_cache "$LIB/" "$WT/libs/oneroof-graphs/"
cd "$WT"

echo "== 1 · uv lock leaves Veylan's versions alone"
uv lock --quiet
changed=$(git diff uv.lock | grep -cE '^-version' || true)
echo "   added: $(git diff uv.lock | grep -E '^\+name = ' | sed 's/+name = //; s/"//g' | tr '\n' ' ')"
[ "$changed" = 0 ] || { echo "   FAIL: $changed Veylan versions changed"; git diff uv.lock | grep -E '^[-+](name|version) ='; exit 1; }
echo "   ok: 0 Veylan versions changed"

echo "== 2 · their test command (member dependencies only)"
uv sync --quiet --frozen --package oneroof-graphs --group test   # as their AGENTS.md: sync groups first
env -u ONEROOF_GRAPHS_TEST_POSTGRES_URL uv run --frozen --package oneroof-graphs pytest libs/oneroof-graphs/tests "${MARK[@]}"
.venv/bin/python -c "from importlib.metadata import version as v; print('   on langgraph', v('langgraph'), '· langgraph-checkpoint', v('langgraph-checkpoint'))"
if [ -n "${ONEROOF_GRAPHS_TEST_POSTGRES_URL:-}" ]; then
  echo "== 2b · with the postgres + encryption extras, on Postgres"
  uv run --frozen --package oneroof-graphs --extra postgres --extra encryption \
    pytest libs/oneroof-graphs/tests "${MARK[@]}"
fi

echo "== 3 · their ruff and pyright, from inside their tree"
uv sync --quiet --frozen --package oneroof-graphs --group test --extra postgres --extra encryption
uv pip install --quiet --python .venv/bin/python "ruff==0.15.14" "pyright==1.1.409"
.venv/bin/ruff check libs/oneroof-graphs
.venv/bin/ruff format --check libs/oneroof-graphs
PYRIGHT_PYTHON_FORCE_VERSION=1.1.409 .venv/bin/pyright --pythonpath .venv/bin/python libs/oneroof-graphs \
  | grep -E 'errors?,|error:'
echo "REHEARSAL PASSED"
