import SwiftUI

/// Which tab a list serves (LAB-2515): agent sessions, or plain terminals.
enum ListKind: String { case sessions, terminals }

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

    private var mine: [RemoteSession] { model.sessions.filter { ($0.shell) == (kind == .terminals) } }

    private func count(_ f: ListFilter) -> Int { mine.filter { matches($0, f) }.count }

    private func matches(_ s: RemoteSession, _ f: ListFilter) -> Bool {
        switch f {
        case .all: return true
        case .needs: return s.needsYou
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
        if let o = model.older { return kind == .terminals ? o.terminals : o.sessions }
        return mine.filter { $0.old ?? false }.count
    }

    private var sections: [(String, [RemoteSession])] {
        let rows = shown
        guard rows.contains(where: { $0.group != nil }) else {   // a 0.3 bridge: the old grouping
            let live = rows.filter { !$0.exited }
            return [("Needs you", live.filter(\.needsYou)),
                    ("Working", live.filter { !$0.needsYou && $0.status == "working" }),
                    ("Idle", live.filter { !$0.needsYou && $0.status != "working" }),
                    ("Ended", rows.filter(\.exited))].filter { !$0.1.isEmpty }
        }
        func g(_ name: String) -> [RemoteSession] { rows.filter { $0.group == name } }
        let active = g("active")
        let tiers = [("now", "Now"), ("parked", "Parked"), ("shipped", "Shipped")].map { t in (t.1, active.filter { ($0.tier ?? "now") == t.0 }) }
        let present = tiers.filter { !$0.1.isEmpty }
        var out: [(String, [RemoteSession])] = [("Needs you", g("needsYou")), ("Pinned", g("pinned"))]
        if present.count >= 2 {
            out += present.map { ("Active · \($0.0) · \($0.1.count)", $0.1) }
        } else {
            out.append(("Active · \(active.count)", active))
        }
        out += [("Next", g("next")), ("Planned", g("planned")), ("Exited", g("exited")), ("Do not use", g("dnu"))]
        return out.filter { !$0.1.isEmpty }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    chips.listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
                        .listRowBackground(Color.clear)
                }
                if let error = model.error {
                    Section {
                        Label(error, systemImage: "wifi.exclamationmark").foregroundStyle(.orange).font(.callout)
                    }
                }
                if model.loaded && shown.isEmpty && model.error == nil {
                    ContentUnavailableView(kind == .terminals ? "No terminals" : "No sessions",
                                           systemImage: kind == .terminals ? "apple.terminal" : "rectangle.stack",
                                           description: Text(filter == .all ? "Start one with +." : "None in \(filter.rawValue)."))
                }
                ForEach(sections, id: \.0) { title, items in
                    Section {
                        ForEach(items) { s in
                            if s.openable {
                                NavigationLink(value: s) { SessionRow(session: s) }
                                    .swipeActions { Button("Close", role: .destructive) { closing = s } }
                            } else {
                                SessionRow(session: s)
                            }
                        }
                    } header: {
                        Text(title.uppercased()).font(.caption.weight(.semibold))
                    }
                }
                if olderCount > 0 {
                    Section {
                        Button("\(olderCount) older sessions → Exited") { filter = .exited }
                            .font(.callout)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .onChange(of: filter) { model.includeOlder = filter == .exited; Task { await model.refresh() } }
            .refreshable { await model.refresh() }
            .navigationDestination(for: RemoteSession.self) { s in SessionView(session: s) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSettings = true } label: { RoofMark(height: 22) }
                }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text(kind == .terminals ? "Terminals" : "Sessions").font(.headline)
                        Text(model.pairing?.name ?? "").font(.caption2).foregroundStyle(.secondary)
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
                    if let s = closing, let c = model.client {
                        Task { try? await c.close(s.id); await model.refresh() }
                    }
                    closing = nil
                }
            } message: { Text("This ends the session on your Mac.") }
            .task {
                // Tests and the simulator: `-OneRoofOpen <session id>` opens that session once.
                while !Task.isCancelled {
                    if let open = UserDefaults.standard.string(forKey: "OneRoofOpen"), path.isEmpty,
                       let s = mine.first(where: { $0.id == open }) {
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
                            .font(.subheadline.weight(filter == f ? .semibold : .regular))
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(Capsule().fill(filter == f ? Color.accentColor : Color(.secondarySystemFill)))
                            .foregroundStyle(filter == f ? Color.white : Color.primary)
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
        if session.needsYou { return .orange }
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
    let session: RemoteSession
    private var needs: Bool { session.needsYou || (session.caption ?? "").hasPrefix("Needs you") }
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if let b = session.badge {
                SeatBadgeView(badge: b, dot: StatusDot.color(session))
            } else {
                StatusDot(session: session).padding(.top, 6)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(session.displayName).font(.body.weight(.semibold)).lineLimit(1)
                Text(caption).font(.caption).foregroundStyle(needs ? Color.red : .secondary).lineLimit(2)
                if !(session.tags ?? []).isEmpty || !(session.workstream ?? "").isEmpty {
                    HStack(spacing: 4) {
                        ForEach(session.tags ?? [], id: \.self) { StickerChip(sticker: $0) }
                        if let w = session.workstream, !w.isEmpty {
                            Text(w).font(.caption2.monospaced()).foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.accentColor.opacity(0.5)))
                                .lineLimit(1)
                        }
                    }
                }
                Text(meta).font(.caption2.monospaced()).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
            }
        }
        .padding(.vertical, 2)
        .opacity(session.tier == "parked" && session.group == "active" ? 0.72 : 1)
    }
    private var caption: String {
        if let c = session.caption, !c.isEmpty { return c }
        if session.exited { return "Exited" }
        if session.needsYou { return session.question.isEmpty ? "Needs you" : "Needs you · \(session.question)" }
        return session.status == "unknown" ? "Ready" : session.status.capitalized
    }
    private var meta: String {
        let seat = session.seat ?? session.agentName
        let place = session.place ?? session.cwd
        return place.isEmpty ? seat : "\(seat) · \(place)"
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var hello: Hello?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Mac") {
                    LabeledContent("Name", value: hello?.name ?? model.pairing?.name ?? "—")
                    LabeledContent("One Roof", value: hello?.roofd ?? "—")
                    LabeledContent("Bridge", value: hello?.bridge ?? "—")
                    ForEach(model.pairing?.hosts ?? [], id: \.self) { h in
                        Text(h).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    if let error { Text(error).foregroundStyle(.orange).font(.caption) }
                }
                Section {
                    Button("Unpair this iPhone", role: .destructive) { model.unpair(); dismiss() }
                }
                Section {
                    Text("One Roof for iPhone \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task {
                do { hello = try await model.client?.hello() } catch { self.error = error.localizedDescription }
            }
        }
    }
}
