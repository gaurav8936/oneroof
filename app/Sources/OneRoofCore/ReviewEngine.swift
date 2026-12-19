import Foundation

// ONR-149 · The review loop's decisions on the engine a session runs on (native, OpenAI Agents SDK, LangGraph).
// Swift does the work on screen for every engine (notice a change, launch visible reviewers, read verdicts, type into
// the lead). Native decides in Swift, exactly as before. The two opt-in engines decide in the optional Python runtime
// (`oneroof-orch review-step`), which keeps its own durable record per session thread. Same rules on all three:
// orchestration/libs/oneroof-graphs/src/oneroof_graphs/review_decision/events.py (decide_native is the oracle) and its tests.

/// One decision an engine made for a session, kept on the session (shown to the owner and to QA).
public struct EngineDecision: Codable, Equatable, Sendable {
    public var at: Date
    public var engine: String           // wire value: native | openai_agents | langgraph
    public var event: String            // change | verdicts
    public var decision: String         // start_round | wait | pass | fix | ask_owner | error
    public var reason: String
    public var round: Int?
    public var recorded: Int?           // decisions in the engine's own store for this thread (opt-in engines)

    public init(at: Date = Date(), engine: String, event: String, decision: String, reason: String, round: Int? = nil,
                recorded: Int? = nil) {
        self.at = at; self.engine = engine; self.event = event; self.decision = decision; self.reason = reason
        self.round = round; self.recorded = recorded
    }
}

public struct ReviewChangeEvent: Codable, Equatable, Sendable {
    public var kind = "change"
    public var phase: String
    public var fingerprint: String
    public var lastReviewedFingerprint: String?
    public var roundsThisChange: Int
    public var roundLimit: Int
    public var nextRoundStartsNewChange: Bool

    enum CodingKeys: String, CodingKey {
        case kind, phase, fingerprint
        case lastReviewedFingerprint = "last_reviewed_fingerprint"
        case roundsThisChange = "rounds_this_change"
        case roundLimit = "round_limit"
        case nextRoundStartsNewChange = "next_round_starts_new_change"
    }

    public init(_ o: SessionOrchestration, fingerprint: String) {
        phase = o.reviewPhase.rawValue; self.fingerprint = fingerprint; lastReviewedFingerprint = o.lastReviewedFingerprint
        roundsThisChange = o.roundsThisChange; roundLimit = o.roundLimit; nextRoundStartsNewChange = o.nextRoundStartsNewChange
    }
}

public struct ReviewVerdictsEvent: Codable, Equatable, Sendable {
    public struct Answer: Codable, Equatable, Sendable {
        public var agent: String
        public var verdict: String
        public var summary: String
    }
    public var kind = "verdicts"
    public var round: Int
    public var roundsThisChange: Int
    public var roundLimit: Int
    public var merged: String
    public var fingerprint: String
    public var reviewers: [Answer]

    enum CodingKeys: String, CodingKey {
        case kind, round, merged, fingerprint, reviewers
        case roundsThisChange = "rounds_this_change"
        case roundLimit = "round_limit"
    }

    public init(_ o: SessionOrchestration, merged: ReviewVerdictKind, reviewers: [ReviewerVerdict]) {
        round = max(1, o.currentRound); roundsThisChange = o.roundsThisChange; roundLimit = o.roundLimit
        self.merged = ReviewEngine.wire(merged); fingerprint = o.rounds.last?.diffFingerprint ?? ""
        self.reviewers = reviewers.map { Answer(agent: $0.agent.rawValue, verdict: ReviewEngine.wire($0.verdict), summary: $0.summary) }
    }
}

struct ReviewStepRequest<T: Encodable>: Encodable {
    let session_id: String
    let event: T
}

public struct ReviewStepResult: Codable, Equatable, Sendable {
    public var protocolVersion: Int
    public var engine: String
    public var threadId: String
    public var event: String
    public var decision: String
    public var nextPhase: String
    public var sendFixToLead: Bool
    public var reason: String
    public var decisionsRecorded: Int

    enum CodingKeys: String, CodingKey {
        case engine, event, decision, reason
        case protocolVersion = "protocol"
        case threadId = "thread_id"
        case nextPhase = "next_phase"
        case sendFixToLead = "send_fix_to_lead"
        case decisionsRecorded = "decisions_recorded"
    }
}

/// ONR-197 · the owner's answer to a LangGraph session paused at "Needs decision" (`oneroof-orch review-resume`).
public enum ReviewOwnerAction: String, Codable, Equatable, Sendable {
    case approve
    case anotherRound = "another_round"
    case stop
}

public struct ReviewOwnerAnswer: Codable, Equatable, Sendable {
    public var action: ReviewOwnerAction
    public var note: String
    public init(action: ReviewOwnerAction, note: String = "") { self.action = action; self.note = note }
}

public struct ReviewOwnerResult: Codable, Equatable, Sendable {
    public var protocolVersion: Int
    public var engine: String
    public var threadId: String
    public var action: String
    public var nextPhase: String
    public var sendFixToLead: Bool
    public var reason: String
    public var decisionsRecorded: Int

    enum CodingKeys: String, CodingKey {
        case engine, action, reason
        case protocolVersion = "protocol"
        case threadId = "thread_id"
        case nextPhase = "next_phase"
        case sendFixToLead = "send_fix_to_lead"
        case decisionsRecorded = "decisions_recorded"
    }
}

/// Whether the opt-in engines can run on this Mac, from `oneroof-orch version`.
public struct ReviewEngineRuntimeStatus: Equatable, Sendable {
    public var available: Bool
    public var path: String
    public var detail: String     // "openai-agents 0.27.0 · langgraph 1.3.4" or why it is unavailable

    public init(available: Bool, path: String, detail: String) {
        self.available = available; self.path = path; self.detail = detail
    }
}

public enum ReviewEngine {
    public static let protocolVersion = 1
    /// ONR-167 review R2 #1: posted on the main thread whenever a runtime check finishes, so open views re-read it.
    public static let runtimeChanged = Notification.Name("OneRoofReviewEngineRuntimeChanged")

    public static func wire(_ v: ReviewVerdictKind) -> String {
        switch v {
        case .pass: return "PASS"
        case .findings: return "FINDINGS"
        case .error: return "ERROR"
        case .pending: return "PENDING"
        }
    }

    /// Where the runtime is: $ONEROOF_ORCH_BIN, else the checkout's `orchestration/.venv/bin/oneroof-orch`.
    public static func executablePath(projectsFolder: String, env: [String: String] = ProcessInfo.processInfo.environment) -> String {
        if let p = env["ONEROOF_ORCH_BIN"], !p.isEmpty { return p }
        return (projectsFolder as NSString).appendingPathComponent("labs/oneroof/orchestration/.venv/bin/oneroof-orch")
    }

    /// The engine store (one SQLite file; each engine keeps its own tables and threads).
    public static func checkpointPath() -> String {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.path
            ?? (NSHomeDirectory() + "/Library/Application Support")
        return base + "/One Roof/Orchestration/review-engines.sqlite"
    }

    public static func probe(executable: String, runner: OrchestrationProcessRunner = LocalOrchestrationProcessRunner(),
                             timeout: TimeInterval = 20) -> ReviewEngineRuntimeStatus {
        do {
            let out = try runner.run(executable: executable, arguments: ["version"], stdinData: nil, timeoutSeconds: timeout)
            guard out.exitCode == 0,
                  let j = try? JSONSerialization.jsonObject(with: out.stdout) as? [String: Any],
                  (j["protocol"] as? Int) == protocolVersion else {
                return .init(available: false, path: executable, detail: "the runtime at this path is not a compatible oneroof-orch (protocol \(protocolVersion) needed)")
            }
            let v = j["versions"] as? [String: String] ?? [:]
            return .init(available: true, path: executable,
                         detail: "openai-agents \(v["openai-agents"] ?? "?") · langgraph \(v["langgraph"] ?? "?")")
        } catch {
            return .init(available: false, path: executable, detail: (error as? LocalizedError)?.errorDescription ?? "\(error)")
        }
    }

    /// The engine a new session starts on: the chosen one, or native (with the reason) when its runtime is missing.
    public static func pin(chosen: OrchestrationSDKBackend, runtime: ReviewEngineRuntimeStatus?) -> (engine: OrchestrationSDKBackend, notice: String?) {
        guard chosen.needsRuntime else { return (.native, nil) }
        guard let r = runtime, r.available else {
            return (.native, "\(chosen.shortName) is not available on this Mac (\(runtime?.detail ?? "runtime not checked")); this session runs on One Roof native.")
        }
        return (chosen, nil)
    }

    /// ONR-167 · what New Session says about the engine a session started now will run on (same rule as `pin`).
    /// `runtime` nil = not checked yet (review R1 #2): say it is being checked, never name an engine pinning may replace.
    public static func newSessionLabel(chosen: OrchestrationSDKBackend, runtime: ReviewEngineRuntimeStatus?) -> String {
        guard chosen.needsRuntime else { return "Engine: Native" }
        guard let r = runtime else { return "Engine: checking runtime…" }   // review R2 #2
        return r.available ? "Engine: \(chosen.shortName)" : "Engine: Native (\(chosen.shortName) not available: \(r.detail))"
    }

    /// One decision from an opt-in engine. Throws on a missing runtime, a timeout, an error line or a reply that does
    /// not belong to this engine/event.
    public static func step<E: Encodable>(engine: OrchestrationSDKBackend, sessionId: String, event: E, eventKind: String,
                                          executable: String, checkpoint: String = checkpointPath(),
                                          runner: OrchestrationProcessRunner = LocalOrchestrationProcessRunner(),
                                          timeout: TimeInterval = 60) throws -> ReviewStepResult {
        guard engine.needsRuntime else { throw OrchestrationBridgeError.invalidInput("native decides in the app") }
        let body = try JSONEncoder().encode(ReviewStepRequest(session_id: sessionId, event: event))
        try? FileManager.default.createDirectory(atPath: (checkpoint as NSString).deletingLastPathComponent,
                                                 withIntermediateDirectories: true)
        let out = try runner.run(executable: executable,
                                 arguments: ["review-step", "--engine", engine.rawValue, "--checkpoint-db", checkpoint],
                                 stdinData: body, timeoutSeconds: timeout)
        if let j = try? JSONSerialization.jsonObject(with: out.stdout) as? [String: Any], let err = j["error"] as? String {
            throw OrchestrationBridgeError.processFailed(exitCode: out.exitCode, stderr: err)
        }
        guard out.exitCode == 0 else {
            throw OrchestrationBridgeError.processFailed(exitCode: out.exitCode, stderr: String(decoding: out.stderr.prefix(400), as: UTF8.self))
        }
        let r: ReviewStepResult
        do { r = try JSONDecoder().decode(ReviewStepResult.self, from: out.stdout) } catch {
            throw OrchestrationBridgeError.invalidResponse(String(decoding: out.stdout.prefix(200), as: UTF8.self))
        }
        let thread = threadID(engine: engine, sessionId: sessionId)
        guard r.protocolVersion == protocolVersion, r.engine == engine.rawValue, r.event == eventKind, r.threadId == thread else {
            throw OrchestrationBridgeError.identityMismatch(expected: "\(engine.rawValue)/\(eventKind)/\(thread)",
                                                            actual: "\(r.engine)/\(r.event)/\(r.threadId)")
        }
        // Review R1 #4: the decision, its phase and the delivery flag must agree, and fit the event.
        guard consistent(r, eventKind: eventKind) else {
            throw OrchestrationBridgeError.invalidResponse("inconsistent reply: \(r.decision) → \(r.nextPhase), fix \(r.sendFixToLead)")
        }
        return r
    }

    /// ONR-197 · tells a LangGraph session's paused owner gate what the owner chose. Throws on a missing runtime, a
    /// timeout, an error line (also "no paused owner decision") or a reply that is not for this session and answer.
    public static func resume(engine: OrchestrationSDKBackend, sessionId: String, answer: ReviewOwnerAnswer,
                              executable: String, checkpoint: String = checkpointPath(),
                              runner: OrchestrationProcessRunner = LocalOrchestrationProcessRunner(),
                              timeout: TimeInterval = 60) throws -> ReviewOwnerResult {
        guard engine.pausesForOwner else {
            throw OrchestrationBridgeError.invalidInput("\(engine.rawValue) does not pause for the owner")
        }
        let body = try JSONEncoder().encode(answer)
        let out = try runner.run(executable: executable,
                                 arguments: ["review-resume", "--engine", engine.rawValue, "--session-id", sessionId,
                                             "--checkpoint-db", checkpoint],
                                 stdinData: body, timeoutSeconds: timeout)
        if let j = try? JSONSerialization.jsonObject(with: out.stdout) as? [String: Any], let err = j["error"] as? String {
            throw OrchestrationBridgeError.processFailed(exitCode: out.exitCode, stderr: err)
        }
        guard out.exitCode == 0 else {
            throw OrchestrationBridgeError.processFailed(exitCode: out.exitCode, stderr: String(decoding: out.stderr.prefix(400), as: UTF8.self))
        }
        let r: ReviewOwnerResult
        do { r = try JSONDecoder().decode(ReviewOwnerResult.self, from: out.stdout) } catch {
            throw OrchestrationBridgeError.invalidResponse(String(decoding: out.stdout.prefix(200), as: UTF8.self))
        }
        let thread = threadID(engine: engine, sessionId: sessionId)
        guard r.protocolVersion == protocolVersion, r.engine == engine.rawValue, r.threadId == thread,
              r.action == answer.action.rawValue else {
            throw OrchestrationBridgeError.identityMismatch(expected: "\(engine.rawValue)/\(answer.action.rawValue)/\(thread)",
                                                            actual: "\(r.engine)/\(r.action)/\(r.threadId)")
        }
        return r
    }

    /// ONR-197 · the owner's buttons at "Needs decision" that are an answer to the engine's question.
    public enum OwnerButton: Equatable, Sendable { case sendFindingsToCoder, stop }

    /// The answer a button press sends, or nil when there is nothing to answer: the session isn't on an engine that
    /// pauses for the owner, or isn't waiting at "Needs decision".
    public static func ownerAnswer(for button: OwnerButton, _ o: SessionOrchestration) -> ReviewOwnerAction? {
        guard o.adversarialReviewEnabled, o.pinnedEngine.pausesForOwner, o.reviewPhase == .needsDecision else { return nil }
        switch button {
        case .sendFindingsToCoder: return .anotherRound
        case .stop: return .stop
        }
    }

    /// "Nothing is paused" from `review-resume`: the pause was already dropped by a newer event, or it predates ONR-196.
    public static func isNothingPaused(_ error: Error) -> Bool {
        if case OrchestrationBridgeError.processFailed(_, let stderr) = error { return stderr.contains("no paused owner decision") }
        return false
    }

    /// The engine thread for a session (oneroof_graphs.review_decision.events `thread_id_for`).
    public static func threadID(engine: OrchestrationSDKBackend, sessionId: String) -> String {
        "oneroof:v1:review_loop:\(sessionId):\(engine.rawValue)"
    }

    /// Each decision's only valid phase and delivery flag, per event.
    public static func consistent(_ r: ReviewStepResult, eventKind: String) -> Bool {
        let table: [String: (event: String, phase: String, fix: Bool)] = [
            "start_round": ("change", "reviewing", false), "wait": ("change", "unchanged", false),
            "pass": ("verdicts", "passed", false), "fix": ("verdicts", "fixing", true), "ask_owner": ("verdicts", "needsDecision", false),
        ]
        guard let row = table[r.decision] else { return false }
        return row.event == eventKind && row.phase == r.nextPhase && row.fix == r.sendFixToLead
    }

    /// Review R1 #4: a verdict decision must fit the merged verdict (pass only on PASS, fix only on FINDINGS).
    public static func fits(decision: String, merged: ReviewVerdictKind) -> Bool {
        switch decision {
        case "pass": return merged == .pass
        case "fix": return merged == .findings
        case "ask_owner": return merged != .pass
        default: return false
        }
    }

    /// Review R2 #5: a verdict decision must also respect the round budget: the phase it leads to is the phase the
    /// session's rules allow for this verdict now (a "fix" at the round limit is refused: the owner decides).
    public static func withinBudget(decision: String, merged: ReviewVerdictKind, _ o: SessionOrchestration) -> Bool {
        guard let p = phase(for: decision) else { return false }
        return p == o.phaseAfter(merged)
    }

    /// Review R2 #7: the notice a runtime failure leaves (cleared once the engine decides again).
    public static let failureNoticeMarker = "could not decide ("

    /// Review R1 #2: an engine's verdict answer applies only to the round it was asked about, still waiting on it.
    public static func canApplyVerdicts(_ o: SessionOrchestration?, engine: OrchestrationSDKBackend, round: Int, fingerprint: String) -> Bool {
        guard let o, o.adversarialReviewEnabled, o.pinnedEngine == engine, o.reviewPhase == .reviewing,
              o.currentRound == round, let last = o.rounds.last, last.finishedAt == nil,
              last.diffFingerprint == fingerprint else { return false }
        return true
    }

    /// Review R1 #3: a "start_round" answer starts a round only if nothing moved since it was asked.
    public static func canStartFromChange(_ o: SessionOrchestration?, engine: OrchestrationSDKBackend, askedPhase: ReviewLoopPhase,
                                          askedRound: Int, fingerprint: String, leadReady: Bool) -> Bool {
        guard let o, leadReady, o.adversarialReviewEnabled, o.pinnedEngine == engine, o.reviewPhase == askedPhase,
              o.reviewPhase != .paused, o.reviewPhase != .reviewing, o.currentRound == askedRound,
              o.canStartReviewRound, o.lastReviewedFingerprint != fingerprint else { return false }
        return true
    }

    /// Review R1 #1: a round whose reviewers have all answered but which no decision settled (the engine failed, or
    /// the app restarted while it was deciding) is decided again.
    public static func needsVerdictDecision(_ o: SessionOrchestration) -> Bool {
        guard o.pinnedEngine.needsRuntime, o.reviewPhase == .reviewing, let last = o.rounds.last, last.finishedAt == nil else { return false }
        let parts = o.activeReviewers
        return !parts.isEmpty && !parts.contains { $0.verdict == .pending }
    }

    /// The phase an opt-in engine's verdict decision leads to (same mapping as SessionOrchestration.phaseAfter).
    public static func phase(for decision: String) -> ReviewLoopPhase? {
        switch decision {
        case "pass": return .passed
        case "fix": return .fixing
        case "ask_owner": return .needsDecision
        default: return nil
        }
    }
}
