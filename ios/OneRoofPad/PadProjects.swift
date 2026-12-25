import SwiftUI

// LAB-2867 · Projects on iPad, the Mac's Projects place (WorkView / V2Projects): Linear teams → open projects (status,
// health, progress) in the middle column; the picked project's milestones and open issues on the right. An issue can
// move to another state (the team's states, through the Mac's key: bridge 0.11.0, audited on the Mac), start a session
// (New session with the issue, like ▷ on the Mac), or open in Linear.

struct PadProjectsList: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @AppStorage("padProjectsTeam") private var team = ""
    @Binding var selected: String?
    @State private var workspace = ""  // ONR-97
    private var scoped: [RoadTeam] { teams.filter { workspace.isEmpty || $0.workspace == workspace } }
    private var spaces: [String] { Array(Set(teams.compactMap(\.workspace))).sorted() }
    @State private var teams: [RoadTeam] = []
    @State private var error: String?
    @State private var loaded = false
    @State private var query = ""
    private var look: Look { Look(stored: lookName) }

    private var shown: [RoadTeam] {
        scoped.filter { team.isEmpty || $0.id == team }.map { t in
            RoadTeam(key: t.key, name: t.name, projects: query.isEmpty ? t.projects : t.projects.filter {
                $0.name.localizedCaseInsensitiveContains(query) }, workspace: t.workspace, workspaceName: t.workspaceName)
        }.filter { !$0.projects.isEmpty }
    }

    var body: some View {
        List(selection: $selected) {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        if spaces.count > 1 {
                            ForEach([""] + spaces, id: \.self) { id in
                                Button(id.isEmpty ? "All workspaces" : teams.first { $0.workspace == id }?.workspaceName ?? id) {
                                    workspace = id; team = ""
                                    selected = shown.first.flatMap { t in t.projects.first.map { t.selection($0.code) } }
                                }.buttonStyle(.bordered).tint(workspace == id ? look.accent : look.text2)
                            }
                            Divider()
                        }
                        chip("All", "")
                        ForEach(scoped) { chip($0.key + $0.suffix, $0.id) }
                    }
                }
            }
            .listRowBackground(Color.clear)
            if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.callout) }
            if !loaded { ProgressView() }
            if loaded && shown.isEmpty && error == nil {
                Text("No open Linear projects match. Check your filters or Linear settings on the Mac.")
                    .foregroundStyle(.secondary)
            }
            ForEach(shown) { t in
                Section {
                    ForEach(t.projects) { p in
                        VStack(alignment: .leading) {
                            ProjectRow(project: p)
                            if !t.suffix.isEmpty { Text(t.suffix).font(.caption).foregroundStyle(look.text2) }
                        }.tag(t.selection(p.code))
                            .listRowBackground(selected == t.selection(p.code) ? look.accent.opacity(0.22) : look.surface)
                    }
                } header: {
                    Text("\(t.key)\(t.suffix) · \(t.name) · \(t.projects.count)").font(.caption.weight(.bold)).foregroundStyle(look.text2)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(look.window)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search projects")
        .navigationTitle("Projects")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    private func chip(_ title: String, _ key: String) -> some View {
        Button { team = key } label: {
            Text(title).font(.caption.weight(.semibold)).lineLimit(1).fixedSize()
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(Capsule().fill(team == key ? look.accent : look.chip))
                .foregroundStyle(team == key ? look.accentInk : look.text)
        }
        .buttonStyle(.plain)
    }

    private func load() async {
        guard let c = model.client else { return }
        do {
            let r = try await c.roadmap()
            teams = r.teams
            error = r.message
            if !spaces.contains(workspace) { workspace = "" }
            if !scoped.contains(where: { $0.id == team }) { team = "" }
            if selected == nil { selected = shown.first.flatMap { t in t.projects.first.map { t.selection($0.code) } } }
        } catch { self.error = DeskError.explain(error) }
        loaded = true
    }
}

struct ProjectRow: View {
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    private var look: Look { Look(stored: lookName) }
    let project: RoadProject

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if project.code != project.name {
                    Text(project.code).font(.caption.monospaced().weight(.bold)).foregroundStyle(look.accent).lineLimit(1)
                }
                Spacer()
                StatusChip(text: project.status ?? "", type: project.statusType)
            }
            Text(project.title).font(.callout.weight(.semibold)).foregroundStyle(look.text).lineLimit(2)
            HStack(spacing: 8) {
                ProgressView(value: Double(project.progress), total: 100).frame(width: 90)
                Text("\(project.progress)%").font(.caption2.monospacedDigit()).foregroundStyle(look.text2)
                if let h = project.health { HealthDot(health: h) }
                Spacer()
                if let l = project.lead { Text(l).font(.caption2).foregroundStyle(look.text3).lineLimit(1) }
            }
        }
        .padding(.vertical, 3)
    }
}

struct StatusChip: View {
    let text: String
    let type: String?
    var body: some View {
        Text(text).font(.caption2.weight(.bold)).lineLimit(1).fixedSize()
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.18)))
            .foregroundStyle(color)
    }
    private var color: Color {
        switch type {
        case "started": return .blue
        case "planned", "unstarted": return .purple
        case "completed": return .green
        case "canceled": return .gray
        default: return text == "QA" ? .orange : .secondary
        }
    }
}

struct HealthDot: View {
    let health: String
    var body: some View {
        HStack(spacing: 3) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label).font(.caption2).foregroundStyle(color)
        }
    }
    private var color: Color { health == "onTrack" ? .green : health == "atRisk" ? .orange : .red }
    private var label: String { health == "onTrack" ? "On track" : health == "atRisk" ? "At risk" : "Off track" }
}

/// The picked project: milestones with progress, each with its open issues.
struct PadProjectDetail: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    let code: String?
    private var workspace: String {
        guard let code, code.contains("|") else { return "primary" }
        return String(code.prefix { $0 != "|" })
    }
    @State private var project: RoadProject?
    @State private var error: String?
    @State private var states: [String] = []   // the project's team states (one call per project)
    @State private var newFrom: Ticket?
    @State private var note: String?
    private var look: Look { Look(stored: lookName) }

    var body: some View {
        Group {
            if let p = project {
                List {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            if p.code != p.name { Text(p.code).font(.callout.monospaced().weight(.bold)).foregroundStyle(look.accent) }
                            Text(p.title).font(.title2.weight(.bold)).foregroundStyle(look.text)
                            HStack(spacing: 10) {
                                StatusChip(text: p.status ?? "", type: p.statusType)
                                if let h = p.health { HealthDot(health: h) }
                                ProgressView(value: Double(p.progress), total: 100).frame(maxWidth: 160)
                                Text("\(p.progress)%").font(.caption.monospacedDigit())
                            }
                            HStack(spacing: 14) {
                                if let l = p.lead { Label(l, systemImage: "person").font(.caption).foregroundStyle(look.text2) }
                                if let t = p.target { Label(t, systemImage: "calendar").font(.caption).foregroundStyle(look.text2) }
                                if let u = p.url.flatMap(URL.init(string:)) { Link(destination: u) { Label("Open in Linear", systemImage: "arrow.up.right.square") }.font(.caption) }
                            }
                            if let note { Text(note).font(.caption).foregroundStyle(.green) }
                        }
                        .padding(.vertical, 4)
                    }
                    if (p.milestones ?? []).isEmpty {
                        Section { Text("No open issues in this project.").foregroundStyle(look.text3) }
                    }
                    ForEach(p.milestones ?? [], id: \.stableId) { m in
                        Section {
                            if m.issues.isEmpty { Text("No open issues").foregroundStyle(look.text3).font(.callout) }
                            ForEach(m.issues) { issueRow($0) }
                        } header: {
                            HStack {
                                Text(m.name).font(.callout.weight(.bold)).foregroundStyle(look.text).textCase(nil)
                                Spacer()
                                if let pr = m.progress { Text("\(pr)%").font(.caption.monospacedDigit()).foregroundStyle(look.text2) }
                                Text("\(m.issues.count) open").font(.caption).foregroundStyle(look.text2)
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .background(look.window)
                .refreshable { await load() }
            } else if let error {
                ContentUnavailableView("Can't load the project", systemImage: "exclamationmark.triangle", description: Text(error))
            } else if code == nil {
                ContentUnavailableView("Pick a project", systemImage: "square.grid.2x2", description: Text("Its milestones and open issues show here."))
            } else {
                ProgressView()
            }
        }
        .navigationTitle(project?.code ?? "Project")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: code) { project = nil; error = nil; note = nil; states = []; await load() }
        .sheet(item: $newFrom) { t in
            NewSessionView(startIssue: t) { started in
                newFrom = nil
                model.openSessionId = started.id
            }
        }
    }

    private func issueRow(_ i: RoadIssue) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(i.key).font(.caption.monospaced().weight(.semibold)).foregroundStyle(look.text2).frame(width: 78, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                Text(i.title).font(.callout).foregroundStyle(look.text).lineLimit(3)
                HStack(spacing: 6) {
                    ForEach((i.labels ?? []).filter { !["Claude", "Codex"].contains($0) }.prefix(3), id: \.self) {
                        Text($0).font(.caption2).foregroundStyle(look.text3)
                    }
                }
            }
            Spacer()
            Menu {
                ForEach(states, id: \.self) { s in
                    Button(s) { Task { await move(i, to: s) } }.disabled(s == i.status)
                }
                if states.isEmpty { Text("Loading states…") }
            } label: {
                StatusChip(text: i.status ?? "", type: i.statusType)
            }
            Button { newFrom = Ticket(key: i.key, title: i.title, status: i.status, project: project?.code, url: i.url, workspace: workspace) } label: {
                Image(systemName: "play.fill")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Start a session on \(i.key)")
        }
        .contextMenu {
            if let u = i.url.flatMap(URL.init(string:)) { Link("Open in Linear", destination: u) }
            Button("Copy \(i.key)") { UIPasteboard.general.string = i.key }
        }
    }

    private func load() async {
        guard let code, let c = model.client else { return }
        do { project = try await c.project(code.components(separatedBy: "|").last ?? code, workspace: workspace) } catch { self.error = DeskError.explain(error) }
        if states.isEmpty, let first = project?.milestones?.flatMap(\.issues).first, let s = try? await c.states(first.key, workspace: workspace) {
            states = s.states
        }
    }

    private func move(_ i: RoadIssue, to state: String) async {
        guard let c = model.client else { return }
        do {
            let r = try await c.setState(i.key, state, workspace: workspace)
            note = "\(r.key) → \(r.status)"
            await load()
        } catch { note = nil; self.error = DeskError.explain(error) }
    }
}
