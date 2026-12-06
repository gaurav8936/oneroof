import AppKit
import SwiftUI
import OneRoofCore

// 2.0.16 · E2 · the Emulator place (design reference § 8.7): a whole agent system running on this Mac. The open
// project (Acme 2015 when none is open) is loaded into the in-process emulator; exact parts run for real, every model
// answers from a recording made in the lab (marked mock), and a plug-in slot can switch a role to a real model.
// Tabs: Overview · The system · The dataset · Endpoints and mocks · Run a case · Capabilities.

struct V2EmulatorPage: View {
    @Environment(\.theme) private var t
    @ObservedObject var model: AppModel
    @ObservedObject var emu = EmulatorCenter.shared
    @ObservedObject var projects = ProjectCenter.shared
    @State private var tab = "overview"

    private var tabs: [StudioTabSpec] {
        [.init(id: "overview", title: "Overview"), .init(id: "system", title: "The system"), .init(id: "dataset", title: "The dataset"),
         .init(id: "endpoints", title: "Endpoints and mocks"), .init(id: "case", title: "Run a case"),
         .init(id: "capabilities", title: "Capabilities", count: Blueprint.all.count)]
    }

    /// V2 F6 · LAB-2689: Build mode is the system map (double-click opens the Factory Designer).
    @ObservedObject var buildPlaces = BuildPlacesCenter.shared

    var body: some View {
        if buildPlaces.mode("emulator") == .build { BuildPlacePage(place: "emulator") } else { checkPage }
    }

    private var checkPage: some View {
        VStack(spacing: 0) {
            StudioHeaderBar(tabs: tabs, selected: $tab, leading: AnyView(BuildPlaceModeSwitch(place: "emulator"))).padding(.horizontal, 24).padding(.top, 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if let e = emu.error { Text(e).ui(12.5).foregroundStyle(t.needsText.color) }
                    switch tab {
                    case "system": EmulatorSystemTab(project: projects.current, back: { tab = "overview" })
                    case "dataset": EmulatorDatasetTab(project: projects.current, back: { tab = "overview" })
                    case "endpoints": EmulatorEndpointsTab(back: { tab = "overview" })
                    case "case": EmulatorCaseTab(project: projects.current, back: { tab = "overview" }, open: { p in controllerOpen(p) })
                    case "capabilities": EmulatorCapabilitiesTab(back: { tab = "overview" })
                    default: overview
                    }
                }
                .frame(maxWidth: 1240, alignment: .leading)
                .padding(.horizontal, 24).padding(.vertical, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(t.window.color)
        .onAppear { emu.ensureStarted() }
    }

    private func controllerOpen(_ p: Place) {
        (NSApp.keyWindow?.windowController as? MainWindowController)?.v2Open(p)
    }

    private var overview: some View {
        let st = emu.status
        let reqs = EmulatorFiles.requests(projects.current.path)
        let roles = emu.roles
        let real = roles.filter { !$0.model }.count, mocked = roles.filter { $0.model && $0.mode == "mock" }.count, plugged = roles.filter { $0.model && $0.mode == "real" }.count
        let d = EmulatorFiles.expectedDecisions(reqs)
        return VStack(alignment: .leading, spacing: 22) {
            StudioHead(eyebrow: "Learn · a whole system, running on this Mac", title: "Emulator",
                       badge: projects.current.readOnly ? "Reference · \(projects.current.name)" : "Project · \(projects.current.name)",
                       countLine: "\(emu.port.map { "Running · 127.0.0.1:\($0)" } ?? "Stopped") · \(projects.current.name)\(st?["version"]?.string.map { " " + $0 } ?? "") · \(StudioFacts.useCases(StudioCenter.shared.snapshot).count) use cases · \(EmulatorFiles.recipes(projects.current.path).count) recipes · \(reqs.count) sample requests · \(emu.casesSinceReset) cases since reset",
                       actions: [StudioAction(title: "Reset") { emu.reset() },
                                 StudioAction(title: "Copy to a new project", disabledReason: projects.current.readOnly ? nil : "this project is already yours") { projects.copyCurrentToNewProject() },
                                 StudioAction(title: "Run a case", primary: true) { tab = "case" }],
                       question: "How does a whole agent system work, piece by piece?",
                       explainer: "\(projects.current.readOnly ? "\(projects.current.name) is a small, frozen copy of Acme Lab that ships with One Roof." : "\(projects.current.name) is your project.") The exact parts run for real; every model answers from a recording made in the lab. Nothing leaves this Mac, and every Build place uses it when no real system is connected.")
            StudioPicture(badge: "What runs", title: "Real code, recorded models") {
                HStack(spacing: 8) {
                    Spacer()
                    RoleChip(name: "real code", detail: "computed here", by: .code)
                    RoleChip(name: "mock · recorded", detail: "a lab recording", by: .code, mock: true)
                    RoleChip(name: "plug-in · real model", detail: "a slot is on", by: .model)
                }
                EmulatorPipeline(title: "INTAKE", name: "Every request", note: "e.g. the two-intent \"bank details\" message",
                                 steps: EmulatorFiles.intakeSteps(mockRefinement: roles.first { $0.name.contains("refine") }?.mode != "real"))
                ForEach(EmulatorFiles.recipes(projects.current.path), id: \.id) { r in
                    EmulatorPipeline(title: "FACTORY", name: r.id, note: r.note, steps: r.steps.map { s in
                        (s.role, s.detail, s.model ? (roles.first { $0.name == s.role }?.mode == "real" ? .model : .mockModel) : .code)
                    })
                }
                Text("A mock with no recording never invents an answer: the step uses its fallback (a fixed template) or goes to a person, and says so.")
                    .ui(12).foregroundStyle(t.text2.color)
            }
            StudioQuestions(title: "Three questions, answered from \(projects.current.name)", questions: [
                StudioQuestion(question: "What happens to a request?",
                               answer: EvalsAAnswer(tone: reqs.isEmpty ? .gap : .call,
                                                    headline: "\(reqs.count) samples: \(d.routed) routed, \(d.person) to a person, \(d.refused) refused",
                                                    body: "Step through any of them, with who decided each step."),
                               openTab: "case"),
                StudioQuestion(question: "What is real, and what is mocked?",
                               answer: EvalsAAnswer(tone: roles.isEmpty ? .gap : .call,
                                                    headline: roles.isEmpty ? "Start the emulator to read its roles" : "\(real) roles are real code; \(mocked) models are mocked",
                                                    body: "\(emu.coverageLine) \(plugged) plug-ins on."),
                               openTab: "endpoints"),
                StudioQuestion(question: "How would I design my own?",
                               answer: EvalsAAnswer(tone: .call, headline: projects.current.readOnly ? "Copy \(projects.current.name) to a new project" : "Edit this project's files",
                                                    body: "Or + New › System… drafts one from six questions. The emulator runs it the same way."),
                               openTab: "system"),
            ]) { tab = $0 }
            HStack(alignment: .top, spacing: 14) {
                StudioCard(title: "Lessons that open here · from Learn") {
                    ForEach(Array(EmulatorFiles.lessons.enumerated()), id: \.offset) { i, l in
                        HStack(alignment: .firstTextBaseline) {
                            Text("\(i + 1)").ui(12).foregroundStyle(t.text3.color).frame(width: 18, alignment: .leading)
                            Text(l.title).ui(12.5).foregroundStyle(t.text.color)
                            Spacer()
                            Button("Run a case ›") { emu.pendingRequest = l.request; tab = "case" }.buttonStyle(.link).ui(11.5)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 8) {
                    Text("WHERE THE EMULATOR SITS").ui(10.5, .bold).tracking(0.6).foregroundStyle(t.text3.color)
                    (Text("Used by").fontWeight(.semibold) + Text(" every Build place as its default target: Intake previews, Factory rehearses crews, Evals runs exams, Train plugs models in, Ship smoke-tests packages.")).ui(12.5).foregroundStyle(t.text.color)
                    (Text("Comes from").fontWeight(.semibold) + Text(" Acme Lab (Lab 5), by a deliberate export, reviewed like any change. No live link.")).ui(12.5).foregroundStyle(t.text.color)
                    (Text("Never").fontWeight(.semibold) + Text(" calls the network unless you switch a plug-in on.")).ui(12.5).foregroundStyle(t.text.color)
                }
                .padding(16).frame(width: 420, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(t.control.color.opacity(0.5)))
            }
        }
    }
}

/// One pipeline row: the steps in order, each a chip coloured by who plays it.
struct EmulatorPipeline: View {
    @Environment(\.theme) private var t
    enum Kind { case code, mockModel, model }
    let title: String
    let name: String
    let note: String
    let steps: [(String, String, Kind)]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).ui(10.5, .bold).tracking(0.6).foregroundStyle(t.text3.color)
                Text(name).ui(14, .semibold).foregroundStyle(t.text.color)
                Spacer()
                Text(note).ui(11.5).foregroundStyle(t.text3.color).lineLimit(1)
            }
            FlowRow(spacing: 6) {
                ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                    HStack(spacing: 6) {
                        if i > 0 { Text("→").ui(11).foregroundStyle(t.text3.color) }
                        RoleChip(name: s.0, detail: s.1, by: s.2 == .code ? .code : .model, mock: s.2 == .mockModel)
                    }
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(t.surface.color))
    }
}

// MARK: Tabs

struct EmulatorSystemTab: View {
    @Environment(\.theme) private var t
    let project: ProjectRef
    let back: () -> Void

    var body: some View {
        let checks = SystemProjectChecks.checkAll(project.path)
        VStack(alignment: .leading, spacing: 14) {
            StudioCrumb(place: "Emulator", item: "The system", back: back)
            Text("What is \(project.name) made of?").ui(26, .bold).foregroundStyle(t.text.color)
            HStack {
                Text(project.readOnly ? "A reference: read-only. Copy it to make it yours." : "Your project: edit its files; the emulator runs them.").ui(13).foregroundStyle(t.text2.color)
                Spacer()
                if project.readOnly { RoofButton("Copy to a new project", .primary) { ProjectCenter.shared.copyCurrentToNewProject() }.fixedSize() }
                RoofButton("Show in Finder", .secondary) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: project.path)]) }.fixedSize()
            }
            ForEach(Array(checks.enumerated()), id: \.offset) { _, c in checkCard(c.place, c.findings) }
        }
    }
}

extension EmulatorSystemTab {
    func checkCard(_ place: String, _ findings: [ProjectFinding]) -> some View {
        let bad = findings.filter { !$0.ok }.count
        return StudioCard(title: "\(place) · \(bad == 0 ? "valid" : "\(bad) problems")") {
            ForEach(Array(findings.enumerated()), id: \.offset) { _, f in findingRow(f) }
        }
    }

    func findingRow(_ f: ProjectFinding) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(f.ok ? "✓" : "✕").ui(12, .bold).foregroundStyle(f.ok ? t.diffAddText.color : t.needsText.color)
            Text(f.file).ui(12, .semibold).foregroundStyle(t.text.color).frame(width: 220, alignment: .leading)
            Text(f.message).ui(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct EmulatorDatasetTab: View {
    @Environment(\.theme) private var t
    let project: ProjectRef
    let back: () -> Void
    @State private var filter = ""

    var body: some View {
        let files = EmulatorFiles.manifest(project.path)
        let shown = files.filter { filter.isEmpty || $0.path.localizedCaseInsensitiveContains(filter) }
        let byClass = Dictionary(grouping: files, by: \.cls).mapValues(\.count)
        VStack(alignment: .leading, spacing: 14) {
            StudioCrumb(place: "Emulator", item: "The dataset", back: back)
            Text("What is \(project.name) made of?").ui(26, .bold).foregroundStyle(t.text.color)
            Text("\(files.count) files · \(ByteCountFormatter.string(fromByteCount: Int64(files.map(\.bytes).reduce(0, +)), countStyle: .file)) · \(byClass.sorted { $0.key < $1.key }.map { "\($0.value) \($0.key)" }.joined(separator: " · ")) · only public and synthetic data ships in a reference")
                .ui(13).foregroundStyle(t.text2.color)
            TextField("Filter: register, requests, documents, dockets, recordings…", text: $filter).textFieldStyle(.roundedBorder).frame(maxWidth: 420)
            StudioCard(title: "Every file with its class and source") {
                ForEach(shown.prefix(300), id: \.path) { f in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(f.path).ui(11.5, mono: true).foregroundStyle(t.text.color).frame(width: 360, alignment: .leading).lineLimit(1)
                        Text(f.cls).ui(11, .semibold).foregroundStyle(f.cls == "public" || f.cls == "synthetic" ? t.diffAddText.color : t.needsText.color).frame(width: 70, alignment: .leading)
                        Text(ByteCountFormatter.string(fromByteCount: Int64(f.bytes), countStyle: .file)).ui(11).foregroundStyle(t.text3.color).frame(width: 64, alignment: .trailing)
                        Text(f.source).ui(11).foregroundStyle(t.text2.color).lineLimit(1)
                    }
                }
                if shown.count > 300 { Text("+ \(shown.count - 300) more; filter to narrow").ui(11.5).foregroundStyle(t.text3.color) }
            }
        }
    }
}

struct EmulatorEndpointsTab: View {
    @Environment(\.theme) private var t
    @ObservedObject var emu = EmulatorCenter.shared
    let back: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            StudioCrumb(place: "Emulator", item: "Endpoints and mocks", back: back)
            Text("What does the emulator compute, and what does it replay?").ui(26, .bold).foregroundStyle(t.text.color)
            StudioCard(title: "Endpoints served on \(emu.port.map { "127.0.0.1:\($0)" } ?? "(stopped)") · the runtime's contract") {
                ForEach(EmulatorFiles.endpoints, id: \.0) { e in
                    HStack(spacing: 10) {
                        Text(e.0).ui(11.5, mono: true).foregroundStyle(t.text.color).frame(width: 280, alignment: .leading)
                        Text(e.1).ui(11.5).foregroundStyle(t.text2.color)
                    }
                }
            }
            StudioCard(title: "Roles: computed or recorded, with recording coverage") {
                ForEach(emu.roles, id: \.name) { r in
                    HStack(spacing: 10) {
                        Text(r.name).ui(12, .semibold).foregroundStyle(t.text.color).frame(width: 170, alignment: .leading)
                        Text(r.mode).ui(11.5, mono: true).foregroundStyle(r.mode == "real code" ? t.text.color : (r.mode == "real" ? t.diffAddText.color : t.sticker(Pastel.named("peach") ?? Pastel.all[1]).ink.color)).frame(width: 90, alignment: .leading)
                        Text(r.detail).ui(11.5).foregroundStyle(t.text2.color).lineLimit(1)
                    }
                }
                if emu.roles.isEmpty { Text("Start the emulator to list its roles.").ui(12).foregroundStyle(t.text3.color) }
            }
            SlotsCard()
        }
    }
}

struct EmulatorCaseTab: View {
    @Environment(\.theme) private var t
    @ObservedObject var emu = EmulatorCenter.shared
    let project: ProjectRef
    let back: () -> Void
    let open: (Place) -> Void
    @State private var picked = ""
    @State private var typed = ""

    var body: some View {
        let reqs = EmulatorFiles.requests(project.path)
        VStack(alignment: .leading, spacing: 14) {
            StudioCrumb(place: "Emulator", item: "Run a case", back: back)
            Text("What happened to this request, step by step?").ui(26, .bold).foregroundStyle(t.text.color)
            HStack(alignment: .top, spacing: 14) {
                StudioCard(title: "Sample requests · \(reqs.count)") {
                    ForEach(reqs, id: \.id) { r in
                        Button { picked = r.id; typed = "" } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(r.id).ui(11.5, .semibold, mono: true).foregroundStyle(t.text.color)
                                    Text(r.channel).ui(11).foregroundStyle(t.text3.color)
                                    Spacer()
                                    Text(r.expected).ui(11, .semibold).foregroundStyle(t.text2.color)
                                }
                                Text(r.text).ui(11.5).foregroundStyle(t.text2.color).lineLimit(2)
                                if let teach = r.teaches { Text(teach).ui(10.5).foregroundStyle(t.text3.color).lineLimit(1) }
                            }
                            .padding(6).frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 7).fill(picked == r.id ? t.control.color : .clear)).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    TextField("…or type a request", text: $typed, axis: .vertical).lineLimit(1...3).textFieldStyle(.roundedBorder)
                    RoofButton(emu.running ? "Running…" : "Run on the emulator", .primary) {
                        if !typed.isEmpty { emu.run(text: typed) } else if let r = reqs.first(where: { $0.id == picked }) { emu.run(request: r) }
                    }.fixedSize().disabled(emu.running || (picked.isEmpty && typed.isEmpty))
                }
                .frame(width: 400)
                VStack(alignment: .leading, spacing: 10) {
                    if let trace = emu.trace {
                        EmulatorTraceView(trace: trace, open: open)
                    } else {
                        Text("Pick a sample request and run it: every step shows its input, its output, who decided it (real code or a recording), and its time.")
                            .ui(12.5).foregroundStyle(t.text3.color)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .onAppear { if let p = emu.pendingRequest { picked = p; emu.pendingRequest = nil } }
    }
}

/// Every step of a case: input, output, decided_by, real or mock, time; a link to the place that designs it.
struct EmulatorTraceView: View {
    @Environment(\.theme) private var t
    let trace: JSONValue
    let open: (Place) -> Void

    var body: some View {
        let steps = trace["steps"]?.array ?? []
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Case \(trace["case_id"]?.string ?? trace["id"]?.string ?? "")").ui(15, .semibold).foregroundStyle(t.text.color)
                Text(trace["decision"]?.string ?? "").ui(12, .semibold).foregroundStyle(t.accentText.color)
                Spacer()
                Text("\(steps.count) steps").ui(11.5).foregroundStyle(t.text3.color)
            }
            ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                let mode = s["mode"]?.string ?? (s["mock"]?.bool == true ? "mock" : "real")
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(i + 1)").ui(11).foregroundStyle(t.text3.color).frame(width: 16)
                        Text(s["role"]?.string ?? s["step"]?.string ?? "").ui(12.5, .semibold).foregroundStyle(t.text.color)
                        Text(mode).ui(10.5, .bold).foregroundStyle(mode == "mock" ? t.sticker(Pastel.named("peach") ?? Pastel.all[1]).ink.color : t.diffAddText.color)
                        Text(s["decided_by"]?.string ?? "").ui(11, mono: true).foregroundStyle(t.text2.color)
                        Spacer()
                        Text(s["ms"]?.double.map { String(format: "%.0f ms", $0) } ?? "").ui(11).foregroundStyle(t.text3.color)
                        if let p = EmulatorFiles.placeFor(step: s["role"]?.string ?? "") {
                            Button("\(p.title) ›") { open(p) }.buttonStyle(.link).ui(11)
                        }
                    }
                    if let o = s["output"] { Text(o.text.prefix(240)).ui(11, mono: true).foregroundStyle(t.text2.color).lineLimit(2).padding(.leading, 24) }
                }
                .padding(8).background(RoundedRectangle(cornerRadius: 7).fill(t.surface.color))
            }
        }
    }
}

struct EmulatorCapabilitiesTab: View {
    @Environment(\.theme) private var t
    let back: () -> Void
    @State private var stage: Place = .intake

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            StudioCrumb(place: "Emulator", item: "Capabilities", back: back)
            Picker("", selection: $stage) { ForEach(Blueprint.stages, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.segmented).frame(maxWidth: 520)
            CapMap(stage: stage, question: "Which of the 85 does this project exercise on the emulator?")
        }
    }
}

// MARK: Files read from the project

enum EmulatorFiles {
    struct Request: Equatable { var id: String; var channel: String; var sender: String; var text: String; var expected: String; var teaches: String?; var raw: JSONValue }
    struct Step: Equatable { var role: String; var detail: String; var model: Bool }
    struct Recipe: Equatable { var id: String; var note: String; var steps: [Step] }
    struct File: Equatable { var path: String; var cls: String; var source: String; var bytes: Int }

    static func json(_ path: String) -> JSONValue? {
        guard let d = FileManager.default.contents(atPath: path), let o = try? JSONSerialization.jsonObject(with: d) else { return nil }
        return JSONValue(any: o)
    }

    static func requests(_ project: String) -> [Request] {
        let dir = project + "/data/requests"
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".json") }.sorted().compactMap { f in
            guard let j = json(dir + "/" + f) else { return nil }
            return Request(id: j["id"]?.string ?? f, channel: j["channel"]?.string ?? "rest", sender: j["sender"]?.string ?? "",
                           text: j["text"]?.string ?? "", expected: j["expected"]?["decision"]?.string ?? "", teaches: j["teaches"]?.string, raw: j)
        }
    }

    static func expectedDecisions(_ rs: [Request]) -> (routed: Int, person: Int, refused: Int) {
        (rs.filter { $0.expected == "route" || $0.expected == "split" }.count, rs.filter { $0.expected == "person" }.count, rs.filter { $0.expected == "refuse" }.count)
    }

    static func recipes(_ project: String) -> [Recipe] {
        let dir = project + "/recipes"
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".yaml") || $0.hasSuffix(".json") }.sorted().compactMap { f in
            guard let j = json(dir + "/" + f) else { return nil }
            let roles = j["roles"]?.object ?? [:]
            let stages = j["stages"]?.array ?? []
            let steps: [Step] = stages.map { st in
                let role = st["role"]?.string ?? st["id"]?.string ?? ""
                let r = roles[role]
                let by = r?["by"]?.string ?? "code"
                let detail = r?["model"]?.string ?? r?["agent"]?.string ?? by
                return Step(role: role, detail: FactoryPlace.shortModel(detail), model: by != "code")
            }
            return Recipe(id: j["recipe"]?.string ?? j["id"]?.string ?? (f as NSString).deletingPathExtension, note: j["summary"]?.string ?? j["pattern"]?.string ?? "", steps: steps)
        }
    }

    static func manifest(_ project: String) -> [File] {
        (json(project + "/data/MANIFEST.yaml")?["files"]?.array ?? []).map {
            File(path: $0["path"]?.string ?? "", cls: $0["class"]?.string ?? "unclassified", source: $0["source"]?.string ?? "", bytes: Int($0["bytes"]?.double ?? 0))
        }
    }

    static func intakeSteps(mockRefinement: Bool) -> [(String, String, EmulatorPipeline.Kind)] {
        [("schema", "IntakeRequest", .code), ("input gate", "12 checks", .code), ("intent scoring", "keyword rule", .code),
         ("refinement", "small intent model", mockRefinement ? .mockModel : .model), ("allowed?", "restrictions, controls", .code), ("decision", "routing", .code)]
    }

    static let endpoints: [(String, String)] = [
        ("GET /health", "answers if up; version"), ("POST /intake", "a request → intents, decision, reason, checks, case id"),
        ("GET /intake/use-cases · /intake/intents", "the menu and the intent catalogue"), ("GET · PUT /control", "the customer's controls"),
        ("GET /audit", "newest entries"), ("GET /cases · /cases/{id}", "case summaries; one case with steps"),
        ("POST /cases/{id}/run · /decision", "run the routed recipe; a reviewer's decision"), ("GET /factory/recipes", "the crews as the engine runs them"),
        ("GET /record · /record/work", "the record per role; work records"), ("GET /evals · POST /evals/{set} · GET /evals/runs/{id}", "golden sets, a run, its items (mode: emulator)"),
        ("GET /package · /package/bundle · /deploys", "manifest, bundle, where it runs (none for the emulator)"),
        ("POST /emulator/reset", "clear state; reload the project"), ("GET /emulator/status", "project, version, port, per-role mode"),
        ("GET /emulator/recordings", "per role: count, coverage"), ("PUT /emulator/slots/{role}", "mock, local file, hosted or command"),
        ("GET /emulator/trace/{case}", "every step: input, output, decided_by, real or mock, time"),
    ]

    struct Lesson { let title: String; let request: String }
    /// § 6.3: each a Learn lesson that opens the emulator at the right request.
    static let lessons: [Lesson] = [
        Lesson(title: "One request, five steps: the bank-details message splits in two", request: "r09"),
        Lesson(title: "The gate holds an invoice with 4-point white text", request: "r07"),
        Lesson(title: "Code proves, the model phrases: a SOC 2 field and its citation rung", request: "r05"),
        Lesson(title: "The guard overrules the model: 45 days → 75 days", request: "r01"),
        Lesson(title: "Unmapped is a finding: GO 166 changes that touch nothing on the register", request: "r01"),
        Lesson(title: "An exam with an interval: why a 12-item set cannot prove a 1% rate", request: "r02"),
        Lesson(title: "Promotion blocked: a bar with no data fails", request: "r03"),
    ]

    /// The place that designs a step.
    static func placeFor(step: String) -> Place? {
        let s = step.lowercased()
        if ["schema", "gate", "intent", "refine", "allowed", "restriction", "control", "decision", "intake"].contains(where: s.contains) { return .intake }
        if ["exam", "golden"].contains(where: s.contains) { return .evals }
        if s.isEmpty { return nil }
        return .factory
    }
}
