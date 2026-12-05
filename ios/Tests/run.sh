#!/usr/bin/env bash
# LAB-2680 · run the phone's Foundation-only logic tests on the Mac (no simulator needed).
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d)
{ cat OneRoofPhone/CleanCommand.swift; sed '/^import Foundation$/d' Tests/clean_command_tests.swift; } > "$out/main.swift"
PATH=/usr/bin:/bin:$PATH swiftc -O -o "$out/t" "$out/main.swift" && "$out/t"
