import SwiftUI

// LAB-2872 · Trace on iPad, the Mac's Trace place: History (every session's key moments, 30 days, filter by kind,
// search), the action log (what agents asked and what was answered; the always-allow rules) and Cost (loop spend by
// loop and by day, from the ledger). X-ray is planned on the Mac too. LAB-2873 · Ship: the studio's systems and what
// each one says about its package and deploys; Promote stays on the Mac (its gates run there).
// Needs helper 0.12.0 (bridge/runplace.py).

struct Moment: Codable, Hashable, Identifiable {
    let at: Double
    let session: String?
    let name: String?
    let kind: String
    let text: String
    var id: String { "\(at)-\(session ?? "")-\(kind)" }
}
struct HistoryPage: Codable { let moments: [Moment]; let kinds: [String: Int]?; let store: Bool }
struct AskedDecision: Codable, Hashable, Identifiable {
    let asked: Double
    let answered: Double?
    let session: String?
    let agent: String?
    let kind: String?
    let command: String
    let why: String
    let risk: String?
    let answer: String?
    let repo: String?
    var id: String { "\(asked)-\(command.prefix(20))" }
}
struct Rule: Codable, Hashable, Identifiable { let id: String; let pattern: String?; let repo: String?; let created: Double? }
struct ActionLog: Codable { let decisions: [AskedDecision]; let rules: [Rule]; let store: Bool }
struct CostLine: Codable, Hashable { let loop: String?; let day: String?; let usd: Double; let runs: Int }
struct CostPage: Codable { let total: Double; let byLoop: [CostLine]; let byDay: [CostLine]; let ledger: Bool; let sections: [RunSection]? }

extension BridgeClient {
    func history(days: Int = 30, q: String = "", kind: String = "") async throws -> HistoryPage {
        var c = URLComponents()
        c.queryItems = [URLQueryItem(name: "days", value: "\(days)"), URLQueryItem(name: "q", value: q), URLQueryItem(name: "kind", value: kind)]
        return try await request("GET", "/api/trace/history?" + (c.percentEncodedQuery ?? ""))
    }
    func actionLog() async throws -> ActionLog { try await request("GET", "/api/trace/actions") }
    func cost() async throws -> CostPage { try await request("GET", "/api/trace/cost") }
}

enum TraceTab: String, CaseIterable { case traces = "Traces", settings = "Settings", history = "History", decisions = "Decisions", rules = "Rules", cost = "Cost" }

struct PadTrace: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @AppStorage("padTraceTab") private var tab: TraceTab = .history
    // ONR-95
    @State private var extra: PadRunPlus.Page?
    @State private var history: HistoryPage?
    @State private var log: ActionLog?
    @State private var cost: CostPage?
    @State private var kind = ""
    @State private var query = ""
    @State private var error: String?
    private var look: Look { Look(stored: lookName) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Trace", selection: $tab) { ForEach(TraceTab.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.menu)
                    if tab == .history, let kinds = history?.kinds, !kinds.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                chip("All", "")
                                ForEach(kinds.sorted { $0.value > $1.value }, id: \.key) { k, n in chip("\(k) \(n)", k) }
                            }
                        }
                    }
                }
                .listRowBackground(Color.clear)
                if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                switch tab {
                case .history: historySection
                case .decisions: decisionsSection
                case .rules: rulesSection
                case .cost:
                    RunSections(sections: cost?.sections ?? [])
                    costSection
                case .traces, .settings:
                    if let extra { RunSections(sections: extra.sections) }
                    else if error == nil { ProgressView() }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(look.window)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: tab == .traces ? "Search traces and accounts" : "Search moments")
            .navigationTitle("Trace")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await load() }
            .task(id: "\(tab.rawValue)|\(kind)|\(query)") {
                try? await Task.sleep(for: .milliseconds(query.isEmpty ? 0 : 300))
                if !Task.isCancelled { await load() }
            }
        }
    }

    private func chip(_ title: String, _ k: String) -> some View {
        Button { kind = k } label: {
            Text(title).font(.caption.weight(.semibold)).lineLimit(1).fixedSize()
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(Capsule().fill(kind == k ? look.accent : look.chip))
                .foregroundStyle(kind == k ? look.accentInk : look.text)
        }
        .buttonStyle(.plain)
    }

    private func load() async {
        guard let c = model.client else { return }
        do {
            switch tab {
            case .history: history = try await c.history(q: query, kind: kind)
            case .decisions, .rules: log = try await c.actionLog()
            case .traces, .settings:
                extra = nil
                let term = query.addingPercentEncoding(withAllowedCharacters: BuildPlus.unreserved) ?? ""
                let path = tab == .traces ? "/api/trace/spans?q=" + term : "/api/trace/settings"
                let next: PadRunPlus.Page = try await c.request("GET", path)
                if !Task.isCancelled { extra = next }
            case .cost: cost = try await c.cost()
            }
            error = nil
        } catch {
            if !Task.isCancelled {
                self.error = DeskError.explain(error).replacingOccurrences(of: DeskError.helperNeeded, with: "0.21.0")
            }
        }
    }

    private static func when(_ t: Double) -> String { Date(timeIntervalSince1970: t).formatted(.relative(presentation: .named)) }

    @ViewBuilder private var historySection: some View {
        let days = Dictionary(grouping: history?.moments ?? []) { Calendar.current.startOfDay(for: Date(timeIntervalSince1970: $0.at)) }
        ForEach(days.keys.sorted(by: >), id: \.self) { day in
            Section(day.formatted(.dateTime.weekday(.wide).day().month())) {
                ForEach(days[day] ?? []) { m in
                    HStack(alignment: .top, spacing: 10) {
                        Text(Date(timeIntervalSince1970: m.at).formatted(date: .omitted, time: .shortened))
                            .font(.caption.monospacedDigit()).foregroundStyle(look.text3).frame(width: 64, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(m.kind).font(.caption2.weight(.bold)).foregroundStyle(look.accent)
                                Text(m.name ?? "").font(.caption.weight(.semibold)).foregroundStyle(look.text2).lineLimit(1)
                            }
                            Text(m.text).font(.callout).foregroundStyle(look.text).lineLimit(3)
                        }
                    }
                    .contextMenu { if let s = m.session { Button("Open the session") { model.openSessionId = s } } }
                }
            }
        }
        if history?.moments.isEmpty == true { Text("Nothing in the last 30 days.").foregroundStyle(look.text3) }
    }

    @ViewBuilder private var decisionsSection: some View {
        Section("What agents asked, and the answer · \(log?.decisions.count ?? 0)") {
            ForEach(log?.decisions ?? []) { d in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        if let r = d.risk { Text(r.uppercased()).font(.caption2.weight(.bold)).foregroundStyle(r == "high" ? look.alert : look.text2) }
                        Text(d.session ?? "").font(.caption.weight(.semibold)).foregroundStyle(look.text2).lineLimit(1)
                        Spacer()
                        Text(Self.when(d.asked)).font(.caption2).foregroundStyle(look.text3)
                    }
                    Text(d.command.isEmpty ? d.why : d.command).font(.callout.monospaced()).foregroundStyle(look.text).lineLimit(3)
                    if let a = d.answer { Text("→ \(a)").font(.caption.weight(.semibold)).foregroundStyle(look.accent) }
                }
            }
        }
    }

    @ViewBuilder private var rulesSection: some View {
        Section {
            ForEach(log?.rules ?? []) { r in
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.pattern ?? "").font(.callout.monospaced()).foregroundStyle(look.text).lineLimit(2)
                    Text([r.repo, r.created.map(Self.when)].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(look.text3)
                }
            }
        } header: {
            Text("Always allowed · \(log?.rules.count ?? 0)")
        } footer: {
            Text("Removing a rule stays on the Mac for now (Trace › Rules).").font(.caption)
        }
    }

    @ViewBuilder private var costSection: some View {
        if let c = cost {
            Section {
                Text(String(format: "$%.2f", c.total)).font(.system(size: 40, weight: .bold).monospacedDigit()).foregroundStyle(look.text)
                Text("loop spend in the last 30 days, from the loops ledger").font(.caption).foregroundStyle(look.text2)
                let maxDay = c.byDay.map(\.usd).max() ?? 0
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(c.byDay, id: \.day) { d in
                        RoundedRectangle(cornerRadius: 2).fill(look.accent)
                            .frame(maxWidth: 12).frame(height: maxDay > 0 ? max(2, 90 * d.usd / maxDay) : 2)
                            .accessibilityLabel("\(d.day ?? ""): $\(String(format: "%.2f", d.usd))")
                    }
                }
                .frame(height: 96, alignment: .bottom)
            }
            Section("By loop") {
                ForEach(c.byLoop, id: \.loop) { l in
                    HStack {
                        Text(l.loop ?? "").font(.callout.monospaced()).foregroundStyle(look.text)
                        Spacer()
                        Text("\(l.runs) runs").font(.caption).foregroundStyle(look.text2)
                        Text(String(format: "$%.2f", l.usd)).font(.callout.monospacedDigit()).frame(width: 70, alignment: .trailing)
                    }
                }
            }

        } else {
            ProgressView()
        }
    }
}

// MARK: - Ship

struct ShipSystem: Codable, Identifiable {
    let id: String?
    let name: String?
    let url: String
    let placement: String?
    let up: Bool
    let health: JSONValue?
    let package: JSONValue?
    let deploys: JSONValue?
    let evals: JSONValue?
    var key: String { id ?? url }
}
struct ShipPage: Codable { let systems: [ShipSystem]; let sections: [RunSection]? }

/// Any JSON, shown as indented text (the systems' own shapes vary).
enum JSONValue: Codable {
    case value(Any)
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self) { self = .value(s) }
        else if let d = try? c.decode(Double.self) { self = .value(d) }
        else if let b = try? c.decode(Bool.self) { self = .value(b) }
        else if let a = try? c.decode([JSONValue].self) { self = .value(a.map(\.raw)) }
        else if let o = try? c.decode([String: JSONValue].self) { self = .value(o.mapValues(\.raw)) }
        else { self = .value(NSNull()) }
    }
    func encode(to encoder: Encoder) throws {}
    var raw: Any { if case .value(let v) = self { return v } ; return NSNull() }
    var pretty: String {
        if let s = raw as? String { return s }
        guard JSONSerialization.isValidJSONObject(raw), let d = try? JSONSerialization.data(withJSONObject: raw, options: [.prettyPrinted, .sortedKeys]) else { return "\(raw)" }
        return String(decoding: d, as: UTF8.self)
    }
}

extension BridgeClient {
    func ship() async throws -> ShipPage { try await request("GET", "/api/ship") }
}

struct PadShip: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @State private var page: ShipPage?
    @State private var error: String?
    private var look: Look { Look(stored: lookName) }

    var body: some View {
        NavigationStack {
            List {
                if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                // ONR-95
                NavigationLink("Targets") { PadRunPlus(title: "Targets", path: "/api/ship/targets") }
                NavigationLink("Package, trials and Path") { PadRunPlus(title: "Package", path: "/api/ship/package") }
                RunSections(sections: page?.sections ?? [])
                ForEach(page?.systems ?? [], id: \.key) { s in
                    Section {
                        HStack {
                            Circle().fill(s.up ? .green : .gray).frame(width: 9, height: 9)
                            Text(s.name ?? s.url).font(.title3.weight(.bold)).foregroundStyle(look.text)
                            Spacer()
                            Text(s.url).font(.caption.monospaced()).foregroundStyle(look.text3)
                        }
                        if !s.up {
                            Text(s.id == "acme-local" ? "Not running on the Mac. Start it with `docker compose up` in the Acme Lab repo; then its package, gates and deploys show here."
                                                      : "Not reachable from the Mac.")
                                .font(.callout).foregroundStyle(look.text2)
                        }
                        block("Health", s.health)
                        block("Package", s.package)
                        block("Deploys", s.deploys)
                        block("Evals", s.evals)
                    } header: {
                        Text(s.placement.map { "SYSTEM · \($0.uppercased())" } ?? "SYSTEM")
                    } footer: {
                        Text("Promote runs on the Mac (Ship › Promote): its gates (exams, trials, soak, approvals) are checked there.").font(.caption)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(look.window)
            .navigationTitle("Ship")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await load() }
            .task { await load() }
        }
    }

    @ViewBuilder private func block(_ title: String, _ v: JSONValue?) -> some View {
        if let v {
            DisclosureGroup(title) {
                Text(v.pretty).font(.caption.monospaced()).foregroundStyle(look.text).textSelection(.enabled)
            }
        }
    }

    private func load() async {
        guard let c = model.client else { return }
        do { page = try await c.ship(); error = nil } catch { self.error = DeskError.explain(error).replacingOccurrences(of: DeskError.helperNeeded, with: "0.12.0") }
    }
}
