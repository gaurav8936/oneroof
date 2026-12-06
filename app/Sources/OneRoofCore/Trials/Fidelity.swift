import Foundation

// LAB-2723 · Trials T5e · Fidelity per mocked slot (design 08_trials § 5.8; Q4, provisional: never a gate). How much an
// all-mock green means, slot by slot, without inventing a score: the share of the slot's calls in a stored run that were
// answered by a recording matched on its CONTENT, from a recording no older than the agent's pin.
//
//   high   answered by a content-keyed recording (a `key` hash of the input) that is current for the pin
//   low    answered by a request-keyed recording (found by the request or case id, not by what was asked), or by a
//          recording older than the pin
//   zero   a template fallback (the role's fixed text) or no recording at all
//
// Fidelity = high ÷ calls, shown with n. Fault stories are left out: a hidden or timed-out recording there is the point
// of the story. Nothing reads this to pass, fail or hold anything.

public struct SlotFidelity: Equatable, Sendable, Identifiable {
    public var id: String { agent }
    public var agent: String
    public var model: String?
    public var pin: String?
    /// Blocks the slot plays (`docket-change-to-action/interpreter`).
    public var plays: [String]
    public var calls: Int
    public var high: Int
    public var low: Int
    public var zero: Int
    /// Recordings made by a different model than the slot's (a stub or a template): said, not scored.
    public var recordedFrom: [String]
    /// Why the low and zero calls are low or zero, one line each (deduplicated).
    public var notes: [String]

    public var share: Double? { calls == 0 ? nil : Double(high) / Double(calls) }
    public var rate: Rate { Rate(high, calls) }
    /// high (≥ 0.9) · mixed (≥ 0.5) · low · no calls.
    public var level: String {
        guard let s = share else { return "no calls" }
        return s >= 0.9 ? "high" : s >= 0.5 ? "mixed" : "low"
    }
    /// `3/3 high`, `1 of 2 mixed`, `no calls`.
    public var text: String { calls == 0 ? "no calls" : "\(high)/\(calls) \(level)" }
}

public struct FidelityReport: Equatable, Sendable {
    public var run: Int
    public var slots: [SlotFidelity]
    public func slot(_ agent: String) -> SlotFidelity? { slots.first { $0.agent == agent } }
    public static let caption = "Fidelity: the share of a mocked slot's calls answered by a content-keyed recording no older than its pin. Request-keyed answers count low, template fallbacks zero. Never a gate."
}

public enum Fidelity {
    public enum Call: String, Sendable { case high, low, zero }

    /// A pin read as a date (`20251001`), when it is one.
    static func pinDate(_ pin: String?) -> String? {
        guard let p = pin, p.count == 8, p.allSatisfy(\.isNumber) else { return nil }
        return "\(p.prefix(4))-\(p.dropFirst(4).prefix(2))-\(p.suffix(2))"
    }

    /// A recording is current for the pin when it was made with that version, or (a dated pin) on or after its date.
    public static func current(_ recordedFrom: JSONValue?, pin: String?) -> Bool {
        guard let pin else { return true }
        guard let rf = recordedFrom, rf != .null else { return false }
        if rf["version"]?.string == pin { return true }
        if let pd = pinDate(pin), let d = rf["date"]?.string, d.count >= 10 { return String(d.prefix(10)) >= pd }
        return false
    }

    /// A recording is request-keyed when it has no content key, or its `input_ref` names only the request or case.
    public static func requestKeyed(_ r: Recording) -> Bool {
        if r.key == nil || r.key?.isEmpty == true { return true }
        if let o = r.inputRefValue?.object {
            let content = Set(o.keys).subtracting(["request", "case", "case_id", "request_id"])
            if content.isEmpty { return true }
        }
        if let s = r.inputRef, s.hasPrefix("cases/") || s.hasPrefix("requests/") { return r.key == nil }
        return false
    }

    /// How one model step was answered. `recordings` are the slot's own lines.
    public static func classify(step st: JSONValue, recordings: [Recording], pin: String?) -> (Call, String?) {
        let mode = st["mode"]?.string ?? ""
        let decided = st["decided_by"]?.string ?? ""
        if decided.hasPrefix("template") { return (.zero, "a template fallback answered (no recording)") }
        if mode == "no recording" || decided == "no recording" { return (.zero, "no recording for the input") }
        guard mode == "mock" else { return (.zero, "answered by \(mode.isEmpty ? "nothing" : mode), not a recording") }
        let rf = st["recorded_from"]
        // The recording that answered: the slot's lines made by the same lab run, with the same output when it can tell.
        var cands = recordings.filter { $0.recordedFrom == rf }
        if let out = st["output"], out != .null, case .object(let o) = out, !o.isEmpty {
            let same = cands.filter { r in o.allSatisfy { k, v in r.output[k] == nil || r.output[k] == v } }
            if !same.isEmpty { cands = same }
        }
        if cands.isEmpty { return (.low, "no recording on file matches what answered (request-keyed or since removed)") }
        if cands.allSatisfy(requestKeyed) { return (.low, "a request-keyed recording answered (found by the request, not the content)") }
        if !current(rf, pin: pin) {
            return (.low, "recorded \(rf?["date"]?.string ?? "undated") with \(rf?["version"]?.string ?? "an unknown version"), older than the pin \(pin ?? "")")
        }
        return (.high, nil)
    }

    /// Fidelity of every mocked slot in a stored run: the rig's model slots (with their pins), then any other agent a
    /// model step played.
    public static func build(run: StoredRun, project: SystemProject, rig: Rig? = nil, scenarios: [Scenario] = []) -> FidelityReport {
        let files = Dictionary(scenarios.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let recordings = Recordings(project: project)
        let slots = (rig ?? Rig.load(project))?.places.modelSlots ?? []
        var order: [String] = slots.map(\.agent)
        var steps: [String: [JSONValue]] = [:]
        for s in run.scenarios where s.result != "skipped" && !Efficacy.isFaultStory(s, file: files[s.id]) {
            guard let e = s.evidence?.evidence else { continue }
            let modelSteps = e.caseSteps.filter { I5NothingInvented.modelBy.contains($0["by"]?.string ?? "") || ["mock", "no recording"].contains($0["mode"]?.string ?? "") }
            for st in modelSteps {
                let agent = st["agent"]?.string ?? st["role"]?.string ?? "?"
                if !order.contains(agent) { order.append(agent) }
                steps[agent, default: []].append(st)
            }
            // The intake's refinement (a small model, only on near misses when switched on).
            for st in e.intakeSteps where st["block_id"]?.string == "intake.refinement" && ["mock", "no recording"].contains(st["mode"]?.string ?? "") {
                steps["intent-refiner", default: []].append(st)
            }
        }
        var out: [SlotFidelity] = []
        for agent in order {
            let slot = slots.first { $0.agent == agent }
            let mine = recordings.byRole[agent] ?? []
            var f = SlotFidelity(agent: agent, model: slot?.model, pin: slot?.pin, plays: slot?.plays ?? [], calls: 0, high: 0, low: 0, zero: 0, recordedFrom: [], notes: [])
            for st in steps[agent] ?? [] {
                let (c, why) = classify(step: st, recordings: mine, pin: slot?.pin)
                f.calls += 1
                switch c { case .high: f.high += 1; case .low: f.low += 1; case .zero: f.zero += 1 }
                if let why, !f.notes.contains(why) { f.notes.append(why) }
                if c != .zero, let m = st["recorded_from"]?["model"]?.string, let want = slot?.model, m != want {
                    let line = "recorded from \(m), not \(want)"
                    if !f.recordedFrom.contains(line) { f.recordedFrom.append(line) }
                }
            }
            out.append(f)
        }
        return FidelityReport(run: run.number, slots: out)
    }
}
