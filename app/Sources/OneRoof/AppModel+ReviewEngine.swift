import Foundation
import OneRoofCore

/// ONR-149 · The review loop on the engine each session is pinned to (native · OpenAI Agents SDK · LangGraph).
/// Native decides in Swift as before. The opt-in engines are asked through `oneroof-orch review-step` off the main
/// thread, one request per session at a time; an answer is applied only if the session is still where it was when the
/// engine was asked (review R1 #2/#3). A runtime failure pauses that session's review with a notice; it never silently
/// switches engine.
extension AppModel {

    /// The last `oneroof-orch version` probe (its `path` says which executable it was for).
    static var engineRuntime: ReviewEngineRuntimeStatus?
    /// Callers waiting on a probe, by the executable they asked about (review R2 #4).
    private static var engineProbeWaiters: [(path: String, done: (ReviewEngineRuntimeStatus) -> Void)] = []
    private static var engineProbing: String?
    /// The change last put to an opt-in engine per session ("fingerprint|phase|rounds"), so a 3 s tick never asks twice.
    static var engineAskedChange: [String: String] = [:]
    /// Sessions with an engine request out (change or verdicts): one at a time per session.
    static var engineInFlight = Set<String>()
    /// Back-compat name used by the review poll.
    static var engineVerdictInFlight: Set<String> { engineInFlight }

    var engineExecutable: String { ReviewEngine.executablePath(projectsFolder: settings.projectsFolder) }

    /// The probe result for the current executable, if any (review R1 #5: results are tied to their path).
    var engineRuntimeNow: ReviewEngineRuntimeStatus? {
        guard let r = Self.engineRuntime, r.path == engineExecutable else { return nil }
        return r
    }

    /// Probe the runtime off the main thread. Called from Settings and when an opt-in engine is pinned, never at
    /// launch (review R1 #6: a native-only Mac never runs Python). Every caller's completion runs (review R1 #5).
    func refreshEngineRuntime(_ done: ((ReviewEngineRuntimeStatus) -> Void)? = nil) {
        probeEngineRuntime(at: engineExecutable, done)
    }

    private func probeEngineRuntime(at exe: String, _ done: ((ReviewEngineRuntimeStatus) -> Void)?) {
        if let done { Self.engineProbeWaiters.append((exe, done)) }
        guard Self.engineProbing == nil else { return }   // the running probe's end starts the next one if needed
        Self.engineProbing = exe
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let status = ReviewEngine.probe(executable: exe)
            DispatchQueue.main.async {
                Self.engineRuntime = status
                Self.engineProbing = nil
                NotificationCenter.default.post(name: ReviewEngine.runtimeChanged, object: nil)   // ONR-167
                let mine = Self.engineProbeWaiters.filter { $0.path == exe }
                Self.engineProbeWaiters.removeAll { $0.path == exe }
                NSLog("One Roof: orchestration runtime \(status.available ? "available" : "unavailable"): \(status.detail) (ONR-149)")
                mine.forEach { $0.done(status) }
                // Review R3 #1: someone asked about another path meanwhile: probe the path that waiter asked about.
                if let next = Self.engineProbeWaiters.first?.path { self?.probeEngineRuntime(at: next, nil) }
            }
        }
    }

    /// Pins a new session's engine from Settings. Native needs nothing. An opt-in engine needs a runtime that passed
    /// its compatibility check for this executable (review R2 #3); when none has run yet it runs now (a few seconds,
    /// once per app run), and a missing or incompatible runtime starts the session on native with a notice.
    func pinEngine(_ o: inout SessionOrchestration) {
        let chosen = settings.orchestrationSDK
        let pinned = ReviewEngine.pin(chosen: chosen, runtime: engineRuntimeForPin(chosen))
        o.engine = pinned.engine.rawValue
        o.engineNotice = pinned.notice
    }

    /// ONR-153 review R8 · the runtime status `pinEngine` decides with (nil for native, which needs none); shared with the
    /// phone's Crew launch so both paths pin the same way.
    func engineRuntimeForPin(_ chosen: OrchestrationSDKBackend) -> ReviewEngineRuntimeStatus? {
        guard chosen.needsRuntime else { return nil }
        if let known = engineRuntimeNow { return known }
        let status = ReviewEngine.probe(executable: engineExecutable, timeout: 15)
        Self.engineRuntime = status
        NotificationCenter.default.post(name: ReviewEngine.runtimeChanged, object: nil)   // ONR-167
        return status
    }

    /// Records a decision on the session (all engines). Saves from a fresh copy.
    func recordEngineDecision(_ item: BoardItem, _ d: EngineDecision) {
        guard let fresh = self.item(item.id) else { return }
        update(fresh) { s in
            s.orchestration?.record(d)
            // Review R2 #7: the engine decides again, so its "paused" notice is over (a native-fallback notice stays).
            if d.decision != "error", s.orchestration?.engineNotice?.contains(ReviewEngine.failureNoticeMarker) == true {
                s.orchestration?.engineNotice = nil
            }
        }
    }

    /// Review R2 #1/#2: changes an engine said to start, by session. The 3 s tick starts the round only if the diff it
    /// sees now is still that change and the session can start a round; otherwise the engine is asked again.
    static var engineApprovedStart: [String: String] = [:]

    /// True when this tick should start the round the engine approved for `fingerprint`.
    func takeApprovedStart(_ item: BoardItem, _ o: SessionOrchestration, fingerprint: String) -> Bool {
        guard let approved = Self.engineApprovedStart[item.id] else { return false }
        Self.engineApprovedStart[item.id] = nil
        guard approved == fingerprint else {
            Self.engineAskedChange[item.id] = nil   // the diff moved on: ask about the one there now
            return false
        }
        // Review R3 #2: the lead must still be at its prompt with nothing queued or being typed in.
        let lead = self.item(item.id) ?? item
        let ready = lead.session.openingSent && lead.session.pendingMessages.isEmpty && lead.status == .done
            && !Self.pendingDeliveryInFlight.contains(item.id)
        guard ready else { Self.engineApprovedStart[item.id] = approved; return false }   // keep it for the next tick
        let ok = ReviewEngine.canStartFromChange(o, engine: o.pinnedEngine, askedPhase: o.reviewPhase, askedRound: o.currentRound,
                                                 fingerprint: fingerprint, leadReady: ready)
        if !ok { Self.engineAskedChange[item.id] = nil }
        return ok
    }

    /// ONR-149 · an opt-in engine decides whether this change starts a round. `start` runs on the main thread, only if
    /// the session is still where it was when the engine was asked.
    func askEngineAboutChange(_ item: BoardItem, _ orch: SessionOrchestration, fingerprint: String) {
        let engine = orch.pinnedEngine, sid = item.id
        guard !Self.engineInFlight.contains(sid) else { return }
        let key = "\(fingerprint)|\(orch.reviewPhase.rawValue)|\(orch.roundsThisChange)"
        guard Self.engineAskedChange[sid] != key else { return }
        Self.engineAskedChange[sid] = key
        Self.engineInFlight.insert(sid)
        let event = ReviewChangeEvent(orch, fingerprint: fingerprint)
        let askedPhase = orch.reviewPhase, askedRound = orch.currentRound
        let exe = engineExecutable
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = Result { try ReviewEngine.step(engine: engine, sessionId: sid, event: event, eventKind: "change", executable: exe) }
            DispatchQueue.main.async {
                Self.engineInFlight.remove(sid)
                guard let self, let fresh = self.item(sid) else { return }
                // Review R1 #2/#3: Pause, Stop, a newer change or a started round since the question: drop the answer.
                let moved = !(fresh.session.orchestration.map { $0.adversarialReviewEnabled && $0.pinnedEngine == engine
                    && $0.reviewPhase == askedPhase && $0.currentRound == askedRound } ?? false)
                switch result {
                case .success(let r):
                    if moved {
                        Self.engineAskedChange[sid] = nil
                        NSLog("One Roof: \(fresh.session.name) · \(engine.shortName) answer dropped: the session moved on (ONR-149)")
                        return
                    }
                    self.recordEngineDecision(fresh, EngineDecision(engine: engine.rawValue, event: "change", decision: r.decision,
                                                                     reason: r.reason, round: askedRound + (r.decision == "start_round" ? 1 : 0),
                                                                     recorded: r.decisionsRecorded))
                    // Review R2 #1/#2: approve, never start from here: the next tick re-checks the live diff and starts it.
                    if r.decision == "start_round" { Self.engineApprovedStart[sid] = fingerprint }
                case .failure(let e):
                    if moved { Self.engineAskedChange[sid] = nil; return }
                    self.engineFailed(fresh, engine: engine, event: "change", error: e)
                }
            }
        }
    }

    /// ONR-149 · an opt-in engine decides what the round's verdicts lead to; `apply(phase, sendFix)` runs on main, only
    /// for the round it was asked about, still waiting (review R1 #2).
    func askEngineAboutVerdicts(_ item: BoardItem, _ orch: SessionOrchestration, merged: ReviewVerdictKind, parts: [ReviewerVerdict],
                                apply: @escaping (ReviewLoopPhase, Bool) -> Void) {
        let engine = orch.pinnedEngine, sid = item.id
        guard !Self.engineInFlight.contains(sid) else { return }
        Self.engineInFlight.insert(sid)
        let event = ReviewVerdictsEvent(orch, merged: merged, reviewers: parts)
        let round = orch.currentRound, fp = orch.rounds.last?.diffFingerprint ?? ""
        let exe = engineExecutable
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = Result { try ReviewEngine.step(engine: engine, sessionId: sid, event: event, eventKind: "verdicts", executable: exe) }
            DispatchQueue.main.async {
                Self.engineInFlight.remove(sid)
                guard let self, let fresh = self.item(sid) else { return }
                guard ReviewEngine.canApplyVerdicts(fresh.session.orchestration, engine: engine, round: round, fingerprint: fp) else {
                    NSLog("One Roof: \(fresh.session.name) · \(engine.shortName) verdict answer dropped: paused, stopped or another round (ONR-149)")
                    return
                }
                switch result {
                case .success(let r):
                    guard ReviewEngine.fits(decision: r.decision, merged: merged),
                          ReviewEngine.withinBudget(decision: r.decision, merged: merged, orch),
                          let phase = ReviewEngine.phase(for: r.decision), r.sendFixToLead == (phase == .fixing) else {
                        self.engineFailed(fresh, engine: engine, event: "verdicts",
                                          error: OrchestrationBridgeError.invalidResponse("\(r.decision) does not fit \(ReviewEngine.wire(merged)) in round \(orch.roundsThisChange) of \(orch.roundLimit)"))
                        return
                    }
                    self.recordEngineDecision(fresh, EngineDecision(engine: engine.rawValue, event: "verdicts", decision: r.decision,
                                                                     reason: r.reason, round: round, recorded: r.decisionsRecorded))
                    apply(phase, r.sendFixToLead)
                case .failure(let e):
                    self.engineFailed(fresh, engine: engine, event: "verdicts", error: e)
                }
            }
        }
    }

    /// ONR-197 · the owner acted on a session waiting at "Needs decision": a LangGraph session's graph is paused at its
    /// owner gate, so send it the owner's answer. Off the main thread, after any engine call already out for this session
    /// (one at a time per session), and it never blocks or undoes the owner's action. A failure is logged and recorded,
    /// never a pause of the review; "nothing paused" (a newer change already moved the graph on) is only logged.
    func tellEngineOwnerDecided(_ item: BoardItem, _ orch: SessionOrchestration, button: ReviewEngine.OwnerButton, attempt: Int = 0) {
        let engine = orch.pinnedEngine, sid = item.id
        guard let action = ReviewEngine.ownerAnswer(for: button, orch) else { return }
        if Self.engineInFlight.contains(sid) {
            guard attempt < Self.ownerAnswerRetries else {
                NSLog("One Roof: \(item.session.name) · \(engine.shortName) owner answer not sent: the engine stayed busy (ONR-197)")
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.tellEngineOwnerDecided(item, orch, button: button, attempt: attempt + 1)
            }
            return
        }
        Self.engineInFlight.insert(sid)
        let round = orch.currentRound, exe = engineExecutable
        let answer = ReviewOwnerAnswer(action: action, note: "from the One Roof app")
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = Result { try ReviewEngine.resume(engine: engine, sessionId: sid, answer: answer, executable: exe) }
            DispatchQueue.main.async {
                Self.engineInFlight.remove(sid)
                guard let self, let fresh = self.item(sid) else { return }
                switch result {
                case .success(let r):
                    self.recordEngineDecision(fresh, EngineDecision(engine: engine.rawValue, event: "owner", decision: r.action,
                                                                     reason: r.reason, round: round, recorded: r.decisionsRecorded))
                case .failure(let e) where ReviewEngine.isNothingPaused(e):
                    NSLog("One Roof: \(fresh.session.name) · \(engine.shortName) had no paused owner decision to answer (ONR-197)")
                case .failure(let e):
                    let why = (e as? LocalizedError)?.errorDescription ?? "\(e)"
                    NSLog("One Roof: \(fresh.session.name) · \(engine.shortName) could not take the owner's answer: \(why) (ONR-197)")
                    self.recordEngineDecision(fresh, EngineDecision(engine: engine.rawValue, event: "owner", decision: "error",
                                                                     reason: "owner's \(action.rawValue) not recorded: \(why.prefix(200))",
                                                                     round: round))
                }
            }
        }
    }

    /// How many 1 s waits an owner answer allows for an engine call already out on the same session.
    static let ownerAnswerRetries = 30

    /// The runtime failed: pause this session's review with the reason (never switch engine silently). On Resume the
    /// round is decided again (review R1 #1).
    private func engineFailed(_ item: BoardItem, engine: OrchestrationSDKBackend, event: String, error: Error) {
        let why = (error as? LocalizedError)?.errorDescription ?? "\(error)"
        NSLog("One Roof: \(item.session.name) · \(engine.shortName) failed on \(event): \(why) (ONR-149)")
        Self.engineAskedChange[item.id] = nil
        guard let fresh = self.item(item.id) else { return }
        update(fresh) { s in
            guard var o = s.orchestration else { return }
            o.record(EngineDecision(engine: engine.rawValue, event: event, decision: "error", reason: String(why.prefix(300)),
                                    round: o.currentRound))
            o.engineNotice = "\(engine.shortName) could not decide (\(why.prefix(160))). The review is paused: fix the runtime and press Resume, or start a new session on One Roof native."
            o.reviewPhase = .paused
            s.orchestration = o
        }
    }
}
