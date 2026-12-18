import Foundation
import XCTest
@testable import OneRoofCore

final class OrchestrationBridgeTests: XCTestCase {

    // MARK: - Settings persistence & tolerant decoding

    func testSettingsDefaultsToNativeAndRoundTripsEveryEngine() throws {
        let fresh = AppSettings()
        XCTAssertEqual(fresh.orchestrationSDK, .native)
        XCTAssertEqual(fresh.orchestrationSDK.rawValue, "native")
        XCTAssertEqual(OrchestrationSDKBackend.allCases.map(\.rawValue), ["native", "openai_agents", "langgraph"])
        for engine in OrchestrationSDKBackend.allCases {
            var s = fresh; s.orchestrationSDK = engine
            XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s)).orchestrationSDK, engine)
        }

        var updated = fresh
        updated.orchestrationSDK = .langGraph
        let encoded = try JSONEncoder().encode(updated)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: encoded)
        XCTAssertEqual(decoded.orchestrationSDK, .langGraph)
        XCTAssertEqual(decoded.noWaitingTrustAndFences, fresh.noWaitingTrustAndFences)
    }

    func testSettingsToleratesMissingAndUnknownOrchestrationSDK() throws {
        // Missing key (pre-ONR-128 saved settings)
        let minimal = Data(#"{"dockBadge":false}"#.utf8)
        let fromMinimal = try JSONDecoder().decode(AppSettings.self, from: minimal)
        XCTAssertEqual(fromMinimal.orchestrationSDK, .native)
        XCTAssertEqual(fromMinimal.dockBadge, false)

        // Unknown / future backend string falls back safely without losing other settings
        let unknown = Data(#"{"dockBadge":false,"orchestrationSDK":"future_sdk_v9"}"#.utf8)
        let fromUnknown = try JSONDecoder().decode(AppSettings.self, from: unknown)
        XCTAssertEqual(fromUnknown.orchestrationSDK, .native)
        XCTAssertEqual(fromUnknown.dockBadge, false)

        // ONR-148: the Phase 1 picker saved "openai_sdk" for what was the native engine.
        let legacy = Data(#"{"dockBadge":false,"orchestrationSDK":"openai_sdk"}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: legacy).orchestrationSDK, .native)
    }

    // MARK: - Golden JSON DTO round-trips (including nulls, Unicode, nested outputs)

    func testJSONValueAndResultRoundTripWithUnicodeAndNestedObjects() throws {
        let json = """
        {
          "thread_id": "oneroof:v1:review_loop:ent-1:run-1",
          "backend": "langgraph",
          "flow": "review_loop",
          "status": "waiting_inbox",
          "rounds_completed": 2,
          "diff_fingerprint": "sha-unicode-✓",
          "verdicts": [
            {
              "round_num": 1,
              "reviewer_agent": "codex",
              "role": "reviewer",
              "diff_fingerprint": "sha-1",
              "kind": "FINDINGS",
              "summary": "Missing 429 test — Café 🚀",
              "findings": ["Add Retry-After test"]
            }
          ],
          "pending_gate": {
            "gate_id": "gate-1",
            "thread_id": "oneroof:v1:review_loop:ent-1:run-1",
            "reason": "all_reviewers_passed",
            "round_num": 2,
            "diff_fingerprint": "sha-unicode-✓",
            "verdicts": []
          },
          "outputs": {
            "nullable": null,
            "count": 3,
            "nested": {"ok": true, "tags": ["a", "β"]}
          },
          "trace": [
            {
              "step": 1,
              "node": "coder",
              "backend": "langgraph",
              "detail": "Implemented backoff",
              "state_snapshot": {"round": 1, "note": null}
            }
          ]
        }
        """
        let decoded = try JSONDecoder().decode(OrchRunResult.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.backend, .langGraph)
        XCTAssertEqual(decoded.status, .waitingInbox)
        XCTAssertEqual(decoded.diffFingerprint, "sha-unicode-✓")
        XCTAssertEqual(decoded.outputs["nullable"], .null)
        XCTAssertEqual(decoded.outputs["nested"], .object(["ok": .bool(true), "tags": .array([.string("a"), .string("β")])]))

        let reEncoded = try JSONEncoder().encode(decoded)
        let reDecoded = try JSONDecoder().decode(OrchRunResult.self, from: reEncoded)
        XCTAssertEqual(reDecoded, decoded)
    }

    // MARK: - Exact argv, validation, and error paths (fake runner)

    private final class RecordingRunner: OrchestrationProcessRunner, @unchecked Sendable {
        var lastExecutable: String?
        var lastArguments: [String]?
        var lastStdin: Data?
        var handler: (String, [String], Data?) throws -> OrchProcessOutput

        init(handler: @escaping (String, [String], Data?) throws -> OrchProcessOutput) {
            self.handler = handler
        }

        func run(
            executable: String,
            arguments: [String],
            stdinData: Data?,
            timeoutSeconds: TimeInterval
        ) throws -> OrchProcessOutput {
            lastExecutable = executable
            lastArguments = arguments
            lastStdin = stdinData
            return try handler(executable, arguments, stdinData)
        }
    }

    func testBridgePassesExplicitArgvForBothBackendsAndValidatesIdentity() throws {
        for backend in OrchPrototypeBackend.allCases {
            let tid = OrchestrationBridge.makeThreadID(flow: .reviewLoop, entityID: "sess-42", runID: "r1")
            let runner = RecordingRunner { _, _, _ in
                let reply = """
                {
                  "thread_id": "\(tid)",
                  "backend": "\(backend.rawValue)",
                  "flow": "review_loop",
                  "status": "approved",
                  "rounds_completed": 1,
                  "diff_fingerprint": "sha-abc",
                  "verdicts": [],
                  "pending_gate": null,
                  "outputs": {},
                  "trace": []
                }
                """
                return OrchProcessOutput(exitCode: 0, stdout: Data(reply.utf8))
            }

            let bridge = OrchestrationBridge(
                executablePath: "/fake/oneroof-orch",
                checkpointDBPath: "/tmp/test.sqlite",
                workspacePath: "/tmp/ws",
                dryRun: true,
                runner: runner
            )
            let res = try bridge.runReviewLoop(OrchReviewLoopSpec(task: "Demo"), backend: backend, threadID: tid)
            XCTAssertEqual(res.backend, backend)
            XCTAssertEqual(runner.lastArguments, [
                "run",
                "--backend", backend.rawValue,
                "--flow", "review_loop",
                "--thread-id", tid,
                "--checkpoint-db", "/tmp/test.sqlite",
                "--workspace", "/tmp/ws",
                "--dry-run",
            ])
        }
    }

    func testBridgeRejectsMalformedOutputWrongThreadNonZeroExitAndInvalidRounds() {
        let bridge = OrchestrationBridge(
            executablePath: "/nonexistent/oneroof-orch",
            checkpointDBPath: "/tmp/test.sqlite",
            workspacePath: "/tmp/ws",
            dryRun: true
        )
        // Invalid rounds rejected before spawning
        XCTAssertThrowsError(
            try bridge.runReviewLoop(OrchReviewLoopSpec(task: "x", maxRounds: 9), backend: .langGraph, threadID: "t1")
        ) { err in
            guard case OrchestrationBridgeError.invalidInput = err else {
                XCTFail("Expected invalidInput, got \(err)"); return
            }
        }
        // Missing executable fails closed
        XCTAssertThrowsError(
            try bridge.runReviewLoop(OrchReviewLoopSpec(task: "x"), backend: .langGraph, threadID: "t1")
        ) { err in
            guard case OrchestrationBridgeError.executableUnavailable = err else {
                XCTFail("Expected executableUnavailable, got \(err)"); return
            }
        }

        // Truncated JSON
        let truncRunner = RecordingRunner { _, _, _ in OrchProcessOutput(exitCode: 0, stdout: Data("{broken".utf8)) }
        let truncBridge = OrchestrationBridge(executablePath: "/fake", checkpointDBPath: ":memory:", workspacePath: ".", runner: truncRunner)
        XCTAssertThrowsError(try truncBridge.runReviewLoop(OrchReviewLoopSpec(task: "x"), backend: .langGraph, threadID: "t1")) { err in
            guard case OrchestrationBridgeError.invalidResponse = err else { XCTFail("Expected invalidResponse"); return }
        }

        // Wrong thread ID
        let mismatchRunner = RecordingRunner { _, _, _ in
            let body = #"{"thread_id":"other","backend":"langgraph","flow":"review_loop","status":"approved","rounds_completed":1,"diff_fingerprint":"d","verdicts":[],"pending_gate":null,"outputs":{},"trace":[]}"#
            return OrchProcessOutput(exitCode: 0, stdout: Data(body.utf8))
        }
        let mismatchBridge = OrchestrationBridge(executablePath: "/fake", checkpointDBPath: ":memory:", workspacePath: ".", runner: mismatchRunner)
        XCTAssertThrowsError(try mismatchBridge.runReviewLoop(OrchReviewLoopSpec(task: "x"), backend: .langGraph, threadID: "t1")) { err in
            guard case OrchestrationBridgeError.identityMismatch = err else { XCTFail("Expected identityMismatch"); return }
        }

        // Non-zero exit
        let failRunner = RecordingRunner { _, _, _ in OrchProcessOutput(exitCode: 2, stdout: Data(), stderr: Data("boom".utf8)) }
        let failBridge = OrchestrationBridge(executablePath: "/fake", checkpointDBPath: ":memory:", workspacePath: ".", runner: failRunner)
        XCTAssertThrowsError(try failBridge.runReviewLoop(OrchReviewLoopSpec(task: "x"), backend: .langGraph, threadID: "t1")) { err in
            guard case OrchestrationBridgeError.processFailed(let code, let stderr) = err else {
                XCTFail("Expected processFailed"); return
            }
            XCTAssertEqual(code, 2)
            XCTAssertEqual(stderr, "boom")
        }
    }

    // MARK: - Live Swift -> Python oneroof-orch CLI end-to-end test (dry-run, real SQLite checkpoints)

    func testLiveSwiftToPythonCLIBridgeAllFlowsAndResume() throws {
        // Locate orchestration/.venv/bin/oneroof-orch relative to this test file's repo root.
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // OneRoofCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // app
            .deletingLastPathComponent() // repo root
        let cliPath = repoRoot.appendingPathComponent("orchestration/.venv/bin/oneroof-orch").path
        guard FileManager.default.isExecutableFile(atPath: cliPath) else {
            throw XCTSkip("orchestration/.venv/bin/oneroof-orch not installed; run uv sync in orchestration/")
        }

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("oneroof-bridge-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let dbPath = tmpDir.appendingPathComponent("checkpoints.sqlite").path

        let bridge = OrchestrationBridge(
            executablePath: cliPath,
            checkpointDBPath: dbPath,
            workspacePath: tmpDir.path,
            dryRun: true
        )

        // 1. Review loop: run -> pause at LangGraph interrupt() -> resume across separate process invocation -> inspect SQLite history
        let spec = OrchReviewLoopSpec(
            task: "Add retry backoff",
            leadAgent: "claude",
            reviewers: [
                OrchReviewerSpec(role: "reviewer", agent: "codex"),
                OrchReviewerSpec(role: "security", agent: "agy"),
            ],
            maxRounds: 3,
            requireOwnerApproval: true
        )
        let tid = OrchestrationBridge.makeThreadID(flow: .reviewLoop, entityID: "e2e", runID: "r1")
        let paused = try bridge.runReviewLoop(spec, backend: .langGraph, threadID: tid)
        XCTAssertEqual(paused.status, .waitingInbox)
        XCTAssertEqual(paused.backend, .langGraph)
        let gate = try XCTUnwrap(paused.pendingGate)

        let resumed = try bridge.resumeReviewLoop(
            spec,
            decision: OrchInboxDecision(action: "approve", expectedDiffFingerprint: gate.diffFingerprint, note: "Verified from Swift"),
            backend: .langGraph,
            threadID: tid
        )
        XCTAssertEqual(resumed.status, .approved)
        XCTAssertNil(resumed.pendingGate)

        let history = try bridge.inspectHistory(threadID: tid)
        XCTAssertGreaterThanOrEqual(history.count, 5)
        XCTAssertEqual(history.last?.status, "approved")

        // 2. Objective plan on BOTH backends
        let plan = OrchObjectivePlanSpec(
            title: "Ship SDK switcher",
            doneWhen: "tests green",
            steps: [
                OrchPlanStepSpec(id: "s1", title: "Design", agent: "claude", prompt: "design"),
                OrchPlanStepSpec(id: "s2", title: "Build", agent: "codex", prompt: "build", depends: ["s1"]),
            ]
        )
        for backend in OrchPrototypeBackend.allCases {
            let otid = OrchestrationBridge.makeThreadID(flow: .objectivePlan, entityID: backend.rawValue, runID: "1")
            let ores = try bridge.runObjectivePlan(plan, backend: backend, threadID: otid)
            XCTAssertEqual(ores.status, .completed)
            XCTAssertNotNil(ores.outputs["s2"])
        }

        // 3. Factory recipe (fanOutMerge) on BOTH backends
        let recipe = OrchFactoryRecipeSpec(
            id: "rec-fanout",
            name: "Fan-out merge",
            pattern: .fanOutMerge,
            task: "Split and merge",
            roles: ["splitter": "claude", "worker": "codex", "merger": "claude"]
        )
        for backend in OrchPrototypeBackend.allCases {
            let ftid = OrchestrationBridge.makeThreadID(flow: .factoryRecipe, entityID: backend.rawValue, runID: "1")
            let fres = try bridge.runFactoryRecipe(recipe, backend: backend, threadID: ftid)
            XCTAssertEqual(fres.status, .completed)
            XCTAssertNotNil(fres.outputs["merger"])
        }
    }
}
