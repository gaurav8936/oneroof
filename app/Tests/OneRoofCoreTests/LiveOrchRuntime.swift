import Foundation
@testable import OneRoofCore

/// Review R1 #2 (ONR-197) · the `oneroof-orch` a live engine test runs: `$ONEROOF_ORCH_BIN` when set (the dev
/// release sets it to its build copy's runtime), else this checkout's own `orchestration/.venv` (so a worktree or a
/// build copy tests its own code), else the app's default (the main checkout).
func liveOrchExecutable(env: [String: String] = ProcessInfo.processInfo.environment,
                        testFile: String = #filePath) -> String {
    if let p = env["ONEROOF_ORCH_BIN"], !p.isEmpty { return p }
    let repoRoot = URL(fileURLWithPath: testFile)
        .deletingLastPathComponent()   // OneRoofCoreTests
        .deletingLastPathComponent()   // Tests
        .deletingLastPathComponent()   // app
        .deletingLastPathComponent()   // repo root
    let own = repoRoot.appendingPathComponent("orchestration/.venv/bin/oneroof-orch").path
    if FileManager.default.isExecutableFile(atPath: own) { return own }
    return ReviewEngine.executablePath(projectsFolder: NSHomeDirectory() + "/Projects", env: [:])
}
