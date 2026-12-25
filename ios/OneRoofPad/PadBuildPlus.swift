import SwiftUI

// ONR-IPHONE · iPad parity with One Roof 2.2.6: the two places the Mac gained after iPad v7.
// Tools (BUILD, Mac 2.2.0 LAB-2982): the catalog of the open project (this project · built in · MCP servers ·
// connectors), MCP servers to import, conversation designs. Experiments (SANDBOX, LAB-3007): experiment files and
// every run the runner wrote (models × pass rate × cost, the frontier, the best model per request). Read-only, like
// the other studio places: trying a call, running tool tests, importing a server and running an experiment stay on
// the Mac (they run code or call models there). Needs helper 0.20.0 (bridge/buildplus.py).

// MARK: - What the helper sends

struct ToolRow: Codable, Hashable, Identifiable {
    let id: String
    let name: String
    let summary: String
    let version: String?
    let kind: String?
    let group: String
    let sideEffects: String?
    let approval: String?
    let cost: String?
    let file: String?
    let input: [String]?
}
struct ToolGroup: Codable, Hashable { let name: String; let tools: [ToolRow] }
struct MCPServerRow: Codable, Hashable, Identifiable { let id: String; let source: String; let kind: String; let command: String? }
struct MCPImportedRow: Codable, Hashable { let server: String; let name: String; let imported: String?; let source: String?; let tools: Int }
struct ConversationRow: Codable, Hashable, Identifiable { let id: String; let title: String; let steps: Int; let tools: [String] }
struct ToolFindingRow: Codable, Hashable { let ok: Bool; let tool: String; let message: String }
/// ProjectCenter's list on the Mac: the reference, the bundled example desks, your own projects (helper 0.20.0).
struct StudioProjectRow: Codable, Hashable, Identifiable { let id: String; let name: String; let path: String; let example: Bool?; let readOnly: Bool? }
struct ToolsPage: Codable {
    let project: String?
    let projects: [StudioProjectRow]?
    let projectId: String?
    let groups: [ToolGroup]
    let servers: [MCPServerRow]
    let imported: [MCPImportedRow]
    let conversations: [ConversationRow]
    let findings: [ToolFindingRow]
}

struct ExperimentFileRow: Codable, Hashable, Identifiable {
    let path: String
    let id: String
    let title: String
    let system: String
    let step: String
    let taskType: String
    let models: [String]
    let incumbent: String?
    let repeats: Int
    let maxUSD: Double?
    let source: String
}
struct ExperimentModelRow: Codable, Hashable {
    let model: String
    let passRate: Double?
    let invalidRate: Double?
    let fails: Int?
    let meanCost: Double?
    let totalCost: Double?
    let p50: Double?
    let p95: Double?
    let cells: Int?
    let scored: Int?
    let onFront: Bool
    let incumbent: Bool
}
struct ExperimentCandidate: Codable, Hashable { let model: String?; let passRate: Double?; let meanCost: Double? }
struct ExperimentRequestRow: Codable, Hashable { let request: String; let best: String?; let bestPassRate: Double?; let cheapestPassing: String?; let candidates: [ExperimentCandidate] }
struct ExperimentRunRow: Codable, Hashable, Identifiable {
    /// The run folder's name: unique (two runs of one experiment differ here), and what the detail route opens.
    let key: String
    let experimentId: String
    var id: String { key }
    let title: String
    let folder: String
    let system: String
    let step: String
    let taskType: String
    let incumbent: String?
    let repeats: Int
    let requests: Int
    let cells: Int?
    let scored: Int?
    let expected: Int
    let totalCost: Double?
    let quality: String?
    let generated: String?
    let front: [String]
    let models: [ExperimentModelRow]
    let mock: Bool
    let summarised: Bool
    let perRequest: [ExperimentRequestRow]?
    enum CodingKeys: String, CodingKey {
        case key, title, folder, system, step, taskType, incumbent, repeats, requests, cells, scored, expected, totalCost, quality,
             generated, front, models, mock, summarised, perRequest
        case experimentId = "id"
    }
    var stepKey: String { step.isEmpty ? taskType : step }
}
struct ExperimentsPage: Codable {
    let files: [ExperimentFileRow]
    let runs: [ExperimentRunRow]
    let dataDir: String?
    let projects: [StudioProjectRow]?
    let projectId: String?
}

extension BridgeClient {
    func tools(project: String?) async throws -> ToolsPage {
        try await request("GET", "/api/tools" + BuildPlus.projectQuery(project))
    }
    func experiments(project: String?) async throws -> ExperimentsPage {
        try await request("GET", "/api/experiments" + BuildPlus.projectQuery(project))
    }
    /// A run by its folder's name (ExperimentRunRow.key).
    func experimentRun(_ key: String) async throws -> ExperimentRunRow {
        var allowed = CharacterSet.urlPathAllowed; allowed.remove("/")
        return try await request("GET", "/api/experiments/" + (key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key))
    }
}

enum BuildPlus {
    static let helper = "0.20.0"
    /// Review R2: a query value keeps only RFC 3986's unreserved characters ("R&D", "C++" reach the helper whole).
    static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    static func projectQuery(_ project: String?) -> String {
        guard let p = project, !p.isEmpty else { return "" }
        return "?project=" + (p.addingPercentEncoding(withAllowedCharacters: unreserved) ?? p)
    }
    static func explain(_ error: Error) -> String { DeskError.explain(error).replacingOccurrences(of: DeskError.helperNeeded, with: helper) }
    static func sideColor(_ s: String?) -> Color {
        switch (s ?? "").lowercased() {
        case "none", "read": return .green
        case "write", "writes", "external", "send", "sends": return .orange   // oneroof:tools@1 says "write"
        default: return .gray
        }
    }
}

// MARK: - Tools

enum ToolsTab: String, CaseIterable { case catalog = "Catalog", tests = "Tests", mcp = "MCP servers", conversations = "Conversations" }

struct PadTools: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @AppStorage("padToolsTab") private var tab: ToolsTab = .catalog
    @AppStorage("padToolsProject") private var project = ""
    @State private var page: ToolsPage?
    @State private var picked: ToolRow?
    @State private var query = ""
    @State private var error: String?
    private var look: Look { Look(stored: lookName) }

    var body: some View {
        NavigationStack {
            List {
                Section { PlaceTabs(tab: $tab) }.listRowBackground(Color.clear)
                if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                if let page {
                    if let ps = page.projects, ps.count > 1 { ProjectPicker(projects: ps, project: $project) }
                    switch tab {
                    case .catalog: catalog(page)
                    case .tests: tests(page)
                    case .mcp: mcp(page)
                    case .conversations: conversations(page)
                    }
                } else if error == nil {
                    ProgressView()
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(look.window)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search tools")
            .navigationTitle("Tools")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await load() }
            .task(id: project) { await load() }
            .sheet(item: $picked) { t in NavigationStack { ToolDetail(tool: t) } }
        }
    }

    private func matches(_ t: ToolRow) -> Bool {
        query.isEmpty || t.id.localizedCaseInsensitiveContains(query) || t.name.localizedCaseInsensitiveContains(query) || t.summary.localizedCaseInsensitiveContains(query)
    }

    @ViewBuilder private func catalog(_ p: ToolsPage) -> some View {
        if let pr = p.project {
            Section { Label(pr, systemImage: "folder").font(.caption.monospaced()).foregroundStyle(look.text2) }
        }
        ForEach(p.groups, id: \.name) { g in
            let ts = g.tools.filter(matches)
            if !ts.isEmpty {
                Section("\(g.name.uppercased()) · \(ts.count)") {
                    ForEach(ts) { t in
                        Button { picked = t } label: { toolRow(t) }.buttonStyle(.plain)
                    }
                }
            }
        }
        Section { OnTheMac(text: "Try a call (real or emulator), editing a contract and Used by stay on the Mac (Tools).") }
    }

    private func toolRow(_ t: ToolRow) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(t.name).font(.callout.weight(.semibold)).foregroundStyle(look.text)
                Spacer()
                if let k = t.kind, !k.isEmpty { Pill(text: k.uppercased(), color: .blue) }
                if let s = t.sideEffects { Pill(text: s.uppercased(), color: BuildPlus.sideColor(s)) }
            }
            Text(t.id).font(.caption.monospaced()).foregroundStyle(look.text3)
            if !t.summary.isEmpty { Text(t.summary).font(.caption).foregroundStyle(look.text2).lineLimit(2) }
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder private func tests(_ p: ToolsPage) -> some View {
        Section("CONTRACT CHECKS") {
            if p.findings.isEmpty {
                Label("Every contract this iPad can read is well formed.", systemImage: "checkmark.seal").foregroundStyle(.green)
            }
            ForEach(p.findings, id: \.self) { f in
                Label { VStack(alignment: .leading) { Text(f.tool).font(.callout.monospaced()); Text(f.message).font(.caption).foregroundStyle(look.text2) } }
                icon: { Image(systemName: f.ok ? "checkmark.circle" : "xmark.octagon").foregroundStyle(f.ok ? .green : .red) }
            }
        }
        Section { OnTheMac(text: "Running each tool's fixtures (and recording them) runs code, so Tests › Run stays on the Mac.") }
    }

    @ViewBuilder private func mcp(_ p: ToolsPage) -> some View {
        Section("IMPORTED · \(p.imported.count)") {
            if p.imported.isEmpty { Text("No MCP server's tools imported yet.").foregroundStyle(look.text3) }
            ForEach(p.imported, id: \.server) { i in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(i.name).font(.callout.weight(.semibold))
                        Text(i.source ?? "").font(.caption.monospaced()).foregroundStyle(look.text3)
                    }
                    Spacer()
                    Text("\(i.tools) tool\(i.tools == 1 ? "" : "s")").font(.caption).foregroundStyle(look.text2)
                    Text(Studio.ago(i.imported)).font(.caption).foregroundStyle(look.text3)
                }
            }
        }
        Section("SERVERS ON THE MAC · \(p.servers.count)") {
            ForEach(p.servers.filter { query.isEmpty || $0.id.localizedCaseInsensitiveContains(query) }) { s in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(s.id).font(.callout.weight(.semibold))
                        Spacer()
                        Pill(text: s.kind.uppercased(), color: s.kind == "http" ? .blue : .purple)
                    }
                    Text(s.command ?? "").font(.caption.monospaced()).foregroundStyle(look.text2).lineLimit(1)
                    Text(s.source).font(.caption2).foregroundStyle(look.text3)
                }
            }
        }
        Section { OnTheMac(text: "Import starts the server and asks it for its tools, so it runs on the Mac (Tools › MCP servers › Import).") }
    }

    @ViewBuilder private func conversations(_ p: ToolsPage) -> some View {
        Section("CONVERSATION DESIGNS · \(p.conversations.count)") {
            if p.conversations.isEmpty { Text("This project has no conversations/ designs.").foregroundStyle(look.text3) }
            ForEach(p.conversations) { c in
                VStack(alignment: .leading, spacing: 3) {
                    Text(c.title).font(.callout.weight(.semibold))
                    Text("\(c.steps) steps · " + c.tools.joined(separator: ", ")).font(.caption.monospaced()).foregroundStyle(look.text2).lineLimit(2)
                }
            }
        }
        Section { OnTheMac(text: "Replay with recorded turns stays on the Mac (Tools › Conversations).") }
    }

    private func load() async {
        guard let c = model.client else { return }
        do {
            let p = try await c.tools(project: project)
            page = p; error = nil
            if let id = p.projectId, id != project { project = id }   // R2: the picker shows the project the data is from
        } catch { self.error = BuildPlus.explain(error) }
    }
}

struct ToolDetail: View {
    let tool: ToolRow
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        List {
            Section {
                Text(tool.summary.isEmpty ? "No summary." : tool.summary)
            }
            Section("CONTRACT") {
                LabeledContent("Id", value: tool.id)
                if let v = tool.version, !v.isEmpty { LabeledContent("Version", value: v) }
                LabeledContent("Group", value: tool.group)
                if let k = tool.kind, !k.isEmpty { LabeledContent("Kind", value: k) }
                if let s = tool.sideEffects { LabeledContent("Side effects", value: s) }
                if let a = tool.approval, !a.isEmpty { LabeledContent("Approval", value: a) }
                if let c = tool.cost, !c.isEmpty { LabeledContent("Cost", value: c) }
                if let f = tool.file { LabeledContent("File", value: f) }
            }
            if let i = tool.input, !i.isEmpty {
                Section("INPUT") { ForEach(i, id: \.self) { Text($0).font(.callout.monospaced()) } }
            }
            Section { OnTheMac(text: "Try a call and Used by are on the Mac's Tools page.") }
        }
        .navigationTitle(tool.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
}

// MARK: - Experiments

struct PadExperiments: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @AppStorage("padToolsProject") private var project = ""   // one open project for the BUILD/SANDBOX places, as on the Mac
    @State private var page: ExperimentsPage?
    @State private var error: String?
    private var look: Look { Look(stored: lookName) }

    var body: some View {
        NavigationStack {
            List {
                if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                if let page {
                    if let ps = page.projects, ps.count > 1 { ProjectPicker(projects: ps, project: $project) }
                    Section("RUNS · \(page.runs.count)") {
                        if page.runs.isEmpty { Text("No experiment has run on this Mac yet.").foregroundStyle(look.text3) }
                        ForEach(page.runs) { r in
                            NavigationLink { ExperimentRunView(key: r.key, first: r) } label: { runRow(r) }
                        }
                    }
                    Section("EXPERIMENT FILES · \(page.files.count)") {
                        ForEach(page.files) { f in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(f.title).font(.callout.weight(.semibold))
                                    Spacer()
                                    Pill(text: f.source.uppercased(), color: f.source == "example" ? .gray : .blue)
                                }
                                Text("\(f.system) · \(f.step.isEmpty ? f.taskType : f.step) · \(f.models.count) models × \(f.repeats)"
                                     + (f.maxUSD.map { " · cap $" + String(format: "%.2f", $0) } ?? ""))
                                    .font(.caption).foregroundStyle(look.text2)
                                Text(f.path).font(.caption2.monospaced()).foregroundStyle(look.text3).lineLimit(1)
                            }
                        }
                    }
                    Section { OnTheMac(text: "Plan (live prices), Run under a hard budget cap, Score and Export for Train stay on the Mac (Experiments).") }
                } else if error == nil {
                    ProgressView()
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(look.window)
            .navigationTitle("Experiments")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await load() }
            .task(id: project) { await load() }
        }
    }

    private func runRow(_ r: ExperimentRunRow) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(r.title).font(.callout.weight(.semibold)).foregroundStyle(look.text)
                Spacer()
                if r.mock { Pill(text: "MOCK", color: .gray) }
                Text(Studio.ago(r.generated)).font(.caption).foregroundStyle(look.text3)
            }
            Text("\(r.system) · \(r.stepKey) · \(r.requests) requests × \(r.models.count) models × \(r.repeats)").font(.caption).foregroundStyle(look.text2)
            HStack(spacing: 10) {
                Text("\(r.scored ?? 0)/\(r.expected) scored")
                if let c = r.totalCost { Text(Studio.money(c)) }
                if let best = r.models.filter(\.onFront).max(by: { ($0.passRate ?? 0) < ($1.passRate ?? 0) }) {
                    Text("best on the frontier: \(best.model) \(Studio.pct(best.passRate))").lineLimit(1)
                }
            }
            .font(.caption.monospacedDigit()).foregroundStyle(look.text2)
        }
    }

    private func load() async {
        guard let c = model.client else { return }
        do {
            let p = try await c.experiments(project: project)
            page = p; error = nil
            if let id = p.projectId, id != project { project = id }   // R2: the picker shows the project the data is from
        } catch { self.error = BuildPlus.explain(error) }
    }
}

struct ExperimentRunView: View {
    let key: String
    let first: ExperimentRunRow
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @State private var run: ExperimentRunRow?
    @State private var failed: String?
    private var look: Look { Look(stored: lookName) }

    var body: some View {
        let r = run ?? first
        List {
            Section {
                LabeledContent("Step", value: "\(r.system) · \(r.stepKey)")
                LabeledContent("Grid", value: "\(r.requests) requests × \(r.models.count) models × \(r.repeats)")
                LabeledContent("Scored", value: "\(r.scored ?? 0) of \(r.expected)")
                LabeledContent("Quality", value: r.quality ?? "–")
                LabeledContent("Cost", value: r.totalCost.map { String(format: "$%.4f", $0) } ?? "–")
                if r.mock { Label("Every model is a free offline stand-in: these numbers say nothing about models.", systemImage: "info.circle").font(.caption) }
            }
            Section("MODELS · ★ ON THE FRONTIER") {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                    GridRow {
                        Text("Model"); Text("Pass"); Text("Invalid"); Text("Mean $"); Text("p50 s"); Text("p95 s")
                    }
                    .font(.caption.weight(.bold)).foregroundStyle(look.text2)
                    ForEach(r.models.sorted { ($0.passRate ?? 0) > ($1.passRate ?? 0) }, id: \.model) { m in
                        GridRow {
                            HStack(spacing: 4) {
                                if m.onFront { Image(systemName: "star.fill").foregroundStyle(.yellow) }
                                Text(m.model).lineLimit(1)
                                if m.incumbent { Pill(text: "INCUMBENT", color: .blue) }
                            }
                            Text(Studio.pct(m.passRate)).fontWeight(.semibold)
                            Text(Studio.pct(m.invalidRate))
                            Text(m.meanCost.map { String(format: "%.6f", $0) } ?? "–")
                            Text(m.p50.map { String(format: "%.2f", $0) } ?? "–")
                            Text(m.p95.map { String(format: "%.2f", $0) } ?? "–")
                        }
                        .font(.callout.monospacedDigit())
                    }
                }
            }
            if let per = run?.perRequest, !per.isEmpty {
                Section("BEST MODEL PER REQUEST · \(per.count)") {
                    ForEach(per, id: \.request) { q in
                        HStack {
                            Text(q.request).font(.callout.monospaced()).frame(width: 90, alignment: .leading)
                            Text(q.best ?? "–").font(.callout).lineLimit(1)
                            Spacer()
                            Text(Studio.pct(q.bestPassRate)).font(.callout.monospacedDigit())
                            if let ch = q.cheapestPassing, ch != q.best { Text("cheapest: \(ch)").font(.caption).foregroundStyle(look.text3).lineLimit(1) }
                        }
                    }
                }
            }
            if let failed { Label(failed, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            Section { Text(r.folder).font(.caption.monospaced()).foregroundStyle(look.text3) }
        }
        .navigationTitle(r.title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard let c = model.client else { return }
            do { run = try await c.experimentRun(key); failed = nil } catch { failed = "The run's detail did not load: " + BuildPlus.explain(error) }
        }
    }
}


/// The project the BUILD/SANDBOX places read (the Mac's ProjectCenter: reference, example desks, your projects).
struct ProjectPicker: View {
    let projects: [StudioProjectRow]
    @Binding var project: String
    var body: some View {
        Section {
            Picker("Project", selection: $project) {
                ForEach(projects) { p in Text(p.name + (p.example == true ? " (example)" : "")).tag(p.id) }
            }
        }
    }
}
