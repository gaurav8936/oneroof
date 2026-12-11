import Foundation

// 2.2.0 · LAB-2986 · a Factory block picks its tool from the catalog (no hand-typed names). The pick is written on the
// block's role as `tool: <id>`; an older `command` stays next to it as the alias it always was, so the role runs the
// same way on every engine that does not know `tool` yet. Choosing a code tool for a role with no command also writes
// the tool's command (the engine runs it as a command block).

public enum ToolSlots {
    /// The tools a block may pick: every catalog tool but the connector actions of connections not allowed in this
    /// project, ordered project · built in · MCP · connectors, then by name.
    public static func choices(_ catalog: ToolCatalog, project: String?, registry: ConnectionRegistry) -> [ToolContract] {
        catalog.tools.filter { t in
            guard case .connector(let c) = t.origin, let p = project else { return true }
            return registry.connection(c)?.mayBeUsed(in: p) ?? false
        }
    }

    /// The tool a role block names (its role's `tool`), else the command it runs (an alias), else nil.
    public static func toolName(_ g: Graph, block: BlockID) -> String? {
        guard let b = g.block(block), let role = b.typeRef?.name, let r = g.role(role) else { return nil }
        if let t = r.properties["tool"]?.string { return t }
        return r.properties["command"]?.array.first?.string ?? r.properties["command"]?.string?.split(separator: " ").first.map(String.init)
    }

    /// Why a tool does not fit a block (empty: it fits). The block's output names must be outputs the tool's contract
    /// promises (`outputs.required` or `required` of its output schema), when the contract names any.
    public static func fit(_ t: ToolContract, blockOutputs: [String]) -> [String] {
        let promised = Set((t.output.at("properties.outputs.required")?.array ?? t.output["required"]?.array ?? []).compactMap(\.string))
        guard !promised.isEmpty else { return [] }
        let want = blockOutputs.filter { $0 != "result" }
        let missing = want.filter { !promised.contains($0) }
        return missing.isEmpty ? [] : ["\(t.id) does not promise \(missing.joined(separator: ", ")) (it promises \(promised.sorted().joined(separator: ", ")))"]
    }
}

public extension GraphEditor {
    /// Set (or clear, nil) the tool a role block calls. One undo step.
    func setTool(_ block: BlockID, _ tool: ToolContract?) throws {
        guard let b = graph.block(block), let role = b.typeRef?.name, b.typeRef?.part == .role else { throw GraphEditError.unknownBlock(block) }
        try apply(tool.map { "Calls the tool \($0.id)" } ?? "Calls no tool") { g, _ in
            if g.roles.firstIndex(where: { $0.id == role }) == nil { g.roles.append(GraphRole(id: role, by: "code")) }
            let ri = g.roles.firstIndex { $0.id == role }!
            g.roles[ri].properties["tool"] = tool.map { .string($0.id) }
            if let t = tool, t.kind == .code, !t.command.isEmpty, g.roles[ri].properties["command"] == nil, case .project = t.origin {
                g.roles[ri].properties["command"] = .array(t.command.map { .string($0) })
                if g.roles[ri].properties["kind"] == nil { g.roles[ri].properties["kind"] = "command" }
            }
        }
    }

    /// The tool a role block names today (its `tool`), else the command it runs (an alias), else nil.
    func toolName(of block: BlockID) -> String? { ToolSlots.toolName(graph, block: block) }
}
