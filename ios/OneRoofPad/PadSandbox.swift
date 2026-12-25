import SwiftUI

// LAB-2875 · iPad v5 · the SANDBOX places, as the Mac shows them (One Roof 2.1.3): Emulator (a copy of the system on its
// dataset: the system project and what the emulator saved: cases with their steps, the audit trail), Trials (every stored
// run per project, and a run's scenarios and faults with their result and what failed) and Learn (the Agentic Engineering
// cards by band, "Use in a session", and the shared Learn page with the radio, writing and the narration player).
// Running the emulator or a trial stays on the Mac. Needs helper 0.14.0 (bridge/sandbox.py).

// MARK: - What the helper sends

struct EmuStep: Codable, Hashable { let role: String?; let model: String?; let status: String?; let ms: Double? }
struct EmuCase: Codable, Hashable, Identifiable {
    let id: String
    let createdAt: Double?
    let useCase: String?
    let recipe: String?
    let state: String?
    let channel: String?
    let sender: String?
    let text: String?
    let mode: String?
    let ms: Double?
    let cost: Double?
    let steps: [EmuStep]
}
struct EmuAudit: Codable, Hashable { let seq: Int?; let ts: Double?; let kind: String?; let actor: String?; let subject: String? }
struct EmuUseCase: Codable, Hashable { let id: String?; let title: String?; let description: String? }
struct EmuProject: Codable, Hashable, Identifiable {
    let id: String
    let name: String
    let version: String?
    let customer: String?
    let purpose: String?
    let regulators: [String]
    let archetypes: [String]
    let dataClasses: [String]
    let readOnly: Bool
    let snapshotOf: String?
    let useCases: [EmuUseCase]
    let recipes: Int
    let agents: Int
    let data: [String: Int]
    let cases: [EmuCase]
    let audit: [EmuAudit]
    let evalRuns: Int
    let saved: Bool
}
struct EmulatorPage: Codable { let projects: [EmuProject]; let note: String? }

struct TrialRunRow: Codable, Hashable {
    let number: Int
    let at: String?
    let mode: String?
    let target: String?
    let set: String?
    let trigger: String?
    let passed: Int?
    let failed: Int?
    let changed: Int?
    let skipped: Int?
    let total: Int?
    let seconds: Double?
}
struct TrialProject: Codable, Hashable, Identifiable { let key: String; let name: String; let runs: [TrialRunRow]; var id: String { key } }
struct TrialScenario: Codable, Hashable, Identifiable {
    let code: String?
    let id: String?
    let title: String?
    let result: String?
    let baseline: String?
    let baselineDiff: [String]
    let tags: [String]
    let seconds: Double?
    let expectations: Int
    let failedExpectations: [String]
    let fault: Bool
}
struct TrialRunDetail: Codable {
    let key: String
    let number: Int
    let at: String?
    let mode: String?
    let target: String?
    let passed: Int?
    let failed: Int?
    let changed: Int?
    let total: Int?
    let seconds: Double?
    let project: String?
    let scenarios: [TrialScenario]
}
struct TrialStarted: Codable { let ok: Bool; let project: String?; let set: String?; let mode: String? }
struct TrialsPage: Codable { let projects: [TrialProject]; let run: TrialRunDetail?; let note: String? }

struct LearnCard: Codable, Hashable, Identifiable {
    let slug: String
    let name: String?
    let title: String?
    let subtitle: String?
    let kind: String?
    let track: String?
    let description: String?
    let triggers: [String]
    let seconds: Double?
    var id: String { slug }
}
struct LearnBand: Codable, Hashable, Identifiable {
    let id: String
    let n: String?
    let zone: String?
    let title: String?
    let subtitle: String?
    let definition: String?
    let tracks: [String]
    let startHere: [String]
}
struct LearnPage: Codable { let title: String?; let bands: [LearnBand]; let cards: [LearnCard]; let web: String?; let note: String? }

extension BridgeClient {
    func emulator() async throws -> EmulatorPage { try await request("GET", "/api/emulator") }
    func trials(key: String? = nil, n: Int? = nil) async throws -> TrialsPage {
        var c = URLComponents()
        c.queryItems = [key.map { URLQueryItem(name: "key", value: $0) }, n.map { URLQueryItem(name: "n", value: "\($0)") }].compactMap { $0 }
        return try await request("GET", "/api/trials" + (c.queryItems?.isEmpty == false ? "?" + (c.percentEncodedQuery ?? "") : ""))
    }
    func learn() async throws -> LearnPage { try await request("GET", "/api/learn") }
    /// LAB-2886 · a mock trial run on the Mac (helper 0.16.0).
    func startTrial(set: String? = nil) async throws -> TrialStarted {
        try await request("POST", "/api/trials/run", body: set.map { ["set": $0] } ?? [:])
    }
}

private enum Sandbox {
    static func explain(_ e: Error) -> String { DeskError.explain(e).replacingOccurrences(of: DeskError.helperNeeded, with: "0.14.0") }
}

private struct Tag: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text).font(.caption2.weight(.bold)).lineLimit(1).fixedSize()
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.16))).foregroundStyle(color)
    }
}

private struct MacNote: View {
    let text: String
    var body: some View { Label(text, systemImage: "desktopcomputer").font(.caption).foregroundStyle(.secondary) }
}

// MARK: - Emulator

enum EmulatorTab: String, CaseIterable {   // ONR-100: The system, The dataset, Endpoints and mocks
    case project = "Project", system = "The system", dataset = "The dataset", endpoints = "Endpoints", map = "Map", cases = "Cases", audit = "Audit"
}

struct PadEmulator: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @AppStorage("padEmulatorTab") private var tab: EmulatorTab = .project
    @AppStorage("padEmulatorProject") private var projectId = ""
    @State private var page: EmulatorPage?
    @State private var error: String?
    private var look: Look { Look(stored: lookName) }
    private var project: EmuProject? { page?.projects.first { $0.id == projectId } ?? page?.projects.first }

    var body: some View {
        NavigationStack {
          VStack(spacing: 0) {
            Picker("", selection: $tab) { ForEach(EmulatorTab.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).padding(.horizontal).padding(.vertical, 8)
            if tab == .map { PadWorkbench() } else {
            List {
                if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                if let note = page?.note { Text(note).foregroundStyle(look.text2) }
                if let p = project {
                    switch tab {
                    case .project, .map: projectSections(p)
                    case .cases: caseSections(p)
                    case .audit: auditSection(p)
                    case .system: PadEmulatorPartsSections(part: .system, project: p.id)   // ONR-100 (PadBuildParked.swift)
                    case .dataset: PadEmulatorPartsSections(part: .dataset, project: p.id)
                    case .endpoints: PadEmulatorPartsSections(part: .endpoints, project: p.id)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            }
          }
            .background(look.window)
            .navigationTitle(project.map { "Emulator · \($0.name)" } ?? "Emulator")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if (page?.projects.count ?? 0) > 1 {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            ForEach(page?.projects ?? []) { p in Button(p.name) { projectId = p.id } }
                        } label: { Label("Project", systemImage: "shippingbox") }
                    }
                }
            }
            .refreshable { await load() }
            .task { await load() }
        }
    }

    @ViewBuilder private func projectSections(_ p: EmuProject) -> some View {
        Section("SYSTEM PROJECT") {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(p.name).font(.title3.weight(.bold)).foregroundStyle(look.text)
                    if let v = p.version { Text(v).font(.caption.monospaced()).foregroundStyle(look.text3) }
                    if p.readOnly { Tag(text: "READ-ONLY", color: .gray) }
                    Spacer()
                }
                if let c = p.customer { Text(c).font(.callout.weight(.semibold)).foregroundStyle(look.text2) }
                if let pu = p.purpose { Text(pu).font(.callout).foregroundStyle(look.text2) }
                if let s = p.snapshotOf { Text("A snapshot of \(s)").font(.caption).foregroundStyle(look.text3) }
            }
            if !p.regulators.isEmpty { LabeledContent("Regulators", value: p.regulators.joined(separator: " · ")) }
            if !p.dataClasses.isEmpty { LabeledContent("Data classes", value: p.dataClasses.joined(separator: " · ")) }
            LabeledContent("Recipes · agents", value: "\(p.recipes) · \(p.agents)")
            LabeledContent("Dataset", value: p.data.sorted { $0.key < $1.key }.map { "\($0.value) \($0.key)" }.joined(separator: " · "))
        }
        if !p.useCases.isEmpty {
            Section("USE CASES") {
                ForEach(p.useCases, id: \.self) { u in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(u.title ?? u.id ?? "").font(.headline).foregroundStyle(look.text)
                        if let d = u.description { Text(d).font(.caption).foregroundStyle(look.text2) }
                    }
                }
            }
        }
        Section("WHAT THE EMULATOR SAVED") {
            LabeledContent("Cases", value: "\(p.cases.count)")
            LabeledContent("Audit entries", value: "\(p.audit.count)")
            LabeledContent("Eval runs", value: "\(p.evalRuns)")
        }
        Section { MacNote(text: "Run the emulator, send a request and replay recordings on the Mac (Emulator): it runs inside the app there.") }
    }

    @ViewBuilder private func caseSections(_ p: EmuProject) -> some View {
        Section("CASES · NEWEST FIRST") {
            if p.cases.isEmpty { Text("No case yet. Send one from the Emulator on the Mac.").foregroundStyle(look.text3) }
            ForEach(p.cases) { c in
                DisclosureGroup {
                    ForEach(Array(c.steps.enumerated()), id: \.offset) { _, s in
                        HStack {
                            Text(s.role ?? "?").font(.caption.monospaced().weight(.semibold)).frame(width: 110, alignment: .leading)
                            Text(s.model ?? "").font(.caption.monospaced()).foregroundStyle(look.text2).lineLimit(1)
                            Spacer()
                            if let st = s.status { Tag(text: st.uppercased(), color: Studio.statusColor(st == "ok" ? "done" : st)) }
                            if let ms = s.ms { Text("\(Int(ms)) ms").font(.caption.monospacedDigit()).foregroundStyle(look.text3) }
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Tag(text: (c.state ?? "?").uppercased(), color: Studio.statusColor(c.state == "needs_review" ? "review" : c.state))
                            Text(c.recipe ?? c.useCase ?? "").font(.caption.monospaced()).foregroundStyle(look.text2)
                            Spacer()
                            if let t = c.createdAt { Text(Date(timeIntervalSince1970: t).formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(look.text3) }
                        }
                        Text(c.text ?? c.id).font(.callout).foregroundStyle(look.text).lineLimit(3)
                        HStack(spacing: 10) {
                            if let m = c.mode { Text(m) }
                            if let ms = c.ms { Text("\(Int(ms)) ms") }
                            if let cost = c.cost { Text(Studio.money(cost)) }
                            Text("\(c.steps.count) steps")
                            if let s = c.sender { Text(s).lineLimit(1) }
                        }
                        .font(.caption.monospacedDigit()).foregroundStyle(look.text3)
                    }
                }
            }
        }
    }

    @ViewBuilder private func auditSection(_ p: EmuProject) -> some View {
        Section("AUDIT TRAIL") {
            if p.audit.isEmpty { Text("Nothing recorded yet.").foregroundStyle(look.text3) }
            ForEach(Array(p.audit.enumerated()), id: \.offset) { _, a in
                HStack(alignment: .top, spacing: 10) {
                    Text("#\(a.seq ?? 0)").font(.caption.monospacedDigit()).foregroundStyle(look.text3).frame(width: 40, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(a.kind ?? "").font(.caption.weight(.bold)).foregroundStyle(look.accent)
                            Text(a.actor ?? "").font(.caption).foregroundStyle(look.text2)
                        }
                        Text(a.subject ?? "").font(.caption.monospaced()).foregroundStyle(look.text)
                    }
                    Spacer()
                    if let t = a.ts { Text(Date(timeIntervalSince1970: t).formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(look.text3) }
                }
            }
        }
    }

    private func load() async {
        guard let c = model.client else { return }
        do { page = try await c.emulator(); error = nil } catch { self.error = Sandbox.explain(error) }
    }
}

// MARK: - Trials

struct PadTrials: View {
    @AppStorage("padQAMode") private var mode: QAMode = .trials   // ONR-96 · QA › Run (PadBuildMore.swift)
    var body: some View {
        switch mode {
        case .trials: PadTrialsRuns(mode: $mode)
        case .run: PadQARun(mode: $mode)
        }
    }
}

/// QA › Trials: the rig's trial runs (LAB-2875).
struct PadTrialsRuns: View {
    @Binding var mode: QAMode
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @State private var page: TrialsPage?
    @State private var key: String?
    @State private var number: Int?
    @State private var only = "all"
    @State private var error: String?
    @State private var started: String?
    @State private var starting = false
    private var look: Look { Look(stored: lookName) }

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { key }, set: { key = $0; number = nil })) {
                Section { PlaceTabs(tab: $mode) }.listRowBackground(Color.clear)
                if let note = page?.note { Text(note).font(.callout).foregroundStyle(look.text2) }
                ForEach(page?.projects ?? []) { p in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(p.name).font(.headline)
                        HStack(spacing: 8) {
                            Text("\(p.runs.count) run\(p.runs.count == 1 ? "" : "s")")
                            if let r = p.runs.first { Text(Studio.ago(r.at)) }
                        }
                        .font(.caption).foregroundStyle(look.text3)
                        Text(p.key).font(.caption2.monospaced()).foregroundStyle(look.text3)
                    }
                    .tag(p.key)
                }
            }
            .navigationTitle("QA")
            .refreshable { await load() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { Task { await run() } } label: { Label("Run (mock)", systemImage: "play.fill") }.disabled(starting)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let started { Text(started).font(.caption).foregroundStyle(.secondary).padding(8).frame(maxWidth: .infinity).background(.bar) }
            }
        } detail: {
            detail
        }
        .task(id: "\(key ?? "")|\(number ?? -1)") { await load() }
    }

    @ViewBuilder private var detail: some View {
        if let error {
            Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).padding()
        } else if let run = page?.run {
            let runs = page?.projects.first { $0.key == run.key }?.runs ?? []
            List {
                Section {
                    HStack(spacing: 18) {
                        stat("\(run.passed ?? 0)", "passed", .green)
                        stat("\(run.failed ?? 0)", "failed", (run.failed ?? 0) > 0 ? .red : look.text3)
                        stat("\(run.changed ?? 0)", "changed", (run.changed ?? 0) > 0 ? .orange : look.text3)
                        stat("\(run.total ?? run.scenarios.count)", "in all", look.text2)
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("Run \(run.number) · \(run.mode ?? "") · \(run.target ?? "")").font(.caption.monospaced())
                            Text(Studio.ago(run.at) + (run.seconds.map { String(format: " · %.1f s", $0) } ?? "")).font(.caption)
                        }
                        .foregroundStyle(look.text2)
                    }
                    if runs.count > 1 {
                        Picker("Run", selection: Binding(get: { number ?? run.number }, set: { number = $0 })) {
                            ForEach(runs, id: \.number) { r in
                                Text("Run \(r.number) · \(r.passed ?? 0)✓ \(r.failed ?? 0)✗ · \(Studio.ago(r.at))").tag(r.number)
                            }
                        }
                    }
                    Picker("Show", selection: $only) {
                        Text("All").tag("all"); Text("Failed").tag("fail"); Text("Changed").tag("changed"); Text("Faults").tag("fault")
                    }
                    .pickerStyle(.segmented)
                }
                Section(run.project?.uppercased() ?? "SCENARIOS") {
                    ForEach(run.scenarios.filter(keep)) { s in scenario(s) }
                }
                Section { MacNote(text: "Run a trial, the rig, cast, suites, impact and the failure replay stay on the Mac (QA).") }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(look.window)
            .navigationTitle("Run \(run.number)")
        } else {
            ContentUnavailableView("No trial run", systemImage: "flask", description: Text(page?.note ?? "Pick a project."))
        }
    }

    /// LAB-2886 · run every scenario in mock mode on the Mac (no model called, nothing spent), behind Face ID; the new
    /// run shows here when it finishes.
    private func run() async {
        guard let c = model.client else { return }
        if case .failure(let e) = await Guarded.confirm("Run the trials on your Mac (mock)") { error = e.message; return }
        starting = true
        defer { starting = false }
        do {
            let s = try await c.startTrial()
            started = "Started on the Mac: \(s.project ?? "") · \(s.set ?? "all") · mock. It shows here in a few seconds."
            try? await Task.sleep(for: .seconds(8))
            key = nil; number = nil
            await load()
        } catch { self.error = DeskError.explain(error).replacingOccurrences(of: DeskError.helperNeeded, with: "0.16.0") }
    }

    private func keep(_ s: TrialScenario) -> Bool {
        switch only {
        case "fail": return s.result != "pass"
        case "changed": return (s.baseline ?? "same") != "same"
        case "fault": return s.fault
        default: return true
        }
    }

    private func stat(_ v: String, _ label: String, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(v).font(.title.weight(.bold).monospacedDigit()).foregroundStyle(c)
            Text(label).font(.caption).foregroundStyle(look.text3)
        }
    }

    private func scenario(_ s: TrialScenario) -> some View {
        DisclosureGroup {
            if !s.failedExpectations.isEmpty {
                ForEach(s.failedExpectations, id: \.self) { Label($0, systemImage: "xmark.circle").font(.caption).foregroundStyle(.red) }
            }
            ForEach(s.baselineDiff, id: \.self) { Text($0).font(.caption.monospaced()).foregroundStyle(.orange) }
            LabeledContent("Expectations", value: "\(s.expectations)").font(.caption)
            if !s.tags.isEmpty { Text(s.tags.joined(separator: " · ")).font(.caption.monospaced()).foregroundStyle(look.text3) }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Text(s.code ?? "").font(.caption.monospaced().weight(.bold)).foregroundStyle(s.fault ? .orange : look.accent).frame(width: 46, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.title ?? s.id ?? "").font(.callout).foregroundStyle(look.text).lineLimit(2)
                    Text(s.id ?? "").font(.caption2.monospaced()).foregroundStyle(look.text3)
                }
                Spacer()
                if (s.baseline ?? "same") != "same" { Tag(text: (s.baseline ?? "").uppercased(), color: .orange) }
                Tag(text: (s.result ?? "?").uppercased(), color: s.result == "pass" ? .green : .red)
            }
        }
    }

    private func load() async {
        guard let c = model.client else { return }
        do { page = try await c.trials(key: key, n: number); error = nil; if key == nil { key = page?.run?.key } }
        catch { self.error = Sandbox.explain(error) }
    }
}

// MARK: - Learn

enum LearnTab: String, CaseIterable { case cards = "Cards", page = "Radio · Writing · Player" }

struct PadLearn: View {
    var initialCard: LearnCard? = nil // ONR-94 · ⌘K
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @AppStorage("padLearnTab") private var tab: LearnTab = .cards
    @State private var page: LearnPage?
    @State private var band = ""
    @State private var kind = ""
    @State private var query = ""
    @State private var open: LearnCard?
    @State private var useIn: LearnCard?
    @State private var error: String?
    private var look: Look { Look(stored: lookName) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $tab) { ForEach(LearnTab.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented).padding(.horizontal).padding(.vertical, 8)
                switch tab {
                case .cards: cards
                case .page:
                    if let s = page?.web, let url = URL(string: s) { WebPage(url: url, reload: 0) }
                    else { ContentUnavailableView("Learn page", systemImage: "graduationcap", description: Text("Loading…")) }
                }
            }
            .background(look.window)
            .navigationTitle("Learn")
            .navigationBarTitleDisplayMode(.inline)
            .task { await load() }
            .onAppear { if let initialCard { open = initialCard } }
            .sheet(item: $open) { c in card(c) }
            .sheet(item: $useIn) { c in
                NewSessionView(startPrompt: "/learn \(c.slug)") { started in
                    useIn = nil
                    model.openSessionId = started.id
                }
            }
        }
    }

    private var tracksOfBand: Set<String> { Set(page?.bands.first { $0.id == band }?.tracks ?? []) }
    private var shown: [LearnCard] {
        (page?.cards ?? []).filter { c in
            (band.isEmpty || tracksOfBand.contains(c.track ?? "")) && (kind.isEmpty || c.kind == kind)
                && (query.isEmpty || [c.title, c.name, c.description, c.subtitle].compactMap { $0 }.contains { $0.localizedCaseInsensitiveContains(query) })
        }
    }

    private var cards: some View {
        List {
            if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            if let note = page?.note { Text(note).foregroundStyle(look.text2) }
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        chip("All bands", band.isEmpty) { band = "" }
                        ForEach(page?.bands ?? []) { b in chip("\(b.n ?? "") \(b.title ?? b.id)", band == b.id) { band = b.id } }
                        Divider().frame(height: 18)
                        ForEach(["Lesson", "Rule", "Command", "Automatic"], id: \.self) { k in chip(k, kind == k) { kind = kind == k ? "" : k } }
                    }
                }
            }
            .listRowBackground(Color.clear)
            if let b = page?.bands.first(where: { $0.id == band }) {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(b.zone ?? "").font(.caption2.weight(.bold)).foregroundStyle(look.text3)
                        Text(b.subtitle ?? "").font(.headline).foregroundStyle(look.text)
                        Text(b.definition ?? "").font(.callout).foregroundStyle(look.text2)
                    }
                }
            }
            Section("\(shown.count) CARDS") {
                ForEach(shown) { c in
                    Button { open = c } label: {
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(c.title ?? c.slug).font(.headline).foregroundStyle(look.text)
                                if let s = c.subtitle { Text(s).font(.callout).foregroundStyle(look.text2).lineLimit(2) }
                                Text("\(c.track ?? "") · \(c.slug)").font(.caption.monospaced()).foregroundStyle(look.text3)
                            }
                            Spacer()
                            if let k = c.kind { Tag(text: k.uppercased(), color: look.accent) }
                        }
                    }
                    .buttonStyle(.plain)
                    .contextMenu { Button("Use in a session", systemImage: "play.rectangle") { useIn = c } }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .searchable(text: $query, prompt: "Search cards")
    }

    private func card(_ c: LearnCard) -> some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack { if let k = c.kind { Tag(text: k.uppercased(), color: look.accent) }; Text(c.track ?? "").font(.caption.monospaced()).foregroundStyle(look.text3) }
                        Text(c.title ?? c.slug).font(.title2.weight(.bold))
                        if let s = c.subtitle { Text(s).font(.headline).foregroundStyle(.secondary) }
                        if let d = c.description { Text(d).font(.body) }
                        if let s = c.seconds { Text("Narration about \(Int((s / 60).rounded())) min").font(.caption).foregroundStyle(.secondary) }
                    }
                }
                if !c.triggers.isEmpty { Section("SAY") { ForEach(c.triggers, id: \.self) { Text("“\($0)”") } } }
                Section {
                    Button { let cc = c; open = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { useIn = cc } } label: {
                        Label("Use in a session", systemImage: "play.rectangle.fill")
                    }
                    if let url = URL(string: "https://zibajoon.com/learn/\(c.slug)") { Link(destination: url) { Label("Open the card's page", systemImage: "safari") } }
                }
            }
            .navigationTitle(c.slug)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { open = nil } } }
        }
    }

    private func chip(_ t: String, _ on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(t).font(.caption.weight(.semibold)).lineLimit(1).fixedSize()
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(Capsule().fill(on ? look.accent : look.chip))
                .foregroundStyle(on ? look.accentInk : look.text)
        }
        .buttonStyle(.plain)
    }

    private func load() async {
        guard let c = model.client else { return }
        do { page = try await c.learn(); error = nil } catch { self.error = Sandbox.explain(error) }
    }
}
