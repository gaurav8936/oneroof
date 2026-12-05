import Foundation

// LAB-2632 · V2 F9 · Project-wide block search (gap analysis E5, build plan item 53). ⇧⌘K in the workbench searches
// the blocks of every recipe in the project, by text or by a query predicate:
//
//     where is guard used          blocks whose id, role, agent or part is `guard` (or names it as a word: numbers-guard)
//     hosted                       every block on a hosted model ("every block on a hosted model")
//     unpinned                     every model block not pinned to a registry version ("every unpinned model", C11)
//     kind:gate  model:haiku  agent:router  takes:citations  gives:changes  part:guard-check  recipe:docket
//     anything else                fuzzy text over label, id, role, agent and model (the ⌘K score)
//
// Predicates are small functions over `Graph` + `PortTypes` + F2's check context: a block's model comes from
// `GraphFacts`, "hosted" from `CheckModelRegistry` (C2's definition), and "unpinned" is exactly the blocks C11 reports,
// so search and the checks share one source of rules. The existing in-canvas ⌘K (`BlockSearch`, add a block) is
// unchanged.

/// One recipe of the project, read into a graph.
public struct ProjectRecipe: Sendable {
    public let url: URL
    public let id: String
    public let graph: Graph
}

/// Everything search reads, loaded once per project: the recipes and F2's check context (model registry, agent files),
/// with C11's problems per recipe worked out once.
public struct ProjectIndex: Sendable {
    public let root: URL
    public let recipes: [ProjectRecipe]
    public let context: CheckContext
    /// Files under `recipes/` that did not read, with why.
    public let unreadable: [(file: String, error: String)]
    /// Recipe id → block id → C11's sentence.
    let unpinned: [String: [BlockID: String]]

    public init(root: URL, recipes: [ProjectRecipe], context: CheckContext = CheckContext(), unreadable: [(file: String, error: String)] = []) {
        self.root = root; self.recipes = recipes; self.context = context; self.unreadable = unreadable
        var u: [String: [BlockID: String]] = [:]
        for r in recipes {
            for p in C11EveryModelIsPinned().run(r.graph, context) { for b in p.blocks where u[r.id]?[b] == nil { u[r.id, default: [:]][b] = p.message } }
        }
        unpinned = u
    }

    static func files(_ dir: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { ["yaml", "yml", "json"].contains($0.pathExtension) && !$0.lastPathComponent.contains(".layout.") && !$0.lastPathComponent.contains(".notes.") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// `<root>/recipes/*.yaml` plus everything `CheckContext.load` reads (`models.yaml`, `agents/` …).
    public static func load(project root: URL) -> ProjectIndex {
        var recipes: [ProjectRecipe] = [], bad: [(file: String, error: String)] = []
        let codec = RecipeCodec()
        for url in files(root.appendingPathComponent("recipes")) {
            do {
                let g = try codec.graph(from: Data(contentsOf: url))
                recipes.append(ProjectRecipe(url: url, id: g.settings["recipe"]?.string ?? url.deletingPathExtension().lastPathComponent, graph: g))
            } catch {
                bad.append((url.lastPathComponent, (error as? LocalizedError)?.errorDescription ?? "\(error)"))
            }
        }
        return ProjectIndex(root: root, recipes: recipes, context: CheckContext.load(project: root.path), unreadable: bad)
    }

    public var registry: CheckModelRegistry { context.registry }

    /// A block's role in its recipe.
    public func role(of b: Block, in g: Graph) -> GraphRole? { GraphFacts(g).role(of: b) }

    /// The model a block runs (F2's rule: its role's `model`, else its agent file's).
    public func model(of b: Block, in g: Graph) -> String? { GraphFacts(g).model(of: b, context) }

    /// C11's sentence for the block, when C11 reports it.
    public func unpinnedReason(_ b: Block, in recipe: String) -> String? { unpinned[recipe]?[b.id] }
}

/// One block that matched, and why.
public struct BlockHit: Equatable, Sendable, Identifiable {
    public let recipe: String
    public let url: URL
    public let block: BlockID
    public let label: String
    public let kind: BlockKind
    /// Why it matched ("on claude-haiku-4-5 (gateway)", "agent numbers-guard").
    public let why: String
    public let score: Int
    public var id: String { recipe + "/" + block }
}

/// A parsed search: a conjunction of predicates and free text.
public indirect enum BlockQuery: Equatable, Sendable {
    case text(String)
    case uses(String)
    case hosted
    case unpinned
    case kind(BlockKind)
    case model(String)
    case agent(String)
    case takes(PortType)
    case gives(PortType)
    case part(String)
    case recipe(String)
    case all([BlockQuery])

    /// Reads what people type. Phrases first ("where is guard used", "every block on a hosted model", "every unpinned
    /// model"), then `key:value` tokens, the rest as text.
    public static func parse(_ raw: String) -> BlockQuery {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = s.lowercased()
        // "where is X used", "where's X used", "who uses X", "uses X", "used:X"
        for (pre, post) in [("where is ", " used"), ("where's ", " used"), ("where is ", ""), ("who uses ", ""), ("uses ", ""), ("used:", ""), ("uses:", "")] {
            var body = lower.hasSuffix("?") ? String(lower.dropLast()) : lower
            guard body.hasPrefix(pre) else { continue }
            body = String(body.dropFirst(pre.count))
            if !post.isEmpty { guard body.hasSuffix(post) else { continue }; body = String(body.dropLast(post.count)) }
            let name = body.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "the ", with: "")
            if !name.isEmpty && !name.contains(" ") { return .uses(name) }
        }
        var parts: [BlockQuery] = []
        if lower.contains("unpinned") || lower.contains("not pinned") || lower.contains("floating") {
            parts.append(.unpinned)
            for w in ["every", "unpinned", "not pinned", "floating", "models", "model", "blocks", "block"] { s = s.replacingOccurrences(of: w, with: " ", options: .caseInsensitive) }
        }
        if lower.contains("hosted") {
            parts.append(.hosted)
            for w in ["every", "block on a", "blocks on a", "blocks on", "block on", "on a", "hosted", "models", "model", "blocks", "block"] { s = s.replacingOccurrences(of: w, with: " ", options: .caseInsensitive) }
        }
        var text: [String] = []
        for tok in s.split(whereSeparator: \.isWhitespace).map(String.init) {
            let kv = tok.split(separator: ":", maxSplits: 1).map(String.init)
            guard kv.count == 2, !kv[1].isEmpty else { text.append(tok); continue }
            let v = kv[1]
            switch kv[0].lowercased() {
            case "kind", "is":
                if let k = BlockKind(rawValue: v.lowercased()) ?? BlockKind.allCases.first(where: { $0.spoken.hasPrefix(v.lowercased()) }) { parts.append(.kind(k)) } else { text.append(tok) }
            case "model": parts.append(.model(v))
            case "agent": parts.append(.agent(v))
            case "takes", "in": parts.append(.takes(PortType(v.lowercased())))
            case "gives", "out": parts.append(.gives(PortType(v.lowercased())))
            case "part": parts.append(.part(v))
            case "recipe": parts.append(.recipe(v))
            case "uses", "used": parts.append(.uses(v))
            default: text.append(tok)
            }
        }
        let t = text.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        if !t.isEmpty { parts.append(.text(t)) }
        if parts.count == 1 { return parts[0] }
        return parts.isEmpty ? .text("") : .all(parts)
    }
}

/// The predicates: each says why a block matches, or nil.
public enum BlockPredicates {
    static func words(_ s: String) -> [String] { s.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init) }

    /// The block is, plays, runs or links `name` (exactly, or as a whole word of a hyphenated name).
    public static func uses(_ name: String, _ b: Block, _ g: Graph, _ ix: ProjectIndex) -> String? {
        let n = name.lowercased()
        let role = ix.role(of: b, in: g)
        let candidates: [(String, String?)] = [("block", b.id), ("role", b.typeRef?.name), ("agent", role?.agent ?? b.typeRef?.agent), ("model", ix.model(of: b, in: g))]
        for (what, v) in candidates { if let v, v.lowercased() == n { return "\(what) \(v)" } }
        for (what, v) in candidates { if let v, words(v).contains(n) { return "\(what) \(v)" } }
        if let use = g.partUses.first(where: { $0.members.contains(b.id) && ($0.ref.id.lowercased() == n || words($0.ref.id).contains(n)) }) {
            return "part \(use.ref)"
        }
        return nil
    }

    /// Runs on a hosted model (`ModelEntry.isHosted`, C2's definition).
    public static func hosted(_ b: Block, _ g: Graph, _ ix: ProjectIndex) -> String? {
        guard let m = ix.model(of: b, in: g), let e = ix.registry.entry(m), e.isHosted else { return nil }
        return "on \(m) (\(e.serving.isEmpty ? e.kind : e.serving))"
    }

    /// A block C11 reports: a model not pinned to a registry version, or a model block that names none.
    public static func unpinned(_ b: Block, in recipe: String, _ ix: ProjectIndex) -> String? { ix.unpinnedReason(b, in: recipe) }

    public static func takes(_ t: PortType, _ b: Block) -> String? {
        b.ports.inputs.first { $0.type == t || t.feeds($0.type) && $0.type != .any && $0.type != .untyped }.map { "takes \($0.name): \($0.type.rawValue)" }
    }

    public static func gives(_ t: PortType, _ b: Block) -> String? {
        b.ports.outputs.first { $0.type == t || $0.type.feeds(t) && $0.type != .untyped }.map { "gives \($0.name): \($0.type.rawValue)" }
    }

    /// Text score over the block's names (the ⌘K subsequence score), best field wins.
    public static func text(_ q: String, _ b: Block, _ g: Graph, _ ix: ProjectIndex) -> (Int, String)? {
        let role = ix.role(of: b, in: g)
        let fields: [(String, String?)] = [("", b.label), ("", b.id), ("role ", b.typeRef?.name), ("agent ", role?.agent), ("model ", ix.model(of: b, in: g)), ("", b.sub)]
        var best: (Int, String)?
        for (what, v) in fields {
            guard let v, !v.isEmpty, let s = BlockSearch.score(q, v) else { continue }
            if best == nil || s > best!.0 { best = (s, what.isEmpty ? b.kind.spoken : what + v) }
        }
        return best
    }
}

/// ⇧⌘K: search every recipe's blocks.
public enum ProjectBlockSearch {
    /// Why the block matches `q` and a score (higher first), or nil.
    public static func match(_ q: BlockQuery, _ b: Block, _ g: Graph, _ r: ProjectRecipe, _ ix: ProjectIndex) -> (Int, String)? {
        switch q {
        case .text(let t): return t.isEmpty ? (0, b.kind.spoken) : BlockPredicates.text(t, b, g, ix)
        case .uses(let n): return BlockPredicates.uses(n, b, g, ix).map { (100, $0) }
        case .hosted: return BlockPredicates.hosted(b, g, ix).map { (50, $0) }
        case .unpinned: return BlockPredicates.unpinned(b, in: r.id, ix).map { (50, $0) }
        case .kind(let k): return b.kind == k ? (10, k.spoken) : nil
        case .model(let m):
            guard let x = ix.model(of: b, in: g), x.lowercased().contains(m.lowercased()) else { return nil }
            return (20, "on \(x)")
        case .agent(let a):
            guard let x = ix.role(of: b, in: g)?.agent ?? b.typeRef?.agent, x.lowercased().contains(a.lowercased()) else { return nil }
            return (20, "agent \(x)")
        case .takes(let t): return BlockPredicates.takes(t, b).map { (20, $0) }
        case .gives(let t): return BlockPredicates.gives(t, b).map { (20, $0) }
        case .part(let p):
            guard let u = g.partUses.first(where: { $0.members.contains(b.id) && $0.ref.id.lowercased().contains(p.lowercased()) }) else { return nil }
            return (20, "part \(u.ref)")
        case .recipe(let id): return r.id.lowercased().contains(id.lowercased()) ? (1, "in \(r.id)") : nil
        case .all(let qs):
            var score = 0, why: [String] = []
            for q in qs {
                guard let (s, w) = match(q, b, g, r, ix) else { return nil }
                score += s
                if case .recipe = q {} else { why.append(w) }
            }
            return (score, why.joined(separator: " · "))
        }
    }

    /// Every matching block of every recipe, best first; ties keep recipe order, then the recipe's reading order.
    public static func search(_ text: String, in ix: ProjectIndex, limit: Int = 200) -> [BlockHit] {
        search(BlockQuery.parse(text), in: ix, limit: limit)
    }

    public static func search(_ q: BlockQuery, in ix: ProjectIndex, limit: Int = 200) -> [BlockHit] {
        var hits: [(BlockHit, Int)] = []
        var n = 0
        for r in ix.recipes {
            let order = GraphOrder.topological(r.graph)
            let pos = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            for b in r.graph.blocks.sorted(by: { (pos[$0.id] ?? .max) < (pos[$1.id] ?? .max) }) where b.typeRef?.part != .end {
                guard let (s, why) = match(q, b, r.graph, r, ix) else { continue }
                hits.append((BlockHit(recipe: r.id, url: r.url, block: b.id, label: b.label, kind: b.kind, why: why, score: s), n)); n += 1
            }
        }
        return Array(hits.sorted { $0.0.score != $1.0.score ? $0.0.score > $1.0.score : $0.1 < $1.1 }.map(\.0).prefix(limit))
    }
}
