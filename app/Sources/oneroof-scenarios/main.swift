// LAB-2550 · SCN-H2a · `oneroof-scenarios`: the headless Scenarios runner (design § 22.10, D56). OneRoofCore only (no
// Ghostty, no AppKit), so CI and Factory checker steps build and run it without the app. Everything lives in
// `ScenariosCLI` so the unit tests exercise exactly this code; `bin/roof scenarios` forwards here.
import Foundation
import OneRoofCore

exit(ScenariosCLI().run(Array(CommandLine.arguments.dropFirst())))
