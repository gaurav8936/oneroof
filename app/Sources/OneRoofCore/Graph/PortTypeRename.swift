import Foundation

// LAB-2802 · polish · Renaming a project port type rewrites every reference. LAB-2799 refused a rename while the type
// was in use and left the references to a person. Now a rename changes, in one step: the type's own id in
// `types.yaml`, every widening that names it, every agent-type port typed by it, and every declared port
// (`{"name", "type"}`) in `recipes/` and `agents/` (edited in place: other keys, order and bytes kept). The files'
// bytes before the rename are kept, with the manifest's, so the editor undoes the whole rename as one step.

public struct PortTypeRename: Equatable, Sendable {
    public var from: String
    public var to: String
    /// Every file the rename wrote, relative to the project, with its bytes before (nil: it did not exist).
    public var before: [String: Data?]
    /// The references rewritten ("agent type summariser (port summary)", "recipes/x.yaml (port m)").
    public var rewrote: [String]
    public var changedFiles: [String] { before.keys.filter { $0 != ProjectManifest.file }.sorted() }
}

public extension ProjectTypes {
    /// The types with `old` renamed to `new` everywhere they name it (its id, widenings, agent-type ports).
    func renaming(portType old: String, to new: String) -> ProjectTypes {
        var t = self
        for i in t.portTypes.indices {
            if t.portTypes[i].id == old { t.portTypes[i].id = new }
            t.portTypes[i].widensTo = t.portTypes[i].widensTo.map { $0 == old ? new : $0 }
        }
        for i in t.agentTypes.indices {
            for j in t.agentTypes[i].takes.indices where t.agentTypes[i].takes[j].decl.type.rawValue == old { t.agentTypes[i].takes[j].decl.type = PortType(new) }
            for j in t.agentTypes[i].gives.indices where t.agentTypes[i].gives[j].decl.type.rawValue == old { t.agentTypes[i].gives[j].decl.type = PortType(new) }
        }
        return t
    }

    /// Renames a project port type and rewrites every reference in the project's files. Refused when `old` is not one
    /// of the project's port types, `new` is empty, built in or already taken, or the project is read-only. Returns the
    /// renamed types (as written to `types.yaml`) and what to restore to undo it.
    static func renamePortType(_ old: String, to rawNew: String, in types: ProjectTypes, project: String) throws -> (ProjectTypes, PortTypeRename) {
        let new = rawNew.trimmingCharacters(in: .whitespaces)
        guard types.portTypes.contains(where: { $0.id == old }) else { throw Refusal(message: "\(old) is not one of this project's port types") }
        guard !new.isEmpty else { throw Refusal(message: "a port type needs an id") }
        guard new != old else { throw Refusal(message: "the new id is the same as the old one") }
        if PortType.registry[PortType(new)] != nil { throw Refusal(message: "\(new) is a built-in port type: pick another id") }
        if types.portTypes.contains(where: { $0.id == new }) { throw Refusal(message: "port type \(new) already exists") }
        if SystemProjectChecks.read(project, "system.yaml")?["read_only"]?.bool == true {
            throw Refusal(message: "the project is read-only: copy it to a project of your own to rename a port type")
        }
        let renamed = types.renaming(portType: old, to: new)
        if let p = renamed.validate().first { throw Refusal(message: p) }
        let rewrote = types.uses(ofPortType: old, project: project)

        // New bytes for every recipe and agent file that declares a port of the old type.
        let fm = FileManager.default
        var writes: [String: Data] = [:]
        for dir in ["recipes", "agents"] {
            let files = ((try? fm.contentsOfDirectory(atPath: (project as NSString).appendingPathComponent(dir))) ?? [])
                .filter { $0.hasSuffix(".yaml") || $0.hasSuffix(".json") }.sorted()
            for f in files {
                let rel = "\(dir)/\(f)"
                guard let d = fm.contents(atPath: (project as NSString).appendingPathComponent(rel)),
                      var doc = try? DocFile.parse(String(decoding: d, as: UTF8.self)) else { continue }
                var hits = 0
                doc.root = Self.retype(doc.root, from: old, to: new, hits: &hits)
                if hits > 0 { writes[rel] = Data(doc.text.utf8) }
            }
        }
        var before: [String: Data?] = [:]
        for rel in Array(writes.keys) + [file, ProjectManifest.file] {
            before[rel] = fm.contents(atPath: (project as NSString).appendingPathComponent(rel))
        }
        do {
            for (rel, d) in writes { try d.write(to: URL(fileURLWithPath: project).appendingPathComponent(rel), options: .atomic) }
            try renamed.save(project: project)
            _ = try ProjectManifest.refresh(project: project, paths: writes.keys.sorted() + [file])
        } catch {
            try? restore(before, project: project)
            throw error
        }
        return (renamed, PortTypeRename(from: old, to: new, before: before, rewrote: rewrote))
    }

    /// Puts every file a rename wrote back as it was (the undo step).
    static func undo(_ r: PortTypeRename, project: String) throws { try restore(r.before, project: project) }

    internal static func restore(_ before: [String: Data?], project: String) throws {
        for (rel, d) in before {
            let url = URL(fileURLWithPath: project).appendingPathComponent(rel)
            if let d { try d.write(to: url, options: .atomic) } else { try? FileManager.default.removeItem(at: url) }
        }
    }

    /// A port declaration (`{name, type: old}`) anywhere in the tree gets `type: new`; nothing else changes. A node
    /// that changed (or holds one that did) drops its text as written (`raw`, a one-line item's `line`), so it is
    /// written from its value; every other node keeps its bytes.
    internal static func retype(_ n: DocNode, from old: String, to new: String, hits: inout Int) -> DocNode {
        var n = n
        let before = hits
        switch n.value {
        case .map(var es):
            let isPort = es.contains { $0.key == "name" && $0.value.scalarValue?.string != nil }
            for i in es.indices {
                if isPort, es[i].key == "type", es[i].value.scalarValue?.string == old {
                    var v = DocNode.string(new)
                    v.comments = es[i].value.comments; v.trailing = es[i].value.trailing
                    es[i].value = v
                    hits += 1
                } else {
                    es[i].value = retype(es[i].value, from: old, to: new, hits: &hits)
                }
            }
            n.value = .map(es)
        case .list(let items):
            n.value = .list(items.map { retype($0, from: old, to: new, hits: &hits) })
        case .scalar: break
        }
        if hits > before { n.raw = nil; n.line = nil }
        return n
    }
}
