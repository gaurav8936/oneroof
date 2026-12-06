import Foundation
import CryptoKit

// LAB-2650 · V2 F9 batch 1 · The Emulator's dataset board (gap analysis § 5: "EmulatorDataset → files as data blocks in
// class zones; drag a file in from Finder to add a sample; MANIFEST written for you"). The board is a view of
// `data/MANIFEST.yaml`: every dataset file (`data/…` and the golden sets' `evals/items/…`) is a data block, sitting in
// the zone of its data class (public · synthetic · confidential · restricted). Dropping a file from Finder copies it
// into the project and writes its manifest entry (sha256, bytes, class, source, licence) and the total, so
// `SystemProjectChecks.checkManifest` stays green; dragging a block to another zone changes its class in the manifest.
// The reference is read-only: every write is refused there (tested on a copy, the reference byte for byte unchanged).
//
// `ProjectManifest` is the manifest writer itself; the team workbench and the labelling queue refresh their own files'
// entries through it, so a reference copy stays checkable whatever place writes into it.

// MARK: - The manifest writer

/// `data/MANIFEST.yaml`, edited in place through `DocFile` (key order and the exporter's two-space JSON kept).
public enum ProjectManifest {
    public static let file = "data/MANIFEST.yaml"

    public struct Entry: Equatable, Sendable {
        public var path: String
        public var dataClass: String
        public var source: String
        public var licence: String
        public init(path: String, dataClass: String, source: String, licence: String) {
            self.path = path; self.dataClass = dataClass; self.source = source; self.licence = licence
        }
    }

    public static func exists(_ project: String) -> Bool {
        FileManager.default.fileExists(atPath: (project as NSString).appendingPathComponent(file))
    }

    static func sha256(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }

    /// Writes the entries of `paths` (and the total) to match the files on disk: a listed file gets its new sha256 and
    /// bytes (its class, source and licence kept), an unlisted one is added from `added` (else `fallback`), a file no
    /// longer on disk is dropped. Entries stay sorted by path. Nothing happens without a manifest (a project the person
    /// made from scratch keeps none), and nothing is written when nothing changed.
    @discardableResult
    public static func refresh(project: String, paths: [String], added: [String: Entry] = [:],
                               fallback: (String) -> Entry = { Entry(path: $0, dataClass: "synthetic", source: "written in One Roof", licence: "same as One Roof") },
                               reclassify: [String: String] = [:]) throws -> Bool {
        let url = URL(fileURLWithPath: project).appendingPathComponent(file)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return false }
        var doc = try DocFile.parse(text)
        guard case .map(var top) = doc.root.value else { return false }
        guard let fi = top.firstIndex(where: { $0.key == "files" }) else { return false }
        var items = top[fi].value.items
        let fm = FileManager.default
        for rel in Set(paths + Array(reclassify.keys)).sorted() {
            let data = fm.contents(atPath: (project as NSString).appendingPathComponent(rel))
            let i = items.firstIndex { $0["path"]?.scalarValue?.string == rel }
            guard let d = data else { if let i { items.remove(at: i) }; continue }
            if let i {
                var es = items[i].entries
                set(&es, "sha256", .string(sha256(d)))
                set(&es, "bytes", .number(Double(d.count)))
                if let c = reclassify[rel] { set(&es, "class", .string(c)) }
                items[i] = .map(es)
            } else {
                var e = added[rel] ?? fallback(rel)
                if let c = reclassify[rel] { e.dataClass = c }
                let node = DocNode.map([DocEntry("path", .string(rel)), DocEntry("class", .string(e.dataClass)), DocEntry("source", .string(e.source)),
                                        DocEntry("licence", .string(e.licence)), DocEntry("sha256", .string(sha256(d))), DocEntry("bytes", .scalar(.number(Double(d.count))))])
                let at = items.firstIndex { ($0["path"]?.scalarValue?.string ?? "") > rel } ?? items.count
                items.insert(node, at: at)
            }
        }
        top[fi].value = .list(items)
        let total = items.reduce(0.0) { $0 + ($1["bytes"]?.scalarValue?.double ?? 0) }
        set(&top, "total_bytes", .number(total))
        let next = DocFile(root: .map(top), syntax: doc.syntax, ending: doc.ending, trailer: doc.trailer)
        guard next.text != text else { return false }
        doc = next
        try Data(doc.text.utf8).write(to: url, options: .atomic)
        return true
    }

    static func set(_ es: inout [DocEntry], _ key: String, _ v: JSONValue) {
        if let i = es.firstIndex(where: { $0.key == key }) { es[i].value = .scalar(v) } else { es.append(DocEntry(key, .scalar(v))) }
    }

    /// The classes a project's manifest may hold: a reference (or a copy of one, which keeps `reference`) holds public
    /// or synthetic data only (§ 5.7); a project of the person's own may hold every class.
    public static func allowedClasses(_ project: String) -> Set<String> {
        let m = SystemProjectChecks.read(project, file), s = SystemProjectChecks.read(project, "system.yaml")
        if m?["reference"]?.string != nil || s?["reference"]?.string != nil { return SystemProjectChecks.referenceClasses }
        return Set(DataClassZone.allCases.map(\.rawValue))
    }

    /// The manifest check with the project's own allowed classes.
    public static func check(_ project: String) -> SystemProjectChecks.ManifestReport {
        SystemProjectChecks.checkManifest(project, classes: allowedClasses(project))
    }
}

// MARK: - The board

/// The four data classes, least strict first: a board zone each.
public enum DataClassZone: String, CaseIterable, Sendable, Codable {
    case `public`, synthetic, confidential, restricted
    public var title: String { rawValue.uppercased() }
    public var frameId: FrameID { "zone:\(rawValue)" }
    public static func of(frame: FrameID) -> DataClassZone? { frame.hasPrefix("zone:") ? DataClassZone(rawValue: String(frame.dropFirst(5))) : nil }
}

/// One dataset file on the board.
public struct DatasetFile: Equatable, Sendable, Identifiable {
    public var path: String
    public var dataClass: String
    public var source: String
    public var licence: String
    public var bytes: Int
    public var sha256: String?
    public var id: String { path }
    /// The group it belongs to: `requests`, `documents/invoice`, `dockets/CPUC-GO166-…`, `golden sets` …
    public var group: String {
        if path.hasPrefix("evals/items/") { return "golden sets" }
        var parts = path.split(separator: "/").map(String.init)
        if parts.first == "data" { parts.removeFirst() }
        parts.removeLast()
        return parts.isEmpty ? "data" : parts.joined(separator: "/")
    }
    public var name: String { (path as NSString).lastPathComponent }
    public var blockId: BlockID { "file:\(path)" }
}

public struct DatasetBoard: Equatable, Sendable {
    public let project: String
    public var files: [DatasetFile]
    public var readOnly: Bool
    public var allowed: Set<String>
    public var projectName: String
    /// LAB-2767 · groups drawn folded: in each zone, a folded group's files are one block (its count and size), so a large
    /// dataset or a docket folder is one block. A view setting: never written.
    public var foldedGroups: Set<String> = []

    /// A board with more files than this opens with every group of more than `foldGroupsAbove` files folded (Acme's
    /// 111 files open unfolded).
    public static let foldAbove = 150
    public static let foldGroupsAbove = 8

    public struct Refusal: Error, LocalizedError, Equatable { public var message: String; public var errorDescription: String? { message } }

    /// Which manifest files are dataset files: the data folder and the golden sets' items.
    public static func isDataset(_ rel: String) -> Bool {
        (rel.hasPrefix("data/") && rel != ProjectManifest.file) || rel.hasPrefix("evals/items/")
    }

    public static func load(project: String, readOnly: Bool? = nil) -> DatasetBoard {
        let m = SystemProjectChecks.read(project, ProjectManifest.file)
        let sys = SystemProjectChecks.read(project, "system.yaml")
        let files = (m?["files"]?.array ?? []).compactMap { f -> DatasetFile? in
            guard let p = f["path"]?.string, isDataset(p) else { return nil }
            return DatasetFile(path: p, dataClass: f["class"]?.string ?? "unclassified", source: f["source"]?.string ?? "", licence: f["licence"]?.string ?? "",
                               bytes: Int(f["bytes"]?.double ?? 0), sha256: f["sha256"]?.string)
        }
        var b = DatasetBoard(project: project, files: files, readOnly: readOnly ?? (sys?["read_only"]?.bool ?? false),
                             allowed: ProjectManifest.allowedClasses(project), projectName: sys?["name"]?.string ?? (project as NSString).lastPathComponent)
        if files.count > foldAbove {
            b.foldedGroups = Set(Dictionary(grouping: files, by: \.group).filter { $0.value.count > foldGroupsAbove }.keys)
        }
        return b
    }

    // MARK: Fold (LAB-2767)

    /// Groups that hold more than one file (the ones a fold shortens).
    public var foldableGroups: [String] { Dictionary(grouping: files, by: \.group).filter { $0.value.count > 1 }.keys.sorted() }
    public mutating func toggleFold(_ group: String) {
        if foldedGroups.contains(group) { foldedGroups.remove(group) } else if groups.contains(group) { foldedGroups.insert(group) }
    }
    public mutating func foldAll() { foldedGroups = Set(foldableGroups) }
    public mutating func unfoldAll() { foldedGroups = [] }
    public static func groupBlock(_ zone: DataClassZone, _ group: String) -> BlockID { "group:\(zone.rawValue):\(group)" }
    /// The zone and group a folded group block stands for.
    public static func group(of block: BlockID) -> (zone: DataClassZone, group: String)? {
        guard block.hasPrefix("group:") else { return nil }
        let rest = block.dropFirst(6)
        guard let c = rest.firstIndex(of: ":"), let z = DataClassZone(rawValue: String(rest[..<c])) else { return nil }
        return (z, String(rest[rest.index(after: c)...]))
    }
    public func files(in zone: DataClassZone, group: String) -> [DatasetFile] { files(in: zone).filter { $0.group == group } }

    /// Moves every file of a group in one zone to another zone (a folded block dragged): one manifest write.
    public mutating func reclassify(group: String, from: DataClassZone, to zone: DataClassZone) throws {
        if let r = refusal(zone: zone) { throw Refusal(message: r) }
        let fs = files(in: from, group: group)
        guard !fs.isEmpty else { throw Refusal(message: "\(group) has no file in \(from.rawValue)") }
        guard from != zone else { return }
        try ProjectManifest.refresh(project: project, paths: [], reclassify: Dictionary(uniqueKeysWithValues: fs.map { ($0.path, zone.rawValue) }))
        let keep = foldedGroups
        self = Self.load(project: project, readOnly: readOnly)
        foldedGroups = keep
    }

    public var totalBytes: Int { files.reduce(0) { $0 + $1.bytes } }
    public func files(in zone: DataClassZone) -> [DatasetFile] { files.filter { $0.dataClass == zone.rawValue } }
    public var groups: [String] { Array(Set(files.map(\.group))).sorted() }

    /// Why a zone takes no file here (nil = it takes them).
    public func refusal(zone: DataClassZone) -> String? {
        if readOnly { return "\(projectName) is read-only: copy it to a project of your own to add samples" }
        if !allowed.contains(zone.rawValue) {
            return "a reference copy holds public or synthetic data only (§ 5.7): \(zone.rawValue) data stays out of it"
        }
        return nil
    }

    /// Where a dropped file goes: a request (JSON with a `text`) into `data/requests/`, a document into
    /// `data/documents/<group>/`, any other table into `data/samples/`.
    public static func destination(for name: String, data: Data?, group: String? = nil) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        if ext == "json", let d = data, let v = try? JSONValue(data: d), v["text"]?.string != nil { return "data/requests/\(name)" }
        if ["pdf", "png", "jpg", "jpeg", "tiff", "docx", "txt", "md", "html", "eml"].contains(ext) {
            return "data/documents/\(group ?? "unknown")/\(name)"
        }
        return "data/samples/\(name)"
    }

    /// Adds a sample from a file on disk (a Finder drop): copied into the project, never moved; its manifest entry
    /// written (class from the zone, source naming where it came from). A name already taken gets `-2`, `-3` ….
    @discardableResult
    public mutating func add(file url: URL, zone: DataClassZone, group: String? = nil, now: Date = Date()) throws -> DatasetFile {
        if let r = refusal(zone: zone) { throw Refusal(message: r) }
        guard let data = FileManager.default.contents(atPath: url.path) else { throw Refusal(message: "\(url.lastPathComponent) cannot be read") }
        guard ProjectManifest.exists(project) else { throw Refusal(message: "\(projectName) has no data/MANIFEST.yaml to add the sample to") }
        var rel = Self.destination(for: url.lastPathComponent, data: data, group: group)
        let fm = FileManager.default
        var n = 2
        let stem = (rel as NSString).deletingPathExtension, ext = (rel as NSString).pathExtension
        while fm.fileExists(atPath: (project as NSString).appendingPathComponent(rel)) {
            rel = "\(stem)-\(n)" + (ext.isEmpty ? "" : ".\(ext)"); n += 1
        }
        let dest = URL(fileURLWithPath: project).appendingPathComponent(rel)
        try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: dest, options: .atomic)
        let day = ISO8601DateFormatter.string(from: now, timeZone: .current, formatOptions: [.withFullDate])
        let entry = ProjectManifest.Entry(path: rel, dataClass: zone.rawValue, source: "added from Finder (\(url.lastPathComponent)) on \(day)",
                                          licence: zone == .public ? "public record" : "provided by the project's owner")
        try ProjectManifest.refresh(project: project, paths: [rel], added: [rel: entry])
        let keep = foldedGroups
        self = Self.load(project: project, readOnly: readOnly)
        foldedGroups = keep
        return files.first { $0.path == rel } ?? DatasetFile(path: rel, dataClass: zone.rawValue, source: entry.source, licence: entry.licence, bytes: data.count)
    }

    /// Moves a file to another class zone: its manifest class changes (the file itself is untouched).
    public mutating func reclassify(_ path: String, to zone: DataClassZone) throws {
        if let r = refusal(zone: zone) { throw Refusal(message: r) }
        guard let f = files.first(where: { $0.path == path }) else { throw Refusal(message: "\(path) is not on the board") }
        guard f.dataClass != zone.rawValue else { return }
        try ProjectManifest.refresh(project: project, paths: [], reclassify: [path: zone.rawValue])
        let keep = foldedGroups
        self = Self.load(project: project, readOnly: readOnly)
        foldedGroups = keep
    }

    /// Takes a sample off the board: the file and its manifest entry.
    public mutating func remove(_ path: String) throws {
        if readOnly { throw Refusal(message: "\(projectName) is read-only") }
        try? FileManager.default.removeItem(atPath: (project as NSString).appendingPathComponent(path))
        try ProjectManifest.refresh(project: project, paths: [path])
        let keep = foldedGroups
        self = Self.load(project: project, readOnly: readOnly)
        foldedGroups = keep.intersection(groups)
    }

    // MARK: The canvas

    public static func size(_ bytes: Int) -> String {
        if bytes >= 1_048_576 { return String(format: "%.1f MB", Double(bytes) / 1_048_576) }
        if bytes >= 1024 { return "\(bytes / 1024) KB" }
        return "\(bytes) B"
    }

    /// Files as data blocks, one zone frame per class (each titled with its count and size).
    public func graph() -> Graph {
        var blocks: [Block] = [], frames: [GraphFrame] = []
        for z in DataClassZone.allCases {
            let fs = files(in: z)
            var members: [BlockID] = []
            var foldedSeen: Set<String> = []
            for f in fs {
                if foldedGroups.contains(f.group) {
                    guard foldedSeen.insert(f.group).inserted else { continue }
                    let gs = files(in: z, group: f.group), id = Self.groupBlock(z, f.group)
                    let name = f.group.split(separator: "/").last.map(String.init) ?? f.group
                    blocks.append(Block(id: id, kind: .data, typeRef: nil, label: name,
                                        sub: "\(gs.count) files · \(Self.size(gs.reduce(0) { $0 + $1.bytes })) · folded",
                                        properties: ["class": .string(z.rawValue), "group": .string(f.group), "folded": true]))
                    members.append(id)
                    continue
                }
                blocks.append(Block(id: f.blockId, kind: .data, typeRef: TypeRef(.data, f.path), label: f.name, sub: "\(f.group) · \(Self.size(f.bytes))",
                                    properties: ["class": .string(f.dataClass)]))
                members.append(f.blockId)
            }
            // An empty zone keeps a placeholder so it is drawn (and can take a drop).
            if fs.isEmpty {
                blocks.append(Block(id: "empty:\(z.rawValue)", kind: .data, typeRef: nil, label: "drop a file here",
                                    sub: refusal(zone: z) == nil ? "from Finder · \(z.rawValue)" : "not here", properties: ["placeholder": true]))
            }
            if fs.isEmpty { members = ["empty:\(z.rawValue)"] }
            frames.append(GraphFrame(id: z.frameId, kind: .zone, members: members,
                                     properties: ["title": .string("\(z.title) · \(fs.count) file\(fs.count == 1 ? "" : "s") · \(Self.size(fs.reduce(0) { $0 + $1.bytes }))"),
                                                  "class": .string(z.rawValue)]))
        }
        return Graph(blocks: blocks, wires: [], frames: frames, settings: ["board": "dataset"])
    }

    /// Zones side by side; inside a zone, files in columns of 14, sorted by group then path.
    public func layout() -> GraphLayout {
        var pos: [BlockID: GraphPoint] = [:]
        var x = 0.0
        let rowH = 76.0, colW = 186.0, perCol = 14
        for z in DataClassZone.allCases {
            let fs = files(in: z).sorted { ($0.group, $0.path) < ($1.group, $1.path) }
            if fs.isEmpty { pos["empty:\(z.rawValue)"] = GraphPoint(x: x, y: 0); x += colW + 160; continue }
            var ids: [BlockID] = []
            for f in fs {
                let id = foldedGroups.contains(f.group) ? Self.groupBlock(z, f.group) : f.blockId
                if ids.last != id { ids.append(id) }
            }
            var col = 0, row = 0
            for id in ids {
                if row == perCol { col += 1; row = 0 }
                pos[id] = GraphPoint(x: x + Double(col) * colW, y: Double(row) * rowH)
                row += 1
            }
            x += Double(col + 1) * colW + 70
        }
        return GraphLayout(positions: pos)
    }
}
