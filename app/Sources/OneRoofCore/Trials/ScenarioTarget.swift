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
    /// `POST /intake`. `sample` names the sample request this body came from. Since LAB-2646 the emulator target does
    /// not tag the case with it: recordings answer by content (the warrant writer by its docket pair), so a sample and a
    /// scenario's own words about the same docket get the same answer. A connected target may still use it.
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
    /// LAB-2574: what the target's stand-ins recorded for the case (Trials T0i); nil when it has none to show (a
    /// connected runtime writes to real systems, so `writes` probes are not checkable there).
    func standInWrites(case id: String) -> [StandInWrite]?
    /// LAB-2574: `GET /control`, for the rules' context (null when the target does not say).
    func control() -> JSONValue
}

public final class EmulatorTarget: ScenarioTarget {
    public let engine: EmulatorEngine
    public var kind: TargetKind { .emulator }

    /// A fresh engine on the project, in memory only, on a virtual clock (Trials T0h): people's time costs no wall time.
    /// Trials T2a: the rig's clock sets where that time starts and the date parts read as today (`trials/rig.yaml`).
    public init(project: SystemProject) {
        engine = EmulatorEngine(project: project, stateDir: nil)
        let rig = Rig.load(project)
        engine.clock = VirtualClock(start: rig?.clock.startDate ?? VirtualClock.epoch)
        engine.today = rig?.clock.todayDate
    }

    func call(_ method: String, _ path: String, _ body: JSONValue? = nil) throws -> JSONValue {
        let r = engine.handle(method: method, path: path, body: body)
        let v = r.json ?? .null
        guard r.status < 400 else { throw ScenarioTargetError(status: r.status, message: v["detail"]?.string ?? "\(method) \(path) failed") }
        return v
    }

    public func setControl(_ c: JSONValue) throws { _ = try call("PUT", "/control", c) }

    public func intake(_ request: JSONValue, sample: String?) throws -> JSONValue {
        try call("POST", "/intake", request)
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
    public func standInWrites(case id: String) -> [StandInWrite]? { engine.standInWrites(case: id) }
    public func control() -> JSONValue { engine.call("GET", "/control") }
}
