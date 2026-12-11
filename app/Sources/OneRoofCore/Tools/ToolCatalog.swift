import Foundation

// 2.2.0 · LAB-2982 / LAB-2986 · the catalog: every tool the open project can use, from four sources (built in, the
// project's `tools/*.yaml`, imported MCP servers, Settings › Connectors' actions), with "used by": which recipe blocks
// and agents call each one. Recipe blocks and agent slots name a tool by its id (`tool:` on a role, `tools:` on an
// agent); an older hand-typed command (`tools/price-schedule.py`) still resolves through the contract's aliases and
// command, so nothing that runs today stops.

public struct ToolUse: Equatable, Hashable, Sendable {
    public enum Kind: String, Sendable { case recipeBlock = "recipe block", agentSlot = "agent" }
    public var kind: Kind
    /// `recipes/contract-renewal.yaml` + role, or `agents/price-schedule.yaml`.
    public var file: String
    public var name: String
    /// How it names the tool: by id (from the catalog) or by a hand-typed command / name (an alias).
    public var byId: Bool
    public var line: String { "\(kind.rawValue) \(name) · \(file)\(byId ? "" : " (typed name)")" }
}

public struct ToolCatalog: Equatable, Sendable {
    public var tools: [ToolContract]
    public var findings: [ToolFinding]
    public var project: String?

    public init(tools: [ToolContract], findings: [ToolFinding] = [], project: String? = nil) {
        self.tools = tools; self.findings = findings; self.project = project
    }

    /// Built in + the project's contracts + imported MCP tools + connector actions. Ids are unique: a project tool
    /// shadows nothing (a clash is a finding).
    public static func load(project: String?, registry: ConnectionRegistry? = nil, mcpDir: String = MCPImportStore.dir) -> ToolCatalog {
        var tools = HumanTools.all + BuiltInTools.all
        var findings: [ToolFinding] = []
        if let p = project, !p.isEmpty {
            let (t, f) = ToolContractParser.load(project: p)
            findings += f
            for x in t {
                if tools.contains(where: { $0.id == x.id }) { findings.append(ToolFinding(ok: false, tool: x.id, message: "\(x.id) clashes with a built-in tool's id")); continue }
                tools.append(x)
            }
        }
        for imp in MCPImportStore.load(dir: mcpDir) { tools += imp.tools.filter { t in !tools.contains { $0.id == t.id } } }
        tools += ConnectorActions.tools(registry ?? ConnectionRegistry.load()).filter { t in !tools.contains { $0.id == t.id } }
        return ToolCatalog(tools: tools, findings: findings, project: project)
    }

    public func tool(_ id: String) -> ToolContract? { tools.first { $0.id == id } }

    /// A name as a recipe or agent writes it: an id first, then an alias or a command's script.
    public func resolve(_ name: String) -> ToolContract? {
        tool(name) ?? tools.first { $0.answers(to: name) }
    }

    public var groups: [(String, [ToolContract])] {
        let order = ["This project", "Built in", "MCP servers", "Connectors"]
        return order.compactMap { g in
            let ts = tools.filter { $0.origin.group == g }
            return ts.isEmpty ? nil : (g, ts)
        }
    }

    // MARK: Used by

    /// Every reference to a tool in the project's recipes and agents.
    public func uses(project p: String) -> [String: [ToolUse]] {
        var out: [String: [ToolUse]] = [:]
        for r in ToolReferences.scan(project: p) {
            if let t = resolve(r.name) { out[t.id, default: []].append(ToolUse(kind: r.kind, file: r.file, name: r.owner, byId: r.name == t.id)) }
        }
        return out
    }
}

/// The tool names a project's recipes and agents hold, as written.
public enum ToolReferences {
    public struct Ref: Equatable, Sendable {
        public var kind: ToolUse.Kind
        public var file: String
        public var owner: String
        public var name: String
        /// The role's `command` (when it has one).
        public var command: String?
        /// True when it names a tool (`tool:` on a role, `tools:` on an agent); false for a role's bare command.
        public var byName: Bool
    }

    public static func scan(project p: String) -> [Ref] {
        var out: [Ref] = []
        let fm = FileManager.default
        for dir in ["recipes", "agents"] {
            let path = (p as NSString).appendingPathComponent(dir)
            for n in ((try? fm.contentsOfDirectory(atPath: path)) ?? []).sorted() where n.hasSuffix(".yaml") || n.hasSuffix(".json") || n.hasSuffix(".yml") {
                let rel = "\(dir)/\(n)"
                guard let v = SystemProjectChecks.read(p, rel) else { continue }
                if dir == "recipes" {
                    for (role, def) in (v["roles"]?.object ?? [:]).sorted(by: { $0.key < $1.key }) {
                        let cmd = def["command"]?.array.first?.string ?? def["command"]?.string?.split(separator: " ").first.map(String.init)
                        if let t = def["tool"]?.string { out.append(Ref(kind: .recipeBlock, file: rel, owner: role, name: t, command: cmd, byName: true)) }
                        else if let c = cmd { out.append(Ref(kind: .recipeBlock, file: rel, owner: role, name: c, command: c, byName: false)) }
                    }
                } else {
                    let owner = v["id"]?.string ?? (n as NSString).deletingPathExtension
                    for t in v["tools"]?.array.compactMap(\.string) ?? [] { out.append(Ref(kind: .agentSlot, file: rel, owner: owner, name: t, command: nil, byName: true)) }
                }
            }
        }
        return out
    }
}

/// LAB-2981 / LAB-2986 · the Tools checks, run with the project checks (place "Tools"):
///   T1  every contract is valid (`ToolContractParser.validate`)
///   T2  every tool a recipe block or an agent names is in the catalog, by its id (a typed command a contract answers
///       to still runs, as an alias, but the check names the id to use)
///   T3  a role that names a `tool` and keeps its old `command` runs what the tool answers to
public enum ToolChecks {
    public static func run(project p: String, catalog: ToolCatalog? = nil) -> [ProjectFinding] {
        let cat = catalog ?? ToolCatalog.load(project: p, registry: ConnectionRegistry(file: "/dev/null", connections: []), mcpDir: "/dev/null")
        var out = cat.findings.map { ProjectFinding(ok: $0.ok, file: "tools/", message: "T1 \($0.message)") }
        let projectTools = cat.tools.filter { if case .project = $0.origin { return true }; return false }
        for r in ToolReferences.scan(project: p) {
            if r.byName {
                guard let t = cat.tool(r.name) else {
                    let alias = cat.resolve(r.name)
                    out.append(ProjectFinding(ok: false, file: r.file, message: alias.map { "T2 \(r.owner) names \(r.name) by a typed name: name the tool, \($0.id)" }
                                              ?? "T2 \(r.owner) names \(r.name), which is not in the tool catalog"))
                    continue
                }
                if let c = r.command, !t.answers(to: c) {
                    out.append(ProjectFinding(ok: false, file: r.file, message: "T3 \(r.owner) names tool \(t.id) but runs \(c), which \(t.id) does not answer to"))
                } else {
                    out.append(ProjectFinding(ok: true, file: r.file, message: "T2 \(r.owner) uses \(t.id) \(t.version)"))
                }
            } else if let c = r.command, c.hasPrefix("tools/") {
                // A command with no tool: fine in a project with no contracts yet; once the project has tools, say which.
                if let t = projectTools.first(where: { $0.answers(to: c) }) {
                    out.append(ProjectFinding(ok: false, file: r.file, message: "T2 \(r.owner) runs \(c) by a typed name: name the tool, tool: \(t.id)"))
                } else if !projectTools.isEmpty {
                    out.append(ProjectFinding(ok: false, file: r.file, message: "T2 \(r.owner) runs \(c), which has no contract in tools/"))
                }
            }
        }
        if out.isEmpty {
            out.append(ProjectFinding(ok: true, file: "tools/", message: "T1 no project tools yet: recipes and agents may use the built-in tools"))
        }
        return out
    }
}
