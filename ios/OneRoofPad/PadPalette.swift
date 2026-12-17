import SwiftUI

// LAB-2870 · ⌘K on iPad, like the Mac's search palette (V2SearchPalette): one box for places, sessions (names, captions
// and their screens, through the helper's search) and Linear projects. Return opens the first hit.

enum PalettePick { case place(PadPlace), session(String), project(String) }

struct PadPalette: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let pick: (PalettePick) -> Void
    @State private var query = ""
    @State private var hits: [(RemoteSession, SearchHit?)] = []
    @State private var projects: [RoadProject] = []

    // ONR-94 · the same remote actions as the desk, including deep links into Learn.
    @Environment(\.openURL) private var openURL
    @State private var remoteProjects: [String: URL] = [:]
    /// Review R1/R2: each project's "<workspace>|<code>", as Projects selects it (a secondary workspace's project
    /// must not open with ?workspace=primary).
    @State private var projectSelection: [String: String] = [:]
    @State private var cards: [LearnCard] = []
    @State private var creating = false
    @State private var terminal = false
    @State private var learn: LearnCard?
    @AppStorage("padInboxTab") private var inboxTab: InboxTab = .sessions
    @AppStorage("padTraceTab") private var traceTab: TraceTab = .history
    private var actions: [String] {
        ["New session", "New terminal", "Decided", "Rules"].filter { q.isEmpty || $0.localizedCaseInsensitiveContains(q) }
    }
    private var shownCards: [LearnCard] {
        guard !q.isEmpty else { return [] }
        return Array(cards.filter { card in
            [card.slug, card.title ?? "", card.name ?? "", card.subtitle ?? ""].joined(separator: " ").localizedCaseInsensitiveContains(q)
        }.prefix(10))
    }
    private func openProject(_ project: RoadProject) {
        // The native Projects detail uses the primary Mac's Linear connection.
        if let url = remoteProjects[project.id] { openURL(url) }
        else { pick(.project(projectSelection[project.id] ?? project.code)) }
    }

    private func perform(_ action: String) {
        switch action {
        case "Decided": inboxTab = .decided; pick(.place(.needsYou))
        case "Rules": traceTab = .rules; pick(.place(.trace))
        default: terminal = action == "New terminal"; creating = true
        }
    }

    private var q: String { query.trimmingCharacters(in: .whitespaces) }
    private var places: [PadPlace] {
        q.isEmpty ? PadPlace.allCases.filter(\.isLive) : PadPlace.allCases.filter { $0.title.localizedCaseInsensitiveContains(q) }
    }
    private var sessions: [(RemoteSession, SearchHit?)] {
        if q.count >= 2, !hits.isEmpty { return hits }
        let local = model.sessions.filter { !$0.exited && (q.isEmpty || $0.displayName.localizedCaseInsensitiveContains(q)
                                                           || ($0.caption ?? "").localizedCaseInsensitiveContains(q)) }
        return Array(local.prefix(8)).map { ($0, nil) }
    }
    private var shownProjects: [RoadProject] {
        q.count < 2 ? [] : Array(projects.filter { $0.name.localizedCaseInsensitiveContains(q) }.prefix(8))
    }

    var body: some View {
        NavigationStack {
            List {
                if !actions.isEmpty {
                    Section("Actions") {
                        ForEach(actions, id: \.self) { action in Button(action) { perform(action) } }
                    }
                }
                if !places.isEmpty {
                    Section("Places") {
                        ForEach(places) { p in
                            Button { pick(.place(p)) } label: {
                                HStack {
                                    Label(p.title, systemImage: p.symbol)
                                    Spacer()
                                    if !p.isLive { Text("v\(p.version)").font(.caption2.monospaced()).foregroundStyle(.secondary) }
                                    if let k = p.controlKey { Text("⌃⌘\(String(k).uppercased())").font(.caption.monospaced()).foregroundStyle(.secondary) }
                                }
                            }
                        }
                    }
                }
                if !sessions.isEmpty {
                    Section(q.count >= 2 ? "Sessions · names, captions, screens" : "Live sessions") {
                        ForEach(sessions, id: \.0.id) { s, hit in
                            Button { pick(.session(s.id)) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(s.displayName).font(.body.weight(.semibold))
                                    if let hit { Text("\(hit.where): \(hit.snippet)").font(.caption).foregroundStyle(.teal).lineLimit(2) }
                                    else { Text(s.caption ?? s.status.capitalized).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                                }
                            }
                        }
                    }
                }
                if !shownCards.isEmpty {
                    Section("Learn") {
                        ForEach(shownCards) { card in
                            Button(card.title ?? card.name ?? card.slug) { learn = card }
                        }
                    }
                }
                if !shownProjects.isEmpty {
                    Section("Projects") {
                        ForEach(shownProjects) { p in
                            Button { openProject(p) } label: {
                                HStack {
                                    Text(p.code).font(.caption.monospaced().weight(.bold))
                                    Text(p.title).lineLimit(1)
                                    Spacer()
                                    Text(p.status ?? "").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Actions, places, sessions, Learn, projects")
            .onSubmit(of: .search) { first() }
            .navigationTitle("Go to")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() }.keyboardShortcut(.escape, modifiers: []) } }
            .task(id: q) {
                guard q.count >= 2 else { hits = []; return }
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                var all: [(RemoteSession, SearchHit?)] = []
                for c in model.allClients {
                    if let r = try? await c.search(q) { all += r.map { var s = $0.0; s.mac = c.pairing.name; return (s, $0.1) } }
                }
                if !Task.isCancelled { hits = all }
            }
            .task {
                var seen = Set<String>()
                projects = []
                for (index, client) in model.allClients.enumerated() {
                    guard let r = try? await client.roadmap() else { continue }
                    for team in r.teams {
                        for project in team.projects where seen.insert((team.workspace ?? "primary") + "|" + project.id).inserted {
                            if index > 0 {
                                guard let url = project.url.flatMap(URL.init(string:)), url.scheme == "https" else { continue }
                                remoteProjects[project.id] = url
                            }
                            if index == 0 { projectSelection[project.id] = team.selection(project.code) }
                            projects.append(project)
                        }
                    }
                }
            }
            .task { cards = (try? await model.client?.learn().cards) ?? [] }
            .sheet(item: $learn) { card in PadLearn(initialCard: card) }
            .sheet(isPresented: $creating) {
                NewSessionView(terminal: terminal) { started in
                    creating = false
                    Task { await model.refresh(); pick(.session(started.id)) }
                }
            }
        }

    }

    private func first() {
        if let action = actions.first, !q.isEmpty { perform(action) }
        else if let p = places.first, !q.isEmpty { pick(.place(p)) }
        else if let s = sessions.first { pick(.session(s.0.id)) }
        else if let card = shownCards.first { learn = card }
        else if let p = shownProjects.first { openProject(p) }
    }
}
