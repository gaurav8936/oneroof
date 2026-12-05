// Trials T0c (LAB-2692, D88) · `oneroof-scenarios`: the old name of `oneroof-trials`, kept as a thin forwarder until
// Trials M3 so scripts and CI steps written before the rename keep working. The same `TrialsCLI`, under the old name.
import Foundation
import OneRoofCore

var cli = TrialsCLI()
cli.program = "oneroof-scenarios"
exit(cli.run(Array(CommandLine.arguments.dropFirst())))
