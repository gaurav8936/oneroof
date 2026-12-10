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
                if !shownProjects.isEmpty {
                    Section("Projects") {
                        ForEach(shownProjects) { p in
                            Button { pick(.project(p.code)) } label: {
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
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Places, sessions, projects")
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
                if let r = try? await model.client?.roadmap() { projects = r.teams.flatMap(\.projects) }
            }
        }
        .frame(minWidth: 560, minHeight: 520)
    }

    private func first() {
        if let p = places.first, !q.isEmpty { pick(.place(p)) }
        else if let s = sessions.first { pick(.session(s.0.id)) }
        else if let p = shownProjects.first { pick(.project(p.code)) }
    }
}
