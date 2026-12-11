import Foundation

// LAB-2969 · Agent design 4 · Data staging. Each run has a folder; inputs are normalised once, intermediates are
// written once and passed by reference (a content hash), never pasted into the next step's context, data classes are
// enforced where a step reads, and outputs are written once.
//
//   <run>/manifest.json            run id, project, recipe, case, shape, started, pack versions, status
//   <run>/inputs/request.json      the request, normalised once
//   <run>/refs/<sha>.json          every intermediate, content-addressed (the same value is stored once)
//   <run>/steps/<step>/pack.json   the context pack the step used (its version)
//   <run>/steps/<step>/output.json the step's answer: {result, outputs: {port: {ref, bytes, class}}}
//   <run>/outputs/<port>.<ext>     the run's final outputs, written once
//   <run>/dag.json                 the run's events on the virtual clock
//   <run>/calls.jsonl              tool calls, one per line, with their tier (LAB-2970)
//   <run>/decisions.jsonl          the adjudicator's decisions, with evidence (LAB-2972)

public struct StagedRef: Codable, Equatable, Sendable {
    /// `ref:<sha256 prefix>`
    public var ref: String
    public var bytes: Int
    public var dataClass: String
    public var producedBy: String
    public init(ref: String, bytes: Int, dataClass: String, producedBy: String) {
        self.ref = ref; self.bytes = bytes; self.dataClass = dataClass; self.producedBy = producedBy
    }
    public var tokens: Int { max(1, bytes / 4) }
}

public enum StagingError: Error, LocalizedError, Equatable {
    case writtenOnce(String)
    case dataClass(step: String, port: String, dataClass: String, allowed: [String])
    public var errorDescription: String? {
        switch self {
        case .writtenOnce(let p): return "\(p) is already written with different content (outputs are written once)"
        case .dataClass(let s, let p, let c, let a): return "\(s) may not read \(p): its class is \(c); the step reads \(a.joined(separator: ", "))"
        }
    }
}

public final class RunStaging: @unchecked Sendable {
    public let root: String
    public private(set) var refs: [String: StagedRef] = [:]   // port name → its latest ref
    private let fm = FileManager.default

    public init(root: String) {
        self.root = root
        try? fm.createDirectory(atPath: root, withIntermediateDirectories: true)
    }

    /// `<base>/<project>/<run id>`
    public static func folder(base: String, project: String, runId: String) -> String { "\(base)/\(project)/\(runId)" }
    public static var defaultBase: String { Workspace.appSupport + "/agent-design-runs" }

    static func encode(_ v: JSONValue) -> Data {
        (try? JSONSerialization.data(withJSONObject: v.any, options: [.sortedKeys, .fragmentsAllowed])) ?? Data()
    }

    /// Write a file once: the same bytes again is fine, different bytes is an error.
    public func writeOnce(_ rel: String, _ data: Data) throws {
        let path = root + "/" + rel
        if let old = fm.contents(atPath: path) {
            if old == data { return }
            throw StagingError.writtenOnce(rel)
        }
        try fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try data.write(to: URL(fileURLWithPath: path))
    }

    /// Files that change during a run (the manifest, the event log).
    public func write(_ rel: String, _ v: JSONValue) {
        let path = root + "/" + rel
        try? fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? (try? JSONSerialization.data(withJSONObject: v.any, options: [.sortedKeys, .prettyPrinted, .fragmentsAllowed]))?.write(to: URL(fileURLWithPath: path))
    }

    public func append(_ rel: String, _ v: JSONValue) {
        let path = root + "/" + rel
        var line = Self.encode(v); line.append(0x0A)
        if let h = FileHandle(forWritingAtPath: path) { h.seekToEndOfFile(); h.write(line); h.closeFile() }
        else { try? fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true); try? line.write(to: URL(fileURLWithPath: path)) }
    }

    /// Normalise the request once (sorted keys, trimmed text) and stage it.
    @discardableResult
    public func stageRequest(_ request: JSONValue, dataClass: String) throws -> StagedRef {
        var r = request
        if let t = r["text"]?.string { r = r.setting(["text": .string(t.trimmingCharacters(in: .whitespacesAndNewlines))]) }
        let data = Self.encode(r)
        try writeOnce("inputs/request.json", data)
        return try stage(port: "request", r, dataClass: dataClass, producedBy: "intake")
    }

    /// Stage an intermediate by content; returns its reference.
    @discardableResult
    public func stage(port: String, _ v: JSONValue, dataClass: String, producedBy: String) throws -> StagedRef {
        let data = Self.encode(v)
        let sha = String(sha256Hex(data).prefix(16))
        try writeOnce("refs/\(sha).json", data)
        let ref = StagedRef(ref: "ref:" + sha, bytes: data.count, dataClass: dataClass, producedBy: producedBy)
        refs[port] = ref
        return ref
    }

    public func load(_ ref: StagedRef) -> JSONValue? {
        let sha = ref.ref.replacingOccurrences(of: "ref:", with: "")
        guard let d = fm.contents(atPath: "\(root)/refs/\(sha).json") else { return nil }
        return try? JSONValue(data: d)
    }

    /// A step reads a port: allowed only when the ref's class is one the step's agent may see.
    public func read(port: String, by step: String, allowed: [String]) throws -> StagedRef? {
        guard let r = refs[port] else { return nil }
        if !allowed.isEmpty && !allowed.contains(r.dataClass) && r.dataClass != "public" && r.dataClass != "synthetic" {
            throw StagingError.dataClass(step: step, port: port, dataClass: r.dataClass, allowed: allowed)
        }
        return r
    }

    /// Write a step's answer, its outputs by reference.
    public func stageStep(_ step: String, part: String? = nil, result: String, outputs: [String: JSONValue], dataClass: String, pack: ContextPack?) throws {
        var outs: [String: JSONValue] = [:]
        for (k, v) in outputs where k != "result" {
            let r = try stage(port: k, v, dataClass: dataClass, producedBy: step)
            outs[k] = .object(["ref": .string(r.ref), "bytes": .number(Double(r.bytes)), "class": .string(r.dataClass)])
        }
        let dir = part.map { "steps/\(step)/parts/\($0)" } ?? "steps/\(step)"
        try writeOnce("\(dir)/output.json", Self.encode(.object(["result": .string(result), "outputs": .object(outs)])))
        if let pack { try writeOnce("\(dir)/pack.json", Self.encode(pack.json)) }
    }

    /// A final output, written once.
    public func stageOutput(_ name: String, _ v: JSONValue) throws {
        if case .string(let s) = v {
            let ext = s.lowercased().contains("<html") ? "html" : "txt"
            try writeOnce("outputs/\(name).\(ext)", Data(s.utf8))
        } else {
            try writeOnce("outputs/\(name).json", Self.encode(v))
        }
    }

    /// Every file under the run, relative, sorted (what the app's Staging view lists).
    public func listing() -> [(path: String, bytes: Int)] {
        guard let e = fm.enumerator(atPath: root) else { return [] }
        var out: [(String, Int)] = []
        while let rel = e.nextObject() as? String {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: root + "/" + rel, isDirectory: &isDir), !isDir.boolValue {
                out.append((rel, (try? fm.attributesOfItem(atPath: root + "/" + rel)[.size] as? Int) ?? 0))
            }
        }
        return out.sorted { $0.0 < $1.0 }
    }
}

/// What passing by reference saves: each step's reads pasted in full versus their references.
public struct StagingSavings: Equatable, Sendable {
    public var inlineTokens: Int
    public var byReferenceTokens: Int
    public var saved: Int { max(0, inlineTokens - byReferenceTokens) }
    public var fraction: Double { inlineTokens == 0 ? 0 : Double(saved) / Double(inlineTokens) }
    public init(inlineTokens: Int, byReferenceTokens: Int) { self.inlineTokens = inlineTokens; self.byReferenceTokens = byReferenceTokens }
}
