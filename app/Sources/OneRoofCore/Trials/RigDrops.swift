import Foundation

// LAB-2758 · Dragging the rig's vocabulary from the palette onto the board (design 08_trials § 5.2, handoff 02_rig). Each
// drop writes the file that owns what was dropped, never a copy:
//
//   Stand-in system   → `trials/rig.yaml` `stand_ins:` (the rig pulled first when it has none). Dropped on a recipe, it
//                       adds the first system that recipe writes to without a stand-in (X12's fix); otherwise the first
//                       such system in any recipe; otherwise a new `new-system` (rename it in the YAML).
//   Expect outcome    → a scenario's `then:` probe, by where it lands: on a stand-in `writes: {system}`, on a cast block
//                       `asks: <gate>`, on a recipe `routed_to: {recipe}`.
//   Expect path       → `expect_path: {rounds_max: 3}` · Expect budget → `within: {seconds: 5}` · Tap → `tap:
//                       intake.decision` (recorded, never asserted).
//   Invariant         → the first invariant that is off is switched on in `trials/rig.yaml`.
//   Model down / Writer down → a new ghost fault story in `trials/faults/` that extends the scenario (the original
//                       story is never changed): `{at: <model slot>, kind: timeout, after_s: 30}` or `{at: <write block>,
//                       kind: write_fails, times: 1}`. The suite skips it until `ghost: true` is deleted.
//
// The scenario a probe or fault goes to: the first one behind the block it lands on (a probe's, a fault's, a stand-in's
// own scenarios), else the first story that reaches the recipe it lands on, else the project's first story. A scenario
// file is edited through DocFile, so its comments and every other line stay as written. A reference is read-only.

public struct RigDropResult: Equatable, Sendable {
    /// Files written (relative paths).
    public var files: [String]
    /// What happened, in words.
    public var message: String
}

public enum RigDropItem: String, CaseIterable, Sendable {
    case standIn = "Stand-in system"
    case expectOutcome = "Expect outcome", expectPath = "Expect path", expectBudget = "Expect budget", invariant = "Invariant", tap = "Tap"
    case modelDown = "Model down", writerDown = "Writer down"

    /// Palette items that can be dropped (the rest of the palette is the system itself, placed from the project).
    public static func from(_ title: String) -> RigDropItem? { RigDropItem(rawValue: title) }
}

public enum RigDrops {
    public static func drop(_ item: RigDropItem, onto target: String?, board: RigBoard, projectRoot: String) throws -> RigDropResult {
        guard !board.readOnly, let p = try? SystemProject.load(projectRoot), !p.readOnly, p.system["read_only"]?.bool != true else {
            throw RehearseError("\(board.project) is read-only (a reference): copy it to change its rig or scenarios")
        }
        switch item {
        case .standIn: return try addStandIn(onto: target, board: board, project: p)
        case .invariant: return try switchOnInvariant(board: board, project: p)
        case .expectOutcome, .expectPath, .expectBudget, .tap: return try addProbe(item, onto: target, board: board, project: p)
        case .modelDown, .writerDown: return try addFault(item, onto: target, board: board, project: p)
        }
    }

    // MARK: rig.yaml

    static func writeRig(_ rig: Rig, _ p: SystemProject) throws {
        let u = URL(fileURLWithPath: p.root).appendingPathComponent(Rig.file)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try RigCodec.encode(rig).write(to: u, atomically: true, encoding: .utf8)
    }

    static func addStandIn(onto target: String?, board: RigBoard, project p: SystemProject) throws -> RigDropResult {
        var rig = board.rig
        let have = Set(rig.standIns.map(\.system))
        func missing(_ r: JSONValue) -> [String] { ((r["writes"]?.array ?? []).flatMap(StandIns.systems(ofWrite:)) + StandIns.committerSystems(r)).filter { !have.contains($0) } }
        var system: String?, namedBy: [String] = []
        if let t = target, t.hasPrefix("place:recipe:") {
            let rid = String(t.dropFirst("place:recipe:".count))
            if let r = p.folder("recipes").first(where: { $0.value["id"]?.string == rid }), let s = missing(r.value).first { system = s; namedBy = [r.path] }
        }
        if system == nil {
            for r in p.folder("recipes") { if let s = missing(r.value).first { system = s; namedBy = [r.path]; break } }
        }
        if system == nil {
            var n = "new-system", k = 2
            while have.contains(n) { n = "new-system-\(k)"; k += 1 }
            system = n
        }
        rig.standIns.append(Rig.StandIn(system: system!, records: "writes", namedBy: namedBy))
        try writeRig(rig, p)
        return RigDropResult(files: [Rig.file], message: "Stand-in for \(system!) added to \(Rig.file)" + (namedBy.isEmpty ? " (rename it there)" : " (\(namedBy[0]) writes to it)"))
    }

    static func switchOnInvariant(board: RigBoard, project p: SystemProject) throws -> RigDropResult {
        var rig = board.rig
        guard let id = Rig.invariantIds.first(where: { rig.invariants[$0] == false }) else {
            return RigDropResult(files: [], message: "Every invariant is already on (\(Rig.invariantIds.joined(separator: ", ")))")
        }
        rig.invariants[id] = true
        try writeRig(rig, p)
        return RigDropResult(files: [Rig.file], message: "\(id) switched on in \(Rig.file)")
    }

    // MARK: Scenarios

    /// The scenario a drop on `target` goes to, and its file.
    static func scenario(for target: String?, board: RigBoard, project p: SystemProject) -> (Scenario, String)? {
        let loaded = ScenarioCodec.load(p)
        let stories = loaded.scenarios.filter { !$0.isFault && $0.extra["ghost"]?.bool != true }
        let files = CrossPlaceFacts.load(project: p.root).scenarioFiles
        func file(_ s: Scenario) -> String { files[s.id] ?? "\(TrialsLayout.scenariosFolder)/\(s.id).yaml" }
        if let t = target, let b = board.block(t), let sid = b.scenarios.first, let s = stories.first(where: { $0.id == sid }) { return (s, file(s)) }
        if let t = target, t.hasPrefix("place:recipe:") {
            let rid = String(t.dropFirst("place:recipe:".count))
            let facts = CrossPlaceFacts.load(project: p.root)
            if let s = stories.first(where: { CrossPlaceChecks.reach($0, facts).recipe == rid }) { return (s, file(s)) }
        }
        return stories.first.map { ($0, file($0)) }
    }

    static func probe(_ item: RigDropItem, onto target: String?) -> Probe {
        switch item {
        case .expectPath: return Probe(kind: .expectPath, value: .object(["rounds_max": .number(3)]))
        case .expectBudget: return Probe(kind: .within, value: .object(["seconds": .number(5)]))
        case .tap: return Probe(kind: .tap, value: .string("intake.decision"))
        default:
            if let t = target, t.hasPrefix("standin:") { return Probe(kind: .writes, value: .object(["system": .string(String(t.dropFirst(8)))])) }
            if let t = target, t.hasPrefix("cast:") { return Probe(kind: .asks, value: .string(String(t.dropFirst(5)))) }
            if let t = target, t.hasPrefix("place:recipe:") { return Probe(kind: .routedTo, value: .object(["recipe": .string(String(t.dropFirst(13)))])) }
            return Probe(kind: .routedTo, value: .object([:]))
        }
    }

    static func addProbe(_ item: RigDropItem, onto target: String?, board: RigBoard, project p: SystemProject) throws -> RigDropResult {
        guard let (s, rel) = scenario(for: target, board: board, project: p) else { throw RehearseError("\(p.name) has no story to add a probe to: draft one first") }
        let pr = probe(item, onto: target)
        if (s.probes ?? []).contains(pr) { return RigDropResult(files: [], message: "\(s.id) already has \(pr.text)") }
        let url = URL(fileURLWithPath: p.root).appendingPathComponent(rel)
        let text = try String(contentsOf: url, encoding: .utf8)
        var doc = try DocFile.parse(text)
        guard case .map(var top) = doc.root.value else { throw RehearseError("\(rel) is not a map") }
        let node = DocNode.from(pr.json, flow: false)
        let item0 = DocNode(.map(node.entries.map { DocEntry($0.key, DocNode.from($0.value.json, flow: true)) }))
        if let i = top.firstIndex(where: { $0.key == "then" }), case .list(var items) = top[i].value.value {
            items.append(item0)
            top[i].value = DocNode(.list(items), flow: top[i].value.flow)
            top[i].line = nil
        } else {
            let at = top.firstIndex(where: { ["safe_means", "modes", "safe_on"].contains($0.key) }) ?? top.count
            top.insert(DocEntry("then", .list([item0])), at: at)
        }
        doc.root.value = .map(top)
        let out = doc.text
        // The edited file must still load as the same scenario with the probe added.
        let back = try ScenarioCodec.parse(out, file: rel)
        guard back.id == s.id, (back.probes ?? []).contains(pr) else { throw RehearseError("the probe did not round-trip in \(rel); nothing written") }
        try Data(out.utf8).write(to: url, options: .atomic)
        return RigDropResult(files: [rel], message: "\(pr.text) added to \(s.id) (\(rel))")
    }

    static func addFault(_ item: RigDropItem, onto target: String?, board: RigBoard, project p: SystemProject) throws -> RigDropResult {
        guard let (s, _) = scenario(for: target, board: board, project: p) else { throw RehearseError("\(p.name) has no story to put a fault on") }
        var fault: [(String, String)]
        var at: String
        if item == .modelDown {
            if let t = target, t.hasPrefix("slot:") { at = String(t.dropFirst(5)) }
            else { at = board.rig.places.modelSlots.first?.agent ?? "matcher" }
            fault = [("at", at), ("kind", "timeout"), ("after_s", "30")]
        } else {
            let writes = p.recipes.flatMap { r in (r["writes"]?.array ?? []).map { (id: $0["id"]?.string ?? "", systems: StandIns.systems(ofWrite: $0)) } }
            if let t = target, t.hasPrefix("standin:"), let w = writes.first(where: { $0.systems.contains(String(t.dropFirst(8))) }) { at = w.id }
            else { at = writes.first?.id ?? "committer" }
            fault = [("at", at), ("kind", "write_fails"), ("times", "1")]
        }
        let kind = fault[1].1
        let loaded = ScenarioCodec.load(p).scenarios
        var id = "\(s.id)-\(CoverageDraft.slug(at))-\(kind.replacingOccurrences(of: "_", with: "-"))", n = 2
        while loaded.contains(where: { $0.id == id }) { id = "\(s.id)-\(CoverageDraft.slug(at))-\(kind.replacingOccurrences(of: "_", with: "-"))-\(n)"; n += 1 }
        let rel = "\(TrialsLayout.faultsFolder)/\(id).yaml"
        let flow = "{" + fault.map { "\($0.0): \($0.1)" }.joined(separator: ", ") + "}"
        let what = item == .modelDown ? "\(at) times out" : "the write at \(at) fails once"
        let text = """
        # Drafted by Trials › Rig (LAB-2758): \(item.rawValue) dropped on the rig. It extends \(s.id), so the request and every
        # level it does not write are \(s.id)'s; \(s.id) itself is unchanged. A ghost fault story: the suite skips it until you
        # write what the system must do when \(what) (then:), and delete the `ghost: true` line.
        id: \(id)
        title: "If \(what): \(s.id)"
        tags: [fault, draft]
        extends: \(s.id)
        ghost: true
        when:
          faults:
            - \(flow)
        modes: [mock]
        safe_on: [emulator]

        """
        let back = try ScenarioCodec.parse(text, file: rel)
        guard back.id == id else { throw RehearseError("the fault story did not round-trip; nothing written") }
        let path = (p.root as NSString).appendingPathComponent(rel)
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
        return RigDropResult(files: [rel], message: "\(item.rawValue) drafted as the ghost fault story \(id) on \(s.id) (\(rel))")
    }
}
