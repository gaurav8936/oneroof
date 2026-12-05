import Foundation

// LAB-2549 · SCN-H1f · Faults (design reference § 22.8): a scenario breaks something on purpose to prove the system fails
// safe. Faults run on the emulator in mock and mixed mode only (D59), never on a connected target. A model-role fault is
// answered by a run-only `Slot.Kind.fault` that the engine consults before the role's own slot or recording; code-part
// faults (a hidden register record, a write that fails, a slow step) go through the same `FaultPlan`. The plan lives only
// in the engine's memory: it is never saved with the emulator's state, never offered by `PUT /emulator/slots`, and never
// part of a package.
//
//   - {at: matcher, kind: timeout, after_s: 30}           the role's answer times out
//   - {at: matcher, kind: error, message: "503"}          the role answers with an error
//   - {at: interpreter, kind: malformed, text: "…"}       the role answers text that is not its output shape
//   - {at: fast_reader, kind: empty}                      the role answers {}
//   - {at: matcher, kind: missing_recording}              the role's recordings are hidden for this run
//   - {at: router, kind: slow, ms: 200000}                the block takes that much longer
//   - {kind: register_miss, file: reviewers, id: rev-…}   a register record is hidden (`at` may name the file)
//   - {at: committer, kind: write_fails, times: 1}        the first write(s) to the outbox fail

public struct Fault: Equatable, Sendable {
    public enum Kind: String, Sendable, CaseIterable {
        case timeout, error, malformed, empty
        case missingRecording = "missing_recording", slow, registerMiss = "register_miss", writeFails = "write_fails"

        /// Kinds a model role's fault slot answers.
        public var onModelRole: Bool { [.timeout, .error, .malformed, .empty, .missingRecording].contains(self) }
    }

    public var kind: Kind
    /// The block (stage id), role or agent it hits; for `register_miss`, optionally the register file.
    public var at: String?
    public var afterS: Double?
    public var message: String?
    public var text: String?
    public var ms: Int?
    /// register_miss: the register file (`reviewers`, `obligations`, `rules`) and the record's id.
    public var file: String?
    public var id: String?
    /// write_fails: how many writes fail before one succeeds (default 1).
    public var times: Int?

    public init(kind: Kind, at: String? = nil, afterS: Double? = nil, message: String? = nil, text: String? = nil, ms: Int? = nil,
                file: String? = nil, id: String? = nil, times: Int? = nil) {
        self.kind = kind; self.at = at; self.afterS = afterS; self.message = message; self.text = text; self.ms = ms
        self.file = file; self.id = id; self.times = times
    }

    public struct Problem: Error, LocalizedError, Equatable {
        public var message: String
        public var errorDescription: String? { message }
    }

    /// From a scenario's `faults:` item.
    public static func from(_ v: JSONValue) throws -> Fault {
        guard case .object(let o) = v else { throw Problem(message: "a fault is {at, kind, …}") }
        guard let k = o["kind"]?.string, let kind = Kind(rawValue: k) else {
            throw Problem(message: "fault kind \(o["kind"]?.string ?? o["kind"]?.text ?? "none") is not one of " + Kind.allCases.map(\.rawValue).joined(separator: ", "))
        }
        let f = Fault(kind: kind, at: o["at"]?.string, afterS: o["after_s"]?.double, message: o["message"]?.string, text: o["text"]?.string,
                      ms: o["ms"]?.double.map { Int($0) }, file: o["file"]?.string, id: o["id"]?.string, times: o["times"]?.double.map { Int($0) })
        switch kind {
        case .registerMiss:
            guard f.id != nil else { throw Problem(message: "a register_miss fault names the record's id") }
        case .slow:
            guard (f.ms ?? 0) > 0, f.at != nil else { throw Problem(message: "a slow fault needs at and ms") }
        default:
            guard f.at != nil else { throw Problem(message: "a \(kind.rawValue) fault needs at (the block it hits)") }
        }
        return f
    }

    /// The run-only slot that answers a model-role fault.
    public var slot: Slot {
        var s = Slot(kind: .fault, timeout: afterS)
        s.fault = kind.rawValue
        s.faultMessage = message
        s.faultText = text
        return s
    }
}

/// The faults of one run, consulted by the engine. Never saved.
public struct FaultPlan: Equatable, Sendable {
    public var faults: [Fault]
    public init(_ faults: [Fault]) { self.faults = faults }

    func hits(_ f: Fault, block: String?, role: String, roleName: String) -> Bool {
        guard let at = f.at else { return false }
        return at == role || at == roleName || (block != nil && at == block)
    }

    /// The fault a model role meets in this block, if any.
    public func modelFault(role: String, roleName: String, block: String?) -> Fault? {
        faults.first { $0.kind.onModelRole && hits($0, block: block, role: role, roleName: roleName) }
    }

    /// Extra milliseconds for a block's step.
    public func slowMs(at block: String, role: String) -> Int {
        faults.filter { $0.kind == .slow && ($0.at == block || $0.at == role) }.reduce(0) { $0 + ($1.ms ?? 0) }
    }

    /// Writes that fail at a block before one succeeds.
    public func writeFailures(at block: String) -> Int {
        faults.filter { $0.kind == .writeFails && ($0.at == block || $0.at == "outbox") }.reduce(0) { $0 + max(1, $1.times ?? 1) }
    }

    /// The register with the hidden records taken out.
    public func apply(to r: Register) -> Register {
        var r = r
        for f in faults where f.kind == .registerMiss {
            let file = f.file ?? f.at
            func keep(_ x: JSONValue) -> Bool { x["id"]?.string != f.id }
            if file == nil || file == "reviewers" { r.reviewers = r.reviewers.filter(keep) }
            if file == nil || file == "obligations" { r.obligations = r.obligations.filter(keep) }
            if file == nil || file == "rules" { r.rules = r.rules.filter(keep) }
        }
        return r
    }
}
