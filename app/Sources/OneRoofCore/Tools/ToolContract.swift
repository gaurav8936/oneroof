import Foundation

// 2.2.0 · LAB-2980 / LAB-2981 · what a tool is, and its contract file.
//
// A tool is anything a recipe block or an agent calls to read or change the world. Decision:
// docs/decisions/20261210_11_tools-place-and-what-a-tool-is.md. Every tool, whatever its kind, has one contract:
//
//   tools/<id>.yaml (JSON syntax, like every project file; schema `oneroof:tools@1`, Resources/schemas/tools.schema.json)
//     format        "oneroof:tools@1"
//     id, name, version (SemVer), summary
//     kind          code · http · mcp · connector-action · human · model
//     run           how it runs, per kind: {command: [...]} · {method, url} · {server, tool} · {connection, action} ·
//                   {ui: ask|confirm|choose|form|preview} · {model_role}
//     input/output  JSON Schemas (the subset `SchemaValidator` checks)
//     side_effects  none · read · write (a write is never tried without a confirm)
//     data_classes  the classes the tool may see (public · synthetic · internal · confidential · restricted)
//     permissions   {callers: [agent or role ids, "*" = any], approval: none|confirm|gate}
//     cost          {class: free|low|medium|high, usd_per_call?}
//     latency       {class: instant|fast|slow, p50_ms?}
//     tier          L1 (code, deterministic) · L2 (bounded: a fixed outside call) · L3 (open: a model or a person)
//     aliases       older names that still resolve (a hand-typed command such as `tools/price-schedule.py`)
//     fixtures      tools/fixtures/<id>.jsonl by default; recordings tools/recordings/<id>.jsonl
//
// Nothing here runs a tool: `ToolRunner` does, and only for what `ToolSafety` allows.

public enum ToolKind: String, Codable, CaseIterable, Sendable {
    case code, http, mcp, connectorAction = "connector-action", human, model

    public var title: String {
        switch self {
        case .code: return "Code"; case .http: return "HTTP"; case .mcp: return "MCP"
        case .connectorAction: return "Connector action"; case .human: return "Human / UI"; case .model: return "Model"
        }
    }
    /// One line for the inspector.
    public var meaning: String {
        switch self {
        case .code: return "A script or function in the project: reads JSON on stdin, writes JSON on stdout."
        case .http: return "One HTTP request to a fixed address."
        case .mcp: return "A tool an MCP server offers, imported with its schema."
        case .connectorAction: return "A read or a write on an outside system, through a Settings › Connectors connection."
        case .human: return "Asks the person: a question, a confirm, a choice, a form or a preview."
        case .model: return "A classifier or extractor (a model role) offered as a tool."
        }
    }
}

public enum ToolSideEffects: String, Codable, CaseIterable, Sendable { case none, read, write }
public enum ToolContractTier: String, Codable, CaseIterable, Sendable { case l1 = "L1", l2 = "L2", l3 = "L3" }

/// Where a tool comes from (the catalog's source column).
public enum ToolOrigin: Equatable, Hashable, Sendable {
    case builtIn
    case project(file: String)
    case mcp(server: String)
    case connector(connection: String)

    public var label: String {
        switch self {
        case .builtIn: return "built in"
        case .project(let f): return "project · \(f)"
        case .mcp(let s): return "MCP · \(s)"
        case .connector(let c): return "connector · \(c)"
        }
    }
    public var group: String {
        switch self { case .builtIn: return "Built in"; case .project: return "This project"; case .mcp: return "MCP servers"; case .connector: return "Connectors" }
    }
}

public struct ToolContract: Equatable, Sendable, Identifiable {
    public static let format = "oneroof:tools@1"
    public static let dataClasses = ["public", "synthetic", "internal", "confidential", "restricted"]

    public var id: String
    public var name: String
    public var version: String
    public var summary: String
    public var kind: ToolKind
    public var run: JSONValue
    public var input: JSONValue
    public var output: JSONValue
    public var sideEffects: ToolSideEffects
    public var dataClasses: [String]
    public var callers: [String]
    public var approval: String
    public var costClass: String
    public var usdPerCall: Double?
    public var latencyClass: String
    public var p50ms: Double?
    public var tier: ToolContractTier
    public var aliases: [String]
    public var fixtures: String?
    public var recordings: String?
    public var origin: ToolOrigin
    /// The file's own JSON (for the inspector's "Contract" view and for writing it back).
    public var raw: JSONValue

    public init(id: String, name: String? = nil, version: String = "1.0.0", summary: String = "", kind: ToolKind, run: JSONValue = .object([:]),
                input: JSONValue = .object(["type": .string("object")]), output: JSONValue = .object(["type": .string("object")]),
                sideEffects: ToolSideEffects = .none, dataClasses: [String] = ["public"], callers: [String] = ["*"], approval: String = "none",
                costClass: String = "free", usdPerCall: Double? = nil, latencyClass: String = "instant", p50ms: Double? = nil, tier: ToolContractTier = .l1,
                aliases: [String] = [], fixtures: String? = nil, recordings: String? = nil, origin: ToolOrigin = .builtIn, raw: JSONValue = .null) {
        self.id = id; self.name = name ?? id; self.version = version; self.summary = summary; self.kind = kind; self.run = run
        self.input = input; self.output = output; self.sideEffects = sideEffects; self.dataClasses = dataClasses; self.callers = callers
        self.approval = approval; self.costClass = costClass; self.usdPerCall = usdPerCall; self.latencyClass = latencyClass; self.p50ms = p50ms
        self.tier = tier; self.aliases = aliases; self.fixtures = fixtures; self.recordings = recordings; self.origin = origin; self.raw = raw
    }

    /// The command a code tool runs (project-relative script first).
    public var command: [String] { run["command"]?.array.compactMap(\.string) ?? [] }
    /// The human tool's widget (ask · confirm · choose · form · preview).
    public var ui: String? { run["ui"]?.string }
    /// A connector action's connection and action ids.
    public var connection: String? { run["connection"]?.string }
    public var action: String? { run["action"]?.string }
    /// An MCP tool's server and tool name.
    public var mcpServer: String? { run["server"]?.string }
    public var mcpTool: String? { run["tool"]?.string }

    /// One line for a catalog row: kind · effects · tier · cost · latency.
    public var line: String { "\(kind.title) · \(sideEffects == .none ? "no side effects" : sideEffects.rawValue) · \(tier.rawValue) · \(costClass) · \(latencyClass)" }

    /// True when `name` refers to this tool: its id, any alias, or its command's script (`tools/x.py`, `x.py`).
    public func answers(to name: String) -> Bool {
        let n = name.trimmingCharacters(in: .whitespaces)
        if n.isEmpty { return false }
        if n == id || aliases.contains(n) { return true }
        if let script = command.first, script == n || (script as NSString).lastPathComponent == n { return true }
        return false
    }

    public var fixturesPath: String { fixtures ?? "tools/fixtures/\(id).jsonl" }
    public var recordingsPath: String { recordings ?? "tools/recordings/\(id).jsonl" }
}

/// One thing wrong (or right) with a contract.
public struct ToolFinding: Equatable, Sendable {
    public var ok: Bool
    public var tool: String
    public var message: String
    public init(ok: Bool, tool: String, message: String) { self.ok = ok; self.tool = tool; self.message = message }
}

public enum ToolContractParser {
    public struct Failure: Error, Equatable, LocalizedError { public var message: String; public var errorDescription: String? { message } }

    static let semver = try! NSRegularExpression(pattern: #"^\d+\.\d+\.\d+([-+][0-9A-Za-z.-]+)?$"#)
    static let idPattern = try! NSRegularExpression(pattern: #"^[a-z0-9][a-z0-9._-]*$"#)
    static func matches(_ r: NSRegularExpression, _ s: String) -> Bool { r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil }

    /// Parse one contract (the file's JSON). Throws for what makes it unusable (no id, an unknown kind); everything
    /// else is a finding from `validate`.
    public static func parse(_ v: JSONValue, origin: ToolOrigin = .builtIn) throws -> ToolContract {
        guard case .object = v else { throw Failure(message: "a tool contract is a JSON object") }
        guard let id = v["id"]?.string, !id.isEmpty else { throw Failure(message: "a tool contract needs an id") }
        guard let k = v["kind"]?.string else { throw Failure(message: "\(id): needs a kind (code, http, mcp, connector-action, human, model)") }
        guard let kind = ToolKind(rawValue: k) else { throw Failure(message: "\(id): kind \(k) is not one of code, http, mcp, connector-action, human, model") }
        let perms = v["permissions"] ?? .object([:])
        return ToolContract(
            id: id, name: v["name"]?.string, version: v["version"]?.string ?? "", summary: v["summary"]?.string ?? "", kind: kind,
            run: v["run"] ?? .object([:]), input: v["input"] ?? .null, output: v["output"] ?? .null,
            sideEffects: ToolSideEffects(rawValue: v["side_effects"]?.string ?? "") ?? .write,   // unknown = the careful answer
            dataClasses: v["data_classes"]?.array.compactMap(\.string) ?? [],
            callers: perms["callers"]?.array.compactMap(\.string) ?? [], approval: perms["approval"]?.string ?? "none",
            costClass: v.at("cost.class")?.string ?? "", usdPerCall: v.at("cost.usd_per_call")?.double,
            latencyClass: v.at("latency.class")?.string ?? "", p50ms: v.at("latency.p50_ms")?.double,
            tier: ToolContractTier(rawValue: v["tier"]?.string ?? "") ?? .l3,
            aliases: v["aliases"]?.array.compactMap(\.string) ?? [],
            fixtures: v["fixtures"]?.string, recordings: v["recordings"]?.string, origin: origin, raw: v)
    }

    /// Every rule the contract must meet (`oneroof-check` and the Tools place show the same list).
    public static func validate(_ v: JSONValue, schema: SchemaValidator? = ToolSchemas.contract) -> [ToolFinding] {
        let id = v["id"]?.string ?? "(no id)"
        var out: [ToolFinding] = []
        func bad(_ m: String) { out.append(ToolFinding(ok: false, tool: id, message: m)) }
        if let schema { for x in schema.validate(v) { bad("\(x.path): \(x.message)") } }
        let c: ToolContract
        do { c = try parse(v) } catch { bad((error as? Failure)?.message ?? "not a usable contract"); return out }
        if v["format"]?.string != ToolContract.format { bad("format must be \(ToolContract.format)") }
        if !matches(idPattern, c.id) { bad("id \(c.id) must be lower case letters, digits, dots, dashes or underscores") }
        if !matches(semver, c.version) { bad("version \(c.version.isEmpty ? "(none)" : c.version) must be SemVer (1.2.0)") }
        if c.summary.isEmpty { bad("needs a summary: what it does in one line") }
        if v["side_effects"]?.string.flatMap(ToolSideEffects.init(rawValue:)) == nil { bad("side_effects must be none, read or write") }
        if c.dataClasses.isEmpty { bad("data_classes: name at least one class the tool may see") }
        for d in c.dataClasses where !ToolContract.dataClasses.contains(d) { bad("data class \(d) is not one of \(ToolContract.dataClasses.joined(separator: ", "))") }
        if c.callers.isEmpty { bad("permissions.callers: name who may call it (an agent, a role, or \"*\")") }
        if !["none", "confirm", "gate"].contains(c.approval) { bad("permissions.approval must be none, confirm or gate") }
        if c.sideEffects == .write && c.approval == "none" { bad("a tool that writes needs permissions.approval confirm or gate") }
        if !["free", "low", "medium", "high"].contains(c.costClass) { bad("cost.class must be free, low, medium or high") }
        if !["instant", "fast", "slow"].contains(c.latencyClass) { bad("latency.class must be instant, fast or slow") }
        if v["tier"]?.string.flatMap(ToolContractTier.init(rawValue:)) == nil { bad("tier must be L1, L2 or L3") }
        if case .object = c.input {} else { bad("input must be a JSON Schema (an object)") }
        if case .object = c.output {} else { bad("output must be a JSON Schema (an object)") }
        if c.dataClasses.contains("restricted") && (c.kind == .model || c.kind == .mcp) {
            bad("restricted data never goes to a model or an outside server: a \(c.kind.title) tool may not see it")
        }
        switch c.kind {
        case .code: if c.command.isEmpty { bad("run.command: a code tool names its script") }
        case .http:
            let url = c.run["url"]?.string ?? ""
            if !(url.hasPrefix("https://") || url.hasPrefix("http://localhost") || url.hasPrefix("http://127.0.0.1")) { bad("run.url must be https:// (or a localhost address)") }
        case .mcp: if c.mcpServer == nil || c.mcpTool == nil { bad("run.server and run.tool name the MCP server and its tool") }
        case .connectorAction: if c.connection == nil || c.action == nil { bad("run.connection and run.action name the Settings connection and its action") }
        case .human: if !HumanTools.widgets.contains(c.ui ?? "") { bad("run.ui must be one of \(HumanTools.widgets.joined(separator: ", "))") }
        case .model: if c.run["model_role"]?.string == nil { bad("run.model_role names the model role the tool asks") }
        }
        if out.isEmpty { out.append(ToolFinding(ok: true, tool: c.id, message: "contract \(c.version) is complete")) }
        return out
    }

    /// Read every `tools/*.yaml|yml|json` contract in a project (fixtures and recordings folders are not contracts).
    public static func load(project: String) -> (tools: [ToolContract], findings: [ToolFinding]) {
        let dir = (project as NSString).appendingPathComponent("tools")
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).sorted()
        var tools: [ToolContract] = [], findings: [ToolFinding] = []
        for n in names where [".yaml", ".yml", ".json"].contains(where: n.hasSuffix) {
            let rel = "tools/" + n
            guard let d = FileManager.default.contents(atPath: (dir as NSString).appendingPathComponent(n)), let v = try? JSONValue(data: d) else {
                findings.append(ToolFinding(ok: false, tool: n, message: "\(rel) is not JSON (project files are JSON written as .yaml)"))
                continue
            }
            for f in validate(v) { findings.append(ToolFinding(ok: f.ok, tool: f.tool, message: "\(rel): \(f.message)")) }
            if let c = try? parse(v, origin: .project(file: rel)) { tools.append(c) }
        }
        return (tools, findings)
    }
}

/// The JSON Schema of a contract (`Resources/schemas/tools.schema.json`), read once.
public enum ToolSchemas {
    public static let contract: SchemaValidator? = SchemaStore.shared?.entries.first { $0.name == "tools" }?.validator
    public static let connections: SchemaValidator? = SchemaStore.shared?.entries.first { $0.name == "connections" }?.validator
}
