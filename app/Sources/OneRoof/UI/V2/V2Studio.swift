import AppKit
import SwiftUI
import UniformTypeIdentifiers
import OneRoofCore

// LAB-ONEROOF-STUDIO · the studio in the Build places: a connected system (Acme Lab first), driven from Intake,
// Factory, Agents, Evals, Train and Ship, and each place's share of the blueprint's 85 capabilities with the
// evidence for each. Logic: OneRoofCore/Studio.swift, Blueprint.swift, StudioChecks.swift, StudioTrain.swift.

/// The connection every studio view shares: which system, its last snapshot, the newest intake answer.
final class StudioCenter: ObservableObject {
    static let shared = StudioCenter()
    @Published var systems: [StudioSystem] = StudioSystems.load()
    @Published var systemId: String = StudioSystem.acmeLocal.id {
        didSet { client = SystemClient(system); snapshot = SystemSnapshot(); UserDefaults.standard.set(systemId, forKey: "studio.target"); refresh() }
    }
    @Published private(set) var snapshot = SystemSnapshot()
    @Published var lastIntake: JSONValue?
    @Published var reading = false
    @Published var error: String?
    private(set) var client: SystemClient

    init() { client = SystemClient(StudioSystem.acmeLocal) }

    var system: StudioSystem { systems.first { $0.id == systemId } ?? .acmeLocal }

    func refresh() {
        guard !reading else { return }
        reading = true
        let c = client, last = lastIntake
        DispatchQueue.global(qos: .userInitiated).async {
            let s = SystemSnapshot.take(c, lastIntake: last)
            DispatchQueue.main.async { [self] in
                snapshot = s; reading = false
                error = s.reachable ? nil : (s.failures["/health"] ?? "cannot reach \(c.system.baseURL)")
                StudioPerf.note(c.calls)
            }
        }
    }

    /// Run a call off the main thread and hand back its answer (or the error in plain words), then refresh.
    func call(_ work: @escaping (SystemClient) throws -> JSONValue, refreshAfter: Bool = true, done: @escaping (Result<JSONValue, StudioError>) -> Void) {
        let c = client
        DispatchQueue.global(qos: .userInitiated).async {
            let r: Result<JSONValue, StudioError>
            do { r = .success(try work(c)) } catch { r = .failure(error as? StudioError ?? StudioError(status: 0, message: error.localizedDescription)) }
            DispatchQueue.main.async { [self] in
                done(r); StudioPerf.note(c.calls)
                if refreshAfter { refresh() }
            }
        }
    }

    func addSystem(_ s: StudioSystem) {
        systems.removeAll { $0.id == s.id }; systems.append(s)
        StudioSystems.save(systems.filter { $0.id != StudioSystem.acmeLocal.id })
        systemId = s.id
    }
}


/// The studio's performance record: every system call's time, kept per path, written to the data folder for the
/// performance doc (LAB-ONEROOF-STUDIO perf section).
enum StudioPerf {
    private static var all: [StudioCall] = []
    private static let lock = NSLock()

    static func note(_ calls: [StudioCall]) {
        lock.lock(); defer { lock.unlock() }
        let known = Set(all.map { "\($0.at.timeIntervalSince1970)\($0.path)" })
        all += calls.filter { !known.contains("\($0.at.timeIntervalSince1970)\($0.path)") }
        if all.count > 2000 { all.removeFirst(all.count - 2000) }
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.sortedKeys]
        if let d = try? e.encode(all) { try? d.write(to: URL(fileURLWithPath: Workspace.appSupport + "/studio-perf.json"), options: .atomic) }
    }

    /// Median and slowest per path, for the system bar's hover.
    static func summary() -> String {
        lock.lock(); defer { lock.unlock() }
        let by = Dictionary(grouping: all, by: { $0.path.split(separator: "?").first.map(String.init) ?? $0.path })
        return by.sorted { $0.key < $1.key }.map { k, v in
            let ms = v.map(\.ms).sorted()
            return "\(k): median \(Int(ms[ms.count / 2])) ms, slowest \(Int(ms.last ?? 0)) ms (\(v.count))"
        }.joined(separator: "\n")
    }
}

// MARK: Shared pieces

/// Which system, whether it answers, Refresh, and Add a system.
struct StudioSystemBar: View {
    @Environment(\.theme) private var t
    @ObservedObject var center = StudioCenter.shared
    @State private var adding = false
    @State private var name = ""
    @State private var url = "http://"
    @State private var token = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle().fill(center.snapshot.reachable ? t.diffAddText.color : t.needsText.color).frame(width: 8, height: 8)
                    .accessibilityLabel(center.snapshot.reachable ? "connected" : "not connected")
                Picker("System", selection: $center.systemId) {
                    ForEach(center.systems) { s in Text("\(s.name) · \(s.placement)").tag(s.id) }
                }.labelsHidden().frame(maxWidth: 260)
                Text(center.system.baseURL).ui(11.5).foregroundStyle(t.text3.color).textSelection(.enabled)
                if let v = center.snapshot.body("/health")?["version"]?.string { Text("v\(v)").ui(11.5).foregroundStyle(t.text2.color) }
                Spacer()
                if center.reading { ProgressView().controlSize(.small) }
                RoofButton("Refresh", .secondary) { center.refresh() }.fixedSize().help(StudioPerf.summary())
                RoofButton("Add a system", .secondary) { adding.toggle() }.fixedSize()
            }
            if let e = center.error {
                Text(e + (center.system.id == StudioSystem.acmeLocal.id ? " · start it with `docker compose up -d` in the Acme Lab repo" : ""))
                    .ui(12).foregroundStyle(t.needsText.color).fixedSize(horizontal: false, vertical: true)
            }
            if adding {
                HStack(spacing: 6) {
                    TextField("Name", text: $name).textFieldStyle(.roundedBorder).frame(width: 140)
                    TextField("https://…", text: $url).textFieldStyle(.roundedBorder)
                    SecureField("Token (hosted)", text: $token).textFieldStyle(.roundedBorder).frame(width: 160)
                    RoofButton("Add", .primary) {
                        let id = name.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }.reduce("") { $0 + String($1) }
                        center.addSystem(StudioSystem(id: id.isEmpty ? UUID().uuidString : id, name: name.isEmpty ? url : name, baseURL: url,
                                                      token: token.isEmpty ? nil : token, placement: url.contains("localhost") || url.contains("127.0.0.1") ? "this Mac" : "remote"))
                        adding = false
                    }.fixedSize().disabled(!(url.hasPrefix("http://") || url.hasPrefix("https://")) || url.count < 10)
                }
            }
        }
        .onAppear { if center.snapshot.bodies.isEmpty && !center.reading { center.refresh() } }
    }
}

/// A stage's capabilities: what One Roof provides, from what evidence, and where you use each.
struct CapabilityList: View {
    @Environment(\.theme) private var t
    let stage: Place
    @ObservedObject var center = StudioCenter.shared
    @State private var open: String?

    var body: some View {
        let caps = Blueprint.capabilities(stage)
        let snap = center.snapshot
        let c = CoverageCount.of(caps, in: snap)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                MicroLabel("Blueprint capabilities · \(c.provided) of \(c.total) provided")
                Text("\(c.live) live on \(center.system.name) · \(c.studio) in One Roof · \(c.unproven) unproven · \(c.missing) missing")
                    .ui(11.5).foregroundStyle(t.text3.color)
            }
            ForEach(caps) { cap in
                let (st, why) = cap.status(in: snap)
                VStack(alignment: .leading, spacing: 2) {
                    Button { open = open == cap.id ? nil : cap.id } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(Self.label(st)).ui(10, .bold).foregroundStyle(color(st)).frame(width: 64, alignment: .leading)
                            Text(cap.name).ui(12.5, .semibold).foregroundStyle(t.text.color).frame(width: 210, alignment: .leading)
                            Text(cap.layer).ui(11).foregroundStyle(t.text3.color).frame(width: 90, alignment: .leading)
                            Text(why).ui(11.5).foregroundStyle(t.text2.color).lineLimit(1)
                            Spacer()
                            Text(cap.whereInOneRoof).ui(11).foregroundStyle(t.accentText.color).lineLimit(1)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("\(cap.name), \(Self.label(st)), \(why)")
                    if open == cap.id {
                        Text(cap.what).ui(12).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true).padding(.leading, 72)
                        Text("In Acme Lab: \(cap.acme) · runs in the \(cap.runsIn)").ui(11.5).foregroundStyle(t.text3.color).padding(.leading, 72)
                    }
                }
            }
        }
    }

    static func label(_ s: Capability.Status) -> String {
        switch s { case .live: return "LIVE"; case .studio: return "ONE ROOF"; case .unproven: return "UNPROVEN"; case .missing: return "MISSING" }
    }

    private func color(_ s: Capability.Status) -> Color {
        switch s { case .live: return t.diffAddText.color; case .studio: return t.accentText.color; case .unproven: return t.text3.color; case .missing: return t.needsText.color }
    }
}

/// 2.0.16 (E6): a tab shows only the cards whose titles it names (`.studioShow(["Use cases", …])`); nil shows all.
private struct StudioShowKey: EnvironmentKey { static let defaultValue: [String]? = nil }
extension EnvironmentValues {
    var studioShow: [String]? { get { self[StudioShowKey.self] } set { self[StudioShowKey.self] = newValue } }
}
extension View {
    func studioShow(_ titles: [String]?) -> some View { environment(\.studioShow, titles) }
}

/// A titled card.
struct StudioCard<C: View>: View {
    @Environment(\.theme) private var t
    @Environment(\.studioShow) private var show
    let title: String
    var trailing: AnyView? = nil
    @ViewBuilder let content: () -> C

    var body: some View {
        if let show, !show.contains(where: { title.hasPrefix($0) || title.contains($0) }) { EmptyView() } else { card }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { MicroLabel(title); Spacer(); if let trailing { trailing } }
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(t.surface.color))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(t.separator.color, lineWidth: 1))
    }
}

/// Key: value rows.
struct KV: View {
    @Environment(\.theme) private var t
    let k: String
    let v: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(k).ui(11.5).foregroundStyle(t.text3.color).frame(width: 130, alignment: .leading)
            Text(v).ui(12).foregroundStyle(t.text.color).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The studio part of a Build or Run place, under the place's own page.
struct StudioPlaceSection: View {
    let place: Place
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            StudioSystemBar()
            switch place {
            case .intake: StudioIntake()
            case .factory: StudioFactory()
            case .agents: StudioAgents()
            case .train: StudioTrain()
            case .ship: StudioShip()
            default: EmptyView()
            }
            CapabilityList(stage: place)
        }
        .padding(.top, 8)
    }
}

// MARK: Intake

struct StudioIntake: View {
    @Environment(\.theme) private var t
    @ObservedObject var center = StudioCenter.shared
    @State private var channel = "rest"
    @State private var text = ""
    @State private var sender = ""
    @State private var files: [String] = []
    @State private var sending = false
    @State private var problems: [String] = []
    @State private var controlNote: String?

    var body: some View {
        let s = center.snapshot
        VStack(alignment: .leading, spacing: 12) {
            StudioCard(title: "Try a request") {
                HStack(spacing: 6) {
                    Picker("", selection: $channel) { ForEach(IntakeRequest.channels, id: \.self) { Text($0).tag($0) } }.labelsHidden().frame(width: 110)
                    TextField("Sender (an address for mailbox)", text: $sender).textFieldStyle(.roundedBorder).frame(width: 240)
                    RoofButton("Attach…", .secondary) { attach() }.fixedSize()
                    ForEach(files, id: \.self) { f in Text((f as NSString).lastPathComponent).ui(11).foregroundStyle(t.text2.color) }
                }
                TextField("What the customer sends", text: $text, axis: .vertical).lineLimit(2...6).textFieldStyle(.roundedBorder)
                ForEach(problems, id: \.self) { Text($0).ui(12).foregroundStyle(t.needsText.color) }
                HStack(spacing: 8) {
                    RoofButton(sending ? "Sending…" : "Send to intake", .primary) { send() }.fixedSize().disabled(sending || !s.reachable)
                    Text("Checks the shape here first (Request schemas), then POST /intake on \(center.system.name).").ui(11.5).foregroundStyle(t.text3.color)
                }
                if let r = center.lastIntake { IntakeAnswer(r: r) }
            }
            HStack(alignment: .top, spacing: 12) {
                StudioCard(title: "Use cases") {
                    ForEach(s.body("/intake/use-cases")?["use_cases"]?.array ?? [], id: \.text) { u in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Toggle("", isOn: Binding(get: { u["enabled"]?.bool ?? true }, set: { on in setUseCase(u["id"]?.string ?? "", on) }))
                                .labelsHidden().toggleStyle(.switch).controlSize(.mini)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(u["title"]?.string ?? u["id"]?.string ?? "").ui(12, .semibold).foregroundStyle(t.text.color)
                                Text("recipe \(u["recipe"]?.string ?? "none (a person)") · \(u["channels"]?.array.compactMap(\.string).joined(separator: ", ") ?? "") · \(u["data_class"]?.string ?? "")")
                                    .ui(11).foregroundStyle(t.text3.color)
                            }
                        }
                    }
                }
                StudioCard(title: "Intents · route above \(s.body("/intake/intents")?["threshold"]?.double.map { String($0) } ?? "?")") {
                    ForEach(s.body("/intake/intents")?["intents"]?.array ?? [], id: \.text) { i in
                        HStack(spacing: 6) {
                            Text(i["id"]?.string ?? "").ui(11.5, .semibold).foregroundStyle(t.text.color)
                            Text(i["risk"]?.string ?? "").ui(11).foregroundStyle(t.text3.color)
                            if i["restricted"]?.bool == true { Text("restricted").ui(10.5, .bold).foregroundStyle(t.needsText.color) }
                        }
                    }
                }
            }
            if let ctl = s.body("/control") { ControlsCard(ctl: ctl, note: $controlNote) }
            ContractDesigner()
            StudioCard(title: "Audit · newest") {
                let rows = s.body("/audit")?["audit"]?.array ?? []
                if rows.isEmpty { Text("No entries yet.").ui(12).foregroundStyle(t.text3.color) }
                ForEach(Array(rows.prefix(12).enumerated()), id: \.offset) { _, a in
                    Text("\(a["kind"]?.string ?? "") · \(a["actor"]?.string ?? "") · \(a["subject"]?.string ?? "") \(a["detail"].map { $0.text.prefix(120) } ?? "")")
                        .ui(11).foregroundStyle(t.text2.color).lineLimit(1)
                }
            }
        }
    }

    private func attach() {
        let p = NSOpenPanel(); p.allowsMultipleSelection = true; p.canChooseDirectories = false
        if p.runModal() == .OK { files = p.urls.map(\.path) }
    }

    private func send() {
        let req = IntakeRequest(channel: channel, text: text, sender: sender, attachments: files)
        problems = req.problems()
        guard problems.isEmpty else { return }
        sending = true
        let body = req.body()
        center.call({ try $0.post("/intake", body) }) { r in
            sending = false
            switch r { case .success(let v): center.lastIntake = v; case .failure(let e): problems = [e.message] }
        }
    }

    private func setUseCase(_ id: String, _ on: Bool) {
        center.call({ try $0.put("/control", .object(["use_cases": .object([id: .bool(on)]), "actor": .string("one-roof")])) }) { r in
            if case .failure(let e) = r { controlNote = e.message }
        }
    }
}

/// The intake decision: route, person or refuse, with the reason, the intents and every safety check.
struct IntakeAnswer: View {
    @Environment(\.theme) private var t
    let r: JSONValue
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            KV(k: "Decision", v: "\(r["decision"]?.string?.uppercased() ?? "?") · \(r["reason"]?.string ?? "")")
            KV(k: "Case", v: "\(r["case_id"]?.string ?? "") · use case \(r["use_case"]?.string ?? "none") · recipe \(r["recipe"]?.string ?? "none") · \(r["ms"]?.string ?? "?") ms")
            KV(k: "Intents", v: r["intents"]?.array.map { "\($0["id"]?.string ?? "") \(String(format: "%.2f", $0["score"]?.double ?? 0))\($0["present"]?.bool == true ? " ✓" : "")" }.joined(separator: " · ") ?? "none")
            if let hits = r["restrictions_hit"]?.array, !hits.isEmpty {
                KV(k: "Restrictions", v: hits.map { "\($0["rule"]?.string ?? ""): \($0["reason"]?.string ?? "")" }.joined(separator: "; "))
            }
            if let c = r["controls_applied"]?.array, !c.isEmpty {
                KV(k: "Controls applied", v: c.map { "\($0["control"]?.string ?? "")=\($0["value"]?.string ?? $0["value"]?.text ?? "")\($0["effect"]?.string.map { " (\($0))" } ?? "")" }.joined(separator: " · "))
            }
            if let safe = r["input_safety"] {
                KV(k: "Safety gate", v: "\(safe["decision"]?.string ?? "?") · " + safe["checks"]!.array.map { "\($0["name"]?.string ?? "") \($0["status"]?.string ?? "")" }.joined(separator: " · "))
                KV(k: "File store", v: "sha256 \(safe["sha256"]?.string?.prefix(16) ?? "")… · \(safe["bytes"]?.string ?? "?") bytes")
                ForEach(Array((safe["documents"]?.array ?? []).enumerated()), id: \.offset) { _, d in
                    KV(k: "Document", v: "\(d["filename"]?.string ?? "") · \(d["decision"]?.string ?? "") · \(d["doc_type"]?.string ?? "?") · \(d["pages"]?.string ?? "?") pages · \(d["reasons"]?.array.compactMap(\.string).joined(separator: ", ") ?? "")")
                }
            }
            if let ref = r["refinement"], !ref.isNull { KV(k: "Small model", v: ref.text) }
        }
        .padding(.top, 4)
    }
}

/// The customer's switches and limits (PUT /control): stop switch, thresholds, refinement, approval limits, budgets.
struct ControlsCard: View {
    @Environment(\.theme) private var t
    let ctl: JSONValue
    @Binding var note: String?
    @ObservedObject var center = StudioCenter.shared

    var body: some View {
        StudioCard(title: "Customer controls") {
            HStack(spacing: 14) {
                Toggle("Stop switch", isOn: bind("kill_switch")).toggleStyle(.checkbox)
                Toggle("Small-model refinement", isOn: bind("llm_refinement")).toggleStyle(.checkbox)
                Text("route ≥ \(ctl["intent_threshold"]?.string ?? "?") · restricted counted ≥ \(ctl["restricted_threshold"]?.string ?? "?")").ui(11.5).foregroundStyle(t.text2.color)
            }.ui(12)
            KV(k: "Approval limits", v: ctl["approval_limits"]?.object.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.string ?? "")" }.joined(separator: " · ") ?? "—")
            KV(k: "Budgets", v: ctl["budgets"]?.object.sorted { $0.key < $1.key }.map { "\($0.key) $\($0.value.string ?? "")" }.joined(separator: " · ") ?? "—")
            KV(k: "Data classes", v: ctl["data_classes"]?.object.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value.string ?? "")" }.joined(separator: " · ") ?? "—")
            if let note { Text(note).ui(12).foregroundStyle(t.needsText.color) }
        }
    }

    private func bind(_ key: String) -> Binding<Bool> {
        Binding(get: { ctl[key]?.bool ?? false }, set: { v in
            center.call({ try $0.put("/control", .object([key: .bool(v), "actor": .string("one-roof")])) }) { r in
                if case .failure(let e) = r { note = e.message } else { note = nil }
            }
        })
    }
}

// MARK: Factory (the system's cases and review queue)

struct StudioFactory: View {
    @Environment(\.theme) private var t
    @ObservedObject var center = StudioCenter.shared
    @State private var openCase: JSONValue?
    @State private var reviewer = "One Roof reviewer"
    @State private var note: String?

    var body: some View {
        let s = center.snapshot
        let cases = s.body("/cases")?["cases"]?.array ?? []
        VStack(alignment: .leading, spacing: 12) {
            StudioCard(title: "Review queue · \(cases.filter { ["needs_review", "with_person"].contains($0["state"]?.string ?? "") }.count) waiting") {
                HStack { Text("Reviewer").ui(11.5).foregroundStyle(t.text3.color); TextField("", text: $reviewer).textFieldStyle(.roundedBorder).frame(width: 200) }
                ForEach(cases.filter { ["needs_review", "with_person"].contains($0["state"]?.string ?? "") }, id: \.text) { c in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Button { open(c) } label: { Text(c["id"]?.string ?? "").ui(11.5, .semibold).foregroundStyle(t.accentText.color) }.buttonStyle(.plain)
                        Text("\(c["recipe"]?.string ?? "person") · \(c["review_queue"]?.string ?? "")").ui(11).foregroundStyle(t.text3.color)
                        Text(c["text"]?.string ?? "").ui(11.5).foregroundStyle(t.text.color).lineLimit(1)
                        Spacer()
                        ForEach(["approve", "correct", "reject", "escalate"], id: \.self) { d in
                            RoofButton(d.capitalized, d == "approve" ? .primary : .secondary) { decide(c, d) }.fixedSize()
                        }
                    }
                }
                if let note { Text(note).ui(12).foregroundStyle(t.needsText.color) }
            }
            StudioCard(title: "Cases · \(cases.count)") {
                ForEach(cases.prefix(15), id: \.text) { c in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Button { open(c) } label: { Text(c["id"]?.string ?? "").ui(11.5).foregroundStyle(t.accentText.color) }.buttonStyle(.plain)
                        Text(c["state"]?.string ?? "").ui(11, .semibold).foregroundStyle(t.text2.color).frame(width: 90, alignment: .leading)
                        Text(c["decision"]?.string ?? "").ui(11).foregroundStyle(t.text3.color).frame(width: 50, alignment: .leading)
                        Text("\(c["steps"]?.string ?? "0") steps").ui(11).foregroundStyle(t.text3.color)
                        Text(c["text"]?.string ?? "").ui(11.5).foregroundStyle(t.text.color).lineLimit(1)
                    }
                }
                if let oc = openCase { CaseDetail(c: oc) }
            }
            StudioCard(title: "The system's recipes") {
                ForEach(s.body("/factory/recipes")?["recipes"]?.array ?? [], id: \.text) { r in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r["id"]?.string ?? "").ui(12, .semibold).foregroundStyle(t.text.color)
                        Text((r["roles"]?.array ?? []).map { "\($0["role"]?.string ?? "") = \($0["agent"]?.string ?? "") (\($0["model"]?.string ?? ""))" }.joined(separator: " → "))
                            .ui(11).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
                        if let b = r["budget"] { Text("budget " + b.object.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.string ?? "")" }.joined(separator: " · ")).ui(11).foregroundStyle(t.text3.color) }
                    }
                }
            }
        }
    }

    private func open(_ c: JSONValue) {
        guard let id = c["id"]?.string else { return }
        center.call({ try $0.get("/cases/\(id)") }, refreshAfter: false) { r in if case .success(let v) = r { openCase = v } }
    }

    private func decide(_ c: JSONValue, _ d: String) {
        guard let id = c["id"]?.string else { return }
        center.call({ try $0.post("/cases/\(id)/decision", .object(["decision": .string(d), "reviewer": .string(reviewer), "note": .string("from One Roof")])) }) { r in
            if case .failure(let e) = r { note = e.message } else { note = "\(id): \(d)" }
        }
    }
}

/// One case: its steps (role, agent, model, what it did, citations, how it was decided, cost, time) and the warrant.
struct CaseDetail: View {
    @Environment(\.theme) private var t
    let c: JSONValue
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("\(c["id"]?.string ?? "") · \(c["state"]?.string ?? "") · \(c["recipe"]?.string ?? "")").ui(12, .semibold).foregroundStyle(t.text.color)
            ForEach(c["steps"]?.array ?? [], id: \.text) { s in
                Text("\(s["n"]?.string ?? "") \(s["role"]?.string ?? "") · \(s["agent"]?.string ?? "") (\(s["model"]?.string ?? "")) · \(s["result"]?.string ?? "") · \(s["decided_by"]?.string ?? "") · \(s["citations"]?.array.count ?? 0) citations · $\(s["cost_usd"]?.string ?? "0") · \(s["ms"]?.string ?? "0") ms — \(s["output_summary"]?.string ?? "")")
                    .ui(11).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
            }
            if let w = c["warrant"]?["text"]?.string { Text(w).ui(11.5).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true).padding(.top, 2) }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(t.window.color))
    }
}

// MARK: Agents (definitions, models, the system's record)

struct StudioAgents: View {
    @Environment(\.theme) private var t
    @ObservedObject var center = StudioCenter.shared

    var body: some View {
        let s = center.snapshot
        VStack(alignment: .leading, spacing: 12) {
            StudioCard(title: "Agent definitions") {
                ForEach(Self.studioAgents + AgentDefinition.fromRecipes(s.body("/factory/recipes") ?? .null, system: center.system.name)) { a in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(a.name).ui(12, .semibold).foregroundStyle(t.text.color).frame(width: 170, alignment: .leading)
                        Text(a.model).ui(11).foregroundStyle(t.accentText.color).frame(width: 170, alignment: .leading).lineLimit(1)
                        Text("\(a.serving) · \(a.harness) · \(a.tools) · \(a.permissions)").ui(11).foregroundStyle(t.text2.color).lineLimit(2)
                        Spacer()
                        Text(a.source).ui(10.5).foregroundStyle(t.text3.color)
                    }
                }
            }
            StudioCard(title: "Model catalogue") {
                let cat = ModelCatalogue.from(control: s.body("/control") ?? .null)
                ForEach(ModelCatalogue.Kind.allCases, id: \.self) { k in
                    let list = cat.filter { $0.kind == k }
                    if !list.isEmpty {
                        KV(k: "\(k.rawValue) · \(k.serving)", v: list.map { "\($0.model) [\($0.dataClasses.joined(separator: ", "))]" }.joined(separator: " · "))
                    }
                }
                if let b = s.body("/control")?["budgets"] { KV(k: "Cost limits", v: b.object.sorted { $0.key < $1.key }.map { "\($0.key) $\($0.value.string ?? "")" }.joined(separator: " · ")) }
            }
            StudioCard(title: "\(center.system.name)'s record · per step") {
                ForEach(s.body("/record")?["rows"]?.array ?? [], id: \.text) { r in
                    Text("\(r["kind"]?.string ?? "") · \(r["agent"]?.string ?? "") (\(r["model"]?.string ?? "")) · n \(r["n"]?.string ?? "0") · reviewed \(r["reviewed"]?.string ?? "0") · approved \(r["approved_rate"]?.double.map { "\(Int($0 * 100))%" } ?? "—") · \(r["mean_ms"]?.string ?? "?") ms · $\(r["cost_per_call"]?.string ?? "0")/call")
                        .ui(11).foregroundStyle(t.text2.color).lineLimit(1)
                }
            }
        }
    }

    /// One Roof's own agents: the harnesses it runs on this Mac.
    static let studioAgents: [AgentDefinition] = [
        AgentDefinition(name: "Claude Code", model: "Opus / Sonnet / Haiku", serving: "hosted API", harness: "Claude Code CLI", tools: "files, shell, skills, MCP", instructions: "CLAUDE.md + skills", permissions: "permission mode per agent (Settings › Permissions)", source: "studio"),
        AgentDefinition(name: "Codex", model: "GPT (Codex)", serving: "hosted API", harness: "Codex CLI", tools: "files, shell, MCP", instructions: "AGENTS.md", permissions: "sandbox + approval policy", source: "studio"),
        AgentDefinition(name: "Kimi · Antigravity · OpenCode · Goose", model: "their own", serving: "hosted or local", harness: "their CLIs", tools: "files, shell", instructions: "AGENTS.md", permissions: "permission mode per agent", source: "studio"),
        AgentDefinition(name: "On-device model", model: "Qwen3-1.7B", serving: "llama-server on this Mac", harness: "One Roof (captions, kinds)", tools: "none", instructions: "fixed prompts", permissions: "reads only", source: "studio"),
    ]
}

// MARK: Evals (the system's exams, as a sheet from the Evals page)

struct StudioEvalsSheet: View {
    @Environment(\.theme) private var t
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var center = StudioCenter.shared
    @State private var running: String?
    @State private var note: String?
    @State private var detail: ExamDetail?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack { Text("System exams").ui(TypeScale.title, .semibold).foregroundStyle(t.text.color); Spacer(); RoofButton("Done", .secondary) { dismiss() }.fixedSize() }
                HStack { DesigningPicker(); RunningOnPicker() }   // D19
                if center.isEmulator {
                    Text("mode: emulator (mock) · these runs replay recorded model answers; they are never mixed with real-mode results and they never open the promotion gate (D15, D18). Small reference sets give wide intervals.")
                        .ui(12).foregroundStyle(t.sticker(Pastel.named("peach") ?? Pastel.all[1]).ink.color).fixedSize(horizontal: false, vertical: true)
                }
                let exams = (center.snapshot.body("/evals")?["sets"]?.array ?? []).compactMap(ExamRun.from)
                let sets = center.snapshot.body("/evals")?["sets"]?.array ?? []
                ForEach(exams, id: \.set) { e in
                    let meta = sets.first { $0["id"]?.string == e.set }
                    StudioCard(title: "\(e.set) · \(meta?["n"]?.string ?? "?") items · \(e.gateLine)",
                               trailing: AnyView(HStack(spacing: 6) {
                                if let id = e.id { RoofButton("Open run", .secondary) { open(id) }.fixedSize() }
                                RoofButton(running == e.set ? "Running…" : "Run", .primary) { run(e.set) }.fixedSize().disabled(running != nil)
                            })) {
                        if let src = meta?["source"]?.string { Text("golden set \(src)\(e.at.map { " · last run \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "")").ui(11).foregroundStyle(t.text3.color) }
                        ForEach(e.metrics, id: \.name) { m in
                            HStack(spacing: 8) {
                                Text(m.name).ui(12).foregroundStyle(t.text.color).frame(width: 190, alignment: .leading)
                                Text(m.rate.line).ui(12, .semibold).foregroundStyle(t.text.color).frame(width: 170, alignment: .leading)
                                if let bar = m.mustPass { Text("bar \(String(format: "%.2f", bar)) \(m.meets == true ? "✓" : "✕")").ui(11.5).foregroundStyle(m.meets == true ? t.diffAddText.color : t.needsText.color) }
                            }
                        }
                    }
                }
                if let d = detail { ExamDetailCard(d: d) }
                if let note { Text(note).ui(12).foregroundStyle(t.needsText.color) }
                Text("Every rate carries its 95% Wilson interval and n, recomputed here from the counts; a gate passes only when every bar is met, and a bar with no data fails.")
                    .ui(11.5).foregroundStyle(t.text3.color).fixedSize(horizontal: false, vertical: true)
                CapMap(stage: .evals, question: "Is every part of the exam really there?")
            }.padding(20)
        }
        .frame(minWidth: 860, minHeight: 640)
        .background(t.window.color)
    }

    private func open(_ id: String) {
        center.call({ try $0.get("/evals/runs/\(id)") }, refreshAfter: false) { r in
            switch r { case .success(let v): detail = ExamDetail.from(run: v); case .failure(let e): note = e.message }
        }
    }

    private func run(_ set: String) {
        running = set
        center.call({ try $0.post("/evals/\(set)/run?limit=\(set == "intents" ? 60 : 10)") }) { r in
            running = nil
            if case .failure(let e) = r { note = e.message } else { note = nil }
        }
    }
}

// MARK: Train

struct StudioTrain: View {
    @Environment(\.theme) private var t
    @ObservedObject var center = StudioCenter.shared
    @State private var store = TrainStore()
    @State private var registry = ModelRegistry()
    @State private var jobs: [TrainJob] = TrainStore().jobs()
    @State private var datasets: [DatasetVersion] = TrainStore().datasets()
    @State private var models: [ModelVersion] = ModelRegistry().all()
    @State private var draft = TrainJob(title: "", template: JobTemplate.all[0].id, command: JobTemplate.all[0].command, dir: Workspace.projectsRoot)
    @State private var compareA: String?
    @State private var compareB: String?
    @State private var note: String?
    @State private var dsName = ""
    @State private var dsClass = "synthetic"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            StudioCard(title: "New training job") {
                Picker("Kind", selection: Binding(get: { draft.template }, set: { id in
                    draft.template = id; draft.command = JobTemplate.all.first { $0.id == id }?.command ?? draft.command
                })) { ForEach(JobTemplate.all) { Text($0.title).tag($0.id) } }.frame(maxWidth: 480)
                Text(JobTemplate.all.first { $0.id == draft.template }?.note ?? "").ui(11).foregroundStyle(t.text3.color)
                HStack(spacing: 6) {
                    TextField("Title", text: $draft.title).textFieldStyle(.roundedBorder).frame(width: 220)
                    TextField("Folder it runs in", text: $draft.dir).textFieldStyle(.roundedBorder)
                }
                TextField("Command (prints METRIC name=value lines)", text: $draft.command).textFieldStyle(.roundedBorder)
                HStack(spacing: 10) {
                    Picker("Dataset", selection: Binding(get: { draft.dataset ?? "" }, set: { id in
                        draft.dataset = id.isEmpty ? nil : id; if let d = datasets.first(where: { $0.id == id }) { draft.dataClass = d.dataClass }
                    })) { Text("none").tag(""); ForEach(datasets) { Text($0.id).tag($0.id) } }.frame(width: 260)
                    Picker("Data", selection: $draft.dataClass) { ForEach(["synthetic", "public", "confidential", "restricted"], id: \.self) { Text($0).tag($0) } }.frame(width: 170)
                    Picker("Runs on", selection: $draft.target) { ForEach(ComputeTarget.allCases, id: \.self) { Text($0.title).tag($0) } }.frame(width: 230)
                }
                HStack(spacing: 10) {
                    Stepper("\(draft.budgetMinutes) min", value: $draft.budgetMinutes, in: 1...1440, step: 5).fixedSize()
                    Stepper(String(format: "$%.0f", draft.budgetDollars), value: $draft.budgetDollars, in: 0...500, step: 5).fixedSize()
                }.ui(12)
                ForEach(draft.problems, id: \.self) { Text($0).ui(12).foregroundStyle(t.needsText.color) }
                RoofButton("Start on this Mac", .primary) { start() }.fixedSize().disabled(!draft.problems.isEmpty)
            }
            StudioCard(title: "Jobs · \(jobs.count)") {
                ForEach(jobs) { j in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(j.status.rawValue).ui(11, .semibold).foregroundStyle(j.status == .done ? t.diffAddText.color : j.status == .running ? t.text2.color : t.needsText.color).frame(width: 60, alignment: .leading)
                        Text(j.title.isEmpty ? j.template : j.title).ui(12).foregroundStyle(t.text.color)
                        Text("\(j.target.title) · \(j.minutes.map { String(format: "%.1f min", $0) } ?? "—") · " + j.metrics.sorted { $0.key < $1.key }.map { "\($0.key) \(String(format: "%.4g", $0.value))" }.joined(separator: " "))
                            .ui(11).foregroundStyle(t.text2.color).lineLimit(1)
                        Spacer()
                        RoofButton("A", compareA == j.id ? .primary : .secondary) { compareA = j.id }.fixedSize().help("Compare: left")
                        RoofButton("B", compareB == j.id ? .primary : .secondary) { compareB = j.id }.fixedSize().help("Compare: right")
                        if j.status == .done { RoofButton("Register model", .secondary) { register(j) }.fixedSize() }
                    }
                }
                if let a = jobs.first(where: { $0.id == compareA }), let b = jobs.first(where: { $0.id == compareB }), a.id != b.id {
                    ForEach(Comparison.of(a, b).rows, id: \.name) { r in
                        HStack(spacing: 8) {
                            Text(r.name).ui(11.5).foregroundStyle(t.text3.color).frame(width: 110, alignment: .leading)
                            Text(r.a).ui(11.5).foregroundStyle(r.differs ? t.text.color : t.text3.color).frame(width: 260, alignment: .leading).lineLimit(1)
                            Text(r.b).ui(11.5).foregroundStyle(r.differs ? t.text.color : t.text3.color).lineLimit(1)
                        }
                    }
                }
            }
            HStack(alignment: .top, spacing: 12) {
                StudioCard(title: "Datasets") {
                    HStack(spacing: 6) {
                        TextField("Name", text: $dsName).textFieldStyle(.roundedBorder).frame(width: 140)
                        Picker("", selection: $dsClass) { ForEach(["synthetic", "public", "confidential", "restricted"], id: \.self) { Text($0).tag($0) } }.labelsHidden().frame(width: 120)
                        RoofButton("Add files…", .secondary) { addDataset() }.fixedSize().disabled(dsName.isEmpty)
                    }
                    ForEach(datasets) { d in Text("\(d.id) · \(d.items) items · \(d.dataClass)\(d.heldOut.isEmpty ? "" : " · held out \(d.heldOut.joined(separator: ", "))")").ui(11).foregroundStyle(t.text2.color) }
                }
                StudioCard(title: "Model registry") {
                    if models.isEmpty { Text("Register a model from a finished job.").ui(11.5).foregroundStyle(t.text3.color) }
                    ForEach(models) { m in
                        Text("\(m.id) · \(m.dataset ?? "no dataset") · " + m.exams.sorted { $0.key < $1.key }.map { "\($0.key) \(String(format: "%.3g", $0.value))" }.joined(separator: " ") + (m.parent.map { " · from \($0)" } ?? ""))
                            .ui(11).foregroundStyle(t.text2.color)
                    }
                }
            }
            HStack(alignment: .top, spacing: 12) {
                StudioCard(title: "Label next (active learning)") {
                    let q = ActiveLearning.queue(cases: center.snapshot.body("/cases")?["cases"]?.array ?? [], work: center.snapshot.body("/record/work")?["work"]?.array ?? [])
                    if q.isEmpty { Text("Nothing waiting on \(center.system.name).").ui(11.5).foregroundStyle(t.text3.color) }
                    ForEach(q.prefix(10), id: \.caseId) { i in Text("\(i.caseId) · \(i.why) · \(i.text.prefix(80))").ui(11).foregroundStyle(t.text2.color).lineLimit(1) }
                }
                StudioCard(title: "Export the record") {
                    Text("\(center.system.name)'s work records as JSONL: de-duplicated, personal data scrubbed (emails, phones, account numbers).").ui(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
                    RoofButton("Export…", .secondary) { export() }.fixedSize()
                }
            }
            if let note { Text(note).ui(12).foregroundStyle(t.needsText.color) }
        }
    }

    private func start() {
        var j = draft; j.id = UUID().uuidString; j.status = .running; j.startedAt = Date()
        store.save(j); jobs = store.jobs()
        DispatchQueue.global(qos: .utility).async {
            let done = TrainRunner.run(j)
            DispatchQueue.main.async { store.save(done); jobs = store.jobs() }
        }
    }

    private func register(_ j: TrainJob) {
        let p = NSOpenPanel(); p.message = "The model file this job wrote"; p.canChooseDirectories = true
        guard p.runModal() == .OK, let u = p.url else { return }
        registry.register(name: j.title.isEmpty ? j.template : j.title, artifact: u.path, dataset: j.dataset, job: j.id, exams: j.metrics)
        models = registry.all()
    }

    private func addDataset() {
        let p = NSOpenPanel(); p.allowsMultipleSelection = true
        guard p.runModal() == .OK else { return }
        if let d = DatasetVersion.make(name: dsName, files: p.urls.map(\.path), dataClass: dsClass) { store.save(d); datasets = store.datasets() }
        else { note = "Could not read those files." }
    }

    private func export() {
        center.call({ try $0.get("/record/work?limit=2000") }, refreshAfter: false) { r in
            guard case .success(let v) = r else { if case .failure(let e) = r { note = e.message }; return }
            let out = RecordExport.jsonl(v["work"]?.array ?? [])
            let p = NSSavePanel(); p.nameFieldStringValue = "\(center.system.id)-record.jsonl"
            if p.runModal() == .OK, let u = p.url { try? out.text.write(to: u, atomically: true, encoding: .utf8); note = "Exported \(out.kept) records (\(out.duplicates) duplicates dropped) to \(u.lastPathComponent)." }
        }
    }
}

// MARK: Ship

struct StudioShip: View {
    @Environment(\.theme) private var t
    @ObservedObject var center = StudioCenter.shared
    @State private var bundles = BundleStore()
    @State private var note: String?
    @State private var tick = 0

    var body: some View {
        let s = center.snapshot
        let manifest = s.body("/package")?["manifest"] ?? .null
        let checks = PackageChecks.run(manifest)
        let exams = (s.body("/evals")?["sets"]?.array ?? []).compactMap(ExamRun.from)
        // Trials T7f: the third gate, the Ship-gate trials in real mode (the local project's `trials/.realpass.json`).
            let trialsGate = ProjectCenter.shared.current.path.isEmpty ? nil : TrialsGate.cached(root: ProjectCenter.shared.current.path)
            let gate = PromotionGate.decide(exams: exams, package: checks, emulator: center.isEmulator, trials: trialsGate)
        VStack(alignment: .leading, spacing: 12) {
            StudioCard(title: "Package · \(manifest["name"]?.string ?? "—") \(manifest["version"]?.string ?? "")") {
                KV(k: "Customer", v: manifest["customer"]?.string ?? "—")
                KV(k: "Images", v: manifest["images"]?.object.sorted { $0.key < $1.key }.map { "\($0.key) \(($0.value.string ?? "").split(separator: ":").last ?? "")" }.joined(separator: " · ") ?? "—")
                let install = manifest["install"] ?? .null
                if let s = install.string { KV(k: "Install", v: s) }
                else if !install.object.isEmpty {
                    if let c = install["command"]?.string { KV(k: "Install", v: c) }
                    if let t = install["target"]?.string { KV(k: "Target", v: t) }
                    if let sm = install["smoke"]?.array, !sm.isEmpty { KV(k: "Smoke test", v: sm.compactMap(\.string).joined(separator: " · ")) }
                } else { KV(k: "Install", v: "—") }
                ForEach(checks, id: \.check) { f in
                    HStack(spacing: 8) {
                        Text(f.ok ? "✓" : "✕").ui(12, .bold).foregroundStyle(f.ok ? t.diffAddText.color : t.needsText.color)
                        Text(f.check).ui(12, .semibold).foregroundStyle(t.text.color).frame(width: 190, alignment: .leading)
                        Text(f.detail).ui(11.5).foregroundStyle(t.text2.color).lineLimit(1)
                    }
                }
            }
            StudioCard(title: "Promote · \(gate.ok ? "allowed" : "blocked")") {
                if gate.ok { Text("Every exam with a bar passes and the package checks are clean: this version may move from staging to production once staging verifies it.").ui(12).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true) }
                ForEach(gate.reasons, id: \.self) { Text("✕ " + $0).ui(12).foregroundStyle(t.needsText.color) }
            }
            StudioCard(title: "Deploys") {
                ForEach(s.body("/deploys")?["deploys"]?.array ?? [], id: \.text) { d in
                    KV(k: d["target"]?.string ?? "", v: "\(d["kind"]?.string ?? "") · \(d["path"]?.string ?? "") · \(d["url"]?.string ?? "")")
                }
            }
            StudioCard(title: "Bundles · the previous one is one install away",
                       trailing: AnyView(RoofButton("Download this version", .primary) { download(manifest["version"]?.string ?? "unknown") }.fixedSize())) {
                let list = bundles.list(system: center.system.id)
                if list.isEmpty { Text("None downloaded yet.").ui(11.5).foregroundStyle(t.text3.color) }
                ForEach(list, id: \.path) { b in
                    HStack(spacing: 8) {
                        Text(b.version).ui(12, .semibold).foregroundStyle(t.text.color)
                        Text("\(b.bytes / 1024) KB · \(b.at.formatted(date: .abbreviated, time: .shortened))").ui(11).foregroundStyle(t.text3.color)
                        Spacer()
                        RoofButton("Show in Finder", .secondary) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: b.path)]) }.fixedSize()
                    }
                }
                Text("Install on a VM: copy a bundle, untar, run ./install.sh (pre-flight, pull, start, smoke test). Rollback = install the previous bundle.")
                    .ui(11.5).foregroundStyle(t.text3.color).fixedSize(horizontal: false, vertical: true)
                if tick < 0 { EmptyView() }
            }
            if let note { Text(note).ui(12).foregroundStyle(t.needsText.color) }
        }
    }

    private func download(_ version: String) {
        let c = center.client
        DispatchQueue.global(qos: .userInitiated).async {
            let r = Result { try c.data("/package/bundle") }
            DispatchQueue.main.async {
                switch r {
                case .success(let d):
                    do { let p = try bundles.save(d, system: center.system.id, version: version); note = "Saved \((p as NSString).lastPathComponent) (\(d.count / 1024) KB)."; tick += 1 }
                    catch { note = error.localizedDescription }
                case .failure(let e): note = e.localizedDescription
                }
                StudioPerf.note(c.calls)
            }
        }
    }
}

/// One run scored by One Roof: precision, recall, F1, ECE (when there is a confidence), its mode and the failures.
struct ExamDetailCard: View {
    @Environment(\.theme) private var t
    let d: ExamDetail
    var body: some View {
        StudioCard(title: "Run \(d.id) · \(d.set) · \(d.synthetic ? "synthetic" : "real") (\(d.mode)) · never pooled with the other kind") {
            KV(k: "Correct", v: d.ok.line)
            if let c = d.confusion {
                KV(k: "Precision", v: c.precision.line)
                KV(k: "Recall", v: c.recall.line)
                KV(k: "F1", v: c.f1.map { String(format: "%.3f", $0) } ?? "—")
            }
            KV(k: "Calibration (ECE)", v: d.ece.map { String(format: "%.3f", $0) } ?? "the results carry no confidence, so no ECE")
            ForEach(d.failures.prefix(12), id: \.self) { Text("✕ " + $0).ui(11).foregroundStyle(t.needsText.color) }
        }
    }
}

// MARK: Intake › Design a contract (LAB-2453)

struct ContractDesigner: View {
    @Environment(\.theme) private var t
    @ObservedObject var center = StudioCenter.shared
    @State private var text = IntakeContract.starter(system: "New system").json
    @State private var open = false
    @State private var note: String?

    var body: some View {
        let parsed = IntakeContract.parse(text)
        StudioCard(title: "Design a contract", trailing: AnyView(RoofButton(open ? "Close" : "Open", .secondary) { open.toggle() }.fixedSize())) {
            Text("Write a system's intake contract: its use cases, the intents with the keywords and examples that recognise each, and what is restricted. One Roof checks it and tries every example against the runtime's rules, then writes the registry files the system reads.")
                .ui(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
            if open {
                HStack(spacing: 8) {
                    RoofButton("Start from \(center.system.name)", .secondary) { fromSystem() }.fixedSize()
                        .disabled(center.snapshot.body("/intake/intents") == nil)
                    RoofButton("Starter", .secondary) { text = IntakeContract.starter(system: "New system").json }.fixedSize()
                    RoofButton("Open file…", .secondary) { openFile() }.fixedSize()
                    Spacer()
                    RoofButton("Export…", .primary) { export(parsed) }.fixedSize().disabled((try? parsed.get())?.problems.isEmpty != true)
                }
                TextEditor(text: $text).font(.system(size: 11.5, design: .monospaced)).frame(minHeight: 220, maxHeight: 360)
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(t.separator.color, lineWidth: 1))
                switch parsed {
                case .failure(let e): Text(e.message).ui(12).foregroundStyle(t.needsText.color).fixedSize(horizontal: false, vertical: true)
                case .success(let c):
                    let results = c.tryExamples()
                    let confident = results.filter(\.confident).count, guessed = results.filter { $0.ok && !$0.confident }.count
                    KV(k: "Contract", v: "\(c.useCases.count) use cases · \(c.intents.count) intents · threshold \(String(format: "%.2f", c.threshold))")
                    KV(k: "Examples", v: "\(results.count): \(confident) recognised above the threshold, \(guessed) only as the best guess, \(results.count - confident - guessed) missed")
                    ForEach(c.problems, id: \.self) { Text("✕ " + $0).ui(12).foregroundStyle(t.needsText.color) }
                    ForEach(Array(results.filter { !$0.ok }.prefix(10).enumerated()), id: \.offset) { _, r in
                        Text("✕ \(r.intent): \"\(r.example)\" → \(r.got.isEmpty ? (r.best ?? "nothing") : r.got.joined(separator: ", "))").ui(11.5).foregroundStyle(t.needsText.color).lineLimit(1)
                    }
                    if c.problems.isEmpty && results.allSatisfy(\.ok) { Text("✓ Ready to export").ui(12, .semibold).foregroundStyle(t.diffAddText.color) }
                }
                if let note { Text(note).ui(12).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true) }
            }
        }
    }

    private func fromSystem() {
        let s = center.snapshot
        guard let uc = s.body("/intake/use-cases"), let it = s.body("/intake/intents") else { return }
        text = IntakeContract.from(system: center.system.name, useCases: uc, intents: it).json
        note = "Loaded from \(center.system.name). Keywords the system keeps in code are not in its API; add them here before exporting."
    }

    private func openFile() {
        let p = NSOpenPanel(); p.allowedContentTypes = [.json]
        guard p.runModal() == .OK, let u = p.url, let t = try? String(contentsOf: u, encoding: .utf8) else { return }
        text = t
    }

    private func export(_ r: Result<IntakeContract, StudioError>) {
        guard case .success(let c) = r else { return }
        let p = NSOpenPanel(); p.canChooseFiles = false; p.canChooseDirectories = true; p.canCreateDirectories = true
        p.message = "The folder for use_cases.json, intents.json and intake-contract.json (a system's data folder)"
        guard p.runModal() == .OK, let u = p.url else { return }
        do { let files = try c.export(to: u.path); note = "Wrote " + files.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ") + " to \(u.path)." }
        catch { note = error.localizedDescription }
    }
}
