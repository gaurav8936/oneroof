import Foundation

// LAB-2643 · V2 F9 batch 2 (build plan item 57; gap analysis W3, § 2 #6; F3+ write blocks name a `system`) · Secret and
// connector blocks, a palette and inspector section shared by Ship (environments hold the secrets) and the Factory's
// write blocks (a connector maps a write block's fields onto an outside system's fields).
//
//   - A **secret block** is a name and a reference to where the value is kept (`keychain:…` on this Mac,
//     `cluster-secret:…` per hosted target, `vault:…`). The value is never typed, shown or stored by One Roof.
//   - **C14 made visual:** a secret block may sit in an environment's zone or in a connector's Key slot, never in a pinned
//     part (the package's images, recipes, models, agents, contract or config). `SecretPlacement.check` refuses a pinned
//     place with C14's reason before anything is written; the C14 check itself still reads the files.
//   - A **connector block** (`ship/connectors.yaml`) serves one system a write block names (`compliance-tracker`,
//     `records`) and lists that system's fields. A **field mapping** joins each write block's record field to a
//     connector field. The connector's Key slot names a secret by name only.
//
// Nothing here calls an outside system: on the emulator every write goes to its stand-in (Trials T0i, D84), and
// `ConnectorDesign.payload` shows what the connector *would* send for a recorded stand-in write.

public enum SecretPlacement {
    /// Where a secret block can be dropped.
    public enum Place: Equatable, Sendable {
        case environment(String)
        case connector(String)
        /// A part pinned into the package (its kind and name: `recipe`, `recipes/docket-change-to-action`).
        case pinned(PinnedPart.Kind, String)
        /// The package manifest's `config` (pinned into the image).
        case packageConfig
    }

    public static let referencePrefixes = ["keychain:", "cluster-secret:", "vault:"]
    public static let namePattern = try! NSRegularExpression(pattern: #"^[A-Z][A-Z0-9_]*$"#)

    public struct Refusal: Error, LocalizedError, Equatable { public var message: String; public var errorDescription: String? { message } }

    static func isValue(_ s: String) -> Bool {
        PackageChecks.secretPattern.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    /// A secret name is an env-style name (`ANTHROPIC_API_KEY`), never a value.
    public static func validName(_ name: String) throws {
        if isValue(name) { throw Refusal(message: "C14 refuses: that is a key or token value, not a name. A secret block holds a name and a reference only.") }
        if namePattern.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) == nil {
            throw Refusal(message: "a secret's name is upper case with digits and underscores (ANTHROPIC_API_KEY)")
        }
    }

    /// The block itself: a name and a reference (`keychain:…`, `cluster-secret:…`, `vault:…`); a value is refused.
    public static func validate(_ s: SecretRef) throws {
        try validName(s.name)
        if isValue(s.ref) { throw Refusal(message: "C14 refuses: \(s.name)'s reference is a key or token value. Keep the value in Keychain or a cluster secret and give its reference.") }
        if !referencePrefixes.contains(where: s.ref.lowercased().hasPrefix) || s.ref.count <= 9 {
            throw Refusal(message: "\(s.name) needs a reference to where its value is kept: keychain:…, cluster-secret:… or vault:… (the value itself never comes into One Roof)")
        }
    }

    /// Why a secret may not go to a place (nil = it may). Pinned parts never take one (C14).
    public static func check(_ s: SecretRef, into place: Place) -> String? {
        if let e = reason({ try validate(s) }) { return e }
        switch place {
        case .environment, .connector: return nil
        case .pinned(let kind, let name):
            return "C14 refuses: \(s.name) can't sit in \(name), a pinned \(kind.rawValue) part. Pinned parts are copied into the package image; a secret sits in an environment's zone, by reference, and the package names it in env."
        case .packageConfig:
            return "C14 refuses: \(s.name) can't sit in the package's config, which is pinned into the image. Put the secret block in an environment and name it in env."
        }
    }

    static func reason(_ f: () throws -> Void) -> String? {
        do { try f(); return nil } catch { return (error as? LocalizedError)?.errorDescription ?? "\(error)" }
    }

    /// Throws `check`'s reason.
    public static func place(_ s: SecretRef, into place: Place) throws {
        if let why = check(s, into: place) { throw Refusal(message: why) }
    }

    /// The parts of a project's package a secret block could be dragged onto (the composer's pinned lane), each one a
    /// place that refuses it.
    public static func pinnedPlaces(project: String) -> [Place] {
        PackageComposer.load(project: project).parts.map { .pinned($0.kind, $0.name) } + [.packageConfig]
    }

    /// Every secret value or reference the project's pinned parts hold now (C14 on the recipes and the package, as the
    /// checks report it). Empty is the goal.
    public static func pinnedFindings(project: String) -> [String] {
        let report = ProjectCheck.run(project: project)
        return report.all.filter { $0.check == "C14" }.map(\.message)
    }
}

/// A connector block: one outside system, its fields, the secret its Key slot names, and how each write block's record
/// fields map onto its fields.
public struct Connector: Equatable, Sendable, Identifiable {
    public var id: String
    /// The system a write block names (`compliance-tracker`).
    public var system: String
    /// crm · erp · document-store · linear · mail · tracker · records.
    public var kind: String
    public var title: String?
    /// The secret's name (never a value), or nil when the Key slot is empty.
    public var key: String?
    /// The outside system's fields, in order.
    public var fields: [String]
    /// Write block id (`<recipe>/<write>`) → connector field → record field.
    public var maps: [(write: String, fields: [(String, String)])]
    public var implied: Bool

    public init(id: String, system: String, kind: String, title: String? = nil, key: String? = nil, fields: [String] = [],
                maps: [(write: String, fields: [(String, String)])] = [], implied: Bool = false) {
        self.id = id; self.system = system; self.kind = kind; self.title = title; self.key = key; self.fields = fields; self.maps = maps; self.implied = implied
    }

    public var name: String { title ?? Self.kindTitle(kind) ?? system }
    public static let kinds = ["crm", "erp", "document-store", "linear", "mail", "tracker", "records"]
    public static func kindTitle(_ k: String) -> String? {
        switch k {
        case "crm": return "CRM"; case "erp": return "ERP"; case "document-store": return "Document store"; case "linear": return "Linear"
        case "mail": return "Mail"; case "tracker": return "Tracker"; case "records": return "System of record"; default: return nil
        }
    }
    /// The fields a kind starts with (a sensible default; the team edits them).
    public static func defaultFields(_ kind: String) -> [String] {
        switch kind {
        case "tracker", "linear": return ["title", "description", "assignees", "labels", "external_id"]
        case "records", "document-store": return ["record_type", "document_ref", "payload", "owner", "external_id"]
        case "crm": return ["account", "contact", "note", "owner", "external_id"]
        case "erp": return ["vendor", "amount", "currency", "approver", "external_id"]
        case "mail": return ["to", "subject", "body"]
        default: return ["payload", "external_id"]
        }
    }
    public func mapping(for write: String) -> [(String, String)] { maps.first { $0.write == write }?.fields ?? [] }

    public static func == (a: Connector, b: Connector) -> Bool {
        a.id == b.id && a.system == b.system && a.kind == b.kind && a.title == b.title && a.key == b.key && a.fields == b.fields && a.implied == b.implied
            && a.maps.map(\.write) == b.maps.map(\.write) && zip(a.maps, b.maps).allSatisfy { $0.fields.map { "\($0.0)=\($0.1)" } == $1.fields.map { "\($0.0)=\($0.1)" } }
    }
}

/// A write block in one of the project's recipes (what a connector maps from).
public struct WriteBlockRef: Equatable, Sendable, Identifiable {
    public var recipe: String
    public var block: String
    public var system: String
    /// The record's fields (the write block's `fields` names), in file order.
    public var fields: [String]
    public var says: String?
    /// LAB-2795 · the systems a routed write may also write to (its `route`'s, by value order), besides `system`.
    public var routed: [String] = []
    public var id: String { "\(recipe)/\(block)" }
    /// Every system it may write to: `system` (when set) and the routed ones.
    public var allSystems: [String] { ([system] + routed.filter { $0 != system }).filter { !$0.isEmpty } }
    /// "contract-register · erp · vendor-risk" for a routed write, else its system.
    public var systemsLine: String { allSystems.joined(separator: " · ") }
}

public struct ConnectorDesign: Equatable, Sendable {
    public static let file = "ship/connectors.yaml"
    public static let formatVersion = 1

    public var connectors: [Connector]
    public var writes: [WriteBlockRef]
    /// Every secret name an environment holds (`ship/environments.yaml`), with the environments holding it.
    public var secrets: [String: [String]]
    public var readOnly: Bool
    public var projectName: String

    public struct Refusal: Error, LocalizedError, Equatable { public var message: String; public var errorDescription: String? { message } }

    public init(connectors: [Connector], writes: [WriteBlockRef], secrets: [String: [String]] = [:], readOnly: Bool = false, projectName: String = "") {
        self.connectors = connectors; self.writes = writes; self.secrets = secrets; self.readOnly = readOnly; self.projectName = projectName
    }

    /// Every write block of the project's recipes (format 3's `writes:`).
    public static func writes(project: String) -> [WriteBlockRef] {
        let dir = (project as NSString).appendingPathComponent("recipes")
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".yaml") || $0.hasSuffix(".json") }.sorted()
        var out: [WriteBlockRef] = []
        for f in files {
            guard let d = FileManager.default.contents(atPath: dir + "/" + f), let r = try? DocFile.parse(String(decoding: d, as: UTF8.self)) else { continue }
            let rid = r.root["recipe"]?.scalarValue?.string ?? r.root["id"]?.scalarValue?.string ?? (f as NSString).deletingPathExtension
            for w in r.root["writes"]?.items ?? [] {
                guard let id = w["id"]?.scalarValue?.string else { continue }
                // LAB-2795: a routed write names its systems in `route.systems` (and may leave `system` out).
                let routed = StandIns.systems(ofWrite: w.json).filter { $0 != w["system"]?.scalarValue?.string }
                let sys = w["system"]?.scalarValue?.string ?? ""
                guard !sys.isEmpty || !routed.isEmpty else { continue }
                out.append(WriteBlockRef(recipe: rid, block: id, system: sys, fields: (w["fields"]?.entries ?? []).map(\.key), says: w["says"]?.scalarValue?.string,
                                         routed: routed))
            }
        }
        return out
    }

    public static func parse(_ v: JSONValue) -> [Connector] {
        (v["connectors"]?.array ?? []).compactMap { c in
            guard let id = c["id"]?.string else { return nil }
            let maps: [(write: String, fields: [(String, String)])] = (c["maps"]?.array ?? []).compactMap { m in
                guard let w = m["write"]?.string else { return nil }
                let o = m["fields"]?.object ?? [:]
                return (w, o.keys.sorted().compactMap { k in o[k]?.string.map { (k, $0) } })
            }
            return Connector(id: id, system: c["system"]?.string ?? id, kind: c["kind"]?.string ?? "records", title: c["title"]?.string,
                             key: c["key"]?.string, fields: c["fields"]?.array.compactMap(\.string) ?? [], maps: maps)
        }
    }

    /// The project's connectors; a system a write block names with no connector gets an implied (empty) one.
    public static func load(project: String, readOnly: Bool? = nil) -> ConnectorDesign {
        let sys = SystemProjectChecks.read(project, "system.yaml")
        let ws = writes(project: project)
        var cs = SystemProjectChecks.read(project, file).map(parse) ?? []
        for s in Array(Set(ws.flatMap(\.allSystems))).sorted() where !cs.contains(where: { $0.system == s }) {
            let kind = s.contains("tracker") ? "tracker" : s.contains("record") ? "records" : s.contains("linear") ? "linear" : s.contains("mail") ? "mail" : "records"
            cs.append(Connector(id: s, system: s, kind: kind, fields: [], implied: true))
        }
        var secrets: [String: [String]] = [:]
        for e in PromotionPath.load(project: project).environments { for s in e.secrets { secrets[s.name, default: []].append(e.id) } }
        return ConnectorDesign(connectors: cs, writes: ws, secrets: secrets, readOnly: readOnly ?? (sys?["read_only"]?.bool ?? false),
                               projectName: sys?["name"]?.string ?? (project as NSString).lastPathComponent)
    }

    public func connector(_ id: String) -> Connector? { connectors.first { $0.id == id } }
    public func write(_ id: String) -> WriteBlockRef? { writes.first { $0.id == id } }
    /// The connector that serves a write block's system.
    public func connector(serving w: WriteBlockRef) -> Connector? { connectors.first { w.allSystems.contains($0.system) } }

    /// LAB-2803 · every connector a write block may write through: one per system it names (a routed write names
    /// several), in the write's order. Each keeps its own field mapping for the write (`Connector.maps`).
    public func connectors(serving w: WriteBlockRef) -> [Connector] {
        w.allSystems.compactMap { sys in connectors.first { $0.system == sys } }
    }

    /// Mapped when every system the write names has a real connector with at least one field mapped for it.
    public func isMapped(_ w: WriteBlockRef) -> Bool {
        let cs = connectors(serving: w)
        return !cs.isEmpty && cs.count == w.allSystems.count && cs.allSatisfy { !$0.implied && !$0.mapping(for: w.id).isEmpty }
    }

    /// What is wrong: a write block whose system has no connector fields yet, a mapped field that is gone, a Key slot
    /// naming a secret no environment holds, a connector whose system nothing writes to.
    public var problems: [String] {
        var out: [String] = []
        for c in connectors where !c.implied {
            if let k = c.key, secrets[k] == nil { out.append("\(c.name)'s Key slot names \(k), which no environment holds as a secret block") }
            if c.key == nil { out.append("\(c.name)'s Key slot is empty: drag a secret block onto it") }
            for m in c.maps {
                guard let w = write(m.write) else { out.append("\(c.name) maps \(m.write), which is no write block"); continue }
                for (cf, rf) in m.fields {
                    if !c.fields.contains(cf) { out.append("\(c.name) has no field \(cf) (mapped from \(w.id))") }
                    if !w.fields.contains(rf) { out.append("\(w.id) has no record field \(rf) (mapped to \(c.name).\(cf))") }
                }
            }
        }
        for w in writes {
            for sys in w.allSystems where connectors.first(where: { $0.system == sys })?.implied ?? true {
                out.append("\(w.id) writes to \(sys): no connector maps it yet (on the emulator it goes to the stand-in)")
            }
        }
        return out
    }

    // MARK: Editing

    func guardWritable() throws {
        if readOnly { throw Refusal(message: "\(projectName) is read-only: copy it to a project of your own to add connectors") }
    }

    /// A connector block for a system (an implied one becomes real); its fields start from its kind's defaults.
    @discardableResult
    public mutating func addConnector(system: String, kind: String, title: String? = nil) throws -> String {
        try guardWritable()
        if let i = connectors.firstIndex(where: { $0.system == system }) {
            guard connectors[i].implied else { throw Refusal(message: "\(system) already has a connector") }
            connectors[i].implied = false; connectors[i].kind = kind; connectors[i].title = title
            if connectors[i].fields.isEmpty { connectors[i].fields = Connector.defaultFields(kind) }
            return connectors[i].id
        }
        var id = system, n = 2
        while connector(id) != nil { id = "\(system)-\(n)"; n += 1 }
        connectors.append(Connector(id: id, system: system, kind: kind, title: title, fields: Connector.defaultFields(kind)))
        return id
    }

    public mutating func removeConnector(_ id: String) throws {
        try guardWritable()
        guard let c = connector(id) else { return }
        connectors.removeAll { $0.id == id }
        if writes.contains(where: { $0.allSystems.contains(c.system) }) { connectors.append(Connector(id: c.system, system: c.system, kind: c.kind, implied: true)) }
    }

    public mutating func setFields(_ id: String, _ fields: [String]) throws {
        try guardWritable()
        guard let i = connectors.firstIndex(where: { $0.id == id }) else { return }
        let clean = fields.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if Set(clean).count != clean.count { throw Refusal(message: "a connector's fields have different names") }
        connectors[i].fields = clean
        // A mapping onto a field that is gone goes with it.
        for m in connectors[i].maps.indices { connectors[i].maps[m].fields.removeAll { !clean.contains($0.0) } }
    }

    /// Drops a secret block onto the connector's Key slot: a secret *name*; a value is refused (C14).
    public mutating func setKey(_ id: String, secret name: String?) throws {
        try guardWritable()
        guard let i = connectors.firstIndex(where: { $0.id == id }) else { return }
        if let n = name { try SecretPlacement.validName(n) }
        if let n = name, secrets[n] == nil {
            throw Refusal(message: "no environment holds a secret block named \(n): add it to an environment on the Path first")
        }
        connectors[i].key = name
    }

    /// Maps a write block's record field onto a connector field (the field-mapping strip). The write block must write to
    /// the connector's system.
    public mutating func map(write: String, field recordField: String, to connectorField: String, on id: String) throws {
        try guardWritable()
        guard let w = self.write(write) else { throw Refusal(message: "\(write) is no write block") }
        guard let i = connectors.firstIndex(where: { $0.id == id }) else { throw Refusal(message: "no connector \(id)") }
        let c = connectors[i]
        if c.implied { throw Refusal(message: "add a connector for \(c.system) first (it is a stand-in only so far)") }
        if !w.allSystems.contains(c.system) { throw Refusal(message: "\(w.id) writes to \(w.systemsLine); \(c.name) serves \(c.system)") }
        if !w.fields.contains(recordField) { throw Refusal(message: "\(w.id) has no record field \(recordField) (it has \(w.fields.joined(separator: ", ")))") }
        if !c.fields.contains(connectorField) { throw Refusal(message: "\(c.name) has no field \(connectorField)") }
        var maps = c.maps
        if let m = maps.firstIndex(where: { $0.write == write }) {
            maps[m].fields.removeAll { $0.0 == connectorField }
            maps[m].fields.append((connectorField, recordField))
            maps[m].fields.sort { $0.0 < $1.0 }   // the file keeps them sorted, so a reload compares equal
        } else { maps.append((write, [(connectorField, recordField)])) }
        connectors[i].maps = maps
    }

    public mutating func unmap(write: String, connectorField: String, on id: String) throws {
        try guardWritable()
        guard let i = connectors.firstIndex(where: { $0.id == id }), let m = connectors[i].maps.firstIndex(where: { $0.write == write }) else { return }
        connectors[i].maps[m].fields.removeAll { $0.0 == connectorField }
        if connectors[i].maps[m].fields.isEmpty { connectors[i].maps.remove(at: m) }
    }

    /// Maps every record field to the connector field of the same name (a starting point).
    public mutating func mapSameNames(write: String, on id: String) throws {
        guard let w = self.write(write), let c = connector(id) else { return }
        for f in w.fields where c.fields.contains(f) { try map(write: write, field: f, to: f, on: id) }
    }

    // MARK: What it would send (never sent from One Roof's emulator)

    /// The outside system's payload for a write a stand-in recorded: each mapped connector field from its record field,
    /// and the write's idempotency key as `external_id` when the connector has that field and nothing maps it.
    public func payload(for w: StandInWrite, recipe: String) -> [String: JSONValue]? {
        guard let c = connectors.first(where: { $0.system == w.system && !$0.implied }) else { return nil }
        var out: [String: JSONValue] = [:]
        for (cf, rf) in c.mapping(for: "\(recipe)/\(w.block)") { if let v = w.fields[rf] { out[cf] = v } }
        if c.fields.contains("external_id") && out["external_id"] == nil { out["external_id"] = .string(w.key) }
        return out
    }

    // MARK: The file

    public var doc: DocFile {
        let cs: [DocNode] = connectors.filter { !$0.implied }.map { c in
            var es = [DocEntry("id", .string(c.id)), DocEntry("system", .string(c.system)), DocEntry("kind", .string(c.kind))]
            if let t = c.title { es.append(DocEntry("title", .string(t))) }
            es.append(DocEntry("key", c.key.map { .string($0) } ?? .scalar(.null)))
            es.append(DocEntry("fields", .list(c.fields.map { .string($0) })))
            es.append(DocEntry("maps", .list(c.maps.map { m in
                .map([DocEntry("write", .string(m.write)), DocEntry("fields", .map(m.fields.sorted { $0.0 < $1.0 }.map { DocEntry($0.0, .string($0.1)) }))])
            })))
            return .map(es)
        }
        return DocFile(root: .map([DocEntry("format", .scalar(.number(Double(Self.formatVersion)))), DocEntry("connectors", .list(cs))]), syntax: .json(indent: 2))
    }

    public var text: String { doc.text }

    @discardableResult
    public func save(project: String) throws -> [String] {
        try guardWritable()
        let url = URL(fileURLWithPath: project).appendingPathComponent(Self.file)
        let hasAny = connectors.contains { !$0.implied }
        let disk = try? String(contentsOf: url, encoding: .utf8)
        if disk == nil && !hasAny { return [] }
        guard disk != text else { return [] }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url, options: .atomic)
        try ProjectManifest.refresh(project: project, paths: [Self.file],
                                    added: [Self.file: .init(path: Self.file, dataClass: "synthetic", source: "written in One Roof's connectors workbench", licence: "same as One Roof")])
        return [Self.file]
    }

    // MARK: The canvas

    public static func writeBlock(_ w: WriteBlockRef) -> BlockID { "write:\(w.id)" }
    public static func connectorBlock(_ id: String) -> BlockID { "connector:\(id)" }
    public static func secretBlock(_ name: String) -> BlockID { "secret:\(name)" }

    /// Write blocks in a lane on the left, connector blocks in the middle (each with its Key slot), the environments'
    /// secret blocks in a lane on the right; a wire per mapped write (chip: "4 of 6 fields") and per Key slot.
    public func graph() -> Graph {
        var blocks: [Block] = [], wires: [GraphWire] = [], frames: [GraphFrame] = []
        for w in writes {
            blocks.append(Block(id: Self.writeBlock(w), kind: .write, typeRef: TypeRef(.write, w.block, outputs: ["record"], outputDecls: ["record": PortDecl(.any)]),
                                label: w.block, sub: "\(w.recipe) · → \(w.systemsLine) · \(w.fields.count) fields"))
        }
        if !writes.isEmpty { frames.append(GraphFrame(id: "lane:writes", kind: .lane, members: writes.map(Self.writeBlock), properties: ["title": "WRITE BLOCKS · FROM THE RECIPES"])) }
        for c in connectors {
            blocks.append(Block(id: Self.connectorBlock(c.id), kind: .code,
                                typeRef: TypeRef(.write, c.id, inputs: ["record", "key"], inputDecls: ["record": PortDecl(.any), "key": PortDecl(.any)]),
                                label: c.implied ? "\(c.system) · stand-in" : c.name,
                                sub: c.implied ? "no connector yet · the emulator's stand-in records it" : "\(c.system) · \(c.fields.count) fields · key \(c.key ?? "empty")"))
        }
        frames.append(GraphFrame(id: "lane:connectors", kind: .lane, members: connectors.map { Self.connectorBlock($0.id) }, properties: ["title": "CONNECTORS · OUTSIDE SYSTEMS"]))
        let names = secrets.keys.sorted()
        for n in names {
            blocks.append(Block(id: Self.secretBlock(n), kind: .write, typeRef: TypeRef(.data, n, outputs: ["key"], outputDecls: ["key": PortDecl(.any)]),
                                label: n, sub: "secret · in \(secrets[n]!.joined(separator: ", "))", properties: ["secret": true]))
        }
        if !names.isEmpty { frames.append(GraphFrame(id: "lane:secrets", kind: .lane, members: names.map(Self.secretBlock), properties: ["title": "SECRETS · FROM THE ENVIRONMENTS (BY REFERENCE)"])) }
        for w in writes {
            // LAB-2803: a routed write gets a wire to each of its systems' connectors, each with its own mapping's chip.
            let cs = connectors(serving: w)
            for c in cs {
                let m = c.mapping(for: w.id)
                let routed = cs.count > 1
                var wire = GraphWire(id: routed ? "maps:\(w.id)@\(c.system)" : "maps:\(w.id)", from: PortRef(Self.writeBlock(w), "record"), to: PortRef(Self.connectorBlock(c.id), "record"))
                let chip = c.implied ? "stand-in" : "\(m.count) of \(w.fields.count) fields"
                wire.properties["chip"] = .string(routed ? "\(c.system): \(chip)" : chip)
                wires.append(wire)
            }
        }
        for c in connectors {
            guard let k = c.key, secrets[k] != nil else { continue }
            wires.append(GraphWire(id: "key:\(c.id)", from: PortRef(Self.secretBlock(k), "key"), to: PortRef(Self.connectorBlock(c.id), "key"), properties: ["chip": "key slot"]))
        }
        return Graph(blocks: blocks, wires: wires, frames: frames, settings: ["connectors": .string(projectName)])
    }

    public func layout() -> GraphLayout {
        var pos: [BlockID: GraphPoint] = [:]
        for (i, w) in writes.enumerated() { pos[Self.writeBlock(w)] = GraphPoint(x: 0, y: Double(i) * 100) }
        for (i, c) in connectors.enumerated() { pos[Self.connectorBlock(c.id)] = GraphPoint(x: 380, y: Double(i) * 100) }
        for (i, n) in secrets.keys.sorted().enumerated() { pos[Self.secretBlock(n)] = GraphPoint(x: 760, y: Double(i) * 100) }
        return GraphLayout(positions: pos)
    }
}
