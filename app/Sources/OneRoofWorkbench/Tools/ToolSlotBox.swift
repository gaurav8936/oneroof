import SwiftUI
import OneRoofCore

// 2.2.0 · LAB-2986 · the Factory block inspector's TOOL box: the tool this block calls, picked from the catalog (no
// hand-typed names), with its contract and whether it fits the block's outputs. A block that still runs a typed command
// shows what that command resolves to, and one click names the tool instead (the command stays as its alias).

/// One catalog per project, read once (the Tools place's Reload reads again).
public final class ToolCatalogCache: @unchecked Sendable {
    public static let shared = ToolCatalogCache()
    private let lock = NSLock()
    private var byProject: [String: ToolCatalog] = [:]

    public func catalog(_ project: String?) -> ToolCatalog {
        let k = project ?? ""
        lock.lock(); if let c = byProject[k] { lock.unlock(); return c }; lock.unlock()
        let c = ToolCatalog.load(project: project)
        lock.lock(); byProject[k] = c; lock.unlock()
        return c
    }
    public func reload(_ project: String?) { lock.lock(); byProject[project ?? ""] = nil; lock.unlock() }
}

public extension WorkbenchModel {
    /// The block calls `tool` (nil: no tool). One undo step.
    func setTool(_ b: BlockID, _ tool: ToolContract?) { fail { try editor.setTool(b, tool) } }
    func toolName(of b: BlockID) -> String? { ToolSlots.toolName(graph, block: b) }
}

struct ToolSlotBox: View {
    @Bindable var model: WorkbenchModel
    let block: Block
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        let catalog = ToolCatalogCache.shared.catalog(model.projectPath)
        let name = model.toolName(of: block.id)
        let tool = name.flatMap { catalog.tool($0) ?? catalog.resolve($0) }
        let typed = name != nil && tool != nil && tool!.id != name
        let outs = block.ports.outputs.map(\.name)
        InspectorBox(title: "Tool") {
            ChoiceBox(title: tool.map { "\($0.name) · \($0.id)" } ?? (name.map { "\($0) (not in the catalog)" } ?? "Calls no tool"),
                      options: options(catalog), interactive: interactive) { id in
                model.setTool(block.id, id.isEmpty ? nil : catalog.tool(id))
            }
            .accessibilityLabel("Tool for \(block.label)")
            .accessibilityIdentifier("factory.block.tool")
            if let tool {
                Text(tool.summary).wbFont(12).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
                Text("\(tool.kind.title) · \(tool.sideEffects == .none ? "no side effects" : tool.sideEffects.rawValue) · \(tool.tier.rawValue) · v\(tool.version)")
                    .wbFont(11.5, mono: true).foregroundStyle(t.text2.color)
                Text("Sees: " + tool.dataClasses.joined(separator: " · ")).wbFont(11.5).foregroundStyle(t.text2.color)
                if typed {
                    HStack(spacing: 8) {
                        Text("Runs \(name!) by a typed name").wbFont(12).foregroundStyle(t.mockInk.color)
                        Spacer(minLength: 4)
                        SmallButton(title: "Name the tool", interactive: interactive) { model.setTool(block.id, tool) }
                    }
                }
                ForEach(ToolSlots.fit(tool, blockOutputs: outs), id: \.self) { p in
                    Text(p).wbFont(12).foregroundStyle(t.needsText.color).fixedSize(horizontal: false, vertical: true)
                }
            } else if let name {
                Text("\(name) is not in the tool catalog: pick a tool, or add a contract in tools/.").wbFont(12).foregroundStyle(t.needsText.color)
            }
        }
    }

    private func options(_ c: ToolCatalog) -> [Option] {
        var o = [Option(id: "", label: "No tool")]
        for (group, tools) in c.groups {
            for t in tools { o.append(Option(id: t.id, label: "\(group) · \(t.name) (\(t.id))")) }
        }
        return o
    }
}
