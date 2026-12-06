import Foundation

// LAB-2630 · V2 F9 · Graph diff and history (gap analysis E1 / W10, build plan item 51). Two graphs of the same
// definition, compared by stable id (F0 / F0a): blocks added, removed and changed (settings, ports, the role's model),
// wires added, removed, rewired or changed (condition chips, sentence), frames and the file's own settings. The same
// diff draws the workbench's "Compare with…" overlay (`DiffOverlay`: added green, removed as red ghosts, changed
// amber) and writes Ship's "What changed" (`whatChanged`). `RecipeHistory` lists a recipe's versions from git.

/// How a block or wire reads against the version it is compared with.
public enum DiffMark: String, Sendable, Equatable { case same, added, removed, changed }

/// One field that differs, as text people read (`nil` = not set on that side).
public struct DiffField: Equatable, Sendable {
    public let name: String
    public let before: String?
    public let after: String?
    public init(_ name: String, _ before: String?, _ after: String?) { self.name = name; self.before = before; self.after = after }

    /// "model: claude-haiku-4-5 → claude-sonnet-4-5", "+ format: 3", "- use_case: dockets".
    public var line: String {
        switch (before, after) {
        case (nil, let a?): return "+ \(name): \(a)"
        case (let b?, nil): return "- \(name): \(b)"
        default: return "\(name): \(before ?? "") → \(after ?? "")"
        }
    }
}

/// A condition's chips before and after (§ 6.2: a condition reads as chips; `.all` is one chip per part).
public struct ConditionDiff: Equatable, Sendable {
    /// Every chip on each side, in order; empty = always.
    public let before: [String]
    public let after: [String]
    public var added: [String] { after.filter { !before.contains($0) } }
    public var removed: [String] { before.filter { !after.contains($0) } }
    public var beforeText: String { before.isEmpty ? "always" : before.joined(separator: " · ") }
    public var afterText: String { after.isEmpty ? "always" : after.joined(separator: " · ") }
}

public struct GraphDiff: Equatable, Sendable {
    public struct BlockChange: Equatable, Sendable {
        public let id: BlockID
        public let label: String
        public let fields: [DiffField]
    }

    public struct WireChange: Equatable, Sendable {
        /// The wire's id in the newer graph (and in the older, unless only the id changed).
        public let id: WireID
        public let oldId: WireID
        public let before: GraphWire
        public let after: GraphWire
        /// An end moved to another block or port.
        public var rewired: Bool { before.from != after.from || before.to != after.to }
        public let condition: ConditionDiff?
        /// Other differences: the sentence, send-back, how the file writes it, other keys.
        public let fields: [DiffField]
    }

    public struct FrameChange: Equatable, Sendable {
        public let id: FrameID
        public let addedMembers: [BlockID]
        public let removedMembers: [BlockID]
        public let fields: [DiffField]
    }

    public var addedBlocks: [Block] = []
    public var removedBlocks: [Block] = []
    public var changedBlocks: [BlockChange] = []
    public var addedWires: [GraphWire] = []
    public var removedWires: [GraphWire] = []
    public var changedWires: [WireChange] = []
    public var addedFrames: [GraphFrame] = []
    public var removedFrames: [GraphFrame] = []
    public var changedFrames: [FrameChange] = []
    /// The file's settings (`format`, `version`, `use_case` …) and roles no block plays.
    public var settings: [DiffField] = []

    public var isEmpty: Bool {
        addedBlocks.isEmpty && removedBlocks.isEmpty && changedBlocks.isEmpty && addedWires.isEmpty && removedWires.isEmpty
            && changedWires.isEmpty && addedFrames.isEmpty && removedFrames.isEmpty && changedFrames.isEmpty && settings.isEmpty
    }

    /// Compares `old` (the version picked) with `new` (the canvas). Ghosts are suggestions, not the definition: ignored.
    public init(from old: Graph, to new: Graph) {
        let oldIds = Set(old.blocks.map(\.id)), newIds = Set(new.blocks.map(\.id))
        addedBlocks = new.blocks.filter { !oldIds.contains($0.id) }
        removedBlocks = old.blocks.filter { !newIds.contains($0.id) }
        for b in new.blocks {
            guard let a = old.block(b.id) else { continue }
            let f = Self.blockFields(a, old, b, new)
            if !f.isEmpty { changedBlocks.append(BlockChange(id: b.id, label: b.label, fields: f)) }
        }

        // Wires: by id first; then a removed and an added wire with the same ends and source are one wire whose id
        // changed (a format-2 file's derived id renumbered); anything else is removed + added.
        var unmatchedOld = old.wires.filter { new.wire($0.id) == nil }
        var added: [GraphWire] = []
        for w in new.wires {
            if let a = old.wire(w.id) {
                if let c = Self.wireChange(a, w) { changedWires.append(c) }
                continue
            }
            if let i = unmatchedOld.firstIndex(where: { $0.from.block == w.from.block && $0.to.block == w.to.block && $0.source == w.source }) {
                let a = unmatchedOld.remove(at: i)
                if let c = Self.wireChange(a, w) { changedWires.append(c) }
                continue
            }
            added.append(w)
        }
        addedWires = added
        removedWires = unmatchedOld

        let oldF = Set(old.frames.map(\.id)), newF = Set(new.frames.map(\.id))
        addedFrames = new.frames.filter { !oldF.contains($0.id) }
        removedFrames = old.frames.filter { !newF.contains($0.id) }
        for f in new.frames {
            guard let a = old.frame(f.id) else { continue }
            var fields: [DiffField] = []
            if a.kind != f.kind { fields.append(DiffField("kind", a.kind.rawValue, f.kind.rawValue)) }
            if a.pattern != f.pattern { fields.append(DiffField("pattern", a.pattern, f.pattern)) }
            fields += Self.objectFields(a.budget?.values ?? [:], f.budget?.values ?? [:], prefix: "budget.")
            fields += Self.objectFields(a.properties, f.properties, prefix: "")
            let am = Set(a.members), fm = Set(f.members)
            let plus = f.members.filter { !am.contains($0) }, minus = a.members.filter { !fm.contains($0) }
            if !fields.isEmpty || !plus.isEmpty || !minus.isEmpty {
                changedFrames.append(FrameChange(id: f.id, addedMembers: plus, removedMembers: minus, fields: fields))
            }
        }

        settings = Self.objectFields(old.settings, new.settings, prefix: "")
        // Roles nobody plays (a block's role changes are on the block).
        let played = Set((old.blocks + new.blocks).compactMap { $0.typeRef?.part == .role ? $0.typeRef?.name : nil })
        for id in Set(old.roles.map(\.id) + new.roles.map(\.id)).sorted() where !played.contains(id) {
            let a = old.role(id), b = new.role(id)
            switch (a, b) {
            case (nil, let r?): settings.append(DiffField("roles.\(id)", nil, Self.roleText(r)))
            case (let r?, nil): settings.append(DiffField("roles.\(id)", Self.roleText(r), nil))
            case (let r?, let s?): settings += Self.roleFields(r, s).map { DiffField("roles.\(id).\($0.name)", $0.before, $0.after) }
            default: break
            }
        }
    }

    // MARK: Marks (what the overlay colours)

    public func mark(block id: BlockID) -> DiffMark {
        if addedBlocks.contains(where: { $0.id == id }) { return .added }
        if removedBlocks.contains(where: { $0.id == id }) { return .removed }
        if changedBlocks.contains(where: { $0.id == id }) { return .changed }
        return .same
    }

    public func mark(wire id: WireID) -> DiffMark {
        if addedWires.contains(where: { $0.id == id }) { return .added }
        if removedWires.contains(where: { $0.id == id }) { return .removed }
        if changedWires.contains(where: { $0.id == id }) { return .changed }
        return .same
    }

    public func mark(frame id: FrameID) -> DiffMark {
        if addedFrames.contains(where: { $0.id == id }) { return .added }
        if removedFrames.contains(where: { $0.id == id }) { return .removed }
        if changedFrames.contains(where: { $0.id == id }) { return .changed }
        return .same
    }

    /// "2 blocks added · 1 removed · 3 changed · 4 wires added …" (the overlay's header and the run bar).
    public var summary: String {
        if isEmpty { return "No changes" }
        func part(_ n: Int, _ noun: String, _ verb: String) -> String? { n == 0 ? nil : "\(n) \(noun)\(n == 1 ? "" : "s") \(verb)" }
        let parts = [
            part(addedBlocks.count, "block", "added"), part(removedBlocks.count, "block", "removed"), part(changedBlocks.count, "block", "changed"),
            part(addedWires.count, "wire", "added"), part(removedWires.count, "wire", "removed"),
            part(changedWires.filter(\.rewired).count, "wire", "rewired"), part(changedWires.filter { !$0.rewired }.count, "wire", "changed"),
            part(addedFrames.count + removedFrames.count + changedFrames.count, "frame", "changed"),
            part(settings.count, "setting", "changed"),
        ]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: Fields

    /// A port as people read it: `changes: changes (material, inserted)`.
    static func portText(_ p: Port) -> String {
        "\(p.name): \(p.type.rawValue)" + (p.values.map { " (\($0.joined(separator: ", ")))" } ?? "")
    }

    static func blockFields(_ a: Block, _ ga: Graph, _ b: Block, _ gb: Graph) -> [DiffField] {
        var f: [DiffField] = []
        if a.kind != b.kind { f.append(DiffField("plays", a.kind.spoken, b.kind.spoken)) }
        if a.label != b.label { f.append(DiffField("label", a.label, b.label)) }
        // A stage's sub-line is its agent and model, compared below through the role.
        if a.sub != b.sub && b.typeRef?.part != .role { f.append(DiffField("sub", a.sub, b.sub)) }
        if a.tag != b.tag { f.append(DiffField("runs", a.tag?.rawValue, b.tag?.rawValue)) }
        let ta = a.typeRef, tb = b.typeRef
        if ta?.part != tb?.part { f.append(DiffField("part", ta?.part.rawValue, tb?.part.rawValue)) }
        if ta?.name != tb?.name { f.append(DiffField("role", ta?.name, tb?.name)) }
        if ta?.agent != tb?.agent { f.append(DiffField("agent", ta?.agent, tb?.agent)) }
        f += portFields("inputs", a.ports.inputs, b.ports.inputs)
        f += portFields("outputs", a.ports.outputs, b.ports.outputs)
        f += objectFields(a.properties, b.properties, prefix: "")
        if ta?.part == .role, tb?.part == .role, ta?.name == tb?.name, let name = tb?.name {
            switch (ga.role(name), gb.role(name)) {
            case (let r?, let s?): f += roleFields(r, s)
            case (nil, let s?): f.append(DiffField("role \(name)", nil, roleText(s)))
            case (let r?, nil): f.append(DiffField("role \(name)", roleText(r), nil))
            default: break
            }
        }
        return f
    }

    /// Port by port, by name: `+ outputs: result: result (ok)`, `- inputs: register: register`, and a changed port as
    /// `outputs.changes: changes: changes → changes: changes (material, …)`.
    static func portFields(_ side: String, _ a: [Port], _ b: [Port]) -> [DiffField] {
        var f: [DiffField] = []
        for p in b { if let q = a.first(where: { $0.name == p.name }) { if portText(q) != portText(p) { f.append(DiffField("\(side).\(p.name)", portText(q), portText(p))) } } else { f.append(DiffField(side, nil, portText(p))) } }
        for q in a where !b.contains(where: { $0.name == q.name }) { f.append(DiffField(side, portText(q), nil)) }
        return f
    }

    static func roleFields(_ a: GraphRole, _ b: GraphRole) -> [DiffField] {
        var f: [DiffField] = []
        if a.by != b.by { f.append(DiffField("by", a.by, b.by)) }
        if a.agent != b.agent { f.append(DiffField("agent", a.agent, b.agent)) }
        if a.model != b.model { f.append(DiffField("model", a.model, b.model)) }
        f += objectFields(a.properties, b.properties, prefix: "")
        return f
    }

    static func roleText(_ r: GraphRole) -> String {
        [r.by.map { "by \($0)" }, r.agent, r.model].compactMap { $0 }.joined(separator: " · ")
    }

    static func objectFields(_ a: [String: JSONValue], _ b: [String: JSONValue], prefix: String) -> [DiffField] {
        Set(a.keys).union(b.keys).sorted().compactMap { k in
            let x = a[k].map(valueText), y = b[k].map(valueText)
            return x == y ? nil : DiffField(prefix + k, x, y)
        }
    }

    /// A value as one short line: strings bare, everything else compact JSON.
    public static func valueText(_ v: JSONValue) -> String {
        if case .string(let s) = v { return s }
        if case .number = v { return v.string ?? v.text }
        return v.text
    }

    /// The condition's chips, plus the `when` keys the canvas does not model (format 2's `step: done`).
    static func chips(_ w: GraphWire) -> [String] {
        var out: [String] = []
        switch w.when {
        case .all(let cs)?: out = cs.map(\.chip)
        case let c?: out = [c.chip]
        case nil: break
        }
        if let extra = w.properties["when"] {
            if case .object(let o) = extra { out += o.keys.sorted().map { "\($0): \(valueText(o[$0]!))" } } else { out.append(valueText(extra)) }
        }
        return out
    }

    static func wireChange(_ a: GraphWire, _ b: GraphWire) -> WireChange? {
        let ca = chips(a), cb = chips(b)
        let cond = ca == cb ? nil : ConditionDiff(before: ca, after: cb)
        var f: [DiffField] = []
        if a.says != b.says { f.append(DiffField("says", a.says, b.says)) }
        if a.isSendBack != b.isSendBack { f.append(DiffField("send-back", a.isSendBack ? "yes" : "no", b.isSendBack ? "yes" : "no")) }
        if a.source != b.source { f.append(DiffField("written as", a.source.rawValue, b.source.rawValue)) }
        var pa = a.properties, pb = b.properties
        pa["when"] = nil; pb["when"] = nil
        f += objectFields(pa, pb, prefix: "")
        guard cond != nil || !f.isEmpty || a.from != b.from || a.to != b.to else { return nil }
        return WireChange(id: b.id, oldId: a.id, before: a, after: b, condition: cond, fields: f)
    }

    // MARK: Ship's "What changed" (text)

    /// "- matcher → review when result = escalate" — a wire as one readable line.
    public static func wireText(_ w: GraphWire) -> String {
        let c = chips(w)
        return "\(w.from.block).\(w.from.port) → \(w.to.block).\(w.to.port)" + (c.isEmpty ? "" : " when \(c.joined(separator: " · "))")
    }

    /// Ship's "What changed since …": a plain-text list, one line per change, grouped (blocks, wires, frames, settings).
    /// `+` added, `-` removed, `~` changed; changed items list their fields indented under them.
    public func whatChanged(title: String) -> String {
        var out = ["What changed \(title)", summary]
        if isEmpty { return out.joined(separator: "\n") + "\n" }
        if !(addedBlocks.isEmpty && removedBlocks.isEmpty && changedBlocks.isEmpty) {
            out.append(""); out.append("Blocks")
            for b in addedBlocks { out.append("  + \(b.id) (\(b.kind.spoken))") }
            for b in removedBlocks { out.append("  - \(b.id) (\(b.kind.spoken))") }
            for c in changedBlocks {
                out.append("  ~ \(c.id)")
                out += c.fields.map { "      " + $0.line }
            }
        }
        if !(addedWires.isEmpty && removedWires.isEmpty && changedWires.isEmpty) {
            out.append(""); out.append("Wires")
            for w in addedWires { out.append("  + \(Self.wireText(w))") }
            for w in removedWires { out.append("  - \(Self.wireText(w))") }
            for c in changedWires {
                out.append("  ~ \(c.id)" + (c.oldId != c.id ? " (was \(c.oldId))" : ""))
                if c.rewired {
                    out.append("      rewired: \(c.before.from.block).\(c.before.from.port) → \(c.before.to.block).\(c.before.to.port)  ⇒  \(c.after.from.block).\(c.after.from.port) → \(c.after.to.block).\(c.after.to.port)")
                }
                if let d = c.condition {
                    out.append("      condition: \(d.beforeText) → \(d.afterText)")
                    out += d.removed.map { "        - \($0)" } + d.added.map { "        + \($0)" }
                }
                out += c.fields.map { "      " + $0.line }
            }
        }
        if !(addedFrames.isEmpty && removedFrames.isEmpty && changedFrames.isEmpty) {
            out.append(""); out.append("Frames")
            for f in addedFrames { out.append("  + \(f.id) (\(f.kind.rawValue): \(f.members.joined(separator: ", ")))") }
            for f in removedFrames { out.append("  - \(f.id) (\(f.kind.rawValue))") }
            for c in changedFrames {
                out.append("  ~ \(c.id)")
                if !c.addedMembers.isEmpty { out.append("      + members: \(c.addedMembers.joined(separator: ", "))") }
                if !c.removedMembers.isEmpty { out.append("      - members: \(c.removedMembers.joined(separator: ", "))") }
                out += c.fields.map { "      " + $0.line }
            }
        }
        if !settings.isEmpty {
            out.append(""); out.append("Settings")
            out += settings.map { "  " + $0.line }
        }
        return out.joined(separator: "\n") + "\n"
    }
}

// MARK: - The overlay (what the workbench draws)

/// The canvas graph plus the compared version's removed blocks and wires as ghosts, laid out together: the current
/// blocks keep their places, removed ones are placed by Tidy where they would sit (`.unplaced`).
public struct DiffOverlay: Sendable {
    public let label: String
    public let diff: GraphDiff
    /// Current graph + removed blocks and wires.
    public let graph: Graph
    public let layout: GraphLayout
    public let scene: CanvasScene

    public init(label: String, base: Graph, current: Graph, layout: GraphLayout) {
        self.label = label
        let d = GraphDiff(from: base, to: current)
        diff = d
        var u = current
        u.ghosts = []
        u.blocks += d.removedBlocks
        let ids = Set(u.blocks.map(\.id))
        u.wires += d.removedWires.filter { ids.contains($0.from.block) && ids.contains($0.to.block) && u.wire($0.id) == nil }
        var l = layout
        l.ghosts = []
        l = TidyLayout().layout(u, existing: l.pruned(to: u), scope: .unplaced)
        graph = u
        self.layout = l
        scene = CanvasScene.build(u, l)
    }

    public func mark(block id: BlockID) -> DiffMark { diff.mark(block: id) }
    public func mark(wire id: WireID) -> DiffMark { diff.mark(wire: id) }

    /// Spoken for VoiceOver and kept for tests: "Compared with 75e1edb: 6 wires added …".
    public var announcement: String { "Compared with \(label): \(diff.summary)" }
}

// MARK: - History (git)

/// One commit that touched the recipe file.
public struct HistoryEntry: Equatable, Sendable, Identifiable {
    public let sha: String
    public let short: String
    public let date: String
    public let author: String
    public let subject: String
    /// The file's path in the repository at that commit (`--follow` keeps renames).
    public let path: String
    public var id: String { sha }
    /// "75e1edb · 2026-12-04 · V2 F0a format v3 …" (the History list's row).
    public var title: String { "\(short) · \(String(date.prefix(10))) · \(subject)" }
}

/// A recipe's versions from git: `git log --follow` on the file, through `Foundations.run` (the way the app runs git
/// everywhere else), and the file's bytes at a commit through `git show <sha>:<path>`.
public enum RecipeHistory {
    static let fieldSep = "\u{1f}", recordSep = "\u{1e}"

    /// Newest first; empty when the file is not in a git repository (a bundled copy) or git fails.
    public static func entries(for file: URL, limit: Int = 50) -> [HistoryEntry] {
        guard let root = GitDiff.repoRoot(for: file.path) else { return [] }
        let rel = relativePath(file, root: root)
        let format = recordSep + ["%H", "%h", "%aI", "%an", "%s"].joined(separator: fieldSep)
        let (rc, out) = Foundations.run(GitDiff.git, ["-C", root, "-c", "core.quotepath=off", "log", "--follow", "-n", String(limit),
                                                      "--name-only", "--format=\(format)", "--", rel], timeout: 20)
        guard rc == 0 else { return [] }
        return parse(out, fallbackPath: rel)
    }

    static func parse(_ out: String, fallbackPath: String) -> [HistoryEntry] {
        out.components(separatedBy: recordSep).compactMap { rec -> HistoryEntry? in
            let lines = rec.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            guard let head = lines.first else { return nil }
            let f = head.components(separatedBy: fieldSep)
            guard f.count >= 5 else { return nil }
            let path = lines.dropFirst().first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? fallbackPath
            return HistoryEntry(sha: f[0], short: f[1], date: f[2], author: f[3], subject: f[4...].joined(separator: fieldSep), path: path)
        }
    }

    /// The file's bytes at that commit.
    public static func contents(of entry: HistoryEntry, near file: URL) -> Data? {
        guard let root = GitDiff.repoRoot(for: file.path) else { return nil }
        let (rc, out) = Foundations.run(GitDiff.git, ["-C", root, "show", "\(entry.sha):\(entry.path)"], timeout: 20)
        return rc == 0 ? Data(out.utf8) : nil
    }

    /// The recipe's graph at that commit.
    public static func graph(at entry: HistoryEntry, near file: URL, codec: GraphCodec = RecipeCodec()) throws -> Graph {
        guard let data = contents(of: entry, near: file) else {
            throw GraphCodecError.unreadable("\(entry.short) has no \(entry.path)")
        }
        return try codec.graph(from: data)
    }

    static func relativePath(_ file: URL, root: String) -> String {
        var p = file.standardizedFileURL.resolvingSymlinksInPath().path
        if let real = realpath(p, nil) { p = String(cString: real); free(real) }
        return p.hasPrefix(root + "/") ? String(p.dropFirst(root.count + 1)) : file.lastPathComponent
    }
}
