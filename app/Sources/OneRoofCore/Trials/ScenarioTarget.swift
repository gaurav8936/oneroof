import Foundation

// LAB-2541 · SCN-H0b · Where a scenario runs (§ 22.4, § 22.13). H0 has the emulator target only: a fresh in-process
// EmulatorEngine per scenario with `stateDir: nil` (D51), so no scenario sees another's cases, `seen` hashes or slots,
// nothing is written to disk, and the person's own emulator (its state file under emulator-state/) is never touched.
// The connected target (SystemClient against staging or a customer VM) comes with smoke (H8).

public struct ScenarioTargetError: Error, LocalizedError, Equatable {
    public var status: Int
    public var message: String
    public init(status: Int, message: String) { self.status = status; self.message = message }
    public var errorDescription: String? { "\(status): \(message)" }
}

public protocol ScenarioTarget: AnyObject {
    var kind: TargetKind { get }
    func setControl(_ c: JSONValue) throws
    /// `POST /intake`. `sample` names the sample request this body came from (the emulator tags the case with it, as
    /// its own seed does, so a recording keyed by request answers).
    func intake(_ request: JSONValue, sample: String?) throws -> JSONValue
    func run(case id: String) throws -> JSONValue
    func caseValue(_ id: String) throws -> JSONValue
    func trace(case id: String) throws -> JSONValue
    /// `POST /cases/{id}/decision`: a scripted person answers the gate the case waits at (H1).
    func decide(case id: String, _ a: ScriptedAnswer) throws -> JSONValue
    /// A run's faults (mock and mixed on the emulator only, D59). A target that cannot take faults throws.
    func setFaults(_ plan: FaultPlan?) throws
    /// Trials T0h: let `seconds` pass for the people (the virtual clock); gate timeouts that fall due fire.
    func advanceClock(by seconds: Double) throws
    /// Trials T0h: seconds until the gate the case waits at times out; nil when it waits for ever (or nowhere).
    func timeoutLeft(case id: String) throws -> Double?
}

public final class EmulatorTarget: ScenarioTarget {
    public let engine: EmulatorEngine
    public var kind: TargetKind { .emulator }

    /// A fresh engine on the project, in memory only, on a virtual clock (Trials T0h): people's time costs no wall time.
    public init(project: SystemProject) {
        engine = EmulatorEngine(project: project, stateDir: nil)
        engine.clock = VirtualClock()
    }

    func call(_ method: String, _ path: String, _ body: JSONValue? = nil) throws -> JSONValue {
        let r = engine.handle(method: method, path: path, body: body)
        let v = r.json ?? .null
        guard r.status < 400 else { throw ScenarioTargetError(status: r.status, message: v["detail"]?.string ?? "\(method) \(path) failed") }
        return v
    }

    public func setControl(_ c: JSONValue) throws { _ = try call("PUT", "/control", c) }

    public func intake(_ request: JSONValue, sample: String?) throws -> JSONValue {
        let a = try call("POST", "/intake", request)
        if let sample, let cid = a["case_id"]?.string { engine.tagRequest(cid, sample) }
        return a
    }

    public func run(case id: String) throws -> JSONValue { try call("POST", "/cases/\(id)/run") }
    public func caseValue(_ id: String) throws -> JSONValue { try call("GET", "/cases/\(id)") }
    public func trace(case id: String) throws -> JSONValue { try call("GET", "/emulator/trace/\(id)") }

    public func decide(case id: String, _ a: ScriptedAnswer) throws -> JSONValue {
        var body: [String: JSONValue] = ["decision": .string(a.answer), "reviewer": .string(a.who), "note": .string(a.note ?? "")]
        if let c = a.corrections { body["corrections"] = c }
        return try call("POST", "/cases/\(id)/decision", .object(body))
    }

    public func setFaults(_ plan: FaultPlan?) throws { engine.setFaults(plan) }
    public func advanceClock(by seconds: Double) throws { engine.advanceClock(by: seconds) }
    public func timeoutLeft(case id: String) throws -> Double? { engine.timeoutLeft(case: id) }
}
