#!/usr/bin/env bash
# ONR-88 · the Python environments the reference export needs (tools/export-reference.py and
# TrialsFollowupsTests.testAFullExportIsByteIdenticalWithTheRoleFixtures): labs/acme-lab/.venv and
# labs/energy-lab-2/.venv, each built from the local checkouts (labs-core, energy-lab-1) so the export reads the same
# code the reference was made from, at the exact library versions in tools/reference-labs/<lab>.txt (the matcher's int8
# scores move with the libraries and the machine, so the reference is recorded only from these pins). Also needs
# Tesseract (OCR for the input gate). Idempotent: an environment that already matches its pins is left alone.
#
#   bash tools/setup-reference-labs.sh            build what is missing
#   bash tools/setup-reference-labs.sh --rebuild  remove and build both again
set -euo pipefail
LABS="${ONEROOF_LABS_DIR:-$HOME/Projects/labs}"
PY="${ONEROOF_REFERENCE_PYTHON:-3.12}"
HERE="$(cd "$(dirname "$0")" && pwd)"
command -v uv >/dev/null || { echo "setup-reference-labs: needs uv (brew install uv)" >&2; exit 1; }
command -v tesseract >/dev/null || { echo "setup-reference-labs: needs Tesseract for the input gate's OCR (brew install tesseract)" >&2; exit 1; }
for d in labs-core acme-lab energy-lab-1 energy-lab-2; do
  [ -f "$LABS/$d/pyproject.toml" ] || { echo "setup-reference-labs: $LABS/$d is not checked out" >&2; exit 1; }
done

build() {   # build <lab> <import name> <editable checkouts…>
  local lab="$1" mod="$2"; shift 2
  local venv="$LABS/$lab/.venv" pins="$HERE/reference-labs/$lab.txt"
  [ "$rebuild" = 1 ] && rm -rf "$venv"
  if [ -x "$venv/bin/python" ] && "$venv/bin/python" -c "import $mod" 2>/dev/null \
     && diff -q <(grep -v '^#' "$pins" | sort) <(uv pip freeze --quiet --python "$venv/bin/python" | grep -v '^-e \|@ file://' | sort) >/dev/null; then
    echo "ok   $lab: .venv ready (matches $(basename "$pins"))"; return
  fi
  echo "...  $lab: building .venv (Python $PY, pins $(basename "$pins"))"
  [ -x "$venv/bin/python" ] || uv venv --quiet --python "$PY" "$venv"
  local e=(); for c in "$@"; do e+=(-e "$c"); done
  uv pip install --quiet --python "$venv/bin/python" -r "$pins" "${e[@]}"
  uv pip install --quiet --python "$venv/bin/python" --reinstall-package onnxruntime -r "$pins"   # pins win
  "$venv/bin/python" -c "import $mod" && echo "ok   $lab: .venv built"
}

rebuild=0   # review R11: only --rebuild removes environments (an inherited environment variable never does)
[ "${1:-}" = "--rebuild" ] && rebuild=1
build acme-lab acme_lab "$LABS/labs-core" "$LABS/acme-lab"
build energy-lab-2 energy_lab_2 "$LABS/labs-core[onnx]" "$LABS/energy-lab-1" "$LABS/energy-lab-2"
