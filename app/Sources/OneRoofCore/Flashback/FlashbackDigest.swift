import Foundation

/// LAB-2953 · Home › Flashback: "since yesterday: what we did, shipped and learned, and where the process drifted".
///
/// The nightly run (LAB-2955, `oneroof-flashback digest`, the `flashback-nightly` loop) gathers the facts of the last
/// 24 h on this Mac (archived sessions, commits, tags, Linear changes when Linear is connected, loop runs, handoffs,
/// gotchas, memory notes, drift findings) into `Inputs`, and `Flashback.build` turns them into one `Digest`, written to
/// `<app support>/flashback/digest/<date>.json`. Home reads that file only, so it renders at once with no model call.
///
/// The builder is deterministic: every line it writes comes from one or more input facts and carries their sources
/// (session, commit, tag, issue, loop run, file), so `FlashbackGolden.check` can prove each line resolves (LAB-2959).
public enum Flashback {
    public static let schemaVersion = 1

    // MARK: Digest

    public enum Section: String, Codable, CaseIterable, Sendable {
        case did, shipped, agentsLearned, loopsLearned, inFlight, drift, gettingBetter, questions

        public var title: String {
            switch self {
            case .did: return "Did"
            case .shipped: return "Shipped"
            case .agentsLearned: return "Agents learned"
            case .loopsLearned: return "Loops learned"
            case .inFlight: return "Changes in flight"
            case .drift: return "Drift"
            case .gettingBetter: return "Getting better at"
            case .questions: return "Questions for you"
            }
        }
    }

    /// Where a line comes from. `ref` is the id in its own system (session id, short sha, tag, issue key, run id);
    /// `path` a file or repo on this Mac; `url` a web link when there is one.
    public struct Source: Codable, Hashable, Sendable {
        public enum Kind: String, Codable, Sendable { case session, commit, tag, issue, loopRun, file, handoff, gotcha, memory, rule }
        public var kind: Kind
        public var ref: String
        public var label: String
        public var path: String?
        public var url: String?
        public init(_ kind: Kind, ref: String, label: String? = nil, path: String? = nil, url: String? = nil) {
            self.kind = kind; self.ref = ref; self.label = label ?? ref; self.path = path; self.url = url
        }
        /// The key `FlashbackGolden` resolves a source by.
        public var key: String { kind.rawValue + ":" + ref }
    }

    public struct Item: Codable, Hashable, Identifiable, Sendable {
        public var id: String
        public var section: Section
        public var text: String
        public var detail: String
        public var sources: [Source]
        public var agent: String?
        public var repo: String?
        public var at: Date?
        /// Drift: the rule broken. Learnings: how many days it came up.
        public var rule: String?
        public var count: Int?
        public init(id: String, section: Section, text: String, detail: String = "", sources: [Source], agent: String? = nil,
                    repo: String? = nil, at: Date? = nil, rule: String? = nil, count: Int? = nil) {
            self.id = id; self.section = section; self.text = text; self.detail = detail; self.sources = sources
            self.agent = agent; self.repo = repo; self.at = at; self.rule = rule; self.count = count
        }
    }

    public struct Counts: Codable, Equatable, Sendable {
        public var sessions = 0, commits = 0, shipped = 0, loopRuns = 0, loopFailures = 0, drift = 0, learned = 0
        public var tokens = 0
        /// An estimate from list prices (nil when no session model had a price); subscription seats are not billed per token.
        public var costEstimateUSD: Double?
        public init() {}
    }

    /// The optional model pass (a short summary over the deterministic digest) and its hard cap (LAB-2959).
    public struct ModelPass: Codable, Equatable, Sendable {
        public var used = false
        public var capUSD: Double
        public var spentUSD = 0.0
        public var note: String
        public var summary: String?
        public init(capUSD: Double, note: String) { self.capUSD = capUSD; self.note = note }
    }

    public struct Digest: Codable, Equatable, Sendable {
        public var version = Flashback.schemaVersion
        /// The local day the window ends in (yyyy-MM-dd); the file name.
        public var date: String
        public var windowStart: Date
        public var windowEnd: Date
        public var generatedAt: Date
        public var counts: Counts
        public var items: [Item]
        /// Up to three ids of the lines Home's card leads with.
        public var headlines: [String]
        /// What could not be read ("Linear is not connected"), said plainly instead of hidden.
        public var notes: [String]
        public var model: ModelPass
        /// Seconds the nightly run took (gather + build).
        public var seconds: Double?

        public func items(_ s: Section) -> [Item] { items.filter { $0.section == s } }
        public var headlineItems: [Item] { headlines.compactMap { id in items.first { $0.id == id } } }
    }

    // MARK: Inputs (facts, gathered by FlashbackGather or a test fixture)

    public struct SessionFact: Codable, Equatable, Sendable {
        public var id: String          // "<agent>:<session id>"
        public var agent: String
        public var account: String
        public var model: String
        public var start: Date
        public var end: Date
        public var repo: String
        public var cwd: String
        public var ask: String         // redacted, one line
        public var tickets: [String]
        public var tokens: Int
        public var costUSD: Double?
        public var transcript: String?
        public var filesTouched: [String]
        public init(id: String, agent: String, account: String = "", model: String = "", start: Date, end: Date, repo: String,
                    cwd: String = "", ask: String, tickets: [String] = [], tokens: Int = 0, costUSD: Double? = nil,
                    transcript: String? = nil, filesTouched: [String] = []) {
            self.id = id; self.agent = agent; self.account = account; self.model = model; self.start = start; self.end = end
            self.repo = repo; self.cwd = cwd; self.ask = ask; self.tickets = tickets; self.tokens = tokens; self.costUSD = costUSD
            self.transcript = transcript; self.filesTouched = filesTouched
        }
    }

    public struct CommitFact: Codable, Equatable, Sendable {
        public var sha: String
        public var repo: String        // label ("labs/oneroof")
        public var repoPath: String
        public var subject: String
        public var at: Date
        public var files: [String]     // repo-relative, with a status letter prefix ("A docs/x.md")
        public var branches: [String]
        public init(sha: String, repo: String, repoPath: String = "", subject: String, at: Date, files: [String] = [], branches: [String] = []) {
            self.sha = sha; self.repo = repo; self.repoPath = repoPath; self.subject = subject; self.at = at; self.files = files; self.branches = branches
        }
        public var isMerge: Bool { subject.hasPrefix("Merge ") }
    }

    public struct TagFact: Codable, Equatable, Sendable {
        public var name: String
        public var repo: String
        public var repoPath: String
        public var at: Date
        public init(name: String, repo: String, repoPath: String = "", at: Date) { self.name = name; self.repo = repo; self.repoPath = repoPath; self.at = at }
        /// A release tag (v1.2.3), not a bookkeeping tag (wt-done/…).
        public var isRelease: Bool { name.range(of: #"^v?\d+\.\d+(\.\d+)?$"#, options: .regularExpression) != nil }
    }

    public struct IssueFact: Codable, Equatable, Sendable {
        public var key: String
        public var title: String
        public var state: String
        public var stateType: String   // completed · started · unstarted · backlog · canceled
        public var url: String?
        public var at: Date
        public init(key: String, title: String, state: String, stateType: String, url: String? = nil, at: Date) {
            self.key = key; self.title = title; self.state = state; self.stateType = stateType; self.url = url; self.at = at
        }
    }

    public struct LoopRunFact: Codable, Equatable, Sendable {
        public var id: String
        public var loop: String
        public var title: String
        public var result: String      // pass · fail · stop · staged …
        public var summary: String
        public var at: Date
        public var costUSD: Double?
        public var journal: String?
        public init(id: String, loop: String, title: String, result: String, summary: String, at: Date, costUSD: Double? = nil, journal: String? = nil) {
            self.id = id; self.loop = loop; self.title = title; self.result = result; self.summary = summary; self.at = at
            self.costUSD = costUSD; self.journal = journal
        }
        public var failed: Bool { ["fail", "failed", "error", "stop", "stopped", "missed", "timeout"].contains(result.lowercased()) }
    }

    /// A next-session handoff: what was done and what comes next, from its file name (`<date>_<time>_<code>-<what>_NEXT-<action>…`).
    public struct HandoffFact: Codable, Equatable, Sendable {
        public var path: String
        public var at: Date
        public var did: String
        public var next: [String]
        public init(path: String, at: Date, did: String, next: [String]) { self.path = path; self.at = at; self.did = did; self.next = next }
    }

    public struct Inputs: Sendable {
        public var windowStart: Date
        public var windowEnd: Date
        public var sessions: [SessionFact] = []
        public var commits: [CommitFact] = []
        public var tags: [TagFact] = []
        public var issues: [IssueFact] = []
        public var loopRuns: [LoopRunFact] = []
        public var handoffs: [HandoffFact] = []
        public var learnings: [FlashbackLearnings.Entry] = []
        /// Recurring ledger entries (seen on 2+ days), most frequent first.
        public var recurring: [FlashbackLearnings.Entry] = []
        public var drift: [FlashbackDrift.Finding] = []
        public var notes: [String] = []
        public var calendar = Calendar.current
        public init(windowStart: Date, windowEnd: Date) { self.windowStart = windowStart; self.windowEnd = windowEnd }

        /// Every source key a line may cite: the golden check fails a line citing anything else.
        public var knownSources: Set<String> {
            var k = Set<String>()
            for s in sessions { k.insert("session:" + s.id) }
            for c in commits { k.insert("commit:" + c.repo + "@" + c.sha) }
            for t in tags { k.insert("tag:" + t.repo + "@" + t.name) }
            for i in issues { k.insert("issue:" + i.key) }
            for r in loopRuns { k.insert("loopRun:" + r.id) }
            for h in handoffs { k.insert("handoff:" + (h.path as NSString).lastPathComponent) }
            for l in learnings + recurring { for s in l.sources { k.insert(s.key) } }
            for d in drift { for s in d.sources { k.insert(s.key) } }
            return k
        }
    }

    /// The window a digest covers: the 24 h before `now`.
    public static func window(now: Date) -> (start: Date, end: Date) { (now.addingTimeInterval(-86_400), now) }

    public static func dayString(_ d: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    // MARK: Building

    static func commitSource(_ c: CommitFact) -> Source {
        Source(.commit, ref: c.repo + "@" + c.sha, label: c.sha, path: c.repoPath.isEmpty ? nil : c.repoPath)
    }
    static func sessionSource(_ s: SessionFact) -> Source {
        Source(.session, ref: s.id, label: s.agent.capitalized + " · " + String(s.id.split(separator: ":").last?.prefix(8) ?? ""), path: s.transcript)
    }

    public static func build(_ i: Inputs, generatedAt: Date = Date(), modelCapUSD: Double = FlashbackCostCap.defaultCapUSD) -> Digest {
        var items: [Item] = []
        let inWindow: (Date) -> Bool = { $0 >= i.windowStart && $0 < i.windowEnd }
        let sessions = i.sessions.filter { $0.end >= i.windowStart && $0.start < i.windowEnd }
        let commits = i.commits.filter { inWindow($0.at) }
        let tags = i.tags.filter { inWindow($0.at) && $0.isRelease }
        let issues = i.issues.filter { inWindow($0.at) }
        let runs = i.loopRuns.filter { inWindow($0.at) }
        // Handoff names lose a key's case and dash ("lab 2949"): restore the keys whose team appears in the day's tickets.
        let teams = Set((commits.flatMap { TranscriptReader.tickets(in: $0.subject) } + i.sessions.flatMap(\.tickets) + i.issues.map(\.key))
            .compactMap { $0.split(separator: "-").first.map(String.init) })
        let handoffs = i.handoffs.filter { inWindow($0.at) }.sorted { $0.at > $1.at }
            .map { h in HandoffFact(path: h.path, at: h.at, did: restoreKeys(h.did, teams: teams), next: h.next.map { restoreKeys($0, teams: teams) }) }

        // Shipped: release tags, issues completed, develop → main merges (a production deploy in this workspace).
        for t in tags.sorted(by: { $0.at > $1.at }) {
            items.append(Item(id: "shipped.tag.\(t.repo).\(t.name)", section: .shipped, text: "Released \(t.repo) \(t.name)",
                              sources: [Source(.tag, ref: t.repo + "@" + t.name, label: t.name, path: t.repoPath.isEmpty ? nil : t.repoPath)],
                              repo: t.repo, at: t.at))
        }
        let mainMerges = commits.filter { $0.isMerge && $0.subject.contains("/develop") }
        for (repo, cs) in Dictionary(grouping: mainMerges, by: \.repo).sorted(by: { $0.key < $1.key }) {
            let last = cs.max { $0.at < $1.at }!
            items.append(Item(id: "shipped.main.\(repo)", section: .shipped,
                              text: "Promoted \(repo) to main" + (cs.count > 1 ? " \(cs.count) times" : ""),
                              detail: "develop → main merge" + (cs.count > 1 ? "s" : ""), sources: cs.map(commitSource), repo: repo, at: last.at))
        }
        let done = issues.filter { $0.stateType == "completed" }
        if !done.isEmpty {
            items.append(Item(id: "shipped.issues", section: .shipped,
                              text: plural(done.count, "issue") + " completed",
                              detail: done.prefix(6).map { "\($0.key) \($0.title)" }.joined(separator: " · "),
                              sources: done.map { Source(.issue, ref: $0.key, url: $0.url) }))
        }

        // Did: what each handoff says was done, then the work per repo (sessions and commits).
        for h in handoffs {
            items.append(Item(id: "did.handoff.\((h.path as NSString).lastPathComponent)", section: .did, text: h.did,
                              sources: [Source(.handoff, ref: (h.path as NSString).lastPathComponent, label: "handoff", path: h.path)], at: h.at))
        }
        let repos = Set(sessions.map(\.repo)).union(commits.map(\.repo))
        var perRepo: [(String, Int, Item)] = []
        for repo in repos {
            let ss = sessions.filter { $0.repo == repo }.sorted { $0.start < $1.start }
            let cs = commits.filter { $0.repo == repo && !$0.isMerge }.sorted { $0.at < $1.at }
            guard !ss.isEmpty || !cs.isEmpty else { continue }
            var parts: [String] = []
            if !ss.isEmpty {
                let byAgent = Dictionary(grouping: ss, by: \.agent).map { "\($0.key.capitalized) \($0.value.count)" }.sorted().joined(separator: ", ")
                parts.append(plural(ss.count, "session") + " (\(byAgent))")
            }
            if !cs.isEmpty { parts.append(plural(cs.count, "commit")) }
            let tickets = Array(Set(cs.flatMap { TranscriptReader.tickets(in: $0.subject) } + ss.flatMap(\.tickets))).sorted().prefix(8)
            var detail = cs.suffix(3).reversed().map { $0.subject }.joined(separator: " · ")
            if detail.isEmpty { detail = ss.suffix(2).map(\.ask).joined(separator: " · ") }
            if !tickets.isEmpty { detail += (detail.isEmpty ? "" : "\n") + tickets.joined(separator: " ") }
            let item = Item(id: "did.repo.\(repo)", section: .did, text: "\(repo): " + parts.joined(separator: ", "), detail: detail,
                            sources: ss.map(sessionSource) + cs.map(commitSource), repo: repo,
                            at: (ss.map(\.end) + cs.map(\.at)).max())
            perRepo.append((repo, ss.count * 2 + cs.count, item))
        }
        items += perRepo.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }.map(\.2)

        // In flight: each handoff's next step; issues that moved to a started state.
        for h in handoffs {
            for (n, next) in h.next.enumerated() where !next.isEmpty {
                items.append(Item(id: "inflight.handoff.\((h.path as NSString).lastPathComponent).\(n)", section: .inFlight, text: next,
                                  sources: [Source(.handoff, ref: (h.path as NSString).lastPathComponent, label: "handoff", path: h.path)], at: h.at))
            }
        }
        let started = issues.filter { $0.stateType == "started" }
        for (state, list) in Dictionary(grouping: started, by: \.state).sorted(by: { $0.key < $1.key }) {
            items.append(Item(id: "inflight.issues.\(state)", section: .inFlight, text: plural(list.count, "issue") + " moved to \(state)",
                              detail: list.prefix(6).map { "\($0.key) \($0.title)" }.joined(separator: " · "),
                              sources: list.map { Source(.issue, ref: $0.key, url: $0.url) }))
        }

        // Loops learned: each loop that failed, once, with how often and its latest words; then the runs that went fine.
        let failed = runs.filter(\.failed)
        for (loop, list) in Dictionary(grouping: failed, by: \.loop).sorted(by: { $0.value.count != $1.value.count ? $0.value.count > $1.value.count : $0.key < $1.key }) {
            let last = list.max { $0.at < $1.at }!
            let why = last.summary.isEmpty ? "" : ": " + oneLine(last.summary, 160)
            items.append(Item(id: "loops.failed.\(loop)", section: .loopsLearned,
                              text: "\(last.title) failed" + (list.count > 1 ? " \(list.count) times" : "") + why,
                              sources: list.sorted { $0.at > $1.at }.map { Source(.loopRun, ref: $0.id, label: $0.loop, path: $0.journal) },
                              at: last.at))
        }
        let fine = runs.filter { !$0.failed }
        if !fine.isEmpty {
            let names = Dictionary(grouping: fine, by: \.title).map { $0.value.count > 1 ? "\($0.key) ×\($0.value.count)" : $0.key }.sorted()
            items.append(Item(id: "loops.fine", section: .loopsLearned, text: plural(fine.count, "loop run") + " went fine",
                              detail: names.prefix(10).joined(separator: " · ") + (names.count > 10 ? " · and \(names.count - 10) more" : ""),
                              sources: fine.map { Source(.loopRun, ref: $0.id, label: $0.loop, path: $0.journal) }))
        }

        // Agents learned: gotchas and memory notes written in the window (the ledger says how often each came up).
        for l in i.learnings where l.kind == .agent || l.kind == .loop {
            items.append(Item(id: "learned.\(l.key)", section: l.kind == .loop ? .loopsLearned : .agentsLearned, text: l.title,
                              detail: l.detail, sources: l.sources, at: l.lastSeen, count: l.days.count))
        }

        // Drift.
        for d in i.drift {
            items.append(Item(id: "drift.\(d.rule).\(d.subject)", section: .drift, text: d.text, detail: d.fix, sources: d.sources,
                              agent: d.agent, repo: d.repo, at: d.at, rule: d.rule))
        }

        // Getting better at: what keeps coming back (ledger), each with its proposal.
        for l in i.recurring.prefix(3) {
            items.append(Item(id: "better.\(l.key)", section: .gettingBetter, text: l.title,
                              detail: l.kind == .proposal ? l.detail : "Came up on \(l.days.count) days. " + l.detail,
                              sources: l.sources, at: l.lastSeen, count: l.days.count))
        }

        // Questions: next steps that wait on the owner.
        for h in handoffs {
            for (n, next) in h.next.enumerated() where next.lowercased().contains("owner") {
                items.append(Item(id: "q.\((h.path as NSString).lastPathComponent).\(n)", section: .questions, text: next,
                                  sources: [Source(.handoff, ref: (h.path as NSString).lastPathComponent, label: "handoff", path: h.path)], at: h.at))
            }
        }
        items = dedupe(items)

        var counts = Counts()
        counts.sessions = sessions.count
        counts.commits = commits.filter { !$0.isMerge }.count
        counts.shipped = items.filter { $0.section == .shipped }.count
        counts.loopRuns = runs.count
        counts.loopFailures = failed.count
        counts.drift = i.drift.count
        counts.learned = items.filter { $0.section == .agentsLearned || $0.section == .loopsLearned }.count
        counts.tokens = sessions.reduce(0) { $0 + $1.tokens }
        let priced = sessions.compactMap(\.costUSD)
        counts.costEstimateUSD = priced.isEmpty ? nil : priced.reduce(0, +)

        // Headlines: what shipped first, then the busiest repo, then drift if any.
        var heads: [String] = []
        heads += items.filter { $0.section == .shipped }.prefix(2).map(\.id)
        if let d = items.first(where: { $0.section == .drift }) { heads.append(d.id) }
        heads += items.filter { $0.section == .did && $0.repo != nil }.prefix(3).map(\.id)
        heads += items.filter { $0.section == .did }.prefix(3).map(\.id)
        var seen = Set<String>()
        heads = heads.filter { seen.insert($0).inserted }

        return Digest(date: dayString(i.windowEnd.addingTimeInterval(-1), calendar: i.calendar), windowStart: i.windowStart, windowEnd: i.windowEnd,
                      generatedAt: generatedAt, counts: counts, items: items, headlines: Array(heads.prefix(3)), notes: i.notes,
                      model: ModelPass(capUSD: modelCapUSD, note: "Model summary off: the digest is built from facts only."))
    }

    /// "Lab 2949 machine regression" → "LAB-2949 machine regression" when LAB is a team seen today.
    public static func restoreKeys(_ text: String, teams: Set<String>) -> String {
        guard !teams.isEmpty else { return text }
        var words = text.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        var i = 0
        while i + 1 < words.count {
            let up = words[i].uppercased()
            if teams.contains(up), !words[i + 1].isEmpty, words[i + 1].allSatisfy(\.isNumber) {
                words[i] = up + "-" + words[i + 1]; words.remove(at: i + 1)
            }
            i += 1
        }
        return words.joined(separator: " ")
    }

    static func dedupe(_ items: [Item]) -> [Item] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.id).inserted }
    }

    public static func plural(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }

    static func oneLine(_ s: String, _ max: Int) -> String {
        let one = s.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        return one.count > max ? String(one.prefix(max - 1)) + "…" : one
    }

    // MARK: Files

    public static var root: String { Workspace.appSupport + "/flashback" }
    public static func digestPath(date: String, root: String = Flashback.root) -> String { root + "/digest/\(date).json" }

    public static func encoder() -> JSONEncoder {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.prettyPrinted, .sortedKeys]; return e
    }
    public static func decoder() -> JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }

    public static func write(_ d: Digest, root: String = Flashback.root) throws -> String {
        let p = digestPath(date: d.date, root: root)
        try FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try encoder().encode(d).write(to: URL(fileURLWithPath: p), options: .atomic)
        return p
    }

    public static func read(date: String, root: String = Flashback.root) -> Digest? {
        FileManager.default.contents(atPath: digestPath(date: date, root: root)).flatMap { try? decoder().decode(Digest.self, from: $0) }
    }

    /// The dates that have a digest, newest first.
    public static func dates(root: String = Flashback.root) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: root + "/digest")) ?? [])
            .filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }.sorted(by: >)
    }

    /// The newest digest on disk.
    public static func latest(root: String = Flashback.root) -> Digest? { dates(root: root).lazy.compactMap { read(date: $0, root: root) }.first }
}
