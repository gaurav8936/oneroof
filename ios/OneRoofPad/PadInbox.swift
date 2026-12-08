import SwiftUI

// LAB-2857 · Inbox on iPad: every session that waits for you, on every paired Mac, like the Mac's Inbox (needsYou):
// the waiting list on the left, the picked one on the right with its question (one tap per option, Face ID for a
// risky yes: the iPhone's QuestionCard) above its live session. LAB-2869 (v2): the Mac's other tabs, Loops (loop
// outcomes waiting for a decision) and Decided (the last week's decisions), from the loops ledger (bridge 0.11.0).
// Deciding a loop outcome stays on the Mac for now (its harvest step runs there).

/// The sessions waiting on you, on every paired Mac (rows with needsYou).
private func waitingSessions(_ model: AppModel) -> [RemoteSession] { model.sessions.filter { $0.wantsYou && !$0.exited } }

enum InboxTab: String, CaseIterable { case sessions = "Sessions", loops = "Loops", decided = "Decided" }

/// The loop items and decisions, shared by the list and the detail columns.
@Observable
final class InboxLoops {
    var items: [LoopItem] = []
    var decided: [LoopItem] = []
    var error: String?
    var loaded = false

    @MainActor
    func load(_ client: BridgeClient?) async {
        guard let client else { return }
        do {
            items = try await client.loopItems().items
            decided = try await client.decided().items
            error = nil
        } catch { self.error = DeskError.explain(error) }
        loaded = true
    }
}

/// The middle column: who waits for you and what they ask.
struct PadInboxList: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @AppStorage("padInboxTab") private var tab: InboxTab = .sessions
    @Binding var selected: String?
    let loops: InboxLoops
    private var look: Look { Look(stored: lookName) }
    private var waiting: [RemoteSession] { waitingSessions(model) }

    var body: some View {
        List(selection: $selected) {
            Section {
                Picker("Inbox", selection: $tab) {
                    Text("Sessions \(waiting.count)").tag(InboxTab.sessions)
                    Text("Loops \(loops.items.count)").tag(InboxTab.loops)
                    Text("Decided").tag(InboxTab.decided)
                }
                .pickerStyle(.segmented)
            }
            .listRowBackground(Color.clear)
            if let e = loops.error, tab != .sessions { Label(e, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.callout) }
            switch tab {
            case .sessions: sessionsSection
            case .loops: loopSection(loops.items, title: "LOOP OUTCOMES TO DECIDE", empty: "No loop outcome waits for a decision.", prefix: "loop:")
            case .decided: loopSection(loops.decided, title: "DECIDED · LAST 7 DAYS", empty: "Nothing decided this week.", prefix: "dec:")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(look.window)
        .refreshable { await model.refresh(); await loops.load(model.client) }
        .navigationTitle("Inbox \(waiting.count + loops.items.count)")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loops.load(model.client) }
        .onAppear { if selected == nil { selectFirst() } }
        .onChange(of: tab) { selectFirst() }
        .onChange(of: loops.loaded) { if selected == nil { selectFirst() } }
        .onChange(of: waiting.map(\.id)) {
            if tab == .sessions, let s = selected, !waiting.contains(where: { $0.id == s }) { selected = waiting.first?.id }
        }
    }

    private func selectFirst() {
        switch tab {
        case .sessions: selected = waiting.first?.id
        case .loops: selected = loops.items.first.map { "loop:\($0.id)" }
        case .decided: selected = loops.decided.first.map { "dec:\($0.id)" }
        }
    }

    @ViewBuilder private var sessionsSection: some View {
        Section {
            if waiting.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Nothing waits for you", systemImage: "checkmark.circle").font(.headline)
                    Text("When an agent asks a question, wants a permission or finishes a turn, it shows here.")
                        .font(.callout).foregroundStyle(look.text2)
                }
                .padding(.vertical, 6)
            }
            ForEach(waiting) { s in
                InboxRow(session: s).tag(s.id)
                    .listRowBackground(selected == s.id ? look.accent.opacity(0.22) : look.surface)
            }
        } header: {
            Text("WAITING ON YOU · \(waiting.count)").font(.caption.weight(.bold)).foregroundStyle(look.text2)
        }
    }

    @ViewBuilder private func loopSection(_ items: [LoopItem], title: String, empty: String, prefix: String) -> some View {
        Section {
            if loops.loaded && items.isEmpty { Text(empty).foregroundStyle(look.text3) }
            ForEach(items) { i in
                LoopItemRow(item: i).tag(prefix + String(i.id))
                    .listRowBackground(selected == prefix + String(i.id) ? look.accent.opacity(0.22) : look.surface)
            }
        } header: {
            Text("\(title) · \(items.count)").font(.caption.weight(.bold)).foregroundStyle(look.text2)
        }
    }
}

struct LoopItemRow: View {
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    private var look: Look { Look(stored: lookName) }
    let item: LoopItem
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(item.loop).font(.caption2.monospaced().weight(.bold)).foregroundStyle(look.accent).lineLimit(1)
                Spacer()
                Text(item.status?.uppercased() ?? item.kind.uppercased()).font(.caption2.weight(.bold))
                    .foregroundStyle(item.status == "approved" || item.status == "applied" || item.status == "merged" ? .green
                                     : item.status == "rejected" ? look.alert : .orange)
            }
            Text(item.title).font(.callout.weight(.semibold)).foregroundStyle(look.text).lineLimit(3)
            Text(Self.when(item.at ?? item.created)).font(.caption2).foregroundStyle(look.text3)
        }
        .padding(.vertical, 2)
    }

    static func when(_ iso: String?) -> String {
        guard let iso else { return "" }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime, .withDashSeparatorInDate]
        guard let d = f.date(from: String(iso.prefix(19)) + "Z") ?? ISO8601DateFormatter().date(from: iso) else { return iso }
        return d.formatted(.relative(presentation: .named))
    }
}

/// The right column: the picked session's question above its screen, or a loop item's report.
struct PadInboxDetail: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    let id: String?
    let loops: InboxLoops
    private var look: Look { Look(stored: lookName) }
    private var current: RemoteSession? { id.flatMap { id in waitingSessions(model).first { $0.id == id } } }
    private var loopItem: LoopItem? {
        guard let id else { return nil }
        if id.hasPrefix("loop:") { return loops.items.first { "loop:\($0.id)" == id } }
        if id.hasPrefix("dec:") { return loops.decided.first { "dec:\($0.id)" == id } }
        return nil
    }

    var body: some View {
        if let s = current {
            VStack(spacing: 0) {
                QuestionCard(session: s)
                    .padding(12)
                    .background(look.terminalBG)
                NavigationStack { SessionView(session: s) }
                    .id(s.id)
            }
        } else if let i = loopItem {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(i.loop).font(.callout.monospaced().weight(.bold)).foregroundStyle(look.accent)
                    Text(i.title).font(.title2.weight(.bold)).foregroundStyle(look.text)
                    HStack(spacing: 10) {
                        StatusChip(text: (i.status ?? "staged").capitalized, type: nil)
                        Text(i.kind).font(.caption.monospaced()).foregroundStyle(look.text2)
                        Text(LoopItemRow.when(i.at ?? i.created)).font(.caption).foregroundStyle(look.text2)
                        if let by = i.by { Text("by \(by)").font(.caption).foregroundStyle(look.text2) }
                    }
                    if let l = i.link, let u = URL(string: l), u.scheme?.hasPrefix("http") == true {
                        Link("Open \(i.kind)", destination: u)
                    } else if let l = i.link, !l.isEmpty {
                        Text(l).font(.caption.monospaced()).foregroundStyle(look.text2).textSelection(.enabled)
                    }
                    if let d = i.detail, !d.isEmpty {
                        Text(d).font(.system(.callout, design: .monospaced)).foregroundStyle(look.text)
                            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 10).fill(look.surface))
                            .textSelection(.enabled)
                    }
                    if i.status == nil {
                        Label("Approve or reject on the Mac (Loops › Needs you, or the loop-review skill); deciding from the iPad comes with the Loops place (v3).",
                              systemImage: "desktopcomputer").font(.footnote).foregroundStyle(look.text3)
                    }
                }
                .padding(24)
                .frame(maxWidth: 900, alignment: .leading)
            }
            .background(look.window)
        } else {
            ContentUnavailableView("Inbox zero", systemImage: "tray",
                                   description: Text("Every session on your Macs is working or done."))
                .background(look.window)
        }
    }
}

/// A waiting session: who, what it asks, how long.
struct InboxRow: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    private var look: Look { Look(stored: lookName) }
    let session: RemoteSession

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if let b = session.badge { SeatBadgeView(badge: b, dot: StatusDot.color(session)) } else { StatusDot(session: session).padding(.top, 6) }
            VStack(alignment: .leading, spacing: 3) {
                Text(kindLabel).font(.caption2.monospaced().weight(.bold)).foregroundStyle(look.alert)
                Text(session.displayName).font(.body.weight(.semibold)).foregroundStyle(look.text).lineLimit(1)
                Text(ask).font(.subheadline).foregroundStyle(look.text2).lineLimit(3)
                Text(meta).font(.caption.monospaced()).foregroundStyle(look.text3).lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }

    private var kindLabel: String {
        if !session.question.isEmpty { return "QUESTION" }
        if session.status == "blocked" { return "PERMISSION" }
        return "FINISHED · WAITING FOR YOU"
    }
    private var ask: String {
        if !session.question.isEmpty { return session.question }
        return session.caption.flatMap { $0.isEmpty ? nil : $0 } ?? "Waiting for your next message"
    }
    private var meta: String {
        let seat = session.seat ?? session.agentName
        return model.multiMac ? "\(session.mac ?? "Mac") · \(seat)" : seat
    }
}
