import Foundation

// LAB-2644 · V2 F9 batch 3 (build plan item 60, gap analysis W7, F13) · Evals › Build › Watch: what watches a system
// once it runs. Three kinds of block on one canvas:
//   • a **drift watch** on a model slot (`<recipe>/<block>`): a stored baseline distribution of the slot's answers
//     (its label shares) against the same shares in the newest cases of the record, measured as a population
//     stability index (PSI) against a bar (0.20 by default: the usual "significant shift" line);
//   • a **shadow block**: a candidate model (a registry version, e.g. matcher v2) runs beside the live model on the
//     samples, and every disagreement is listed. The shadow has no output wire to anything but its own disagreement
//     list: it never ships, never writes, never reaches a case (`ShadowRule.problems` refuses any wire out of it);
//   • the **exam schedule**: schedule triggers that start an exam (`exam:<set>`), and exam-failed triggers that start a
//     recipe or Train when a scheduled exam fails. They are F9 batch 2's triggers (`triggers.yaml`), drawn here so the
//     schedule and what a failure starts sit next to the watches.
// The watches and shadows are a file, `evals/watch.yaml` (JSON-as-YAML, like every project file). The schedule is in
// `triggers.yaml`, so the Emulator's Triggers tab and this canvas edit the same file.

/// Counts per label (an answer's distribution).
public struct LabelDistribution: Equatable, Sendable {
    public var counts: [String: Int]
    public init(_ counts: [String: Int] = [:]) { self.counts = counts }
    public var total: Int { counts.values.reduce(0, +) }
    public var labels: [String] { counts.keys.sorted() }
    public func share(_ l: String) -> Double { total == 0 ? 0 : Double(counts[l] ?? 0) / Double(total) }
    public mutating func add(_ other: LabelDistribution) { for (k, v) in other.counts { counts[k, default: 0] += v } }
    /// "equivalent 62% · material 31% · unrelated 7%".
    public var line: String {
        total == 0 ? "no answers" : labels.map { "\($0) \(Int((share($0) * 100).rounded()))%" }.joined(separator: " · ")
    }
    public var json: JSONValue { .object(counts.mapValues { .number(Double($0)) }) }
    public init(json v: JSONValue?) { counts = (v?.object ?? [:]).compactMapValues { $0.double.map { Int($0) } } }
}

public enum DriftMetric {
    /// Population stability index: Σ (recent − baseline) · ln(recent / baseline) over the labels of either side, each
    /// share floored at `epsilon` so a label one side never saw stays finite. 0 = the same; 0.1 a small shift; 0.2 or
    /// more a significant one.
    public static func psi(baseline b: LabelDistribution, recent r: LabelDistribution, epsilon: Double = 0.001) -> Double {
        let labels = Set(b.counts.keys).union(r.counts.keys)
        return labels.reduce(0) { sum, l in
            let p = max(epsilon, b.share(l)), q = max(epsilon, r.share(l))
            return sum + (q - p) * log(q / p)
        }
    }

    /// Total variation distance: half the sum of the share differences (0 = the same, 1 = nothing in common).
    public static func tvd(baseline b: LabelDistribution, recent r: LabelDistribution) -> Double {
        Set(b.counts.keys).union(r.counts.keys).reduce(0) { $0 + abs(b.share($1) - r.share($1)) } / 2
    }
}

/// A drift watch on one model slot.
public struct DriftWatch: Equatable, Sendable, Identifiable {
    public var id: String
    /// `<recipe>/<block>`: the slot's block on the system map.
    public var target: String
    /// The agent whose answers are counted (the step's `agent`), e.g. `matcher`.
    public var agent: String
    /// PSI at or above this is drift.
    public var bar: Double
    /// How many of the newest cases that ran the slot are counted.
    public var window: Int
    /// Fewer cases than this in the window: "too few to say".
    public var minimum: Int
    public var baseline: LabelDistribution?
    public var baselineCases: Int
    public var baselineFrom: String?
    public var baselineAt: String?

    public init(id: String, target: String, agent: String, bar: Double = 0.2, window: Int = 20, minimum: Int = 3, baseline: LabelDistribution? = nil,
                baselineCases: Int = 0, baselineFrom: String? = nil, baselineAt: String? = nil) {
        self.id = id; self.target = target; self.agent = agent; self.bar = bar; self.window = window; self.minimum = minimum
        self.baseline = baseline; self.baselineCases = baselineCases; self.baselineFrom = baselineFrom; self.baselineAt = baselineAt
    }

    public var recipe: String { String(target.split(separator: "/").first ?? "") }
    public var block: String { String(target.split(separator: "/").dropFirst().joined(separator: "/")) }
}

/// What a drift watch reads on the record now.
public struct DriftReading: Equatable, Sendable {
    public enum Verdict: String, Sendable { case holds, drifted, noBaseline = "no baseline", tooFew = "too few cases" }
    public var watch: String
    public var recent: LabelDistribution
    public var cases: Int
    public var psi: Double?
    public var tvd: Double?
    public var verdict: Verdict
    public var bar: Double

    /// "PSI 0.03 < 0.20 · holds (12 cases)".
    public var chip: String {
        switch verdict {
        case .noBaseline: return "no baseline yet"
        case .tooFew: return "\(cases) case\(cases == 1 ? "" : "s"): too few"
        default: return "PSI \(String(format: "%.2f", psi ?? 0)) \(verdict == .holds ? "<" : "≥") \(String(format: "%.2f", bar))"
        }
    }
    public var line: String {
        switch verdict {
        case .noBaseline: return "\(watch): set a baseline first (it is taken from the record's newest cases)"
        case .tooFew: return "\(watch): \(cases) recent case\(cases == 1 ? "" : "s") ran the slot; at least a few are needed to say"
        case .holds: return "\(watch) holds: \(chip) over \(cases) cases · now \(recent.line)"
        case .drifted: return "\(watch) drifted: \(chip) over \(cases) cases · now \(recent.line)"
        }
    }
}

/// A candidate model run beside a live one on the samples. It has no output but its disagreement list.
public struct ShadowBlock: Equatable, Sendable, Identifiable {
    public var id: String
    /// `<recipe>/<block>`: the live model it runs beside.
    public var beside: String
    /// The live model's agent (whose recorded answers are the incumbent's).
    public var agent: String
    /// A registry version: `matcher v2`.
    public var candidate: String
    /// `samples` (the requests in `data/requests/` that carry a docket pair) or `dockets` (every docket in the project).
    public var on: String
    public init(id: String, beside: String, agent: String, candidate: String, on: String = "samples") {
        self.id = id; self.beside = beside; self.agent = agent; self.candidate = candidate; self.on = on
    }
    public var candidateName: String { String(candidate.split(separator: " ").first ?? "") }
    public var candidateVersion: Int? { candidate.split(separator: " ").last.flatMap { Int($0.drop { $0 == "v" }) } }
}

/// One pair the two models answered.
public struct ShadowPair: Equatable, Sendable, Identifiable {
    public var id: String { "\(sample)·\(index)" }
    public var sample: String
    public var docket: String
    public var index: Int
    public var old: String
    public var new: String
    public var incumbent: String
    public var candidate: String
    public var agrees: Bool { incumbent == candidate }
}

/// A shadow run: answers side by side, never shipped.
public struct ShadowRun: Equatable, Sendable {
    public var shadow: String
    public var candidate: String
    public var samples: [String]
    public var pairs: [ShadowPair]
    /// Pairs the incumbent's record had no answer for (left out, never invented).
    public var noIncumbent: Int
    /// Writes, cases and promotions the shadow made. Always 0: kept so the proof is on the result itself.
    public var writes: Int
    public var refused: String?

    public var agreement: Rate { Rate(pairs.filter(\.agrees).count, pairs.count) }
    public var disagreements: [ShadowPair] { pairs.filter { !$0.agrees } }
    /// "7 of 108 disagree".
    public var chip: String { refused != nil ? "not run" : "\(disagreements.count) of \(pairs.count) disagree" }
    public var line: String {
        if let r = refused { return r }
        return "\(candidate) beside the live model on \(samples.joined(separator: ", ")): agrees \(agreement.line) · \(disagreements.count) disagreement\(disagreements.count == 1 ? "" : "s") listed · never shipped, 0 writes"
    }
}

/// A shadow block never feeds anything but its own disagreement list (no write, no next stage, no Ship).
public enum ShadowRule {
    public static let check = "W1"
    /// Wires leaving a block marked `shadow` for anything but a `disagreements` sink.
    public static func problems(_ g: Graph) -> [CanvasProblem] {
        let shadows = Set(g.blocks.filter { $0.properties["shadow"]?.bool == true }.map(\.id))
        return g.wires.filter { shadows.contains($0.from.block) && g.block($0.to.block)?.properties["sink"]?.string != "disagreements" }.map { w in
            CanvasProblem(check: check, at: [.wire(w.id), .block(w.from.block)],
                          message: "a shadow block never ships: \(w.from.block) can feed only its disagreement list, not \(w.to.block)", key: w.id)
        }
    }
}

public struct WatchDesign: Equatable, Sendable {
    public static let file = "evals/watch.yaml"
    public static let formatVersion = 1

    public var watches: [DriftWatch]
    public var shadows: [ShadowBlock]
    /// The project's triggers (the exam schedule is the part that starts or answers an exam).
    public var triggers: TriggerDesign
    /// Model slots a watch or shadow can sit on: `<recipe>/<block>` → agent.
    public var slots: [String: String]
    /// Registry versions (`matcher v2`).
    public var versions: [String]
    public var readOnly: Bool
    public var projectName: String
    /// Is `evals/watch.yaml` on disk (else the defaults are drawn, not written)?
    public var written: Bool

    public struct Refusal: Error, LocalizedError, Equatable { public var message: String; public var errorDescription: String? { message } }

    public init(watches: [DriftWatch], shadows: [ShadowBlock], triggers: TriggerDesign, slots: [String: String], versions: [String],
                readOnly: Bool = false, projectName: String = "", written: Bool = false) {
        self.watches = watches; self.shadows = shadows; self.triggers = triggers; self.slots = slots; self.versions = versions
        self.readOnly = readOnly; self.projectName = projectName; self.written = written
    }

    // MARK: The exam schedule (triggers)

    /// Schedule triggers that start an exam.
    public var schedule: [Trigger] { triggers.triggers.filter { $0.kind == .schedule && $0.starts.hasPrefix("exam:") } }
    /// Exam-failed triggers (what a failed exam starts).
    public var onFail: [Trigger] { triggers.triggers.filter { $0.kind == .examFailed } }

    // MARK: Reading

    /// Model slots: every recipe block played by a model (a small model or a language model) whose role names an agent.
    public static func modelSlots(project: String) -> [String: String] {
        var out: [String: String] = [:]
        for rel in ProjectCheck.recipeFiles(project) {
            guard let g = try? ProjectCheck.graph(project, rel) else { continue }
            let rid = g.settings["recipe"]?.string ?? g.settings["id"]?.string ?? ((rel as NSString).lastPathComponent as NSString).deletingPathExtension
            for b in g.blocks where [.small, .lm, .agent].contains(b.kind) {
                guard let role = b.typeRef?.name else { continue }
                out["\(rid)/\(b.id)"] = g.role(role)?.agent ?? b.typeRef?.agent ?? role
            }
        }
        return out
    }

    public static func load(project: String, readOnly: Bool? = nil) -> WatchDesign {
        let sys = SystemProjectChecks.read(project, "system.yaml")
        let ro = readOnly ?? (sys?["read_only"]?.bool ?? false)
        let trig = TriggerDesign.load(project: project, readOnly: ro)
        let slots = modelSlots(project: project)
        let reg = PipelineRunner.registry(project: project).all()
        let versions = reg.sorted { ($0.name, $0.version) < ($1.name, $1.version) }.map { "\($0.name) v\($0.version)" }
        let name = sys?["name"]?.string ?? (project as NSString).lastPathComponent
        if let saved = SystemProjectChecks.read(project, file) {
            let ws = (saved["watches"]?.array ?? []).compactMap { w -> DriftWatch? in
                guard let id = w["id"]?.string, let t = w["target"]?.string else { return nil }
                let b = w["baseline"]
                return DriftWatch(id: id, target: t, agent: w["agent"]?.string ?? slots[t] ?? "", bar: w["bar"]?.double ?? 0.2,
                                  window: Int(w["window"]?.double ?? 20), minimum: Int(w["minimum"]?.double ?? 3),
                                  baseline: b?["counts"].map { LabelDistribution(json: $0) }, baselineCases: Int(b?["cases"]?.double ?? 0),
                                  baselineFrom: b?["from"]?.string, baselineAt: b?["at"]?.string)
            }
            let ss = (saved["shadows"]?.array ?? []).compactMap { s -> ShadowBlock? in
                guard let id = s["id"]?.string, let b = s["beside"]?.string, let c = s["candidate"]?.string else { return nil }
                return ShadowBlock(id: id, beside: b, agent: s["agent"]?.string ?? slots[b] ?? "", candidate: c, on: s["on"]?.string ?? "samples")
            }
            return WatchDesign(watches: ws, shadows: ss, triggers: trig, slots: slots, versions: versions, readOnly: ro, projectName: name, written: true)
        }
        // Defaults (drawn, not written): a drift watch on the first classic model slot (the matcher in Acme), and a
        // shadow beside it when the registry holds a newer version of that model than v1.
        var ws: [DriftWatch] = [], ss: [ShadowBlock] = []
        let classic = slots.keys.sorted().first { slots[$0] == "matcher" } ?? slots.keys.sorted().first
        if let t = classic, let a = slots[t] {
            ws.append(DriftWatch(id: "\(a)-drift", target: t, agent: a))
            if let v = reg.filter({ $0.name == a && $0.version > 1 }).max(by: { $0.version < $1.version }) {
                ss.append(ShadowBlock(id: "\(a)-v\(v.version)-shadow", beside: t, agent: a, candidate: "\(a) v\(v.version)"))
            }
        }
        return WatchDesign(watches: ws, shadows: ss, triggers: trig, slots: slots, versions: versions, readOnly: ro, projectName: name)
    }

    public func watch(_ id: String) -> DriftWatch? { watches.first { $0.id == id } }
    public func shadow(_ id: String) -> ShadowBlock? { shadows.first { $0.id == id } }

    // MARK: Problems and edits

    public var problems: [String] {
        var out: [String] = []
        for w in watches {
            if slots[w.target] == nil { out.append("\(w.id) watches \(w.target), which is not a model slot in this project") }
            if !(0.01...2).contains(w.bar) { out.append("\(w.id)'s bar is a PSI between 0.01 and 2") }
            if w.window < w.minimum { out.append("\(w.id) counts \(w.window) cases, fewer than its minimum \(w.minimum)") }
        }
        for s in shadows {
            if slots[s.beside] == nil { out.append("\(s.id) runs beside \(s.beside), which is not a model slot in this project") }
            if !versions.contains(s.candidate) { out.append("\(s.id)'s candidate \(s.candidate) is not in the registry (train it first)") }
            if s.candidateName != s.agent { out.append("\(s.id): \(s.candidate) is not a version of \(s.agent), the model it runs beside") }
        }
        out += ShadowRule.problems(graph()).map(\.message)
        out += triggers.problems
        out += driftTriggerProblems   // LAB-2797
        let ids = watches.map(\.id) + shadows.map(\.id)
        for d in Set(ids) where ids.filter({ $0 == d }).count > 1 { out.append("two watches are called \(d)") }
        return out
    }

    func guardWritable() throws {
        if readOnly { throw Refusal(message: "\(projectName) is read-only: copy it to a project of your own to add watches") }
    }

    @discardableResult
    public mutating func addWatch(on target: String) throws -> String {
        try guardWritable()
        guard let a = slots[target] else { throw Refusal(message: "\(target) is not a model slot: a drift watch sits on a block a model plays") }
        var id = "\(a)-drift", n = 2
        while watch(id) != nil || shadow(id) != nil { id = "\(a)-drift-\(n)"; n += 1 }
        watches.append(DriftWatch(id: id, target: target, agent: a))
        written = true
        return id
    }

    public mutating func updateWatch(_ id: String, _ change: (inout DriftWatch) -> Void) throws {
        try guardWritable()
        guard let i = watches.firstIndex(where: { $0.id == id }) else { throw Refusal(message: "no watch \(id)") }
        var w = watches[i]
        change(&w)
        if !(0.01...2).contains(w.bar) { throw Refusal(message: "a drift bar is a PSI between 0.01 and 2 (0.10 small, 0.20 significant)") }
        if w.window < max(1, w.minimum) { throw Refusal(message: "the window counts at least \(max(1, w.minimum)) cases") }
        watches[i] = w
        written = true
    }

    @discardableResult
    public mutating func addShadow(beside target: String, candidate: String) throws -> String {
        try guardWritable()
        guard let a = slots[target] else { throw Refusal(message: "\(target) is not a model slot: a shadow runs beside a model") }
        guard versions.contains(candidate) else { throw Refusal(message: "\(candidate) is not in the registry: Train registers a version before it can shadow") }
        guard candidate.hasPrefix(a + " ") else { throw Refusal(message: "\(candidate) is not a version of \(a): a shadow runs a candidate for the same slot") }
        var id = candidate.replacingOccurrences(of: " ", with: "-") + "-shadow", n = 2
        while watch(id) != nil || shadow(id) != nil { id = candidate.replacingOccurrences(of: " ", with: "-") + "-shadow-\(n)"; n += 1 }
        shadows.append(ShadowBlock(id: id, beside: target, agent: a, candidate: candidate))
        written = true
        return id
    }

    public mutating func remove(_ id: String) throws {
        try guardWritable()
        let before = watches.count + shadows.count
        watches.removeAll { $0.id == id }; shadows.removeAll { $0.id == id }
        if watches.count + shadows.count == before { throw Refusal(message: "no watch \(id)") }
        written = true
    }

    /// Adds a scheduled exam (a schedule trigger that starts `exam:<set>`) to `triggers.yaml`'s design.
    @discardableResult
    public mutating func scheduleExam(_ set: String, cron: String = "0 2 * * *", timeZone: String? = nil) throws -> String {
        try guardWritable()
        guard triggers.examSets.contains(set) else { throw TriggerDesign.Refusal(message: "\(set) is not an exam set in evals/sets/") }
        let id = try triggers.add(.schedule, starts: "exam:\(set)")
        try triggers.update(id) { $0.settings["cron"] = .string(cron); $0.request = nil; $0.timeZone = timeZone }
        return id
    }

    /// What a failed exam starts (an exam-failed trigger).
    @discardableResult
    public mutating func onExamFail(_ set: String, starts: String) throws -> String {
        try guardWritable()
        let id = try triggers.add(.examFailed, starts: starts)
        try triggers.update(id) { $0.settings["set"] = .string(set) }
        return id
    }

    // MARK: The file

    public var json: JSONValue {
        .object([
            "format": .number(Double(Self.formatVersion)),
            "watches": .array(watches.map { w in
                var o: [String: JSONValue] = ["id": .string(w.id), "kind": "drift", "target": .string(w.target), "agent": .string(w.agent),
                                              "metric": "psi", "bar": .number(w.bar), "window": .number(Double(w.window)), "minimum": .number(Double(w.minimum))]
                if let b = w.baseline {
                    var bo: [String: JSONValue] = ["counts": b.json, "cases": .number(Double(w.baselineCases))]
                    if let f = w.baselineFrom { bo["from"] = .string(f) }
                    if let a = w.baselineAt { bo["at"] = .string(a) }
                    o["baseline"] = .object(bo)
                }
                return .object(o)
            }),
            "shadows": .array(shadows.map { s in
                .object(["id": .string(s.id), "beside": .string(s.beside), "agent": .string(s.agent), "candidate": .string(s.candidate),
                         "on": .string(s.on), "ships": false, "writes": false])
            }),
        ])
    }

    /// Writes `evals/watch.yaml` (when anything was set) and `triggers.yaml` (the schedule), and their manifest entries.
    @discardableResult
    public func save(project: String) throws -> [String] {
        try guardWritable()
        if let p = problems.first { throw Refusal(message: "the watches would not hold together: \(p)") }
        var out: [String] = []
        if written {
            let url = URL(fileURLWithPath: project).appendingPathComponent(Self.file)
            let data = try BuildPlaceFiles.data(json)
            if (try? Data(contentsOf: url)) != data {
                try BuildPlaceFiles.write(json, project: project, rel: Self.file)
                try ProjectManifest.refresh(project: project, paths: [Self.file],
                                            added: [Self.file: .init(path: Self.file, dataClass: "synthetic", source: "written in One Roof's Watch workbench", licence: "same as One Roof")])
                out.append(Self.file)
            }
        }
        out += try triggers.save(project: project)
        return out
    }

    // MARK: The canvas

    public static func slotBlock(_ t: String) -> BlockID { "slot:\(t)" }
    public static func watchBlock(_ id: String) -> BlockID { "watch:\(id)" }
    public static func shadowBlock(_ id: String) -> BlockID { "shadow:\(id)" }
    public static func sinkBlock(_ id: String) -> BlockID { "disagreements:\(id)" }
    public static func judgeBlock(_ id: String) -> BlockID { "judge:\(id)" }
    public static func examBlock(_ set: String) -> BlockID { "exam:\(set)" }

    /// SLOTS on the left (the live models watched), WATCHES and SHADOW in the middle, THE EXAM SCHEDULE below: schedule
    /// triggers → exam sets → what a failure starts. Chips carry the latest reading, shadow result and trigger sentences.
    public func graph(readings: [String: DriftReading] = [:], shadowRuns: [String: ShadowRun] = [:], judgements: [String: ShadowJudgement] = [:]) -> Graph {
        var blocks: [Block] = [], wires: [GraphWire] = [], frames: [GraphFrame] = []
        func blk(_ id: String, _ kind: BlockKind, _ label: String, _ sub: String, ins: [String] = [], outs: [String] = [], part: TypeRef.Part = .data,
                 props: [String: JSONValue] = [:]) -> Block {
            Block(id: id, kind: kind, typeRef: TypeRef(part, id, inputs: ins, outputs: outs,
                                                       inputDecls: Dictionary(uniqueKeysWithValues: ins.map { ($0, PortDecl(.any)) }),
                                                       outputDecls: Dictionary(uniqueKeysWithValues: outs.map { ($0, PortDecl(.any)) })),
                  label: label, sub: sub, properties: props)
        }
        func wire(_ id: String, _ a: BlockID, _ ap: String, _ b: BlockID, _ bp: String, chip: String? = nil) {
            var w = GraphWire(id: id, from: PortRef(a, ap), to: PortRef(b, bp))
            if let chip { w.properties["chip"] = .string(chip) }
            wires.append(w)
        }
        let watched = Array(Set(watches.map(\.target) + shadows.map(\.beside))).sorted()
        for t in watched {
            blocks.append(blk(Self.slotBlock(t), .small, t.split(separator: "/").last.map(String.init) ?? t, "live model · \(slots[t] ?? "?") · \(t.split(separator: "/").first ?? "")",
                              outs: ["answers", "inputs"], part: .role))
        }
        frames.append(GraphFrame(id: "lane:slots", kind: .lane, members: watched.map(Self.slotBlock), properties: ["title": "LIVE MODEL SLOTS"]))
        for w in watches {
            let r = readings[w.id]
            blocks.append(blk(Self.watchBlock(w.id), .code, "drift · \(w.agent)",
                              w.baseline.map { _ in "PSI bar \(String(format: "%.2f", w.bar)) · last \(w.window) cases" } ?? "no baseline yet",
                              ins: ["answers"], outs: driftTriggers(for: w.id).isEmpty ? [] : ["drifted"], props: ["watch": "drift"]))
            wire("w.\(w.id)", Self.slotBlock(w.target), "answers", Self.watchBlock(w.id), "answers", chip: r?.chip ?? (w.baseline == nil ? "no baseline yet" : "not read yet"))
        }
        // LAB-2797 · what a drift starts: each `watch_drifted` trigger, wired from the watches it names, to its target.
        var driftMembers: [BlockID] = []
        for t in triggers.triggers where t.kind == .watchDrifted {
            let tb = TriggerDesign.triggerBlock(t.id), target = TriggerDesign.targetBlock(t.starts)
            blocks.append(blk(tb, .gate, t.id, t.sentence, ins: ["drifted"], outs: ["starts"], part: .gate, props: ["on_drift": true]))
            driftMembers.append(tb)
            for w in watches where t.settings["watch"]?.string == "any" || t.settings["watch"]?.string == w.id {
                wire("drift:\(w.id)>\(t.id)", Self.watchBlock(w.id), "drifted", tb, "drifted", chip: "drifts past \(String(format: "%.2f", w.bar))")
            }
            if !blocks.contains(where: { $0.id == target }) {
                blocks.append(blk(target, t.starts.hasPrefix("recipe:") ? .agent : .small, TriggerDesign.targetTitle(t.starts), "starts on a drift", ins: ["start"]))
                driftMembers.append(target)
            }
            wire("starts:\(t.id)", tb, "starts", target, "start")
        }
        frames.append(GraphFrame(id: "lane:watches", kind: .lane, members: watches.map { Self.watchBlock($0.id) }, properties: ["title": "WATCHES · DRIFT"]))
        if !driftMembers.isEmpty { frames.append(GraphFrame(id: "lane:ondrift", kind: .lane, members: driftMembers, properties: ["title": "ON DRIFT · TRIGGERS", "short": "ON DRIFT"])) }
        var shadowMembers: [BlockID] = []
        for s in shadows {
            let run = shadowRuns[s.id]
            blocks.append(blk(Self.shadowBlock(s.id), .small, "shadow · \(s.candidate)", "beside \(s.agent) on \(s.on) · never ships",
                              ins: ["inputs"], outs: ["answers"], part: .role, props: ["shadow": true]))
            blocks.append(blk(Self.sinkBlock(s.id), .data, "disagreements", run.map { "\($0.disagreements.count) to look at" } ?? "not run yet",
                              ins: ["answers"], props: ["sink": "disagreements"]))
            wire("s.\(s.id)", Self.slotBlock(s.beside), "inputs", Self.shadowBlock(s.id), "inputs", chip: "beside, on \(s.on)")
            wire("d.\(s.id)", Self.shadowBlock(s.id), "answers", Self.sinkBlock(s.id), "answers", chip: run?.chip ?? "not run yet")
            shadowMembers += [Self.shadowBlock(s.id), Self.sinkBlock(s.id)]
            // LAB-2797 · the judge reads the disagreement list (it never reaches a write or Ship either).
            if let j = judgements[s.id] {
                blocks[blocks.count - 1].typeRef = TypeRef(.data, Self.sinkBlock(s.id), inputs: ["answers"], outputs: ["judge"],
                                                           inputDecls: ["answers": PortDecl(.any)], outputDecls: ["judge": PortDecl(.any)])
                blocks.append(blk(Self.judgeBlock(s.id), .lm, "judge · disagreements", j.trusted ? "trusted · \(j.trust.line)" : "not trusted yet · \(j.trust.line)",
                                  ins: ["pairs"], part: .role, props: ["judge": true]))
                wire("j.\(s.id)", Self.sinkBlock(s.id), "judge", Self.judgeBlock(s.id), "pairs", chip: j.chip)
                shadowMembers.append(Self.judgeBlock(s.id))
            }
        }
        if !shadows.isEmpty { frames.append(GraphFrame(id: "zone:shadow", kind: .lane, members: shadowMembers, properties: ["title": "SHADOW · NEVER SHIPS · NEVER WRITES"])) }
        // The exam schedule: schedule → exam set → (on fail) → what it starts.
        let sched = schedule, fails = onFail
        let sets = Array(Set(sched.map { String($0.starts.dropFirst(5)) } + fails.compactMap { $0.settings["set"]?.string })).sorted()
        for t in sched { blocks.append(blk(TriggerDesign.triggerBlock(t.id), .gate, t.id, t.sentence, outs: ["starts"], part: .gate)) }
        for s in sets { blocks.append(blk(Self.examBlock(s), .gate, "exam · \(s)", "golden set \(s)", ins: ["start"], outs: ["failed"], part: .gate)) }
        for t in sched { wire("starts:\(t.id)", TriggerDesign.triggerBlock(t.id), "starts", Self.examBlock(String(t.starts.dropFirst(5))), "start", chip: t.sentence) }
        var targets: [String] = []
        for t in fails {
            blocks.append(blk(TriggerDesign.triggerBlock(t.id), .small, t.id, "exam failed → \(TriggerDesign.targetTitle(t.starts))", ins: ["failed"], outs: ["starts"]))
            if let s = t.settings["set"]?.string, sets.contains(s) { wire("fail:\(t.id)", Self.examBlock(s), "failed", TriggerDesign.triggerBlock(t.id), "failed", chip: "fails its bar") }
            if !targets.contains(t.starts) && !blocks.contains(where: { $0.id == TriggerDesign.targetBlock(t.starts) }) {   // LAB-2797: a drift may draw it first
                targets.append(t.starts)
                blocks.append(blk(TriggerDesign.targetBlock(t.starts), t.starts.hasPrefix("recipe:") ? .agent : .small, TriggerDesign.targetTitle(t.starts), "starts on a failed exam", ins: ["start"]))
            }
            wire("starts:\(t.id)", TriggerDesign.triggerBlock(t.id), "starts", TriggerDesign.targetBlock(t.starts), "start")
        }
        frames.append(GraphFrame(id: "lane:schedule", kind: .lane, members: sched.map { TriggerDesign.triggerBlock($0.id) } + sets.map(Self.examBlock)
                                 + fails.map { TriggerDesign.triggerBlock($0.id) } + targets.map(TriggerDesign.targetBlock), properties: ["title": "EXAM SCHEDULE · TRIGGERS"]))
        return Graph(blocks: blocks, wires: wires, frames: frames, settings: ["watch": .string(projectName)])
    }

    public func layout() -> GraphLayout {
        var pos: [BlockID: GraphPoint] = [:]
        let watched = Array(Set(watches.map(\.target) + shadows.map(\.beside))).sorted()
        for (i, t) in watched.enumerated() { pos[Self.slotBlock(t)] = GraphPoint(x: 0, y: Double(i) * 120) }
        for (i, w) in watches.enumerated() { pos[Self.watchBlock(w.id)] = GraphPoint(x: 400, y: Double(i) * 100) }
        let shadowTop = Double(max(1, watches.count)) * 100 + 30
        for (i, s) in shadows.enumerated() {
            pos[Self.shadowBlock(s.id)] = GraphPoint(x: 400, y: shadowTop + Double(i) * 100)
            pos[Self.sinkBlock(s.id)] = GraphPoint(x: 780, y: shadowTop + Double(i) * 100)
            pos[Self.judgeBlock(s.id)] = GraphPoint(x: 1160, y: shadowTop + Double(i) * 100)
        }
        // LAB-2797 · drift triggers right of the watches, their targets beyond.
        var dy = 0.0, placed: Set<BlockID> = []
        for t in triggers.triggers where t.kind == .watchDrifted {
            pos[TriggerDesign.triggerBlock(t.id)] = GraphPoint(x: 780, y: dy)
            let target = TriggerDesign.targetBlock(t.starts)
            if placed.insert(target).inserted { pos[target] = GraphPoint(x: 1160, y: dy) }
            dy += 100
        }
        let top = shadowTop + Double(max(1, shadows.count)) * 100 + 60
        let sched = schedule, fails = onFail
        let sets = Array(Set(sched.map { String($0.starts.dropFirst(5)) } + fails.compactMap { $0.settings["set"]?.string })).sorted()
        for (i, t) in sched.enumerated() { pos[TriggerDesign.triggerBlock(t.id)] = GraphPoint(x: 0, y: top + Double(i) * 96) }
        for (i, s) in sets.enumerated() { pos[Self.examBlock(s)] = GraphPoint(x: 400, y: top + Double(i) * 96) }
        var targets: [String] = []
        for (i, t) in fails.enumerated() {
            pos[TriggerDesign.triggerBlock(t.id)] = GraphPoint(x: 780, y: top + Double(i) * 96)
            if !targets.contains(t.starts) && pos[TriggerDesign.targetBlock(t.starts)] == nil { targets.append(t.starts); pos[TriggerDesign.targetBlock(t.starts)] = GraphPoint(x: 1160, y: top + Double(targets.count - 1) * 96) }
        }
        return GraphLayout(positions: pos)
    }
}

// MARK: - Running on the emulator

public enum WatchRunner {
    /// The agent's answer distribution in a case: the matcher's `stats.counts` (labels per scored pair), else the
    /// step's `result` (ok, escalate …) counted once.
    static func distribution(of step: JSONValue) -> LabelDistribution {
        if let c = step["output"]?["stats"]?["counts"]?.object, !c.isEmpty {
            return LabelDistribution(c.compactMapValues { $0.double.map { Int($0) } })
        }
        return LabelDistribution([step["result"]?.string ?? "ok": 1])
    }

    /// The newest cases (up to `window`) in which the watched block ran, summed.
    public static func recent(_ w: DriftWatch, engine: EmulatorEngine, window: Int? = nil) -> (dist: LabelDistribution, cases: Int) {
        let ids = (engine.call("GET", "/cases?limit=500")["cases"]?.array ?? []).compactMap { $0["id"]?.string ?? $0["case_id"]?.string }   // newest first
        var d = LabelDistribution(), n = 0
        for id in ids {
            if n >= (window ?? w.window) { break }
            let c = engine.call("GET", "/cases/\(id)")
            guard c["recipe"]?.string == w.recipe || w.recipe.isEmpty else { continue }
            let steps = (c["steps"]?.array ?? []).filter { ($0["block_id"]?.string == w.block || $0["role"]?.string == w.block) && ($0["agent"]?.string ?? w.agent) == w.agent }
            guard !steps.isEmpty else { continue }
            for s in steps { d.add(distribution(of: s)) }
            n += 1
        }
        return (d, n)
    }

    public static func read(_ w: DriftWatch, engine: EmulatorEngine) -> DriftReading {
        let (d, n) = recent(w, engine: engine)
        guard let b = w.baseline, b.total > 0 else { return DriftReading(watch: w.id, recent: d, cases: n, psi: nil, tvd: nil, verdict: .noBaseline, bar: w.bar) }
        guard n >= w.minimum, d.total > 0 else { return DriftReading(watch: w.id, recent: d, cases: n, psi: nil, tvd: nil, verdict: .tooFew, bar: w.bar) }
        let psi = DriftMetric.psi(baseline: b, recent: d)
        return DriftReading(watch: w.id, recent: d, cases: n, psi: psi, tvd: DriftMetric.tvd(baseline: b, recent: d), verdict: psi >= w.bar ? .drifted : .holds, bar: w.bar)
    }

    /// The baseline from the record's newest cases (the window), with where and when it was taken.
    public static func baseline(_ w: DriftWatch, engine: EmulatorEngine, at date: Date = Date()) throws -> DriftWatch {
        let (d, n) = recent(w, engine: engine)
        guard n > 0, d.total > 0 else { throw WatchDesign.Refusal(message: "no case in the record ran \(w.target) yet: run a few samples first") }
        var out = w
        out.baseline = d; out.baselineCases = n
        out.baselineFrom = "\(engine.project.name) record · newest \(n) case\(n == 1 ? "" : "s")"
        out.baselineAt = ISO8601DateFormatter().string(from: date)
        return out
    }

    /// The candidate's weights from the registry (`train/models/<name>-v<n>/weights.json`).
    public static func candidateModel(_ s: ShadowBlock, project: String) -> ClassicMatcherModel? {
        let reg = PipelineRunner.registry(project: project).all()
        guard let v = reg.first(where: { $0.name == s.candidateName && $0.version == s.candidateVersion }), v.artifact.hasSuffix(".json") else { return nil }
        let path = (project as NSString).appendingPathComponent(v.artifact)
        return (try? Data(contentsOf: URL(fileURLWithPath: path))).flatMap { try? JSONDecoder().decode(ClassicMatcherModel.self, from: $0) }
    }

    /// The dockets a shadow runs on: the samples' docket pairs (`on: samples`) or every docket (`on: dockets`).
    public static func dockets(_ s: ShadowBlock, engine: EmulatorEngine) -> [(sample: String, docket: String)] {
        if s.on == "dockets" { return engine.dockets().map { ($0, $0) } }
        return engine.project.requests.compactMap { r -> (String, String)? in
            guard let id = r["id"]?.string, let ref = r["attachments"]?.array.first(where: { $0["kind"]?.string == "docket_pair" })?["ref"]?.string else { return nil }
            return (id, ref)
        }.sorted { $0.0 < $1.0 }
    }

    /// Runs the candidate beside the live model on the samples: every aligned pair answered by both, the incumbent from
    /// its record (its recordings: what the live model said), the candidate in process. Nothing is written, no case is
    /// opened, no slot is changed, nothing is promoted.
    public static func shadow(_ s: ShadowBlock, engine: EmulatorEngine, project: String) -> ShadowRun {
        var run = ShadowRun(shadow: s.id, candidate: s.candidate, samples: [], pairs: [], noIncumbent: 0, writes: 0, refused: nil)
        guard let model = candidateModel(s, project: project) else {
            run.refused = "\(s.candidate) has no weights in train/registry.json: train it in Train first"
            return run
        }
        for (sample, ref) in dockets(s, engine: engine) {
            guard let p = engine.docketPair(ref) else { continue }
            run.samples.append(sample)
            let old = Provisions.parse(p.old), new = Provisions.parse(p.new)
            var i = 0
            _ = Aligner.align(old: old, new: new) { o, n in
                guard let r = engine.recordings.find(role: s.agent, key: Aligner.pairKey(old: o, new: n)), let sc = PairScore(r.output) else {
                    run.noIncumbent += 1
                    return nil
                }
                let inc = sc.unrelated >= max(sc.equivalent, sc.material) ? "unrelated" : sc.change
                let cand = model.predict(old: o.body, new: n.body).label
                run.pairs.append(ShadowPair(sample: sample, docket: ref, index: i, old: String(o.body.prefix(160)), new: String(n.body.prefix(160)), incumbent: inc, candidate: cand))
                i += 1
                return nil
            }
        }
        if run.samples.isEmpty { run.refused = "no sample carries a docket pair for \(s.agent) to answer" }
        return run
    }

    /// One scheduled exam that ran.
    public struct ExamFire: Equatable, Sendable {
        public var trigger: String
        public var set: String
        public var results: [ExamRunPlan.Result]
        public var failed: Bool
        /// What the failure started (exam-failed triggers), if it failed.
        public var started: [TriggerFire]
    }

    /// Runs the exams due on the clock (schedule triggers that start `exam:<set>`), keeps each result in the exam-run
    /// plan, and when one fails its bar fires the exam-failed triggers for that set (a recipe runs on the emulator,
    /// Train is queued).
    public static func runDueExams(_ d: WatchDesign, now: Date, lastFired: [String: Date], engine: EmulatorEngine, project: SystemProject,
                                   plan: inout ExamRunPlan) -> [ExamFire] {
        let due = d.triggers.due(TriggerInputs(now: now, lastFired: lastFired)).filter { $0.trigger.kind == .schedule && $0.trigger.starts.hasPrefix("exam:") }
        var out: [ExamFire] = []
        for (t, _) in due {
            let set = String(t.starts.dropFirst(5))
            let cells = plan.cells.filter { $0.set.set == set }
            let use = cells.isEmpty ? [ExamRunPlan.Cell(set: .init(set: set), version: .init(kind: .package, name: d.projectName))] : cells
            let rs = plan.run(use, trigger: "schedule:\(t.id)", engine: engine, at: now)
            let failed = rs.contains { !$0.passed }
            var started: [TriggerFire] = []
            if failed {
                for f in d.triggers.due(TriggerInputs(now: now, failedExams: [set])).filter({ $0.trigger.kind == .examFailed }) {
                    started.append(TriggerRunner.fire(f.trigger, engine: engine, project: project, at: now))
                }
            }
            out.append(ExamFire(trigger: t.id, set: set, results: rs, failed: failed, started: started))
        }
        return out
    }
}
