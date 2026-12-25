import SwiftUI

/// Which tab a list serves (LAB-2515): agent sessions, or plain terminals.
enum ListKind: String { case sessions, terminals, files }   // files: LAB-2828

/// The Mac's filter chips (WindowState: All · Need you · Active · Exited).
enum ListFilter: String, CaseIterable { case all = "All", needs = "Need you", active = "Active", exited = "Exited" }

/// The sessions on the Mac as One Roof shows them (LAB-2514): Needs you, Pinned, Active in its tiers (Now · Parked ·
/// Shipped), Next, Planned, Exited; each row with its seat badge, caption, stickers and project. The rows, groups and
/// order are the Mac's own (bridge 0.4.0); the phone only lays them out. Refreshes every few seconds while open.
struct SessionsView: View {
    @Environment(AppModel.self) private var model
    let kind: ListKind
    @State private var path: [RemoteSession] = []
    @State private var showNew = false
    @State private var showSettings = false
    @State private var closing: RemoteSession?
    @State private var filter: ListFilter = .all
    @State private var query = ""                                    // LAB-2664
    @AppStorage("openFamilies") private var openFamilies = ""       // ONR-40: parents whose sub-sessions are expanded
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    private var look: Look { Look(stored: lookName) }
    @State private var results: [(RemoteSession, SearchHit?)]?

    private struct Scope: Hashable {
        let mac: String
        let id: String
    }
    @State private var scope: Scope?
    @State private var allSessions = false
    private var catalog: [(Scope, BridgeClient.MacWindow)] {
        model.pairings.flatMap { pairing in
            (model.windows[pairing.name] ?? []).map { (Scope(mac: pairing.name, id: $0.id), $0) }
        }
    }
    private var agents: [RemoteSession] { model.sessions.filter { !$0.shell } }
    private var unassigned: [RemoteSession] { agents.filter { $0.windowId == nil } }
    private var hasWindows: Bool { kind != .terminals && !catalog.isEmpty }
    private var landing: Bool { hasWindows && scope == nil && !allSessions }
    private var selected: BridgeClient.MacWindow? { catalog.first { $0.0 == scope }?.1 }
    private func members(_ key: Scope) -> [RemoteSession] {
        agents.filter { $0.mac == key.mac && $0.windowId == key.id }
    }
    private var mine: [RemoteSession] {
        if kind == .terminals { return model.sessions.filter(\.shell) }
        guard hasWindows, let scope else { return agents }
        return scope.id.isEmpty ? unassigned : members(scope)
    }

    private func choose(_ key: Scope?, all: Bool = false) {
        filter = .all
        query = ""
        scope = key
        allSessions = all
    }

    @ViewBuilder private func windowButton(_ name: String, rows: [RemoteSession], older: Int,
                              key: Scope?, all: Bool = false) -> some View {
        let recent = rows.filter { $0.old != true }
        if all || !recent.isEmpty {
            populatedWindowButton(name, recent: recent, older: older, key: key, all: all)
        }
    }

    private func populatedWindowButton(_ name: String, recent: [RemoteSession], older: Int,
                                       key: Scope?, all: Bool) -> some View {
        let needs = recent.filter(\.wantsYou).count
        let working = recent.filter { !$0.exited && $0.status == "working" }.count
        return Button { choose(key, all: all) } label: {
            HStack {
                Image(systemName: all ? "square.stack" : "macwindow").foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 4) {
                    Text(name).font(.headline)
                    if model.multiMac, let key, !key.mac.isEmpty { Text(key.mac).font(.caption) }
                    Text("\(working) working · \(needs) need you" + (older > 0 ? " · \(older) older" : ""))
                        .font(.caption).foregroundStyle(needs > 0 ? Color.orange : Color.secondary)
                }
                Spacer()
                Text("\(recent.count)").font(.title3.monospacedDigit())
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }.padding(.vertical, 5).foregroundStyle(.primary)
        }
    }

    @ViewBuilder private var windowPicker: some View {
        if landing {
            Section {
                windowButton("All Sessions", rows: agents, older: model.older?.sessions ?? 0, key: nil, all: true)
            }
            Section("Mac windows · recent sessions") {
                ForEach(catalog, id: \.0) { key, window in
                    windowButton(window.name, rows: members(key), older: window.older, key: key)
                }
                if !unassigned.isEmpty {
                    windowButton("Unassigned", rows: unassigned, older: 0, key: Scope(mac: "", id: ""))
                }
            }
        } else if hasWindows {
            Section {
                HStack {
                    Button { choose(nil) } label: { Label("Windows", systemImage: "chevron.left") }
                    Spacer()
                    if scope != nil { Button("All Sessions") { choose(nil, all: true) } }
                }.buttonStyle(.borderless)
            }
        }
    }

    private func count(_ f: ListFilter) -> Int { mine.filter { matches($0, f) }.count }

    private func matches(_ s: RemoteSession, _ f: ListFilter) -> Bool {
        switch f {
        case .all: return true
        case .needs: return s.wantsYou
        case .active: return !s.exited && ["active", "needsYou", "pinned", nil].contains(s.group)
        case .exited: return s.exited
        }
    }

    /// With no filter the old exited rows (over a day, not pinned) are hidden and counted, as on the Mac.
    private var shown: [RemoteSession] {
        mine.filter { matches($0, filter) && (filter != .all || !($0.old ?? false)) }
    }
    private var olderCount: Int {
        guard filter == .all else { return 0 }
        if hasWindows, let scope {
            if let selected { return selected.older }
            if scope.id.isEmpty, let total = model.older?.sessions {
                return max(0, total - catalog.reduce(0) { $0 + $1.1.older })
            }
            return mine.filter { $0.old == true }.count
        }
        if let o = model.older { return kind == .terminals ? o.terminals : o.sessions }
        return mine.filter { $0.old ?? false }.count
    }

    /// LAB-2658: an alert or the Live Activity asked for a session: the tab that owns it opens it.
    private func openRequested() {
        guard let id = model.openSessionId, let s = model.sessions.first(where: { $0.id == id }), s.shell == (kind == .terminals) else { return }
        model.openSessionId = nil
        path = [s]
    }

    /// ONR-40: a sub-session (e.g. an adversarial review round) sits under its parent when the parent is listed too.
    private var sections: [(String, [RemoteSession])] { Self.sections(Self.topLevel(shown)) }
    private func kids(of s: RemoteSession) -> [RemoteSession] { Self.kids(of: s, in: shown) }
    private func isOpen(_ id: String) -> Bool { Self.isOpen(id, openFamilies) }
    private func toggle(_ id: String) { withAnimation(.snappy) { openFamilies = Self.toggled(id, openFamilies) } }

    // ONR-40 · shared with the iPad's sessions column (PadSessions.swift); the open set is one @AppStorage key.
    /// The rows that are not nested: no parent, or a parent that is not in this list.
    static func topLevel(_ rows: [RemoteSession]) -> [RemoteSession] {
        let ids = Set(rows.map { [$0.mac ?? "", $0.id] })
        return rows.filter { $0.parent == nil || !ids.contains([$0.mac ?? "", $0.parent!]) }
    }
    /// The sessions `s` started, oldest first (R1, R2, R3).
    static func kids(of s: RemoteSession, in rows: [RemoteSession]) -> [RemoteSession] {
        rows.filter { $0.mac == s.mac && $0.parent == s.id }.sorted { ($0.created ?? 0) < ($1.created ?? 0) }
    }
    static func isOpen(_ id: String, _ stored: String) -> Bool { stored.split(separator: ",").contains(Substring(id)) }
    static func toggled(_ id: String, _ stored: String) -> String {
        var set = Set(stored.split(separator: ",").map(String.init))
        if set.contains(id) { set.remove(id) } else { set.insert(id) }
        return set.sorted().joined(separator: ",")
    }

    @ViewBuilder private func row(_ s: RemoteSession, child: Bool = false, last: Bool = false) -> some View {
        let content = HStack(spacing: 0) {
            if child {   // ONR-52: VoiceOver (and the simulator battery) hear that the row is nested
                TreeElbow(last: last, color: look.text3).accessibilityElement().accessibilityLabel("Nested under its primary")
            }
            SessionRow(session: s, compact: child)
        }
        if s.openable {
            NavigationLink(value: s) { content }
                .swipeActions { Button("Close", role: .destructive) { closing = s } }
                .listRowBackground(look.surface)
                .listRowSeparatorTint(look.border)
        } else {
            content.listRowBackground(look.surface).listRowSeparatorTint(look.border)
        }
    }

    /// The Mac's groups for a list of rows (shared with the iPad's sessions column, LAB-ONEROOF-IPAD).
    static func sections(_ rows: [RemoteSession]) -> [(String, [RemoteSession])] {
        guard rows.contains(where: { $0.group != nil }) else {   // a 0.3 bridge: the old grouping
            let live = rows.filter { !$0.exited }
            return [("Needs you", live.filter(\.wantsYou)),
                    ("Working", live.filter { !$0.wantsYou && $0.status == "working" }),
                    ("Idle", live.filter { !$0.wantsYou && $0.status != "working" }),
                    ("Ended", rows.filter(\.exited))].filter { !$0.1.isEmpty }
        }
        func g(_ name: String) -> [RemoteSession] { rows.filter { $0.group == name } }
        let active = g("active")
        let tiers = [("now", "Now"), ("parked", "Parked"), ("shipped", "Shipped")].map { t in (t.1, active.filter { (t.0 == "now" ? !["parked", "shipped"].contains($0.tier ?? "") : $0.tier == t.0) }) }
        let present = tiers.filter { !$0.1.isEmpty }
        var out: [(String, [RemoteSession])] = [("Needs you", g("needsYou")), ("Pinned", g("pinned"))]
        if present.count >= 2 {
            out += present.map { ("Active · \($0.0) · \($0.1.count)", $0.1) }
        } else {
            out.append(("Active · \(active.count)", active))
        }
        out += [("Next", g("next")), ("Planned", g("planned")), ("Exited", g("exited")), ("Do not use", g("dnu"))]
        let known = ["needsYou", "pinned", "active", "next", "planned", "exited", "dnu"]
        out.append(("Other", rows.filter { !known.contains($0.group ?? "") }))
        return out.filter { !$0.1.isEmpty }
    }

    private func family(_ s: RemoteSession, child: Bool = false, last: Bool = false) -> AnyView {
        let children = kids(of: s)
        let key = (s.mac ?? "") + ":" + s.id
        return AnyView(Group {
            row(s, child: child, last: last)
            if !children.isEmpty {
                FamilyStrip(children: children, open: isOpen(key)) { toggle(key) }
                    .listRowBackground(look.surface)
                if isOpen(key) {
                    ForEach(AgentGroupKind.allCases, id: \.self) { group in
                        let members = children.filter { $0.familyKind == group }
                        if !members.isEmpty {
                            Text("\(group.title) · \(members.count)").font(.caption.bold()).foregroundStyle(look.text3)
                            ForEach(members) { c in
                                family(c, child: true, last: c.id == members.last?.id)
                            }
                        }
                    }
                }
            }
        })
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if query.isEmpty { windowPicker }
                if !landing { Section {
                    chips.listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
                        .listRowBackground(Color.clear)
                } }
                if model.pairings.contains(where: \.isDemo) {   // LAB-2745
                    Section {
                        Button {
                            model.unpair(DemoMac.pairing.name)
                        } label: {
                            Label("You're looking at a demo Mac. Pair your own Mac", systemImage: "info.circle")
                        }
                    }
                }
                if let error = model.error {
                    Section {
                        Label(error, systemImage: "wifi.exclamationmark").foregroundStyle(.orange).font(.callout)
                    }
                } else if model.reconnecting {   // LAB-2801: the last list stays; a quiet note instead of an empty screen
                    Section {
                        Label("Reconnecting… showing the last list", systemImage: "arrow.triangle.2.circlepath")
                            .foregroundStyle(.secondary).font(.footnote)
                    }
                }
                if !model.relayMacs.isEmpty {   // LAB-2807: away from home, through the relay (sealed end to end)
                    Section {
                        Label(model.multiMac ? "Via relay: \(model.relayMacs.sorted().joined(separator: ", "))" : "Via relay, sealed end to end",
                              systemImage: "lock.icloud")
                            .foregroundStyle(.secondary).font(.footnote)
                    }
                }
                if !landing && query.isEmpty && model.loaded && shown.isEmpty && model.error == nil {
                    ContentUnavailableView(kind == .terminals ? "No terminals" : "No sessions",
                                           systemImage: kind == .terminals ? "apple.terminal" : "rectangle.stack",
                                           description: Text(filter == .all ? "Start one with +." : "None in \(filter.rawValue)."))
                }
                if let results, !query.isEmpty {
                    Section {
                        if results.isEmpty { Text("Nothing matches “\(query)”.").foregroundStyle(.secondary) }
                        ForEach(results.filter { $0.0.shell == (kind == .terminals) }, id: \.0.id) { s, hit in
                            Group {
                                if s.openable { NavigationLink(value: s) { SessionRow(session: s, hit: hit) } } else { SessionRow(session: s, hit: hit) }
                            }
                        }
                    } header: { Text("SEARCH · ALL SESSIONS, INCLUDING OLDER").font(.caption.weight(.semibold)) }
                }
                ForEach(query.isEmpty && !landing ? sections : [], id: \.0) { title, items in
                    Section {
                        ForEach(items) { s in
                            family(s)
                        }
                    } header: {
                        Text(title.uppercased()).font(.caption.weight(.bold)).foregroundStyle(look.text2)   // LAB-2785
                    }
                }
                if !landing && query.isEmpty && olderCount > 0 {
                    Section {
                        Button("\(olderCount) older sessions → Exited") { filter = .exited }
                            .font(.callout)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)           // LAB-2686: the look's window colour behind the list
            .background(look.window.ignoresSafeArea())
            .searchable(text: $query, prompt: kind == .terminals ? "Search terminals" : "Search sessions, captions, output")
            .task(id: query) {
                // LAB-2664: the Mac searches names, projects, stickers, captions and live screens; 300 ms after typing.
                let q = query.trimmingCharacters(in: .whitespaces)
                guard q.count >= 2 else { results = nil; return }
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                var all: [(RemoteSession, SearchHit?)] = []
                for c in model.allClients {
                    if let r = try? await c.search(q) {
                        // ONR-69 review R2: loop rounds stay out of search too (older bridges still return them).
                        all += r.filter { !$0.0.isLoopRound }.map { var s = $0.0; s.mac = c.pairing.name; return (s, $0.1) }
                    }
                }
                if !Task.isCancelled { results = all }
            }
            .onChange(of: model.windows) {
                if let scope, !scope.id.isEmpty, selected == nil { choose(nil) }
            }
            .onChange(of: model.openSessionId) { openRequested() }
            .onAppear { openRequested() }
            .onChange(of: filter) { model.includeOlder = filter == .exited; Task { await model.refresh() } }
            .refreshable { await model.refresh() }
            .navigationDestination(for: RemoteSession.self) { s in SessionView(session: s) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSettings = true } label: { RoofMark(height: 22) }
                }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text(kind == .terminals ? "Terminals" : landing ? "Windows" : selected?.name ?? (scope?.id == "" ? "Unassigned" : "All Sessions")).font(.headline)
                        Text(model.multiMac ? "\(model.pairings.count) Macs" : model.pairing?.name ?? "").font(.caption).foregroundStyle(look.text2)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showNew = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel(kind == .terminals ? "New terminal" : "New session")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showNew) {
                NewSessionView(terminal: kind == .terminals) { started in
                    showNew = false
                    Task { await model.refresh() }
                    path.append(started)
                }
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .confirmationDialog("Close \(closing?.displayName ?? "")?", isPresented: Binding(get: { closing != nil }, set: { if !$0 { closing = nil } }),
                                titleVisibility: .visible) {
                Button("Close session", role: .destructive) {
                    if let s = closing, let c = model.client(for: s) {
                        Task { try? await c.close(s.id); await model.refresh() }
                    }
                    closing = nil
                }
            } message: { Text("This ends the session on your Mac.") }
            .task {
                // Tests and the simulator: `-OneRoofOpen <session id>` opens that session once.
                while !Task.isCancelled {
                    if let open = UserDefaults.standard.string(forKey: "OneRoofOpen"), path.isEmpty,
                       let s = model.sessions.first(where: { $0.id == open }) {   // either tab (a shell too)
                        UserDefaults.standard.removeObject(forKey: "OneRoofOpen")
                        path.append(s)
                    }
                    try? await Task.sleep(for: .seconds(1))
                }
            }
        }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(ListFilter.allCases, id: \.self) { f in
                    let n = count(f)
                    Button { filter = f } label: {
                        Text("\(f.rawValue) \(n)")
                            .font(.subheadline.weight(filter == f ? .bold : .medium))
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(Capsule().fill(filter == f ? look.accent : look.chip))   // LAB-2785
                            .foregroundStyle(filter == f ? look.accentInk : look.text)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

extension Color {
    /// "#RRGGBB" from the bridge.
    init(hex: String) {
        let h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let v = UInt64(h, radix: 16) ?? 0x8E8E93
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

/// The seat square (C1, C2, CX, AG, >_) with the status dot on its corner, as on the Mac.
struct SeatBadgeView: View {
    let badge: SeatBadge
    var dot: Color? = nil
    var size: CGFloat = 30
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.24)
            .fill(Color(hex: badge.fill))
            .frame(width: size, height: size)
            .overlay(Text(badge.mono).font(.system(size: size * 0.4, weight: .bold, design: .rounded)).foregroundStyle(Color(hex: badge.ink)))
            .overlay(alignment: .bottomTrailing) {
                if let dot {
                    Circle().fill(dot).frame(width: size * 0.34, height: size * 0.34)
                        .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 2))
                        .offset(x: 3, y: 3)
                }
            }
    }
}

struct StatusDot: View {
    let session: RemoteSession
    static func color(_ session: RemoteSession) -> Color {
        if session.exited { return .gray }
        if session.wantsYou { return .orange }
        switch session.status {
        case "working": return .blue
        case "done": return .green
        default: return .gray
        }
    }
    var body: some View { Circle().fill(StatusDot.color(session)).frame(width: 9, height: 9) }
}

struct StickerChip: View {
    let sticker: Sticker
    var body: some View {
        Text(sticker.label).font(.caption2.weight(.bold))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill(Color(hex: sticker.fill)))
            .foregroundStyle(Color(hex: sticker.ink))
    }
}

struct SessionRow: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue   // LAB-2785: re-draw when the look changes
    private var look: Look { Look(stored: lookName) }
    let session: RemoteSession
    var hit: SearchHit? = nil
    var compact = false   // ONR-40: a sub-session under its parent: smaller seat, no stickers
    private var needs: Bool { session.wantsYou || (session.caption ?? "").hasPrefix("Needs you") }
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if let b = session.badge {
                SeatBadgeView(badge: b, dot: StatusDot.color(session), size: compact ? 24 : 30)
            } else {
                StatusDot(session: session).padding(.top, 6)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(session.displayName).font(.body.weight(.semibold)).foregroundStyle(look.text).lineLimit(1)
                    if let s = session.sourceLabel {   // LAB-2775
                        Text(s).font(.caption2.weight(.semibold)).foregroundStyle(look.text2)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(look.chip, in: RoundedRectangle(cornerRadius: 4))
                            .lineLimit(1).fixedSize()
                    }
                }
                if session.reviewer == true || reviewLoopText != nil {   // ONR-73 (G-01): own line, as the Mac's option D
                    HStack(spacing: 6) {
                        if session.reviewer == true {
                            Text((session.roleTitle ?? "Reviewer").uppercased()).font(.caption2.weight(.heavy)).foregroundStyle(.purple)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Color.purple.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                                .lineLimit(1).fixedSize()
                            if let r = session.review, r.state != "idle" {
                                Text(r.text).font(.caption2.weight(.bold)).foregroundStyle(ReviewBadgeColor.of(r.state)).lineLimit(1)
                            }
                        }
                        if let t = reviewLoopText {
                            Text(t).font(.caption2.weight(.bold))
                                .foregroundStyle(session.reviewLoop?.phase == "needsDecision" ? look.alert : .purple).lineLimit(1)
                        }
                    }
                }
                Text(caption).font(.subheadline).foregroundStyle(needs ? look.alert : look.text2).lineLimit(2)
                if let hit {
                    Text("\(hit.where): \(hit.snippet)").font(.caption2).foregroundStyle(.teal).lineLimit(2)
                }
                if !compact && (!(session.tags ?? []).isEmpty || !(session.workstream ?? "").isEmpty) {
                    HStack(spacing: 4) {
                        ForEach(session.tags ?? [], id: \.self) { StickerChip(sticker: $0) }
                        if let w = session.workstream, !w.isEmpty {
                            Text(w).font(.caption.monospaced().weight(.medium)).foregroundStyle(look.accent)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(look.accent, lineWidth: 1))
                                .lineLimit(1)
                        }
                    }
                }
                Text(meta).font(.caption.monospaced()).foregroundStyle(look.text3).lineLimit(1).truncationMode(.middle)
            }
        }
        .padding(.vertical, 2)
        .opacity(session.tier == "parked" && session.group == "active" ? 0.72 : 1)
    }
    /// ONR-73 · the parent's review loop while it runs (never on an exited session: a stale phase says nothing).
    private var reviewLoopText: String? {
        guard !session.exited, let l = session.reviewLoop else { return nil }
        switch l.phase {
        case "reviewing": return "ON HOLD · REVIEW R\(l.round)"
        case "fixing": return "FIXING R\(l.round)"
        case "needsDecision": return "REVIEW: DECIDE"
        default: return nil
        }
    }
    private var caption: String {
        if let c = session.caption, !c.isEmpty { return c }
        if session.exited { return "Exited" }
        if session.wantsYou { return session.question.isEmpty ? "Needs you" : "Needs you · \(session.question)" }
        return session.status == "unknown" ? "Ready" : session.status.capitalized
    }
    private var meta: String {
        var seat = session.seat ?? session.agentName
        if let m = session.model, !m.isEmpty, session.agent != "claude" || !compact { seat += " · " + m }   // ONR-73 G-13
        let place = session.place ?? session.cwd
        let base = place.isEmpty ? seat : "\(seat) · \(place)"
        return model.multiMac ? "\(session.mac ?? "Mac") · \(base)" : base   // LAB-2667
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var hellos: [String: Hello] = [:]
    @State private var vias: [String: String] = [:]
    @State private var error: String?
    @State private var pairing = false

    var body: some View {
        NavigationStack {
            Form {
                // LAB-2667: every paired Mac; pair another with its QR code.
                ForEach(model.pairings, id: \.name) { p in
                    Section(model.multiMac ? p.name : "Mac") {
                        let h = hellos[p.name]
                        LabeledContent("Name", value: h?.name ?? p.name)
                        LabeledContent("One Roof", value: h?.roofd ?? "—")
                        LabeledContent("Bridge", value: h?.bridge ?? "—")
                        if let via = vias[p.name] { LabeledContent("Connected", value: via) }   // LAB-2807: …or "Relay (…)"
                        if p.usesKeys, let r = p.relay { LabeledContent("Relay", value: r) }
                        ForEach(p.hosts, id: \.self) { host in
                            Text(host).font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                        SecurityRows(pairing: p, hello: h)   // LAB-2776/2777/2778: keys, paired iPhones, activity
                        if let e = model.macErrors[p.name] { Text(e).foregroundStyle(.orange).font(.caption) }
                        Button(model.multiMac ? "Unpair \(p.name)" : "Unpair this \(thisDevice)", role: .destructive) {
                            model.unpair(p.name)
                            if model.pairings.isEmpty { dismiss() }
                        }
                    }
                }
                Section {
                    Button { pairing = true } label: { Label("Pair another Mac", systemImage: "plus.circle") }
                } footer: { Text("On the other Mac: install the helper (gaurav8936.github.io/oneroof/iphone), run roof-phone pair, then scan its code with the Camera.") }
                Section("Look") { LookPicker() }   // LAB-2686
                TurnBarSetting()   // ONR-71
                if Push.available {
                    AlertsSection()
                    FilesSettingsSection()   // LAB-2829
                } else {   // LAB-2790
                    Section("Alerts") {
                        Text("Alerts when a session needs you are coming in a later version. Until then, the list shows who needs you.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                if let error { Text(error).foregroundStyle(.orange).font(.caption) }
                if let m = model.pairMessage { Text(m).foregroundStyle(.orange).font(.caption) }   // LAB-2776
                Section {
                    Text("One Roof for \(thisDevice) \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(isPresented: $pairing) { NavigationStack { PairView(adding: true) } }
            .task {
                for c in model.allClients {
                    if let h = try? await c.hello() { hellos[c.pairing.name] = h }
                    vias[c.pairing.name] = c.connectedVia
                }
            }
        }
    }
}


// ── ONR-40 · sessions a session started (adversarial review rounds), nested under it ─────────────────────────────

/// The collapsed line under a parent: "↳ 3 review rounds  R1 ● ─ R2 ● ─ R3 ●  ⌄", one pill per sub-session in the order
/// they started, coloured by its verdict or state. Tap to expand or collapse.
struct FamilyStrip: View {
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    private var look: Look { Look(stored: lookName) }
    let children: [RemoteSession]
    let open: Bool
    let toggle: () -> Void

    private var reviews: Bool { children.allSatisfy { $0.displayName.hasPrefix("Review") } }
    /// ONR-73 · the Mac's "▾ N reviewers" pill (ReviewHold.pillLabel): reviewers it shows, and how many came back with
    /// findings while the tree is folded.
    private var reviewers: Bool { !children.isEmpty && children.allSatisfy { $0.reviewer == true } }
    private var label: String {
        let n = children.count
        if reviewers {
            let k = children.filter { $0.review?.state == "findings" }.count
            return "\(n) companion\(n == 1 ? "" : "s")" + (!open && k > 0 ? " · \(k) with findings" : "")
        }
        if reviews { return n == 1 ? "1 review round" : "\(n) review rounds" }
        // ONR-157: helpers and subagents (and companions mixed in) by group, as the Mac's tree heads them
        var counts: [AgentGroupKind: Int] = [:]
        for c in children { counts[c.familyKind, default: 0] += 1 }
        return AgentGroupKind.summary(counts)
    }
    private var waiting: Int { children.filter(\.wantsYou).count }

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.turn.down.right").font(.caption.weight(.semibold)).foregroundStyle(look.text3)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(label).font(.caption.weight(.semibold)).foregroundStyle(look.text2)
                        if waiting > 0 {
                            Text("\(waiting) need\(waiting == 1 ? "s" : "") you").font(.caption.weight(.semibold)).foregroundStyle(look.alert)
                        }
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 0) {
                            ForEach(Array(children.enumerated()), id: \.element.id) { i, c in
                                if i > 0 { Rectangle().fill(look.border).frame(width: 10, height: 1.5) }
                                FamilyPill(session: c)
                            }
                        }
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundStyle(look.text3)
                    .rotationEffect(.degrees(open ? 180 : 0))
            }
            .padding(.leading, 12).padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label), \(open ? "expanded" : "collapsed")")
        .accessibilityHint(open ? "Collapse" : "Expand")
    }
}

/// One sub-session in the strip: its round ("R2") or seat, and a dot for how it ended or what it is doing.
struct FamilyPill: View {
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    private var look: Look { Look(stored: lookName) }
    let session: RemoteSession

    static func short(_ s: RemoteSession) -> String {
        if let m = s.displayName.firstMatch(of: /^Review R(\d+)/) { return "R\(m.1)" }
        return s.badge?.mono ?? String(s.displayName.prefix(3))
    }
    /// Verdict first (PASS green, FINDINGS orange), then needs-you red, working blue, else the usual dot.
    static func tone(_ s: RemoteSession, look: Look) -> Color {
        if let r = s.review, r.state != "idle" { return ReviewBadgeColor.of(r.state) }   // ONR-73: the verdict file's state first
        let c = (s.caption ?? "").uppercased()
        if c.contains("VERDICT: PASS") || c.contains("VERDICT: CLEAN") { return .green }
        if c.contains("VERDICT: FINDINGS") || c.contains("VERDICT: FAIL") { return .orange }
        if s.wantsYou { return look.alert }
        if s.status == "working" { return .blue }
        return StatusDot.color(s)
    }

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(Self.tone(session, look: look)).frame(width: 7, height: 7)
            Text(Self.short(session)).font(.caption2.monospaced().weight(.bold)).foregroundStyle(look.text)
        }
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(Capsule().fill(look.chip))
    }
}

/// The tree line on the left of an expanded sub-session: a vertical rule that elbows into the row (└ for the last).
struct TreeElbow: View {
    let last: Bool
    let color: Color
    var body: some View {
        GeometryReader { g in
            Path { p in
                let x: CGFloat = 10, mid = g.size.height / 2
                p.move(to: CGPoint(x: x, y: -6))
                p.addLine(to: CGPoint(x: x, y: last ? mid : g.size.height + 6))
                p.move(to: CGPoint(x: x, y: mid))
                p.addLine(to: CGPoint(x: 20, y: mid))
            }
            .stroke(color.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        }
        .frame(width: 26)
    }
}

/// ONR-71 (owner 12-15): the turn bar on the right of a session is optional and off by default; off, a swipe simply
/// scrolls the terminal and Back to bottom brings it home.
struct TurnBarSetting: View {
    @AppStorage("showTurnRail") private var showRail = false
    var body: some View {
        Section {
            Toggle("Turn bar", isOn: $showRail)
        } footer: {
            Text(showRail ? "A bar on the right of a session marks each turn: drag it to preview, rest on one and let go to read it; a pull at the top of a full-screen agent opens its history."
                          : "Off: a swipe simply scrolls the session, and Back to bottom returns to the newest line.")
        }
    }
}



enum ReviewBadgeColor {
    static func of(_ state: String) -> Color {
        switch state {
        case "pass": return .green
        case "findings": return .orange
        case "working": return .blue
        default: return .gray
        }
    }
}
