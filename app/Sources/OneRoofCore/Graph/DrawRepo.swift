import Foundation

// LAB-2653 · V2 F9 batch 4 (gap analysis E9 (b)) · "Draw this repo": a builder-crew recipe that proposes a graph as a
// diff. The recipe template (`DrawRepo.recipe`) is the crew a person runs on a repository:
//   scan  (agent)    run the importers to find the definitions One Roof reads (`CodeImport.detect` over the repo's .py / .yaml files)
//   draft (agent)    draw the system as a graph: start from the imports, merge them, name what each step does
//   check (agent)    independent of the drafter (C1): the canvas checks on the proposal; PASS, or the problems back
//   finish line      `oneroof-check` on the proposed recipe
// `DrawRepo.propose` runs that crew in process with the drafting agent behind `DrawRepoDrafter`. One Roof never calls
// a paid agent here: the tests use a scripted drafter, and the app offers the recipe to a builder crew the person runs
// (with its own budget). The result is a proposal and its `GraphDiff` against the recipe on the canvas (or an empty
// one), which the person reviews in the Compare view and applies as one undo step, or not at all.

/// The agent step of the crew: draws (and on a send-back, fixes) the proposal.
public protocol DrawRepoDrafter {
    /// Round 1 gets the imports' merged draft; later rounds get the problems the check sent back.
    func draft(_ base: Graph, scan: DrawRepo.Scan, problems: [CanvasProblem], round: Int) throws -> Graph
}

/// A drafter that plays back fixed edits, round by round (tests, demos). Round n applies `rounds[n-1]`; past the
/// list it returns the graph unchanged.
public struct ScriptedDrafter: DrawRepoDrafter {
    public var rounds: [@Sendable (inout Graph) -> Void]
    public init(_ rounds: [@Sendable (inout Graph) -> Void]) { self.rounds = rounds }
    public func draft(_ base: Graph, scan: DrawRepo.Scan, problems: [CanvasProblem], round: Int) throws -> Graph {
        var g = base
        if rounds.indices.contains(round - 1) { rounds[round - 1](&g) }
        return g
    }
}

public enum DrawRepo {
    /// What the scan step found.
    public struct Found: Equatable, Sendable {
        public var path: String
        public var format: CodeImport.Format
    }

    public struct Scan: Equatable, Sendable {
        public var repo: String
        public var found: [Found]
        /// Files looked at.
        public var looked: Int
    }

    public struct Proposal: Sendable {
        public var scan: Scan
        public var imports: [CodeImport]
        public var graph: Graph
        public var diff: GraphDiff
        public var rounds: Int
        /// The check's verdict on the last round: PASS when no error problem is left at the design place.
        public var verdict: Condition.Verdict
        public var problems: [CanvasProblem]
        /// The crew's steps as run (`scan`, `draft 1`, `check 1: FAIL (2 errors)` …).
        public var log: [String]
    }

    public struct Refusal: Error, LocalizedError, Equatable { public var message: String; public var errorDescription: String? { message } }

    static let skip: Set<String> = [".git", ".build", "node_modules", ".venv", "venv", "__pycache__", ".worktrees", "build", "dist"]

    /// The scan step: every .py / .yaml / .yml file (up to `limit`) whose content is a definition One Roof reads.
    public static func scan(_ repo: String, limit: Int = 2000) -> Scan {
        (try? scan(repo, limit: limit, progress: nil, isCancelled: { false })) ?? Scan(repo: repo, found: [], looked: 0)
    }

    /// LAB-2802 · the same scan, off the main thread: `progress` is called with the files looked at so far (every
    /// `progressEvery` files, and once at the end), and `isCancelled` is asked before each file; a cancelled scan
    /// throws `Refusal(cancelled)` and returns nothing.
    public static let cancelled = "Draw this repo was cancelled: nothing changed"
    public static let progressEvery = 25
    public static func scan(_ repo: String, limit: Int = 2000, progress: (@Sendable (Int) -> Void)?, isCancelled: @Sendable () -> Bool) throws -> Scan {
        var found: [Found] = [], looked = 0
        let fm = FileManager.default
        guard let e = fm.enumerator(atPath: repo) else { return Scan(repo: repo, found: [], looked: 0) }
        while let rel = e.nextObject() as? String {
            if isCancelled() { throw Refusal(message: cancelled) }
            let name = (rel as NSString).lastPathComponent
            if skip.contains(name) { e.skipDescendants(); continue }
            guard ["py", "yaml", "yml"].contains((rel as NSString).pathExtension.lowercased()) else { continue }
            looked += 1
            if looked > limit { break }
            if looked % progressEvery == 0 { progress?(looked) }
            guard let d = fm.contents(atPath: (repo as NSString).appendingPathComponent(rel)), d.count < 512 * 1024,
                  let text = String(data: d, encoding: .utf8), let f = CodeImport.detect(text, filename: name) else { continue }
            found.append(Found(path: rel, format: f))
        }
        // Lab plug-ins first (they hold the whole pipeline), then graphs, then crews; by path within a format.
        let rank: [CodeImport.Format: Int] = [.labPipeline: 0, .stateGraph: 1, .crew: 2]
        found.sort { (rank[$0.format]!, $0.path) < (rank[$1.format]!, $1.path) }
        progress?(looked)
        return Scan(repo: repo, found: found, looked: looked)
    }

    /// What the crew reads before any agent step: the scan, each definition imported, and the log so far. Pure file
    /// reads (no agent, no check), so the Designer runs it off the main thread and keeps the canvas responsive.
    public struct Gathered: Sendable {
        public var scan: Scan
        public var imports: [CodeImport]
        public var log: [String]
    }

    public static func gather(repo: String, limit: Int = 2000, progress: (@Sendable (Int) -> Void)? = nil,
                              isCancelled: @Sendable () -> Bool = { false }) throws -> Gathered {
        let s = try scan(repo, limit: limit, progress: progress, isCancelled: isCancelled)
        var log = ["scan: \(s.found.count) definition(s) in \(s.looked) file(s)" + (s.found.isEmpty ? "" : " — " + s.found.map { "\($0.path) (\($0.format.rawValue))" }.joined(separator: ", "))]
        guard !s.found.isEmpty else { throw Refusal(message: "no definition One Roof reads in \(repo): a lab plug-in, a Python state graph or a crew") }
        var imports: [CodeImport] = []
        for f in s.found {
            if isCancelled() { throw Refusal(message: cancelled) }
            guard let text = try? String(contentsOfFile: (repo as NSString).appendingPathComponent(f.path), encoding: .utf8) else { continue }
            do { imports.append(try CodeImport.read(text, format: f.format, filename: (f.path as NSString).lastPathComponent)) }
            catch { log.append("import \(f.path): \((error as? LocalizedError)?.errorDescription ?? "\(error)")") }
        }
        guard !imports.isEmpty else { throw Refusal(message: "the definitions found did not read") }
        return Gathered(scan: s, imports: imports, log: log)
    }

    /// The merged draft the crew starts from: the first definition's graph, and each further one's blocks added beside
    /// it under its own prefix (unconnected: wiring them together is the drafter's call). Ghosts stay ghosts.
    public static func base(_ imports: [CodeImport]) -> Graph {
        guard var g = imports.first?.graph else { return RecipeTypes.empty(id: "drawn", name: "Drawn from the repo") }
        for imp in imports.dropFirst() {
            let p = CodeImport.slug(imp.recipeId) + "-"
            let clip = BlockClipboard(blocks: imp.graph.blocks.filter { $0.typeRef?.part == .role }, wires: [], roles: imp.graph.roles)
            let set = clip.prefixed(p)
            for r in set.roles where g.role(r.id) == nil { g.roles.append(r) }
            g.blocks += set.blocks
            for w in imp.graph.wires {
                let f = p + w.from.block, t = p + w.to.block
                guard g.block(f) != nil, g.block(t) != nil else { continue }
                g.wires.append(GraphWire(id: "\(f)>\(t)", from: PortRef(f, w.from.port), to: PortRef(t, w.to.port), when: w.when, says: w.says,
                                         isSendBack: w.isSendBack, source: w.source, properties: w.properties))
            }
        }
        return g
    }

    /// Runs the crew: scan → imports → draft → check, sending the problems back up to `rounds` times. `current` is the
    /// recipe the proposal is a diff against (nil: an empty recipe).
    public static func propose(repo: String, current: Graph? = nil, drafter: DrawRepoDrafter, rounds: Int = 2,
                               context: CheckContext = CheckContext(place: .design)) throws -> Proposal {
        try propose(gathered: gather(repo: repo), current: current, drafter: drafter, rounds: rounds, context: context)
    }

    /// The crew's draft and check rounds on what `gather` read (the drafter and the checks run on the caller's thread).
    public static func propose(gathered: Gathered, current: Graph? = nil, drafter: DrawRepoDrafter, rounds: Int = 2,
                               context: CheckContext = CheckContext(place: .design)) throws -> Proposal {
        let s = gathered.scan, imports = gathered.imports
        var log = gathered.log
        var g = base(imports)
        var problems: [CanvasProblem] = [], verdict = Condition.Verdict.fail, n = 0
        for round in 1...max(1, rounds) {
            n = round
            g = try drafter.draft(g, scan: s, problems: problems, round: round)
            log.append("draft \(round): \(g.blocks.count) blocks, \(g.wires.count) wires, \(g.ghosts.count) ghost(s)")
            problems = CanvasChecks.run(g, context).filter { $0.severity == .error }
            verdict = problems.isEmpty ? .pass : .fail
            log.append("check \(round): \(verdict.rawValue)" + (problems.isEmpty ? "" : " (\(problems.count) error(s): \(problems.prefix(3).map(\.check).joined(separator: ", ")))"))
            if verdict == .pass { break }
        }
        let old = current ?? RecipeTypes.empty(id: g.settings["recipe"]?.string ?? "drawn", name: g.settings["name"]?.string)
        return Proposal(scan: s, imports: imports, graph: g, diff: GraphDiff(from: old, to: g), rounds: n, verdict: verdict, problems: problems, log: log)
    }

    // MARK: The recipe template the builder crew runs

    public static let templateId = "draw-this-repo"
    public static let templateTitle = "Draw this repo"
    public static let templateLine = "a builder crew reads a repository and proposes its system as a graph diff"

    /// The recipe file (format 3): scan (code) → draft (claude) → check (codex, independent of the drafter), send back
    /// on FAIL while rounds are left, finish line `oneroof-check`.
    public static func recipe(id: String = templateId, name: String = templateTitle) -> JSONValue {
        typealias T = RecipeTypes
        return T.top(id, name, kind: "builder", pattern: "maker-checker", lead: "scanner", sources: ["typed-ask"], roles: [
            "scanner": T.role("model", agent: "kimi", ["does": "Run One Roof's importers over the repository: list the definitions it reads (lab plug-ins, Python state graphs, crews) and import each as a draft."]),
            "drafter": T.role("model", agent: "claude", ["does": "Merge the drafts into one recipe: wire them, name each step, keep unknowns as ghosts. Write the proposal as a graph diff."]),
            "checker": T.role("model", agent: "codex", ["does": "Run the canvas checks on the proposal; PASS, or send the problems back.", "independent_of": "drafter"]),
        ], stages: [
            T.stage("scan", "scanner", ins: [T.port("scope", .scope)], outs: [T.port("scope", .scope)]),
            T.stage("draft", "drafter", ins: [T.port("scope", .scope), T.port("verdict", .verdict)], outs: [T.port("handoff", .handoff)]),
            T.stage("check", "checker", ins: [T.port("handoff", .handoff)], outs: [T.verdictPort]),
        ], transitions: [
            T.tr("scan", "draft", nil, "The imports are the first draft."),
            T.tr("draft", "check", nil, "Every proposal is checked by someone else."),
            T.tr("check", "finish", T.verdict("PASS")),
            T.tr("check", "draft", T.verdict("FAIL", roundsLeft: true), "Send back with the problems."),
            T.tr("check", "end", T.verdict("FAIL", roundsLeft: false), "Still FAIL and no rounds left: the person reads the problems."),
        ], finish: T.obj([("check", "oneroof-check <project>"), ("timeout", "10m"), ("result", "qa")]),
           budget: T.obj([("minutes", 20), ("dollars", 3), ("rounds", 2)]),
           summary: "A builder crew reads a repository and proposes its system as a graph diff: never applied without the person.")
    }

    /// The recipe template (the Library's Templates… list shows it beside the built-in types).
    public static var template: RecipeTemplate {
        RecipeTemplate(id: templateId, title: templateTitle, line: templateLine, crew: "builder",
                       whenToUse: "you have code (a lab plug-in, a Python state graph or a crew) and want its system on the canvas",
                       chip: templateTitle, source: "built-in", recipe: recipe())
    }

    /// The template as a graph (reads through the codec, so it is exactly what "New from this" saves).
    public static func recipeGraph(id: String = templateId, name: String = templateTitle) throws -> Graph {
        try RecipeCodec().graph(from: BuildPlaceFiles.data(recipe(id: id, name: name)))
    }
}

// MARK: - LAB-2799 · The Designer's "Draw this repo" button

/// The drafter the app's button uses when no builder crew is connected: the importers' merged draft as it is (no
/// agent, nothing paid). The proposal then holds exactly what the importers read, ghosts and all, and the person (or a
/// builder crew run from Library › Templates…) finishes it.
public struct ImportsOnlyDrafter: DrawRepoDrafter {
    public init() {}
    public func draft(_ base: Graph, scan: DrawRepo.Scan, problems: [CanvasProblem], round: Int) throws -> Graph { base }
}

public extension DrawRepo {
    /// The repository a project lives in: the nearest folder upward that holds `.git` (a folder or a worktree's file),
    /// else the project itself.
    static func repoRoot(near project: String) -> String {
        var dir = (project as NSString).standardizingPath
        let fm = FileManager.default
        while dir != "/" && !dir.isEmpty {
            if fm.fileExists(atPath: (dir as NSString).appendingPathComponent(".git")) { return dir }
            dir = (dir as NSString).deletingLastPathComponent
        }
        return (project as NSString).standardizingPath
    }
}
