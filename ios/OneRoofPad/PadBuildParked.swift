import SwiftUI

// ONR-100 · The BUILD tabs parked from 1.4.0, read the way the Mac computes them (helper 0.22.0, bridge/buildparked.py):
// Agents › Architecture, Agents and Models (AgentArchitecture.derive); Evals › Models (Models & Cost Intelligence);
// Intake › Examples (IntakeContract.tryExamples) and Preview (POST /intake on the running system); Emulator › The system,
// The dataset, Endpoints and mocks; and Capabilities on every BUILD place (the blueprint's 85, Capability.status).
// Running the system through the DAG, editing a contract and running a case on the emulator stay on the Mac.

// MARK: - What the helper sends

struct ArchPort: Codable, Hashable { let name: String; let type: String; let values: [String]? }
struct ArchBudget: Codable, Hashable { let seconds: Double; let costUnits: Double; let retries: Int }
struct ArchRole: Codable, Hashable, Identifiable {
    let id: String
    let role: String
    let kind: String
    let title: String
    let decides: String
    let by: String
    let agent: String
    let model: String?
    let does: String
    let inputs: [ArchPort]
    let outputs: [ArchPort]
    let tools: [String]
    let dataClasses: [String]
    let budget: ArchBudget
    let stopRule: String
    let escalatesTo: String
    let fanOutOver: String?
}
struct ArchGate: Codable, Hashable { let id: String; let asks: String; let answers: [String] }
struct Architecture: Codable, Hashable { let recipeId: String; let recipeName: String; let roles: [ArchRole]; let gates: [ArchGate]; let problems: [String] }
struct ArchLevel: Codable, Hashable { let level: Int; let steps: [String] }
struct ArchAgent: Codable, Hashable, Identifiable {
    let id: String
    let type: String?
    let taskType: String?
    let model: String?
    let serving: String?
    let harness: String?
    let exam: String?
    let instructions: String
    let tools: [String]
    let reads: [String]
    let writes: [String]
    let dataClasses: [String]
    let mock: String?
}
struct ArchModel: Codable, Hashable, Identifiable {
    let id: String
    let kind: String?
    let costTier: String?
    let serving: String?
    let dataClasses: [String]
    let versions: [String]
}
struct ParkedProject: Codable, Hashable, Identifiable { let id: String; let name: String }
struct ArchitecturePage: Codable {
    let projects: [ParkedProject]
    let project: String?
    let projectName: String?
    let system: String?
    let architecture: Architecture?
    let levels: [ArchLevel]?
    let counts: [String: Int]?
    let agents: [ArchAgent]?
    let models: [ArchModel]?
    let note: String?
}

struct ModelRoute: Codable, Hashable { let provider: String; let providerName: String; let id: String; let input: Double; let output: Double; let verified: String }
struct ModelFamily: Codable, Hashable, Identifiable {
    var id: String { name }
    let name: String
    let lab: String
    let note: String
    let subscription: String?
    let badge: String
    let routes: [ModelRoute]
}
struct ClosedAccount: Codable, Hashable { let id: String; let label: String?; let signedIn: Bool? }
struct ClosedLab: Codable, Hashable, Identifiable {
    var id: String { agent }
    let agent: String
    let lab: String
    let models: String
    let note: String
    let accounts: [ClosedAccount]
}
struct ModelProvider: Codable, Hashable { let id: String; let name: String; let hasKey: Bool }
struct ModelFinding: Codable, Hashable { let title: String; let body: String }
struct ModelCheapest: Codable, Hashable { let name: String; let provider: String?; let input: String }
struct ModelsPage: Codable {
    let closed: [ClosedLab]
    let families: [ModelFamily]
    let routes: Int
    let providers: [ModelProvider]
    let cheapest: ModelCheapest?
    let findings: [ModelFinding]
}

struct ExampleResult: Codable, Hashable { let intent: String; let example: String; let got: [String]; let best: String?; let ok: Bool; let confident: Bool; let mark: String }
struct ExampleCounts: Codable, Hashable { let examples: Int; let recognised: Int; let guessed: Int; let missed: Int }
struct IntakeExamplesPage: Codable {
    let system: String?
    let threshold: Double?
    let useCases: Int?
    let intents: Int?
    let results: [ExampleResult]?
    let counts: ExampleCounts?
    let problems: [String]?
    let note: String?
}
struct IntakePreviewAnswer: Decodable { let system: String; let answer: JSONValue }

struct CapabilityRow: Codable, Hashable, Identifiable {
    var id: String { stage + ":" + name }
    let stage: String
    let name: String
    let layer: String
    let runsIn: String
    let what: String
    let acme: String
    let whereInOneRoof: String
    let status: String
    let why: String
    enum CodingKeys: String, CodingKey { case stage, name, layer, runsIn, what, acme, whereInOneRoof = "where", status, why }
}
struct CapabilityCounts: Codable, Hashable { let live: Int; let studio: Int; let unproven: Int; let missing: Int; let total: Int; let provided: Int }
struct CapabilitiesPage: Codable { let place: String?; let system: String?; let reachable: Bool; let capabilities: [CapabilityRow]; let counts: CapabilityCounts }

struct LayoutRow: Codable, Hashable { let file: String; let ok: Bool; let message: String }
struct CrossProblem: Codable, Hashable { let check: String; let severity: String; let message: String; let at: [String] }
struct CrossChecks: Codable, Hashable {
    let ran: Bool
    let note: String?
    let checks: [String]?
    let errors: Int?
    let warnings: Int?
    let ok: Bool?
    let coverage: [String]?
    let problems: [CrossProblem]?
}
struct EmuSystemPart: Codable, Hashable { let layout: [LayoutRow]; let checks: CrossChecks }
struct DatasetFile: Codable, Hashable {
    let path: String; let cls: String; let source: String; let bytes: Int
    enum CodingKeys: String, CodingKey { case path, cls = "class", source, bytes }
}
struct EmuDataset: Codable, Hashable { let files: [DatasetFile]; let count: Int; let bytes: Int; let byClass: [String: Int] }
struct EmuEndpoint: Codable, Hashable { let path: String; let does: String }
struct EmuRole: Codable, Hashable { let name: String; let mode: String; let detail: String }
struct EmulatorPartsPage: Codable {
    let projects: [ParkedProject]
    let project: String?
    let projectName: String?
    let readOnly: Bool?
    let system: EmuSystemPart?
    let dataset: EmuDataset?
    let endpoints: [EmuEndpoint]?
    let roles: [EmuRole]?
    let requests: Int?
    let note: String?
}

extension BridgeClient {
    private func query(_ items: [(String, String?)]) -> String {
        var c = URLComponents()
        c.queryItems = items.compactMap { k, v in v.flatMap { $0.isEmpty ? nil : URLQueryItem(name: k, value: $0) } }
        return c.queryItems?.isEmpty == false ? "?" + (c.percentEncodedQuery ?? "") : ""
    }
    func architecture(project: String?) async throws -> ArchitecturePage { try await request("GET", "/api/studio/architecture" + query([("project", project)])) }
    func modelsPage() async throws -> ModelsPage { try await request("GET", "/api/studio/models") }
    func intakeExamples(system: String?) async throws -> IntakeExamplesPage { try await request("GET", "/api/studio/intake-examples" + query([("system", system)])) }
    func intakePreview(system: String?, channel: String, sender: String, text: String) async throws -> IntakePreviewAnswer {
        try await request("POST", "/api/studio/intake-preview", body: ["system": system ?? "", "channel": channel, "sender": sender, "text": text])
    }
    func capabilities(place: String, system: String?) async throws -> CapabilitiesPage {
        try await request("GET", "/api/studio/capabilities" + query([("place", place), ("system", system)]))
    }
    func emulatorParts(project: String?) async throws -> EmulatorPartsPage { try await request("GET", "/api/emulator/parts" + query([("project", project)])) }
}

enum BuildParked {
    static let helper = "0.22.0"
    static func explain(_ error: Error) -> String { DeskError.explain(error).replacingOccurrences(of: DeskError.helperNeeded, with: helper) }
    static func statusColor(_ s: String) -> Color {
        switch s { case "live": return .green; case "studio": return .blue; case "missing": return .red; default: return .gray }
    }
    static func kindColor(_ k: String) -> Color {
        switch k { case "orchestrator": return .purple; case "planner": return .blue; case "adjudicator": return .orange; case "person": return .pink; default: return .green }
    }
    static func bytes(_ n: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file) }
    static func money(_ v: Double) -> String { v < 0.1 ? String(format: "$%.3f", v) : String(format: "$%.2f", v) }
    /// A JSON answer, pretty-printed for the preview.
    static func pretty(_ v: Any) -> String {
        guard JSONSerialization.isValidJSONObject(v),
              let d = try? JSONSerialization.data(withJSONObject: v, options: [.prettyPrinted, .sortedKeys]) else { return String(describing: v) }
        return String(decoding: d, as: UTF8.self)
    }
}

// MARK: - Agents › Architecture · Agents · Models

enum ArchitectureView: String { case architecture, agents, models }

struct PadArchitectureSections: View {
    let show: ArchitectureView
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @AppStorage("padArchitectureProject") private var project = ""
    @State private var page: ArchitecturePage?
    @State private var error: String?
    private var look: Look { Look(stored: lookName) }

    var body: some View {
        Group {
            if let error { Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) } }
            // A List skips an empty Group, and its .task would never run: show a row until the page arrives.
            if page == nil && error == nil { Section { ProgressView("Loading…").frame(maxWidth: .infinity) } }
            if let p = page {
                if p.projects.count > 1 {
                    Section {
                        Picker("Project", selection: Binding(get: { p.project ?? "" }, set: { project = $0 })) {
                            ForEach(p.projects) { Text($0.name).tag($0.id) }
                        }
                    }
                }
                if let note = p.note { Section { Text(note).foregroundStyle(look.text2) } }
                switch show {
                case .architecture: if let a = p.architecture { architecture(a, p) }
                case .agents: agents(p.agents ?? [])
                case .models: models(p.models ?? [])
                }
            }
        }
        .task(id: project) { await load() }
    }

    @ViewBuilder private func architecture(_ a: Architecture, _ p: ArchitecturePage) -> some View {
        Section("WHO PLANS, WHO WORKS, WHO DECIDES?") {
            Text("\(a.recipeName) · \(a.roles.count) roles · \(a.gates.count) gates").font(.headline)
            Text("An orchestrator runs the plan as a DAG, a planner splits the work, workers do one part each, adjudicators decide quality calls with evidence, and people answer at the gates. Every role has a typed contract the runner checks on every step.")
                .font(.caption).foregroundStyle(look.text2).fixedSize(horizontal: false, vertical: true)
            if let c = p.counts {
                HStack(spacing: 6) {
                    ForEach(["orchestrator", "planner", "worker", "adjudicator", "person"], id: \.self) { k in
                        if let n = c[k], n > 0 { Pill(text: "\(n) \(k)", color: BuildParked.kindColor(k)) }
                    }
                }
            }
        }
        if !a.problems.isEmpty {
            Section("WIRING PROBLEMS") {
                ForEach(a.problems, id: \.self) { Label($0, systemImage: "xmark.octagon").font(.callout).foregroundStyle(.red) }
            }
        }
        if let levels = p.levels, !levels.isEmpty {
            Section("THE DAG · STEPS ON ONE LEVEL CAN RUN TOGETHER") {
                ForEach(levels, id: \.level) { l in
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(l.level)").font(.caption.monospacedDigit().bold()).frame(width: 22)
                        Text(l.steps.joined(separator: " · ")).font(.callout.monospaced())
                    }
                }
            }
        }
        if !a.gates.isEmpty {
            Section("GATES") {
                ForEach(a.gates, id: \.id) { g in
                    LabeledContent(g.id, value: "\(g.asks) · \(g.answers.joined(separator: " / "))")
                }
            }
        }
        Section("CONTRACTS · INPUTS, OUTPUTS, BUDGET AND STOP RULE") {
            ForEach(a.roles) { r in
                DisclosureGroup {
                    if !r.does.isEmpty { Text(r.does).font(.callout).foregroundStyle(look.text2) }
                    LabeledContent("Decides", value: r.decides)
                    LabeledContent("Played by", value: "\(r.by) · \(r.agent)" + (r.model.map { " · \($0)" } ?? ""))
                    LabeledContent("Inputs", value: r.inputs.map { "\($0.name): \($0.type)" }.joined(separator: ", "))
                    LabeledContent("Outputs", value: r.outputs.map { "\($0.name): \($0.type)" + ($0.values.map { " (\($0.joined(separator: "|")))" } ?? "") }.joined(separator: ", "))
                    if let f = r.fanOutOver { LabeledContent("Fans out over", value: f) }
                    if !r.tools.isEmpty { LabeledContent("Tools", value: r.tools.joined(separator: ", ")) }
                    if !r.dataClasses.isEmpty { LabeledContent("Data classes", value: r.dataClasses.joined(separator: ", ")) }
                    LabeledContent("Budget", value: "\(Int(r.budget.seconds)) s · \(String(format: "%g", r.budget.costUnits)) units · \(r.budget.retries) retr\(r.budget.retries == 1 ? "y" : "ies")")
                    LabeledContent("Escalates to", value: r.escalatesTo)
                    Text(r.stopRule).font(.caption).foregroundStyle(look.text3)
                } label: {
                    HStack {
                        Pill(text: r.title.uppercased(), color: BuildParked.kindColor(r.kind))
                        Text(r.id).font(.callout.monospaced())
                        Spacer()
                        Text(r.model ?? r.by).font(.caption).foregroundStyle(look.text3).lineLimit(1)
                    }
                }
            }
        }
        Section { OnTheMac(text: "Running the system through the DAG (Factory › Agent run) stays on the Mac.") }
    }

    @ViewBuilder private func agents(_ list: [ArchAgent]) -> some View {
        Section("AGENTS · \(list.count)") {
            ForEach(list) { a in
                DisclosureGroup {
                    if !a.instructions.isEmpty { Text(a.instructions).font(.callout).foregroundStyle(look.text2) }
                    if let t = a.taskType { LabeledContent("Task", value: t) }
                    if let s = a.serving { LabeledContent("Serving", value: s + (a.harness.map { " · \($0)" } ?? "")) }
                    if !a.tools.isEmpty { LabeledContent("Context", value: a.tools.joined(separator: ", ")) }
                    if !a.reads.isEmpty { LabeledContent("Reads", value: a.reads.joined(separator: ", ")) }
                    if !a.writes.isEmpty { LabeledContent("Writes", value: a.writes.joined(separator: ", ")) }
                    if !a.dataClasses.isEmpty { LabeledContent("Data classes", value: a.dataClasses.joined(separator: ", ")) }
                    if let e = a.exam { LabeledContent("Exam", value: e) }
                    if let m = a.mock { LabeledContent("Emulator replays", value: m) }
                } label: {
                    HStack {
                        Text(a.id).font(.callout.monospaced())
                        Spacer()
                        Text(a.model ?? "code").font(.caption).foregroundStyle(look.text3)
                    }
                }
            }
        }
    }

    @ViewBuilder private func models(_ list: [ArchModel]) -> some View {
        Section("THE PROJECT'S MODEL CATALOGUE · \(list.count)") {
            ForEach(list) { m in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(m.id).font(.callout.monospaced())
                        Spacer()
                        if let k = m.kind { Pill(text: k.uppercased(), color: k == "open" ? .green : .blue) }
                        if let t = m.costTier { Pill(text: t, color: .gray) }
                    }
                    Text(([m.serving].compactMap { $0 } + [m.dataClasses.joined(separator: ", ")]).filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(look.text3)
                }
            }
        }
    }

    private func load() async {
        guard let c = model.client else { return }
        do { page = try await c.architecture(project: project.isEmpty ? nil : project); error = nil } catch { self.error = BuildParked.explain(error) }
    }
}

// MARK: - Evals › Models

struct PadEvalsModelsSections: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @State private var page: ModelsPage?
    @State private var error: String?
    @State private var filter = "All"
    @State private var query = ""
    private var look: Look { Look(stored: lookName) }
    static let filters = ["All", "Open-Weight", "Closed-Weight", "OpenRouter", "Together AI", "Fireworks"]

    var body: some View {
        Group {
            if let error { Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) } }
            // A List skips an empty Group, and its .task would never run: show a row until the page arrives.
            if page == nil && error == nil { Section { ProgressView("Loading…").frame(maxWidth: .infinity) } }
            if let p = page {
                Section("MODELS & COST INTELLIGENCE") {
                    LabeledContent("Closed-weight labs", value: "\(p.closed.count) · flat subscription seats · $0 API")
                    LabeledContent("Verified open-weight", value: "\(p.families.count) · tested with OpenCode & Goose")
                    LabeledContent("Provider routes", value: "\(p.routes) · OpenRouter · Together · Fireworks")
                    if let c = p.cheapest { LabeledContent("Lowest verified cost", value: "$\(c.input)/M · \(c.name) via \(c.provider ?? "")") }
                    Picker("Show", selection: $filter) { ForEach(Self.filters, id: \.self) { Text($0).tag($0) } }
                    TextField("Filter models or providers…", text: $query).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                if filter == "All" || filter == "Closed-Weight" { closed(p) }
                if filter != "Closed-Weight" { open(p) }
                Section("EMPIRICAL FINDINGS & PROVIDER GOTCHAS") {
                    ForEach(p.findings, id: \.title) { f in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(f.title).font(.callout.weight(.semibold))
                            Text(f.body).font(.caption).foregroundStyle(look.text2).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                Section { OnTheMac(text: "Start session from a model card: use New Session here (Open-Weight track) or the Mac's Evals › Models.") }
            }
        }
        .task { await load() }
    }

    private func matches(_ s: String) -> Bool { query.isEmpty || s.localizedCaseInsensitiveContains(query) }

    @ViewBuilder private func closed(_ p: ModelsPage) -> some View {
        let rows = p.closed.filter { matches($0.lab + " " + $0.models + " " + $0.agent) }
        if !rows.isEmpty {
            Section("CLOSED-WEIGHT LABS · SUBSCRIPTION SEATS") {
                ForEach(rows) { r in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(r.lab).font(.callout.weight(.semibold))
                            Spacer()
                            ForEach(r.accounts, id: \.id) { a in
                                Pill(text: (a.label ?? a.id) + (a.signedIn == false ? " · signed out" : ""), color: a.signedIn == false ? .orange : .green)
                            }
                        }
                        Text("\(r.models) — \(r.note)").font(.caption).foregroundStyle(look.text2).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    @ViewBuilder private func open(_ p: ModelsPage) -> some View {
        let provider: String? = ["OpenRouter": "openrouter", "Together AI": "together", "Fireworks": "fireworks"][filter]
        let fams = p.families.compactMap { f -> ModelFamily? in
            let routes = f.routes.filter { (provider == nil || $0.provider == provider) && matches(f.name + " " + f.lab + " " + $0.providerName + " " + $0.id) }
            return routes.isEmpty ? nil : ModelFamily(name: f.name, lab: f.lab, note: f.note, subscription: f.subscription, badge: f.badge, routes: routes)
        }
        Section("VERIFIED OPEN-WEIGHT CODING MODELS · PROVIDER MATRIX") {
            HStack(spacing: 6) {
                ForEach(p.providers, id: \.id) { pr in Pill(text: pr.name + (pr.hasKey ? " · key" : " · no key"), color: pr.hasKey ? .green : .gray) }
            }
            ForEach(fams) { f in
                DisclosureGroup {
                    Text(f.note).font(.caption).foregroundStyle(look.text2).fixedSize(horizontal: false, vertical: true)
                    ForEach(f.routes, id: \.id) { r in
                        HStack {
                            Text(r.providerName).font(.callout).frame(width: 110, alignment: .leading)
                            Text(r.id).font(.caption.monospaced()).foregroundStyle(look.text3).lineLimit(1)
                            Spacer()
                            Text("\(BuildParked.money(r.input)) / \(BuildParked.money(r.output))").font(.caption.monospacedDigit())
                        }
                    }
                } label: {
                    HStack {
                        Text(f.name).font(.callout.weight(.semibold))
                        Text(f.lab).font(.caption).foregroundStyle(look.text3)
                        Spacer()
                        Text(f.badge).font(.caption.monospacedDigit()).foregroundStyle(look.text2)
                    }
                }
            }
            if fams.isEmpty { Text("No model matches.").foregroundStyle(look.text3) }
        }
    }

    private func load() async {
        guard let c = model.client else { return }
        do { page = try await c.modelsPage(); error = nil } catch { self.error = BuildParked.explain(error) }
    }
}

// MARK: - Intake › Examples · Preview

struct PadIntakeExamplesSections: View {
    let system: String
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @State private var page: IntakeExamplesPage?
    @State private var error: String?
    @State private var onlyMisses = false
    private var look: Look { Look(stored: lookName) }

    var body: some View {
        Group {
            if let error { Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) } }
            // A List skips an empty Group, and its .task would never run: show a row until the page arrives.
            if page == nil && error == nil { Section { ProgressView("Loading…").frame(maxWidth: .infinity) } }
            if let p = page {
                if p.system == nil {
                    Section { Text(p.note ?? "No system is running.").foregroundStyle(look.text2) }
                } else if let c = p.counts {
                    Section("WOULD EVERY EXAMPLE BE RECOGNISED?") {
                        LabeledContent("Contract", value: "\(p.useCases ?? 0) use cases · \(p.intents ?? 0) intents · threshold \(String(format: "%.2f", p.threshold ?? 0.85))")
                        LabeledContent("Examples", value: "\(c.examples): \(c.recognised) ✓ · \(c.guessed) ≈ · \(c.missed) ✕")
                        Toggle("Only ≈ and ✕", isOn: $onlyMisses)
                        if let n = p.note { Text(n).font(.caption).foregroundStyle(look.text3) }
                    }
                    if let probs = p.problems, !probs.isEmpty {
                        Section("THE CONTRACT'S PROBLEMS · \(probs.count)") {
                            ForEach(probs, id: \.self) { Text("✕ " + $0).font(.callout).foregroundStyle(.red) }
                        }
                    }
                    let groups = Dictionary(grouping: (p.results ?? []).filter { !onlyMisses || !$0.confident }, by: \.intent)
                    ForEach(groups.keys.sorted(), id: \.self) { intent in
                        Section(intent.uppercased()) {
                            ForEach(Array((groups[intent] ?? []).enumerated()), id: \.offset) { _, r in
                                HStack(alignment: .firstTextBaseline) {
                                    Text(r.mark).font(.callout.bold()).foregroundStyle(r.confident ? .green : (r.ok ? .orange : .red)).frame(width: 18)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("\"\(r.example)\"").font(.callout)
                                        if !r.confident {
                                            Text(r.got.isEmpty ? "best guess: \(r.best ?? "nothing")" : "recognised as \(r.got.joined(separator: ", "))")
                                                .font(.caption).foregroundStyle(look.text3)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .task(id: system) { await load() }
    }

    private func load() async {
        guard let c = model.client else { return }
        do { page = try await c.intakeExamples(system: system.isEmpty ? nil : system); error = nil } catch { self.error = BuildParked.explain(error) }
    }
}

struct PadIntakePreviewSections: View {
    let system: String
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @State private var channel = "rest"
    @State private var sender = ""
    @State private var text = ""
    @State private var sending = false
    /// Review R1/R2: the answer belongs to one send for one system (a failure or another system shows no old decision).
    @State private var slot = KeyedAnswer<[String: Any]>()
    @State private var error: String?
    private var look: Look { Look(stored: lookName) }
    private var answer: [String: Any]? { slot.key == system ? slot.value : nil }

    var body: some View {
        Group {
            Section("WHAT WOULD THIS DESIGN DO WITH A REQUEST?") {
                Text("A debugging tool: the request goes to the running system's POST /intake (as the Mac's Send to intake), and the answer shows its intents, decision, reason and checks.")
                    .font(.caption).foregroundStyle(look.text2).fixedSize(horizontal: false, vertical: true)
                Picker("Channel", selection: $channel) { ForEach(["rest", "upload", "mailbox", "webhook"], id: \.self) { Text($0).tag($0) } }
                TextField("Sender (an address for mailbox)", text: $sender).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("What the customer sends", text: $text, axis: .vertical).lineLimit(2...6)
                Button(sending ? "Sending…" : "Send to intake") { Task { await send() } }
                    .disabled(sending || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            }
            if let a = answer {
                Section("THE ANSWER") {
                    ForEach(["decision", "reason", "case_id", "use_case"], id: \.self) { k in
                        if let v = a[k] { LabeledContent(k.replacingOccurrences(of: "_", with: " ").capitalized, value: "\(v)") }
                    }
                    if let ints = a["intents"] as? [Any], !ints.isEmpty {
                        LabeledContent("Intents", value: ints.map { i -> String in
                            if let d = i as? [String: Any] { return "\(d["id"] ?? d["intent"] ?? "?")" + ((d["score"] as? Double).map { String(format: " %.2f", $0) } ?? "") }
                            return "\(i)"
                        }.joined(separator: ", "))
                    }
                    DisclosureGroup("Everything the system said") {
                        Text(BuildParked.pretty(a)).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
            }
        }
        .onChange(of: system) { slot.reset(for: system); error = nil }
    }

    private func send() async {
        guard let c = model.client else { return }
        sending = true; defer { sending = false }
        let sys = system, token = slot.send(for: sys)   // the old answer goes now
        error = nil
        do {
            let r = try await c.intakePreview(system: sys.isEmpty ? nil : sys, channel: channel, sender: sender, text: text)
            _ = slot.accept(r.answer.raw as? [String: Any] ?? ["answer": r.answer.raw], key: sys, token: token)
        } catch {
            if slot.accept(nil, key: sys, token: token) { self.error = BuildParked.explain(error) }
        }
    }
}

// MARK: - Capabilities (every BUILD place)

struct PadCapabilitySections: View {
    let place: String
    var system: String = ""
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @State private var page: CapabilitiesPage?
    @State private var error: String?
    @State private var status = "all"
    private var look: Look { Look(stored: lookName) }

    var body: some View {
        Group {
            if let error { Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) } }
            // A List skips an empty Group, and its .task would never run: show a row until the page arrives.
            if page == nil && error == nil { Section { ProgressView("Loading…").frame(maxWidth: .infinity) } }
            if let p = page {
                Section("IS EVERY PART REALLY THERE?") {
                    LabeledContent("Provided", value: "\(p.counts.provided) of \(p.counts.total)")
                    HStack(spacing: 6) {
                        Pill(text: "\(p.counts.live) live", color: .green)
                        Pill(text: "\(p.counts.studio) in One Roof", color: .blue)
                        Pill(text: "\(p.counts.unproven) unproven", color: .gray)
                        Pill(text: "\(p.counts.missing) missing", color: .red)
                    }
                    Text(p.reachable ? "Proved against \(p.system ?? "the system")'s answers, the reads the Mac makes."
                                     : "No system answers, so nothing can be proved live; start Acme Lab on the Mac. The Mac also proves against its own emulator.")
                        .font(.caption).foregroundStyle(look.text3).fixedSize(horizontal: false, vertical: true)
                    Picker("Show", selection: $status) {
                        ForEach(["all", "live", "studio", "unproven", "missing"], id: \.self) { Text($0 == "studio" ? "in One Roof" : $0).tag($0) }
                    }.pickerStyle(.segmented)
                }
                let rows = p.capabilities.filter { status == "all" || $0.status == status }
                ForEach(Array(Dictionary(grouping: rows, by: \.layer).sorted { $0.key < $1.key }), id: \.key) { layer, caps in
                    Section(layer.uppercased()) {
                        ForEach(caps) { c in
                            DisclosureGroup {
                                Text(c.what).font(.callout).foregroundStyle(look.text2).fixedSize(horizontal: false, vertical: true)
                                LabeledContent("Proof", value: c.why)
                                LabeledContent("In Acme", value: c.acme)
                                LabeledContent("Where in One Roof", value: c.whereInOneRoof)
                                LabeledContent("Runs in", value: c.runsIn)
                            } label: {
                                HStack {
                                    Pill(text: c.status == "studio" ? "ONE ROOF" : c.status.uppercased(), color: BuildParked.statusColor(c.status))
                                    Text(c.name).font(.callout)
                                    if place.isEmpty { Spacer(); Text(c.stage).font(.caption).foregroundStyle(look.text3) }
                                }
                            }
                        }
                    }
                }
            }
        }
        .task(id: place + "|" + system) { await load() }
    }

    private func load() async {
        guard let c = model.client else { return }
        do { page = try await c.capabilities(place: place, system: system.isEmpty ? nil : system); error = nil } catch { self.error = BuildParked.explain(error) }
    }
}

// MARK: - Emulator › The system · The dataset · Endpoints and mocks

enum EmulatorPart: String { case system, dataset, endpoints }

struct PadEmulatorPartsSections: View {
    let part: EmulatorPart
    let project: String
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @State private var page: EmulatorPartsPage?
    @State private var error: String?
    @State private var filter = ""
    private var look: Look { Look(stored: lookName) }

    var body: some View {
        Group {
            if let error { Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) } }
            // A List skips an empty Group, and its .task would never run: show a row until the page arrives.
            if page == nil && error == nil { Section { ProgressView("Loading…").frame(maxWidth: .infinity) } }
            if let note = page?.note { Section { Text(note).foregroundStyle(look.text2) } }
            if let p = page {
                switch part {
                case .system: if let s = p.system { system(s, p) }
                case .dataset: if let d = p.dataset { dataset(d, p) }
                case .endpoints: endpoints(p)
                }
            }
        }
        .task(id: project) { await load() }
    }

    @ViewBuilder private func system(_ s: EmuSystemPart, _ p: EmulatorPartsPage) -> some View {
        Section("WHAT IS \((p.projectName ?? "").uppercased()) MADE OF?") {
            Text(p.readOnly == false ? "Your project: edit its files on the Mac; the emulator runs them." : "A reference: read-only. Copy it to make it yours (on the Mac).")
                .font(.caption).foregroundStyle(look.text2)
            ForEach(s.layout, id: \.file) { r in
                HStack(alignment: .firstTextBaseline) {
                    Text(r.ok ? "✓" : "✕").bold().foregroundStyle(r.ok ? .green : .red).frame(width: 16)
                    Text(r.file).font(.callout.monospaced())
                    Spacer()
                    Text(r.message).font(.caption).foregroundStyle(look.text3).multilineTextAlignment(.trailing)
                }
            }
        }
        let c = s.checks
        Section("CROSS-PLACE CHECKS" + (c.checks.map { " · \($0.first ?? "")–\($0.last ?? "")" } ?? "")) {
            if !c.ran {
                Text(c.note ?? "The check did not run.").foregroundStyle(.orange)
            } else {
                LabeledContent("Result", value: c.ok == true ? "valid" : "\(c.errors ?? 0) errors · \(c.warnings ?? 0) warnings")
                ForEach(Array((c.problems ?? []).enumerated()), id: \.offset) { _, pr in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(pr.severity == "error" ? "✗" : "!") \(pr.check) \(pr.message)").font(.callout).foregroundStyle(pr.severity == "error" ? .red : .orange)
                        if !pr.at.isEmpty { Text(pr.at.joined(separator: ", ")).font(.caption.monospaced()).foregroundStyle(look.text3) }
                    }
                }
                if let cov = c.coverage, !cov.isEmpty {
                    DisclosureGroup("Recordings (X5) · \(cov.count)") { ForEach(cov, id: \.self) { Text($0).font(.caption) } }
                }
            }
        }
        Section { OnTheMac(text: "The Mac's full project checks (Intake, Tools, Factory, Agents, Evals, Ship, canvas C1–C17) run in Emulator › The system on the Mac.") }
    }

    @ViewBuilder private func dataset(_ d: EmuDataset, _ p: EmulatorPartsPage) -> some View {
        Section("THE DATASET") {
            Text("\(d.count) files · \(BuildParked.bytes(d.bytes)) · " + d.byClass.sorted { $0.key < $1.key }.map { "\($0.value) \($0.key)" }.joined(separator: " · ") + " · only public and synthetic data ships in a reference")
                .font(.caption).foregroundStyle(look.text2).fixedSize(horizontal: false, vertical: true)
            TextField("Filter: register, requests, documents, recordings…", text: $filter).textInputAutocapitalization(.never).autocorrectionDisabled()
        }
        let shown = d.files.filter { filter.isEmpty || $0.path.localizedCaseInsensitiveContains(filter) }
        Section("EVERY FILE WITH ITS CLASS AND SOURCE · \(shown.count)") {
            ForEach(shown.prefix(300), id: \.path) { f in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(f.path).font(.caption.monospaced()).lineLimit(1)
                        Spacer()
                        Pill(text: f.cls, color: ["public", "synthetic"].contains(f.cls) ? .green : .orange)
                        Text(BuildParked.bytes(f.bytes)).font(.caption2).foregroundStyle(look.text3)
                    }
                    if !f.source.isEmpty { Text(f.source).font(.caption2).foregroundStyle(look.text3).lineLimit(1) }
                }
            }
            if shown.count > 300 { Text("+ \(shown.count - 300) more; filter to narrow").font(.caption).foregroundStyle(look.text3) }
        }
    }

    @ViewBuilder private func endpoints(_ p: EmulatorPartsPage) -> some View {
        Section("ENDPOINTS · THE RUNTIME'S CONTRACT") {
            ForEach(p.endpoints ?? [], id: \.path) { e in
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.path).font(.caption.monospaced())
                    Text(e.does).font(.caption).foregroundStyle(look.text2)
                }
            }
        }
        Section("ROLES: COMPUTED OR RECORDED") {
            ForEach(p.roles ?? [], id: \.name) { r in
                HStack {
                    Text(r.name).font(.callout.weight(.semibold)).frame(width: 140, alignment: .leading)
                    Pill(text: r.mode, color: r.mode == "real code" ? .blue : (r.mode == "recorded" ? .orange : .gray))
                    Text(r.detail).font(.caption).foregroundStyle(look.text3).lineLimit(1)
                }
            }
            if (p.roles ?? []).isEmpty { Text("This project has no system recipe with roles.").foregroundStyle(look.text3) }
        }
        Section { OnTheMac(text: "Running a case on the emulator and switching a role's slot (mock, local file, hosted) stay on the Mac.") }
    }

    private func load() async {
        guard let c = model.client else { return }
        do { page = try await c.emulatorParts(project: project.isEmpty ? nil : project); error = nil } catch { self.error = BuildParked.explain(error) }
    }
}
