import Foundation

// LAB-2556 · SCN-H3c · X9: every file the places exchange matches its schema (design reference § 22.7.4, D60). The
// schemas are JSON Schema files in `OneRoofCore/Resources/schemas/<name>.schema.json`; each one says which project files
// it describes in `x-oneroof-files` (globs, `*` inside one path segment) and `x-oneroof-not` (globs it leaves to another
// schema). One Roof takes no new dependencies, so `SchemaValidator` is a small in-house validator for exactly the subset
// the schemas use (`SchemaValidator.supported`); `CrossPlaceTests` fails if a schema uses a keyword outside it, so a
// schema never looks as if it checks something it does not.

/// One way a value breaks its schema: where (`intents[2].decision`, `(top)` for the whole file) and what.
public struct SchemaViolation: Equatable, Sendable, CustomStringConvertible {
    public var path: String
    public var message: String
    public init(path: String, message: String) { self.path = path; self.message = message }
    public var description: String { "\(path): \(message)" }
}

/// The JSON Schema subset the schemas use: `type` (incl. `integer` and type lists), `enum`, `const`, `properties`,
/// `required`, `additionalProperties` (false or a schema), `items`, `minItems`, `minLength`, `minimum`, `maximum`,
/// `anyOf`, and local `$ref` (`#/$defs/<name>`). Annotations (`title`, `description`, `$id`, `$schema`, `x-…`) are read
/// and ignored. Unknown keys in a value are allowed unless the schema says `additionalProperties: false`: a file a newer
/// One Roof wrote still validates.
public struct SchemaValidator: Sendable {
    public static let supported: Set<String> = ["$schema", "$id", "$defs", "$ref", "title", "description", "type", "enum", "const",
                                                "properties", "required", "additionalProperties", "items", "minItems", "minLength",
                                                "minimum", "maximum", "anyOf", "x-oneroof-files", "x-oneroof-not"]
    public let root: JSONValue
    public init(_ root: JSONValue) { self.root = root }

    public func validate(_ v: JSONValue) -> [SchemaViolation] {
        var out: [SchemaViolation] = []
        check(v, root, "", &out, depth: 0)
        return out
    }

    /// Keywords a schema uses that the validator does not implement (every nested schema walked).
    public func unsupportedKeywords() -> Set<String> {
        var out = Set<String>()
        func walk(_ s: JSONValue) {
            guard case .object(let o) = s else { return }
            for (k, v) in o {
                if !Self.supported.contains(k) { out.insert(k) }
                switch k {
                case "properties", "$defs": for (_, sub) in v.object { walk(sub) }
                case "items", "additionalProperties": walk(v)
                case "anyOf": v.array.forEach(walk)
                default: break
                }
            }
        }
        walk(root)
        return out
    }

    static func join(_ path: String, _ key: String) -> String { path.isEmpty ? key : path + "." + key }
    static func shown(_ path: String) -> String { path.isEmpty ? "(top)" : path }

    static func typeName(_ v: JSONValue) -> String {
        switch v {
        case .null: return "null"
        case .bool: return "boolean"
        case .number(let n): return n == n.rounded() && abs(n) < 1e15 ? "integer" : "number"
        case .string: return "string"
        case .array: return "array"
        case .object: return "object"
        }
    }

    static func matches(_ v: JSONValue, type t: String) -> Bool {
        let n = typeName(v)
        return n == t || (t == "number" && n == "integer")
    }

    func resolve(_ ref: String) -> JSONValue? {
        guard ref.hasPrefix("#/") else { return nil }
        var cur: JSONValue? = root
        for part in ref.dropFirst(2).split(separator: "/") { cur = cur?[String(part)] }
        return cur
    }

    func check(_ v: JSONValue, _ s: JSONValue, _ path: String, _ out: inout [SchemaViolation], depth: Int) {
        guard depth < 64, case .object(let sc) = s else { return }
        func fail(_ m: String) { out.append(SchemaViolation(path: Self.shown(path), message: m)) }
        if let r = sc["$ref"]?.string {
            if let target = resolve(r) { check(v, target, path, &out, depth: depth + 1) } else { fail("the schema's $ref \(r) points nowhere") }
        }
        if let t = sc["type"] {
            let types = t.string.map { [$0] } ?? t.array.compactMap(\.string)
            if !types.isEmpty && !types.contains(where: { Self.matches(v, type: $0) }) {
                fail("must be \(types.joined(separator: " or ")), found \(Self.typeName(v))")
                return
            }
        }
        if let e = sc["enum"]?.arrayValue, !e.contains(v) {
            fail("must be one of " + e.map { $0.string ?? $0.text }.joined(separator: ", ") + ", found \(v.string ?? v.text)")
        }
        if let c = sc["const"], c != v { fail("must be \(c.string ?? c.text)") }
        if let anyOf = sc["anyOf"]?.arrayValue, !anyOf.isEmpty {
            var best: [SchemaViolation]?
            for branch in anyOf {
                var errs: [SchemaViolation] = []
                check(v, branch, path, &errs, depth: depth + 1)
                if errs.isEmpty { best = []; break }
                if best == nil || errs.count < best!.count { best = errs }
            }
            if let b = best, !b.isEmpty {
                // Say what every branch wanted when they all name required keys (`recipe` or `id`), or all want a type.
                let wanted = anyOf.compactMap { $0["required"]?.array.compactMap(\.string).joined(separator: " and ") }.filter { !$0.isEmpty }
                let types = anyOf.compactMap { $0["type"]?.string }
                if wanted.count == anyOf.count { fail("needs " + wanted.joined(separator: ", or ")) }
                else if types.count == anyOf.count, anyOf.allSatisfy({ $0.object.keys.allSatisfy { ["type", "title", "description"].contains($0) } }) {
                    fail("must be \(types.joined(separator: " or ")), found \(Self.typeName(v))")
                } else { out += b }
            }
        }
        switch v {
        case .string(let str):
            if let m = sc["minLength"]?.double, Double(str.count) < m { fail(m == 1 ? "must not be empty" : "must be at least \(Int(m)) characters") }
        case .number(let n):
            if let m = sc["minimum"]?.double, n < m { fail("must be at least \(fmt(m)), found \(fmt(n))") }
            if let m = sc["maximum"]?.double, n > m { fail("must be at most \(fmt(m)), found \(fmt(n))") }
        case .array(let items):
            if let m = sc["minItems"]?.double, Double(items.count) < m { fail(m == 1 ? "must not be empty" : "needs at least \(Int(m)) items") }
            if let item = sc["items"] { for (i, x) in items.enumerated() { check(x, item, path + "[\(i)]", &out, depth: depth + 1) } }
        case .object(let o):
            let props = sc["properties"]?.object ?? [:]
            for r in sc["required"]?.array.compactMap(\.string) ?? [] where o[r] == nil {
                out.append(SchemaViolation(path: Self.shown(path), message: "\(r) is required"))
            }
            for k in o.keys.sorted() {
                if let p = props[k] { check(o[k]!, p, Self.join(path, k), &out, depth: depth + 1); continue }
                switch sc["additionalProperties"] {
                case .bool(false)?: out.append(SchemaViolation(path: Self.join(path, k), message: "is not a key this file has"))
                case .object?: check(o[k]!, sc["additionalProperties"]!, Self.join(path, k), &out, depth: depth + 1)
                default: break
                }
            }
        default: break
        }
    }

    func fmt(_ d: Double) -> String { d == d.rounded() && abs(d) < 1e15 ? String(Int(d)) : String(d) }
}

/// The schemas One Roof ships, each with the project files it describes.
public struct SchemaStore: Sendable {
    public struct Entry: Sendable {
        public var name: String
        public var files: [String]
        public var not: [String]
        public var validator: SchemaValidator
    }
    public var entries: [Entry] { didSet { lookups = Lookups() } }
    /// Where the schemas were read from.
    public var directory: String
    /// V2 F9 batch 2: `schema(for:)` results by path. X9 asks for every exchanged file on every run, and each new
    /// schema made the glob scan longer; the answer for a path never changes while the entries don't.
    private var lookups = Lookups()
    final class Lookups: @unchecked Sendable {
        let lock = NSLock()
        var byPath: [String: Int?] = [:]
    }

    public init(entries: [Entry], directory: String) { self.entries = entries; self.directory = directory }

    /// `ONEROOF_SCHEMAS`, else the app's `Contents/Resources/schemas` (copied by `scripts/bundle.sh`), else the source
    /// checkout's `app/Sources/OneRoofCore/Resources/schemas` (debug builds, tests and `swift run`).
    public static var defaultDirectory: String? {
        if let e = ProcessInfo.processInfo.environment["ONEROOF_SCHEMAS"], !e.isEmpty { return e }
        return AppResources.path(bundled: "schemas", checkout: "app/Sources/OneRoofCore/Resources/schemas")
    }

    /// Read once per process (the checks run on every save).
    public static let shared: SchemaStore? = defaultDirectory.flatMap { try? load(directory: $0) }

    public static func load(directory: String) throws -> SchemaStore {
        let names = try FileManager.default.contentsOfDirectory(atPath: directory).filter { $0.hasSuffix(".schema.json") }.sorted()
        let entries: [Entry] = try names.map { n in
            let v = try JSONValue(data: Data(contentsOf: URL(fileURLWithPath: (directory as NSString).appendingPathComponent(n))))
            return Entry(name: String(n.dropLast(".schema.json".count)), files: v["x-oneroof-files"]?.array.compactMap(\.string) ?? [],
                         not: v["x-oneroof-not"]?.array.compactMap(\.string) ?? [], validator: SchemaValidator(v))
        }
        return SchemaStore(entries: entries, directory: directory)
    }

    public func entry(_ name: String) -> Entry? { entries.first { $0.name == name } }

    /// The schema for a project file (relative path), or nil when no schema describes it.
    public func schema(for rel: String) -> Entry? {
        lookups.lock.lock()
        if let hit = lookups.byPath[rel] { lookups.lock.unlock(); return hit.map { entries[$0] } }
        lookups.lock.unlock()
        let i = entries.firstIndex { e in e.files.contains { Self.glob($0, rel) } && !e.not.contains { Self.glob($0, rel) } }
        lookups.lock.lock(); lookups.byPath[rel] = .some(i); lookups.lock.unlock()
        return i.map { entries[$0] }
    }

    /// `*` matches inside one path segment; everything else matches itself.
    /// Trials T3g (LAB-2716): on UTF-8 bytes with the classic two-pointer wildcard match (no memo table, no Character
    /// arrays): `schema(for:)` runs for every file against every entry, and was 18 ms of the cross-place checks on
    /// Acme's 45 stories.
    public static func glob(_ pattern: String, _ path: String) -> Bool {
        if !pattern.contains("*") { return pattern == path }   // a literal pattern (most of them): no segment walk
        let slash = UInt8(ascii: "/")
        let ps = pattern.utf8.split(separator: slash, omittingEmptySubsequences: false)
        let xs = path.utf8.split(separator: slash, omittingEmptySubsequences: false)
        guard ps.count == xs.count else { return false }
        return zip(ps, xs).allSatisfy { segment(Array($0), Array($1)) }
    }

    static func segment(_ p: [UInt8], _ s: [UInt8]) -> Bool {
        let star = UInt8(ascii: "*")
        var i = 0, j = 0, lastStar = -1, mark = 0
        while j < s.count {
            if i < p.count && p[i] != star && p[i] == s[j] { i += 1; j += 1 }
            else if i < p.count && p[i] == star { lastStar = i; mark = j; i += 1 }
            else if lastStar >= 0 { i = lastStar + 1; mark += 1; j = mark }
            else { return false }
        }
        while i < p.count && p[i] == star { i += 1 }
        return i == p.count
    }
}
