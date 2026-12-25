#!/usr/bin/env bash
# Test the orchestration workspace the way Veylan's agents repo tests its members (ONR-LANGGRAPH · ONR-192):
# one member per pytest run, always naming its test folder, with -m "not eval and not slow".
#
#   bash orchestration/scripts/test.sh            # sync, then test both members
#   bash orchestration/scripts/test.sh --isolated # also test each member in a venv holding only its own dependencies
#   bash orchestration/scripts/test.sh --veylan   # also lint/format/type-check with Veylan's own ruff + pyright config
#
# Postgres tests run when ONEROOF_GRAPHS_TEST_POSTGRES_URL is set (see libs/oneroof-graphs/tests/test_postgres.py).
set -euo pipefail
cd "$(dirname "$0")/.."
MARK=(-m "not eval and not slow" -q -p no:cacheprovider -W ignore::pytest.PytestDeprecationWarning)
ISOLATED=0; VEYLAN=0
for a in "$@"; do case "$a" in --isolated) ISOLATED=1 ;; --veylan) VEYLAN=1 ;; *) echo "unknown option $a" >&2; exit 2 ;; esac; done

uv sync --quiet --frozen --all-packages --all-groups --all-extras
echo "== oneroof-graphs";       uv run --frozen --package oneroof-graphs pytest libs/oneroof-graphs/tests "${MARK[@]}"
echo "== oneroof-orchestration"; uv run --frozen --package oneroof-orchestration pytest packages/oneroof-orchestration/tests "${MARK[@]}"

if [ "$ISOLATED" = 1 ]; then
  for m in "oneroof-graphs:libs/oneroof-graphs" "oneroof-orchestration:packages/oneroof-orchestration"; do
    name=${m%%:*}; dir=${m#*:}; env=".venv-isolated-$name"
    echo "== $name (isolated: only its declared dependencies)"
    UV_PROJECT_ENVIRONMENT="$PWD/$env" uv sync --quiet --frozen --package "$name" --group test
    (cd "$dir" && "../../$env/bin/python" -m pytest tests "${MARK[@]}")
  done
fi

if [ "$VEYLAN" = 1 ]; then
  cfg="${VEYLAN_AGENTS_DIR:-$HOME/Projects/veylan/agents}/pyproject.toml"
  [ -f "$cfg" ] || { echo "no Veylan agents checkout at $cfg" >&2; exit 1; }
  echo "== Veylan ruff (0.15.14, their config)"
  uvx --quiet ruff@0.15.14 check --no-cache --config "$cfg" libs packages
  uvx --quiet ruff@0.15.14 format --no-cache --check --config "$cfg" libs packages
  echo "== Veylan pyright (1.1.409)"
  PYRIGHT_PYTHON_FORCE_VERSION=1.1.409 uvx --quiet pyright@1.1.409 --pythonpath .venv/bin/python libs packages
fi
