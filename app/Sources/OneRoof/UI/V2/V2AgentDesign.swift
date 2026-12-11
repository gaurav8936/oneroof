import AppKit
import SwiftUI
import OneRoofCore

// LAB-2966–2973 · Agent design in the studio. Agents › Architecture shows a system's roles (orchestrator, planner,
// workers, adjudicators, people), each with its contract, budget and stop rule, and the live DAG. Factory › Agent run
// runs the system through the DAG runner on the emulator (recorded stand-ins, no model calls) and shows the run: the
// DAG executing, the timeline against serial, context packs, staging, the tier ladder and its savings, the
// adjudicator's decisions, and insights from every run's tool calls.

final class AgentDesignCenter: ObservableObject {
    static let shared = AgentDesignCenter()

    @Published private(set) var project: SystemProject?
    @Published private(set) var architecture: AgentArchitecture?
    @Published private(set) var plan: DagPlan?
    @Published private(set) var requestIds: [String] = []
    @Published var requestId = ""
    @Published var seedFault = false
    @Published var maxParallel = 3
    @Published private(set) var report: DesignRunReport?
    @Published private(set) var running = false
    @Published private(set) var error: String?
    @Published private(set) var insights: [ToolInsight] = []
    @Published private(set) var listing: [(path: String, bytes: Int)] = []
    @Published private(set) var agreement: (AdjudicatorAgreement, String)?
    private var loadedPath = ""

    /// The open project (Designing), or the bundled Proposal desk when the open one has no system recipe with stages.
    func load() {
        var path = ProjectCenter.shared.current.path
        if AgentDesignSelfTest.autoRun != nil, let ex = Self.exampleFolder { path = ex }
        if path.isEmpty || (try? SystemProject.load(path, readOnly: true)).flatMap(DesignRun.recipe) == nil {
            path = Self.exampleFolder ?? path
        }
        guard path != loadedPath else { return }
        loadedPath = path
        guard let p = try? SystemProject.load(path, readOnly: true) else { project = nil; architecture = nil; return }
        project = p
        architecture = DesignRun.architecture(p)
        plan = DesignRun.recipe(p).flatMap { r in architecture.map { DagPlan.from(recipe: r, architecture: $0, maxParallel: maxParallel) } }
        // Only requests the recordings cover run end to end; list those first.
        let covered = Set(p.folder("data/recordings").flatMap { f -> [String] in
            (f.value.arrayValue ?? []).compactMap { $0["input_ref"]?["request"]?.string }
        })
        let ids = p.requests.compactMap { $0["id"]?.string }
        requestIds = ids.filter { covered.isEmpty || covered.contains($0) } + ids.filter { !covered.isEmpty && !covered.contains($0) }
        if requestId.isEmpty || !requestIds.contains(requestId) { requestId = requestIds.first ?? "" }
        if let d = FileManager.default.contents(atPath: p.root + "/agent-design/seeded-disagreements.json"), let v = try? JSONValue(data: d) {
            agreement = AdjudicatorAgreement.measure(v)
        } else { agreement = nil }
        report = nil
        refreshInsights()
    }

    static var exampleFolder: String? {
        let bundled = Bundle.main.resourcePath.map { $0 + "/examples/proposal-desk" }
        if let b = bundled, FileManager.default.fileExists(atPath: b + "/system.yaml") { return b }
        #if DEBUG
        // A development build: the checkout's example (#filePath stays out of release builds, release-check).
        var u = URL(fileURLWithPath: #filePath)
        for _ in 0..<6 { u.deleteLastPathComponent() }
        let dev = u.appendingPathComponent("examples/proposal-desk").path
        return FileManager.default.fileExists(atPath: dev + "/system.yaml") ? dev : nil
        #else
        return nil
        #endif
    }

    func run() {
        guard let p = project, !running, !requestId.isEmpty else { return }
        running = true; error = nil
        let opts = DesignRunOptions(requestId: requestId, maxParallel: maxParallel, seedFault: seedFault, spans: true)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try DesignRun.run(project: p, options: opts) }
            DispatchQueue.main.async {
                self.running = false
                switch result {
                case .success(let r):
                    self.report = r
                    self.plan = r.plan
                    self.listing = RunStaging(root: r.folder).listing()
                case .failure(let e): self.error = e.localizedDescription
                }
                self.refreshInsights()
            }
        }
    }

    /// Forget the pack cache, so the next run calls every tier again.
    func clearCache() {
        guard let p = project else { return }
        try? FileManager.default.removeItem(atPath: "\(RunStaging.defaultBase)/\(p.id)/pack-cache.json")
    }

    func refreshInsights() {
        guard let p = project else { insights = []; return }
        insights = ToolInsights.of(DesignRun.calls(project: p.id))
    }
}

/// Self-test: ONEROOF_SELFTEST_STUDIOTAB=<tab> opens a studio place on that tab; ONEROOF_SELFTEST_AGENTRUN=<request>[,fault]
/// runs the open system through the DAG runner when the page appears.
enum AgentDesignSelfTest {
    static var env: [String: String] { ProcessInfo.processInfo.environment }
    static var initialTab: String? { env["ONEROOF_SELFTEST_STUDIOTAB"] }
    static var autoRun: (request: String, fault: Bool, fresh: Bool)? {
        guard let v = env["ONEROOF_SELFTEST_AGENTRUN"] else { return nil }
        let parts = v.split(separator: ",").map(String.init)
        return (parts.first ?? "p01", parts.contains("fault"), parts.contains("fresh"))
    }

    static func start(_ center: AgentDesignCenter) {
        guard let a = autoRun, !didRun else { return }
        didRun = true
        if a.fresh { center.clearCache() }
        center.requestId = a.request; center.seedFault = a.fault; center.run()
    }
    static var didRun = false
}

// MARK: Agents › Architecture

struct AgentArchitectureTab: View {
    @Environment(\.theme) private var t
    @Binding var tab: String
    @ObservedObject var center = AgentDesignCenter.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            StudioCrumb(place: "Agents", item: "Architecture") { tab = "overview" }
            Text("Who plans, who works, who decides?").ui(26, .bold).foregroundStyle(t.text.color)
            Text("The system's agent architecture, from its recipe and agents: an orchestrator runs the plan as a DAG, a planner splits the work, workers do one part each, adjudicators decide quality calls with evidence, and people answer at the gates. Every role has a typed contract the runner checks on every step.")
                .ui(TypeScale.body).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
            if let a = center.architecture, let p = center.project {
                ADProjectLine(project: p, arch: a)
                if !a.problems.isEmpty { ADProblemList(problems: a.problems) }
                StudioPicture(badge: "Architecture", title: a.recipeName, note: "\(a.roles.count) roles · \(a.gates.count) gates") {
                    ADRoleLanes(arch: a, run: center.report)
                }
                if let plan = center.plan {
                    StudioPicture(badge: "Live DAG", title: plan.shape.title + " · " + plan.shape.when,
                                  note: center.report.map { "run \($0.runId) · \($0.result.status)" } ?? "not run yet") {
                        ADDagGraph(plan: plan, arch: a, run: center.report?.result)
                        ADRunControls()
                    }
                }
                StudioPicture(badge: "Contracts", title: "Inputs, outputs, budget and stop rule, per role") {
                    ForEach(a.roles) { ADContractRow(c: $0) }
                }
            } else {
                Text("This project has no system recipe with stages; open the Proposal desk example to see an architecture.").ui(13).foregroundStyle(t.text2.color)
            }
        }
        .onAppear { center.load(); AgentDesignSelfTest.start(center) }
    }
}

// MARK: Factory › Agent run

struct AgentRunTab: View {
    @Environment(\.theme) private var t
    @Binding var tab: String
    @ObservedObject var center = AgentDesignCenter.shared
    /// ONEROOF_SELFTEST_AGENTSECTION picks the section for a capture.
    @State private var section = AgentDesignSelfTest.env["ONEROOF_SELFTEST_AGENTSECTION"] ?? "timeline"
    static let sections = [("timeline", "Timeline"), ("tiers", "Escalations"), ("adjudicator", "Adjudicator"),
                           ("packs", "Context packs"), ("staging", "Staging"), ("insights", "Insights"), ("labels", "Labels")]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            StudioCrumb(place: "Factory", item: "Agent run") { tab = "overview" }
            Text("How does the crew run, step by step?").ui(26, .bold).foregroundStyle(t.text.color)
            Text("The Factory runs the system through the DAG runner on the emulator: code parts for real, every model from its recording (hand-written stand-ins, not model output). Nothing is sent to a model and nothing leaves this Mac.")
                .ui(TypeScale.body).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
            if let a = center.architecture, let plan = center.plan, let p = center.project {
                ADProjectLine(project: p, arch: a)
                StudioPicture(badge: "Run", title: "The DAG executing", note: center.report.map { "\($0.result.status) · " + String(format: "%.1f s wall · %.1f s serial · %.1f× faster", $0.result.wallSeconds, $0.result.serialSeconds, $0.result.speedup) }) {
                    ADRunControls()
                    ADDagGraph(plan: plan, arch: a, run: center.report?.result)
                }
                Picker("", selection: $section) {
                    ForEach(Self.sections, id: \.0) { Text($0.1).tag($0.0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 760)
                if let r = center.report {
                    switch section {
                    case "timeline": StudioPicture(badge: "Timeline", title: "Side by side against one after another", note: "virtual clock") { ADRunTimeline(report: r) }
                    case "tiers": StudioPicture(badge: "L1 · L2 · L3", title: "Escalations and savings", note: "against the same calls all on L3") { ADTierCard(report: r) }
                    case "adjudicator": StudioPicture(badge: "Adjudicator", title: "Decisions, with evidence", note: "decisions.jsonl") { ADDecisionsCard(decisions: r.decisions, agreement: center.agreement) }
                    case "packs": StudioPicture(badge: "Context packs", title: "What each step was given", note: "\(r.cacheHits) cache hits") { ADPacksCard(report: r) }
                    case "staging": StudioPicture(badge: "Staging", title: "The run folder", note: r.folder.replacingOccurrences(of: NSHomeDirectory(), with: "~")) { ADStagingCard(report: r, listing: center.listing) }
                    case "insights": StudioPicture(badge: "Insights", title: "From every run's tool calls", note: "\(center.insights.count) findings") { ADInsightsCard(insights: center.insights) }
                    default: ADLabelsCard(labels: r.labels)
                    }
                } else if section == "insights" {
                    StudioPicture(badge: "Insights", title: "From every run's tool calls", note: "\(center.insights.count) findings") { ADInsightsCard(insights: center.insights) }
                } else {
                    Text("Run the system to see its \(Self.sections.first { $0.0 == section }?.1.lowercased() ?? "run").").ui(12).foregroundStyle(t.text3.color)
                }
            }
        }
        .onAppear { center.load(); AgentDesignSelfTest.start(center) }
    }
}

// MARK: Pieces

private struct ADProjectLine: View {
    @Environment(\.theme) private var t
    let project: SystemProject
    let arch: AgentArchitecture
    var body: some View {
        HStack(spacing: 8) {
            MicroLabel("System")
            Text("\(project.name) · \(arch.recipeName)").ui(12.5, .semibold).foregroundStyle(t.text.color)
            Text(project.root.replacingOccurrences(of: NSHomeDirectory(), with: "~")).ui(11, mono: true).foregroundStyle(t.text3.color).lineLimit(1).truncationMode(.middle)
        }
    }
}

private struct ADProblemList: View {
    @Environment(\.theme) private var t
    let problems: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(problems, id: \.self) { Text("● " + $0).ui(12).foregroundStyle(t.needsText.color) }
        }
    }
}

struct ADKindChip: View {
    @Environment(\.theme) private var t
    let kind: DesignRoleKind
    var body: some View {
        Text(kind.title.uppercased()).ui(9.5, .bold).tracking(0.5).foregroundStyle(ink)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(fill))
            .accessibilityLabel(kind.title)
    }
    var pastel: Pastel {
        switch kind {
        case .orchestrator: return Pastel.named("sky") ?? Pastel.all[0]
        case .planner: return Pastel.named("peach") ?? Pastel.all[1]
        case .worker: return Pastel.named("mint") ?? Pastel.all[2]
        case .adjudicator: return Pastel.named("lavender") ?? Pastel.all[3]
        case .person: return Pastel.named("rose") ?? Pastel.named("pink") ?? Pastel.all[4]
        }
    }
    var fill: Color { t.sticker(pastel).fill.color }
    var ink: Color { t.sticker(pastel).ink.color }
}

private struct ADRoleLanes: View {
    @Environment(\.theme) private var t
    let arch: AgentArchitecture
    let run: DesignRunReport?
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach([DesignRoleKind.orchestrator, .planner, .worker, .adjudicator], id: \.self) { k in
                let roles = arch.roles.filter { $0.kind == k }
                if !roles.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) { ADKindChip(kind: k); Text("decides " + k.decides).ui(11.5).foregroundStyle(t.text3.color) }
                        ADFlowRow(items: roles) { ADRoleCard(c: $0, status: run?.result.nodes[$0.id]) }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) { ADKindChip(kind: .person); Text("decides " + DesignRoleKind.person.decides).ui(11.5).foregroundStyle(t.text3.color) }
                HStack(spacing: 8) {
                    ForEach(arch.gates, id: \.id) { g in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("gate · " + g.id).ui(12, .semibold, mono: true).foregroundStyle(t.text.color)
                            Text(g.asks + ": " + g.answers.joined(separator: " · ")).ui(11).foregroundStyle(t.text2.color)
                        }
                        .padding(8).background(RoundedRectangle(cornerRadius: Radius.row, style: .continuous).fill(t.surface.color))
                        .overlay(RoundedRectangle(cornerRadius: Radius.row, style: .continuous).stroke(t.border.color))
                    }
                }
            }
        }
    }
}

/// A simple wrapping row of fixed-width cards.
private struct ADFlowRow<Item: Identifiable, C: View>: View {
    let items: [Item]
    @ViewBuilder let card: (Item) -> C
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 210, maximum: 280), spacing: 8, alignment: .topLeading)], alignment: .leading, spacing: 8) {
            ForEach(items) { card($0) }
        }
    }
}

private struct ADRoleCard: View {
    @Environment(\.theme) private var t
    let c: RoleContract
    let status: DagNodeRun?
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(c.id).ui(12.5, .semibold, mono: true).foregroundStyle(t.text.color)
                if c.fanOutOver != nil { Text("× per part").ui(10, .semibold).foregroundStyle(t.accentText.color) }
                Spacer()
                if let s = status { ADStatusDot(status: s.status) }
            }
            Text(c.by == "model" ? (c.model ?? "model") : c.by).ui(11, mono: true).foregroundStyle(t.text2.color)
            Text(c.does).ui(11).foregroundStyle(t.text2.color).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Text(c.inputs.map(\.name).joined(separator: ", ") + " → " + c.outputs.filter { $0.type != "result" }.map(\.name).joined(separator: ", "))
                .ui(10.5, mono: true).foregroundStyle(t.text3.color).lineLimit(2)
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Radius.row, style: .continuous).fill(t.surface.color))
        .overlay(RoundedRectangle(cornerRadius: Radius.row, style: .continuous).stroke(t.border.color))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(c.kind.title) \(c.id)")
    }
}

private struct ADStatusDot: View {
    @Environment(\.theme) private var t
    let status: DagNodeStatus
    var body: some View {
        HStack(spacing: 3) {
            Circle().fill(colour).frame(width: 7, height: 7)
            Text(status.rawValue).ui(10).foregroundStyle(t.text3.color)
        }
    }
    var colour: Color {
        switch status {
        case .done, .resumed: return t.diffAddText.color
        case .escalated, .failed: return t.diffDelText.color
        case .skipped: return t.text3.color
        case .pending: return t.separatorStrong.color
        }
    }
}

private struct ADContractRow: View {
    @Environment(\.theme) private var t
    let c: RoleContract
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) { ADKindChip(kind: c.kind); Text(c.id).ui(12.5, .semibold, mono: true).foregroundStyle(t.text.color) }
                Text("\(c.by)\(c.model.map { " · " + $0 } ?? "")\(c.taskType.map { " · " + $0 } ?? "")").ui(11, mono: true).foregroundStyle(t.text3.color)
            }
            .frame(width: 210, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                Text("in  " + (c.inputs.isEmpty ? "—" : c.inputs.map { "\($0.name): \($0.type)" }.joined(separator: " · "))).ui(11, mono: true).foregroundStyle(t.text2.color)
                Text("out " + c.outputs.map { "\($0.name): \($0.type)\($0.values.map { " [" + $0.joined(separator: "|") + "]" } ?? "")" }.joined(separator: " · ")).ui(11, mono: true).foregroundStyle(t.text2.color)
                Text(String(format: "budget %.0f s · %.1f units · %d retry", c.budget.seconds, c.budget.costUnits, c.budget.retries)
                     + " · escalates to " + c.escalatesTo + (c.fanOutOver.map { " · fans out over " + $0 } ?? "")).ui(11).foregroundStyle(t.text3.color)
                Text("stop: " + c.stopRule).ui(11).foregroundStyle(t.text3.color).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .overlay(alignment: .bottom) { Rectangle().fill(t.separator.color).frame(height: 1) }
    }
}

private struct ADRunControls: View {
    @Environment(\.theme) private var t
    @ObservedObject var center = AgentDesignCenter.shared
    var body: some View {
        HStack(spacing: 12) {
            Picker("Request", selection: $center.requestId) {
                ForEach(center.requestIds, id: \.self) { Text($0).tag($0) }
            }
            .frame(width: 160)
            Stepper("Lanes \(center.maxParallel)", value: $center.maxParallel, in: 1...6).frame(width: 120)
            Toggle("Seed a contract fault (fixture)", isOn: $center.seedFault).toggleStyle(.checkbox)
            Button(center.running ? "Running…" : "Run on the emulator") { center.run() }
                .disabled(center.running || center.requestId.isEmpty)
                .keyboardShortcut(.return, modifiers: [.command])
            Button("Forget the cache") { center.clearCache() }.disabled(center.running)
            if let e = center.error { Text(e).ui(11.5).foregroundStyle(t.needsText.color) }
            Spacer()
        }
        .ui(12)
    }
}

/// The plan as columns by depth; each node coloured by its state in the last run; edges drawn behind.
struct ADDagGraph: View {
    @Environment(\.theme) private var t
    let plan: DagPlan
    let arch: AgentArchitecture
    let run: DagRunResult?
    static let h: CGFloat = 50, colGap: CGFloat = 16, rowGap: CGFloat = 12
    var levels: [[String]] { plan.levels ?? [plan.nodes.map(\.id)] }

    var body: some View {
        let rows = levels.map(\.count).max() ?? 1
        return GeometryReader { g in graph(width: g.size.width) }
            .frame(height: CGFloat(rows) * (Self.h + Self.rowGap) + 8)
    }

    func graph(width avail: CGFloat) -> some View {
        let levels = self.levels
        let rows = levels.map(\.count).max() ?? 1
        // Fit the columns to the width (never under 96 pt a node; wider plans scroll).
        let w = max(96, min(150, (avail - CGFloat(levels.count - 1) * Self.colGap) / CGFloat(max(1, levels.count))))
        let height = CGFloat(rows) * (Self.h + Self.rowGap)
        let width = CGFloat(levels.count) * (w + Self.colGap)
        var pos: [String: CGPoint] = [:]
        for (ci, col) in levels.enumerated() {
            let top = (height - CGFloat(col.count) * (Self.h + Self.rowGap)) / 2
            for (ri, id) in col.enumerated() {
                pos[id] = CGPoint(x: CGFloat(ci) * (w + Self.colGap) + w / 2, y: top + CGFloat(ri) * (Self.h + Self.rowGap) + Self.h / 2)
            }
        }
        return ScrollView(.horizontal) {
            ZStack(alignment: .topLeading) {
                Path { path in
                    for n in plan.nodes {
                        guard let to = pos[n.id] else { continue }
                        for a in n.after {
                            guard let from = pos[a] else { continue }
                            let s = CGPoint(x: from.x + w / 2, y: from.y), e = CGPoint(x: to.x - w / 2, y: to.y)
                            path.move(to: s)
                            path.addCurve(to: e, control1: CGPoint(x: s.x + Self.colGap / 2, y: s.y), control2: CGPoint(x: e.x - Self.colGap / 2, y: e.y))
                        }
                    }
                }
                .stroke(t.separatorStrong.color, lineWidth: 1.2)
                ForEach(plan.nodes) { n in
                    if let p = pos[n.id] {
                        ADNodeBox(node: n, kind: arch.contract(n.id)?.kind ?? n.kind, state: run?.nodes[n.id])
                            .frame(width: w, height: Self.h)
                            .position(p)
                    }
                }
            }
            .frame(width: width, height: height, alignment: .topLeading)
            .padding(.vertical, 4)
        }
    }
}

private struct ADNodeBox: View {
    @Environment(\.theme) private var t
    let node: DagNode
    let kind: DesignRoleKind
    let state: DagNodeRun?
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(node.id).ui(11.5, .semibold, mono: true).foregroundStyle(ink).lineLimit(1)
                Spacer(minLength: 0)
                if let tier = state?.tier { Text(tier.label).ui(9.5, .bold, mono: true).foregroundStyle(ink.opacity(0.8)) }
            }
            Text(detail).ui(10).foregroundStyle(ink.opacity(0.85)).lineLimit(1)
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Radius.row, style: .continuous).fill(fill))
        .overlay(RoundedRectangle(cornerRadius: Radius.row, style: .continuous)
            .strokeBorder(ADKindChip(kind: kind).ink, style: StrokeStyle(lineWidth: kind == .worker ? 1 : 2, dash: state?.mode == "recorded" || state?.mode == "cache" ? [4, 2] : [])))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(kind.title) \(node.id), \(state?.status.rawValue ?? "not run")")
    }
    var detail: String {
        guard let s = state else { return kind.title.lowercased() + (node.fanOutOver != nil ? " · per part" : "") }
        var d = s.status.rawValue
        if s.parts > 0 { d += " · \(s.parts) parts" }
        if s.attempts > 1 + max(0, s.parts - 1) { d += " · \(s.attempts) tries" }
        if !s.mode.isEmpty { d += " · " + s.mode }
        return d
    }
    var fill: Color {
        switch state?.status {
        case .done?, .resumed?: return t.diffAddFill.color
        case .escalated?, .failed?: return t.diffDelFill.color
        case .skipped?: return t.control.color.opacity(0.5)
        default: return t.surface.color
        }
    }
    var ink: Color {
        switch state?.status {
        case .done?, .resumed?: return t.diffAddText.color
        case .escalated?, .failed?: return t.diffDelText.color
        default: return t.text.color
        }
    }
}

/// Every attempt as a bar on the virtual clock, one row per step (a fan-out's parts share their step's rows).
private struct ADRunTimeline: View {
    @Environment(\.theme) private var t
    let report: DesignRunReport
    var body: some View {
        let a = report.result.attempts
        let span = max(report.result.wallSeconds, 0.1)
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                MicroLabel("Timeline (virtual clock)")
                Spacer()
                Text(String(format: "wall %.1f s · serial %.1f s · %@", report.result.wallSeconds, report.result.serialSeconds, LatencyModel.label))
                    .ui(10.5).foregroundStyle(t.text3.color)
            }
            GeometryReader { g in
                let lane = g.size.width - 150
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(a.enumerated()), id: \.offset) { _, x in
                        HStack(spacing: 6) {
                            Text(x.node + (x.part.map { "·" + $0 } ?? "") + (x.attempt > 1 ? " #\(x.attempt)" : ""))
                                .ui(10, mono: true).foregroundStyle(t.text2.color).frame(width: 144, alignment: .trailing).lineLimit(1)
                            ZStack(alignment: .leading) {
                                Color.clear.frame(width: lane, height: 10)
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(x.issues.isEmpty ? (x.outcome.tier == .l1 ? t.diffAddText.color.opacity(0.7) : t.accent.color.opacity(x.outcome.tier == .l3 ? 1 : 0.6)) : t.diffDelText.color)
                                    .frame(width: max(2, lane * CGFloat(x.outcome.seconds / span)), height: 10)
                                    .offset(x: lane * CGFloat(x.start / span))
                            }
                        }
                        .frame(height: 12)
                    }
                }
            }
            .frame(height: CGFloat(a.count) * 14 + 4)
            HStack(spacing: 12) {
                legend(t.diffAddText.color.opacity(0.7), "L1 code or cache")
                legend(t.accent.color.opacity(0.6), "L2 cheap model")
                legend(t.accent.color, "L3 strong model")
                legend(t.diffDelText.color, "broke its contract")
            }
        }
        .padding(.top, 6)
    }
    func legend(_ c: Color, _ s: String) -> some View {
        HStack(spacing: 4) { RoundedRectangle(cornerRadius: 2).fill(c).frame(width: 12, height: 8); Text(s).ui(10.5).foregroundStyle(t.text3.color) }
    }
}

private struct ADLabelsCard: View {
    @Environment(\.theme) private var t
    let labels: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            MicroLabel("What this run is (labels)")
            ForEach(labels, id: \.self) { Text("● " + $0).ui(11.5).foregroundStyle(t.text2.color) }
        }
    }
}

private struct ADTierCard: View {
    @Environment(\.theme) private var t
    let report: DesignRunReport
    var body: some View {
        let s = report.savings
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 18) {
                ForEach(ToolTier.allCases, id: \.self) { tier in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(s.calls[tier] ?? 0)").ui(22, .bold).foregroundStyle(t.text.color)
                        Text(tier.title).ui(11).foregroundStyle(t.text2.color)
                        Text("\(Int((s.share(tier) * 100).rounded())) % of calls").ui(10.5).foregroundStyle(t.text3.color)
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Int((s.savedFraction * 100).rounded())) %").ui(22, .bold).foregroundStyle(t.diffAddText.color)
                    Text(String(format: "%.1f of %.1f units against all-L3", s.costUnits, s.l3CostUnits)).ui(11).foregroundStyle(t.text2.color)
                    Text("\(s.escalations) escalation(s)").ui(10.5).foregroundStyle(t.text3.color)
                }
            }
            let climbs = report.result.events.filter { $0.kind == "climb" || $0.kind == "contract" || $0.kind == "escalate" }
            if climbs.isEmpty {
                Text("No call climbed in this run. Tick “Seed a contract fault” to watch the ladder climb.").ui(11.5).foregroundStyle(t.text3.color)
            } else {
                ForEach(Array(climbs.enumerated()), id: \.offset) { _, e in
                    Text(String(format: "%5.1f s  ", e.at) + "\(e.node)  \(e.kind)  \(e.detail)").ui(11, mono: true).foregroundStyle(e.kind == "climb" ? t.accentText.color : t.diffDelText.color)
                }
            }
            Text("Accuracy against all-L3 needs real-mode answers: on recordings every tier plays the same recorded answer, so this run measures cost and calls only.")
                .ui(11).foregroundStyle(t.text3.color).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct ADDecisionsCard: View {
    @Environment(\.theme) private var t
    let decisions: [AdjudicatorDecision]
    let agreement: (AdjudicatorAgreement, String)?
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(decisions, id: \.caseId) { d in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(d.verdict.title).ui(12.5, .bold).foregroundStyle(d.verdict == .accept ? t.diffAddText.color : d.verdict == .person ? t.accentText.color : t.diffDelText.color)
                        Text("rule: " + d.rule).ui(11, mono: true).foregroundStyle(t.text3.color)
                        Text(d.question).ui(12).foregroundStyle(t.text.color)
                    }
                    Text(d.reason).ui(11.5).foregroundStyle(t.text2.color)
                    ForEach(d.evidence, id: \.self) { Text("  · " + $0).ui(11, mono: true).foregroundStyle(t.text3.color) }
                }
            }
            if let (m, who) = agreement {
                Text(String(format: "Seeded disagreements: agrees on %d of %d (%.0f %%). Labels by %@.", m.agreed, m.total, m.rate * 100, who))
                    .ui(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct ADPacksCard: View {
    @Environment(\.theme) private var t
    let report: DesignRunReport
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("With packs \(report.packTokens.withPacks) tokens across the steps, of which \(report.packTokens.cacheablePrefix) a cacheable prefix; carrying every file and the whole run state instead: \(report.packTokens.without) (estimates).")
                .ui(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
            ForEach(report.plan.nodes) { n in
                if let p = report.packs[n.id] {
                    HStack(alignment: .top, spacing: 8) {
                        Text(n.id).ui(11.5, .semibold, mono: true).foregroundStyle(t.text.color).frame(width: 80, alignment: .leading)
                        Text(p.version).ui(11, mono: true).foregroundStyle(t.text3.color).frame(width: 120, alignment: .leading)
                        Text(p.items.map { ($0.kind == $0.name ? $0.kind : "\($0.kind) \($0.name)") + " (\($0.freshness.label))" }.joined(separator: " · "))
                            .ui(11).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

private struct ADStagingCard: View {
    @Environment(\.theme) private var t
    let report: DesignRunReport
    let listing: [(path: String, bytes: Int)]
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(String(format: "Passed by reference: %d tokens read, against %d if every step carried the whole run state (%.0f %% fewer, estimates).",
                            report.staging.byReferenceTokens, report.staging.inlineTokens, report.staging.fraction * 100))
                    .ui(11.5).foregroundStyle(t.text2.color)
                Spacer()
                Button("Show in Finder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: report.folder) }
            }
            let shown = listing.filter { !$0.path.hasPrefix("refs/") }
            ForEach(shown, id: \.path) { f in
                HStack {
                    Text(f.path).ui(11, mono: true).foregroundStyle(t.text2.color)
                    Spacer()
                    Text("\(f.bytes) B").ui(10.5, mono: true).foregroundStyle(t.text3.color)
                }
            }
            Text("refs/: \(listing.filter { $0.path.hasPrefix("refs/") }.count) content-addressed intermediates").ui(11, mono: true).foregroundStyle(t.text3.color)
        }
    }
}

private struct ADInsightsCard: View {
    @Environment(\.theme) private var t
    let insights: [ToolInsight]
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if insights.isEmpty { Text("No runs yet. Run the system once (twice shows the cache).").ui(12).foregroundStyle(t.text3.color) }
            ForEach(insights) { i in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(i.kind.title).ui(12, .semibold).foregroundStyle(t.text.color)
                        Text(i.tool).ui(11.5, mono: true).foregroundStyle(t.text2.color)
                        Text("× \(i.count)").ui(11).foregroundStyle(t.text3.color)
                    }
                    ForEach(i.evidence, id: \.self) { Text("  · " + $0).ui(11, mono: true).foregroundStyle(t.text3.color) }
                    Text("→ " + i.suggestion).ui(11.5).foregroundStyle(t.accentText.color)
                }
            }
        }
    }
}
