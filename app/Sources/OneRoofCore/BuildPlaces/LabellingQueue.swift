import Foundation

// LAB-2634 · V2 F9 batch 1 (build plan item 55, gap analysis W5 / § 2 #14, screen 05-4 "Label next") · The labelling
// queue designer: Train's "label next" as a queue workbench with the same slots as the Factory's review queue (a gate:
// Who · Shows · Answers · SLA), plus what a labelling queue adds: the signals that feed it (a reviewer's correction,
// rejection or escalation; a case with a person; a case waiting for review), their order, the review queues it reads
// from, and a batch size. Its `label` answer is wired to Train's label-next dataset block, so a correction a reviewer
// made in a review queue reaches the training pipeline (`TrainingPipeline.load(labelNext:)` counts this queue).
//
// Files: `train/labelling/<id>.yaml` (the design, JSON syntax) and `train/labelling/<id>.jsonl` (the queue as last fed:
// one line per case: id, signal, why, recipe; the case text stays in the record, never copied here).

public struct LabellingQueue: Equatable, Sendable {
    public static let dir = "train/labelling"

    /// What puts a case in the queue (strongest first by default: what a person changed teaches most).
    public enum Signal: String, CaseIterable, Sendable, Codable {
        case corrected, rejected, escalated, withPerson = "with_person", needsReview = "needs_review"
        public var title: String {
            switch self {
            case .corrected: return "corrections"
            case .rejected: return "rejections"
            case .escalated: return "escalations"
            case .withPerson: return "with a person"
            case .needsReview: return "waiting for review"
            }
        }
        public var why: String {
            switch self {
            case .corrected: return "a person corrected it"
            case .rejected: return "a person rejected it"
            case .escalated: return "a person escalated it"
            case .withPerson: return "routed to a person"
            case .needsReview: return "waiting for a reviewer"
            }
        }
    }

    /// An answer and where its wire goes: `train` (the label-next dataset), `drop`, `remind`, or a role card id.
    public struct Answer: Equatable, Sendable {
        public var id: String
        public var to: String
        public init(_ id: String, to: String) { self.id = id; self.to = to }
    }

    public struct Item: Equatable, Sendable {
        public var caseId: String
        public var signal: Signal
        public var recipe: String?
        public var text: String
        public var why: String { signal.why }
    }

    public struct Refusal: Error, LocalizedError, Equatable { public var message: String; public var errorDescription: String? { message } }

    public var id: String
    /// The role card (or person) who labels: the Who slot.
    public var who: String?
    /// What the labeller sees.
    public var shows: [String]
    public var answers: [Answer]
    /// SLA: hours until the timeout wire; nil = no SLA.
    public var slaHours: Double?
    public var slaThen: String
    /// Signals in queue order; a signal not listed is off.
    public var order: [Signal]
    /// Recipes whose review queues feed it; empty = every recipe.
    public var sources: [String]
    public var batch: Int
    /// The Train dataset block the `train` answer feeds.
    public var feeds: String
    public var dataClass: String

    public var file: String { "\(Self.dir)/\(id).yaml" }
    public var feedFile: String { "\(Self.dir)/\(id).jsonl" }
    /// LAB-2767 · the labels the queue collected: one line per answer (case id, answer, label, who, when, signal).
    public var labelsFile: String { "\(Self.dir)/\(id)-labels.jsonl" }

    /// One answer a labeller gave a case in the queue.
    public struct Label: Equatable, Sendable {
        public var caseId: String
        public var answer: String
        /// The person's label (the right answer) when the answer teaches; nil for skip, unsure and the like.
        public var label: String?
        public var by: String
        public var signal: Signal?
        public var recipe: String?
        public var at: String
        public init(caseId: String, answer: String, label: String? = nil, by: String, signal: Signal? = nil, recipe: String? = nil, at: String) {
            self.caseId = caseId; self.answer = answer; self.label = label; self.by = by; self.signal = signal; self.recipe = recipe; self.at = at
        }
        public var json: JSONValue {
            .object(["case_id": .string(caseId), "answer": .string(answer), "label": label.map(JSONValue.string) ?? .null, "by": .string(by),
                     "signal": signal.map { .string($0.rawValue) } ?? .null, "recipe": recipe.map(JSONValue.string) ?? .null, "at": .string(at)])
        }
        public init?(_ v: JSONValue) {
            guard let c = v["case_id"]?.string, let a = v["answer"]?.string, let b = v["by"]?.string else { return nil }
            self.init(caseId: c, answer: a, label: v["label"]?.string, by: b, signal: v["signal"]?.string.flatMap(Signal.init(rawValue:)),
                      recipe: v["recipe"]?.string, at: v["at"]?.string ?? "")
        }
    }

    public static let showOptions = ["case text", "system answer", "person's correction", "warrant", "citations", "fields"]
    public static let batchRange = 5...200

    public init(id: String = "label-next", who: String? = nil, shows: [String] = ["case text", "system answer", "person's correction"],
                answers: [Answer] = [Answer("label", to: "train"), Answer("skip", to: "drop"), Answer("unsure", to: "remind")],
                slaHours: Double? = 72, slaThen: String = "remind", order: [Signal] = Signal.allCases, sources: [String] = [], batch: Int = 25,
                feeds: String = "label_next", dataClass: String = "confidential") {
        self.id = id; self.who = who; self.shows = shows; self.answers = answers; self.slaHours = slaHours; self.slaThen = slaThen
        self.order = order; self.sources = sources; self.batch = batch; self.feeds = feeds; self.dataClass = dataClass
    }

    // MARK: Loading and saving

    /// The saved queue, else the default: the team's owning reviewer labels (the card the review gates name), every
    /// signal in the default order.
    public static func load(project: String, id: String = "label-next") -> LabellingQueue {
        let team = TeamRegistry.load(project: project)
        let defaultWho = team.flatMap { t in t.roles.first { !$0.aliases.isEmpty }?.id ?? t.roles.first?.id }
        guard let v = SystemProjectChecks.read(project, "\(dir)/\(id).yaml") else { return LabellingQueue(id: id, who: defaultWho) }
        var q = LabellingQueue(id: id)
        q.who = v["who"]?.string ?? defaultWho
        q.shows = v["shows"]?.array.compactMap(\.string) ?? q.shows
        if let a = v["answers"]?.array { q.answers = a.compactMap { x in x["id"]?.string.map { Answer($0, to: x["to"]?.string ?? "drop") } } }
        q.slaHours = v["sla"]?["hours"]?.double
        q.slaThen = v["sla"]?["then"]?.string ?? "remind"
        if let o = v["order"]?.array { q.order = o.compactMap { $0.string.flatMap(Signal.init(rawValue:)) } }
        q.sources = v["sources"]?.array.compactMap(\.string) ?? []
        q.batch = Int(v["batch"]?.double ?? 25)
        q.feeds = v["feeds"]?.string ?? "label_next"
        q.dataClass = v["class"]?.string ?? "confidential"
        return q
    }

    public var json: JSONValue {
        .object(["id": .string(id), "who": who.map(JSONValue.string) ?? .null, "shows": .array(shows.map(JSONValue.string)),
                 "answers": .array(answers.map { .object(["id": .string($0.id), "to": .string($0.to)]) }),
                 "sla": slaHours.map { .object(["hours": .number($0), "then": .string(slaThen)]) } ?? .null,
                 "order": .array(order.map { .string($0.rawValue) }), "sources": .array(sources.map(JSONValue.string)), "batch": .number(Double(batch)),
                 "feeds": .string(feeds), "class": .string(dataClass)])
    }

    /// Writes the design and the queue as fed now (refused on a read-only project); refreshes their manifest entries
    /// when the project keeps a manifest.
    @discardableResult
    public func save(project: String, items: [Item], readOnly: Bool) throws -> [String] {
        if readOnly { throw Refusal(message: "the reference is read-only: copy it to design its labelling queue") }
        if let p = problems(team: TeamRegistry.load(project: project)).first { throw Refusal(message: p) }
        try BuildPlaceFiles.write(json, project: project, rel: file)
        let lines = Array(items.prefix(batch)).map { i -> String in
            JSONValue.object(["case_id": .string(i.caseId), "signal": .string(i.signal.rawValue), "why": .string(i.why),
                              "recipe": i.recipe.map(JSONValue.string) ?? .null]).text
        }
        let url = URL(fileURLWithPath: project).appendingPathComponent(feedFile)
        try Data((lines.joined(separator: "\n") + (lines.isEmpty ? "" : "\n")).utf8).write(to: url, options: .atomic)
        try ProjectManifest.refresh(project: project, paths: [file, feedFile], fallback: { ProjectManifest.Entry(path: $0, dataClass: "synthetic", source: "written in One Roof's labelling queue designer", licence: "same as One Roof") })
        return [file, feedFile]
    }

    // MARK: Labels (LAB-2767)

    /// The labels collected so far, oldest first.
    public func labels(project: String) -> [Label] { SystemProjectChecks.readLines(project, labelsFile).compactMap { Label($0) } }

    /// Cases that left the queue: their newest answer went anywhere but `remind` (an unsure case comes back).
    public func done(_ labels: [Label]) -> Set<String> {
        var last: [String: String] = [:]
        for l in labels { last[l.caseId] = l.answer }
        return Set(last.filter { k in answers.first { $0.id == k.value }?.to != "remind" }.keys)
    }

    /// How many labels went to Train (the answer wired to the label-next dataset), newest per case.
    public func labelledForTrain(_ labels: [Label]) -> [Label] {
        var last: [String: Label] = [:]
        for l in labels { last[l.caseId] = l }
        return last.values.filter { l in answers.first { $0.id == l.answer }?.to == "train" }.sorted { $0.caseId < $1.caseId }
    }

    /// Records a labeller's answer for a case in the queue: the answer must be one of the queue's, the labeller must sit
    /// in the Who card (or be the Who person), and an answer wired to Train must carry the label itself. Appended to the
    /// labels file; its manifest entry refreshed. Refused on a read-only project.
    @discardableResult
    public func record(project: String, item: Item, answer: String, label: String? = nil, by: String, readOnly: Bool, now: Date = Date()) throws -> Label {
        if readOnly { throw Refusal(message: "the reference is read-only: copy it to collect labels") }
        guard let a = answers.first(where: { $0.id == answer }) else {
            throw Refusal(message: "“\(answer)” is not one of the queue's answers (\(answers.map(\.id).joined(separator: ", ")))")
        }
        let team = TeamRegistry.load(project: project)
        guard let t = team, let person = t.person(by) ?? t.people.first(where: { TeamRegistry.key($0.name) == TeamRegistry.key(by) }) else {
            throw Refusal(message: "“\(by)” is not on the team: a label is given by a person in the Who card (C8)")
        }
        switch who.flatMap(t.resolve) {
        case .role(let r)? where !r.people.contains(person.id):
            throw Refusal(message: "\(person.name) does not sit in \(r.name), the card that labels this queue")
        case .person(let p)? where p.id != person.id:
            throw Refusal(message: "this queue is labelled by \(p.name), not \(person.name)")
        case nil:
            throw Refusal(message: "nobody labels: put a role card in the Who slot (C8)")
        default: break
        }
        let clean = label?.trimmingCharacters(in: .whitespacesAndNewlines)
        if a.to == "train", clean?.isEmpty ?? true {
            throw Refusal(message: "“\(answer)” goes to Train: say what the right answer is (the label)")
        }
        let at = ISO8601DateFormatter.string(from: now, timeZone: TimeZone(identifier: "UTC")!, formatOptions: [.withInternetDateTime])
        let l = Label(caseId: item.caseId, answer: answer, label: (clean?.isEmpty ?? true) ? nil : clean, by: person.id, signal: item.signal, recipe: item.recipe, at: at)
        let url = URL(fileURLWithPath: project).appendingPathComponent(labelsFile)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var data = FileManager.default.contents(atPath: url.path) ?? Data()
        if let last = data.last, last != 0x0A { data.append(0x0A) }
        data.append(Data((l.json.text + "\n").utf8))
        try data.write(to: url, options: .atomic)
        try ProjectManifest.refresh(project: project, paths: [labelsFile], fallback: { ProjectManifest.Entry(path: $0, dataClass: "synthetic", source: "collected in One Roof's labelling queue", licence: "same as One Roof") })
        return l
    }

    // MARK: What is in it

    /// The cases in queue order: each case once, under its strongest signal by this queue's order, from the sources it
    /// reads; a signal turned off brings nothing.
    public func items(cases: [JSONValue], work: [JSONValue], done: Set<String> = []) -> [Item] {
        var verdict: [String: String] = [:]
        for w in work where (w["kind"]?.string ?? "").contains("decision") {
            if let c = w["case_id"]?.string, let r = w["result"]?.string { verdict[c] = r }
        }
        let rank = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        var out: [Item] = []
        for c in cases {
            guard let id = c["id"]?.string, !done.contains(id) else { continue }
            let recipe = c["recipe"]?.string
            if !sources.isEmpty, !(recipe.map(sources.contains) ?? false) { continue }
            var signals: [Signal] = []
            switch verdict[id] {
            case "correct"?: signals.append(.corrected)
            case "reject"?: signals.append(.rejected)
            case "escalate"?: signals.append(.escalated)
            default: break
            }
            switch c["state"]?.string {
            case "with_person"?: signals.append(.withPerson)
            case "needs_review"?: signals.append(.needsReview)
            case "escalated"?: signals.append(.escalated)
            case "corrected"?: signals.append(.corrected)
            case "rejected"?: signals.append(.rejected)
            default: break
            }
            guard let best = signals.filter({ rank[$0] != nil }).min(by: { rank[$0]! < rank[$1]! }) else { continue }
            out.append(Item(caseId: id, signal: best, recipe: recipe, text: c["text"]?.string ?? ""))
        }
        return out.sorted { (rank[$0.signal] ?? 99, $0.caseId) < (rank[$1.signal] ?? 99, $1.caseId) }
    }

    /// How many the next batch takes (what Train's label-next block counts).
    public func batchCount(_ items: [Item]) -> Int { min(batch, items.count) }

    /// Counts by signal (the source blocks' numbers).
    public func counts(_ items: [Item]) -> [Signal: Int] { Dictionary(grouping: items, by: \.signal).mapValues(\.count) }

    /// The label-next count for a project's emulator: the queue's next batch from its cases and work record.
    public static func labelNext(project: String, cases: [JSONValue], work: [JSONValue]) -> Int {
        let q = load(project: project)
        return q.batchCount(q.items(cases: cases, work: work, done: q.done(q.labels(project: project))))
    }

    /// What stops it: nobody labels, an answer with no wire to the dataset, a Who not on the team.
    public func problems(team: TeamRegistry?) -> [String] {
        var out: [String] = []
        if let w = who, let t = team, t.resolve(w) == nil { out.append("the queue asks “\(w)”, who is no role card or person on the team (C8)") }
        if who == nil { out.append("nobody labels: put a role card in the Who slot (C8)") }
        if !answers.contains(where: { $0.to == "train" }) { out.append("no answer is wired to Train's \(feeds.replacingOccurrences(of: "_", with: "-")) block: labels would go nowhere") }
        if order.isEmpty { out.append("every signal is off: nothing would enter the queue") }
        if Set(answers.map(\.id)).count != answers.count { out.append("two answers share a name") }
        return out
    }

    // MARK: Editing

    public mutating func setWho(_ w: String?) { who = w }
    public mutating func toggle(_ s: Signal) { if let i = order.firstIndex(of: s) { order.remove(at: i) } else { order.append(s) } }
    /// Moves a signal one place earlier (-1) or later (+1) in the queue order.
    public mutating func move(_ s: Signal, by d: Int) {
        guard let i = order.firstIndex(of: s) else { return }
        let j = min(max(0, i + d), order.count - 1)
        order.remove(at: i); order.insert(s, at: j)
    }
    public mutating func setAnswer(_ a: String, to target: String) { if let i = answers.firstIndex(where: { $0.id == a }) { answers[i].to = target } }
    public mutating func setAnswers(_ ids: [String]) {
        let clean = ids.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        answers = clean.map { id in answers.first { $0.id == id } ?? Answer(id, to: "drop") }
    }
    public mutating func toggleShows(_ f: String) { if let i = shows.firstIndex(of: f) { shows.remove(at: i) } else { shows.append(f) } }
    public mutating func setBatch(_ n: Int) { batch = min(max(Self.batchRange.lowerBound, n), Self.batchRange.upperBound) }
    public mutating func setSLA(hours: Double?, then: String) { slaHours = hours; slaThen = then }
    public mutating func toggleSource(_ r: String) { if let i = sources.firstIndex(of: r) { sources.remove(at: i) } else { sources.append(r) } }

    // MARK: The canvas (the review queue's shape)

    public static let queueBlock: BlockID = "queue"

    /// Signals (data blocks, with their counts) → order → the queue (a gate: Who, Shows, an output per answer, SLA) →
    /// Train's label-next dataset (`label`), dropped (`skip`), remind (the SLA) or a role card (`escalate`).
    public func graph(items: [Item], team: TeamRegistry?, labelled: Int = 0) -> Graph {
        var blocks: [Block] = [], wires: [GraphWire] = []
        let counts = counts(items)
        func port(_ id: BlockID, _ kind: BlockKind, _ part: TypeRef.Part, _ label: String, _ sub: String, inputs: [String] = [], outputs: [String] = [],
                  props: [String: JSONValue] = [:]) -> Block {
            Block(id: id, kind: kind, typeRef: TypeRef(part, id, inputs: inputs, outputs: outputs,
                                                       inputDecls: Dictionary(uniqueKeysWithValues: inputs.map { ($0, PortDecl(.any)) }),
                                                       outputDecls: Dictionary(uniqueKeysWithValues: outputs.map { ($0, PortDecl(.any)) })),
                  label: label, sub: sub, properties: props)
        }
        for s in Signal.allCases {
            let on = order.contains(s)
            blocks.append(port("signal.\(s.rawValue)", .data, .data, s.title, on ? "\(counts[s] ?? 0) now · \(s.why)" : "off", outputs: ["cases"],
                               props: ["on": .bool(on)]))
            if on {
                var w = GraphWire(id: "w.signal.\(s.rawValue)", from: PortRef("signal.\(s.rawValue)", "cases"), to: PortRef("order", "cases"))
                if let i = order.firstIndex(of: s) { w.properties["chip"] = .string("#\(i + 1)") }
                wires.append(w)
            }
        }
        blocks.append(port("order", .code, .role, "order", order.isEmpty ? "nothing on" : order.prefix(2).map(\.title).joined(separator: ", ") + " first",
                           inputs: ["cases"], outputs: ["queue"]))
        let whoLabel: String = {
            guard let w = who else { return "nobody yet" }
            switch team?.resolve(w) { case .role(let r)?: return r.name; case .person(let p)?: return p.name; case nil: return w }
        }()
        var qprops: [String: JSONValue] = ["who": who.map(JSONValue.string) ?? .null]
        if let h = slaHours { qprops["timeout"] = .object(["after": .string("\(C13NestedBudgetsFit.fmt(h))h"), "then": .string(slaThen)]) }
        blocks.append(port(Self.queueBlock, .gate, .gate, "label next", "\(whoLabel) · \(batchCount(items)) in the next batch of \(batch)",
                           inputs: ["queue"], outputs: answers.map(\.id), props: qprops))
        var ow = GraphWire(id: "w.order.queue", from: PortRef("order", "queue"), to: PortRef(Self.queueBlock, "in"))
        ow.properties["chip"] = .string("\(items.count) cases")
        wires.append(ow)
        blocks.append(port("train", .data, .data, "Train › label next", "\(feeds) · \(batchCount(items)) items · \(dataClass)" + (labelled > 0 ? " · \(labelled) labelled" : ""), inputs: ["labels"],
                           props: ["feeds": .string(feeds)]))
        var targets: Set<String> = ["train"]
        for a in answers {
            let to: BlockID
            switch a.to {
            case "train": to = "train"
            case "drop": to = "drop"
            case "remind": to = "remind"
            default: to = "card.\(a.to)"
            }
            if !targets.contains(to) {
                targets.insert(to)
                switch a.to {
                case "drop": blocks.append(port("drop", .finish, .end, "dropped", "not labelled", inputs: ["labels"]))
                case "remind": blocks.append(port("remind", .code, .role, "remind", "ask again later", inputs: ["labels"]))
                default:
                    let name = team?.role(a.to)?.name ?? team?.person(a.to)?.name ?? a.to
                    blocks.append(port(to, .person, .role, name, "second opinion", inputs: ["labels"]))
                }
            }
            var w = GraphWire(id: "w.answer.\(a.id)", from: PortRef(Self.queueBlock, a.id), to: PortRef(to, to == "drop" ? "in" : "labels"), source: .gateAnswer)
            w.properties["chip"] = .string(a.id)
            wires.append(w)
        }
        if let h = slaHours, slaThen != "remind" || answers.allSatisfy({ $0.to != "remind" }) {
            if !targets.contains("remind") { blocks.append(port("remind", .code, .role, "remind", "ask again later", inputs: ["labels"])) }
            var w = GraphWire(id: "w.sla", from: PortRef(Self.queueBlock, answers.first?.id ?? "label"), to: PortRef("remind", "labels"), source: .gateTimeout)
            w.properties["chip"] = .string("after \(C13NestedBudgetsFit.fmt(h))h")
            wires.append(w)
        }
        let frames = [GraphFrame(id: "lane:signals", kind: .lane, members: Signal.allCases.map { "signal.\($0.rawValue)" }, properties: ["title": "WHAT FEEDS IT"])]
        return Graph(blocks: blocks, wires: wires, frames: frames, settings: ["queue": .string(id)])
    }

    public func layout() -> GraphLayout {
        var pos: [BlockID: GraphPoint] = [:]
        for (i, s) in Signal.allCases.enumerated() { pos["signal.\(s.rawValue)"] = GraphPoint(x: 0, y: Double(i) * 84) }
        pos["order"] = GraphPoint(x: 260, y: 168)
        pos[Self.queueBlock] = GraphPoint(x: 480, y: 168)
        pos["train"] = GraphPoint(x: 740, y: 60)
        pos["drop"] = GraphPoint(x: 740, y: 180)
        pos["remind"] = GraphPoint(x: 740, y: 300)
        var y = 420.0
        for a in answers where !["train", "drop", "remind"].contains(a.to) { pos["card.\(a.to)"] = GraphPoint(x: 740, y: y); y += 110 }
        return GraphLayout(positions: pos)
    }
}
