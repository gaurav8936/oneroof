import Foundation

// LAB-2495 · E1 · Model answers from recordings (design reference § 6.4). A model role never computes in the emulator:
// its answer is a recording made in the lab, found by the content hash of its normalised input. A miss is said out
// loud ({"recording": "none"}) and the role's `on_missing` rule decides what happens; nothing is ever invented.
//
// Line format (data/recordings/<role>.jsonl):
//   {"role": "matcher", "key": "sha256:<hex of Recordings.normalise(input)>", "input_ref": "dockets/<ref>",
//    "output": {…}, "recorded_from": {"lab", "model", "version", "date"}}
// `input_ref` is a readable name for the same input; a line without `key` is found by `input_ref` alone.

public struct Recording: Equatable, Sendable {
    public var role: String
    public var key: String?
    public var inputRef: String?
    /// `input_ref` when it is an object (e.g. {document, sha256, field}).
    public var inputRefValue: JSONValue?
    public var output: JSONValue
    public var recordedFrom: JSONValue?

    public init(role: String, key: String?, inputRef: String?, output: JSONValue, recordedFrom: JSONValue? = nil) {
        self.role = role; self.key = key; self.inputRef = inputRef; self.output = output; self.recordedFrom = recordedFrom
    }

    public init?(_ v: JSONValue, role fallback: String) {
        guard let out = v["output"] else { return nil }
        self.init(role: v["role"]?.string ?? fallback, key: v["key"]?.string, inputRef: v["input_ref"]?.string,
                  output: out, recordedFrom: v["recorded_from"])
        if case .object = v["input_ref"] { inputRefValue = v["input_ref"] }
    }

    public var json: JSONValue {
        var o: [String: JSONValue] = ["role": .string(role), "output": output]
        if let key { o["key"] = .string(key) }
        if let inputRef { o["input_ref"] = .string(inputRef) }
        if let recordedFrom { o["recorded_from"] = recordedFrom }
        return .object(o)
    }
}

/// What a role does when there is no recording for its input (declared in the agent definition's `emulator.on_missing`).
public enum OnMissing: String, Sendable, CaseIterable {
    /// Use the role's fixed template (the warrant writer's three sentences from the facts).
    case fallbackTemplate = "fallback-template"
    /// Send the case to a person, saying why.
    case escalate
    /// Fail the step.
    case fail
}

/// The answer a model role got: from a recording, from a plug-in slot (real), or none.
public struct ModelAnswer: Equatable, Sendable {
    public enum Source: String, Sendable { case recording = "mock", slot = "real", none = "no recording" }
    public var source: Source
    public var output: JSONValue
    public var key: String
    public var recordedFrom: JSONValue?
    public var note: String?

    public var isMock: Bool { source == .recording }
}

public struct Recordings: Sendable {
    /// role → recordings
    public private(set) var byRole: [String: [Recording]]

    public init(byRole: [String: [Recording]] = [:]) { self.byRole = byRole }

    /// Every `data/recordings/<role>.jsonl` in the project.
    public init(project: SystemProject) {
        var m: [String: [Recording]] = [:]
        for (path, v) in project.files where path.hasPrefix("data/recordings/") {
            let role = SystemProject.stem(path)
            m[role, default: []] += (v.arrayValue ?? [v]).compactMap { Recording($0, role: role) }
        }
        byRole = m
    }

    /// Whitespace collapsed, lower-cased, trimmed: the same input in a different file or wrapping hashes the same.
    public static func normalise(_ s: String) -> String {
        s.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    public static func key(_ input: String) -> String { "sha256:" + sha256Hex(Data(normalise(input).utf8)) }

    /// LAB-2646 · The content key of a docket pair: `sha256("docket|<sha256 of v1>|<sha256 of v2>")` over the two texts
    /// as stored (UTF-8). A role that writes about a whole docket (the warrant writer) is recorded against it, so any
    /// request about that docket (a sample, or a scenario's own words naming it) finds the recording by content.
    /// `tools/export-reference.py` computes the same key from the files.
    public static func docketKey(old: String, new: String) -> String {
        "sha256:" + sha256Hex(Data("docket|\(sha256Hex(Data(old.utf8)))|\(sha256Hex(Data(new.utf8)))".utf8))
    }

    /// The recording for `input` (or its readable `ref`), first by content hash, then by `input_ref`.
    public func find(role: String, input: String, ref: String? = nil) -> Recording? {
        let list = byRole[role] ?? []
        let k = Self.key(input)
        if let r = list.first(where: { $0.key == k }) { return r }
        if let ref, let r = list.first(where: { $0.inputRef == ref }) { return r }
        return nil
    }

    /// By exact key (`sha256:<hex>`), for roles whose key is built from parts (a provision pair, a file and a field).
    public func find(role: String, key: String) -> Recording? { byRole[role]?.first { $0.key == key } }

    /// The first recording whose object `input_ref` holds every given field.
    public func find(role: String, refFields: [String: JSONValue]) -> Recording? {
        byRole[role]?.first { r in refFields.allSatisfy { r.inputRefValue?[$0.key] == $0.value } }
    }

    public mutating func add(_ r: Recording) { byRole[r.role, default: []].append(r) }

    /// Per role: how many recordings, and how many of the given inputs they cover.
    public func coverage(inputs: [String: [(input: String, ref: String?)]]) -> [String: (count: Int, covered: Int, of: Int)] {
        var out: [String: (Int, Int, Int)] = [:]
        for role in Set(byRole.keys).union(inputs.keys) {
            let ins = inputs[role] ?? []
            out[role] = (byRole[role]?.count ?? 0, ins.filter { find(role: role, input: $0.input, ref: $0.ref) != nil }.count, ins.count)
        }
        return out.mapValues { (count: $0.0, covered: $0.1, of: $0.2) }
    }
}
