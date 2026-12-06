import Foundation

// LAB-2525 / LAB-2628 · V2 F7 · In flight (design reference V2 § 12.2, D35: an overlay, not a separate board). The
// pure part: where each live case sits on a graph, the stage tiles (count and median time in stage), what waits on a
// person, the budget each run has used, and the two sources a canvas reads them from:
//   • `RuntimeCaseSource`: the emulator's case store (or a connected runtime) through the endpoint contract
//     (`GET /cases`, `GET /cases/<id>`, `POST /cases/<id>/decision`, which is `EmulatorEngine.decide`, so a gate
//     answered on the canvas continues the recipe through `continueAfterGate`);
//   • `FactoryRunSource`: the Factory's builder runs (FactoryRun.v2, E5), answered through the host's
//     `answerGate(runId:gate:answer:)` (the app's `AppModel.answerGate`, or `FactoryRunnerV2.answerGate` in tests).
// A source has a cheap `fingerprint()` the overlay polls; the full `snapshot()` is read only when it changes, so an
// idle canvas costs one tiny read per poll and nothing else.

/// One case (an emulator case, or a Factory run) in flight.
public struct InFlightCase: Equatable, Sendable, Identifiable {
    public enum Origin: String, Equatable, Sendable { case emulator, factory }
    public struct Field: Equatable, Sendable {
        public var name: String
        public var value: String
        public init(_ name: String, _ value: String) { self.name = name; self.value = value }
    }

    /// The case id or the run id.
    public var id: String
    /// What the token says: `LAB-2424` (a run's ticket), `C-0412` (an emulator case).
    public var label: String
    /// The recipe it runs; nil for a case held at intake (with a person, no recipe).
    public var recipe: String?
    /// The block it sits at, in the recipe's own ids (a stage, a gate, `finish`), or an `intake.*` id.
    public var block: BlockID?
    /// The gate it waits at (a person answers), else nil.
    public var gate: String?
    public var answers: [String]
    /// Who the gate asks (owner, a queue, a role card).
    public var asks: String?
    /// What the gate shows, with values.
    public var shows: [Field]
    /// The round (a send-back starts the next one).
    public var round: Int
    /// In this block since.
    public var since: Date?
    public var startedAt: Date?
    public var dollars: Double?
    public var budgetDollars: Double?
    public var minutes: Double?
    public var budgetMinutes: Double?
    /// The source's own state word (routed, needs_review, running, waitingGate …).
    public var state: String
    /// One line for the inspector ("The checker sent it back once: …", "queued: routed, not run yet").
    public var note: String?
    public var origin: Origin

    public init(id: String, label: String, recipe: String?, block: BlockID?, gate: String? = nil, answers: [String] = [], asks: String? = nil,
                shows: [Field] = [], round: Int = 1, since: Date? = nil, startedAt: Date? = nil, dollars: Double? = nil, budgetDollars: Double? = nil,
                minutes: Double? = nil, budgetMinutes: Double? = nil, state: String, note: String? = nil, origin: Origin) {
        self.id = id; self.label = label; self.recipe = recipe; self.block = block; self.gate = gate; self.answers = answers; self.asks = asks
        self.shows = shows; self.round = round; self.since = since; self.startedAt = startedAt; self.dollars = dollars
        self.budgetDollars = budgetDollars; self.minutes = minutes; self.budgetMinutes = budgetMinutes; self.state = state; self.note = note
        self.origin = origin
    }

    /// The token text: `LAB-2453 · r2` once a send-back started round 2 (§ 12.2).
    public var token: String { round > 1 ? "\(label) · r\(round)" : label }
    public var waitsOnPerson: Bool { gate != nil && !answers.isEmpty }

    /// The share of its budget the run has used: the larger of dollars and minutes (0…, can pass 1), nil when it has
    /// no budget. The canvas draws it as the arc round the token.
    public var budgetUsed: Double? {
        let parts = [dollars.flatMap { d in budgetDollars.flatMap { $0 > 0 ? d / $0 : nil } },
                     minutes.flatMap { m in budgetMinutes.flatMap { $0 > 0 ? m / $0 : nil } }].compactMap { $0 }
        return parts.max()
    }

    /// "40 % of the budget ($6.00 of $15)".
    public var budgetLine: String? {
        guard let u = budgetUsed else { return nil }
        var s = "\(Int((u * 100).rounded())) % of the budget"
        if let d = dollars, let b = budgetDollars { s += String(format: " ($%.2f of $%@)", d, InFlightFormat.money(b)) }
        else if let m = minutes, let b = budgetMinutes { s += " (\(InFlightFormat.minutes(m)) of \(InFlightFormat.minutes(b)))" }
        return s
    }
}

/// A finished stay at a block (for the median time in stage).
public struct InFlightSpan: Equatable, Sendable {
    public var recipe: String?
    public var block: BlockID
    public var minutes: Double
    public init(recipe: String?, block: BlockID, minutes: Double) { self.recipe = recipe; self.block = block; self.minutes = minutes }
}

/// The recipe's last 30 days (§ 12.2 inspector): cases, send-back rate, median approve → QA, dollars a case.
public struct InFlightRecent: Equatable, Sendable {
    public var cases: Int
    public var sendBackRate: Double?
    public var medianApproveToDoneMinutes: Double?
    public var dollarsPerCase: Double?
    public init(cases: Int, sendBackRate: Double? = nil, medianApproveToDoneMinutes: Double? = nil, dollarsPerCase: Double? = nil) {
        self.cases = cases; self.sendBackRate = sendBackRate; self.medianApproveToDoneMinutes = medianApproveToDoneMinutes; self.dollarsPerCase = dollarsPerCase
    }

    public var line: String {
        var parts = ["\(cases) case\(cases == 1 ? "" : "s")"]
        if let r = sendBackRate { parts.append("\(Int((r * 100).rounded())) % sent back at least once") }
        if let m = medianApproveToDoneMinutes { parts.append("median \(InFlightFormat.minutes(m)) from approve to done") }
        if let d = dollarsPerCase { parts.append(String(format: "$%.2f a case", d)) }
        return parts.joined(separator: " · ")
    }
}

/// What a source shows right now.
public struct InFlightSnapshot: Equatable, Sendable {
    public var cases: [InFlightCase]
    public var spans: [InFlightSpan]
    /// Per recipe.
    public var recent: [String: InFlightRecent]
    public var dollarsToday: Double
    public var dailyBudget: Double?
    public var at: Date

    public init(cases: [InFlightCase] = [], spans: [InFlightSpan] = [], recent: [String: InFlightRecent] = [:], dollarsToday: Double = 0,
                dailyBudget: Double? = nil, at: Date = Date()) {
        self.cases = cases; self.spans = spans; self.recent = recent; self.dollarsToday = dollarsToday; self.dailyBudget = dailyBudget; self.at = at
    }

    public func cases(of recipe: String?) -> [InFlightCase] { recipe.map { r in cases.filter { $0.recipe == r } } ?? cases }
    /// Waiting on a person, oldest first.
    public func waiting(_ recipe: String? = nil) -> [InFlightCase] {
        cases(of: recipe).filter(\.waitsOnPerson).sorted { ($0.since ?? .distantPast) < ($1.since ?? .distantPast) }
    }
}

/// One tile above the canvas (§ 12.2): a stage, its count now and the median time in it.
public struct InFlightTile: Equatable, Sendable, Identifiable {
    public var id: BlockID { block }
    public var block: BlockID
    public var label: String
    public var count: Int
    public var medianMinutes: Double?
    public var isGate: Bool
    public init(block: BlockID, label: String, count: Int, medianMinutes: Double?, isGate: Bool) {
        self.block = block; self.label = label; self.count = count; self.medianMinutes = medianMinutes; self.isGate = isGate
    }
    public var medianText: String { medianMinutes.map { "median " + InFlightFormat.minutes($0) } ?? "median —" }
}

public enum InFlightTiles {
    /// One tile per block a case can sit at (stages, gates, the finish line, writes) in reading order. `place` maps a
    /// case to its block on this graph (nil: not on it).
    public static func of(_ g: Graph, cases: [InFlightCase], spans: [InFlightSpan], place: (InFlightCase) -> BlockID?,
                          spanBlock: (InFlightSpan) -> BlockID?) -> [InFlightTile] {
        let order = GraphSpeech(g).order
        var counts: [BlockID: Int] = [:]
        for c in cases { if let b = place(c) { counts[b, default: 0] += 1 } }
        var times: [BlockID: [Double]] = [:]
        for s in spans { if let b = spanBlock(s) { times[b, default: []].append(s.minutes) } }
        return order.compactMap { id -> InFlightTile? in
            guard let b = g.block(id), b.typeRef?.part != .end, b.kind != .data else { return nil }
            return InFlightTile(block: id, label: b.kind == .finish ? "finish line" : b.label, count: counts[id] ?? 0,
                                medianMinutes: median(times[id] ?? []), isGate: b.kind == .gate)
        }
    }

    public static func median(_ xs: [Double]) -> Double? {
        guard !xs.isEmpty else { return nil }
        let s = xs.sorted(), m = s.count / 2
        return s.count % 2 == 1 ? s[m] : (s[m - 1] + s[m]) / 2
    }
}

public enum InFlightFormat {
    /// "6 min", "2 h 10 m", "38 s".
    public static func minutes(_ m: Double) -> String {
        if m < 1 { return "\(max(0, Int((m * 60).rounded()))) s" }
        if m < 60 { return "\(Int(m.rounded())) min" }
        let h = Int(m / 60), r = Int(m.truncatingRemainder(dividingBy: 60).rounded())
        return r == 0 ? "\(h) h" : "\(h) h \(r) m"
    }
    public static func money(_ d: Double) -> String { d == d.rounded() ? String(Int(d)) : String(format: "%.2f", d) }
    /// The emulator's `case-1a2b3c…` as the token `C-1A2B`.
    public static func caseLabel(_ id: String) -> String {
        guard id.hasPrefix("case-") else { return id }
        return "C-" + id.dropFirst(5).prefix(4).uppercased()
    }
}

/// Where in-flight cases come from.
public protocol InFlightSource: AnyObject {
    /// Cheap, called on every poll: it changes whenever anything a snapshot shows could have changed.
    func fingerprint() -> String
    func snapshot() throws -> InFlightSnapshot
    /// A person answered the gate `caseId` waits at; the case goes on.
    func answer(caseId: String, gate: String, answer: String, note: String?, reviewer: String) throws
}

public struct InFlightError: Error, LocalizedError, Equatable, Sendable {
    public var message: String
    public init(_ m: String) { message = m }
    public var errorDescription: String? { message }
}

// MARK: - The emulator's case store (or a connected runtime)

/// Cases through the runtime's endpoint contract. `call(method, path, body)` is `EmulatorEngine.handle` in process,
/// or a `SystemClient` for a connected target. `graphs` (recipe id → its graph) give each gate its answers and each
/// run its budget.
public final class RuntimeCaseSource: InFlightSource {
    public typealias Call = (_ method: String, _ path: String, _ body: JSONValue?) throws -> JSONValue
    let call: Call
    public var graphs: [String: Graph]
    /// The newest N cases are read (in flight and recently finished, for the medians).
    public var limit = 200
    /// Finished cases read in full for the medians, newest first.
    public var finishedForStats = 30
    public var now: () -> Date = Date.init

    public init(graphs: [String: Graph], call: @escaping Call) { self.graphs = graphs; self.call = call }

    /// The emulator in process.
    public convenience init(engine: EmulatorEngine, graphs: [String: Graph]) {
        self.init(graphs: graphs) { m, p, b in
            let r = engine.handle(method: m, path: p, body: b)
            guard (200..<300).contains(r.status) else { throw InFlightError(r.json?["detail"]?.string ?? "the emulator answered \(r.status)") }
            return r.json ?? .null
        }
    }

    /// A connected runtime (staging, a customer VM) through `SystemClient`.
    public convenience init(client: SystemClient, graphs: [String: Graph]) {
        self.init(graphs: graphs) { m, p, b in
            switch m {
            case "GET": return try client.get(p)
            case "PUT": return try client.put(p, b ?? .object([:]))
            default: return try client.post(p, b ?? .object([:]))
            }
        }
    }

    /// The newest audit entry's number and time: the emulator appends one on every intake, run, decision and slot
    /// change, and a reset empties it. One small read.
    public func fingerprint() -> String {
        if let a = try? call("GET", "/audit?limit=1", nil), let list = a["audit"]?.array {
            guard let top = list.first else { return "empty" }
            return "\(top["seq"]?.double ?? 0)|\(top["ts"]?.double ?? 0)"
        }
        // No audit endpoint: the summaries themselves.
        let s = (try? call("GET", "/cases?limit=\(limit)", nil))?["cases"]?.array ?? []
        return s.map { "\($0["id"]?.string ?? ""):\($0["state"]?.string ?? ""):\($0["steps"]?.double ?? 0)" }.joined(separator: ",")
    }

    static let terminal: Set<String> = ["refused", "finished", "committed", "failed", "approved", "corrected", "rejected"]
    static let decisions = ["approve", "correct", "reject", "escalate"]

    public func snapshot() throws -> InFlightSnapshot {
        let list = try call("GET", "/cases?limit=\(limit)", nil)["cases"]?.array ?? []
        var out = InFlightSnapshot(at: now())
        var finishedRead = 0
        let today = Calendar.current.startOfDay(for: now())
        var perRecipe: [String: [JSONValue]] = [:]
        for s in list {
            guard let id = s["id"]?.string else { continue }
            let state = s["state"]?.string ?? ""
            let maybeLive = !Self.terminal.contains(state) || state == "escalated"
            if !maybeLive {
                guard finishedRead < finishedForStats else { continue }
                finishedRead += 1
            }
            guard let full = try? call("GET", "/cases/\(id)", nil) else { continue }
            if let r = full["recipe"]?.string { perRecipe[r, default: []].append(full) }
            if let created = full["created_at"]?.double, Date(timeIntervalSince1970: created) >= today {
                out.dollarsToday += full["run"]?["cost_usd"]?.double ?? 0
            }
            out.spans += spans(full)
            if let c = place(full) { out.cases.append(c) }
        }
        for (r, cs) in perRecipe {
            let costs = cs.compactMap { $0["run"]?["cost_usd"]?.double }
            let rounds = cs.map { $0["path"]?["rounds"]?.double ?? 1 }
            out.recent[r] = InFlightRecent(cases: cs.count, sendBackRate: cs.isEmpty ? nil : Double(rounds.filter { $0 > 1 }.count) / Double(cs.count),
                                           medianApproveToDoneMinutes: nil,
                                           dollarsPerCase: costs.isEmpty ? nil : costs.reduce(0, +) / Double(costs.count))
        }
        out.cases.sort { ($0.since ?? .distantPast) < ($1.since ?? .distantPast) }
        return out
    }

    /// Where a full case sits, or nil when it is done.
    func place(_ c: JSONValue) -> InFlightCase? {
        guard let id = c["id"]?.string else { return nil }
        let state = c["state"]?.string ?? ""
        let recipe = c["recipe"]?.string
        let g = recipe.flatMap { graphs[$0] }
        let at = c["path"]?["at"]?.string
        let steps = c["steps"]?.array ?? []
        let created = c["created_at"]?.double.map { Date(timeIntervalSince1970: $0) }
        let runAt = c["run"]?["at"]?.double.map { Date(timeIntervalSince1970: $0) }
        let decidedAt = c["decisions"]?.array.last?["at"]?.double.map { Date(timeIntervalSince1970: $0) }
        let budget = g.flatMap { $0.frames.first { $0.kind == .budget }?.budget }
        var block: BlockID?, gate: String?, note: String?
        switch state {
        case "with_person":
            block = "intake.person"; note = "held at intake: " + (c["intake"]?["reason"]?.string ?? "a person decides")
        case "routed" where steps.isEmpty:
            block = g.flatMap { Self.entry($0) }; note = "queued: routed to \(recipe ?? "a recipe"), not run yet"
        case _ where at != nil:
            block = at; gate = at
        case "needs_review":
            if let g, g.block("review") != nil { block = "review"; gate = g.block("review")?.kind == .gate ? "review" : nil }
            else { block = steps.last?["block_id"]?.string ?? steps.last?["role"]?.string }
            note = c["review"]?["queue"]?.string.map { "in the \($0) queue" }
        case "running":
            block = steps.last?["block_id"]?.string ?? steps.last?["role"]?.string
        default:
            if Self.terminal.contains(state) || state == "escalated" { return nil }
            block = steps.last?["block_id"]?.string
        }
        var answers: [String] = [], asks: String?, shows: [InFlightCase.Field] = []
        if let gid = gate {
            let declared = g?.block(gid)?.typeRef?.outputs ?? []
            answers = declared.filter { Self.decisions.contains($0) }
            if answers.isEmpty { answers = ["approve", "reject"] }
            asks = c["review"]?["reviewer"]?.string ?? c["review"]?["queue"]?.string ?? g?.block(gid)?.sub
            if let q = c["review"]?["queue"]?.string { shows.append(.init("Queue", q)) }
            if let w = c["warrant"]?["text"]?.string, !w.isEmpty { shows.append(.init("Warrant", String(w.prefix(160)))) }
            if let uc = c["use_case"]?.string { shows.append(.init("Use case", uc)) }
            if c["review"]?["escalated"]?.bool == true { note = "escalated: waits again for \(asks ?? "the root reviewer")" }
        }
        let since = decidedAt ?? runAt ?? created
        let mins = created.map { now().timeIntervalSince($0) / 60 }
        return InFlightCase(id: id, label: InFlightFormat.caseLabel(id), recipe: recipe, block: block, gate: gate, answers: answers, asks: asks,
                            shows: shows, round: Int(c["path"]?["rounds"]?.double ?? 1), since: since, startedAt: created,
                            dollars: c["run"]?["cost_usd"]?.double, budgetDollars: budget?.perCaseDollars ?? budget?.dollars,
                            minutes: mins, budgetMinutes: budget?.minutes, state: state, note: note, origin: .emulator)
    }

    /// The first block a routed case runs (the recipe's first stage in reading order).
    static func entry(_ g: Graph) -> BlockID? {
        GraphSpeech(g).order.first { g.block($0)?.typeRef?.part == .role } ?? g.blocks.first?.id
    }

    /// The case's finished stays: each step's time at its block, and the wait at a gate a person answered.
    func spans(_ c: JSONValue) -> [InFlightSpan] {
        let recipe = c["recipe"]?.string
        var out: [InFlightSpan] = (c["steps"]?.array ?? []).compactMap { s in
            guard let b = s["block_id"]?.string ?? s["role"]?.string else { return nil }
            return InFlightSpan(recipe: recipe, block: b, minutes: (s["ms"]?.double ?? 0) / 60_000)
        }
        if let runAt = c["run"]?["at"]?.double, let first = c["decisions"]?.array.first?["at"]?.double,
           let g = (c["path"]?["hops"]?.array ?? []).first(where: { $0["when"]?["gate_answer"] != nil })?["from"]?.string {
            out.append(InFlightSpan(recipe: recipe, block: g, minutes: max(0, first - runAt) / 60))
        }
        return out
    }

    public func answer(caseId: String, gate: String, answer: String, note: String?, reviewer: String) throws {
        guard Self.decisions.contains(answer) else { throw InFlightError("the emulator takes approve, correct, reject or escalate, not \(answer)") }
        var body: [String: JSONValue] = ["decision": .string(answer), "reviewer": .string(reviewer)]
        if let note, !note.isEmpty { body["note"] = .string(note) }
        _ = try call("POST", "/cases/\(caseId)/decision", .object(body))
    }
}

// MARK: - The Factory's builder runs

/// Factory runs of v2 recipes (E5): a run sits at its open stage, or at the gate it waits at. Answering goes through
/// the host (`answerGate(runId, gate, answer)`), which saves the run and starts what comes next.
public final class FactoryRunSource: InFlightSource {
    let runs: () -> [FactoryRun]
    let recipes: () -> [RecipeV2]
    let answerGate: (_ runId: String, _ gate: String, _ answer: String) throws -> Void
    public var now: () -> Date = Date.init
    public var dailyBudget: Double?

    public init(runs: @escaping () -> [FactoryRun], recipes: @escaping () -> [RecipeV2],
                answerGate: @escaping (_ runId: String, _ gate: String, _ answer: String) throws -> Void) {
        self.runs = runs; self.recipes = recipes; self.answerGate = answerGate
    }

    public func fingerprint() -> String {
        runs().map { r in
            "\(r.id)|\(r.status.rawValue)|\(r.v2?.gate ?? "")|\(r.v2?.spans.count ?? 0)|\(r.v2?.gateSpans.count ?? 0)|\(r.round)|\(r.dollars ?? -1)"
        }.joined(separator: ",")
    }

    public func snapshot() throws -> InFlightSnapshot {
        let all = runs(), recs = recipes()
        var out = InFlightSnapshot(dailyBudget: dailyBudget, at: now())
        let today = Calendar.current.startOfDay(for: now())
        for run in all {
            let r = recs.first { $0.id == run.recipeId }
            if run.startedAt >= today { out.dollarsToday += run.dollars ?? 0 }
            for s in (run.v2?.spans ?? []) + (run.v2?.gateSpans ?? []) {
                if let e = s.end { out.spans.append(InFlightSpan(recipe: run.recipeId, block: s.stage, minutes: e.timeIntervalSince(s.start) / 60)) }
            }
            guard !run.status.finished else { continue }
            out.cases.append(place(run, recipe: r))
        }
        let month = now().addingTimeInterval(-30 * 86_400)
        for (rid, list) in Dictionary(grouping: all.filter { $0.startedAt >= month }, by: \.recipeId) {
            let sent = list.filter { ($0.v2?.state.sendBacks ?? max(0, $0.round - 1)) > 0 }.count
            let money = list.compactMap(\.dollars)
            let approveToDone = list.compactMap { run -> Double? in
                guard let f = run.finishedAt, let g = run.v2?.gateSpans.last(where: { $0.result == "approve" })?.end else { return nil }
                return f.timeIntervalSince(g) / 60
            }
            out.recent[rid] = InFlightRecent(cases: list.count, sendBackRate: Double(sent) / Double(list.count),
                                             medianApproveToDoneMinutes: InFlightTiles.median(approveToDone),
                                             dollarsPerCase: money.isEmpty ? nil : money.reduce(0, +) / Double(money.count))
        }
        out.cases.sort { ($0.since ?? .distantPast) < ($1.since ?? .distantPast) }
        return out
    }

    func place(_ run: FactoryRun, recipe r: RecipeV2?) -> InFlightCase {
        let info = run.v2
        var block: BlockID?, gate: String?, since: Date?, note: String?
        var answers: [String] = [], asks: String?, shows: [InFlightCase.Field] = []
        if run.status == .waitingGate, let g = info?.gate {
            block = g; gate = g; since = info?.gateSince
            if let gd = r?.gate(g) {
                answers = gd.answers; asks = gd.asks
                shows = gd.shows.map { .init($0, info?.state.outputs[$0] ?? "—") }
            }
        } else if let open = info?.spans.last(where: { $0.end == nil }) {
            block = open.stage; since = open.start
        } else if run.status == .review {
            block = r?.lead.flatMap { lead in r?.stages.first { $0.role == lead }?.id } ?? r?.stages.first?.id
            since = run.startedAt; note = "the plan waits for approval"
        } else {
            block = info?.state.completed.last; since = run.startedAt
        }
        if let reasons = info?.state.reasons.values.first(where: { !$0.isEmpty }), (info?.state.sendBacks ?? 0) > 0 {
            let n = info?.state.sendBacks ?? 1
            note = "Sent back \(n == 1 ? "once" : "\(n) times"): “\(reasons.joined(separator: "; "))”. Round limit is \(r?.budget.rounds ?? 1)."
        }
        let label = run.task.ticket ?? String(run.task.title.prefix(16))
        return InFlightCase(id: run.id, label: label, recipe: run.recipeId, block: block, gate: gate, answers: answers, asks: asks, shows: shows,
                            round: max(1, run.round), since: since, startedAt: run.startedAt, dollars: run.dollars ?? info?.state.dollars,
                            budgetDollars: r?.budget.dollars, minutes: (run.finishedAt ?? now()).timeIntervalSince(run.startedAt) / 60,
                            budgetMinutes: r.map { Double($0.budget.minutes) }, state: run.status.rawValue, note: note, origin: .factory)
    }

    public func answer(caseId: String, gate: String, answer: String, note: String?, reviewer: String) throws {
        guard let run = runs().first(where: { $0.id == caseId }) else { throw InFlightError("no run \(caseId)") }
        guard run.status == .waitingGate, run.v2?.gate == gate else { throw InFlightError("\(run.task.label) is not waiting at \(gate)") }
        try answerGate(caseId, gate, answer)
    }
}
