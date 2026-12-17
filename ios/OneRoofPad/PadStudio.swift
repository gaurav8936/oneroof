import SwiftUI

// LAB-2874 · iPad v4 · the studio's BUILD places, as the Mac shows them (One Roof 2.1.3): Intake (the contract with
// the customer: use cases, intents, data classes, control), Factory (the recipe library with each recipe's record,
// runs in flight and past, the system's cases and review queue), Agents (the kind × agent·model matrix from 30 days
// of transcripts, and the records), Evals (results per task and model, runs, the benchmarks to explore) and Train
// (jobs, datasets, the model registry). Read-only: starting a run, an eval or a job, and editing a recipe or the
// contract, stay on the Mac (they open sessions and worktrees there). Needs helper 0.13.0 (bridge/studio.py).

// MARK: - What the helper sends

struct StudioSystemRow: Codable, Hashable {
    let id: String
    let name: String?
    let url: String
    let placement: String?
    let up: Bool
}

struct UseCase: Codable, Hashable, Identifiable {
    let id: String
    let title: String?
    let description: String?
    let recipe: String?
    let channels: [String]?
    let enabled: Bool?
    let dataClass: String?
    enum CodingKeys: String, CodingKey { case id, title, description, recipe, channels, enabled, dataClass = "data_class" }
}

struct Intent: Codable, Hashable, Identifiable {
    let id: String
    let useCase: String?
    let risk: String?
    let restricted: Bool?
    let description: String?
    let examples: [String]?
    enum CodingKeys: String, CodingKey { case id, risk, restricted, description, examples, useCase = "use_case" }
}

struct IntakePage: Codable {
    let systems: [StudioSystemRow]
    let system: String?
    let note: String?
    let useCases: [UseCase]?
    let intents: [Intent]?
    let control: JSONValue?
    let failed: [String]?
}

struct RecipeRoleRow: Codable, Hashable { let name: String; let agent: String?; let model: String?; let does: String? }
struct RecipeFinish: Codable, Hashable { let check: String; let result: String }
struct RecipeBudgetRow: Codable, Hashable { let minutes: Int?; let dollars: Double?; let rounds: Int?; let maxParallel: Int? }
struct RecipeStatsRow: Codable, Hashable { let runs: Int; let finished: Int; let passed: Int; let passRate: Double?; let dollarsPerPass: Double? }
struct RecipeRow: Codable, Hashable, Identifiable {
    let id: String
    let name: String
    let summary: String?
    let patternTitle: String?
    let steps: String?
    let agents: [String]?
    let roles: [RecipeRoleRow]
    let finishLine: RecipeFinish?
    let budget: RecipeBudgetRow?
    let builtIn: Bool?
    let stats: RecipeStatsRow?
}
struct FactoryRunRow: Codable, Hashable, Identifiable {
    let id: String
    let recipeId: String?
    let recipeName: String?
    let status: String?
    let startedAt: String?
    let finishedAt: String?
    let round: Int?
    let outcome: String?
    let delivered: String?
    let dollars: Double?
    let task: String?
    let ticket: String?
}
struct CaseRow: Codable, Hashable, Identifiable {
    let id: String
    let createdAt: Double?
    let channel: String?
    let text: String?
    let decision: String?
    let useCase: String?
    let recipe: String?
    let state: String?
    let steps: Int?
    enum CodingKeys: String, CodingKey { case id, channel, text, decision, recipe, state, steps, createdAt = "created_at", useCase = "use_case" }
}
struct CaseDecision: Codable { let ok: Bool; let decision: String? }
struct FactoryPage: Codable {
    let recipes: [RecipeRow]
    let skipped: [String]
    let runs: [FactoryRunRow]
    let inFlight: [FactoryRunRow]
    let systems: [StudioSystemRow]
    let system: String?
    let cases: [CaseRow]?
    let reviewQueue: [CaseRow]?
}

struct MatrixCell: Codable, Hashable {
    let records: Int
    let finished: Int
    let finishRate: Double
    let enough: Bool
    let medianTokens: Int
    let medianActiveMinutes: Double
    let ownerTurnsPerRecord: Double
}
struct MatrixRow: Codable, Hashable, Identifiable { let kind: String; let title: String; let cells: [String: MatrixCell]; let best: String?; var id: String { kind } }
struct WorkRecordRow: Codable, Hashable, Identifiable {
    let id: String
    let agent: String?
    let model: String?
    let kind: String?
    let ask: String?
    let end: String?
    let activeMinutes: Double?
    let tokens: Int?
    let ownerTurns: Int?
    let toolCalls: Int?
    let tickets: [String]?
    let cwd: String?
    let endedOnAnswer: Bool?
}
struct AgentsPage: Codable { let days: Int; let records: Int; let columns: [String]; let rows: [MatrixRow]; let minRecords: Int; let recent: [WorkRecordRow] }

struct EvalScore: Codable, Hashable { let scorer: String?; let metric: String; let value: Double? }
struct EvalRunRow: Codable, Hashable, Identifiable {
    let id: String
    let task: String?
    let model: String?
    let agent: String?
    let status: String?
    let started: String?
    let cost: Double?
    let samplesDone: Int?
    let samplesTotal: Int?
    let setName: String?
    let error: String?
    let scores: [EvalScore]
    enum CodingKeys: String, CodingKey {
        case id, task, model, agent, status, started, cost, error, scores
        case samplesDone = "samples_done", samplesTotal = "samples_total", setName = "set_name"
    }
}
struct LeaderModel: Codable, Hashable { let model: String; let value: Double? }
struct Leader: Codable, Hashable, Identifiable { let task: String; let models: [LeaderModel]; var id: String { task } }
struct BenchGroup: Codable, Hashable { let name: String; let count: Int }
struct Benchmark: Codable, Hashable, Identifiable {
    let folder: String?
    let title: String?
    let group: String?
    let description: String?
    let sandbox: Bool?
    let internet: Bool?
    var id: String { folder ?? title ?? "?" }
}
struct BenchCatalog: Codable { let count: Int; let groups: [BenchGroup]; let benchmarks: [Benchmark] }
struct EvalsPage: Codable { let runs: [EvalRunRow]; let counts: [String: Int]; let leaders: [Leader]; let catalog: BenchCatalog? }

struct TrainJobRow: Codable, Hashable, Identifiable {
    let id: String
    let title: String?
    let template: String?
    let status: String?
    let startedAt: String?
    let dataset: String?
    let dataClass: String?
    let budgetDollars: Double?
    let metrics: [String: Double]?
}
struct DatasetRow: Codable, Hashable {
    let name: String
    let hash: String?
    let items: Int?
    let dataClass: String?
    let createdAt: String?
}
struct ModelRow: Codable, Hashable {
    let name: String
    let version: Int
    let artifact: String?
    let dataset: String?
    let exams: [String: Double]?
    let createdAt: String?
}
struct TrainPage: Codable { let jobs: [TrainJobRow]; let datasets: [DatasetRow]; let models: [ModelRow]; let note: String? }

extension BridgeClient {
    private static func systemQuery(_ id: String?) -> String {
        guard let id, !id.isEmpty else { return "" }
        return "?system=" + (id.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? id)
    }
    func studioIntake(system: String?) async throws -> IntakePage { try await request("GET", "/api/studio/intake" + Self.systemQuery(system)) }
    func studioFactory(system: String?) async throws -> FactoryPage { try await request("GET", "/api/studio/factory" + Self.systemQuery(system)) }
    func studioAgents(days: Int = 30) async throws -> AgentsPage { try await request("GET", "/api/studio/agents?days=\(days)") }
    func studioEvals() async throws -> EvalsPage { try await request("GET", "/api/studio/evals") }
    func studioTrain() async throws -> TrainPage { try await request("GET", "/api/studio/train") }
    /// LAB-2884 · a reviewer's answer to a case in the review queue (helper 0.16.0).
    func decideCase(_ id: String, _ decision: String, system: String?) async throws -> CaseDecision {
        var body: [String: Any] = ["decision": decision]
        if let system, !system.isEmpty { body["system"] = system }
        return try await request("POST", "/api/studio/cases/\(id)/decision", body: body)
    }
}

// MARK: - Shared pieces

enum Studio {
    static let helper = "0.13.0"
    static func explain(_ error: Error) -> String { DeskError.explain(error).replacingOccurrences(of: DeskError.helperNeeded, with: helper) }
    static func pct(_ v: Double?) -> String { v.map { "\(Int(($0 * 100).rounded()))%" } ?? "–" }
    static func money(_ v: Double?) -> String { v.map { $0 < 1 ? String(format: "$%.2f", $0) : String(format: "$%.0f", $0) } ?? "–" }
    static func tokens(_ n: Int) -> String {
        n >= 1_000_000 ? String(format: "%.1fM", Double(n) / 1_000_000) : n >= 1000 ? "\(n / 1000)k" : "\(n)"
    }
    /// An ISO date as "3 days ago".
    static func ago(_ iso: String?) -> String {
        guard let iso else { return "" }
        let f = ISO8601DateFormatter()
        var d = f.date(from: iso)
        if d == nil { f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; d = f.date(from: iso) }
        if d == nil { f.formatOptions = [.withFullDate]; d = f.date(from: String(iso.prefix(10))) }
        return d.map { $0.formatted(.relative(presentation: .named)) } ?? String(iso.prefix(16))
    }
    static func statusColor(_ s: String?) -> Color {
        switch (s ?? "").lowercased() {
        case "passed", "done", "ok", "succeeded": return .green
        case "failed", "error", "cancelled", "interrupted": return .red
        case "running", "routed", "started": return .blue
        case "review", "waitinggate", "held", "escalated": return .orange
        default: return .gray
        }
    }
}

/// A segmented tab bar for a place, kept per place.
struct PlaceTabs<T: Hashable & RawRepresentable & CaseIterable>: View where T.RawValue == String, T.AllCases: RandomAccessCollection {
    @Binding var tab: T
    var body: some View {
        Picker("", selection: $tab) { ForEach(T.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
            .pickerStyle(.segmented)
    }
}

struct Pill: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text).font(.caption2.weight(.bold)).lineLimit(1).fixedSize()
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.16)))
            .foregroundStyle(color)
    }
}

/// The system a place reads, with a menu to pick another; "not running" says how to start Acme Lab.
private struct SystemHeader: View {
    let systems: [StudioSystemRow]
    let chosen: String?
    let look: Look
    let pick: (String) -> Void
    var body: some View {
        let s = systems.first { $0.id == chosen }
        HStack(spacing: 10) {
            Circle().fill(s?.up == true ? .green : .gray).frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 1) {
                Text(s?.name ?? "No system running").font(.headline).foregroundStyle(look.text)
                Text(s.map { "\($0.url) · \($0.placement ?? "")" } ?? "Start Acme Lab on the Mac: docker compose up in its repo")
                    .font(.caption.monospaced()).foregroundStyle(look.text3).lineLimit(1)
            }
            Spacer()
            if systems.count > 1 {
                Menu {
                    ForEach(systems, id: \.id) { r in
                        Button { pick(r.id) } label: { Label(r.name ?? r.url, systemImage: r.up ? "circle.fill" : "circle") }
                            .disabled(!r.up)
                    }
                } label: { Label("System", systemImage: "server.rack") }
            }
        }
    }
}

struct OnTheMac: View {
    let text: String
    var body: some View { Label(text, systemImage: "desktopcomputer").font(.caption).foregroundStyle(.secondary) }
}

// MARK: - Intake

enum IntakeTab: String, CaseIterable {   // ONR-100: Examples, Preview, Capabilities
    case overview = "Overview", useCases = "Use cases", intents = "Intents", control = "Control", examples = "Examples", preview = "Preview", capabilities = "Capabilities"
}

struct PadIntake: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @AppStorage("padIntakeTab") private var tab: IntakeTab = .overview
    @AppStorage("padStudioSystem") private var systemId = ""
    @State private var page: IntakePage?
    @State private var error: String?
    private var look: Look { Look(stored: lookName) }

    var body: some View {
        NavigationStack {
            List {
                Section { PlaceTabs(tab: $tab) }.listRowBackground(Color.clear)
                if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                if let page {
                    Section("SYSTEM") {
                        SystemHeader(systems: page.systems, chosen: page.system, look: look) { systemId = $0 }
                        if let note = page.note { Text(note).font(.callout).foregroundStyle(look.text2) }
                        if let f = page.failed, !f.isEmpty { Text("Did not answer: " + f.joined(separator: ", ")).font(.caption).foregroundStyle(.orange) }
                    }
                    if page.system != nil || [.examples, .preview, .capabilities].contains(tab) { content(page) }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(look.window)
            .navigationTitle("Intake")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await load() }
            .task(id: systemId) { await load() }
        }
    }

    @ViewBuilder private func content(_ p: IntakePage) -> some View {
        let cases = p.useCases ?? [], intents = p.intents ?? []
        switch tab {
        case .examples:   // ONR-100 · Intake › Examples (PadBuildParked.swift)
            PadIntakeExamplesSections(system: systemId)
        case .preview:
            PadIntakePreviewSections(system: systemId).id(systemId)   // review R1/R2: fresh state per system
        case .capabilities:
            PadCapabilitySections(place: "intake", system: systemId)
        case .overview:
            Section("THE CONTRACT") {
                LabeledContent("Use cases", value: "\(cases.filter { $0.enabled != false }.count) on · \(cases.count) in all")
                LabeledContent("Intents", value: "\(intents.count) · \(intents.filter { $0.restricted == true }.count) restricted")
                LabeledContent("Data classes", value: Set(cases.compactMap(\.dataClass)).sorted().joined(separator: " · "))
                if let c = p.control?.raw as? [String: Any] {
                    if let k = c["kill_switch"] as? Bool { LabeledContent("Kill switch", value: k ? "ON: the system refuses everything" : "off") }
                    if let t = c["intent_threshold"] as? Double { LabeledContent("Intent threshold", value: String(format: "%.2f", t)) }
                }
            }
            Section { OnTheMac(text: "Editing the contract, Examples, Preview and the contract board stay on the Mac (Intake).") }
        case .useCases:
            Section("USE CASES") {
                ForEach(cases) { u in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(u.title ?? u.id).font(.headline).foregroundStyle(look.text)
                            Spacer()
                            if let d = u.dataClass { Pill(text: d.uppercased(), color: d == "restricted" ? .red : d == "confidential" ? .orange : .green) }
                            Pill(text: u.enabled == false ? "OFF" : "ON", color: u.enabled == false ? .gray : .blue)
                        }
                        if let d = u.description { Text(d).font(.callout).foregroundStyle(look.text2) }
                        HStack(spacing: 8) {
                            if let r = u.recipe { Label(r, systemImage: "rectangle.3.group").font(.caption.monospaced()) }
                            if let ch = u.channels, !ch.isEmpty { Label(ch.joined(separator: " · "), systemImage: "arrow.down.to.line").font(.caption) }
                        }
                        .foregroundStyle(look.text3)
                    }
                    .padding(.vertical, 2)
                }
            }
        case .intents:
            let byCase = Dictionary(grouping: intents) { $0.useCase ?? "other" }
            ForEach(byCase.keys.sorted(), id: \.self) { k in
                Section((cases.first { $0.id == k }?.title ?? k).uppercased()) {
                    ForEach(byCase[k] ?? []) { i in
                        DisclosureGroup {
                            ForEach(i.examples ?? [], id: \.self) { e in Text("“\(e)”").font(.callout).foregroundStyle(look.text2) }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(i.id).font(.callout.monospaced().weight(.semibold)).foregroundStyle(look.text)
                                    if let r = i.risk { Pill(text: r.uppercased(), color: r == "high" ? .red : r == "medium" ? .orange : .green) }
                                    if i.restricted == true { Pill(text: "RESTRICTED", color: .red) }
                                }
                                if let d = i.description { Text(d).font(.caption).foregroundStyle(look.text2) }
                            }
                        }
                    }
                }
            }
        case .control:
            Section("CONTROL") {
                Text(p.control?.pretty ?? "The system did not answer /control.").font(.caption.monospaced()).foregroundStyle(look.text).textSelection(.enabled)
            }
        }
    }

    private func load() async {
        guard let c = model.client else { return }
        do { page = try await c.studioIntake(system: systemId.isEmpty ? nil : systemId); error = nil } catch { self.error = Studio.explain(error) }
    }
}

// MARK: - Factory

enum FactoryTab: String, CaseIterable { case recipes = "Recipes", canvas = "Canvas", runs = "Runs", agentRuns = "Agent runs", cases = "Cases", review = "Review queue", capabilities = "Capabilities" }   // ONR-96: Agent runs · ONR-100: Capabilities

struct PadFactory: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @AppStorage("padFactoryTab") private var tab: FactoryTab = .recipes
    @AppStorage("padStudioSystem") private var systemId = ""
    @State private var page: FactoryPage?
    @State private var error: String?
    @State private var deciding: String?
    @State private var decided: String?
    private var look: Look { Look(stored: lookName) }

    var body: some View {
        NavigationStack {
          VStack(spacing: 0) {
            PlaceTabs(tab: $tab).padding(.horizontal).padding(.vertical, 8)
            if tab == .canvas { PadWorkbench() } else {
            List {
                if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                if let page { content(page) }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            }
          }
            .background(look.window)
            .navigationTitle("Factory")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await load() }
            .task(id: systemId) { await load() }
        }
    }

    @ViewBuilder private func content(_ p: FactoryPage) -> some View {
        switch tab {
        case .recipes, .canvas:
            let groups = Dictionary(grouping: p.recipes) { $0.patternTitle ?? "Other" }
            ForEach(groups.keys.sorted(), id: \.self) { g in
                Section(g.uppercased()) { ForEach(groups[g] ?? []) { recipe($0) } }
            }
            if !p.skipped.isEmpty { Section("NOT READ") { ForEach(p.skipped, id: \.self) { Text($0).font(.caption) } } }
            Section { OnTheMac(text: "Run on a task, Rehearse and the recipe editor stay on the Mac (Factory): a run opens worktrees and sessions there.") }
        case .agentRuns:   // ONR-96 · Factory › Agent runs (PadBuildMore.swift)
            PadDesignRunSections()
        case .capabilities:   // ONR-100 (PadBuildParked.swift)
            PadCapabilitySections(place: "factory", system: systemId)
        case .runs:
            Section("IN FLIGHT") {
                if p.inFlight.isEmpty { Text("Nothing running.").foregroundStyle(look.text3) }
                ForEach(p.inFlight) { run($0) }
            }
            Section("PAST RUNS") {
                let past = p.runs.filter { r in !p.inFlight.contains { $0.id == r.id } }
                if past.isEmpty { Text("No recipe has run yet on this Mac.").foregroundStyle(look.text3) }
                ForEach(past) { run($0) }
            }
        case .cases, .review:
            Section("SYSTEM") { SystemHeader(systems: p.systems, chosen: p.system, look: look) { systemId = $0 } }
            let list = (tab == .cases ? p.cases : p.reviewQueue) ?? []
            Section(tab == .cases ? "NEWEST CASES" : "WAITING FOR A REVIEWER") {
                if p.system == nil { Text("Cases come from a running system.").foregroundStyle(look.text3) }
                else if list.isEmpty { Text(tab == .cases ? "No cases yet." : "Nothing waits for a reviewer.").foregroundStyle(look.text3) }
                ForEach(list) { c in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Pill(text: (c.state ?? c.decision ?? "?").uppercased(), color: Studio.statusColor(c.state))
                            Text(c.useCase ?? "").font(.caption.weight(.semibold)).foregroundStyle(look.text2)
                            Spacer()
                            if let t = c.createdAt { Text(Date(timeIntervalSince1970: t).formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(look.text3) }
                        }
                        Text(c.text ?? c.id).font(.callout).foregroundStyle(look.text).lineLimit(3)
                        HStack(spacing: 8) {
                            if let r = c.recipe { Text(r).font(.caption.monospaced()) }
                            if let ch = c.channel { Text("via \(ch)").font(.caption) }
                            if let s = c.steps, s > 0 { Text("\(s) steps").font(.caption) }
                        }
                        .foregroundStyle(look.text3)
                        if tab == .review { decideRow(c) }
                    }
                }
            }
            if tab == .review {
                if let decided { Section { Label(decided, systemImage: "checkmark.seal").foregroundStyle(.green) } }
                Section { OnTheMac(text: "Each answer asks for Face ID and is in the helper's activity log. The case's full warrant and citations are on the Mac (Factory › Review queue).") }
            }
        }
    }

    /// LAB-2884 · Approve, Correct, Reject, Escalate: as on the Mac, each behind Face ID.
    private func decideRow(_ c: CaseRow) -> some View {
        HStack(spacing: 8) {
            ForEach([("approve", "checkmark", Color.green), ("correct", "pencil", Color.blue), ("reject", "xmark", Color.red), ("escalate", "arrow.up.forward", Color.orange)], id: \.0) { d, icon, color in
                Button {
                    Task { await decide(c, d) }
                } label: {
                    Label(d.capitalized, systemImage: icon).font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered).tint(color)
                .disabled(deciding != nil)
            }
            if deciding == c.id { ProgressView().controlSize(.small) }
        }
        .padding(.top, 4)
    }

    private func decide(_ c: CaseRow, _ d: String) async {
        guard let client = model.client else { return }
        if case .failure(let e) = await Guarded.confirm("\(d.capitalized) case \(c.id)") { error = e.message; return }
        deciding = c.id
        defer { deciding = nil }
        do {
            _ = try await client.decideCase(c.id, d, system: systemId.isEmpty ? nil : systemId)
            decided = "\(c.id): \(d)"
            await load()
        } catch { self.error = Studio.explain(error).replacingOccurrences(of: Studio.helper, with: "0.16.0") }
    }

    private func recipe(_ r: RecipeRow) -> some View {
        DisclosureGroup {
            if let s = r.steps { Text(s).font(.caption).foregroundStyle(look.text2) }
            ForEach(r.roles, id: \.name) { role in
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(role.name) · \(role.agent ?? "?")\(role.model.map { " · \($0)" } ?? "")").font(.caption.monospaced().weight(.semibold)).foregroundStyle(look.text)
                    if let d = role.does { Text(d).font(.caption).foregroundStyle(look.text2) }
                }
            }
            if let f = r.finishLine { LabeledContent("Finish line", value: "\(f.check) → \(f.result.uppercased())").font(.caption) }
            if let b = r.budget {
                LabeledContent("Budget", value: "\(b.minutes ?? 0) min · \(Studio.money(b.dollars))\((b.rounds ?? 1) > 1 ? " · \(b.rounds!) rounds" : "")\((b.maxParallel ?? 1) > 1 ? " · \(b.maxParallel!) in parallel" : "")").font(.caption)
            }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(r.name).font(.headline).foregroundStyle(look.text)
                    if r.builtIn == false { Pill(text: "YOURS", color: look.accent) }
                    Spacer()
                    if let s = r.stats, s.runs > 0 {
                        Text("\(s.runs) runs · \(Studio.pct(s.passRate)) pass · \(Studio.money(s.dollarsPerPass))/pass").font(.caption.monospacedDigit()).foregroundStyle(look.text2)
                    }
                }
                if let s = r.summary { Text(s).font(.callout).foregroundStyle(look.text2) }
                if let a = r.agents { Text(a.joined(separator: " + ")).font(.caption.monospaced()).foregroundStyle(look.text3) }
            }
        }
    }

    private func run(_ r: FactoryRunRow) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Pill(text: (r.status ?? "?").uppercased(), color: Studio.statusColor(r.status))
                Text(r.recipeName ?? r.recipeId ?? "").font(.caption.weight(.semibold)).foregroundStyle(look.text2)
                Spacer()
                Text(Studio.ago(r.startedAt)).font(.caption).foregroundStyle(look.text3)
            }
            Text([r.ticket, r.task].compactMap { $0 }.joined(separator: " · ")).font(.callout).foregroundStyle(look.text).lineLimit(2)
            HStack(spacing: 8) {
                if let d = r.dollars { Text(Studio.money(d)) }
                if let n = r.round, n > 1 { Text("round \(n)") }
                if let o = r.outcome { Text(o).lineLimit(1) }
            }
            .font(.caption).foregroundStyle(look.text3)
        }
    }

    private func load() async {
        guard let c = model.client else { return }
        do { page = try await c.studioFactory(system: systemId.isEmpty ? nil : systemId); error = nil } catch { self.error = Studio.explain(error) }
    }
}

// MARK: - Agents

enum AgentsTab: String, CaseIterable {   // ONR-100: Architecture, Agents, Models, Capabilities (the Mac's Agents tabs)
    case matrix = "Matrix", architecture = "Architecture", agents = "Agents", records = "Records", models = "Models", capabilities = "Capabilities"
}

struct PadAgents: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @AppStorage("padAgentsTab") private var tab: AgentsTab = .matrix
    @State private var page: AgentsPage?
    @State private var kind = ""
    @State private var error: String?
    private var look: Look { Look(stored: lookName) }

    var body: some View {
        NavigationStack {
            List {
                Section { PlaceTabs(tab: $tab) }.listRowBackground(Color.clear)
                if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                if let page {
                    switch tab {
                    case .matrix: matrix(page)
                    case .records: records(page)
                    case .architecture: PadArchitectureSections(show: .architecture)   // ONR-100 (PadBuildParked.swift)
                    case .agents: PadArchitectureSections(show: .agents)
                    case .models: PadArchitectureSections(show: .models)
                    case .capabilities: PadCapabilitySections(place: "agents")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(look.window)
            .navigationTitle("Agents")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await load() }
            .task { await load() }
        }
    }

    @ViewBuilder private func matrix(_ p: AgentsPage) -> some View {
        Section {
            ScrollView(.horizontal) {
                Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 6) {
                    GridRow {
                        Text("KIND").font(.caption2.weight(.bold)).foregroundStyle(look.text3).frame(width: 110, alignment: .leading)
                        ForEach(p.columns, id: \.self) { c in
                            Text(c).font(.caption2.weight(.bold)).foregroundStyle(look.text2).lineLimit(2).frame(width: 150, alignment: .leading)
                        }
                    }
                    ForEach(p.rows) { row in
                        GridRow {
                            Text(row.title).font(.callout.weight(.semibold)).foregroundStyle(look.text).frame(width: 110, alignment: .leading)
                            ForEach(p.columns, id: \.self) { c in cell(row.cells[c], best: row.best == c) }
                        }
                    }
                }
                .padding(.vertical, 6)
            }
        } header: {
            Text("THE LAST \(p.days) DAYS · \(p.records) RECORDS")
        } footer: {
            Text("Each cell: finish rate (the session ended on an answer), median tokens and active minutes. A cell needs \(p.minRecords) records before it can be the best in its row (outlined). Accept rates, from the tickets' states, are on the Mac.").font(.caption)
        }
        Section { OnTheMac(text: "Agent definitions and the agent builder stay on the Mac (Agents).") }
    }

    @ViewBuilder private func cell(_ c: MatrixCell?, best: Bool) -> some View {
        if let c {
            VStack(alignment: .leading, spacing: 2) {
                Text(Studio.pct(c.finishRate)).font(.headline.monospacedDigit()).foregroundStyle(c.enough ? look.text : look.text3)
                Text("\(Studio.tokens(c.medianTokens)) tok · \(Int(c.medianActiveMinutes.rounded())) min").font(.caption2.monospacedDigit()).foregroundStyle(look.text2)
                Text("\(c.records) rec · \(String(format: "%.1f", c.ownerTurnsPerRecord)) turns").font(.caption2.monospacedDigit()).foregroundStyle(look.text3)
            }
            .padding(8)
            .frame(width: 150, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(look.chip.opacity(c.enough ? 1 : 0.5)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(best ? look.accent : .clear, lineWidth: 2))
        } else {
            Text("–").foregroundStyle(look.text3).frame(width: 150)
        }
    }

    @ViewBuilder private func records(_ p: AgentsPage) -> some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    kindChip("All", "")
                    ForEach(p.rows) { kindChip($0.title, $0.kind) }
                }
            }
        }
        .listRowBackground(Color.clear)
        Section("NEWEST") {
            ForEach(p.recent.filter { kind.isEmpty || $0.kind == kind }) { r in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text("\(r.agent ?? "") · \(r.model ?? "")").font(.caption.monospaced().weight(.semibold)).foregroundStyle(look.text2)
                        if let k = r.kind { Pill(text: k.uppercased(), color: look.accent) }
                        if r.endedOnAnswer == true { Pill(text: "FINISHED", color: .green) }
                        Spacer()
                        Text(Studio.ago(r.end)).font(.caption).foregroundStyle(look.text3)
                    }
                    Text(r.ask ?? "").font(.callout).foregroundStyle(look.text).lineLimit(2)
                    HStack(spacing: 10) {
                        Text("\(Int((r.activeMinutes ?? 0).rounded())) min")
                        Text("\(Studio.tokens(r.tokens ?? 0)) tok")
                        Text("\(r.ownerTurns ?? 0) turns · \(r.toolCalls ?? 0) tools")
                        if let t = r.tickets, !t.isEmpty { Text(t.prefix(3).joined(separator: " ")).lineLimit(1) }
                    }
                    .font(.caption.monospacedDigit()).foregroundStyle(look.text3)
                }
            }
        }
    }

    private func kindChip(_ title: String, _ k: String) -> some View {
        Button { kind = k } label: {
            Text(title).font(.caption.weight(.semibold)).lineLimit(1).fixedSize()
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(Capsule().fill(kind == k ? look.accent : look.chip))
                .foregroundStyle(kind == k ? look.accentInk : look.text)
        }
        .buttonStyle(.plain)
    }

    private func load() async {
        guard let c = model.client else { return }
        do { page = try await c.studioAgents(); error = nil } catch { self.error = Studio.explain(error) }
    }
}

// MARK: - Evals

enum EvalsTab: String, CaseIterable { case results = "Results", runs = "Runs", explore = "Explore", models = "Models", capabilities = "Capabilities" }   // ONR-100: Models, Capabilities

struct PadEvals: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @AppStorage("padEvalsTab") private var tab: EvalsTab = .results
    @State private var page: EvalsPage?
    @State private var group = ""
    @State private var query = ""
    @State private var error: String?
    private var look: Look { Look(stored: lookName) }

    var body: some View {
        NavigationStack {
            List {
                Section { PlaceTabs(tab: $tab) }.listRowBackground(Color.clear)
                if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                if let page {
                    switch tab {
                    case .results: results(page)
                    case .runs: runs(page)
                    case .explore: explore(page)
                    case .models: PadEvalsModelsSections()   // ONR-100 (PadBuildParked.swift)
                    case .capabilities: PadCapabilitySections(place: "evals")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(look.window)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search evals")
            .navigationTitle("Evals")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await load() }
            .task { await load() }
        }
    }

    private func matches(_ s: String?) -> Bool { query.isEmpty || (s ?? "").localizedCaseInsensitiveContains(query) }

    @ViewBuilder private func results(_ p: EvalsPage) -> some View {
        Section("RUNS") {
            HStack(spacing: 8) {
                ForEach(p.counts.sorted { $0.value > $1.value }, id: \.key) { k, n in Pill(text: "\(n) \(k.uppercased())", color: Studio.statusColor(k)) }
            }
        }
        ForEach(p.leaders.filter { matches($0.task) }) { l in
            Section(l.task.uppercased()) {
                ForEach(l.models, id: \.model) { m in
                    HStack(spacing: 10) {
                        Text(m.model).font(.callout.monospaced()).foregroundStyle(look.text).frame(width: 260, alignment: .leading).lineLimit(1)
                        GeometryReader { g in
                            RoundedRectangle(cornerRadius: 3).fill(look.accent.opacity(0.8))
                                .frame(width: max(2, g.size.width * CGFloat(min(max(m.value ?? 0, 0), 1))))
                        }
                        .frame(height: 10)
                        Text(Studio.pct(m.value)).font(.callout.monospacedDigit().weight(.semibold)).foregroundStyle(look.text).frame(width: 52, alignment: .trailing)
                    }
                }
            }
        }
        Section { OnTheMac(text: "Starting a run, model as judge and golden sets stay on the Mac (Evals › Run).") }
    }

    @ViewBuilder private func runs(_ p: EvalsPage) -> some View {
        Section("NEWEST \(p.runs.count)") {
            ForEach(p.runs.filter { matches($0.task) || matches($0.model) }) { r in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Pill(text: (r.status ?? "?").uppercased(), color: Studio.statusColor(r.status))
                        Text(r.task ?? "").font(.callout.monospaced().weight(.semibold)).foregroundStyle(look.text)
                        Spacer()
                        Text(Studio.ago(r.started)).font(.caption).foregroundStyle(look.text3)
                    }
                    HStack(spacing: 10) {
                        Text(r.model ?? r.agent ?? "").font(.caption.monospaced())
                        if let s = r.samplesTotal { Text("\(r.samplesDone ?? 0)/\(s) samples") }
                        if let c = r.cost { Text(Studio.money(c)) }
                        ForEach(r.scores, id: \.self) { s in Text("\(s.metric) \(s.value.map { String(format: "%.2f", $0) } ?? "–")").fontWeight(.semibold) }
                    }
                    .font(.caption).foregroundStyle(look.text2)
                    if let e = r.error { Text(e).font(.caption).foregroundStyle(.red).lineLimit(2) }
                }
            }
        }
    }

    @ViewBuilder private func explore(_ p: EvalsPage) -> some View {
        if let cat = p.catalog {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        groupChip("All \(cat.count)", "")
                        ForEach(cat.groups, id: \.name) { groupChip("\($0.name) \($0.count)", $0.name) }
                    }
                }
            }
            .listRowBackground(Color.clear)
            Section("BENCHMARKS") {
                ForEach(cat.benchmarks.filter { (group.isEmpty || $0.group == group) && (matches($0.title) || matches($0.folder) || matches($0.description)) }) { b in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(b.title ?? b.id).font(.callout.weight(.semibold)).foregroundStyle(look.text).lineLimit(2)
                            Spacer()
                            if b.sandbox == true { Pill(text: "SANDBOX", color: .orange) }
                            if b.internet == true { Pill(text: "INTERNET", color: .blue) }
                        }
                        Text(b.folder ?? "").font(.caption.monospaced()).foregroundStyle(look.text3)
                        if let d = b.description { Text(d).font(.caption).foregroundStyle(look.text2).lineLimit(3) }
                    }
                }
            }
        } else {
            Text("The benchmark catalog is not on the Mac yet: open Evals › Explore there once.").foregroundStyle(look.text3)
        }
    }

    private func groupChip(_ title: String, _ g: String) -> some View {
        Button { group = g } label: {
            Text(title).font(.caption.weight(.semibold)).lineLimit(1).fixedSize()
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(Capsule().fill(group == g ? look.accent : look.chip))
                .foregroundStyle(group == g ? look.accentInk : look.text)
        }
        .buttonStyle(.plain)
    }

    private func load() async {
        guard let c = model.client else { return }
        do { page = try await c.studioEvals(); error = nil } catch { self.error = Studio.explain(error) }
    }
}

// MARK: - Train

enum TrainTab: String, CaseIterable { case jobs = "Jobs", datasets = "Datasets", models = "Models", router = "Router", capabilities = "Capabilities" }   // ONR-96: Router · ONR-100: Capabilities

struct PadTrain: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @AppStorage("padTrainTab") private var tab: TrainTab = .jobs
    @State private var page: TrainPage?
    @State private var error: String?
    private var look: Look { Look(stored: lookName) }

    var body: some View {
        NavigationStack {
            List {
                Section { PlaceTabs(tab: $tab) }.listRowBackground(Color.clear)
                if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                if let page {
                    if let note = page.note { Section { Text(note).foregroundStyle(look.text2) } }
                    switch tab {
                    case .jobs:
                        Section("JOBS") {
                            ForEach(page.jobs) { j in
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        Pill(text: (j.status ?? "?").uppercased(), color: Studio.statusColor(j.status))
                                        Text(j.title ?? j.id).font(.headline).foregroundStyle(look.text)
                                        Spacer()
                                        Text(Studio.ago(j.startedAt)).font(.caption).foregroundStyle(look.text3)
                                    }
                                    HStack(spacing: 10) {
                                        if let t = j.template { Text(t) }
                                        if let d = j.dataset { Text(d).lineLimit(1) }
                                        if let c = j.dataClass { Text(c) }
                                        if let b = j.budgetDollars { Text("up to \(Studio.money(b))") }
                                    }
                                    .font(.caption.monospaced()).foregroundStyle(look.text2)
                                    if let m = j.metrics, !m.isEmpty {
                                        Text(m.sorted { $0.key < $1.key }.map { "\($0.key) \(String(format: "%.3f", $0.value))" }.joined(separator: " · "))
                                            .font(.caption.monospacedDigit()).foregroundStyle(look.text3)
                                    }
                                }
                            }
                        }
                    case .datasets:
                        Section("DATASETS") {
                            ForEach(page.datasets, id: \.self) { d in
                                LabeledContent {
                                    Text("\(d.items ?? 0) items · \(d.dataClass ?? "")").font(.caption.monospacedDigit())
                                } label: {
                                    VStack(alignment: .leading) {
                                        Text(d.name).font(.headline)
                                        Text("\(String((d.hash ?? "").prefix(12))) · \(Studio.ago(d.createdAt))").font(.caption.monospaced()).foregroundStyle(look.text3)
                                    }
                                }
                            }
                        }
                    case .models:
                        let byName = Dictionary(grouping: page.models, by: \.name)
                        ForEach(byName.keys.sorted(), id: \.self) { n in
                            Section(n.uppercased()) {
                                ForEach((byName[n] ?? []).sorted { $0.version > $1.version }, id: \.self) { m in
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack {
                                            Text("v\(m.version)").font(.headline.monospacedDigit())
                                            if let d = m.dataset { Text(d).font(.caption.monospaced()).foregroundStyle(look.text2) }
                                            Spacer()
                                            Text(Studio.ago(m.createdAt)).font(.caption).foregroundStyle(look.text3)
                                        }
                                        if let e = m.exams, !e.isEmpty {
                                            Text(e.sorted { $0.key < $1.key }.map { "\($0.key) \(Studio.pct($0.value))" }.joined(separator: " · ")).font(.caption.monospacedDigit()).foregroundStyle(look.text2)
                                        }
                                    }
                                }
                            }
                        }
                    case .router:   // ONR-96 · Train › Router (PadBuildMore.swift)
                        PadRouterSections()
                    case .capabilities:   // ONR-100 (PadBuildParked.swift)
                        PadCapabilitySections(place: "train")
                    }
                    Section { OnTheMac(text: "New jobs from templates, Label next, A/B and export stay on the Mac (Train): the jobs run there.") }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(look.window)
            .navigationTitle("Train")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await load() }
            .task { await load() }
        }
    }

    private func load() async {
        guard let c = model.client else { return }
        do { page = try await c.studioTrain(); error = nil } catch { self.error = Studio.explain(error) }
    }
}
