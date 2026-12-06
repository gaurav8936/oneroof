// LAB-2550 · SCN-H2a, renamed in Trials T0c (LAB-2692, D88) · `oneroof-trials`: the headless Trials runner (design
// 08_trials § 15, D56). OneRoofCore only (no Ghostty, no AppKit), so CI and Factory checker steps build and run it
// without the app. Everything lives in `TrialsCLI` so the unit tests exercise exactly this code; `bin/roof trials` (and
// `roof scenarios`) forwards here.
import Foundation
import OneRoofCore

exit(TrialsCLI().run(Array(CommandLine.arguments.dropFirst())))
