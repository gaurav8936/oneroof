import Foundation

// LAB-2604 · LAB-2606 · V2 F2 · Checking a whole project, the CLI's JSON, and applying fixes.
//
// `ProjectCheck.run(project:)` loads every recipe through `RecipeCodec` (the canvas's loader) and runs
// `CanvasChecks.standard` on each graph with the project's `CheckContext`, then the project checks. The canvas run bar
// lists `CanvasChecks.run(graph, ctx)` for the open recipe: the same call, so the CLI's recipe entries equal the run bar
// (CanvasCheckTests holds them equal on Acme 2015).

public struct ProjectCheckReport: Sendable {
    public struct RecipeReport: Sendable {
        public var file: String
        public var recipe: String
        public var problems: [CanvasProblem]
    }
    public var project: String
    public var place: CheckContext.Place
    public var recipes: [RecipeReport]
    /// Files that could not be read as a recipe graph.
    public var unreadable: [(file: String, message: String)]
    public var projectProblems: [CanvasProblem]
    /// Problems in team.yaml itself.
    public var teamProblems: [String]
    public var millis: Double
    /// Scenarios H3 (LAB-2554): the cross-place checks X1–X10 (`CrossPlaceChecks.standard`), on the same context.
    public var crossPlace: [CanvasProblem] = []
    /// X5's recording coverage lines.
    public var crossPlaceCoverage: [String] = []

    public var all: [CanvasProblem] { recipes.flatMap(\.problems) + projectProblems }
    public var errors: Int { (all + crossPlace).filter { $0.severity == .error }.count + unreadable.count + teamProblems.count }
    public var warnings: Int { (all + crossPlace).filter { $0.severity == .warning }.count }
    public var ok: Bool { errors == 0 }

    /// The CLI's `--json`: stable key order, problems as the run bar lists them (fix closures as id, title, safe).
    public var json: JSONValue {
        func problem(_ p: CanvasProblem) -> JSONValue {
            .object(["id": .string(p.id), "check": .string(p.check), "severity": .string(p.severity.rawValue),
                     "at": .array(p.at.map { .string($0.description) }), "message": .string(p.message),
                     "fixes": .array(p.fixes.map { .object(["id": .string($0.id), "title": .string($0.title), "safe": .bool($0.safe)]) })])
        }
        return .object([
            "project": .string(project), "place": .string(place.rawValue), "checks": .array(CanvasChecks.ids.map(JSONValue.string)),
            "ok": .bool(ok), "errors": .number(Double(errors)), "warnings": .number(Double(warnings)),
            "recipes": .array(recipes.map { r in
                .object(["file": .string(r.file), "recipe": .string(r.recipe), "summary": .string(CanvasChecks.summary(r.problems)),
                         "problems": .array(r.problems.map(problem))])
            }),
            "unreadable": .array(unreadable.map { .object(["file": .string($0.file), "message": .string($0.message)]) }),
            "project_problems": .array(projectProblems.map(problem)),
            "team_problems": .array(teamProblems.map(JSONValue.string)),
            "cross_place_checks": .array(CrossPlaceChecks.ids.map(JSONValue.string)),
            "cross_place": .array(crossPlace.map(problem)),
            "cross_place_coverage": .array(crossPlaceCoverage.map(JSONValue.string)),
        ])
    }

    /// Sorted keys and two-space indent, so the same report prints the same bytes (millis is left out).
    public var jsonText: String {
        guard let d = try? JSONSerialization.data(withJSONObject: json.any, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return "{}" }
        return String(decoding: d, as: UTF8.self)
    }

    /// The plain-text report.
    public var text: String {
        var lines = ["\(project): " + (ok ? "clean" : "\(errors) problem(s)") + ", \(warnings) warning(s) · checks \(CanvasChecks.ids.first ?? "")–\(CanvasChecks.ids.last ?? "")"]
        for r in recipes {
            lines.append("  \(r.file): " + CanvasChecks.summary(r.problems).dropFirst(2))
            for p in r.problems { lines.append("    \(p.severity == .error ? "✗" : "!") \(p.check) \(p.message)" + (p.at.isEmpty ? "" : "  [\(p.at.map(\.description).joined(separator: ", "))]")) }
        }
        for u in unreadable { lines.append("  ✗ \(u.file): \(u.message)") }
        if !projectProblems.isEmpty || !teamProblems.isEmpty { lines.append("  project:") }
        for p in projectProblems { lines.append("    \(p.severity == .error ? "✗" : "!") \(p.check) \(p.message)" + (p.at.isEmpty ? "" : "  [\(p.at.map(\.description).joined(separator: ", "))]")) }
        for t in teamProblems { lines.append("    ✗ team.yaml: \(t)") }
        let xe = crossPlace.filter { $0.severity == .error }.count
        lines.append("  cross-place (\(CrossPlaceChecks.ids.first!)–\(CrossPlaceChecks.ids.last!)): " + (crossPlace.isEmpty ? "no problems" : "\(xe) problem(s), \(crossPlace.count - xe) warning(s)"))
        for p in crossPlace { lines.append("    " + CrossPlaceChecks.line(p)) }
        return lines.joined(separator: "\n")
    }
}

public enum ProjectCheck {
    /// The recipe files of a project, sorted (`recipes/*.yaml` and `*.json`, layout sidecars left out).
    public static func recipeFiles(_ project: String) -> [String] {
        let dir = (project as NSString).appendingPathComponent("recipes")
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [])
            .filter { ($0.hasSuffix(".yaml") || $0.hasSuffix(".json")) && !$0.hasSuffix(".layout.json") && !$0.hasSuffix(".notes.json") }
            .sorted().map { "recipes/\($0)" }
    }

    /// The graph a recipe file opens as on the canvas (its sidecar's ghosts included).
    public static func graph(_ project: String, _ rel: String) throws -> Graph {
        try RecipeCodec().load(URL(fileURLWithPath: (project as NSString).appendingPathComponent(rel))).graph
    }

    public static func run(project: String, place: CheckContext.Place = .factory, checks: [any CanvasCheck] = CanvasChecks.standard,
                           crossPlace: Bool = true) -> ProjectCheckReport {
        let t0 = Date()
        let ctx = crossPlace ? CheckContext.loadWithCrossPlace(project: project, place: place) : CheckContext.load(project: project, place: place)
        var recipes: [ProjectCheckReport.RecipeReport] = []
        var unreadable: [(String, String)] = []
        for rel in recipeFiles(project) {
            do {
                let g = try graph(project, rel)
                recipes.append(.init(file: rel, recipe: g.settings["recipe"]?.string ?? g.settings["id"]?.string ?? rel,
                                     problems: CanvasChecks.run(g, ctx, checks: checks)))
            } catch {
                // A v1 recipe (no stages) is not a graph; it is checked by its own reader elsewhere.
                let m = (error as? LocalizedError)?.errorDescription ?? "\(error)"
                if !m.contains("v1 recipe") { unreadable.append((rel, m)) }
            }
        }
        var teamProblems: [String] = []
        if let v = SystemProjectChecks.read(project, TeamRegistry.file) {
            do { teamProblems = try TeamRegistry.parse(v).problems } catch { teamProblems = [(error as? LocalizedError)?.errorDescription ?? "\(error)"] }
        } else if FileManager.default.fileExists(atPath: (project as NSString).appendingPathComponent(TeamRegistry.file)) {
            teamProblems = ["team.yaml is not readable (JSON syntax expected)"]
        }
        let cross = crossPlace ? CrossPlaceChecks.run(ctx) : []
        return ProjectCheckReport(project: (project as NSString).lastPathComponent, place: place, recipes: recipes, unreadable: unreadable,
                                  projectProblems: CanvasChecks.runProject(ctx, checks: checks), teamProblems: teamProblems,
                                  millis: Date().timeIntervalSince(t0) * 1000, crossPlace: cross,
                                  crossPlaceCoverage: ctx.crossPlace.map { CrossPlaceChecks.coverage($0, ctx) } ?? [])
    }

    /// The loader's view (`SystemProjectChecks.checkAll`): one finding per problem; warnings stay ok but are listed.
    public static func findings(_ r: ProjectCheckReport) -> [ProjectFinding] {
        var out: [ProjectFinding] = []
        for rec in r.recipes {
            for p in rec.problems where p.check != "R0" {
                out.append(ProjectFinding(ok: p.severity == .warning, file: rec.file, message: "\(p.check) \(p.severity == .warning ? "warning: " : "")\(p.message)"))
            }
        }
        for u in r.unreadable { out.append(ProjectFinding(ok: false, file: u.file, message: u.message)) }
        for p in r.projectProblems {
            let file: String = p.at.lazy.compactMap { if case .file(let f, _) = $0 { return f }; return nil }.first ?? "project"
            out.append(ProjectFinding(ok: p.severity == .warning, file: file, message: "\(p.check) \(p.message)"))
        }
        for t in r.teamProblems { out.append(ProjectFinding(ok: false, file: TeamRegistry.file, message: t)) }
        if out.allSatisfy(\.ok) {
            out.append(ProjectFinding(ok: true, file: "recipes/", message: "canvas checks \(CanvasChecks.ids.joined(separator: ", ")): \(r.recipes.count) recipe(s), no problems"))
        }
        return out
    }
}

// MARK: - Fixes

/// What "Fix all safe" (or one fix) would change, before it is applied (§ 8, build plan item 25): the graph edits as
/// sentences and the recipe file's lines that change.
public struct FixPreview: Sendable, Equatable {
    public struct Line: Equatable, Sendable { public enum Kind: String, Sendable { case removed, added }; public var kind: Kind; public var text: String }
    public var fixes: [String]
    public var blocksAdded: [BlockID]
    public var blocksRemoved: [BlockID]
    public var wiresAdded: [WireID]
    public var wiresRemoved: [WireID]
    /// The file diff (removed then added lines, in file order), empty when the file would not change.
    public var lines: [Line]
    public var after: Graph
    public var isEmpty: Bool { lines.isEmpty && blocksAdded.isEmpty && blocksRemoved.isEmpty && wiresAdded.isEmpty && wiresRemoved.isEmpty }
}

public enum CanvasFixes {
    /// The graph after applying graph fixes in order (file fixes and advice are skipped).
    public static func applying(_ fixes: [Fix], to g: Graph) -> Graph {
        var out = g
        for f in fixes { if case .graph(let edit) = f.action { edit(&out) } }
        return out
    }

    /// Repeatedly applies every safe graph fix until none is left (at most `rounds` passes, since one fix can reveal
    /// another), as one value edit.
    public static func allSafe(_ g: Graph, _ ctx: CheckContext, checks: [any CanvasCheck] = CanvasChecks.standard, rounds: Int = 4) -> (graph: Graph, applied: [Fix]) {
        var cur = g, applied: [Fix] = []
        for _ in 0..<rounds {
            let safe = CanvasChecks.run(cur, ctx, checks: checks).flatMap(\.fixes).filter { $0.safe && $0.isGraphFix }
            let fresh = safe.filter { f in !applied.contains(f) }
            guard !fresh.isEmpty else { break }
            var seen = Set<String>()
            let once = fresh.filter { seen.insert($0.id).inserted }
            cur = applying(once, to: cur)
            applied += once
        }
        return (cur, applied)
    }

    /// The preview of `fixes` on `g`; `original` is the recipe file as it is on disk (for the line diff).
    public static func preview(_ fixes: [Fix], on g: Graph, original: Data?) -> FixPreview {
        let after = applying(fixes, to: g)
        return preview(from: g, to: after, titles: fixes.map(\.title), original: original)
    }

    public static func preview(from g: Graph, to after: Graph, titles: [String], original: Data?) -> FixPreview {
        let b0 = Set(g.blocks.map(\.id)), b1 = Set(after.blocks.map(\.id))
        let w0 = Set(g.wires.map(\.id)), w1 = Set(after.wires.map(\.id))
        var lines: [FixPreview.Line] = []
        let codec = RecipeCodec()
        if let before = (try? codec.file(from: g, preserving: original)), let next = try? codec.file(from: after, preserving: original ?? before) {
            lines = diff(String(decoding: before, as: UTF8.self), String(decoding: next, as: UTF8.self))
        }
        return FixPreview(fixes: titles, blocksAdded: after.blocks.map(\.id).filter { !b0.contains($0) },
                          blocksRemoved: g.blocks.map(\.id).filter { !b1.contains($0) },
                          wiresAdded: after.wires.map(\.id).filter { !w0.contains($0) }, wiresRemoved: g.wires.map(\.id).filter { !w1.contains($0) },
                          lines: lines, after: after)
    }

    /// A line diff (longest common subsequence): removed and added lines in file order.
    static func diff(_ a: String, _ b: String) -> [FixPreview.Line] {
        let x = a.components(separatedBy: "\n"), y = b.components(separatedBy: "\n")
        guard x != y else { return [] }
        // Trim the common head and tail so the table stays small on big files.
        var lo = 0
        while lo < x.count && lo < y.count && x[lo] == y[lo] { lo += 1 }
        var hx = x.count, hy = y.count
        while hx > lo && hy > lo && x[hx - 1] == y[hy - 1] { hx -= 1; hy -= 1 }
        let xs = Array(x[lo..<hx]), ys = Array(y[lo..<hy])
        var t = Array(repeating: Array(repeating: 0, count: ys.count + 1), count: xs.count + 1)
        for i in stride(from: xs.count - 1, through: 0, by: -1) {
            for j in stride(from: ys.count - 1, through: 0, by: -1) {
                t[i][j] = xs[i] == ys[j] ? t[i + 1][j + 1] + 1 : max(t[i + 1][j], t[i][j + 1])
            }
        }
        var out: [FixPreview.Line] = [], i = 0, j = 0
        while i < xs.count || j < ys.count {
            if i < xs.count, j < ys.count, xs[i] == ys[j] { i += 1; j += 1 }
            else if j < ys.count, i == xs.count || t[i][j + 1] >= t[i + 1][j] { out.append(.init(kind: .added, text: ys[j])); j += 1 }
            else { out.append(.init(kind: .removed, text: xs[i])); i += 1 }
        }
        return out
    }
}

public extension GraphEditor {
    /// Applies one fix as one undoable step ("Fix: <title>"). New blocks are placed by Tidy.
    func apply(_ fix: Fix) throws {
        guard case .graph(let edit) = fix.action else { return }
        try apply("Fix: \(fix.title)") { g, l in
            edit(&g)
            if !l.unplaced(in: g).isEmpty { l = TidyLayout().layout(g, existing: l, scope: .unplaced) }
            l = l.pruned(to: g)
        }
    }

    /// "Fix all safe": every safe graph fix, repeated until none is left, as ONE undoable step. Returns what was applied.
    @discardableResult
    func applyAllSafe(_ ctx: CheckContext, checks: [any CanvasCheck] = CanvasChecks.standard) throws -> [Fix] {
        let (next, applied) = CanvasFixes.allSafe(graph, ctx, checks: checks)
        guard !applied.isEmpty else { return [] }
        try apply("Fix all safe (\(applied.count))") { g, l in
            g = next
            if !l.unplaced(in: g).isEmpty { l = TidyLayout().layout(g, existing: l, scope: .unplaced) }
            l = l.pruned(to: g)
        }
        return applied
    }
}

/// Applies a project check's file fix (`FileEdit`), keeping the file's other keys, order and comments (`DocFile`).
public enum ProjectFixes {
    public enum FixError: Error, LocalizedError, Equatable {
        case notAFileFix, unreadable(String), noSuchKey(String)
        public var errorDescription: String? {
            switch self {
            case .notAFileFix: return "this fix edits the graph, not a file"
            case .unreadable(let f): return "\(f) cannot be read"
            case .noSuchKey(let k): return "the file has no \(k)"
            }
        }
    }

    public static func apply(_ fix: Fix, project: String) throws {
        guard case .file(let e) = fix.action else { throw FixError.notAFileFix }
        let path = (project as NSString).appendingPathComponent(e.file)
        guard let text = try? String(contentsOfFile: path, encoding: .utf8), var doc = try? DocFile.parse(text) else { throw FixError.unreadable(e.file) }
        doc.root = try set(doc.root, e.path[...], DocNode.from(e.value, flow: true))
        try doc.text.write(toFile: path, atomically: true, encoding: .utf8)
    }

    static func set(_ n: DocNode, _ path: ArraySlice<String>, _ v: DocNode) throws -> DocNode {
        guard let k = path.first else { return v }
        var n = n
        if k.hasPrefix("[id="), k.hasSuffix("]") {
            let id = String(k.dropFirst(4).dropLast())
            guard case .list(var items) = n.value, let i = items.firstIndex(where: { $0["id"]?.scalarValue?.string == id }) else { throw FixError.noSuchKey(k) }
            items[i] = try set(items[i], path.dropFirst(), v)
            n.value = .list(items)
            return n
        }
        guard case .map(var es) = n.value else { throw FixError.noSuchKey(k) }
        if let i = es.lastIndex(where: { $0.key == k }) {
            es[i].value = try set(es[i].value, path.dropFirst(), v)
        } else {
            guard path.count == 1 else { throw FixError.noSuchKey(k) }
            es.append(DocEntry(k, v))
        }
        n.value = .map(es)
        return n
    }
}

public extension SystemProjectChecks {
    /// The canvas checks as the loader runs them (one finding per problem; a clean project gets one ok line).
    static func checkCanvas(_ project: String, place: CheckContext.Place = .factory) -> [ProjectFinding] {
        ProjectCheck.findings(ProjectCheck.run(project: project, place: place, crossPlace: false))
    }

    /// Scenarios H3 (LAB-2554): the cross-place checks X1–X10 as the loader runs them.
    static func checkCrossPlace(_ project: String) -> [ProjectFinding] {
        CrossPlaceChecks.findings(CrossPlaceChecks.run(project: project))
    }
}

public extension RecipeV2 {
    /// The recipe's problems from the one check list (`CanvasChecks.standard`, R0 = `problems`), on the graph the
    /// canvas would draw. `problems` stays the file rules alone, for its existing callers.
    ///
    /// LAB-2671: a recipe read from a file (`parse`) and not changed since is checked on the codec's graph of that file,
    /// so it sees what the canvas, the loader and `oneroof-check` see (`recorded_only`, the file's own budget). A recipe
    /// built in code, or edited after it was read, is checked on its own tree.
    func checkProblems(_ ctx: CheckContext = CheckContext()) -> [CanvasProblem] {
        guard let g = codecGraph ?? (try? RecipeCodec.graph(from: DocNode.from(tree))) else {
            return problems.map { CanvasProblem(check: "R0", at: [], message: $0, key: $0) }
        }
        return CanvasChecks.run(g, ctx)
    }

    /// The codec's graph of the file this recipe was read from, while the recipe still equals that file (nil otherwise).
    var codecGraph: Graph? {
        guard let text = source.text, var fresh = try? RecipeV2.parse(text) else { return nil }
        fresh.builtIn = builtIn
        guard fresh == self else { return nil }
        return try? RecipeCodec().graph(from: Data(text.utf8))
    }
}
