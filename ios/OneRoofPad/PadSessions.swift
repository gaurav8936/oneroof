import SwiftUI

// LAB-2856 · Sessions on iPad: the sessions column next to the open session, like the Mac's Sessions place (list on
// the left, the terminal on the right). The rows, groups and the session screen are the iPhone's (SessionRow,
// SessionsView.sections, SessionView); the iPad lays them side by side.

/// The middle column: the Mac's sessions list (Agents or Terminals, the filter chips, search, the Mac's groups).
struct PadSessionsList: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @AppStorage("padSessionKind") private var kind: ListKind = .sessions
    @Binding var selected: String?
    @AppStorage("padGroupBy") private var grouping = PadGrouping.status  // ONR-97
    @State private var filter: ListFilter = .all
    @State private var query = ""
    @State private var results: [(RemoteSession, SearchHit?)]?
    @State private var showNew = false
    @State private var showWork = false
    @AppStorage("openFamilies") private var openFamilies = ""   // ONR-40: the same open set as the iPhone list
    private var look: Look { Look(stored: lookName) }

    private var mine: [RemoteSession] { model.sessions.filter { $0.shell == (kind == .terminals) } }
    private func matches(_ s: RemoteSession, _ f: ListFilter) -> Bool {
        switch f {
        case .all: return true
        case .needs: return s.wantsYou
        case .active: return !s.exited && ["active", "needsYou", "pinned", nil].contains(s.group)
        case .exited: return s.exited
        }
    }
    private var shown: [RemoteSession] { mine.filter { matches($0, filter) && (filter != .all || !($0.old ?? false)) } }
    var body: some View {
        column
            .onChange(of: filter) { model.includeOlder = filter == .exited; Task { await model.refresh() } }
            .onChange(of: selected) {
                if let id = selected, let s = model.sessions.first(where: { $0.id == id }), s.shell != (kind == .terminals) {
                    kind = s.shell ? .terminals : .sessions   // an alert opened a session of the other kind
                }
            }
            .sheet(isPresented: $showWork) { PadWorkSheet() }
            .sheet(isPresented: $showNew) {
                NewSessionView(terminal: kind == .terminals) { started in
                    showNew = false
                    Task { await model.refresh() }
                    selected = started.id
                }
            }
    }

    private func padRow(_ s: RemoteSession, child: Bool = false, last: Bool = false) -> some View {
        HStack(spacing: 0) {
            if child { TreeElbow(last: last, color: look.text3) }
            SessionRow(session: s, compact: child)
        }
        .tag(s.id)
        .contextMenu {   // LAB-2868
            Button(PadGridPicks.contains(s.id) ? "Unpin from the grid" : "Pin to the grid",
                   systemImage: "square.grid.2x2") { PadGridPicks.toggle(s.id) }
        }
        .listRowBackground(selected == s.id ? look.accent.opacity(0.22) : look.surface)
        .listRowSeparatorTint(look.border)
    }

    private var column: some View {
            List(selection: $selected) {
                Section {
                    Picker("Show", selection: $kind) {
                        Text("Agents").tag(ListKind.sessions)
                        Text("Terminals").tag(ListKind.terminals)
                    }
                    .pickerStyle(.segmented)
                    chips
                    Picker("Group by", selection: $grouping) {
                        ForEach(PadGrouping.allCases, id: \.self) { Text($0.rawValue) }
                    }
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                if let error = model.error {
                    Label(error, systemImage: "wifi.exclamationmark").foregroundStyle(.orange).font(.callout)
                } else if model.reconnecting {
                    Label("Reconnecting… showing the last list", systemImage: "arrow.triangle.2.circlepath")
                        .foregroundStyle(.secondary).font(.footnote)
                }
                if !model.relayMacs.isEmpty {
                    Label("Via relay, sealed end to end", systemImage: "lock.icloud").foregroundStyle(.secondary).font(.footnote)
                }
                if let results, !query.isEmpty {
                    Section("Search · all sessions, including older") {
                        if results.isEmpty { Text("Nothing matches “\(query)”.").foregroundStyle(.secondary) }
                        ForEach(results.filter { $0.0.shell == (kind == .terminals) }, id: \.0.id) { s, hit in
                            SessionRow(session: s, hit: hit).tag(s.id)
                        }
                    }
                } else {
                    if model.loaded && shown.isEmpty && model.error == nil {
                        Text(filter == .all ? "Nothing here. Start one with +." : "None in \(filter.rawValue).").foregroundStyle(.secondary)
                    }
                    ForEach(grouping.sections(SessionsView.topLevel(shown)), id: \.0) { title, items in
                        Section {
                            ForEach(items) { s in
                                padRow(s)
                                let k = SessionsView.kids(of: s, in: shown)
                                if !k.isEmpty {   // ONR-40: review rounds under the session that started them
                                    FamilyStrip(children: k, open: SessionsView.isOpen(s.id, openFamilies)) {
                                        withAnimation(.snappy) { openFamilies = SessionsView.toggled(s.id, openFamilies) }
                                    }
                                    .listRowBackground(look.surface)
                                    .listRowSeparator(.hidden, edges: .top)
                                    if SessionsView.isOpen(s.id, openFamilies) {
                                        ForEach(k) { c in padRow(c, child: true, last: c.id == k.last?.id) }
                                    }
                                }
                            }
                        } header: {
                            Text(title.uppercased()).font(.caption.weight(.bold)).foregroundStyle(look.text2)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: kind == .terminals ? "Search terminals" : "Search sessions, captions, output")
            .task(id: query) {
                let q = query.trimmingCharacters(in: .whitespaces)
                guard q.count >= 2 else { results = nil; return }
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                var all: [(RemoteSession, SearchHit?)] = []
                for c in model.allClients {
                    if let r = try? await c.search(q) { all += r.map { var s = $0.0; s.mac = c.pairing.name; return (s, $0.1) } }
                }
                if !Task.isCancelled { results = all }
            }
            .refreshable { await model.refresh() }
            .navigationTitle(kind == .terminals ? "Terminals" : "Sessions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {   // ONR-98 · G-18: + New › Work…
                        Button(kind == .terminals ? "New terminal" : "New session", systemImage: "plus") { showNew = true }
                        if kind == .sessions { Button("New work…", systemImage: "list.bullet.rectangle") { showWork = true } }
                    } label: { Image(systemName: "plus") } primaryAction: { showNew = true }
                    .accessibilityLabel("New")
                        .keyboardShortcut("n", modifiers: .command)
                        .accessibilityLabel(kind == .terminals ? "New terminal" : "New session")
                }
            }
            .background(look.window)
    }

    private var chips: some View {
        ViewThatFits(in: .horizontal) { chipRow(short: false); chipRow(short: true) }
    }

    /// The Mac's filter chips; "Need you" becomes "Needs" when the column is narrow.
    private func chipRow(short: Bool) -> some View {
        HStack(spacing: 6) {
            ForEach(ListFilter.allCases, id: \.self) { f in
                let n = mine.filter { matches($0, f) }.count
                Button { filter = f } label: {
                    Text("\(short && f == .needs ? "Needs" : f.rawValue) \(n)").font(.caption.weight(.semibold))
                        .lineLimit(1).fixedSize()
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(Capsule().fill(filter == f ? look.accent : look.chip))
                        .foregroundStyle(filter == f ? look.accentInk : look.text)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// The right column: the open session (the iPhone's session screen: live terminal, map, attach, select, changes…), or
/// several live sessions at once (LAB-2868, Grid). The switch sits above, like the Mac's Single · Grid.
struct PadSessionDetail: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @AppStorage("padLayout") private var layout: PadLayout = .single
    @Binding var id: String?
    private var look: Look { Look(stored: lookName) }
    private var current: RemoteSession? { id.flatMap { id in model.sessions.first { $0.id == id } } }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Layout", selection: $layout) {
                    ForEach(PadLayout.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(width: 180)
                Spacer()
                if layout == .grid { Text("Pin sessions with a long press in the list").font(.caption).foregroundStyle(look.text3) }
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(.bar)
            if layout == .grid {
                PadGrid(focus: id) { picked in id = picked; layout = .single }
            } else {
                single
            }
        }
    }

    @ViewBuilder private var single: some View {
        if let s = current {
            if s.openable {
                // ONR-93: the Mac's session strip (Terminal · Shell n · Crew · Agents · Plan) above the session
                PadOpenSession(session: s, onExit: { id = nil })
                    .id(s.id)   // a new session gets a new terminal, not the last one's
            } else {
                // ONR-90: a finished session opens read-only (its conversation, subagents and companions), as View on the Mac
                NavigationStack { PadSessionReadOnly(session: s) }
                    .id(s.id)
            }
        } else {
            VStack(spacing: 14) {
                RoofMark(height: 54)
                Text("One Roof").font(.title.weight(.semibold))
                Text("Pick a session, or press ⌘N for a new one.").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(look.window)
        }
    }
}
