import SwiftUI

// LAB-2857 · Inbox on iPad: every session that waits for you, on every paired Mac, like the Mac's Inbox (needsYou):
// the waiting list on the left, the picked one on the right with its question (one tap per option, Face ID for a
// risky yes: the iPhone's QuestionCard) above its live session. Built from what the helper already reports
// (needsYou on each row, /question); the Mac's Decided tab and loop items need helper routes (v2).

/// The sessions waiting on you, on every paired Mac (rows with needsYou).
private func waitingSessions(_ model: AppModel) -> [RemoteSession] { model.sessions.filter { $0.wantsYou && !$0.exited } }

/// The middle column: who waits for you and what they ask.
struct PadInboxList: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @Binding var selected: String?
    private var look: Look { Look(stored: lookName) }
    private var waiting: [RemoteSession] { waitingSessions(model) }

    var body: some View {
        List(selection: $selected) {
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
            } footer: {
                Text("Decided and loop items come in v2.").font(.caption).foregroundStyle(look.text3)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(look.window)
        .refreshable { await model.refresh() }
        .navigationTitle("Inbox \(waiting.count)")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if selected == nil { selected = waiting.first?.id } }
        .onChange(of: waiting.map(\.id)) { if let s = selected, !waiting.contains(where: { $0.id == s }) { selected = waiting.first?.id } }
    }
}

/// The right column: the picked session's question (one tap per option, Face ID for a risky yes) above its screen.
struct PadInboxDetail: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    let id: String?
    private var look: Look { Look(stored: lookName) }
    private var current: RemoteSession? { id.flatMap { id in waitingSessions(model).first { $0.id == id } } }

    var body: some View {
        if let s = current {
            VStack(spacing: 0) {
                QuestionCard(session: s)
                    .padding(12)
                    .background(look.terminalBG)
                NavigationStack { SessionView(session: s) }
                    .id(s.id)
            }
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
