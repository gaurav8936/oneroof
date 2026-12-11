import Foundation

/// LAB-2959 · the nightly digest's hard cost cap. The digest itself is built from facts and costs nothing; only the
/// optional model summary spends money, and it never starts when its estimate would pass the cap (and stops, saying so,
/// when the spend reaches it).
public struct FlashbackCostCap: Equatable, Sendable {
    /// $0.25 a night: one cheap-model summary of a digest is well under it (set after measuring, LAB-2959).
    public static let defaultCapUSD = 0.25
    public var capUSD: Double
    public private(set) var spentUSD = 0.0
    public init(capUSD: Double = FlashbackCostCap.defaultCapUSD) { self.capUSD = max(0, capUSD) }

    /// Whether a call estimated at `estimateUSD` may start.
    public func allows(_ estimateUSD: Double) -> Bool { !reached && spentUSD + max(0, estimateUSD) <= capUSD + 1e-9 }

    /// Record what a call cost; false when the cap is now reached (no further call starts).
    @discardableResult
    public mutating func spend(_ usd: Double) -> Bool { spentUSD += max(0, usd); return spentUSD < capUSD - 1e-9 }

    public var reached: Bool { spentUSD >= capUSD - 1e-9 }
}

/// LAB-2955 · the nightly run: archive the sessions, gather the day's facts from this Mac (read-only), detect drift,
/// update the learnings ledger, build the digest and write it. Deterministic; `oneroof-flashback digest` and the
/// Flashback page's "Build now" both call `FlashbackNightly.run`.
public enum FlashbackNightly {
    public struct Options: Sendable {
        public var now = Date()
        public var root = Flashback.root
        public var projectsRoot = Workspace.projectsRoot
        public var sharedRoot = Workspace.sharedRoot
        public var home = NSHomeDirectory()
        public var archiveDays = 7
        public var useLinear = true
        public var capUSD = FlashbackCostCap.defaultCapUSD
        public var redactor: FlashbackRedacting = FlashbackNightly.defaultRedactor
        public var pricing: FlashbackPricing = FlashbackNightly.defaultPricing
        public init() {}
    }

    public struct Result: Sendable {
        public var digest: Flashback.Digest
        public var path: String
        public var ingest: FlashbackArchive.IngestResult
    }

    public static func run(_ o: Options = Options()) throws -> Result {
        let t0 = Date()
        let (start, end) = Flashback.window(now: o.now)
        let archive = try FlashbackArchive(path: FlashbackArchive.defaultPath(root: o.root))
        let ingest = archive.ingest(home: o.home, days: o.archiveDays, now: o.now, redactor: o.redactor, pricing: o.pricing, projectsRoot: o.projectsRoot)
        var i = Flashback.Inputs(windowStart: start, windowEnd: end)
        i.sessions = archive.sessions(from: start, to: end)

        let repos = Workspace.listRepos(root: o.projectsRoot)
        var remotes: [FlashbackDrift.RepoRemote] = []
        var releases: [FlashbackDrift.Release] = []
        for repo in repos {
            let label = Workspace.repoLabel(for: repo, root: o.projectsRoot)
            i.commits += commits(repo: repo, label: label, since: start, until: end)
            let tags = self.tags(repo: repo, label: label, since: start, until: end)
            i.tags += tags
            for t in tags where t.isRelease {
                // The CHANGELOG as it was at the tag (nil = the repo has none there).
                let log = git(["-C", repo, "show", t.name + ":CHANGELOG.md"], timeout: 10)
                releases.append(.init(tag: t, changelog: log.isEmpty ? nil : log))
            }
            let rel = repo.hasPrefix(o.projectsRoot + "/") ? String(repo.dropFirst(o.projectsRoot.count + 1)) : repo
            remotes.append(.init(repo: label, path: repo, relPath: rel, pushURL: pushURL(repo)))
        }

        // Loop runs from the outcome ledger, titled from the loop files.
        let loopStore = LoopStore(root: LoopStore.defaultRoot, builtIns: [], fileLoops: LoopFiles.load(folder: LoopStore.defaultRoot, repoPath: o.projectsRoot))
        let titles = Dictionary(loopStore.all().map { ($0.id, $0.displayTitle) }, uniquingKeysWith: { a, _ in a })
        let ledgerPath = LoopLedger.defaultPath(loopsRoot: loopStore.root)
        if FileManager.default.fileExists(atPath: ledgerPath), let led = try? LoopLedger(path: ledgerPath) {
            let iso = ISO8601DateFormatter()
            i.loopRuns = led.runs(from: start, to: end).compactMap { r in
                guard let at = iso.date(from: r.started) ?? isoFrac.date(from: r.started) else { return nil }
                return .init(id: r.id, loop: r.loop, title: titles[r.loop] ?? r.loop, result: r.result, summary: o.redactor.scrub(r.summary),
                             at: at, costUSD: r.cost, journal: r.journalRef.isEmpty ? nil : r.journalRef)
            }
        } else { i.notes.append("No loop ledger on this Mac yet: loop runs are not counted.") }

        // Handoffs, gotchas and memory notes written in the window.
        i.handoffs = handoffs(folder: o.sharedRoot + "/docs/next-session-handoff", since: start, until: end, redactor: o.redactor)
        let day = Flashback.dayString(end.addingTimeInterval(-1))
        var seen: [FlashbackLearnings.Entry] = []
        for dir in gotchaFolders(projectsRoot: o.projectsRoot, sharedRoot: o.sharedRoot) {
            for (p, m) in files(in: dir, ext: "md", since: start, until: end) where !(p as NSString).lastPathComponent.hasPrefix("_") {
                if let t = try? String(contentsOfFile: p, encoding: .utf8) { seen.append(FlashbackLearnings.gotcha(path: p, text: o.redactor.scrub(t), at: m, day: day)) }
            }
        }
        for dir in memoryFolders(home: o.home) {
            for (p, m) in files(in: dir, ext: "md", since: start, until: end) where (p as NSString).lastPathComponent.hasPrefix("feedback_") {
                if let t = try? String(contentsOfFile: p, encoding: .utf8) { seen.append(FlashbackLearnings.memory(path: p, text: o.redactor.scrub(t), at: m, day: day)) }
            }
        }
        for r in i.loopRuns where r.failed { seen.append(FlashbackLearnings.loopRun(r, day: day)) }

        // Drift.
        let rules = FlashbackDrift.loadRules(root: o.root)
        var facts = FlashbackDrift.Facts()
        facts.docsFolders = FlashbackDrift.changedDocsFolders(roots: FlashbackDrift.docsRoots(rules, projectsRoot: o.projectsRoot), since: start)
        facts.commits = i.commits
        facts.remotes = remotes
        facts.releases = releases
        facts.sessions = i.sessions
        i.drift = FlashbackDrift.detect(facts, rules: rules, projectsRoot: o.projectsRoot)
        seen += i.drift.map { FlashbackLearnings.proposal($0, day: day) }

        // The ledger: today's sightings first, then what recurs.
        var ledger = FlashbackLearnings.load(root: o.root)
        ledger.record(seen)
        try? FlashbackLearnings.save(ledger, root: o.root)
        i.learnings = seen.filter { $0.kind != .proposal && $0.kind != .loop }.compactMap { ledger.entries[$0.key] }
        i.recurring = ledger.recurring()

        // Linear, when it is connected: issues that changed state in the window.
        if o.useLinear {
            let client = LinearClient()
            if client.hasKey {
                do { i.issues = try issues(client, since: start) } catch { i.notes.append("Linear could not be read: \(error)") }
            } else { i.notes.append("Linear is not connected: issue moves are not counted.") }
        }

        var d = Flashback.build(i, generatedAt: Date(), modelCapUSD: o.capUSD)
        d.seconds = Date().timeIntervalSince(t0)
        let path = try Flashback.write(d, root: o.root)
        return Result(digest: d, path: path, ingest: ingest)
    }

    static let isoFrac: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()

    // MARK: git (read-only)

    static func git(_ args: [String], timeout: TimeInterval = 20) -> String {
        let (rc, out) = Foundations.run("/usr/bin/git", args, timeout: timeout)
        return rc == 0 ? out : ""
    }

    /// Commits in [since, until) on every ref, with the files each added or changed (status + path).
    public static func commits(repo: String, label: String, since: Date, until: Date) -> [Flashback.CommitFact] {
        let out = git(["-C", repo, "log", "--all", "--since=@\(Int(since.timeIntervalSince1970))", "--until=@\(Int(until.timeIntervalSince1970))",
                       "-n", "400", "--name-status", "--format=%x1e%h%x1f%ct%x1f%s%x1f%D"], timeout: 30)
        return parseLog(out, repo: label, repoPath: repo)
    }

    public static func parseLog(_ out: String, repo: String, repoPath: String) -> [Flashback.CommitFact] {
        var all: [Flashback.CommitFact] = []
        for rec in out.split(separator: "\u{1e}") {
            let lines = rec.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            guard let head = lines.first else { continue }
            let f = head.split(separator: "\u{1f}", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 3, let t = Double(f[1]) else { continue }
            let refs: [String] = f.count > 3 ? f[3].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } : []
            let c = Flashback.CommitFact(sha: f[0], repo: repo, repoPath: repoPath, subject: f[2], at: Date(timeIntervalSince1970: t),
                                         files: Array(lines.dropFirst().prefix(200)), branches: refs)
            // A commit cherry-picked onto a lift branch (or rebased) is the same work: keep the newest copy only.
            if c.isMerge || !all.contains(where: { $0.subject == c.subject && !$0.isMerge }) { all.append(c) }
        }
        return all
    }

    public static func tags(repo: String, label: String, since: Date, until: Date) -> [Flashback.TagFact] {
        git(["-C", repo, "for-each-ref", "refs/tags", "--sort=-creatordate", "--count=30", "--format=%(refname:short)%1f%(creatordate:unix)"])
            .split(separator: "\n").compactMap { l in
                let f = l.split(separator: "\u{1f}").map(String.init)
                guard f.count == 2, let t = Double(f[1]) else { return nil }
                let at = Date(timeIntervalSince1970: t)
                return at >= since && at < until ? Flashback.TagFact(name: f[0], repo: label, repoPath: repo, at: at) : nil
            }
    }

    static func pushURL(_ repo: String) -> String {
        git(["-C", repo, "remote", "get-url", "--push", "origin"]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Files

    static func files(in dir: String, ext: String, since: Date, until: Date) -> [(String, Date)] {
        let fm = FileManager.default
        return ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).compactMap { n in
            guard n.hasSuffix("." + ext) else { return nil }
            let p = dir + "/" + n
            guard let m = (try? fm.attributesOfItem(atPath: p))?[.modificationDate] as? Date, m >= since, m < until else { return nil }
            return (p, m)
        }.sorted { $0.1 > $1.1 }
    }

    static func gotchaFolders(projectsRoot: String, sharedRoot: String) -> [String] {
        var out = [sharedRoot + "/docs/gotchas"]
        let fm = FileManager.default
        for repo in Workspace.listRepos(root: projectsRoot) where repo != sharedRoot {
            for c in [repo + "/gotchas", repo + "/docs/gotchas"] where fm.fileExists(atPath: c) { out.append(c) }
        }
        return out
    }

    /// Each Claude account's project memory folders (`~/.claude*/projects/*/memory`).
    static func memoryFolders(home: String) -> [String] {
        let fm = FileManager.default
        var out: [String] = []
        for h in ((try? fm.contentsOfDirectory(atPath: home)) ?? []) where h.hasPrefix(".claude") {
            let projects = "\(home)/\(h)/projects"
            for p in ((try? fm.contentsOfDirectory(atPath: projects)) ?? []) {
                let m = "\(projects)/\(p)/memory"
                if fm.fileExists(atPath: m) { out.append(m) }
            }
        }
        return out
    }

    /// Handoffs written in the window, from their file names.
    public static func handoffs(folder: String, since: Date, until: Date, redactor: FlashbackRedacting) -> [Flashback.HandoffFact] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).compactMap { n -> Flashback.HandoffFact? in
            guard let h = handoff(fileName: n, folder: folder) else { return nil }
            guard h.at >= since && h.at < until else { return nil }
            return Flashback.HandoffFact(path: h.path, at: h.at, did: redactor.scrub(h.did), next: h.next.map(redactor.scrub))
        }
    }

    /// `2026-12-10_0911_<code>-<what>_NEXT-<action>[_NEXT-<action>]_NEXT-SESSION-opening-message.txt` → when, what was
    /// done (in words), and each next step. nil for a file that does not follow the name.
    public static func handoff(fileName n: String, folder: String, calendar: Calendar = .current) -> Flashback.HandoffFact? {
        guard n.hasSuffix(".txt") || n.hasSuffix(".md") else { return nil }
        var base = (n as NSString).deletingPathExtension
        for suffix in ["_NEXT-SESSION-opening-message", "_NEXT-SESSION"] where base.hasSuffix(suffix) { base = String(base.dropLast(suffix.count)) }
        let parts = base.components(separatedBy: "_NEXT-")
        let head = parts[0].split(separator: "_", maxSplits: 2).map(String.init)
        guard head.count == 3, head[0].count == 10, head[1].count == 4, let hh = Int(head[1].prefix(2)), let mm = Int(head[1].suffix(2)) else { return nil }
        let ymd = head[0].split(separator: "-").compactMap { Int($0) }
        guard ymd.count == 3, let at = calendar.date(from: DateComponents(year: ymd[0], month: ymd[1], day: ymd[2], hour: hh, minute: mm)) else { return nil }
        let did = FlashbackLearnings.words(fromSlug: head[2])
        let next = parts.dropFirst().map { FlashbackLearnings.words(fromSlug: $0) }.filter { !$0.isEmpty }
        return Flashback.HandoffFact(path: folder + "/" + n, at: at, did: did, next: next)
    }

    // MARK: Linear (read-only)

    static func issues(_ c: LinearClient, since: Date) throws -> [Flashback.IssueFact] {
        let iso = ISO8601DateFormatter()
        let q = """
        query($since: DateTimeOrDuration!) { issues(first: 150, filter: { updatedAt: { gte: $since } }, orderBy: updatedAt) {
          nodes { identifier title url updatedAt completedAt startedAt state { name type } } } }
        """
        let data = try c.gql(q, ["since": iso.string(from: since)])
        let nodes = ((data["issues"] as? [String: Any])?["nodes"] as? [[String: Any]]) ?? []
        return nodes.compactMap { n in
            guard let key = n["identifier"] as? String, let st = n["state"] as? [String: Any] else { return nil }
            let type = st["type"] as? String ?? ""
            // When it moved: completed or started in the window; a plain edit is not a move.
            let moved = (type == "completed" ? n["completedAt"] : type == "started" ? n["startedAt"] : nil) as? String
            guard let m = moved.flatMap({ isoFrac.date(from: $0) ?? iso.date(from: $0) }), m >= since else { return nil }
            return Flashback.IssueFact(key: key, title: n["title"] as? String ?? "", state: st["name"] as? String ?? "", stateType: type,
                                       url: n["url"] as? String, at: m)
        }
    }
}
