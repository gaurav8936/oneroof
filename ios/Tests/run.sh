#!/usr/bin/env bash
# LAB-2680 · run the phone's Foundation-only logic tests on the Mac (no simulator needed).
# LAB-2745 · plus the demo Mac: every answer decodes into the app's models.
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d)
{ cat OneRoofPhone/CleanCommand.swift; sed '/^import Foundation$/d' Tests/clean_command_tests.swift; } > "$out/main.swift"
PATH=/usr/bin:/bin:$PATH swiftc -O -o "$out/t" "$out/main.swift" && "$out/t"
mkdir -p "$out/demo"
cp OneRoofPhone/Bridge.swift OneRoofPhone/BridgeV5.swift OneRoofPhone/DemoMac.swift OneRoofPhone/CleanCommand.swift "$out/demo/"
cp Tests/demo_mac_tests.swift "$out/demo/main.swift"
PATH=/usr/bin:/bin:$PATH swiftc -o "$out/d" "$out/demo/"*.swift && "$out/d"
# LAB-2782 / 2783 · polish logic
mkdir -p "$out/polish"
cp OneRoofPhone/PolishLogic.swift "$out/polish/"
cp Tests/polish_tests.swift "$out/polish/main.swift"
PATH=/usr/bin:/bin:$PATH swiftc -o "$out/p" "$out/polish/"*.swift && "$out/p"
