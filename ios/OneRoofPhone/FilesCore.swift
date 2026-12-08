import Foundation

// LAB-2828 / 2829 · iPhone 1.2 · Files: the files your agents made on the Mac (PDFs, sheets, decks, images), listed
// by the helper (0.10.0, bridge/artifacts.py) and opened on the phone. The file stays on the Mac until you open it;
// then it comes over in chunks, sealed like every other call (direct, Tailscale or the relay), and is kept in this
// iPhone's cache. Foundation only, so ios/Tests/run.sh checks it on the Mac against the demo Mac.

struct RoofFile: Codable, Hashable, Identifiable {
    let id: String
    let name: String
    let path: String
    let ext: String
    let kind: String          // pdf · sheet · doc · slides · image · video · audio · archive · text · data · web · other
    let mime: String?
    let size: Int
    let modified: Double
    let version: String
    let source: String        // shared (sent with roof-share) · agent (the agent wrote or named it) · folder
    let sid: String?
    let note: String?
    var sessionName: String?
    var sharedAt: Double?
    /// The Mac it lives on (set by the phone when several Macs are paired).
    var mac: String?

    var date: Date { Date(timeIntervalSince1970: sharedAt ?? modified) }
    var shared: Bool { source == "shared" }

    var kindLabel: String {
        switch kind {
        case "pdf": return "PDF"
        case "sheet": return ext == "csv" || ext == "tsv" ? ext.uppercased() : "Spreadsheet"
        case "doc": return "Document"
        case "slides": return "Slides"
        case "image": return "Image"
        case "video": return "Video"
        case "audio": return "Audio"
        case "archive": return "Archive"
        case "text": return "Text"
        case "web": return "Web page"
        case "data": return ext.uppercased()
        default: return ext.isEmpty ? "File" : ext.uppercased()
        }
    }

    /// SF Symbol name for the kind.
    var symbol: String {
        switch kind {
        case "pdf": return "doc.richtext"
        case "sheet": return "tablecells"
        case "doc": return "doc.text"
        case "slides": return "rectangle.on.rectangle"
        case "image": return "photo"
        case "video": return "film"
        case "audio": return "waveform"
        case "archive": return "doc.zipper"
        case "web": return "globe"
        default: return "doc"
        }
    }

    var sizeText: String { ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file) }

    /// The folder it is in, as the Mac shows it (~/…).
    var folder: String { (path as NSString).deletingLastPathComponent }

    var sourceLabel: String {
        switch source {
        case "shared": return "Sent to you"
        case "agent": return "Made by the agent"
        default: return "New in the folder"
        }
    }
}

/// The list filter (chips).
enum FileFilter: String, CaseIterable, Identifiable {
    case all = "All", pdf = "PDFs", sheets = "Sheets", docs = "Docs", slides = "Slides", images = "Images", other = "Other"
    var id: String { rawValue }

    func matches(_ f: RoofFile) -> Bool {
        switch self {
        case .all: return true
        case .pdf: return f.kind == "pdf"
        case .sheets: return f.kind == "sheet"
        case .docs: return f.kind == "doc" || f.kind == "text" || f.kind == "web"
        case .slides: return f.kind == "slides"
        case .images: return f.kind == "image"
        case .other: return !["pdf", "sheet", "doc", "text", "web", "slides", "image"].contains(f.kind)
        }
    }
}

/// Day groups for the list: Today · Yesterday · This week · Earlier.
enum FileDay: Int, CaseIterable, Comparable {
    case today, yesterday, week, earlier
    static func < (a: FileDay, b: FileDay) -> Bool { a.rawValue < b.rawValue }
    var title: String { ["Today", "Yesterday", "This week", "Earlier"][rawValue] }

    static func of(_ d: Date, now: Date = Date(), calendar: Calendar = .current) -> FileDay {
        if calendar.isDate(d, inSameDayAs: now) { return .today }
        if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(d, inSameDayAs: y) { return .yesterday }
        if now.timeIntervalSince(d) < 7 * 86400 { return .week }
        return .earlier
    }

    static func group(_ files: [RoofFile], now: Date = Date()) -> [(FileDay, [RoofFile])] {
        let g = Dictionary(grouping: files) { of($0.date, now: now) }
        return g.keys.sorted().map { k in (k, g[k]!.sorted { $0.date > $1.date }) }
    }
}

/// A list row: one file, or many files from one folder by one session (a test run's 40 screenshots) folded into one.
enum FileEntry: Identifiable, Hashable {
    case one(RoofFile)
    case folder(String, [RoofFile])

    var id: String {
        switch self {
        case .one(let f): return f.id
        case .folder(let dir, let fs): return "dir:\(fs.first?.mac ?? ""):\(dir):\(fs.first?.id ?? "")"
        }
    }

    /// Files sent with roof-share are never folded (each was sent on purpose); `min` or more from one folder are.
    static func bundle(_ files: [RoofFile], min: Int = 4) -> [FileEntry] {
        let key = { (f: RoofFile) in "\(f.mac ?? "")|\(f.sid ?? "")|\(f.folder)" }
        var counts: [String: Int] = [:]
        for f in files where !f.shared { counts[key(f), default: 0] += 1 }
        var out: [FileEntry] = [], placed: [String: Int] = [:]
        for f in files {
            let k = key(f)
            guard !f.shared, counts[k, default: 0] >= min else { out.append(.one(f)); continue }
            if let i = placed[k], case .folder(let dir, let fs) = out[i] { out[i] = .folder(dir, fs + [f]) } else {
                placed[k] = out.count
                out.append(.folder(f.folder, [f]))
            }
        }
        return out
    }

    /// "40 images", "3 PDFs and 2 images".
    static func summary(_ fs: [RoofFile]) -> String {
        let names = ["pdf": ("PDF", "PDFs"), "image": ("image", "images"), "sheet": ("sheet", "sheets"), "doc": ("document", "documents"),
                     "slides": ("deck", "decks"), "video": ("video", "videos")]
        let counts = Dictionary(grouping: fs, by: \.kind).map { ($0.key, $0.value.count) }.sorted { $0.1 > $1.1 }
        let parts = counts.map { k, n in let w = names[k] ?? ("file", "files"); return "\(n) \(n == 1 ? w.0 : w.1)" }
        return parts.count <= 2 ? parts.joined(separator: " and ") : "\(fs.count) files"
    }
}

struct FileChunk: Codable {
    let offset: Int
    let length: Int
    let size: Int
    let version: String
    let data: String
    let done: Bool
}

struct FileThumb: Codable {
    let id: String
    let png: String?
}

extension BridgeClient {
    private struct FileList: Codable { let files: [RoofFile] }

    /// Every recent session's files on this Mac (helper 0.10.0+; an older helper answers 404).
    func files() async throws -> [RoofFile] {
        try await (request("GET", "/api/files") as FileList).files.map { var f = $0; f.mac = pairing.name; return f }
    }
    func files(session id: String) async throws -> [RoofFile] {
        try await (request("GET", "/api/sessions/\(id)/files") as FileList).files.map { var f = $0; f.mac = pairing.name; return f }
    }
    func file(_ id: String) async throws -> RoofFile {
        var f: RoofFile = try await request("GET", "/api/files/\(id)")
        f.mac = pairing.name
        return f
    }
    func fileChunk(_ id: String, offset: Int, length: Int) async throws -> FileChunk {
        try await request("GET", "/api/files/\(id)/content?offset=\(offset)&length=\(length)")
    }
    func fileThumb(_ id: String, size: Int = 240) async throws -> Data? {
        let t: FileThumb = try await request("GET", "/api/files/\(id)/thumb?size=\(size)")
        return t.png.flatMap { Data(base64Encoded: $0) }
    }
}

/// Where opened files are kept on this iPhone: Caches/OneRoofFiles/<mac>/<id>-<version>/<name>. iOS may clear it
/// when space runs low; the file is fetched again from the Mac the next time.
enum FileCache {
    static var root: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("OneRoofFiles", isDirectory: true)
    }

    static func safe(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:\0").union(.newlines)
        let t = s.components(separatedBy: bad).joined(separator: "_").trimmingCharacters(in: .whitespaces)
        return t.isEmpty || t == "." || t == ".." ? "file" : String(t.prefix(180))
    }

    static func folder(_ f: RoofFile) -> URL {
        root.appendingPathComponent(safe(f.mac ?? "Mac"), isDirectory: true)
            .appendingPathComponent(safe("\(f.id)-\(f.version)"), isDirectory: true)
    }

    static func url(_ f: RoofFile) -> URL { folder(f).appendingPathComponent(safe(f.name)) }

    /// The cached copy of this exact version, if any.
    static func local(_ f: RoofFile) -> URL? {
        let u = url(f)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    /// Chunk size: smaller through the relay (16 KB frames; a smaller reply keeps the progress moving).
    static func chunkSize(relay: Bool) -> Int { relay ? 192 << 10 : 512 << 10 }

    /// The half-fetched file of this version, kept across a dropped connection so the next try resumes.
    static func partial(_ f: RoofFile) -> URL {
        root.appendingPathComponent("partial", isDirectory: true)
            .appendingPathComponent(safe("\(f.mac ?? "Mac")-\(f.id)-\(f.version)"))
    }

    /// Fetch the file in chunks into the cache; `progress` gets 0…1. A dropped connection keeps what came over and the
    /// next try resumes from there. A file that changed on the Mac (another version, or shorter than what we have)
    /// starts again once with the new version. Older cached versions of the same file are removed. Returns where it
    /// is and the version that came over (it can be newer than the list's).
    static func download(_ f: RoofFile, client: BridgeClient, progress: @escaping @Sendable (Double) -> Void) async throws -> (url: URL, file: RoofFile) {
        if let u = local(f) { progress(1); return (u, f) }
        var file = f
        for attempt in 0..<2 {
            let part = partial(file)
            try FileManager.default.createDirectory(at: part.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: part.path) { FileManager.default.createFile(atPath: part.path, contents: nil) }
            let h = try FileHandle(forWritingTo: part)
            var offset = Int(try h.seekToEnd()), changed = false
            do {
                while offset < file.size || offset == 0 {
                    try Task.checkCancellation()
                    let c: FileChunk
                    do { c = try await client.fileChunk(file.id, offset: offset, length: chunkSize(relay: client.onRelay)) } catch let e as BridgeError where e.message == "offset past the end" {
                        changed = true   // the file got shorter on the Mac
                        break
                    }
                    if c.version != file.version { changed = true; break }
                    guard let d = Data(base64Encoded: c.data), d.count == c.length else {
                        throw BridgeError(message: "The file came over damaged. Try again.")
                    }
                    try h.write(contentsOf: d)
                    offset += d.count
                    progress(c.size > 0 ? min(1, Double(offset) / Double(c.size)) : 1)
                    if c.done || d.isEmpty { break }
                }
                try h.close()
            } catch {
                try? h.close()   // the partial file stays: the next try resumes
                throw error
            }
            if changed {
                try? FileManager.default.removeItem(at: part)
                if attempt == 0 {
                    var fresh = try await client.file(file.id)
                    fresh.mac = file.mac; fresh.sessionName = file.sessionName; fresh.sharedAt = file.sharedAt
                    file = fresh
                    continue
                }
                throw BridgeError(message: "The file keeps changing on the Mac. Try again when the agent is done with it.")
            }
            let dest = url(file)
            removeVersions(of: file)
            try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: part, to: dest)
            return (dest, file)
        }
        throw BridgeError(message: "Could not fetch the file.")
    }

    /// Remove every cached version of this file (all of them, or all but the current one before a move).
    static func removeVersions(of f: RoofFile) {
        let dir = root.appendingPathComponent(safe(f.mac ?? "Mac"), isDirectory: true)
        for name in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] where name.hasPrefix(f.id + "-") {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))
        }
    }

    static func size() -> Int64 {
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var n: Int64 = 0
        for case let u as URL in e { n += Int64((try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return n
    }

    static func clear() { try? FileManager.default.removeItem(at: root) }
}
