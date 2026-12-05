import Foundation

// LAB-2523 · V2 F5 · Saving a Build workbench's edits into the project's existing files (D69: JSON inside `.yaml`).
// An edit is a whole new value for one file; the save lays it over the file as written (`DocTree.merge`), so keys keep
// their order, untouched values keep their formatting, and only what changed is rewritten. A file that does not exist
// yet is written fresh (pretty JSON, sorted keys). The reference project is read-only: a save into it is refused.

public enum ProjectEdits {
    public enum SaveError: Error, LocalizedError, Equatable {
        case readOnly(String)
        case unreadable(String)
        public var errorDescription: String? {
            switch self {
            case .readOnly(let p): return "\(p) is the read-only reference: copy it to a new project to change it"
            case .unreadable(let f): return "\(f) cannot be read as JSON or YAML, so it was not changed"
            }
        }
    }

    /// The text `rel` would have with `value` laid over what is there now (nil = nothing changes).
    public static func text(project: String, rel: String, value: JSONValue) throws -> String? {
        let path = (project as NSString).appendingPathComponent(rel)
        guard let old = try? String(contentsOfFile: path, encoding: .utf8) else {
            let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            return String(decoding: try e.encode(value), as: UTF8.self) + "\n"
        }
        guard var doc = try? DocFile.parse(old) else { throw SaveError.unreadable(rel) }
        if DocTree.equivalent(doc.root.json, value) { return nil }
        doc.root = DocTree.merge(doc.root, DocNode.from(value))
        let new = doc.text
        return new == old ? nil : new
    }

    /// Write every changed file; returns the files written (relative paths, sorted).
    @discardableResult
    public static func save(_ files: [String: JSONValue], project: String, readOnly: Bool = false) throws -> [String] {
        if readOnly { throw SaveError.readOnly(project) }
        var texts: [(String, String)] = []
        for rel in files.keys.sorted() {
            if let t = try text(project: project, rel: rel, value: files[rel]!) { texts.append((rel, t)) }
        }
        for (rel, t) in texts {
            let path = (project as NSString).appendingPathComponent(rel)
            try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try t.write(toFile: path, atomically: true, encoding: .utf8)
        }
        return texts.map(\.0)
    }

    /// A list of objects with the item whose `id` is `id` replaced by `f(item)` (absent: unchanged).
    public static func updating(_ list: [JSONValue], id: String, _ f: (JSONValue) -> JSONValue) -> [JSONValue] {
        list.map { $0["id"]?.string == id ? f($0) : $0 }
    }
}

public extension JSONValue {
    /// This object without a key.
    func removing(_ key: String) -> JSONValue {
        guard case .object(var o) = self else { return self }
        o[key] = nil
        return .object(o)
    }
}
