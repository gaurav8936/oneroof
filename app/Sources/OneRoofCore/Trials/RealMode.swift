import Foundation

// Trials T7 · Mixed and real mode (design 08_trials § 6, § 10; plan T7; D52, D55, D77). LAB-2729 (T7b mixed),
// LAB-2569 (plug-in acceptance), LAB-2570 (N = 3, unsteady), LAB-2571 (budgets, estimate, exit 3).
//
//   mixed  the slots `trials/slots.yaml` lists under `mixed:` answer for real; every other model role answers from its
//          recording. Real answers go to the run's cassette (Cassette.swift), never into data/recordings/.
//   real   every model role answers through a slot (a role answered from a recording makes the scenario skipped, and
//          skipped counts as not passed at the Ship gate). Each scenario runs 3 times on fresh engines; it passes only
//          when all 3 runs agree on every expectation (path ones included), every probe and every invariant and all
//          hold. Disagreement is *unsteady*. Baselines are never compared (they are mock outcomes, Q5).
//
// A slot is used only after its role's conformance fixtures pass (`conformance/roles/<role>.json`). A labelled
// stand-in slot (answers from recordings) needs none. A hosted slot is never called in a run unless
// ONEROOF_TRIALS_ALLOW_HOSTED=1: this repository's tests and the lane that built this never spend money.

// MARK: - The slot plan (`trials/slots.yaml`)

public struct RealSlotPlan: Equatable, Sendable {
    public static let file = "trials/slots.yaml"
    /// Role (or agent id) → its real slot.
    public var roles: [String: Slot]
    /// The roles mixed mode makes real (default: every role in `roles`).
    public var mixed: [String]
    /// The whole plan is a stand-in setup (every run and the Ship gate say so).
    public var standIn: Bool
    /// Where it came from (a file path, for messages).
    public var source: String

    public init(roles: [String: Slot], mixed: [String]? = nil, standIn: Bool = false, source: String = "inline") {
        self.roles = roles; self.mixed = mixed ?? roles.keys.sorted(); self.standIn = standIn; self.source = source
    }

    /// The slots a mode plugs in.
    public func slots(for mode: RunMode) -> [String: Slot] {
        switch mode {
        case .mock: return [:]
        case .mixed: return roles.filter { mixed.contains($0.key) }
        case .real: return roles
        }
    }

    public struct Problem: Error, LocalizedError, Equatable {
        public var message: String
        public init(_ m: String) { message = m }
        public var errorDescription: String? { message }
    }

    /// `{slots: 1, roles: {matcher: {kind: command, command: [...], costPerCallUSD: 0.00001, pin: "matcher@v2"}}, mixed: [matcher], stand_in: true}`.
    /// Relative paths in a command (and a local file's path) resolve against the project folder when they exist there.
    public static func decode(_ v: JSONValue, projectRoot: String, source: String) throws -> RealSlotPlan {
        guard case .object(let o) = v else { throw Problem("\(source): a slot plan is an object {roles: {role: slot}}") }
        var roles: [String: Slot] = [:]
        for (role, sv) in o["roles"]?.object ?? [:] {
            guard var s = Slot(json: sv) else { throw Problem("\(source): roles.\(role) is not a slot {kind: command|local-file|hosted|stand-in, …}") }
            if s.kind == .fault { throw Problem("\(source): roles.\(role): a fault slot is run-only, set by a scenario") }
            if s.kind == .off { continue }
            func resolve(_ p: String) -> String {
                guard !p.hasPrefix("/") && !p.hasPrefix("-") else { return p }
                let abs = (projectRoot as NSString).appendingPathComponent(p)
                return FileManager.default.fileExists(atPath: abs) ? abs : p
            }
            s.command = s.command.map { argv in argv.enumerated().map { $0.offset == 0 && !$0.element.contains("/") ? $0.element : resolve($0.element) } }
            s.path = s.path.map(resolve)
            roles[role] = s
        }
        if roles.isEmpty { throw Problem("\(source): no slot is switched on: name at least one role under roles:") }
        let mixed = o["mixed"]?.array.compactMap(\.string)
        if let m = mixed, let bad = m.first(where: { roles[$0] == nil }) { throw Problem("\(source): mixed names \(bad), which has no slot under roles:") }
        return RealSlotPlan(roles: roles, mixed: mixed, standIn: o["stand_in"]?.bool ?? false, source: source)
    }

    /// The project's own plan, or the file given (`--slots FILE`); nil when there is none.
    public static func load(project: SystemProject, file: String? = nil) throws -> RealSlotPlan? {
        if let f = file, (f as NSString).lastPathComponent == "stand-in" && !FileManager.default.fileExists(atPath: f) { return standIns(project: project) }
        let path = file ?? (project.root as NSString).appendingPathComponent(Self.file)
        guard let d = FileManager.default.contents(atPath: path) else {
            if file != nil { throw Problem("no slot plan at \(file!)") }
            return nil
        }
        guard let v = try? JSONValue(data: d) else { throw Problem("\(path): not readable (JSON-as-YAML, as every project file)") }
        return try decode(v, projectRoot: project.root, source: file ?? Self.file)
    }

    /// Stand-in costs a call, by role, for stand-in slots (labelled stand-in everywhere; never quoted as prices): a CPU
    /// classifier, two document readers, a writer, a judge and a refiner, sized as a small and a large hosted call.
    public static let standInCost: [String: Double] = ["matcher": 0.00002, "fast-reader": 0.0008, "strong-reader": 0.006,
                                                       "warrant-writer": 0.004, "judge": 0.002, "intent-refiner": 0.0005]
    public static let standInDefaultCost = 0.002

    /// `--slots stand-in`: a stand-in slot for every role the project has recordings for, each at its stand-in cost.
    public static func standIns(project: SystemProject) -> RealSlotPlan {
        let roles = Set(Recordings(project: project).byRole.keys)
        var out: [String: Slot] = [:]
        for r in roles {
            var s = Slot(kind: .standIn)
            s.costPerCallUSD = standInCost[r] ?? standInDefaultCost
            s.pin = "\(r)@stand-in"
            out[r] = s
        }
        return RealSlotPlan(roles: out, standIn: true, source: "stand-in slots for every recorded role")
    }

    public var json: JSONValue {
        var o: [String: JSONValue] = ["slots": 1, "roles": .object(roles.mapValues(\.json)), "mixed": .array(mixed.map { .string($0) })]
        if standIn { o["stand_in"] = true }
        return .object(o)
    }
}

// MARK: - Plug-in acceptance (conformance fixtures, LAB-2569)

/// A role's conformance fixtures: `conformance/roles/<role>.json`
/// `{role, agree_at_least: 0.8, required: [keys], cases: [{input, expect: {argmax: label} | {fields: {k: v}}}]}`.
public struct RoleFixtures: Equatable, Sendable {
    public struct Case: Equatable, Sendable {
        public var input: JSONValue
        /// The key with the largest number must be this label (a classifier's scores).
        public var argmax: String?
        /// These fields must equal.
        public var fields: [String: JSONValue]
    }
    public var role: String
    public var agreeAtLeast: Double
    public var required: [String]
    public var cases: [Case]

    public static func path(_ project: SystemProject, role: String) -> String {
        (project.root as NSString).appendingPathComponent("conformance/roles/\(role).json")
    }

    public static func load(_ project: SystemProject, role: String) -> RoleFixtures? {
        guard let d = FileManager.default.contents(atPath: path(project, role: role)), let v = try? JSONValue(data: d) else { return nil }
        let cases = (v["cases"]?.array ?? []).map { c in
            Case(input: c["input"] ?? .null, argmax: c["expect"]?["argmax"]?.string, fields: c["expect"]?["fields"]?.object ?? [:])
        }
        return RoleFixtures(role: v["role"]?.string ?? role, agreeAtLeast: v["agree_at_least"]?.double ?? 1.0,
                            required: v["required"]?.array.compactMap(\.string) ?? [], cases: cases)
    }

    /// Whether `answer` holds the case.
    public func holds(_ c: Case, _ answer: JSONValue) -> Bool {
        if let want = c.argmax {
            let scores = answer.object.compactMapValues(\.double)
            guard let top = scores.max(by: { $0.value < $1.value })?.key, top == want else { return false }
        }
        return c.fields.allSatisfy { answer[$0.key] == $0.value }
    }
}

/// Whether a slot may play a role: its fixtures' answers have the required keys and agree often enough.
public struct SlotAcceptance: Equatable, Sendable {
    public var role: String
    public var accepted: Bool
    /// "24 of 24 fixtures agree (bar 0.80)", "stand-in: answers are the role's recordings, no fixtures needed".
    public var line: String
    public var agreed: Int
    public var total: Int

    public static func check(_ slot: Slot, role: String, project: SystemProject, runner: SlotRunner) -> SlotAcceptance {
        if slot.kind == .standIn {
            return SlotAcceptance(role: role, accepted: true, line: "stand-in: answers are the role's recordings, no fixtures needed", agreed: 0, total: 0)
        }
        guard let fx = RoleFixtures.load(project, role: role), !fx.cases.isEmpty else {
            return SlotAcceptance(role: role, accepted: false,
                                  line: "no conformance fixtures for \(role) (conformance/roles/\(role).json): a real slot is accepted only after its role's fixtures pass",
                                  agreed: 0, total: 0)
        }
        var agreed = 0, shapeMisses = 0
        var firstError: String?
        for c in fx.cases {
            switch runner.run(slot, role: role, input: c.input) {
            case .success(let a):
                if !fx.required.allSatisfy({ a[$0] != nil }) { shapeMisses += 1; continue }
                if fx.holds(c, a) { agreed += 1 }
            case .failure(let e):
                if firstError == nil { firstError = e.message }
            }
        }
        let n = fx.cases.count
        let rate = Double(agreed) / Double(n)
        let ok = shapeMisses == 0 && firstError == nil && rate >= fx.agreeAtLeast
        var line = "\(agreed) of \(n) fixtures agree (bar \(String(format: "%.2f", fx.agreeAtLeast)))"
        if shapeMisses > 0 { line += " · \(shapeMisses) answer(s) miss \(fx.required.joined(separator: ", "))" }
        if let e = firstError { line += " · the slot failed: \(e)" }
        return SlotAcceptance(role: role, accepted: ok, line: line, agreed: agreed, total: n)
    }
}

// MARK: - One run's setup

/// What a real-mode scenario run agreed on, and what its cassette spent.
public struct RealRunSummary: Codable, Equatable, Sendable {
    public var run: Int
    public var result: String
    /// sha256 of the run's signature (every expectation, probe and invariant with its verdict), first 12 hex.
    public var signature: String
    public var calls: Int
    public var usd: Double
    public var standInCalls: Int

    enum CodingKeys: String, CodingKey { case run, result, signature, calls, usd, standInCalls = "stand_in_calls" }
}

/// Collects the cassettes (and, for an estimate, the engines) of a suite's scenario runs. Thread-safe.
public final class CassetteSink: @unchecked Sendable {
    private var list: [TrialCassette] = []
    private var engines: [ScenarioID: [EmulatorEngine]] = [:]
    private let lock = NSLock()
    public init() {}
    func add(_ c: TrialCassette) { lock.lock(); list.append(c); lock.unlock() }
    func watch(_ e: EmulatorEngine, _ id: ScenarioID) { lock.lock(); engines[id, default: []].append(e); lock.unlock() }
    public var book: CassetteBook { lock.lock(); defer { lock.unlock() }; return CassetteBook(list) }
    public func cassette(_ id: ScenarioID, run: Int) -> TrialCassette? { book.cassette(id, run: run) }
    /// Model answers asked for, by role, over every engine watched for `id`.
    public func calls(_ id: ScenarioID) -> [String: Int] {
        lock.lock(); defer { lock.unlock() }
        var out: [String: Int] = [:]
        for e in engines[id] ?? [] { for (k, v) in e.modelCallCounts { out[k, default: 0] += v } }
        return out
    }
}

/// The slots, cassettes and run index a mixed or real scenario run uses (`ScenarioRunner.real`).
public struct RealSetup: Sendable {
    public var slots: [String: Slot]
    public var sink: CassetteSink
    /// 1-based (real mode runs each scenario 3 times).
    public var run: Int = 1
    /// Replay: answers come from this book's cassettes, nothing is called.
    public var replay: CassetteBook?
    /// The Ship gate checks every invariant, whatever the rig switches off.
    public var allInvariants = false
    /// A hosted slot may be called (never in this lane's tests; the owner sets ONEROOF_TRIALS_ALLOW_HOSTED=1).
    public var hostedAllowed: Bool = RealSetup.hostedAllowedByEnvironment
    public static var hostedAllowedByEnvironment: Bool { ProcessInfo.processInfo.environment["ONEROOF_TRIALS_ALLOW_HOSTED"] == "1" }
    /// Tests: answers a slot call before it runs, given the run index (a slot that flips once in 3 runs).
    public var stub: (@Sendable (_ run: Int, _ slot: Slot, _ role: String, _ input: JSONValue) -> Result<JSONValue, SlotError>?)?

    public init(slots: [String: Slot], sink: CassetteSink = CassetteSink(), run: Int = 1, replay: CassetteBook? = nil, allInvariants: Bool = false) {
        self.slots = slots; self.sink = sink; self.run = run; self.replay = replay; self.allInvariants = allInvariants
    }

    public static let hostedRefusal = "not called: this run makes no paid calls (a hosted slot needs ONEROOF_TRIALS_ALLOW_HOSTED=1 and a budget; real hosted runs are the owner's)"

    /// Plugs the slots into a fresh engine and gives it this run's cassette. Returns why it cannot, or nil.
    func install(on engine: EmulatorEngine, scenario: ScenarioID) -> String? {
        sink.watch(engine, scenario)
        if !hostedAllowed, let (role, _) = slots.first(where: { $0.value.kind == .hosted }) {
            return "slot \(role) is hosted: \(Self.hostedRefusal)"
        }
        for (role, slot) in slots.sorted(by: { $0.key < $1.key }) {
            if slot.kind == .standIn {
                // PUT refuses nothing a stand-in needs; set it directly (it never leaves the engine).
                engine.withLock { engine.slots[role] = slot }
                continue
            }
            let r = engine.handle(method: "PUT", path: "/emulator/slots/\(role)", body: slot.json)
            if !(200..<300).contains(r.status) { return "slot \(role): \(r.json?["detail"]?.string ?? "refused (\(r.status))")" }
        }
        if let stub { let k = run; engine.slotRunner.stub = { slot, role, input in stub(k, slot, role, input) } }
        if let replay {
            guard let c = replay.cassette(scenario, run: run) else { return "no cassette for \(scenario) run \(run) to replay" }
            engine.cassette = c.replayer()
        } else if !slots.isEmpty {
            let c = TrialCassette(scenario: scenario, run: run)
            engine.cassette = c
            sink.add(c)
        }
        return nil
    }

    /// The model roles a case answered from recordings (in real mode each is a role with no real slot).
    public static func mockedRoles(_ e: ScenarioEvidence) -> [String]? {
        // Trials T0m: a multi-request story's follow-ups pass the intake again; their steps count too.
        let follow = e.followUps.flatMap { ($0["trace"]?.array ?? []) + ($0["steps"]?.array ?? []) + ($0["intake_trace"]?.array ?? []) }
        let steps = e.intakeSteps + e.trace + (e.finalCase["steps"]?.array ?? e.caseSteps) + follow
        let roles = steps.filter { ($0["mode"]?.string ?? "").contains("mock") }.compactMap { $0["agent"]?.string ?? $0["role"]?.string ?? $0["step"]?.string ?? $0["block_id"]?.string }
        return Array(Set(roles)).sorted()
    }
}

// MARK: - N runs, all must agree

public enum RealAgreement {
    /// Everything a run is judged on, in a fixed order: each expectation (path ones included) with its verdict, each
    /// probe with its status, each invariant with its verdict. Messages are left out (real wording may differ).
    public static func signature(_ r: ScenarioRun) -> [String] {
        var out: [String] = []
        var seen: [String: Int] = [:]
        for f in r.expectations {
            let n = seen[f.id, default: 0]; seen[f.id] = n + 1
            out.append("expect \(f.id)#\(n) \(f.ok ? "held" : "broke")")
        }
        for p in r.probes where p.status != .recorded { out.append("probe \(p.probe) \(p.status.rawValue)") }
        for f in r.rules { out.append("invariant \(f.id) \(f.ok ? "held" : "broke")") }
        if case .skipped(let why) = r.result { out.append("skipped \(why)") }
        return out
    }

    public static func hash(_ sig: [String]) -> String { String(sha256Hex(Data(sig.joined(separator: "\n").utf8)).prefix(12)) }

    /// The N runs of one scenario as one result: pass or fail when they all agree, *unsteady* (with the first
    /// disagreement) when they do not, skipped when every run was skipped.
    public static func combine(_ runs: [ScenarioRun], cassettes: [TrialCassette?]) -> ScenarioRun {
        precondition(!runs.isEmpty)
        var out = runs[0]
        let sigs = runs.map(signature)
        out.realRuns = runs.enumerated().map { i, r in
            let c = i < cassettes.count ? cassettes[i] : nil
            return RealRunSummary(run: i + 1, result: r.result.label, signature: hash(sigs[i]), calls: c?.calls ?? 0,
                                  usd: ((c?.costUSD ?? 0) * 1_000_000).rounded() / 1_000_000, standInCalls: c?.entries.filter(\.standIn).count ?? 0)
        }
        out.seconds = runs.reduce(0) { $0 + $1.seconds }
        if runs.allSatisfy({ $0.result.isSkipped }) { return out }
        if let k = sigs.indices.dropFirst().first(where: { sigs[$0] != sigs[0] }) {
            let a = Set(sigs[0]), b = Set(sigs[k])
            let first = sigs[0].first { !b.contains($0) } ?? sigs[k].first { !a.contains($0) } ?? "the runs differ"
            let other = sigs[k].first { !a.contains($0) }
            out.result = .unsteady("run \(k + 1) of \(runs.count) disagrees with run 1: \(first)" + (other.map { " vs \($0)" } ?? ""))
            return out
        }
        // All agree: the verdict of run 1 on probes and invariants (never the baseline).
        let ok = out.expectations.allSatisfy(\.ok) && out.rules.allSatisfy(\.ok)
        if !out.result.isSkipped { out.result = ok ? .pass : .fail }
        out.baseline = .notCompared
        out.baselineDiff = []
        return out
    }
}

// MARK: - Estimate and budget (LAB-2571)

public struct RealEstimate: Equatable, Sendable {
    public struct Line: Equatable, Sendable {
        public var role: String
        public var calls: Int
        public var usdPerCall: Double
        public var secondsPerCall: Double
        public var slot: String
        public var standIn: Bool
        public var usd: Double { Double(calls) * usdPerCall }
    }
    public var scenarios: Int
    public var runs: Int
    public var lines: [Line]
    /// Model roles the scenarios call that have no slot (each makes its scenario skipped in real mode).
    public var unslotted: [String]
    public var problems: [String]
    public var usd: Double { (lines.reduce(0) { $0 + $1.usd } * 1_000_000).rounded() / 1_000_000 }
    public var seconds: Double { (lines.reduce(0) { $0 + Double($1.calls) * $1.secondsPerCall } * 1000).rounded() / 1000 }
    public var standIn: Bool { !lines.isEmpty && lines.allSatisfy(\.standIn) || lines.contains(where: \.standIn) }

    /// Seconds one answer takes, by slot kind (an estimate; measured runs replace it in the notes).
    public static func secondsPerCall(_ s: Slot) -> Double {
        switch s.kind {
        case .command: return 0.05
        case .localFile: return 1.0
        case .hosted: return 2.0
        case .standIn, .off, .fault: return 0
        }
    }

    public var text: String {
        var s = "estimate · \(scenarios) scenario(s) × \(runs) run(s): \(String(format: "$%.4f", usd)), about \(String(format: "%.0f", seconds)) s of model time"
        for l in lines { s += "\n  \(l.role): \(l.calls) call(s) × \(String(format: "$%.6f", l.usdPerCall)) (\(l.slot)\(l.standIn ? ", stand-in cost" : ""))" }
        if !unslotted.isEmpty { s += "\n  no real slot (these scenarios would be skipped in real mode): " + unslotted.joined(separator: ", ") }
        for p in problems { s += "\n  problem: \(p)" }
        return s
    }

    /// Counts the slot calls on one free dry pass: every slot the mode plugs in is swapped for a stand-in that answers
    /// from the recordings (nothing is called, nothing costs), so the calls are exactly the ones the real run makes on the
    /// recorded path. Then prices them with the plan's slots × `runs`. A hosted slot without `costPerCallUSD` cannot be
    /// estimated, so it is a problem (and nothing runs).
    public static func make(project: SystemProject, scenarios: [Scenario], plan: RealSlotPlan, mode: RunMode, runs: Int) -> RealEstimate {
        let slots = plan.slots(for: mode)
        var runner = ScenarioRunner(project: project, mode: .mixed)
        let sink = CassetteSink()
        runner.real = RealSetup(slots: slots.mapValues { _ in Slot(kind: .standIn) }, sink: sink)
        let dry = runner.run(scenarios)
        var calls: [String: Int] = [:], unslotted = Set<String>()
        for c in sink.book.cassettes { for e in c.entries { calls[e.role, default: 0] += runs } }
        if mode == .real { for r in dry.runs { if let e = r.evidence { unslotted.formUnion(RealSetup.mockedRoles(e) ?? []) } } }
        let engine = EmulatorEngine(project: project, stateDir: nil)
        func slotKey(_ role: String) -> String? { slots[role] != nil ? role : (slots[engine.agentRoleName(role)] != nil ? engine.agentRoleName(role) : nil) }
        var priced: [String: Int] = [:]
        for (role, n) in calls { if let k = slotKey(role) { priced[k, default: 0] += n } }
        calls = priced
        var problems: [String] = []
        let lines = calls.keys.sorted().map { role -> Line in
            let s = slots[role]!
            if s.kind == .hosted && s.costPerCallUSD == nil { problems.append("\(role) is hosted with no costPerCallUSD: give one, or it cannot be estimated") }
            return Line(role: role, calls: calls[role]!, usdPerCall: s.costPerCallUSD ?? 0, secondsPerCall: secondsPerCall(s), slot: s.pin ?? s.kind.rawValue,
                        standIn: plan.standIn || s.kind == .standIn)
        }
        return RealEstimate(scenarios: scenarios.count, runs: runs, lines: lines, unslotted: unslotted.sorted(), problems: problems)
    }
}

// MARK: - The real-mode suite

public struct RealSuiteRun: Sendable {
    public var suite: SuiteRun
    public var book: CassetteBook
    public var estimate: RealEstimate?
    public var acceptance: [SlotAcceptance]
    public var spentUSD: Double
    public var over: Bool
    /// The run did not start: the estimate is over budget, or a slot was not accepted.
    public var refused: String?
}

public struct RealModeRunner {
    public let project: SystemProject
    public var mode: RunMode
    public var plan: RealSlotPlan
    /// Real mode: 3 (`suites.yaml` `runs:` / `real_runs:`, `--runs N`). Mixed: 1.
    public var runs: Int
    public var budgetUSD: Double?
    public var budgetSeconds: Double?
    public var allInvariants = false
    /// Replay a stored run's cassettes instead of calling slots.
    public var replay: CassetteBook?
    public var stub: (@Sendable (_ run: Int, _ slot: Slot, _ role: String, _ input: JSONValue) -> Result<JSONValue, SlotError>?)?
    public var now: () -> Date = Date.init
    /// Skip the conformance check (a replay, which calls nothing).
    public var skipAcceptance = false

    public init(project: SystemProject, mode: RunMode, plan: RealSlotPlan, runs: Int? = nil) {
        self.project = project; self.mode = mode; self.plan = plan
        self.runs = mode == .real ? max(1, runs ?? 3) : 1
    }

    /// Accepts every slot the mode plugs in (fixtures), estimates, then runs: scenario by scenario, each `runs` times
    /// on fresh engines, metering dollars and seconds; over budget, the rest are skipped and `over` is set (exit 3).
    public func run(_ scenarios: [Scenario]) -> RealSuiteRun {
        let t0 = now()
        let slots = plan.slots(for: mode)
        let sink = CassetteSink()
        var acceptance: [SlotAcceptance] = []
        if replay == nil && !skipAcceptance {
            let r = SlotRunner()
            if let stub { r.stub = { s, role, input in stub(1, s, role, input) } }
            for (role, s) in slots.sorted(by: { $0.key < $1.key }) {
                if s.kind == .hosted && !RealSetup.hostedAllowedByEnvironment {
                    acceptance.append(SlotAcceptance(role: role, accepted: false, line: "hosted: \(RealSetup.hostedRefusal)", agreed: 0, total: 0))
                    continue
                }
                acceptance.append(SlotAcceptance.check(s, role: role, project: project, runner: r))
            }
        }
        func empty(_ why: String, estimate: RealEstimate?) -> RealSuiteRun {
            let skipped = scenarios.map { ScenarioRun(scenario: $0.id, mode: mode, target: .emulator, evidence: nil, outcome: nil, expectations: [], rules: [],
                                                      notCheckable: [], seconds: 0, result: .skipped(why)) }
            return RealSuiteRun(suite: SuiteRun(mode: mode, target: .emulator, runs: skipped, problems: [:], seconds: 0), book: CassetteBook(),
                                estimate: estimate, acceptance: acceptance, spentUSD: 0, over: why.hasPrefix("estimate"), refused: why)
        }
        if let bad = acceptance.first(where: { !$0.accepted }) { return empty("slot \(bad.role) not accepted: \(bad.line)", estimate: nil) }
        let estimate = replay == nil ? RealEstimate.make(project: project, scenarios: scenarios, plan: plan, mode: mode, runs: runs) : nil
        if let e = estimate {
            if let p = e.problems.first { return empty("not estimated: \(p)", estimate: e) }
            if let b = budgetUSD, e.usd > b { return empty("estimate \(String(format: "$%.4f", e.usd)) is over the budget \(String(format: "$%.4f", b)): not started", estimate: e) }
        }

        var results: [ScenarioRun] = []
        var spent = 0.0, over = false
        for s in scenarios {
            if over {
                results.append(ScenarioRun(scenario: s.id, mode: mode, target: .emulator, evidence: nil, outcome: nil, expectations: [], rules: [],
                                           notCheckable: [], seconds: 0, result: .skipped(TrialsCLI.overBudget)))
                continue
            }
            var each: [ScenarioRun] = [], cass: [TrialCassette?] = []
            for k in 1...runs {
                var runner = ScenarioRunner(project: project, mode: mode, parallel: false)
                var setup = RealSetup(slots: slots, sink: sink, run: k, replay: replay, allInvariants: allInvariants)
                setup.stub = stub
                runner.real = setup
                each.append(runner.run(s))
                cass.append(replay?.cassette(s.id, run: k) ?? sink.cassette(s.id, run: k))
            }
            let combined = mode == .real ? RealAgreement.combine(each, cassettes: cass) : {
                var r = each[0]
                r.realRuns = [RealRunSummary(run: 1, result: r.result.label, signature: RealAgreement.hash(RealAgreement.signature(r)),
                                             calls: cass[0]?.calls ?? 0, usd: ((cass[0]?.costUSD ?? 0) * 1_000_000).rounded() / 1_000_000,
                                             standInCalls: cass[0]?.entries.filter(\.standIn).count ?? 0)]
                return r
            }()
            results.append(combined)
            spent += cass.reduce(0) { $0 + ($1?.costUSD ?? 0) }
            if let b = budgetUSD, spent > b { over = true }
            if let b = budgetSeconds, now().timeIntervalSince(t0) > b { over = true }
        }
        let suite = SuiteRun(mode: mode, target: .emulator, runs: results, problems: [:], seconds: now().timeIntervalSince(t0))
        return RealSuiteRun(suite: suite, book: replay ?? sink.book, estimate: estimate, acceptance: acceptance,
                            spentUSD: (spent * 1_000_000).rounded() / 1_000_000, over: over, refused: nil)
    }
}
