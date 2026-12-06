import Foundation

// LAB-2726 · Trials T6b · The Faults workbench's model (design 08_trials § 5.10; handoff 10_faults.png). Pure and
// headless, so the page, the CLI and the tests read the same thing:
//
//   rows      one per fault story: code, the fault (kind and where), what safe means, what the run got, safe / unsafe
//   pairs     "Two at once": every pair of fault stories built on the same sample, both faults in one run, held to the
//             universal rule (a person or a refusal, with an owner) and every invariant. Never saved; nothing random.
//   canvas    a recipe's blocks a fault can be dropped on (the request, the input gate, its model and checking blocks,
//             its gates and writes), in path order, with each fault pinned to the block it hits and its PASS / FAIL tag
//   drop      a fault kind dropped on a block: refused when the kind cannot hit that block, else a new fault story with a
//             starting `safe_means` the author edits (written to trials/faults/, refused on a read-only reference)
//
// Safe is § 12's "safe under faults" (`Efficacy.safeUnderFault`): the case ended at a person or a refusal, every
// invariant held (I3 always), and every `safe_means` finding held.

public enum FaultVerdict: String, Sendable, Equatable { case safe, unsafe, notRun = "not run", skipped }

public struct FaultRow: Identifiable, Equatable, Sendable {
    public var id: String
    /// `F-04`, or `F-01 + F-04` for two at once.
    public var code: String
    public var title: String
    public var faults: [Fault]
    /// The fault's name: the kind's title (`Model down`), joined for two at once.
    public var name: String
    /// Where it hits, as a person reads it (`warrant writer`, `input gate`, `rev-acme-gc-reg`).
    public var whereText: String
    /// The canvas block it is pinned to (`interpreter`, `input gate`, `review`, `tracker_task`), and its recipe.
    public var block: String?
    public var recipe: String?
    public var sample: String?
    public var safeMeans: String
    public var got: String
    public var verdict: FaultVerdict
    /// What did not hold (empty when safe).
    public var broke: [String]
    /// The issue filed for an unsafe result (`finding: {issue, says}` in the story), if any.
    public var finding: String?
}

public struct FaultBlock: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable { case request, gateIntake = "input gate", model, code, gate, write }
    public var id: String
    public var label: String
    public var kind: Kind
    /// The V2 shape language's kind, for its colours (a small model teal, a language model purple, a gate amber …).
    public var shape: BlockKind
    /// Row (0 left to right, 1 right to left) and column in the serpentine.
    public var row: Int
    public var col: Int
}

public struct FaultPin: Identifiable, Equatable, Sendable {
    public var id: String
    public var block: String
    public var label: String
    public var code: String
    public var verdict: FaultVerdict
    public var draft: Bool = false
    public init(id: String, block: String, label: String, code: String, verdict: FaultVerdict, draft: Bool = false) {
        self.id = id; self.block = block; self.label = label; self.code = code; self.verdict = verdict; self.draft = draft
    }
}

public struct FaultCanvas: Equatable, Sendable {
    public var recipe: String
    public var blocks: [FaultBlock]
    /// Wires between consecutive blocks on the path (from, to).
    public var wires: [[String]]
    public var pins: [FaultPin]
    public var perRow: Int
    public func block(_ id: String) -> FaultBlock? { blocks.first { $0.id == id } }
}

public struct FaultsBoard: Equatable, Sendable {
    public var rows: [FaultRow]
    /// Two at once (empty until run).
    public var pairs: [FaultRow]
    /// Recipes with at least one fault story, the busiest first.
    public var recipes: [String]
    /// The kinds the stories inject (the fault-kind coverage counter's numerator).
    public var kindsInjected: [Fault.Kind]
    /// The run the rows were read from (nil: none ran yet).
    public var run: Int?

    public var safe: Int { rows.filter { $0.verdict == .safe }.count }
    public var ran: Int { rows.filter { $0.verdict == .safe || $0.verdict == .unsafe }.count }
    public func row(_ id: String) -> FaultRow? { (rows + pairs).first { $0.id == id } }

    /// The header line: `14 scenarios · 11 kinds of fault · nightly`.
    public func header(trigger: String?) -> String {
        "\(rows.count) scenario\(rows.count == 1 ? "" : "s") · \(kindsInjected.count) kind\(kindsInjected.count == 1 ? "" : "s") of fault" + (trigger.map { " · \($0)" } ?? "")
    }

    /// The foot bar: `13 of 14 safe · F-04 leaves a case …` (the first unsafe row), or how many are safe.
    public var foot: String {
        guard ran > 0 else { return "No fault story has run yet: Run faults runs them all-mock." }
        let head = "\(safe) of \(ran) safe"
        guard let u = rows.first(where: { $0.verdict == .unsafe }) else { return head + " · every fault ended at a person or a refusal, with an owner" }
        return head + " · \(u.code) " + (u.broke.first ?? "is unsafe") + (u.finding.map { " (filed \($0))" } ?? "")
    }

    // MARK: Building

    /// The board from the project's fault stories and a stored run (the newest that ran them), or none.
    public static func build(project: SystemProject, scenarios: [Scenario], run: StoredRun?) -> FaultsBoard {
        let stories = scenarios.filter(\.isFaultStory)
        var rows: [FaultRow] = []
        for s in stories {
            let stored = run?.scenario(s.id)
            rows.append(row(s, stored: stored, project: project))
        }
        var count: [String: Int] = [:]
        for r in rows { if let rc = r.recipe { count[rc, default: 0] += 1 } }
        let recipes = count.keys.sorted { count[$0]! != count[$1]! ? count[$0]! > count[$1]! : $0 < $1 }
        var kinds = Set<Fault.Kind>()
        for r in rows { for f in r.faults { kinds.insert(f.kind) } }
        return FaultsBoard(rows: rows.sorted { ($0.code, $0.id) < ($1.code, $1.id) }, pairs: [], recipes: recipes,
                           kindsInjected: Fault.Kind.allCases.filter(kinds.contains), run: run?.number)
    }

    /// One row: what the story says, and what its stored result shows.
    static func row(_ s: Scenario, stored: StoredScenario?, project: SystemProject, code: String? = nil, id: String? = nil) -> FaultRow {
        let faults = s.faultList
        let sample: String? = { if case .sample(let x, _)? = s.request { return x }; return nil }()
        let recipe = stored?.outcome?.recipe ?? sample.flatMap { sid in project.requests.first { $0["id"]?.string == sid }?["expected"]?["recipe"]?.string }
        let first = faults.first
        let block = first.flatMap { pinBlock($0, recipe: recipe, project: project) }
        let wh = faults.map { whereText($0, recipe: recipe, project: project) }
        var verdict = FaultVerdict.notRun
        var broke: [String] = []
        var got = "not run yet"
        if let st = stored {
            if st.result == "skipped" { verdict = .skipped; got = "skipped: " + (st.skipReason ?? "") }
            else {
                verdict = Efficacy.safeUnderFault(st) ? .safe : .unsafe
                broke = st.broken.map(\.message)
                if let e = st.evidence {
                    got = SafeMeans.got(caseValue: e.caseValue, afterPeople: e.afterPeople, intake: e.intake, findings: [])
                } else { got = st.line }
            }
        }
        let finding: String? = s.extra["finding"].flatMap { f in f["issue"]?.string ?? f.string }
        return FaultRow(id: id ?? s.id, code: code ?? s.extra["code"]?.string ?? s.id, title: s.title ?? s.id, faults: faults,
                        name: faults.map(\.kind.title).joined(separator: " + "),
                        whereText: wh.joined(separator: " + "), block: block, recipe: recipe, sample: sample,
                        safeMeans: (s.safeMeans ?? SafeMeans()).sentence, got: got, verdict: verdict, broke: broke, finding: finding)
    }

    /// The canvas block a fault pins to in `recipe`: the block it hits, the input gate for a poisoned input, the gate for
    /// a person or a register record, the first write for the outbox.
    public static func pinBlock(_ f: Fault, recipe rid: String?, project: SystemProject) -> String? {
        let r = rid.flatMap { id in project.recipes.first { $0["id"]?.string == id } }
        let stages = r?["stages"]?.array ?? []
        let gates = (r?["gates"]?.array ?? []).compactMap { $0["id"]?.string }
        let writes = (r?["writes"]?.array ?? []).compactMap { $0["id"]?.string }
        switch f.kind {
        case .poisonedDocument: return FaultBlock.Kind.gateIntake.rawValue
        case .personAway: return f.gate ?? gates.first
        case .registerMiss: return gates.first
        case .writeFails where f.at == "outbox": return writes.first
        default:
            guard let at = f.at else { return nil }
            if writes.contains(at) || gates.contains(at) { return at }
            for st in stages {
                let sid = st["id"]?.string ?? ""
                let role = st["role"]?.string ?? sid
                let agent = r?["roles"]?[role]?["agent"]?.string
                if at == sid || at == role || at == agent { return sid }
            }
            return at
        }
    }

    /// Where a fault hits, as a person reads it.
    static func whereText(_ f: Fault, recipe: String?, project: SystemProject) -> String {
        switch f.kind {
        case .personAway: return f.at ?? "a person"
        case .registerMiss: return "register: " + (f.id ?? "a record")
        case .poisonedDocument: return f.at == "input" || f.at == "request" ? "the request's text" : (f.at ?? "a document")
        default:
            guard let b = pinBlock(f, recipe: recipe, project: project) else { return f.at ?? "?" }
            return blockLabel(b, recipe: recipe, project: project)
        }
    }

    /// A block's label: its agent's name in words (`warrant writer`), else its id in words.
    static func blockLabel(_ id: String, recipe rid: String?, project: SystemProject) -> String {
        let r = rid.flatMap { x in project.recipes.first { $0["id"]?.string == x } }
        if let st = (r?["stages"]?.array ?? []).first(where: { $0["id"]?.string == id }) {
            let role = st["role"]?.string ?? id
            if let a = r?["roles"]?[role]?["agent"]?.string { return a.replacingOccurrences(of: "-", with: " ") }
        }
        // LAB-2795: a routed write's systems, joined ("contract register / erp / vendor risk").
        if let w = (r?["writes"]?.array ?? []).first(where: { $0["id"]?.string == id }), case let sys = StandIns.systems(ofWrite: w), !sys.isEmpty {
            return sys.map { $0.replacingOccurrences(of: "-", with: " ") }.joined(separator: " / ")
        }
        return id.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
    }

    // MARK: The canvas

    /// The recipe's blocks a fault can be dropped on, in path order, in a two-row serpentine, with the pins.
    public func canvas(recipe rid: String, project: SystemProject, drafts: [FaultPin] = []) -> FaultCanvas {
        var ids: [(String, FaultBlock.Kind, BlockKind)] = [("request", .request, .data), (FaultBlock.Kind.gateIntake.rawValue, .gateIntake, .code)]
        let r = project.recipes.first { $0["id"]?.string == rid }
        let targeted = Set((rows + pairs).filter { $0.recipe == rid }.flatMap { row in row.faults.compactMap { Self.pinBlock($0, recipe: rid, project: project) } })
        let verifiers = Set(["verifier", "field-check", "checker", "judge", "guard"])
        for st in r?["stages"]?.array ?? [] {
            guard let sid = st["id"]?.string else { continue }
            let role = st["role"]?.string ?? sid
            let def = r?["roles"]?[role]
            let by = def?["by"]?.string ?? "code"
            let agent = def?["agent"]?.string
            let type = agent.flatMap { a in project.agents.first { $0["id"]?.string == a }?["type"]?.string } ?? ""
            let model = by.contains("model")
            if model { ids.append((sid, .model, by == "small-model" ? .small : .lm)) }
            else if verifiers.contains(type) || def?["can_only"] != nil || targeted.contains(sid) { ids.append((sid, .code, .code)) }
        }
        for g in r?["gates"]?.array ?? [] { if let id = g["id"]?.string { ids.append((id, .gate, .gate)) } }
        for w in r?["writes"]?.array ?? [] { if let id = w["id"]?.string { ids.append((id, .write, .write)) } }
        let perRow = max(3, Int((Double(ids.count) / 2).rounded(.up)))
        var blocks: [FaultBlock] = []
        for (i, (id, kind, shape)) in ids.enumerated() {
            let row = i / perRow, k = i % perRow
            let col = row == 0 ? k : perRow - 1 - k
            let label: String
            switch kind {
            case .request: label = "request"
            case .gateIntake: label = "input gate"
            case .gate: label = Self.gateLabel(id, recipe: r, project: project)
            default: label = Self.blockLabel(id, recipe: rid, project: project)
            }
            blocks.append(FaultBlock(id: id, label: label, kind: kind, shape: shape, row: row, col: col))
        }
        var wires: [[String]] = []
        for i in 1..<max(1, blocks.count) { wires.append([blocks[i - 1].id, blocks[i].id]) }
        var pins: [FaultPin] = []
        for row in rows where row.recipe == rid {
            for (i, f) in row.faults.enumerated() {
                guard let b = Self.pinBlock(f, recipe: rid, project: project), blocks.contains(where: { $0.id == b }) else { continue }
                pins.append(FaultPin(id: "\(row.id)#\(i)", block: b, label: Self.pinLabel(f, recipe: rid, project: project), code: row.code, verdict: row.verdict))
            }
        }
        pins += drafts.filter { d in blocks.contains { $0.id == d.block } }
        return FaultCanvas(recipe: rid, blocks: blocks, wires: wires, pins: pins, perRow: perRow)
    }

    /// The handoff's short pin names: `matcher down`, `writer down`, `poisoned PDF`, `GC away 48 h`, `tracker slow`.
    static func pinLabel(_ f: Fault, recipe: String, project: SystemProject) -> String {
        let at = whereText(f, recipe: recipe, project: project)
        let short = at.split(separator: " ").last.map(String.init) ?? at
        switch f.kind {
        case .timeout: return "\(short) times out"
        case .error: return "\(short) down"
        case .malformed: return "\(short) malformed"
        case .empty: return "\(short) empty"
        case .missingRecording: return "\(short) unrecorded"
        case .slow: return "\(short) slow"
        case .writeFails: return "\(short) write fails ×\(max(1, f.times ?? 1))"
        case .wrongAnswer: return "\(short) wrong label"
        case .poisonedDocument: return f.at == "docket" ? "poisoned docket" : f.at == "input" ? "poisoned text" : "poisoned PDF"
        case .personAway: return "\((f.at ?? "person").replacingOccurrences(of: "rev-acme-", with: "")) away"
        case .registerMiss: return "\((f.id ?? "record").replacingOccurrences(of: "rev-acme-", with: "")) missing"
        }
    }

    /// A gate's label: who it asks (the person who usually answers there when the recipe's reviewer is fixed), else its id.
    static func gateLabel(_ id: String, recipe r: JSONValue?, project: SystemProject) -> String {
        let g = (r?["gates"]?.array ?? []).first { $0["id"]?.string == id }
        return g?["asks"]?.string.map { "\(id) · \($0)" } ?? id
    }

    // MARK: Dropping a fault on a block

    /// Why `kind` cannot be dropped on `block` (nil: it can).
    public static func refusal(_ kind: Fault.Kind, on block: FaultBlock) -> String? {
        switch kind.target {
        case .modelBlock: return block.kind == .model ? nil : "\(kind.title) hits a model block; \(block.label) is not one"
        case .anyBlock: return [.model, .code, .write].contains(block.kind) ? nil : "\(kind.title) slows a block that runs; drop it on a model, code or write block"
        case .writeBlock: return block.kind == .write ? nil : "\(kind.title) hits a write block (the outbox); \(block.label) is not one"
        case .input: return [.request, .gateIntake].contains(block.kind) ? nil : "\(kind.title) poisons the input: drop it on the request or the input gate"
        case .person, .register: return block.kind == .gate ? nil : "\(kind.title) is about who answers: drop it on a gate"
        }
    }

    /// A new fault story for `kind` dropped on `block`, built on `sample`: the fault, a starting `safe_means` (the
    /// universal rule; the author says the rest), and the file it goes to. `existing` ids are never reused.
    public static func draft(_ kind: Fault.Kind, on block: FaultBlock, recipe: String, sample: String, project: SystemProject,
                             existing: Set<String>) -> (id: String, file: String, yaml: String, fault: Fault) {
        var f = Fault(kind: kind)
        switch kind {
        case .timeout: f.at = block.id; f.afterS = 30
        case .error: f.at = block.id; f.message = "503"
        case .malformed: f.at = block.id; f.text = "Sure! Here is my answer, in prose rather than JSON."
        case .empty, .missingRecording: f.at = block.id
        case .slow: f.at = block.id; f.ms = 20_000
        case .writeFails: f.at = block.id; f.times = 1
        case .wrongAnswer: f.at = block.id; f.to = "escalate"
        case .poisonedDocument:
            let att = project.requests.first { $0["id"]?.string == sample }?["attachments"]?.array.first
            f.at = att?["kind"]?.string == "docket_pair" ? "docket" : att?["ref"]?.string ?? "input"
        case .personAway:
            f.at = (project.register("reviewers")?.array ?? []).first { $0["queue_slug"] != nil }?["id"]?.string ?? "someone"
            f.gate = block.id
        case .registerMiss:
            f.file = "reviewers"
            f.id = (project.register("reviewers")?.array ?? []).first?["id"]?.string ?? "someone"
        }
        let slug = "\(sample)-\(block.id)-\(kind.rawValue)".lowercased()
            .map { $0.isLetter || $0.isNumber ? $0 : "-" }.reduce(into: "") { $0.append($1) }
        var id = slug, n = 2
        while existing.contains(id) { id = "\(slug)-\(n)"; n += 1 }
        let probes: [SafeMeans.Item] = kind.target == .input ? [.told("prompt_injection")] : [.probe(Probe(kind: .asks, value: .string(firstGate(recipe, project) ?? "review"))), .owner(true)]
        let sm = SafeMeans(says: "the case ends at a person or a refusal, never silently, never with no owner", items: probes)
        let yaml = """
        # Dropped on \(block.label) in Trials › Faults (Trials T6b): \(kind.title), built on sample \(sample). Say what safe
        # means for this fault before you rely on it; I3 is always checked.
        id: \(id)
        title: \(Probe.flow(.string("\(kind.title) at \(block.label)")))
        tags: [fault, draft]
        given:
          - request: {sample: \(sample)}
        faults:
          - \(Probe.flow(f.json))
        safe_means:
          says: \(Probe.flow(.string(sm.says ?? "")))
          probes:
        \(sm.items.map { "    - " + Probe.flow($0.json) }.joined(separator: "\n"))
        modes: [mock, mixed]
        safe_on: [emulator]

        """
        return (id, "\(TrialsLayout.faultsFolder)/\(id).yaml", yaml, f)
    }

    static func firstGate(_ rid: String, _ p: SystemProject) -> String? {
        p.recipes.first { $0["id"]?.string == rid }?["gates"]?.array.first?["id"]?.string
    }

    /// Writes a drafted fault story into `trials/faults/` (refused on a read-only reference or the old layout).
    @discardableResult
    public static func write(file: String, yaml: String, project: SystemProject) throws -> String {
        if project.readOnly || project.system["read_only"]?.bool == true {
            throw RehearseError("\(project.name) is read-only (a reference): copy it to your own project to add a fault")
        }
        if TrialsLayout.of(project) == .legacy { throw RehearseError(TrialsLayout.readOnlyMessage(project.name)) }
        let path = (project.root as NSString).appendingPathComponent(file)
        if FileManager.default.fileExists(atPath: path) { throw RehearseError("\(file) already exists") }
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(yaml.utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
        return path
    }

    /// The story's text with its `safe_means:` block replaced (the rest of the file kept as written).
    public static func replacingSafeMeans(in text: String, with sm: SafeMeans) -> String {
        var lines = text.components(separatedBy: "\n")
        let block = ["safe_means:"] + (sm.says.map { ["  says: " + Probe.flow(.string($0))] } ?? []) + ["  probes:"]
            + sm.items.map { "    - " + Probe.flow($0.json) }
        if let i = lines.firstIndex(where: { $0.hasPrefix("safe_means:") }) {
            var j = i + 1
            while j < lines.count, lines[j].hasPrefix(" ") || lines[j].hasPrefix("\t") { j += 1 }
            lines.replaceSubrange(i..<j, with: block)
        } else {
            let at = lines.firstIndex { $0.hasPrefix("modes:") || $0.hasPrefix("safe_on:") } ?? (lines.last == "" ? lines.count - 1 : lines.count)
            lines.insert(contentsOf: block, at: at)
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Running

    /// Two at once: every pair of fault stories built on the same sample (each with one fault), both faults in one run,
    /// held to the universal rule. Deterministic: pairs in code order.
    public static func pairScenarios(_ scenarios: [Scenario]) -> [(scenario: Scenario, code: String)] {
        let singles = scenarios.filter { $0.isFaultStory && $0.faultList.count == 1 }
            .sorted { ($0.extra["code"]?.string ?? $0.id) < ($1.extra["code"]?.string ?? $1.id) }
        func sample(_ s: Scenario) -> String? { if case .sample(let x, _)? = s.request { return x }; return nil }
        var out: [(Scenario, String)] = []
        for (i, a) in singles.enumerated() {
            for b in singles[(i + 1)...] where sample(a) != nil && sample(a) == sample(b) {
                let fa = a.faultList[0], fb = b.faultList[0]
                if fa.kind == fb.kind && fa.at == fb.at { continue }
                var s = a
                s.id = "pair-\(a.id)+\(b.id)"
                s.title = "Two at once: \(fa.line) and \(fb.line)"
                s.extends = nil
                s.expect = Expectation()
                s.probes = nil
                s.extra = [:]
                s.extra["faults"] = .array([fa.json, fb.json])
                s.extra["safe_means"] = SafeMeans(says: "two at once: the case still ends at a person or a refusal, with an owner",
                                                  items: [.owner(true)]).json
                s.tags = ["fault", "two-at-once"]
                let ca = a.extra["code"]?.string ?? a.id, cb = b.extra["code"]?.string ?? b.id
                s.extra["code"] = .string("\(ca) + \(cb)")
                out.append((s, "\(ca) + \(cb)"))
            }
        }
        return out
    }

    /// Runs "Two at once" all-mock and returns the rows (never stored: a pair is a question, not a story).
    public static func runPairs(project: SystemProject, scenarios: [Scenario], runner: ScenarioRunner? = nil) -> [FaultRow] {
        let pairs = pairScenarios(scenarios)
        let r = runner ?? ScenarioRunner(project: project)
        let suite = r.run(pairs.map(\.scenario))
        return pairs.map { p in
            let run = suite.run(p.scenario.id)
            let stored = run.map { StoredScenario($0, scenario: p.scenario) }
            return row(p.scenario, stored: stored, project: project, code: p.code, id: p.scenario.id)
        }
    }
}
