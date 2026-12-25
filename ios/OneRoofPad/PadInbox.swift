import SwiftUI

// LAB-2857 · Inbox on iPad: every session that waits for you, on every paired Mac, like the Mac's Inbox (needsYou):
// the waiting list on the left, the picked one on the right with its question (one tap per option, Face ID for a
// risky yes: the iPhone's QuestionCard) above its live session. LAB-2869 (v2): the Mac's other tabs, Loops (loop
// outcomes waiting for a decision) and Decided (the last week's decisions), from the loops ledger (bridge 0.11.0).
// ONR-94 · DeskPlus supplies priority, history, plans and guarded loop actions.

/// The sessions waiting on you, on every paired Mac (rows with needsYou).
func waitingSessions(_ model: AppModel, _ loops: InboxLoops) -> [RemoteSession] {
    let cards = Dictionary(loops.cards.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    return model.sessions.filter { ($0.wantsYou || cards[$0.id] != nil) && !$0.exited && !$0.isLoopRound }
        .sorted { (cards[$0.id]?.tier ?? 2) < (cards[$1.id]?.tier ?? 2) }
}

enum InboxTab: String, CaseIterable { case sessions = "Sessions", loops = "Loops", decided = "Decided" }

/// The loop items and decisions, shared by the list and the detail columns.
@Observable
final class InboxLoops {
    var items: [LoopItem] = []
    var decided: [LoopItem] = []
    var error: String?
    var loaded = false
    var cards: [DeskCard] = []
    var alerts: [DeskAlert] = []
    var history: [DeskDecision] = []
    var seats: [DeskSeat] = []
    var busy = false

    @MainActor
    func load(_ client: BridgeClient?) async {
        guard let client else { return }
        do {
            let queue = try await client.loopItems()
            items = queue.items
            alerts = queue.alerts ?? []
            let past = try await client.decided(days: 30)
            decided = past.items
            history = past.sessions ?? []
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
    @State private var batch: Set<Int> = []
    private var picked: [LoopItem] { loops.items.filter { batch.contains($0.id) } }
    let loops: InboxLoops
    private var look: Look { Look(stored: lookName) }
    private var waiting: [RemoteSession] { waitingSessions(model, loops) }

    var body: some View {
        List(selection: $selected) {
            Section {
                Picker("Inbox", selection: $tab) {
                    Text("Sessions \(waiting.count + loops.plans.count)").tag(InboxTab.sessions)
                    Text("Loops \(loops.items.count + loops.alerts.count)").tag(InboxTab.loops)
                    Text("Decided").tag(InboxTab.decided)
                }
                .pickerStyle(.segmented)
            }
            .listRowBackground(Color.clear)
            if let e = loops.error, tab != .sessions { Label(e, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.callout) }
            switch tab {
            case .sessions: sessionsSection
            case .loops:
                ForEach(loops.alerts) { a in
                    VStack(alignment: .leading) {
                        DeskTag(kind: a.kind, tier: a.tier, at: a.at)
                        Text(a.title)
                        Text(a.detail).font(.caption)
                    }.tag("alert:" + a.id)
                }
                if !picked.isEmpty { DeskActions(loops: loops, items: picked, batch: true) }
                loopSection(loops.items, title: "LOOP OUTCOMES TO DECIDE", empty: "No loop outcome waits for a decision.", prefix: "loop:")
            case .decided: DeskDecided(loops: loops)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(look.window)
        .refreshable { await model.refresh(); await loops.refreshDesk(model) }
        .navigationTitle("Inbox \(waiting.count + loops.plans.count + loops.items.count + loops.alerts.count)")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loops.refreshDesk(model); if selected == nil { selectFirst() } }
        .onAppear { if selected == nil { selectFirst() } }
        .onChange(of: loops.items.map(\.id)) { ids in
            batch.formIntersection(ids)
            if tab == .loops && loopSelectionGone { selectFirst() }
        }
        .onChange(of: loops.alerts.map(\.id)) { if tab == .loops && loopSelectionGone { selectFirst() } }
        .onChange(of: tab) { selectFirst() }
        .onChange(of: loops.history.map(\.id)) { if tab == .decided && selected == nil { selectFirst() } }
        .onChange(of: loops.loaded) { if selected == nil { selectFirst() } }
        .onChange(of: waiting.map(\.id)) {
            if tab == .sessions, let s = selected, !loops.plans.contains(where: { $0.id == s }), !waiting.contains(where: { $0.id == s }) { selected = waiting.first?.id }
        }
    }

    private var loopSelectionGone: Bool {
        !loops.items.contains { "loop:\($0.id)" == selected } && !loops.alerts.contains { "alert:" + $0.id == selected }
    }

    private func selectFirst() {
        switch tab {
        case .sessions: selected = loops.plans.first?.id ?? waiting.first?.id
        case .loops: selected = loops.alerts.first.map { "alert:" + $0.id } ?? loops.items.first.map { "loop:\($0.id)" }
        case .decided: selected = loops.history.first.map { "answer:" + $0.id } ?? loops.decided.first.map { "dec:\($0.id)" }
        }
    }

    @ViewBuilder private var sessionsSection: some View {
        Section {
            ForEach(loops.plans) { plan in
                VStack(alignment: .leading) {
                    DeskTag(kind: plan.kind, tier: plan.tier, at: plan.at)
                    Text(plan.title)
                }.tag(plan.id)
            }
            if waiting.isEmpty && loops.plans.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Nothing waits for you", systemImage: "checkmark.circle").font(.headline)
                    Text("When an agent asks a question, wants a permission or finishes a turn, it shows here.")
                        .font(.callout).foregroundStyle(look.text2)
                }
                .padding(.vertical, 6)
            }
            ForEach(waiting) { s in
                InboxRow(session: s, card: loops.cards.first { $0.id == s.id }).tag(s.id)
                    .listRowBackground(selected == s.id ? look.accent.opacity(0.22) : look.surface)
            }
        } header: {
            Text("WAITING ON YOU · \(waiting.count + loops.plans.count)").font(.caption.weight(.bold)).foregroundStyle(look.text2)
        }
    }

    @ViewBuilder private func loopSection(_ items: [LoopItem], title: String, empty: String, prefix: String) -> some View {
        Section {
            if loops.loaded && items.isEmpty { Text(empty).foregroundStyle(look.text3) }
            ForEach(items) { i in
                HStack {
                    if i.status == nil && !["commit", "pr"].contains(i.kind) {
                        Button {
                            if !batch.insert(i.id).inserted { batch.remove(i.id) }
                        } label: {
                            Image(systemName: batch.contains(i.id) ? "checkmark.circle.fill" : "circle")
                                .frame(width: 32, height: 44)
                        }.buttonStyle(.borderless).accessibilityLabel("Select " + i.title)
                    }
                    LoopItemRow(item: i)
                }.tag(prefix + String(i.id))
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
            if item.status == nil {
                DeskTag(kind: "staged", tier: ["report", "slack"].contains(item.kind) ? 2 : 1, at: nil)
            }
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
    private var current: RemoteSession? { id.flatMap { id in waitingSessions(model, loops).first { $0.id == id } } }
    private var loopItem: LoopItem? {
        guard let id else { return nil }
        if id.hasPrefix("loop:") { return loops.items.first { "loop:\($0.id)" == id } }
        if id.hasPrefix("dec:") { return loops.decided.first { "dec:\($0.id)" == id } }
        return nil
    }

    var body: some View {
        if let plan = loops.plans.first(where: { $0.id == id }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(plan.title).font(.title2.bold())
                    Label("On the Mac · Approve, edit or reject this plan.", systemImage: "desktopcomputer")
                    Text(plan.detail ?? "").font(.body).textSelection(.enabled)
                }.padding()
            }.refreshable { await loops.refreshDesk(model) }
        } else if let alert = loops.alerts.first(where: { "alert:" + $0.id == id }) {
            ScrollView { DeskAlertDetail(alert: alert, loops: loops).id(alert.id) }.refreshable { await loops.refreshDesk(model) }
        } else if let d = loops.history.first(where: { "answer:" + $0.id == id }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(d.session).font(.headline)
                    Text(Date(timeIntervalSince1970: d.at), style: .date)
                    Text(d.title).font(.title2)
                    Text(d.answer).textSelection(.enabled)
                }.padding()
            }.refreshable { await loops.refreshDesk(model) }
        } else if let s = current {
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
                        DeskActions(loops: loops, items: [i], batch: false)
                    }
                }
                .padding(24)
                .frame(maxWidth: 900, alignment: .leading)
            }
            .background(look.window)
            .refreshable { await loops.refreshDesk(model) }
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
    var card: DeskCard?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if let b = session.badge { SeatBadgeView(badge: b, dot: StatusDot.color(session)) } else { StatusDot(session: session).padding(.top, 6) }
            VStack(alignment: .leading, spacing: 3) {
                DeskTag(kind: card?.kind ?? kindLabel, tier: card?.tier ?? (session.status == "blocked" ? 0 : 2),
                        at: card?.at ?? session.active)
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
        if let card, card.kind != "waiting" { return card.title }
        if !session.question.isEmpty { return session.question }
        return session.caption.flatMap { $0.isEmpty ? nil : $0 } ?? "Waiting for your next message"
    }
    private var meta: String {
        let seat = session.seat ?? session.agentName
        return model.multiMac ? "\(session.mac ?? "Mac") · \(seat)" : seat
    }
}
