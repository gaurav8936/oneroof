import SwiftUI

// ONR-96 · iPad lane D: the BUILD / SANDBOX pages the Mac gained on 2026-12-16 and before.
// QA › Run (Mac ONR-89, Core/QARun.swift): plans defined in QA, runs started as new sessions, each scenario's result,
// filtered by project, initiative, plan, area and verdict. Train › Router (Core/Experiments/ModelRouterV0.swift):
// per-step routes and the exam. Factory › Agent runs (Core/AgentDesign/RunStaging.swift). Read-only: starting a QA run
// and training the router stay on the Mac (it owns the tester session and the training). Needs helper 0.21.0
// (bridge/buildmore.py).

// MARK: - What the helper sends

struct QAScenarioRow: Codable, Hashable, Identifiable {
    let id: String
    let title: String
    let area: String
    let issue: String?
    let steps: [String]
    let expected: String
    let evidence: String?
    let mayChange: Bool?
    let drivesUI: Bool?
}
struct QAPlanRow: Codable, Hashable, Identifiable {
    let id: String
    let title: String
    let summary: String
    let project: String
    let initiative: String?
    let issues: [String]
    let agent: String?
    let skill: String?
    let scenarios: [QAScenarioRow]
    let areas: [String]
}
struct QAResultRow: Codable, Hashable {
    let scenario: String
    let verdict: String
    let summary: String
    let evidence: String?
    let at: String?
    let area: String?
}
struct QARunRow: Codable, Hashable, Identifiable {
    let id: String
    let planId: String
    let planTitle: String
    let project: String
    let initiative: String?
    let sessionId: String?
    let sessionName: String?
    let startedAt: String
    let scenarioCount: Int
    let pending: Int
    let finished: Bool
    let counts: [String: Int]
    let results: [QAResultRow]
    let unknown: [QAResultRow]
    let scenarios: [QAScenarioRow]?
}
struct QAPlanRef: Codable, Hashable { let id: String; let title: String }
struct QAFilters: Codable, Hashable {
    let projects: [String]
    let initiatives: [String]
    let plans: [QAPlanRef]
    let areas: [String]
    let verdicts: [String]
}
struct QARunPage: Codable { let plans: [QAPlanRow]; let runs: [QARunRow]; let filters: QAFilters; let note: String? }

struct RouterCandidateRow: Codable, Hashable {
    let model: String
    let n: Int
    let passes: Int
    let invalid: Int
    let lcb: Double?
    let meanCost: Double?
    let medianLatency: Double?
    let state: String
}
struct RouterStepRow: Codable, Hashable, Identifiable {
    let step: String
    let taskType: String
    let incumbent: String
    let candidates: [RouterCandidateRow]
    var id: String { step + "|" + taskType }
}
struct RouterMoveRow: Codable, Hashable {
    let step: String?
    let model: String?
    let from: String?
    let to: String?
    let n: Int?
    let lcb: Double?
    let at: String?
    let why: String?
}
struct RouterBody: Codable { let trainedAt: String; let rule: String; let sources: [String]; let steps: [RouterStepRow]; let fitness: [RouterMoveRow] }
struct RouterPage: Codable { let router: RouterBody?; let projects: [String]?; let projectId: String?; let note: String? }

struct DesignRunRow: Codable, Hashable, Identifiable {
    let id: String
    let title: String
    let state: String?
    let stage: String?
    let files: [String]
    let mtime: Double
    let escalations: Int
    let decisions: Int
}
struct DesignRunsPage: Codable { let runs: [DesignRunRow]; let note: String? }

extension BridgeClient {
    func qaRuns(project: String?, initiative: String?, plan: String?, area: String?, verdict: String?) async throws -> QARunPage {
        var c = URLComponents()
        c.queryItems = [("project", project), ("initiative", initiative), ("plan", plan), ("area", area), ("verdict", verdict)]
            .compactMap { k, v in v.map { URLQueryItem(name: k, value: $0) } }
        return try await request("GET", "/api/qa" + (c.queryItems?.isEmpty == false ? "?" + (c.percentEncodedQuery ?? "") : ""))
    }
    func router(project: String?) async throws -> RouterPage {
        var c = URLComponents()
        c.queryItems = project.map { [URLQueryItem(name: "project", value: $0)] }
        return try await request("GET", "/api/studio/router" + (project != nil ? "?" + (c.percentEncodedQuery ?? "") : ""))
    }
    func designRuns() async throws -> DesignRunsPage { try await request("GET", "/api/studio/design-runs") }
}

enum BuildMore {
    static let helper = "0.21.0"
    static func explain(_ error: Error) -> String { DeskError.explain(error).replacingOccurrences(of: DeskError.helperNeeded, with: helper) }
    static func verdictColor(_ v: String) -> Color {
        switch v { case "pass": return .green; case "fail": return .red; case "blocked": return .orange; default: return .gray }
    }
}

// MARK: - QA › Run

/// QA's two halves, as on the Mac: Trials (the rig and its runs) and Run (plans run by a tester session).
enum QAMode: String, CaseIterable { case trials = "Trials", run = "Run" }

struct PadQARun: View {
    @Binding var mode: QAMode
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @State private var page: QARunPage?
    @State private var error: String?
    @State private var runId: String?
    @State private var project: String?
    @State private var initiative: String?
    @State private var plan: String?
    @State private var area: String?
    @State private var verdict: String?
    private var look: Look { Look(stored: lookName) }
    private var key: String { [project, initiative, plan, area, verdict].map { $0 ?? "" }.joined(separator: "|") }

    var body: some View {
        NavigationSplitView {
            List(selection: $runId) {
                Section { PlaceTabs(tab: $mode) }.listRowBackground(Color.clear)
                if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                if let note = page?.note { Text(note).font(.callout).foregroundStyle(look.text2) }
                if let f = page?.filters { Section("FILTER") { filters(f) } }
                Section("RUNS") {
                    if page != nil && (page?.runs.isEmpty ?? true) { Text("No run matches.").foregroundStyle(look.text3) }
                    ForEach(page?.runs ?? []) { r in runRow(r).tag(r.id) }
                }
                if let plans = page?.plans, !plans.isEmpty {
                    Section("PLANS") {
                        ForEach(plans) { p in
                            NavigationLink { planDetail(p) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.title).font(.headline)
                                    Text("\(p.project)\(p.initiative.map { " · \($0)" } ?? "") · \(p.scenarios.count) scenarios")
                                        .font(.caption).foregroundStyle(look.text3)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("QA")
            .refreshable { await load() }
        } detail: {
            if let r = page?.runs.first(where: { $0.id == runId }) ?? page?.runs.first { runDetail(r) }
            else { ContentUnavailableView("No QA run", systemImage: "checklist", description: Text("Pick a run.")) }
        }
        .task(id: key) { await load() }
    }

    @ViewBuilder private func filters(_ f: QAFilters) -> some View {
        picker("Project", f.projects.map { ($0, $0) }, $project)
        if !f.initiatives.isEmpty { picker("Initiative", f.initiatives.map { ($0, $0) }, $initiative) }
        picker("Plan", f.plans.map { ($0.id, $0.title) }, $plan)
        picker("Area", f.areas.map { ($0, $0) }, $area)
        picker("Verdict", f.verdicts.map { ($0, $0.capitalized) }, $verdict)
    }

    private func picker(_ title: String, _ options: [(String, String)], _ value: Binding<String?>) -> some View {
        Picker(title, selection: value) {
            Text("All").tag(String?.none)
            ForEach(options, id: \.0) { Text($0.1).tag(String?.some($0.0)) }
        }
    }

    private func runRow(_ r: QARunRow) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(r.planTitle.isEmpty ? r.planId : r.planTitle).font(.headline).lineLimit(2)
                Spacer()
                Pill(text: r.finished ? "DONE" : "\(r.pending) TO GO", color: r.finished ? .green : .orange)
            }
            HStack(spacing: 8) {
                Text("\(r.counts["pass"] ?? 0)✓").foregroundStyle(.green)
                Text("\(r.counts["fail"] ?? 0)✗").foregroundStyle((r.counts["fail"] ?? 0) > 0 ? .red : look.text3)
                if (r.counts["blocked"] ?? 0) > 0 { Text("\(r.counts["blocked"] ?? 0) blocked").foregroundStyle(.orange) }
                Text(Studio.ago(r.startedAt)).foregroundStyle(look.text3)
            }
            .font(.caption.monospacedDigit())
            Text(r.project + (r.initiative.map { " · \($0)" } ?? "")).font(.caption2).foregroundStyle(look.text3)
        }
    }

    private func runDetail(_ r: QARunRow) -> some View {
        let byId = Dictionary((r.scenarios ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return List {
            Section {
                HStack(spacing: 18) {
                    ForEach(["pass", "fail", "blocked", "skipped"], id: \.self) { v in
                        VStack(spacing: 2) {
                            Text("\(r.counts[v] ?? 0)").font(.title2.monospacedDigit().weight(.semibold))
                                .foregroundStyle((r.counts[v] ?? 0) > 0 ? BuildMore.verdictColor(v) : look.text3)
                            Text(v.capitalized).font(.caption).foregroundStyle(look.text3)
                        }
                    }
                    VStack(spacing: 2) {
                        Text("\(r.pending)").font(.title2.monospacedDigit().weight(.semibold)).foregroundStyle(r.pending > 0 ? .orange : look.text3)
                        Text("Pending").font(.caption).foregroundStyle(look.text3)
                    }
                    Spacer()
                }
                if let s = r.sessionName ?? r.sessionId {
                    Label("Tester session: \(s)", systemImage: "rectangle.stack").font(.caption).foregroundStyle(look.text2)
                }
                Text("Started \(Studio.ago(r.startedAt)) · \(r.scenarioCount) scenarios · \(r.project)").font(.caption).foregroundStyle(look.text3)
            }
            Section("RESULTS") {
                if r.results.isEmpty { Text(r.pending > 0 ? "The tester has not written a result that matches yet." : "No result matches the filter.").foregroundStyle(look.text3) }
                ForEach(r.results, id: \.scenario) { res in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline) {
                            Pill(text: res.verdict.uppercased(), color: BuildMore.verdictColor(res.verdict))
                            Text(byId[res.scenario]?.title ?? res.scenario).font(.subheadline.weight(.semibold)).foregroundStyle(look.text)
                            Spacer()
                            if let a = res.area { Text(a).font(.caption2.monospaced()).foregroundStyle(look.text3) }
                        }
                        if let i = byId[res.scenario]?.issue { Text(i).font(.caption.monospaced()).foregroundStyle(look.text2) }
                        Text(res.summary).font(.callout).foregroundStyle(look.text2).fixedSize(horizontal: false, vertical: true)
                        if let e = res.evidence { Text(e).font(.caption.monospaced()).foregroundStyle(look.text3).lineLimit(4) }
                    }
                    .padding(.vertical, 2)
                }
            }
            if !r.unknown.isEmpty {
                Section("NOT IN THIS RUN (not counted)") {
                    ForEach(r.unknown, id: \.scenario) { u in Text("\(u.scenario) · \(u.verdict) · \(u.summary)").font(.caption).foregroundStyle(look.text3) }
                }
            }
            Section { OnTheMac(text: "Starting a QA run stays on the Mac: Run starts a new tester session there, which then shows in Sessions.") }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(look.window)
        .navigationTitle(r.planTitle.isEmpty ? "QA run" : r.planTitle)
    }

    private func planDetail(_ p: QAPlanRow) -> some View {
        List {
            Section {
                Text(p.summary).foregroundStyle(look.text2)
                if !p.issues.isEmpty { Text(p.issues.joined(separator: " · ")).font(.caption.monospaced()).foregroundStyle(look.text3) }
                if let a = p.agent { Text("Tester: \(a)\(p.skill.map { " · skill \($0)" } ?? "")").font(.caption).foregroundStyle(look.text3) }
            }
            ForEach(p.areas, id: \.self) { area in
                Section(area.uppercased()) {
                    ForEach(p.scenarios.filter { $0.area == area }) { s in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(s.title).font(.subheadline.weight(.semibold))
                                if s.drivesUI == true { Pill(text: "CLICKS THROUGH THE APP", color: .orange) }
                                if s.mayChange == true { Pill(text: "MAY CHANGE THINGS", color: .purple) }
                            }
                            ForEach(Array(s.steps.enumerated()), id: \.offset) { i, st in
                                Text("\(i + 1). \(st)").font(.caption).foregroundStyle(look.text2).fixedSize(horizontal: false, vertical: true)
                            }
                            Text("Expected: \(s.expected)").font(.caption).foregroundStyle(look.text3).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        .navigationTitle(p.title)
    }

    private func load() async {
        guard let c = model.client else { return }
        do {
            page = try await c.qaRuns(project: project, initiative: initiative, plan: plan, area: area, verdict: verdict)
            error = nil
        } catch { self.error = BuildMore.explain(error) }
    }
}

// MARK: - Train › Router

struct PadRouterSections: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @State private var page: RouterPage?
    @State private var error: String?
    @State private var project: String?
    private var look: Look { Look(stored: lookName) }

    var body: some View {
        Group {
            if let error { Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) } }
            if let ps = page?.projects, ps.count > 1 {
                Section {
                    Picker("Project", selection: Binding(get: { project ?? page?.projectId }, set: { project = $0 })) {
                        ForEach(ps, id: \.self) { Text($0).tag(String?.some($0)) }
                    }
                }
            }
            if let note = page?.note { Section { Text(note).foregroundStyle(look.text2) } }
            if let r = page?.router {
                Section("ROUTER") {
                    Text("Trained \(Studio.ago(r.trainedAt)) from \(r.sources.count) run\(r.sources.count == 1 ? "" : "s")").font(.caption).foregroundStyle(look.text2)
                    Text(r.rule).font(.caption).foregroundStyle(look.text3).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(r.steps) { s in
                    Section("\(s.step.uppercased()) · \(s.taskType)") {
                        Text("Incumbent: \(s.incumbent)").font(.caption.monospaced()).foregroundStyle(look.text2)
                        ForEach(s.candidates, id: \.model) { c in
                            HStack {
                                Pill(text: c.state.uppercased(), color: ["eligible", "canary"].contains(c.state) ? .green : .gray)
                                Text(c.model).font(.callout.monospaced()).lineLimit(1)
                                Spacer()
                                Text("\(c.passes)/\(c.n)" + (c.lcb.map { String(format: " · LCB %.2f", $0) } ?? "") + (c.meanCost.map { " · " + Studio.money($0) } ?? ""))
                                    .font(.caption.monospacedDigit()).foregroundStyle(look.text3)
                            }
                        }
                    }
                }
                if !r.fitness.isEmpty {
                    Section("FITNESS") {
                        ForEach(Array(r.fitness.reversed().enumerated()), id: \.offset) { _, m in
                            Text("\(m.step ?? "") · \(m.model ?? ""): \(m.from ?? "") → \(m.to ?? "")\(m.why.map { " · \($0)" } ?? "")")
                                .font(.caption).foregroundStyle(look.text2)
                        }
                    }
                }
            }
            Section { OnTheMac(text: "Training and examining the router stay on the Mac (Train › Router).") }
        }
        .task(id: project ?? "") { await load() }
    }

    private func load() async {
        guard let c = model.client else { return }
        do { page = try await c.router(project: project); error = nil } catch { self.error = BuildMore.explain(error) }
    }
}

// MARK: - Factory › Agent runs

struct PadDesignRunSections: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @State private var page: DesignRunsPage?
    @State private var error: String?
    private var look: Look { Look(stored: lookName) }

    var body: some View {
        Group {
            if let error { Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) } }
            if let note = page?.note { Section { Text(note).foregroundStyle(look.text2) } }
            if let runs = page?.runs, !runs.isEmpty {
                Section("AGENT DESIGN RUNS") {
                    ForEach(runs) { r in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                if let s = r.state { Pill(text: s.uppercased(), color: Studio.statusColor(s)) }
                                Text(r.title).font(.headline).lineLimit(2)
                                Spacer()
                                Text(Studio.ago(ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: r.mtime)))).font(.caption).foregroundStyle(look.text3)
                            }
                            HStack(spacing: 10) {
                                if let st = r.stage { Text(st) }
                                Text("\(r.escalations) escalation\(r.escalations == 1 ? "" : "s")")
                                Text("\(r.decisions) decision\(r.decisions == 1 ? "" : "s")")
                                Text("\(r.files.count) files")
                            }
                            .font(.caption).foregroundStyle(look.text2)
                        }
                    }
                }
            }
            Section { OnTheMac(text: "Starting a design run and answering its gates stay on the Mac (Factory › Agent run).") }
        }
        .task { await load() }
    }

    private func load() async {
        guard let c = model.client else { return }
        do { page = try await c.designRuns(); error = nil } catch { self.error = BuildMore.explain(error) }
    }
}
