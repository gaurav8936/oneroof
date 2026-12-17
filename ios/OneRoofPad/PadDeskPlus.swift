import SwiftUI

// ONR-94 · read-only desk data. Mutations use the existing Loops client and its approval guard.
struct DeskCard: Codable, Identifiable {
    let id, title, kind: String
    let tier: Int
    let at: Double?
    let detail: String?
}

struct DeskAlert: Codable, Identifiable {
    let id, title, kind, detail: String
    let at: Double?
    let session: String?
    var tier: Int { kind == "missed" ? 1 : 0 }
}

struct DeskDecision: Codable, Identifiable {
    let id, session, title, answer: String
    let at: Double
}

struct DeskCards: Codable { let cards: [DeskCard] }
struct DeskSeats: Codable { let seats: [DeskSeat] }
struct DeskSeat: Codable, Hashable {
    let name: String
    let five, week: Double?
    let stale: Bool
}

struct DeskDigest: Codable, Hashable {
    struct Source: Codable, Hashable { let kind, ref, label, url: String }
    struct Item: Codable, Hashable { let section, text, detail: String; let sources: [Source] }
    let days: [String]
    let date: String
    let items: [Item]
    let highlights: [String]?
    var summary: [String] { highlights?.isEmpty == false ? highlights ?? [] : items.map(\.text) }
}

struct DeskUsage: View {
    let seats: [DeskSeat]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if seats.isEmpty { Text("No seat usage reported by this Mac.").font(.caption).foregroundStyle(.secondary) }
            ForEach(seats, id: \.name) { seat in
                VStack(alignment: .leading) {
                    Text(seat.name + (seat.stale ? " · stale" : "")).font(.caption.bold())
                    ViewThatFits(in: .horizontal) {
                        HStack { windows(seat) }.fixedSize()
                        VStack(alignment: .leading) { windows(seat) }
                    }
                }
            }
        }
    }

    @ViewBuilder private func windows(_ s: DeskSeat) -> some View {
        window("5h", s.five)
        window("Weekly", s.week)
    }

    private func window(_ label: String, _ value: Double?) -> some View {
        Text(label + " " + (value.map { "\(Int($0.rounded()))%" } ?? "—"))
            .font(.caption.monospacedDigit())
            .foregroundStyle((value ?? 0) >= 90 ? Color.red : (value ?? 0) >= 75 ? Color.orange : Color.secondary)
    }
}

struct DeskHome: View {
    let mac: String
    let page: HomePage
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 22) {
                ForEach(page.seats ?? [], id: \.name) { DeskUsage(seats: [$0]) }
            }
        }
        NavigationLink {
            DeskFlashback(mac: mac, digest: page.flash)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Label("Since yesterday", systemImage: "clock.arrow.circlepath").font(.headline)
                Text(page.flash?.date ?? "").font(.caption)
                ForEach(Array((page.flash?.summary ?? []).prefix(3).enumerated()), id: \.offset) { _, item in
                    Text(item).multilineTextAlignment(.leading)
                }
                if page.flash?.items.isEmpty != false { Text("No Flashback digest from this Mac yet.") }
                Text("Open Flashback ›").font(.callout.bold()).foregroundStyle(.tint)
            }.padding().frame(maxWidth: .infinity, alignment: .leading)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
        }.buttonStyle(.plain)
    }
}

private struct DeskFlashback: View {
    @Environment(AppModel.self) private var model
    let mac: String
    @State var digest: DeskDigest?
    @State private var day = ""
    @State private var error: String?
    private let sections = [("did", "Did"), ("shipped", "Shipped"), ("inFlight", "Changes in flight"),
                            ("drift", "Drift"), ("agentsLearned", "Agents learned"), ("loopsLearned", "Loops learned"),
                            ("gettingBetter", "Getting better at"), ("questions", "Questions for you")]

    var body: some View {
        List {
            Picker("Day", selection: $day) {
                Text("Latest").tag("")
                ForEach(digest?.days ?? [], id: \.self) { Text($0).tag($0) }
            }
            if let error { Text(error).foregroundStyle(.orange) }
            if let digest {
                Text(digest.date).font(.headline)
                if digest.items.isEmpty { Text("No Flashback entries for this day on \(mac).") }
                ForEach(sections, id: \.0) { key, title in
                    let items = digest.items.filter { $0.section == key }
                    if !items.isEmpty {
                        Section(title) {
                            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(item.text).font(.headline)
                                    if !item.detail.isEmpty { Text(item.detail).foregroundStyle(.secondary) }
                                    ForEach(Array(item.sources.enumerated()), id: \.offset) { _, source in
                                        chip(source).font(.caption).buttonStyle(.bordered)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }.navigationTitle("Flashback").task(id: day) { await load() }.refreshable { await load() }
    }

    @ViewBuilder private func chip(_ source: DeskDigest.Source) -> some View {
        let title = source.label.isEmpty ? source.ref : source.label
        if source.kind == "session", model.sessions.contains(where: {
            $0.id == source.ref && ($0.mac == nil || $0.mac == mac)
        }) {
            Button(title) { model.openSessionId = source.ref }
        } else if let url = URL(string: source.url), ["http", "https"].contains(url.scheme ?? "") {
            Link(title, destination: url)
        } else if source.kind == "issue", source.ref.range(of: "^[A-Za-z0-9]+-[0-9]+$", options: .regularExpression) != nil,
                  let url = URL(string: "https://linear.app/issue/" + source.ref) {
            Link(title, destination: url)
        } else { Text(title).textSelection(.enabled).foregroundStyle(.secondary) }
    }

    private func load() async {
        guard let c = model.allClients.first(where: { $0.pairing.name == mac }) else { return }
        do {
            let result: DeskDigest = try await c.request("GET", "/api/flashback?date=" + day)
            guard !Task.isCancelled else { return }
            digest = result
            error = nil
        } catch { if !Task.isCancelled { self.error = DeskError.explain(error) } }
    }
}

extension InboxLoops {
    var plans: [DeskCard] { cards.filter { $0.kind == "plan" } }
    var urgent: Bool { cards.contains { $0.tier == 0 } || alerts.contains { $0.tier == 0 } }

    @MainActor func refreshDesk(_ model: AppModel) async {
        guard let c = model.client else { return }
        var fresh: [DeskCard] = []
        for client in model.allClients {
            if let data: DeskCards = try? await client.request("GET", "/api/inbox") {
                fresh += data.cards
            }
        }
        cards = fresh
        seats = (try? await c.request("GET", "/api/usage") as DeskSeats)?.seats ?? []
        await load(c)
    }
}

struct DeskTag: View {
    let kind: String
    let tier: Int
    let at: Double?
    var body: some View {
        HStack {
            Text("P\(tier) · " + kind.uppercased()).foregroundStyle(tier == 0 ? Color.red : Color.secondary)
            if let at { Text(Date(timeIntervalSince1970: at), style: .relative) }
        }.font(.caption2.monospaced().bold())
    }
}

struct DeskDecided: View {
    let loops: InboxLoops
    @State private var answer = ""
    @State private var session = ""
    @State private var days = 7

    var body: some View {
        Section("Decided") {
            TextField("Filter by answer", text: $answer)
            TextField("Session or loop", text: $session)
            Picker("Date", selection: $days) {
                Text("Today").tag(0)
                Text("Last 7 days").tag(7)
                Text("Last 30 days").tag(30)
            }
        }
        Section("Sessions") {
            let matches = loops.history.filter { matchesFilters($0.session, $0.answer, Date(timeIntervalSince1970: $0.at)) }
            if matches.isEmpty { Text("No matching answers in the Mac’s decision log.") }
            ForEach(matches) { d in
                VStack(alignment: .leading) {
                    Text(d.session).font(.caption.bold())
                    Text(d.title)
                    Text(d.answer).foregroundStyle(.tint)
                    Text(Date(timeIntervalSince1970: d.at), format: .dateTime.month().day().hour().minute()).font(.caption)
                }.tag("answer:" + d.id)
            }
        }
        Section("Loops") {
            let matches = loops.decided.filter {
                let iso = String(($0.at ?? "").prefix(19)) + "Z"
                return matchesFilters($0.loop, $0.status ?? "", ISO8601DateFormatter().date(from: iso) ?? .distantPast)
            }
            if matches.isEmpty { Text("No matching decisions in the loops ledger.") }
            ForEach(matches) { i in LoopItemRow(item: i).tag("dec:\(i.id)") }
        }
    }

    private func matchesFilters(_ name: String, _ result: String, _ date: Date) -> Bool {
        (session.isEmpty || name.localizedCaseInsensitiveContains(session)) &&
        (answer.isEmpty || result.localizedCaseInsensitiveContains(answer)) &&
        (days == 0 ? Calendar.current.isDateInToday(date) : date >= Date.now.addingTimeInterval(-86400 * Double(days)))
    }
}

struct DeskActions: View {
    @Environment(AppModel.self) private var model
    let loops: InboxLoops
    let items: [LoopItem]
    let batch: Bool
    @State private var pending = ""
    @State private var targets: [LoopItem] = []
    private var eligible: [LoopItem] { items.filter { !["commit", "pr", "file"].contains($0.kind) } }
    private var seen: Bool { !items.isEmpty && items.allSatisfy { ["report", "slack"].contains($0.kind) } }

    var body: some View {
        VStack(alignment: .leading) {
            if !eligible.isEmpty {
                Button(batch ? "Approve \(eligible.count)" : (seen ? "Mark seen" : "Approve")) { ask("approved", eligible) }
            } else if !batch { Text(items.first?.kind == "file" ? "On the Mac · Apply this file." : "On the Mac · Approve after tests and review.").font(.footnote) }
            Button(batch ? "Dismiss \(items.count)" : "Reject", role: .destructive) { ask("rejected", items) }

        }.buttonStyle(.bordered).disabled(loops.busy)
            .confirmationDialog("Decide staged outcomes", isPresented: Binding(get: { !pending.isEmpty }, set: { if !$0 { pending = "" } })) {
                let status = pending
                Button((status == "approved" ? "Approve " : "Reject ") + String(targets.count), role: status == "approved" ? nil : .destructive) {
                    Task { await decide(status, targets) }
                }
            } message: { Text(targets.prefix(6).map { $0.loop + " · " + $0.title }.joined(separator: "\n")) }
    }

    private func ask(_ status: String, _ rows: [LoopItem]) {
        targets = rows
        pending = status
    }

    @MainActor private func decide(_ status: String, _ rows: [LoopItem]) async {
        guard !loops.busy, let client = model.client else { return }
        loops.busy = true
        defer { loops.busy = false }
        if status == "approved", case .failure(let e) = await Guarded.confirm("Approve \(rows.count) staged outcomes") {
            loops.error = e.message
            return
        }
        var failures: [String] = []
        for row in rows {
            do {
                if status == "approved", ["report", "slack"].contains(row.kind) {
                    let _: LoopDecided = try await client.request("POST", "/api/loops/outcomes/\(row.id)",
                                                                  body: ["status": status, "reason": "seen"])
                } else {
                    _ = try await client.decideOutcome(row.id, status)
                }
            }
            catch { failures.append(row.loop + " · " + DeskError.explain(error)) }
        }
        await loops.load(client)
        if !failures.isEmpty { loops.error = failures.joined(separator: "\n") }
    }
}

struct DeskAlertDetail: View {
    @Environment(AppModel.self) private var model
    let alert: DeskAlert
    let loops: InboxLoops
    @State private var confirm = false
    @State private var round: RemoteSession?
    @State private var note: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DeskTag(kind: alert.kind, tier: alert.tier, at: alert.at)
            Text(alert.title).font(.title2.bold())
            Text(alert.detail)
            if let note { Text(note).foregroundStyle(.secondary) }
            if alert.kind != "asks" {
                if alert.kind == "failed" { Text("On the Mac · Mark seen.").font(.footnote) }
                Button(alert.kind == "failed" ? "Run again" : "Run now") { confirm = true }.disabled(loops.busy)
                    .confirmationDialog("Run \(alert.id) now?", isPresented: $confirm) {
                        Button("Run now") { Task { await run() } }
                    }
            } else if let round {
                QuestionCard(session: round)
                NavigationStack { SessionView(session: round) }.frame(minHeight: 480)
            } else {
                Text("On the Mac · Answer in the loop terminal if the session is unavailable.")
            }
        }.padding()
            .task(id: alert.session) {
                guard let sid = alert.session, !sid.isEmpty, let c = model.client else { return }
                // Loop rounds deliberately do not appear in the ordinary sessions list.
                if let row: RemoteSession = try? await c.request("GET", "/api/sessions/" + sid), !row.exited {
                    round = row
                }
            }
    }

    @MainActor private func run() async {
        guard let c = model.client, !loops.busy else { return }
        loops.busy = true
        defer { loops.busy = false }
        do {
            let result = try await c.loop(alert.id, "run")
            note = "Run requested · " + (result.state ?? "queued")
            await loops.load(c)
        }
        catch { loops.error = DeskError.explain(error) }
    }
}
