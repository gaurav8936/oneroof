import Foundation

// LAB-2633 · V2 F9 batch 1 (build plan item 54, gap analysis W1 / § 2 #4) · The team workbench's model: role cards are
// frames, people are blocks dropped into them, and each card carries its approval limits as dials. Every gate and person
// block of the project's recipes is drawn beside the cards with a wire to the card it names, so "every gate names a
// role card" (C8) is visible at a glance. The design reads and writes `team.yaml` (F2's `TeamRegistry` shape, key order
// kept) and rebuilds `data/register/reviewers.json`'s `reviewers` from it when they differ (the engine still routes by
// the register; F2: "the team is the source and the register a view of it"). A reference copy's manifest entries for
// both files are refreshed (`ProjectManifest`), so its manifest check stays green.
//
// Refusals are the checks themselves: a limit above the customer's controls is C16's message; a card a gate names cannot
// be deleted (C8 would fail); a person cannot be left in no card (the registry's own problem).

/// A gate (or person block) in one of the project's recipes and what its Who slot resolves to.
public struct TeamGate: Equatable, Sendable, Identifiable {
    public var recipe: String
    public var file: String
    public var block: BlockID
    public var label: String
    /// `who`, else `asks`, as written.
    public var names: String
    public var card: String?
    public var person: String?
    public var id: String { "\(recipe)/\(block)" }
    public var blockId: BlockID { "gate:\(recipe)/\(block)" }
}

public struct TeamDesign: Equatable, Sendable {
    public var registry: TeamRegistry
    public var note: String?
    /// LAB-2764 (D92): `signers:` as written (ids that sign a Trials acceptance, `{id, title}`); kept on every save.
    public var signers: JSONValue?
    public var gates: [TeamGate]
    /// The customer's caps (`approval_limits` in the controls the customer may only tighten), by kind.
    public var customerLimits: [String: Double]
    public var readOnly: Bool
    public var projectName: String
    /// LAB-2767 · role cards drawn folded: the card's own block only (its head count in the sub), its people hidden, and
    /// the folded cards stacked in one column, so a large team's canvas stays narrow. A view setting: never written.
    public var folded: Set<String> = []

    /// A team with more role cards than this opens with every card folded (Acme's five open unfolded).
    public static let foldAbove = 6

    public struct Refusal: Error, LocalizedError, Equatable { public var message: String; public var errorDescription: String? { message } }

    public init(registry: TeamRegistry, note: String? = nil, gates: [TeamGate] = [], customerLimits: [String: Double] = [:], readOnly: Bool = false,
                projectName: String = "") {
        self.registry = registry; self.note = note; self.gates = gates; self.customerLimits = customerLimits; self.readOnly = readOnly
        self.projectName = projectName
        resolveGates()
        if registry.roles.count > Self.foldAbove { folded = Set(registry.roles.map(\.id)) }
    }

    /// Folds or unfolds one card (an unknown card is ignored).
    public mutating func toggleFold(_ card: String) {
        guard registry.role(card) != nil else { return }
        if folded.contains(card) { folded.remove(card) } else { folded.insert(card) }
    }
    public mutating func foldAll() { folded = Set(registry.roles.map(\.id)) }
    public mutating func unfoldAll() { folded = [] }
    public func isFolded(_ card: String) -> Bool { folded.contains(card) }

    /// The project's team (an empty one named after the project when it has no `team.yaml` yet), its recipes' gates and
    /// the customer's caps.
    public static func load(project: String, readOnly: Bool? = nil) -> TeamDesign {
        let sys = SystemProjectChecks.read(project, "system.yaml")
        let raw = SystemProjectChecks.read(project, TeamRegistry.file)
        let reg = raw.flatMap { try? TeamRegistry.parse($0) } ?? TeamRegistry(team: sys?["id"]?.string ?? (project as NSString).lastPathComponent)
        let ctx = CheckContext.load(project: project)
        var caps: [String: Double] = [:]
        for (k, v) in ctx.controls?.value("approval_limits")?.object ?? [:] { if let n = v.double, case .number = v { caps[k] = n } }
        var d = TeamDesign(registry: reg, note: raw?["note"]?.string, gates: gates(project: project), customerLimits: caps,
                           readOnly: readOnly ?? (sys?["read_only"]?.bool ?? false), projectName: sys?["name"]?.string ?? (project as NSString).lastPathComponent)
        if let sg = raw?["signers"], sg != .null { d.signers = sg }
        return d
    }

    /// Every gate and person block in the project's recipes (C8's subjects), in file order.
    public static func gates(project: String) -> [TeamGate] {
        let dir = (project as NSString).appendingPathComponent("recipes")
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".yaml") || $0.hasSuffix(".json") }.sorted()
        var out: [TeamGate] = []
        for f in files {
            guard let (g, _) = try? RecipeCodec().load(URL(fileURLWithPath: dir).appendingPathComponent(f)) else { continue }
            let rid = g.settings["recipe"]?.string ?? g.settings["id"]?.string ?? (f as NSString).deletingPathExtension
            for b in g.blocks where b.kind == .gate || b.kind == .person {
                let who = b.properties["who"]?.string ?? b.properties["asks"]?.string ?? ""
                out.append(TeamGate(recipe: rid, file: "recipes/\(f)", block: b.id, label: b.label, names: who))
            }
        }
        return out
    }

    mutating func resolveGates() {
        for i in gates.indices {
            gates[i].card = nil; gates[i].person = nil
            switch registry.resolve(gates[i].names) {
            case .role(let r)?: gates[i].card = r.id
            case .person(let p)?: gates[i].person = p.id; gates[i].card = p.role
            case nil: break
            }
        }
    }

    // MARK: Reading it

    public func card(_ id: String) -> RoleCard? { registry.role(id) }
    public func person(_ id: String) -> TeamPerson? { registry.person(id) }
    /// The cards a person sits in.
    public func cards(of person: String) -> [RoleCard] { registry.roles.filter { $0.people.contains(person) } }
    public func gates(naming card: String) -> [TeamGate] { gates.filter { $0.card == card } }

    /// What is wrong: the registry's own problems, then each gate that names nobody on the team, then each limit above
    /// the customer's cap (C16).
    public var problems: [String] {
        var out = registry.problems
        for g in gates where g.card == nil && g.person == nil {
            out.append(g.names.isEmpty ? "\(g.label) (\(g.recipe)) names nobody" : "\(g.label) (\(g.recipe)) asks “\(g.names)”, who is no role card or person on the team")
        }
        for r in registry.roles { for (k, v) in r.approvalLimits.sorted(by: { $0.key < $1.key }) { if let cap = customerLimits[k], v > cap { out.append(Self.c16(r.id, k, v, cap)) } } }
        return out
    }

    /// A limit or an hour count as the checks print it (`25000`, `0.5`).
    public static func fmt(_ v: Double) -> String { C13NestedBudgetsFit.fmt(v) }

    static func c16(_ card: String, _ k: String, _ v: Double, _ cap: Double) -> String {
        "C16 refuses: role card \(card) may approve \(C13NestedBudgetsFit.fmt(v)) \(k); the customer allows \(C13NestedBudgetsFit.fmt(cap))"
    }

    /// The kinds a card's limit dial offers: the customer's caps (numeric ones) plus any the card already has.
    public func limitKinds(for card: String) -> [String] {
        Array(Set(customerLimits.keys).union(Set((registry.role(card)?.approvalLimits ?? [:]).keys))).sorted()
    }

    // MARK: Editing it (each refusal says why; nothing is written here, `save` writes)

    func guardWritable() throws { if readOnly { throw Refusal(message: "\(projectName) is read-only: copy it to a project of your own to change its team") } }

    static func slug(_ s: String) -> String {
        let parts = s.lowercased().split { !($0.isLetter || $0.isNumber) }
        return parts.isEmpty ? "card" : parts.joined(separator: "-")
    }

    func fresh(_ base: String, taken: Set<String>) -> String {
        if !taken.contains(base) { return base }
        var n = 2
        while taken.contains("\(base)-\(n)") { n += 1 }
        return "\(base)-\(n)"
    }

    /// A new, empty role card.
    @discardableResult
    public mutating func addCard(name: String, says: String? = nil) throws -> String {
        try guardWritable()
        let id = fresh(Self.slug(name), taken: Set(registry.roles.map(\.id)))
        registry.roles.append(RoleCard(id: id, name: name, says: says))
        resolveGates()
        return id
    }

    /// A new person, dropped into a card.
    @discardableResult
    public mutating func addPerson(name: String, to card: String, queue: String? = nil) throws -> String {
        try guardWritable()
        guard let ci = registry.roles.firstIndex(where: { $0.id == card }) else { throw Refusal(message: "no role card \(card)") }
        let id = fresh("person-" + Self.slug(name), taken: Set(registry.people.map(\.id)))
        registry.people.append(TeamPerson(id: id, name: name, role: card, queue: queue ?? Self.slug(name)))
        registry.roles[ci].people.append(id)
        resolveGates()
        return id
    }

    /// A person dragged from one card's frame into another's: they leave `from` and sit in `to` (their first card moves
    /// with them when `from` was it).
    public mutating func move(_ person: String, from: String, to: String) throws {
        try guardWritable()
        guard from != to else { return }
        guard let fi = registry.roles.firstIndex(where: { $0.id == from }), let ti = registry.roles.firstIndex(where: { $0.id == to }),
              let pi = registry.people.firstIndex(where: { $0.id == person }) else { throw Refusal(message: "no such person or card") }
        registry.roles[fi].people.removeAll { $0 == person }
        if !registry.roles[ti].people.contains(person) { registry.roles[ti].people.append(person) }
        if registry.people[pi].role == from || registry.people[pi].role == nil { registry.people[pi].role = to }
        resolveGates()
    }

    /// Also seat a person in another card (they keep their first).
    public mutating func seat(_ person: String, in card: String) throws {
        try guardWritable()
        guard let ci = registry.roles.firstIndex(where: { $0.id == card }), registry.person(person) != nil else { throw Refusal(message: "no such person or card") }
        if !registry.roles[ci].people.contains(person) { registry.roles[ci].people.append(person) }
        resolveGates()
    }

    /// Takes a person out of one card; refused when it is their last.
    public mutating func unseat(_ person: String, from card: String) throws {
        try guardWritable()
        guard let ci = registry.roles.firstIndex(where: { $0.id == card }) else { throw Refusal(message: "no role card \(card)") }
        if cards(of: person).count <= 1 {
            throw Refusal(message: "\(registry.person(person)?.name ?? person) would sit in no role card: drag them to another card, or remove them from the team")
        }
        registry.roles[ci].people.removeAll { $0 == person }
        if let pi = registry.people.firstIndex(where: { $0.id == person }), registry.people[pi].role == card {
            registry.people[pi].role = cards(of: person).first?.id
        }
        resolveGates()
    }

    /// Takes a person off the team (out of every card); refused while someone escalates to them.
    public mutating func removePerson(_ person: String) throws {
        try guardWritable()
        let up = registry.people.filter { $0.escalatesTo == person }.map(\.name)
        if !up.isEmpty { throw Refusal(message: "\(up.joined(separator: ", ")) escalate\(up.count == 1 ? "s" : "") to \(registry.person(person)?.name ?? person): point them elsewhere first") }
        if let g = gates.first(where: { $0.person == person }) { throw Refusal(message: "\(g.label) (\(g.recipe)) names \(registry.person(person)?.name ?? person): C8 would fail") }
        registry.people.removeAll { $0.id == person }
        for i in registry.roles.indices { registry.roles[i].people.removeAll { $0 == person } }
        resolveGates()
    }

    /// Deletes a card; refused while a gate names it (C8) or someone would sit in no card.
    public mutating func removeCard(_ card: String) throws {
        try guardWritable()
        let named = gates(naming: card)
        if !named.isEmpty {
            throw Refusal(message: "\(named.count) gate\(named.count == 1 ? "" : "s") name\(named.count == 1 ? "s" : "") \(registry.role(card)?.name ?? card) (\(named.map(\.label).joined(separator: ", "))): C8 would fail")
        }
        let alone = (registry.role(card)?.people ?? []).filter { cards(of: $0).count == 1 }
        if !alone.isEmpty { throw Refusal(message: "\(alone.count) would sit in no role card: move them first") }
        registry.roles.removeAll { $0.id == card }
        resolveGates()
    }

    /// Turns a card's approval-limit dial; refused above the customer's cap with C16's reason.
    public mutating func setLimit(_ card: String, kind: String, to value: Double?) throws {
        try guardWritable()
        guard let ci = registry.roles.firstIndex(where: { $0.id == card }) else { throw Refusal(message: "no role card \(card)") }
        if let v = value {
            if v < 0 { throw Refusal(message: "a limit is zero or more") }
            if let cap = customerLimits[kind], v > cap + 1e-9 { throw Refusal(message: Self.c16(card, kind, v, cap)) }
            registry.roles[ci].approvalLimits[kind] = v
        } else {
            registry.roles[ci].approvalLimits[kind] = nil
        }
    }

    public mutating func renameCard(_ card: String, to name: String) throws {
        try guardWritable()
        guard let ci = registry.roles.firstIndex(where: { $0.id == card }), !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        registry.roles[ci].name = name
        resolveGates()
    }

    public mutating func setSays(_ card: String, _ says: String) throws {
        try guardWritable()
        guard let ci = registry.roles.firstIndex(where: { $0.id == card }) else { return }
        registry.roles[ci].says = says.isEmpty ? nil : says
    }

    public mutating func renamePerson(_ person: String, to name: String) throws {
        try guardWritable()
        guard let pi = registry.people.firstIndex(where: { $0.id == person }), !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        registry.people[pi].name = name
    }

    public mutating func setEscalation(_ person: String, to target: String?) throws {
        try guardWritable()
        guard let pi = registry.people.firstIndex(where: { $0.id == person }) else { return }
        if let t = target, t == person { throw Refusal(message: "a person cannot escalate to themselves") }
        if let t = target, registry.person(t) == nil { throw Refusal(message: "\(t) is not on the team") }
        registry.people[pi].escalatesTo = target
    }

    // MARK: The file

    /// `team.yaml` in F2's shape and key order (`team`, `format`, `note`, `roles`, `people`, `signers`).
    public var doc: DocFile {
        func strs(_ xs: [String]) -> DocNode { .list(xs.map { .string($0) }) }
        let roles: [DocNode] = registry.roles.map { r in
            var es = [DocEntry("id", .string(r.id)), DocEntry("name", .string(r.name))]
            if !r.aliases.isEmpty { es.append(DocEntry("aliases", strs(r.aliases))) }
            if let s = r.says { es.append(DocEntry("says", .string(s))) }
            es.append(DocEntry("people", strs(r.people)))
            if let reg = r.registerRole { es.append(DocEntry("register_role", .string(reg))) }
            if !r.approvalLimits.isEmpty {
                es.append(DocEntry("approval_limits", .map(r.approvalLimits.sorted { $0.key < $1.key }.map { DocEntry($0.key, .scalar(.number($0.value))) })))
            }
            return .map(es)
        }
        let people: [DocNode] = registry.people.map { p in
            var es = [DocEntry("id", .string(p.id)), DocEntry("name", .string(p.name))]
            if let r = p.role { es.append(DocEntry("role", .string(r))) }
            if let q = p.queue { es.append(DocEntry("queue", .string(q))) }
            es.append(DocEntry("escalates_to", p.escalatesTo.map { .string($0) } ?? .scalar(.null)))
            let order = ["categories", "doc_types", "reasons"]
            let keys = order.filter { p.covers[$0] != nil } + p.covers.keys.filter { !order.contains($0) }.sorted()
            es.append(DocEntry("covers", .map(keys.map { DocEntry($0, strs(p.covers[$0] ?? [])) })))
            return .map(es)
        }
        var top = [DocEntry("team", .string(registry.team)), DocEntry("format", .scalar(.number(Double(TeamRegistry.formatVersion))))]
        if let n = note { top.append(DocEntry("note", .string(n))) }
        top += [DocEntry("roles", .list(roles)), DocEntry("people", .list(people))]
        if let sg = signers { top.append(DocEntry("signers", DocNode.from(sg))) }
        return DocFile(root: .map(top), syntax: .json(indent: 2))
    }

    public var text: String { doc.text }

    /// Writes `team.yaml`, the reviewers register when it no longer matches, and their manifest entries. Returns the
    /// files written.
    @discardableResult
    public func save(project: String) throws -> [String] {
        try guardWritable()
        if let first = registry.problems.first { throw Refusal(message: "team.yaml would not hold together: \(first)") }
        var written: [String] = []
        let url = URL(fileURLWithPath: project).appendingPathComponent(TeamRegistry.file)
        if (try? String(contentsOf: url, encoding: .utf8)) != text {
            try Data(text.utf8).write(to: url, options: .atomic); written.append(TeamRegistry.file)
        }
        let regRel = "data/register/reviewers.json"
        let regURL = URL(fileURLWithPath: project).appendingPathComponent(regRel)
        if let t = try? String(contentsOf: regURL, encoding: .utf8), var d = try? DocFile.parse(t), case .map(var es) = d.root.value {
            let now = d.root["reviewers"]?.json ?? .array([])
            let want = JSONValue.array(registry.reviewersRegister)
            if !DocTree.equivalent(now, want) {
                if let i = es.firstIndex(where: { $0.key == "reviewers" }) { es[i].value = DocNode.from(want) } else { es.append(DocEntry("reviewers", DocNode.from(want))) }
                d = DocFile(root: .map(es), syntax: .json(indent: 2), ending: d.ending)
                try Data(d.text.utf8).write(to: regURL, options: .atomic); written.append(regRel)
            }
        }
        if !written.isEmpty {
            try ProjectManifest.refresh(project: project, paths: written,
                                        added: [TeamRegistry.file: .init(path: TeamRegistry.file, dataClass: "synthetic", source: "written in One Roof's team workbench", licence: "same as One Roof")])
        }
        return written
    }

    // MARK: The canvas

    public static func cardBlock(_ card: String) -> BlockID { "card:\(card)" }
    public static func seatBlock(_ card: String, _ person: String) -> BlockID { "seat:\(card):\(person)" }
    public static func cardFrame(_ card: String) -> FrameID { "card:\(card)" }

    /// The card a seat block sits in, and the person.
    public static func seat(of block: BlockID) -> (card: String, person: String)? {
        guard block.hasPrefix("seat:") else { return nil }
        let rest = block.dropFirst(5)
        guard let c = rest.firstIndex(of: ":") else { return nil }
        return (String(rest[..<c]), String(rest[rest.index(after: c)...]))
    }

    func limitLine(_ r: RoleCard) -> String? {
        guard !r.approvalLimits.isEmpty else { return nil }
        return r.approvalLimits.sorted { $0.key < $1.key }.map { "≤ \(C13NestedBudgetsFit.fmt($0.value)) \($0.key)" }.joined(separator: " · ")
    }

    /// Gates in a lane on the left, each wired to the card its Who names; one frame per role card holding the card's
    /// own block (its name, people, limits) and a block per person seated in it.
    public func graph() -> Graph {
        var blocks: [Block] = [], wires: [GraphWire] = [], frames: [GraphFrame] = []
        for g in gates {
            blocks.append(Block(id: g.blockId, kind: .gate, typeRef: TypeRef(.gate, g.block, outputs: ["who"], outputDecls: ["who": PortDecl(.any)]),
                                label: g.label, sub: "\(g.recipe) · \(g.names.isEmpty ? "names nobody" : "“\(g.names)”")"))
        }
        if !gates.isEmpty { frames.append(GraphFrame(id: "lane:gates", kind: .lane, members: gates.map(\.blockId), properties: ["title": "GATES · WHO THEY NAME"])) }
        for r in registry.roles {
            let cid = Self.cardBlock(r.id)
            blocks.append(Block(id: cid, kind: .person, typeRef: TypeRef(.role, r.id, inputs: ["asks"], inputDecls: ["asks": PortDecl(.any)]),
                                label: r.name, sub: "role card · \(r.people.count) on it" + (limitLine(r).map { " · " + $0 } ?? ""),
                                properties: ["role_card": true]))
            var members = [cid]
            let fold = folded.contains(r.id)
            if fold {
                blocks[blocks.count - 1].sub = "role card · \(r.people.count) on it · folded" + (limitLine(r).map { " · " + $0 } ?? "")
                blocks[blocks.count - 1].properties["folded"] = true
            }
            for pid in r.people where !fold {
                let p = registry.person(pid)
                let also = cards(of: pid).filter { $0.id != r.id }.map(\.name)
                let sub = p.map { ($0.queue.map { "queue \($0)" } ?? "no queue") + (also.isEmpty ? "" : " · also \(also.joined(separator: ", "))") } ?? "not on the team"
                blocks.append(Block(id: Self.seatBlock(r.id, pid), kind: .person, typeRef: nil, label: p?.name ?? pid, sub: sub))
                members.append(Self.seatBlock(r.id, pid))
            }
            var props: [String: JSONValue] = ["title": .string("ROLE CARD · \(r.name.uppercased())" + (fold ? " · FOLDED" : "") + (limitLine(r).map { " · APPROVES \($0.uppercased())" } ?? ""))]
            if r.approvalLimits.isEmpty { props["limits"] = .null }
            frames.append(GraphFrame(id: Self.cardFrame(r.id), kind: .lane, members: members, properties: props))
        }
        for g in gates {
            guard let c = g.card, registry.role(c) != nil else { continue }
            var w = GraphWire(id: "names.\(g.id)", from: PortRef(g.blockId, "who"), to: PortRef(Self.cardBlock(c), "asks"))
            w.properties["chip"] = .string(g.person != nil ? "names \(registry.person(g.person!)?.name ?? g.person!)" : g.names == c ? "who" : "asks")
            wires.append(w)
        }
        return Graph(blocks: blocks, wires: wires, frames: frames, settings: ["team": .string(registry.team)])
    }

    /// The gates lane on the left; then one column per unfolded card (its block on top, people under it); folded cards
    /// stacked in one last column (LAB-2767).
    public func layout() -> GraphLayout {
        var pos: [BlockID: GraphPoint] = [:]
        for (i, g) in gates.enumerated() { pos[g.blockId] = GraphPoint(x: 0, y: Double(i) * 88) }
        let x0 = gates.isEmpty ? 0.0 : 300.0
        let open = registry.roles.filter { !folded.contains($0.id) }, shut = registry.roles.filter { folded.contains($0.id) }
        for (i, r) in open.enumerated() {
            let x = x0 + Double(i) * 300
            pos[Self.cardBlock(r.id)] = GraphPoint(x: x, y: 0)
            for (j, pid) in r.people.enumerated() { pos[Self.seatBlock(r.id, pid)] = GraphPoint(x: x, y: 110 + Double(j) * 78) }
        }
        let xf = x0 + Double(open.count) * 300
        for (i, r) in shut.enumerated() { pos[Self.cardBlock(r.id)] = GraphPoint(x: xf, y: Double(i) * 130) }
        return GraphLayout(positions: pos)
    }
}
