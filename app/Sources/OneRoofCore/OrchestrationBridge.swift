import Foundation

// ONR-128 (ONR-LANGGRAPH Phase 1) · Multi-SDK Switcher contract and sidecar bridge.
// Mirrors orchestration/oneroof_orch/contract.py with explicit snake_case keys so Swift and the
// optional local LangGraph / OpenAI-reference runtime exchange typed JSON over stdio without
// linking Python into One Roof.

/// Selectable orchestration runtime behind One Roof's Multi-SDK Switcher.
public enum OrchestrationSDKBackend: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Default: existing native Swift orchestration modeled on OpenAI Agents SDK primitives.
    case openaiSDK = "openai_sdk"
    /// Optional local LangGraph StateGraph runtime (SQLite checkpoints, Send() fan-out, interrupt() Inbox gates).
    case langGraph = "langgraph"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .openaiSDK: return "OpenAI SDK (Native Swift)"
        case .langGraph: return "LangGraph (StateGraph)"
        }
    }

    public var summary: String {
        switch self {
        case .openaiSDK:
            return "Runs One Roof's built-in Swift orchestrator modeled on OpenAI Agents SDK loops. No Python sidecar needed."
        case .langGraph:
            return "Runs flows on a local LangGraph StateGraph with SQLite checkpoints, parallel Send() reviewers, and durable Inbox interrupts—aligned with localhost LangGraph deployments."
        }
    }
}

public enum OrchFlowKind: String, Codable, Equatable, Sendable {
    case reviewLoop = "review_loop"
    case objectivePlan = "objective_plan"
    case factoryRecipe = "factory_recipe"
}

public enum OrchVerdictKind: String, Codable, Equatable, Sendable {
    case pass = "PASS"
    case findings = "FINDINGS"
    case error = "ERROR"
}

public enum OrchRunStatus: String, Codable, Equatable, Sendable {
    case running = "running"
    case waitingInbox = "waiting_inbox"
    case approved = "approved"
    case rejected = "rejected"
    case completed = "completed"
    case failed = "failed"
    case needsDecision = "needs_decision"
}

public enum OrchRecipePattern: String, Codable, CaseIterable, Equatable, Sendable {
    case makerChecker
    case pipeline
    case fanOutMerge
    case twoAnswersJudge
    case loopUntilCheck
}

/// Lossless JSON value preserving arbitrary nested step outputs from the orchestration bridge.
public enum OrchJSONValue: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([OrchJSONValue])
    case object([String: OrchJSONValue])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null; return }
        if let b = try? c.decode(Bool.self) { self = .bool(b); return }
        if let i = try? c.decode(Int.self) { self = .int(i); return }
        if let d = try? c.decode(Double.self) { self = .double(d); return }
        if let s = try? c.decode(String.self) { self = .string(s); return }
        if let a = try? c.decode([OrchJSONValue].self) { self = .array(a); return }
        if let o = try? c.decode([String: OrchJSONValue].self) { self = .object(o); return }
        throw DecodingError.typeMismatch(
            OrchJSONValue.self,
            DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Unsupported JSON value")
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .int(let i): try c.encode(i)
        case .double(let d): try c.encode(d)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }
}

public struct OrchReviewerSpec: Codable, Equatable, Sendable {
    public var role: String
    public var agent: String
    public var model: String?

    public init(role: String = "reviewer", agent: String, model: String? = nil) {
        self.role = role
        self.agent = agent
        self.model = model
    }
}

public struct OrchReviewLoopSpec: Codable, Equatable, Sendable {
    public var task: String
    public var leadAgent: String
    public var reviewers: [OrchReviewerSpec]
    public var maxRounds: Int
    public var requireOwnerApproval: Bool

    enum CodingKeys: String, CodingKey {
        case task
        case leadAgent = "lead_agent"
        case reviewers
        case maxRounds = "max_rounds"
        case requireOwnerApproval = "require_owner_approval"
    }

    public init(
        task: String,
        leadAgent: String = "claude",
        reviewers: [OrchReviewerSpec] = [OrchReviewerSpec(role: "reviewer", agent: "codex")],
        maxRounds: Int = 3,
        requireOwnerApproval: Bool = true
    ) {
        self.task = task
        self.leadAgent = leadAgent
        self.reviewers = reviewers
        self.maxRounds = maxRounds
        self.requireOwnerApproval = requireOwnerApproval
    }
}

public struct OrchPlanStepSpec: Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var agent: String
    public var prompt: String
    public var depends: [String]
    public var fallbackAgent: String?

    enum CodingKeys: String, CodingKey {
        case id, title, agent, prompt, depends
        case fallbackAgent = "fallback_agent"
    }

    public init(
        id: String,
        title: String,
        agent: String,
        prompt: String,
        depends: [String] = [],
        fallbackAgent: String? = nil
    ) {
        self.id = id
        self.title = title
        self.agent = agent
        self.prompt = prompt
        self.depends = depends
        self.fallbackAgent = fallbackAgent
    }
}

public struct OrchObjectivePlanSpec: Codable, Equatable, Sendable {
    public var title: String
    public var doneWhen: String
    public var steps: [OrchPlanStepSpec]

    enum CodingKeys: String, CodingKey {
        case title
        case doneWhen = "done_when"
        case steps
    }

    public init(title: String, doneWhen: String, steps: [OrchPlanStepSpec]) {
        self.title = title
        self.doneWhen = doneWhen
        self.steps = steps
    }
}

public struct OrchFactoryRecipeSpec: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var pattern: OrchRecipePattern
    public var task: String
    public var roles: [String: String]
    public var maxRounds: Int
    public var finishCheck: String

    enum CodingKeys: String, CodingKey {
        case id, name, pattern, task, roles
        case maxRounds = "max_rounds"
        case finishCheck = "finish_check"
    }

    public init(
        id: String,
        name: String,
        pattern: OrchRecipePattern,
        task: String,
        roles: [String: String],
        maxRounds: Int = 3,
        finishCheck: String = "tests"
    ) {
        self.id = id
        self.name = name
        self.pattern = pattern
        self.task = task
        self.roles = roles
        self.maxRounds = maxRounds
        self.finishCheck = finishCheck
    }
}

public struct OrchVerdict: Codable, Equatable, Sendable {
    public var roundNum: Int
    public var reviewerAgent: String
    public var role: String
    public var diffFingerprint: String
    public var kind: OrchVerdictKind
    public var summary: String
    public var findings: [String]

    enum CodingKeys: String, CodingKey {
        case roundNum = "round_num"
        case reviewerAgent = "reviewer_agent"
        case role
        case diffFingerprint = "diff_fingerprint"
        case kind, summary, findings
    }

    public init(
        roundNum: Int,
        reviewerAgent: String,
        role: String,
        diffFingerprint: String,
        kind: OrchVerdictKind,
        summary: String,
        findings: [String] = []
    ) {
        self.roundNum = roundNum
        self.reviewerAgent = reviewerAgent
        self.role = role
        self.diffFingerprint = diffFingerprint
        self.kind = kind
        self.summary = summary
        self.findings = findings
    }
}

public struct OrchInboxGateRequest: Codable, Equatable, Sendable {
    public var gateId: String
    public var threadId: String
    public var reason: String
    public var roundNum: Int
    public var diffFingerprint: String
    public var verdicts: [OrchVerdict]

    enum CodingKeys: String, CodingKey {
        case gateId = "gate_id"
        case threadId = "thread_id"
        case reason
        case roundNum = "round_num"
        case diffFingerprint = "diff_fingerprint"
        case verdicts
    }

    public init(
        gateId: String,
        threadId: String,
        reason: String,
        roundNum: Int,
        diffFingerprint: String,
        verdicts: [OrchVerdict] = []
    ) {
        self.gateId = gateId
        self.threadId = threadId
        self.reason = reason
        self.roundNum = roundNum
        self.diffFingerprint = diffFingerprint
        self.verdicts = verdicts
    }
}

public struct OrchInboxDecision: Codable, Equatable, Sendable {
    public var action: String
    public var expectedDiffFingerprint: String
    public var note: String

    enum CodingKeys: String, CodingKey {
        case action
        case expectedDiffFingerprint = "expected_diff_fingerprint"
        case note
    }

    public init(action: String, expectedDiffFingerprint: String, note: String = "") {
        self.action = action
        self.expectedDiffFingerprint = expectedDiffFingerprint
        self.note = note
    }
}

public struct OrchResumeEnvelope: Codable, Equatable, Sendable {
    public var spec: OrchReviewLoopSpec
    public var decision: OrchInboxDecision

    public init(spec: OrchReviewLoopSpec, decision: OrchInboxDecision) {
        self.spec = spec
        self.decision = decision
    }
}

public struct OrchTraceEvent: Codable, Equatable, Sendable {
    public var step: Int
    public var node: String
    public var backend: OrchestrationSDKBackend
    public var detail: String
    public var stateSnapshot: [String: OrchJSONValue]

    enum CodingKeys: String, CodingKey {
        case step, node, backend, detail
        case stateSnapshot = "state_snapshot"
    }

    public init(
        step: Int,
        node: String,
        backend: OrchestrationSDKBackend,
        detail: String,
        stateSnapshot: [String: OrchJSONValue] = [:]
    ) {
        self.step = step
        self.node = node
        self.backend = backend
        self.detail = detail
        self.stateSnapshot = stateSnapshot
    }
}

public struct OrchRunResult: Codable, Equatable, Sendable {
    public var threadId: String
    public var backend: OrchestrationSDKBackend
    public var flow: OrchFlowKind
    public var status: OrchRunStatus
    public var roundsCompleted: Int
    public var diffFingerprint: String
    public var verdicts: [OrchVerdict]
    public var pendingGate: OrchInboxGateRequest?
    public var outputs: [String: OrchJSONValue]
    public var trace: [OrchTraceEvent]

    enum CodingKeys: String, CodingKey {
        case threadId = "thread_id"
        case backend, flow, status
        case roundsCompleted = "rounds_completed"
        case diffFingerprint = "diff_fingerprint"
        case verdicts
        case pendingGate = "pending_gate"
        case outputs, trace
    }
}

public struct OrchCheckpointRow: Codable, Equatable, Sendable {
    public var checkpointId: String?
    public var step: Int?
    public var source: String?
    public var roundNum: Int?
    public var status: String?
    public var diffFingerprint: String?

    enum CodingKeys: String, CodingKey {
        case checkpointId = "checkpoint_id"
        case step, source
        case roundNum = "round_num"
        case status
        case diffFingerprint = "diff_fingerprint"
    }
}

public enum OrchestrationBridgeError: Error, Equatable, LocalizedError, Sendable {
    case invalidInput(String)
    case executableUnavailable(String)
    case processFailed(exitCode: Int32, stderr: String)
    case timedOut(seconds: TimeInterval)
    case invalidResponse(String)
    case identityMismatch(expected: String, actual: String)

    public var errorDescription: String? {
        switch self {
        case .invalidInput(let msg): return "Invalid orchestration input: \(msg)"
        case .executableUnavailable(let path): return "Orchestration runtime not available at \(path)"
        case .processFailed(let code, let err): return "Orchestration runtime exited \(code): \(err)"
        case .timedOut(let sec): return "Orchestration runtime timed out after \(Int(sec))s"
        case .invalidResponse(let msg): return "Malformed orchestration response: \(msg)"
        case .identityMismatch(let exp, let act): return "Orchestration response mismatch (expected \(exp), got \(act))"
        }
    }
}

public struct OrchProcessOutput: Equatable, Sendable {
    public var exitCode: Int32
    public var stdout: Data
    public var stderr: Data

    public init(exitCode: Int32, stdout: Data, stderr: Data = Data()) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

/// Injectable transport so unit tests can verify argv, stdin, timeouts and error handling without spawning processes.
public protocol OrchestrationProcessRunner: Sendable {
    func run(
        executable: String,
        arguments: [String],
        stdinData: Data?,
        timeoutSeconds: TimeInterval
    ) throws -> OrchProcessOutput
}

/// Production local process runner: direct argv, restricted env (strips conflicting ONEROOF_ORCHESTRATION_SDK),
/// concurrent stdout/stderr drain, bounded timeout.
public struct LocalOrchestrationProcessRunner: OrchestrationProcessRunner {
    public init() {}

    public func run(
        executable: String,
        arguments: [String],
        stdinData: Data?,
        timeoutSeconds: TimeInterval
    ) throws -> OrchProcessOutput {
        guard FileManager.default.isExecutableFile(atPath: executable) else {
            throw OrchestrationBridgeError.executableUnavailable(executable)
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments

        // Restricted environment: strip ONEROOF_ORCHESTRATION_SDK so explicit --backend always wins.
        var env = ProcessInfo.processInfo.environment
        env.removeValue(forKey: "ONEROOF_ORCHESTRATION_SDK")
        proc.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        let inPipe = Pipe()
        if stdinData != nil {
            proc.standardInput = inPipe
        }

        try proc.run()

        if let data = stdinData {
            inPipe.fileHandleForWriting.write(data)
            try? inPipe.fileHandleForWriting.close()
        }

        let outBox = DataBox()
        let errBox = DataBox()
        let group = DispatchGroup()

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            outBox.data = outPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            errBox.data = errPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        let done = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in done.signal() }
        if done.wait(timeout: .now() + timeoutSeconds) == .timedOut {
            proc.terminate()
            throw OrchestrationBridgeError.timedOut(seconds: timeoutSeconds)
        }
        group.wait()

        return OrchProcessOutput(exitCode: proc.terminationStatus, stdout: outBox.data, stderr: errBox.data)
    }
}

private final class DataBox: @unchecked Sendable {
    var data = Data()
}

/// Swift sidecar bridge for executing flows through `oneroof-orch` with an explicit SDK backend.
public struct OrchestrationBridge: Sendable {
    public var executablePath: String
    public var checkpointDBPath: String
    public var workspacePath: String
    public var dryRun: Bool
    public var timeoutSeconds: TimeInterval
    private let runner: OrchestrationProcessRunner

    public init(
        executablePath: String,
        checkpointDBPath: String,
        workspacePath: String,
        dryRun: Bool = true,
        timeoutSeconds: TimeInterval = 30,
        runner: OrchestrationProcessRunner = LocalOrchestrationProcessRunner()
    ) {
        self.executablePath = executablePath
        self.checkpointDBPath = checkpointDBPath
        self.workspacePath = workspacePath
        self.dryRun = dryRun
        self.timeoutSeconds = timeoutSeconds
        self.runner = runner
    }

    /// Canonical production SQLite checkpoint path under Application Support.
    public static func defaultCheckpointDBPath() -> String {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.path
            ?? (NSHomeDirectory() + "/Library/Application Support")
        return base + "/One Roof/Orchestration/checkpoints.sqlite"
    }

    /// Canonical thread_id format from the ONR-127 durable run contract.
    public static func makeThreadID(flow: OrchFlowKind, entityID: String, runID: String = UUID().uuidString.lowercased()) -> String {
        "oneroof:v1:\(flow.rawValue):\(entityID):\(runID)"
    }

    public func runReviewLoop(
        _ spec: OrchReviewLoopSpec,
        backend: OrchestrationSDKBackend,
        threadID: String
    ) throws -> OrchRunResult {
        guard (1...5).contains(spec.maxRounds) else {
            throw OrchestrationBridgeError.invalidInput("max_rounds must be between 1 and 5")
        }
        guard !threadID.isEmpty else {
            throw OrchestrationBridgeError.invalidInput("thread_id must not be empty")
        }
        return try invokeRun(spec, flow: .reviewLoop, backend: backend, threadID: threadID)
    }

    public func resumeReviewLoop(
        _ spec: OrchReviewLoopSpec,
        decision: OrchInboxDecision,
        backend: OrchestrationSDKBackend,
        threadID: String
    ) throws -> OrchRunResult {
        guard ["approve", "reject", "fix_again"].contains(decision.action) else {
            throw OrchestrationBridgeError.invalidInput("Unsupported Inbox action: \(decision.action)")
        }
        let envelope = OrchResumeEnvelope(spec: spec, decision: decision)
        let stdin = try JSONEncoder().encode(envelope)
        var args = [
            "resume",
            "--backend", backend.rawValue,
            "--thread-id", threadID,
            "--checkpoint-db", checkpointDBPath,
            "--workspace", workspacePath,
        ]
        if dryRun { args.append("--dry-run") }
        let out = try execute(arguments: args, stdinData: stdin)
        let result = try decodeResult(out)
        try verifyIdentity(result, expectedThreadID: threadID, expectedBackend: backend, expectedFlow: .reviewLoop)
        return result
    }

    public func runObjectivePlan(
        _ spec: OrchObjectivePlanSpec,
        backend: OrchestrationSDKBackend,
        threadID: String
    ) throws -> OrchRunResult {
        guard !spec.steps.isEmpty else {
            throw OrchestrationBridgeError.invalidInput("objective_plan requires at least one step")
        }
        return try invokeRun(spec, flow: .objectivePlan, backend: backend, threadID: threadID)
    }

    public func runFactoryRecipe(
        _ spec: OrchFactoryRecipeSpec,
        backend: OrchestrationSDKBackend,
        threadID: String
    ) throws -> OrchRunResult {
        guard (1...5).contains(spec.maxRounds) else {
            throw OrchestrationBridgeError.invalidInput("max_rounds must be between 1 and 5")
        }
        return try invokeRun(spec, flow: .factoryRecipe, backend: backend, threadID: threadID)
    }

    public func inspectHistory(threadID: String) throws -> [OrchCheckpointRow] {
        guard !threadID.isEmpty else {
            throw OrchestrationBridgeError.invalidInput("thread_id must not be empty")
        }
        let args = [
            "history",
            "--thread-id", threadID,
            "--checkpoint-db", checkpointDBPath,
        ]
        let out = try execute(arguments: args, stdinData: nil)
        do {
            return try JSONDecoder().decode([OrchCheckpointRow].self, from: out)
        } catch {
            throw OrchestrationBridgeError.invalidResponse("Could not decode checkpoint history: \(error.localizedDescription)")
        }
    }

    private func invokeRun<T: Encodable>(
        _ spec: T,
        flow: OrchFlowKind,
        backend: OrchestrationSDKBackend,
        threadID: String
    ) throws -> OrchRunResult {
        let stdin = try JSONEncoder().encode(spec)
        var args = [
            "run",
            "--backend", backend.rawValue,
            "--flow", flow.rawValue,
            "--thread-id", threadID,
            "--checkpoint-db", checkpointDBPath,
            "--workspace", workspacePath,
        ]
        if dryRun { args.append("--dry-run") }
        let out = try execute(arguments: args, stdinData: stdin)
        let result = try decodeResult(out)
        try verifyIdentity(result, expectedThreadID: threadID, expectedBackend: backend, expectedFlow: flow)
        return result
    }

    private func execute(arguments: [String], stdinData: Data?) throws -> Data {
        let result = try runner.run(
            executable: executablePath,
            arguments: arguments,
            stdinData: stdinData,
            timeoutSeconds: timeoutSeconds
        )
        guard result.exitCode == 0 else {
            let errText = String(data: result.stderr, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw OrchestrationBridgeError.processFailed(exitCode: result.exitCode, stderr: String(errText.prefix(400)))
        }
        return result.stdout
    }

    private func decodeResult(_ data: Data) throws -> OrchRunResult {
        do {
            return try JSONDecoder().decode(OrchRunResult.self, from: data)
        } catch {
            throw OrchestrationBridgeError.invalidResponse("Could not decode RunResult: \(error.localizedDescription)")
        }
    }

    private func verifyIdentity(
        _ result: OrchRunResult,
        expectedThreadID: String,
        expectedBackend: OrchestrationSDKBackend,
        expectedFlow: OrchFlowKind
    ) throws {
        if result.threadId != expectedThreadID {
            throw OrchestrationBridgeError.identityMismatch(expected: expectedThreadID, actual: result.threadId)
        }
        if result.backend != expectedBackend {
            throw OrchestrationBridgeError.identityMismatch(expected: expectedBackend.rawValue, actual: result.backend.rawValue)
        }
        if result.flow != expectedFlow {
            throw OrchestrationBridgeError.identityMismatch(expected: expectedFlow.rawValue, actual: result.flow.rawValue)
        }
    }
}
