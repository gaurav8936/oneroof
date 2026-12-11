import Foundation
import OneRoofCore

// 2.2.0 · LAB-2982 · the Tools place's state: the catalog of the open project, the selected tool, "Try a call",
// tool tests (LAB-2983), MCP servers to import (LAB-2985) and conversation designs (LAB-2984).

@MainActor
public final class ToolsPlaceModel: ObservableObject {
    public enum Tab: String, CaseIterable, Identifiable, Sendable {
        case catalog = "Catalog", tests = "Tests", mcp = "MCP servers", conversations = "Conversations"
        public var id: String { rawValue }
    }

    public let project: String?
    @Published public var tab: Tab = .catalog
    @Published public private(set) var catalog: ToolCatalog
    @Published public private(set) var uses: [String: [ToolUse]] = [:]
    @Published public var selected: String?
    @Published public var search = ""
    /// Try a call.
    @Published public var inputText = "{}"
    @Published public var mode: ToolRunner.Mode = .real
    @Published public private(set) var result: ToolCallResult?
    @Published public private(set) var running = false
    @Published public var pendingConfirm: String?
    @Published public var inputError: String?
    /// Tests.
    @Published public private(set) var reports: [ToolConformanceReport] = []
    @Published public private(set) var testsRunning = false
    /// MCP.
    @Published public private(set) var servers: [MCPServer] = []
    @Published public private(set) var imported: [MCPImportStore.Imported] = []
    @Published public private(set) var importing: String?
    @Published public private(set) var importNote: [String: String] = [:]
    /// Conversations.
    @Published public private(set) var conversations: [ConversationDesign] = []
    @Published public private(set) var replays: [String: ConversationRun] = [:]

    public init(project: String?) {
        self.project = project
        catalog = ToolCatalog(tools: [], project: project)
        reload()
    }

    public func reload() {
        ToolCatalogCache.shared.reload(project)
        catalog = ToolCatalogCache.shared.catalog(project)
        if let p = project { uses = catalog.uses(project: p); conversations = ConversationDesign.load(project: p) } else { uses = [:]; conversations = [] }
        imported = MCPImportStore.load()
        servers = MCPServers.discover(project: project).servers
        if selected == nil || catalog.tool(selected!) == nil { select(catalog.groups.first?.1.first?.id) }
    }

    public var tool: ToolContract? { selected.flatMap { catalog.tool($0) } }

    public var filtered: [(String, [ToolContract])] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return catalog.groups }
        return catalog.groups.compactMap { g, ts in
            let hit = ts.filter { $0.id.lowercased().contains(q) || $0.name.lowercased().contains(q) || $0.summary.lowercased().contains(q) }
            return hit.isEmpty ? nil : (g, hit)
        }
    }

    public func select(_ id: String?) {
        selected = id
        result = nil; pendingConfirm = nil; inputError = nil
        guard let t = tool else { inputText = "{}"; return }
        // The first fixture's input, else an empty object with the required keys.
        if let p = project, let f = ToolConformance.fixtures(t, project: p).first { inputText = f.input.pretty; return }
        inputText = Self.skeleton(t.input).pretty
    }

    static func skeleton(_ schema: JSONValue) -> JSONValue {
        var o: [String: JSONValue] = [:]
        for k in schema["required"]?.array.compactMap(\.string) ?? [] {
            let p = schema["properties"]?[k]
            switch p?["type"]?.string {
            case "array": o[k] = .array([.string("one"), .string("two")])
            case "object": o[k] = .object([:])
            case "boolean": o[k] = .bool(true)
            case "integer", "number": o[k] = .number(1)
            default: o[k] = .string(p?["enum"]?.array.first?.string ?? "")
            }
        }
        return .object(o)
    }

    public var safety: ToolSafety? { tool.map(ToolSafety.of) }

    /// Run the call. A call that needs a confirm asks first (`pendingConfirm`), unless `confirmed`.
    public func run(confirmed: Bool = false, answer: JSONValue? = nil) {
        guard let t = tool else { return }
        guard let d = inputText.data(using: .utf8), let input = try? JSONValue(data: d) else { inputError = "The input is not JSON."; return }
        inputError = nil
        if mode == .real, !confirmed, case .confirm(let why)? = safety, t.kind != .human { pendingConfirm = why; return }
        pendingConfirm = nil
        running = true
        let project = self.project, mode = self.mode
        Task.detached {
            let r = ToolRunner(project: project).call(t, input: input, mode: mode, confirmed: confirmed, answer: answer)
            await MainActor.run { self.result = r; self.running = false; if r.recordedTo != nil { self.reloadTests() } }
        }
    }

    public func answer(_ a: JSONValue) { run(confirmed: true, answer: a) }

    // MARK: Tests

    public func runTests(record: Bool = false) {
        guard let p = project else { return }
        testsRunning = true
        let cat = catalog
        Task.detached {
            let reps = ToolConformance.runAll(project: p, catalog: cat, runner: ToolRunner(project: p), record: record)
            await MainActor.run { self.reports = reps; self.testsRunning = false }
        }
    }
    func reloadTests() { if !reports.isEmpty { runTests() } }

    public func report(_ id: String) -> ToolConformanceReport? { reports.first { $0.tool == id } }

    // MARK: MCP

    public func importTools(_ s: MCPServer) {
        importing = s.id
        Task.detached {
            let r = MCPImportStore.importTools(s)
            await MainActor.run {
                self.importing = nil
                switch r {
                case .success(let imp): self.importNote[s.id] = "\(imp.tools.count) tool\(imp.tools.count == 1 ? "" : "s") imported from \(imp.serverName)"
                case .failure(let e): self.importNote[s.id] = e.message
                }
                self.reload()
            }
        }
    }

    public func importedTools(_ server: String) -> MCPImportStore.Imported? { imported.first { $0.server == server } }

    // MARK: Conversations

    public func replay(_ c: ConversationDesign, set: String? = nil) {
        guard let p = project else { return }
        let cat = catalog
        Task.detached {
            let runner = ToolRunner(project: p)
            let run = ConversationReplay.replay(c, turns: ConversationReplay.recordedTurns(project: p, id: c.id, set: set), catalog: cat) { t, input in
                // Safe reads run for real (they change nothing); anything that writes or leaves the Mac answers from its recording.
                runner.call(t, input: input, mode: ToolSafety.of(t).runsOnClick ? .real : .emulator)
            }
            await MainActor.run { self.replays[c.id + (set.map { "#" + $0 } ?? "")] = run }
        }
    }
}
