import Foundation

// 2.2.0 · LAB-2982 / LAB-2983 / LAB-2991 · "Try a call", recordings and the emulator's replay.
//
//   ToolSafety     what a call needs before it runs: safe (local, reads at most: runs on click), confirm (it leaves the
//                  Mac, starts a program or writes), or not runnable here (a model tool answers on the emulator only).
//   ToolRunner     one call: input checked against the contract, then the call (real) or its recording (emulator), then
//                  the output checked against the contract. A real call that worked can be recorded.
//   ToolRecordings `tools/recordings/<id>.jsonl` in the project (or One Roof's data folder for a read-only reference):
//                  one `{key, input, output, recorded, source}` per line, keyed by sha256 of the input's sorted JSON. The
//                  emulator answers from them and never invents an answer.

public struct ToolCallResult: Equatable, Sendable {
    public enum Source: String, Sendable { case real, recording, person, notConnected = "not connected", refused }
    public var ok: Bool
    public var output: JSONValue?
    public var error: String?
    public var source: Source
    public var ms: Double
    /// The output against the contract's output schema (empty: it conforms).
    public var outputViolations: [SchemaViolation]
    public var recordedTo: String?

    public init(ok: Bool, output: JSONValue? = nil, error: String? = nil, source: Source, ms: Double = 0, outputViolations: [SchemaViolation] = [], recordedTo: String? = nil) {
        self.ok = ok; self.output = output; self.error = error; self.source = source; self.ms = ms; self.outputViolations = outputViolations; self.recordedTo = recordedTo
    }
    static func fail(_ e: String, _ s: Source = .refused, ms: Double = 0) -> ToolCallResult { ToolCallResult(ok: false, error: e, source: s, ms: ms) }
}

public enum ToolSafety: Equatable, Sendable {
    case safe
    case confirm(String)
    case notHere(String)

    public static func of(_ t: ToolContract) -> ToolSafety {
        switch t.kind {
        case .human: return .safe
        case .model: return .notHere("a model tool answers on the emulator from its recordings (Running on: Emulator), or through its plug-in slot")
        case .code:
            if case .builtIn = t.origin { return t.sideEffects == .write ? .confirm("it writes") : .safe }
            return t.sideEffects == .write ? .confirm("it writes: \(t.summary)") : .safe
        case .http: return .confirm(t.sideEffects == .write ? "it sends a write to \(t.run["url"]?.string ?? "an outside address")" : "it calls \(t.run["url"]?.string ?? "an outside address")")
        case .mcp: return .confirm(t.sideEffects == .read || t.sideEffects == .none ? "it starts the MCP server and calls \(t.mcpTool ?? t.id)" : "it may change something through \(t.mcpServer ?? "the server")")
        case .connectorAction: return .confirm(t.sideEffects == .write ? "it WRITES through \(t.connection ?? "the connection")" : "it reads through \(t.connection ?? "the connection") with your credentials")
        }
    }
    public var runsOnClick: Bool { self == .safe }
    public var line: String {
        switch self {
        case .safe: return "Safe: runs on this Mac and changes nothing"
        case .confirm(let why): return "Needs a confirm: \(why)"
        case .notHere(let why): return "Not run here: \(why)"
        }
    }
}

public enum ToolRecordings {
    public static func key(_ input: JSONValue) -> String { ToolProcess.sha256(input.text) }

    /// Where a tool's recordings live: the project's file when the project is yours, else One Roof's data folder.
    public static func file(for t: ToolContract, project: String?) -> String {
        if let p = project, !p.isEmpty, case .project = t.origin, !readOnly(p) { return (p as NSString).appendingPathComponent(t.recordingsPath) }
        if let p = project, !p.isEmpty, !readOnly(p) { return (p as NSString).appendingPathComponent("tools/recordings/\(t.id).jsonl") }
        return Workspace.appSupport + "/tool-recordings/\(t.id).jsonl"
    }

    static func readOnly(_ project: String) -> Bool { SystemProjectChecks.read(project, "system.yaml")?["read_only"]?.bool == true }

    public static func all(_ t: ToolContract, project: String?) -> [JSONValue] {
        var files = [file(for: t, project: project)]
        if let p = project { files.append((p as NSString).appendingPathComponent(t.recordingsPath)) }
        files.append(Workspace.appSupport + "/tool-recordings/\(t.id).jsonl")
        var seen = Set<String>(), out: [JSONValue] = []
        for f in files where seen.insert(f).inserted {
            guard let d = FileManager.default.contents(atPath: f) else { continue }
            out += String(decoding: d, as: UTF8.self).split(separator: "\n").compactMap { try? JSONValue(data: Data($0.utf8)) }
        }
        return out
    }

    public static func replay(_ t: ToolContract, input: JSONValue, project: String?) -> JSONValue? {
        // By the input itself first (a recording written by another tool, such as a generator script, keys its JSON
        // its own way), then by this key.
        let k = key(input)
        let recs = all(t, project: project)
        return (recs.last { $0["input"] == input } ?? recs.last { $0["key"]?.string == k })?["output"]
    }

    @discardableResult
    public static func append(_ t: ToolContract, input: JSONValue, output: JSONValue, source: String, project: String?) -> String? {
        let f = file(for: t, project: project)
        let k = key(input)
        if all(t, project: project).contains(where: { $0["key"]?.string == k && $0["output"] == output }) { return f }   // already recorded
        let line: JSONValue = .object(["key": .string(k), "tool": .string(t.id), "version": .string(t.version), "input": input, "output": output,
                                       "recorded": .string(ISO8601DateFormatter().string(from: Date())), "source": .string(source)])
        try? FileManager.default.createDirectory(atPath: (f as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: f) { FileManager.default.createFile(atPath: f, contents: nil) }
        guard let h = FileHandle(forWritingAtPath: f) else { return nil }
        h.seekToEndOfFile(); h.write(Data((line.text + "\n").utf8)); try? h.close()
        return f
    }
}

public struct ToolRunner {
    public enum Mode: String, Sendable { case real, emulator }
    public var project: String?
    public var registry: ConnectionRegistry
    public var mcp: MCPServers

    public init(project: String?, registry: ConnectionRegistry = .load(), mcp: MCPServers = .discover()) {
        self.project = project; self.registry = registry; self.mcp = mcp
    }

    /// One call. `confirmed` must be true for anything `ToolSafety` does not call safe; `answer` is a person's answer to a
    /// human tool. `record` appends a real call that worked to the tool's recordings (connector actions and MCP calls
    /// always are: the emulator replays them).
    public func call(_ t: ToolContract, input: JSONValue, mode: Mode = .real, confirmed: Bool = false, answer: JSONValue? = nil, record: Bool = false) -> ToolCallResult {
        let inBad = SchemaValidator(t.input).validate(input)
        if !inBad.isEmpty { return .fail("the input breaks \(t.id)'s contract: " + inBad.map(\.description).joined(separator: "; ")) }
        let t0 = Date()
        func ms() -> Double { Date().timeIntervalSince(t0) * 1000 }
        func done(_ out: JSONValue, _ src: ToolCallResult.Source) -> ToolCallResult {
            var r = ToolCallResult(ok: true, output: out, source: src, ms: ms(), outputViolations: SchemaValidator(t.output).validate(out))
            if src == .real && (record || t.kind == .connectorAction || t.kind == .mcp) && r.outputViolations.isEmpty {
                r.recordedTo = ToolRecordings.append(t, input: input, output: out, source: "try a call", project: project)
            }
            return r
        }
        if t.kind == .human {
            guard let a = answer else { return ToolCallResult(ok: false, error: "waiting for the person's answer", source: .person, ms: 0) }
            return done(a, .person)
        }
        if mode == .emulator {
            guard let o = ToolRecordings.replay(t, input: input, project: project) else {
                return .fail("no recording for this input: the emulator never invents an answer (run it for real once, or add a fixture)", .recording, ms: ms())
            }
            return done(o, .recording)
        }
        switch ToolSafety.of(t) {
        case .notHere(let why): return .fail(why)
        case .confirm(let why): if !confirmed { return .fail("needs your confirm first: \(why)") }
        case .safe: break
        }
        switch t.kind {
        case .code:
            if case .builtIn = t.origin {
                switch BuiltInTools.run(t.id, input: input, project: project) {
                case .success(let o): return done(o, .real)
                case .failure(let e): return .fail(e.message, .real, ms: ms())
                }
            }
            return runCode(t, input: input, t0: t0, done: done)
        case .http:
            switch HTTPTool.call(t, input: input) {
            case .success(let o): return done(o, .real)
            case .failure(let e): return .fail(e.message, .real, ms: ms())
            }
        case .mcp:
            guard let server = mcp.server(t.mcpServer ?? "") else { return .fail("the MCP server \(t.mcpServer ?? "?") is not configured on this Mac", .notConnected) }
            switch MCPClient.call(server, tool: t.mcpTool ?? t.id, arguments: input) {
            case .success(let o): return done(o, .real)
            case .failure(let e): return .fail(e.message, .real, ms: ms())
            }
        case .connectorAction:
            guard let c = registry.connection(t.connection ?? "") else { return .fail("no connection \(t.connection ?? "?") in Settings › Connectors", .notConnected) }
            if let p = project, !c.mayBeUsed(in: p) { return .fail("\(c.title) may not be used in \((p as NSString).lastPathComponent) (Settings › Connectors › where it may be used)") }
            switch ConnectorActions.perform(c, action: t.action ?? "", input: input) {
            case .success(let o): return done(o, .real)
            case .failure(let e): return .fail(e.message, e.notConnected ? .notConnected : .real, ms: ms())
            }
        case .human, .model: return .fail("not run here")
        }
    }

    func runCode(_ t: ToolContract, input: JSONValue, t0: Date, done: (JSONValue, ToolCallResult.Source) -> ToolCallResult) -> ToolCallResult {
        guard let p = project else { return .fail("open the tool's project first") }
        var argv = t.command
        if let exe = argv.first, !exe.hasPrefix("/"), exe.contains("/") { argv[0] = (p as NSString).appendingPathComponent(exe) }
        let timeout = t.run["timeout"]?.double ?? 20
        let out = ToolProcess.run(argv, stdin: input.text, cwd: p, timeout: timeout)
        let ms = Date().timeIntervalSince(t0) * 1000
        if out.timedOut { return .fail("\(t.id) did not answer in \(Int(timeout)) s", .real, ms: ms) }
        guard out.status == 0 else { return .fail("\(t.id) exited \(out.status): \(String(out.stderr.suffix(300)))", .real, ms: ms) }
        guard let o = ToolProcess.lastJSONObject(out.stdout) else { return .fail("\(t.id) wrote no JSON object", .real, ms: ms) }
        return done(o, .real)
    }
}

// MARK: - Built-in safe tools (read-only, inside the open project)

public enum BuiltInTools {
    static func obj(_ d: [String: JSONValue]) -> JSONValue { .object(d) }
    static func list(_ s: String...) -> JSONValue { .array(s.map { .string($0) }) }

    public static let all: [ToolContract] = [
        ToolContract(id: "oneroof.list_files", name: "List files", version: "1.0.0", summary: "List the files in a folder of the open project (read-only).",
                     kind: .code, run: obj(["builtin": "list_files"]),
                     input: obj(["type": "object", "properties": obj(["path": obj(["type": "string"])])]),
                     output: obj(["type": "object", "required": list("files"), "properties": obj(["files": obj(["type": "array", "items": obj(["type": "string"])])])]),
                     sideEffects: .read, dataClasses: ["public", "synthetic"], tier: .l1),
        ToolContract(id: "oneroof.read_file", name: "Read a file", version: "1.0.0", summary: "Read one text file of the open project (read-only, at most 64 KB).",
                     kind: .code, run: obj(["builtin": "read_file"]),
                     input: obj(["type": "object", "required": list("path"), "properties": obj(["path": obj(["type": "string", "minLength": 1])])]),
                     output: obj(["type": "object", "required": list("text", "bytes"), "properties": obj(["text": obj(["type": "string"]), "bytes": obj(["type": "integer"])])]),
                     sideEffects: .read, dataClasses: ["public", "synthetic"], tier: .l1),
        ToolContract(id: "oneroof.json_get", name: "Read a JSON value", version: "1.0.0", summary: "Read one value from a JSON file of the open project by its dotted path.",
                     kind: .code, run: obj(["builtin": "json_get"]),
                     input: obj(["type": "object", "required": list("path", "at"), "properties": obj(["path": obj(["type": "string", "minLength": 1]), "at": obj(["type": "string"])])]),
                     output: obj(["type": "object", "required": list("found"), "properties": obj(["found": obj(["type": "boolean"])])]),
                     sideEffects: .read, dataClasses: ["public", "synthetic"], tier: .l1),
        ToolContract(id: "oneroof.clock", name: "Today's date", version: "1.0.0", summary: "Today's date and time on this Mac (no side effects).",
                     kind: .code, run: obj(["builtin": "clock"]), input: obj(["type": "object"]),
                     output: obj(["type": "object", "required": list("now", "date"), "properties": obj(["now": obj(["type": "string"]), "date": obj(["type": "string"])])]),
                     sideEffects: .none, dataClasses: ["public"], tier: .l1),
    ]

    /// A path inside the project (no `..` escape), or nil.
    static func inside(_ project: String, _ rel: String) -> String? {
        let base = (project as NSString).standardizingPath
        let p = ((project as NSString).appendingPathComponent(rel) as NSString).standardizingPath
        return p == base || p.hasPrefix(base + "/") ? p : nil
    }

    public static func run(_ id: String, input: JSONValue, project: String?) -> Result<JSONValue, SlotError> {
        if id == "oneroof.clock" {
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
            return .success(.object(["now": .string(ISO8601DateFormatter().string(from: Date())), "date": .string(f.string(from: Date())),
                                     "timezone": .string(TimeZone.current.identifier)]))
        }
        guard let project, !project.isEmpty else { return .failure(SlotError("open a project first: built-in tools read only inside it")) }
        let rel = input["path"]?.string ?? "."
        guard let path = inside(project, rel) else { return .failure(SlotError("\(rel) is outside the project")) }
        switch id {
        case "oneroof.list_files":
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
            return .success(.object(["files": .array(names.prefix(200).map { .string($0) })]))
        case "oneroof.read_file":
            guard let d = FileManager.default.contents(atPath: path) else { return .failure(SlotError("no file \(rel)")) }
            return .success(.object(["text": .string(String(decoding: d.prefix(65536), as: UTF8.self)), "bytes": .number(Double(d.count))]))
        case "oneroof.json_get":
            guard let d = FileManager.default.contents(atPath: path), let v = try? JSONValue(data: d) else { return .failure(SlotError("\(rel) is not JSON")) }
            let at = input["at"]?.string ?? ""
            let hit = at.isEmpty ? v : v.at(at)
            return .success(.object(["found": .bool(hit != nil), "value": hit ?? .null]))
        default: return .failure(SlotError("no built-in tool \(id)"))
        }
    }
}

// MARK: - HTTP tools

public enum HTTPTool {
    public static func call(_ t: ToolContract, input: JSONValue) -> Result<JSONValue, SlotError> {
        var url = t.run["url"]?.string ?? ""
        for (k, v) in input.object { url = url.replacingOccurrences(of: "{\(k)}", with: (v.string ?? "").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "") }
        guard let u = URL(string: url) else { return .failure(SlotError("not an address: \(url)")) }
        var req = URLRequest(url: u, timeoutInterval: 15)
        req.httpMethod = t.run["method"]?.string ?? "GET"
        if req.httpMethod != "GET" { req.httpBody = Data(input.text.utf8); req.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        return send(req)
    }

    static func send(_ req: URLRequest) -> Result<JSONValue, SlotError> {
        do {
            let (status, data) = try SlotRunner.syncSend(req)
            let body = String(decoding: data.prefix(4000), as: UTF8.self)
            var o: [String: JSONValue] = ["status": .number(Double(status)), "body": .string(body)]
            if let j = try? JSONValue(data: data) { o["json"] = j }
            return .success(.object(o))
        } catch { return .failure(SlotError(error.localizedDescription)) }
    }
}
