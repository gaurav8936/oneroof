import Foundation

// LAB-2738 · LAB-2753 · What happens when a person waits too long, edited from the Cast page. Two files hold it:
//
//   the recipe gate   `timeout: {after: 72h, then: remind, reminders: 2, deputy: rev-acme-dir-compliance}`: how many
//                     reminders before the deputy takes the case (default 1), and a deputy named for this gate
//   team.yaml         a person's `escalates_to`: their own deputy at every gate that names none
//
// The gate clock (GateClock.swift) reads both: the gate's named deputy, else the waiting person's `escalates_to`, else
// the root reviewer. A gate id can appear in several recipes (Acme's `review` is in all three); an edit writes every
// recipe that has it, changing only the `timeout` map's two keys (DocFile keeps every other byte). A reference is
// read-only, and a gate with no timeout (it waits for ever) cannot take reminders: set its timeout in the Factory first.

public struct CastTimeoutError: Error, Equatable, LocalizedError {
    public var message: String
    public init(_ m: String) { message = m }
    public var errorDescription: String? { message }
}

public enum CastTimeouts {
    /// Every recipe file that declares gate `gate`, with its parsed file.
    static func recipeFiles(_ p: SystemProject, gate: String) -> [(rel: String, doc: DocFile)] {
        p.folder("recipes").compactMap { r in
            guard (r.value["gates"]?.array ?? []).contains(where: { $0["id"]?.string == gate }),
                  let text = p.text(r.path), let d = try? DocFile.parse(text) else { return nil }
            return (r.path, d)
        }
    }

    /// The gate's reminders and named deputy as the recipes say (the first recipe that has the gate).
    public static func read(_ p: SystemProject, gate: String) -> (reminders: Int?, deputy: String?) {
        for r in p.recipes {
            guard let g = (r["gates"]?.array ?? []).first(where: { $0["id"]?.string == gate }) else { continue }
            return (g["timeout"]?["reminders"]?.double.map { Int($0) }, g["timeout"]?["deputy"]?.string)
        }
        return (nil, nil)
    }

    /// Sets (or with nil removes) `reminders` and `deputy` on gate `gate` in every recipe that has it. Pass
    /// `.some(nil)` to remove a key, `nil` to leave it. Returns the files written (relative paths).
    @discardableResult
    public static func setGate(_ p: SystemProject, gate: String, reminders: Int?? = nil, deputy: String?? = nil) throws -> [String] {
        if p.readOnly || p.system["read_only"]?.bool == true { throw CastTimeoutError("\(p.name) is read-only: copy it to change gate \(gate)'s timeout") }
        if case .some(.some(let n)) = reminders, !(0...20).contains(n) { throw CastTimeoutError("reminders must be 0 to 20") }
        if case .some(.some(let d)) = deputy {
            let known = Cast.knownPeople(p)
            if !known.isEmpty, !known.contains(d) { throw CastTimeoutError("\(d) is not on the team: a deputy must be a person in team.yaml") }
        }
        let files = recipeFiles(p, gate: gate)
        guard !files.isEmpty else { throw CastTimeoutError("no recipe has a gate \(gate)") }
        var written: [String] = []
        for (rel, var doc) in files {
            guard case .map(var top) = doc.root.value, let gi = top.firstIndex(where: { $0.key == "gates" }), case .list(var gates) = top[gi].value.value else { continue }
            for i in gates.indices {
                guard case .map(var g) = gates[i].value, g.first(where: { $0.key == "id" })?.value.scalarValue?.string == gate else { continue }
                guard let ti = g.firstIndex(where: { $0.key == "timeout" }), case .map(var t) = g[ti].value.value,
                      t.contains(where: { $0.key == "after" && $0.value.scalarValue?.string != nil }) else {
                    throw CastTimeoutError("gate \(gate) in \(rel) has no timeout (it waits for ever): set one in the Factory first")
                }
                if let then = t.first(where: { $0.key == "then" })?.value.scalarValue?.string, then != "remind" {
                    throw CastTimeoutError("gate \(gate) in \(rel) does not remind on timeout (then: \(then)): reminders and a deputy apply only to `then: remind`")
                }
                func put(_ key: String, _ v: JSONValue?) {
                    if let v {
                        if let k = t.firstIndex(where: { $0.key == key }) { t[k].value = .scalar(v); t[k].line = nil } else { t.append(DocEntry(key, .scalar(v))) }
                    } else { t.removeAll { $0.key == key } }
                }
                if let r = reminders { put("reminders", r.map { .number(Double($0)) }) }
                if let d = deputy { put("deputy", d.map { .string($0) }) }
                let flow = g[ti].value.flow
                g[ti].value = DocNode(.map(t), flow: flow)
                g[ti].line = nil
                gates[i].value = .map(g)
                gates[i].line = nil
            }
            top[gi].value.value = .list(gates)
            doc.root.value = .map(top)
            let text = doc.text
            let url = URL(fileURLWithPath: p.root).appendingPathComponent(rel)
            if (try? String(contentsOf: url, encoding: .utf8)) != text {
                try Data(text.utf8).write(to: url, options: .atomic)
                written.append(rel)
            }
        }
        return written
    }

    /// Sets a person's own deputy (`escalates_to` in team.yaml; nil = nobody above them). Returns the files written
    /// (team.yaml and the reviewers register when it changes).
    @discardableResult
    public static func setPersonDeputy(_ p: SystemProject, person: String, deputy: String?) throws -> [String] {
        if p.readOnly || p.system["read_only"]?.bool == true { throw CastTimeoutError("\(p.name) is read-only: copy it to change \(person)'s deputy") }
        var team = TeamDesign.load(project: p.root, readOnly: false)
        guard team.person(person) != nil else { throw CastTimeoutError("\(person) is not on the team") }
        do {
            try team.setEscalation(person, to: deputy)
            return try team.save(project: p.root)
        } catch let r as TeamDesign.Refusal {
            throw CastTimeoutError(r.message)
        }
    }
}
