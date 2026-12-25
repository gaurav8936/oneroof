#!/usr/bin/env bash
# LAB-2680 · run the phone's Foundation-only logic tests on the Mac (no simulator needed).
# LAB-2745 · plus the demo Mac: every answer decodes into the app's models.
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d)
{ cat OneRoofPhone/CleanCommand.swift; sed '/^import Foundation$/d' Tests/clean_command_tests.swift; } > "$out/main.swift"
PATH=/usr/bin:/bin:$PATH swiftc -O -o "$out/t" "$out/main.swift" && "$out/t"
mkdir -p "$out/demo"
cp OneRoofPhone/Bridge.swift OneRoofPhone/BridgeV5.swift OneRoofPhone/BridgeKeys.swift OneRoofPhone/Seal.swift OneRoofPhone/RelayTransport.swift OneRoofNotify/SealedAlert.swift OneRoofPhone/DemoMac.swift OneRoofPhone/CleanCommand.swift OneRoofPhone/FilesCore.swift "$out/demo/"
cp Tests/demo_mac_tests.swift "$out/demo/main.swift"
PATH=/usr/bin:/bin:$PATH swiftc -o "$out/d" "$out/demo/"*.swift && "$out/d"
# LAB-2782 / 2783 · polish logic
mkdir -p "$out/polish"
cp OneRoofPhone/PolishLogic.swift "$out/polish/"
cp Tests/polish_tests.swift "$out/polish/main.swift"
PATH=/usr/bin:/bin:$PATH swiftc -o "$out/p" "$out/polish/"*.swift && "$out/p"
# LAB-2807 · relay fallback order, stream layer, relay links, the sealed alert (Foundation only)
mkdir -p "$out/relay"
cp OneRoofPhone/Bridge.swift OneRoofPhone/BridgeV5.swift OneRoofPhone/BridgeKeys.swift OneRoofPhone/Seal.swift OneRoofPhone/RelayTransport.swift OneRoofNotify/SealedAlert.swift OneRoofPhone/DemoMac.swift OneRoofPhone/CleanCommand.swift "$out/relay/"
cp Tests/relay_tests.swift "$out/relay/main.swift"
PATH=/usr/bin:/bin:$PATH swiftc -o "$out/r" "$out/relay/"*.swift && "$out/r"
# LAB-2776 · keys mode: the byte format, then the app's BridgeClient against a throwaway helper (temp HOME, port
# ${ROOF_TEST_PORT:-3978}) built with roof-seal: pair v2, sealed calls, sealed live view, devices, audit, revoke;
# LAB-2807: the same through a fake relay (bridge/tests/fake_relay.py) with every address dead, and the push box
# across Python and Swift
mkdir -p "$out/seal"
PATH=/usr/bin:/bin:$PATH swiftc -O -o "$out/roof-seal" ../bridge/seal/roof-seal.swift
cp OneRoofPhone/Bridge.swift OneRoofPhone/BridgeV5.swift OneRoofPhone/BridgeKeys.swift OneRoofPhone/Seal.swift OneRoofPhone/RelayTransport.swift OneRoofNotify/SealedAlert.swift OneRoofPhone/DemoMac.swift OneRoofPhone/CleanCommand.swift "$out/seal/"
cp Tests/seal_tests.swift "$out/seal/main.swift"
PATH=/usr/bin:/bin:$PATH swiftc -o "$out/s" "$out/seal/"*.swift && ROOF_BRIDGE_DIR="$(cd ../bridge && pwd)" ROOF_SEAL="$out/roof-seal" "$out/s"
mkdir -p "$out/macactions"   # ONR-98 review R1/R2
cp OneRoofPad/MacActionsLogic.swift "$out/macactions/"
cp Tests/mac_actions_tests.swift "$out/macactions/main.swift"
PATH=/usr/bin:/bin:$PATH swiftc -o "$out/m" "$out/macactions/"*.swift && "$out/m"
mkdir -p "$out/crew"   # ONR-155 · the iPhone's Crew choice
cp OneRoofPhone/CrewLogic.swift "$out/crew/"
cp Tests/crew_tests.swift "$out/crew/main.swift"
PATH=/usr/bin:/bin:$PATH swiftc -o "$out/c" "$out/crew/"*.swift && "$out/c"
mkdir -p "$out/bottom"   # ONR-212 · Back to bottom from the agent's screen
cp OneRoofPhone/BackToBottomLogic.swift "$out/bottom/"
cp Tests/back_to_bottom_tests.swift "$out/bottom/main.swift"
PATH=/usr/bin:/bin:$PATH swiftc -o "$out/b" "$out/bottom/"*.swift && "$out/b"
