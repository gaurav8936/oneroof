import SwiftUI

// LAB-2871 · Loops on iPad, the Mac's Loops place: every loop (One Roof's own and the kit's) by family, each with its
// last seven days (a square per day: red failed, grey trial, green passed), on/off, schedule, last result and what waits
// for a decision. The picked loop: its goal, its week, its outcomes to approve or reject (Face ID for approve; a commit
// or PR is approved on the Mac, where its tests and judge run first) and its actions as the Mac does them: Run now,
// Pause / Resume / Stop (One Roof's loops), On / Off (kit loops). Needs helper 0.12.0 (bridge/runplace.py).

struct LoopDay: Codable, Hashable { let day: String; let runs: Int; let failed: Int; let trial: Int }

struct LoopRow: Codable, Hashable, Identifiable {
    let name: String
    let title: String
    let origin: String
    let engine: String
    let kind: String?
    let family: String
    let goal: String?
    let schedule: String?
    let on: Bool
    let mode: String
    let state: String?
    let last: String?
    let result: String?
    let stopReason: String?
    let pinned: Bool
    let canPause: Bool
    let week: [LoopDay]
    let staged: Int
    let failedThisWeek: Int
    var id: String { name }
}

struct LoopList: Codable { let loops: [LoopRow]; let kit: Bool }
struct LoopActed: Codable { let name: String; let action: String; let state: String? }
struct LoopDecided: Codable { let id: Int; let status: String }

extension BridgeClient {
    func loops() async throws -> LoopList { try await request("GET", "/api/loops") }
    func loop(_ name: String, _ action: String) async throws -> LoopActed { try await request("POST", "/api/loops/\(name)/\(action)", body: [:]) }
    func decideOutcome(_ id: Int, _ status: String) async throws -> LoopDecided {
        try await request("POST", "/api/loops/outcomes/\(id)", body: ["status": status])
    }
}

/// Shared by the list and the detail columns.
@Observable
final class LoopsModel {
    var rows: [LoopRow] = []
    var outcomes: [LoopItem] = []
    var error: String?
    var loaded = false

    @MainActor
    func load(_ client: BridgeClient?) async {
        guard let client else { return }
        do {
            rows = try await client.loops().loops
            outcomes = (try? await client.loopItems().items) ?? outcomes
            error = nil
        } catch { self.error = DeskError.explain(error).replacingOccurrences(of: DeskError.helperNeeded, with: "0.12.0") }
        loaded = true
    }
}

struct WeekSquares: View {
    let week: [LoopDay]
    var size: CGFloat = 9
    var body: some View {
        HStack(spacing: 2) {
            ForEach(week, id: \.day) { d in
                RoundedRectangle(cornerRadius: 2)
                    .fill(d.runs == 0 ? Color.gray.opacity(0.18) : d.failed > 0 ? .red : d.trial == d.runs ? .gray : .green)
                    .frame(width: size, height: size)
                    .accessibilityLabel("\(d.day): \(d.runs) runs, \(d.failed) failed")
            }
        }
    }
}

struct PadLoopsList: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @AppStorage("padLoopsFilter") private var filter = "on"
    @State private var showRuns = false  // ONR-95
    @Binding var selected: String?
    let loops: LoopsModel
    @State private var query = ""
    private var look: Look { Look(stored: lookName) }

    private var shown: [LoopRow] {
        loops.rows.filter { r in
            (filter == "all" || (filter == "on" && r.on) || (filter == "failing" && r.failedThisWeek > 0) || (filter == "decide" && r.staged > 0))
                && (query.isEmpty || r.name.localizedCaseInsensitiveContains(query) || r.title.localizedCaseInsensitiveContains(query))
        }
    }

    var body: some View {
        List(selection: $selected) {
            Button("Today, runs and tonight’s schedules") { showRuns = true }
                .sheet(isPresented: $showRuns) {
                    NavigationStack {
                        PadRunPlus(title: "Loops", path: "/api/loops/runs")
                            .toolbar { Button("Done") { showRuns = false } }
                    }
                }
            Section {
                Picker("Show", selection: $filter) {
                    Text("On \(loops.rows.filter(\.on).count)").tag("on")
                    Text("Failing \(loops.rows.filter { $0.failedThisWeek > 0 }.count)").tag("failing")
                    Text("Decide \(loops.rows.reduce(0) { $0 + $1.staged })").tag("decide")
                    Text("All").tag("all")
                }
                .pickerStyle(.segmented)
            }
            .listRowBackground(Color.clear)
            if let e = loops.error { Label(e, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.callout) }
            ForEach(["Watch", "Check", "Report", "Improve", "Other"], id: \.self) { fam in
                let rows = shown.filter { $0.family == fam }
                if !rows.isEmpty {
                    Section {
                        ForEach(rows) { r in
                            LoopRowView(row: r).tag(r.name)
                                .listRowBackground(selected == r.name ? look.accent.opacity(0.22) : look.surface)
                        }
                    } header: {
                        Text("\(fam.uppercased()) · \(rows.count)").font(.caption.weight(.bold)).foregroundStyle(look.text2)
                    }
                }
            }
            if loops.loaded && shown.isEmpty { Text("No loop here.").foregroundStyle(look.text3) }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(look.window)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search loops")
        .navigationTitle("Loops")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await loops.load(model.client) }
        .task {
            while !Task.isCancelled {
                await loops.load(model.client)
                if selected == nil { selected = shown.first?.name }
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }
}

struct LoopRowView: View {
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    private var look: Look { Look(stored: lookName) }
    let row: LoopRow
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Circle().fill(row.on ? (row.mode == "shadow" ? Color.gray : Color.green) : Color.gray.opacity(0.3)).frame(width: 7, height: 7)
                Text(row.title).font(.callout.weight(.semibold)).foregroundStyle(look.text).lineLimit(1)
                Spacer()
                if row.staged > 0 {
                    Text("\(row.staged)").font(.caption2.weight(.bold)).foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 1).background(Capsule().fill(.orange))
                }
            }
            HStack(spacing: 8) {
                WeekSquares(week: row.week)
                Text(status).font(.caption).foregroundStyle(row.result == "fail" || row.failedThisWeek > 0 ? look.alert : look.text2).lineLimit(1)
            }
            Text([row.origin, row.schedule].compactMap { $0 }.joined(separator: " · ")).font(.caption2.monospaced()).foregroundStyle(look.text3).lineLimit(1)
        }
        .padding(.vertical, 2)
    }
    private var status: String {
        if !row.on { return "Off" }
        if row.mode == "shadow" { return "Trial (shadow)" }
        if let s = row.state, ["running", "waiting", "needsYou", "paused", "stopped", "failed"].contains(s) { return s.capitalized }
        return row.result.map { "Last: \($0)" } ?? "Not run yet"
    }
}

struct PadLoopDetail: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    let name: String?
    let loops: LoopsModel
    @State private var busy: String?
    @State private var note: String?
    @State private var error: String?
    private var look: Look { Look(stored: lookName) }
    private var row: LoopRow? { name.flatMap { n in loops.rows.first { $0.name == n } } }

    var body: some View {
        if let r = row {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(r.name).font(.callout.monospaced().weight(.bold)).foregroundStyle(look.accent)
                        Text(r.title).font(.title2.weight(.bold)).foregroundStyle(look.text)
                        if let g = r.goal, !g.isEmpty { Text(g).font(.callout).foregroundStyle(look.text2) }
                        HStack(spacing: 10) {
                            StatusChip(text: r.on ? (r.mode == "shadow" ? "Trial" : "On") : "Off", type: r.on ? "started" : nil)
                            Text(r.family).font(.caption.weight(.semibold)).foregroundStyle(look.text2)
                            if let s = r.schedule { Label(s, systemImage: "clock").font(.caption.monospaced()).foregroundStyle(look.text2) }
                            Text(r.origin).font(.caption).foregroundStyle(look.text3)
                        }
                        if let s = r.stopReason { Text(s).font(.caption).foregroundStyle(look.text3) }
                        if let note { Label(note, systemImage: "checkmark.circle").font(.callout).foregroundStyle(.green) }
                        if let error { Label(error, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange) }
                    }
                    .padding(.vertical, 4)
                }
                Section("Actions") {
                    HStack(spacing: 10) {
                        action("Run now", "run", "play.fill")
                        if r.canPause {
                            if r.state == "paused" || r.state == "stopped" { action("Resume", "resume", "playpause") }
                            else { action("Pause", "pause", "pause.fill") }
                            action("Stop", "stop", "stop.fill", role: .destructive)
                        } else {
                            if r.on { action("Switch off", "off", "power", role: .destructive) } else { action("Switch on (trial)", "on", "power") }
                        }
                    }
                    .buttonStyle(.bordered)
                }
                Section("Last 7 days") {
                    WeekSquares(week: r.week, size: 22)
                    Text("\(r.week.reduce(0) { $0 + $1.runs }) runs · \(r.failedThisWeek) failed · last \(r.result ?? "—")\(r.last.map { " · \($0.prefix(16))" } ?? "")")
                        .font(.caption.monospacedDigit()).foregroundStyle(look.text2)
                }
                let mine = loops.outcomes.filter { $0.loop == r.name }
                Section("Waiting for your decision · \(mine.count)") {
                    if mine.isEmpty { Text("Nothing waits.").foregroundStyle(look.text3) }
                    ForEach(mine) { o in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(o.kind.uppercased()).font(.caption2.weight(.bold)).foregroundStyle(.orange)
                                Text(LoopItemRow.when(o.created)).font(.caption2).foregroundStyle(look.text3)
                            }
                            Text(o.title).font(.callout.weight(.semibold)).foregroundStyle(look.text)
                            if let d = o.detail, !d.isEmpty { Text(d).font(.caption.monospaced()).foregroundStyle(look.text2).lineLimit(4) }
                            HStack {
                                if o.kind == "commit" || o.kind == "pr" {
                                    Text("Approve on the Mac (tests and judge run first)").font(.caption).foregroundStyle(look.text3)
                                } else {
                                    Button("Approve") { Task { await decide(o, "approved") } }.buttonStyle(.borderedProminent).tint(.green)
                                }
                                Button("Reject") { Task { await decide(o, "rejected") } }.buttonStyle(.bordered).tint(.red)
                                if let l = o.link, let u = URL(string: l), u.scheme?.hasPrefix("http") == true { Link("Open", destination: u) }
                            }
                            .disabled(busy != nil)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(look.window)
            .navigationTitle(r.title)
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: name) { note = nil; error = nil }
        } else {
            ContentUnavailableView("Pick a loop", systemImage: "arrow.triangle.2.circlepath", description: Text("Its week, its outcomes and its actions show here."))
        }
    }

    private func action(_ title: String, _ verb: String, _ symbol: String, role: ButtonRole? = nil) -> some View {
        Button(role: role) { Task { await act(verb, title) } } label: {
            HStack(spacing: 4) {
                if busy == verb { ProgressView().controlSize(.mini) } else { Image(systemName: symbol) }
                Text(title)
            }
        }
        .disabled(busy != nil)
    }

    private func act(_ verb: String, _ title: String) async {
        guard let name, let c = model.client else { return }
        if verb == "stop" || verb == "off" {
            if case .failure(let e) = await Guarded.confirm("\(title) \(name) on the Mac") { error = e.message; return }
        }
        busy = verb
        defer { busy = nil }
        do {
            let r = try await c.loop(name, verb)
            note = "\(title): \(r.state ?? "done")"
            error = nil
            await loops.load(c)
        } catch { self.error = DeskError.explain(error) }
    }

    private func decide(_ o: LoopItem, _ status: String) async {
        guard let c = model.client else { return }
        if status == "approved", case .failure(let e) = await Guarded.confirm("Approve “\(o.title)”") { error = e.message; return }
        busy = "decide"
        defer { busy = nil }
        do {
            let r = try await c.decideOutcome(o.id, status)
            note = "\(o.title.prefix(40)): \(r.status)"
            error = nil
            await loops.load(c)
        } catch { self.error = DeskError.explain(error) }
    }
}
