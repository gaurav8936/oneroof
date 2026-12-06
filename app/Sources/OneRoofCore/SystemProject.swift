import Foundation

// LAB-2495 · E1 · A system project: one agent system's design as a folder of readable files (design reference § 5.2).
// The emulator loads it; the Build places edit it. Every file is JSON or a small YAML subset (ProjectYAML below), read
// without a schema into JSONValue, so a missing field is nil and a project from an older One Roof still opens.
//
// Layout (all optional except system.yaml; a folder with none of these is not a project):
//   system.yaml                 id, name, version, customer, archetypes, data_classes, purpose, reference
//   intake/use_cases.json       {"use_cases": [{id, title, description, recipe, channels, data_class, restricted}]}
//   intake/intents.json         {"threshold", "intents": [{id, use_case, risk, restricted, decision (route|person|
//                               refuse), description, examples, keywords, rules: [{pattern, weight}], attachment_kinds}]}
//   intake/contract.json        the contract designer's own file (IntakeContract)
//   intake/restrictions.yaml    {rules: [{id, intents, decision, reason}], suppress: [{intent, when, below, unless_attachment}]}
//   intake/controls.defaults.yaml  the /control shape: kill_switch, use_cases, intent_threshold, restricted_threshold, …
//   intake/input_gate.yaml      {checks: [names], max_bytes, page_limit, injection: [{pattern, kind}]}
//   recipes/<id>.yaml           {id, use_case, pattern, roles: [{role, kind, agent, model, by}], finish_line, budget}
//   agents/<id>.yaml            the six parts + emulator: {mock, on_missing}
//   models.yaml                 {models: [{id, kind, cost_tier, serving, data_classes}]}
//   evals/sets/<set>.yaml       {id, kind (intents|dockets|documents), source, construction, must_pass: {metric: bar}}
//   evals/items/<set>.jsonl     items with answer keys
//   data/register/*.json        obligations, reviewers, projects, profile, rules (floors and document rules)
//   data/requests/*.json        sample requests: {id, channel, sender, text, attachments, expected}
//   data/dockets/<ref>/         v1.txt, v2.txt, meta.json (title, old_label, new_label, source_docket)
//   data/documents/<ref>.json   a document's metadata (doc_type, vendor); the fields come from recordings
//   data/recordings/<role>.jsonl  model answers (Recordings.swift)
//   data/MANIFEST.yaml          every file: hash, data class, source, licence
//   package/manifest.yaml       engines, pinned images, env names, exams that must pass, install

/// A YAML subset: block maps and lists by indentation, `- ` items (scalars or maps), inline `[a, b]` and `{a: b}`,
/// quoted and plain scalars, numbers, booleans, null, `#` comments and `|` / `>` block text. No anchors, tags or
/// multi-document files. A file that starts with `{` or `[` is read as JSON.
public enum ProjectYAML {
    public struct ParseError: Error, LocalizedError, Equatable {
        public var line: Int
        public var message: String
        public var errorDescription: String? { "line \(line): \(message)" }
    }

    public static func parse(_ text: String) throws -> JSONValue {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            return try JSONValue(data: Data(trimmed.utf8))
        }
        var lines: [(indent: Int, text: String, no: Int)] = []
        for (i, raw) in text.components(separatedBy: "\n").enumerated() {
            let noTab = raw.utf8.contains(9) ? raw.replacingOccurrences(of: "\t", with: "  ") : raw
            let content = stripComment(noTab)
            if content.trimmingCharacters(in: .whitespaces).isEmpty { lines.append((indent: -1, text: noTab, no: i + 1)); continue }
            if content.trimmingCharacters(in: .whitespaces) == "---" { continue }
            let indent = content.prefix { $0 == " " }.count
            lines.append((indent: indent, text: String(content.dropFirst(indent)).trimmingCharacters(in: .whitespaces), no: i + 1))
        }
        var p = Parser(lines: lines)
        p.skipBlank()
        guard p.i < p.lines.count else { return .null }
        return try p.block(indent: p.lines[p.i].indent)
    }

    /// Drop a `#` comment that is outside quotes and starts a word (`a#b` stays).
    /// Trials T3g (LAB-2716): read as UTF-8 bytes (quotes, `#` and the space are ASCII, so a cut there is a character
    /// boundary), and a line with no `#` is returned at once: the YAML reader spent most of a story file here.
    static func stripComment(_ s: String) -> String {
        let u = s.utf8
        let hash = UInt8(ascii: "#"), single = UInt8(ascii: "'"), double = UInt8(ascii: "\""), space = UInt8(ascii: " ")
        guard u.contains(hash) else { return s }
        var inS = false, inD = false
        var prev = space
        for (n, c) in u.enumerated() {
            if c == single && !inD { inS.toggle() }
            else if c == double && !inS { inD.toggle() }
            else if c == hash && !inS && !inD && (prev == space || n == 0) { return String(decoding: u.prefix(n), as: UTF8.self) }
            prev = c
        }
        return s
    }

    struct Parser {
        var lines: [(indent: Int, text: String, no: Int)]
        var i = 0

        mutating func skipBlank() { while i < lines.count && lines[i].indent < 0 { i += 1 } }

        mutating func block(indent: Int) throws -> JSONValue {
            skipBlank()
            guard i < lines.count else { return .null }
            return lines[i].text.hasPrefix("- ") || lines[i].text == "-" ? try list(indent: indent) : try map(indent: indent)
        }

        mutating func list(indent: Int) throws -> JSONValue {
            var out: [JSONValue] = []
            while true {
                skipBlank()
                guard i < lines.count, lines[i].indent == indent, lines[i].text.hasPrefix("-") else { break }
                let rest = String(lines[i].text.dropFirst()).trimmingCharacters(in: .whitespaces)
                let no = lines[i].no
                i += 1
                if rest.isEmpty {
                    skipBlank()
                    out.append(i < lines.count && lines[i].indent > indent ? try block(indent: lines[i].indent) : .null)
                } else if let (k, v) = keyValue(rest), !rest.hasPrefix("\""), !rest.hasPrefix("'"), !rest.hasPrefix("{"), !rest.hasPrefix("[") {
                    // "- key: value" opens a map whose further keys sit at the column after "- ".
                    var o: [String: JSONValue] = [:]
                    let inner = indent + 2
                    o[k] = try valueOrBlock(v, parent: indent, line: no, childIndent: inner)
                    while true {
                        skipBlank()
                        guard i < lines.count, lines[i].indent == inner, !lines[i].text.hasPrefix("- ") else { break }
                        guard let (k2, v2) = keyValue(lines[i].text) else { throw ParseError(line: lines[i].no, message: "expected key: value") }
                        let n2 = lines[i].no
                        i += 1
                        o[k2] = try valueOrBlock(v2, parent: inner, line: n2, childIndent: nil)
                    }
                    out.append(.object(o))
                } else {
                    out.append(try scalar(rest, line: no))
                }
            }
            return .array(out)
        }

        mutating func map(indent: Int) throws -> JSONValue {
            var o: [String: JSONValue] = [:]
            while true {
                skipBlank()
                guard i < lines.count, lines[i].indent == indent else {
                    if i < lines.count, lines[i].indent > indent { throw ParseError(line: lines[i].no, message: "unexpected indent") }
                    break
                }
                guard let (k, v) = keyValue(lines[i].text) else { throw ParseError(line: lines[i].no, message: "expected key: value") }
                let no = lines[i].no
                i += 1
                o[k] = try valueOrBlock(v, parent: indent, line: no, childIndent: nil)
            }
            return .object(o)
        }

        mutating func valueOrBlock(_ v: String, parent: Int, line: Int, childIndent: Int?) throws -> JSONValue {
            if v == "|" || v == ">" || v == "|-" || v == ">-" { return .string(blockText(parent: parent, fold: v.hasPrefix(">"))) }
            if !v.isEmpty { return try scalar(v, line: line) }
            skipBlank()
            // A list may sit at the same column as its key (`key:\n- a`), as YAML allows.
            if i < lines.count, lines[i].indent > parent || (lines[i].indent == parent && lines[i].text.hasPrefix("- ")) {
                return try block(indent: lines[i].indent)
            }
            return .null
        }

        mutating func blockText(parent: Int, fold: Bool) -> String {
            var parts: [String] = []
            var ind: Int?
            while i < lines.count {
                if lines[i].indent < 0 { parts.append(""); i += 1; continue }
                guard lines[i].indent > parent else { break }
                let raw = lines[i].text
                ind = ind ?? lines[i].indent
                parts.append(String(repeating: " ", count: max(0, lines[i].indent - (ind ?? 0))) + raw)
                i += 1
            }
            while parts.last == "" { parts.removeLast() }
            return fold ? parts.joined(separator: " ") : parts.joined(separator: "\n")
        }

        func keyValue(_ s: String) -> (String, String)? {
            var inS = false, inD = false, depth = 0
            let chars = Array(s)
            for (n, c) in chars.enumerated() {
                if c == "'" && !inD { inS.toggle() } else if c == "\"" && !inS { inD.toggle() }
                else if !inS && !inD && (c == "[" || c == "{") { depth += 1 }
                else if !inS && !inD && (c == "]" || c == "}") { depth -= 1 }
                else if c == ":" && !inS && !inD && depth == 0 && (n == chars.count - 1 || chars[n + 1] == " ") {
                    var k = String(chars[..<n]).trimmingCharacters(in: .whitespaces)
                    if (k.hasPrefix("\"") && k.hasSuffix("\"")) || (k.hasPrefix("'") && k.hasSuffix("'")), k.count >= 2 { k = String(k.dropFirst().dropLast()) }
                    return (k, String(chars[(n + 1)...]).trimmingCharacters(in: .whitespaces))
                }
            }
            return nil
        }

        func scalar(_ s: String, line: Int) throws -> JSONValue {
            if s.hasPrefix("[") || s.hasPrefix("{") { return try ProjectYAML.flow(s, line: line) }
            return ProjectYAML.plain(s)
        }
    }

    static func plain(_ s: String) -> JSONValue {
        let t = s.trimmingCharacters(in: .whitespaces)
        if t.count >= 2, t.hasPrefix("\""), t.hasSuffix("\"") {
            return (try? JSONValue(data: Data(t.utf8))) ?? .string(String(t.dropFirst().dropLast()))
        }
        if t.count >= 2, t.hasPrefix("'"), t.hasSuffix("'") { return .string(String(t.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")) }
        switch t {
        case "null", "~", "": return .null
        case "true", "True": return .bool(true)
        case "false", "False": return .bool(false)
        default: break
        }
        // Trials T3g: only a word that starts like a number goes to the regular expression (it was built for every scalar).
        if let f = t.utf8.first, f == UInt8(ascii: "-") || f == UInt8(ascii: ".") || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(f),
           t.range(of: #"^-?(\d+(\.\d*)?|\.\d+)([eE][-+]?\d+)?$"#, options: .regularExpression) != nil, let d = Double(t) { return .number(d) }
        return .string(t)
    }

    /// Inline `[a, b]` / `{k: v}`: JSON when it parses as JSON, else split on top-level commas.
    static func flow(_ s: String, line: Int) throws -> JSONValue {
        // Trials T3g: try JSON only when the text can be JSON (`{` then a quote or `}`; `[` then a JSON value or `]`). A
        // YAML flow such as `{intents: [a]}` fails JSON at once, but the thrown error cost more than the parse itself.
        if Self.mayBeJSON(s), let j = try? JSONValue(data: Data(s.utf8)) { return j }
        let open = s.first!, close: Character = open == "[" ? "]" : "}"
        guard s.last == close else { throw ParseError(line: line, message: "unclosed \(open)") }
        let inner = String(s.dropFirst().dropLast())
        var items: [String] = [], cur = "", depth = 0, inS = false, inD = false
        for c in inner {
            if c == "'" && !inD { inS.toggle() } else if c == "\"" && !inS { inD.toggle() }
            if !inS && !inD && (c == "[" || c == "{") { depth += 1 }
            if !inS && !inD && (c == "]" || c == "}") { depth -= 1 }
            if c == "," && depth == 0 && !inS && !inD { items.append(cur); cur = ""; continue }
            cur.append(c)
        }
        if !cur.trimmingCharacters(in: .whitespaces).isEmpty { items.append(cur) }
        let parser = Parser(lines: [])
        if open == "[" {
            return .array(try items.map { let t = $0.trimmingCharacters(in: .whitespaces); return t.hasPrefix("[") || t.hasPrefix("{") ? try flow(t, line: line) : plain(t) })
        }
        var o: [String: JSONValue] = [:]
        for it in items {
            guard let (k, v) = parser.keyValue(it.trimmingCharacters(in: .whitespaces)) else { throw ParseError(line: line, message: "expected key: value in {…}") }
            o[k] = v.hasPrefix("[") || v.hasPrefix("{") ? try flow(v, line: line) : plain(v)
        }
        return .object(o)
    }

    /// Whether `s` (which starts with `{` or `[`) can be JSON at all, judged by its first character after the bracket.
    static func mayBeJSON(_ s: String) -> Bool {
        var it = s.utf8.makeIterator()
        guard let open = it.next() else { return false }
        var next: UInt8?
        while let c = it.next() { if c != UInt8(ascii: " ") && c != 9 && c != 10 && c != 13 { next = c; break } }
        guard let n = next else { return false }
        if open == UInt8(ascii: "{") { return n == UInt8(ascii: "\"") || n == UInt8(ascii: "}") }
        return n == UInt8(ascii: "\"") || n == UInt8(ascii: "]") || n == UInt8(ascii: "[") || n == UInt8(ascii: "{") || n == UInt8(ascii: "-")
            || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(n) || n == UInt8(ascii: "t") || n == UInt8(ascii: "f") || n == UInt8(ascii: "n")
    }

    /// Write a value as YAML (block style; strings quoted when they need it). Used for files the studio writes.
    public static func dump(_ v: JSONValue, indent: Int = 0) -> String {
        let pad = String(repeating: " ", count: indent)
        switch v {
        case .object(let o):
            if o.isEmpty { return pad + "{}\n" }
            return o.keys.sorted().map { k in
                let val = o[k]!
                switch val {
                case .object(let m) where !m.isEmpty: return pad + key(k) + ":\n" + dump(val, indent: indent + 2)
                case .array(let a) where !a.isEmpty: return pad + key(k) + ":\n" + dump(val, indent: indent)
                default: return pad + key(k) + ": " + inline(val) + "\n"
                }
            }.joined()
        case .array(let a):
            if a.isEmpty { return pad + "[]\n" }
            return a.map { item in
                switch item {
                case .object(let m) where !m.isEmpty:
                    let body = dump(item, indent: indent + 2)
                    return pad + "- " + String(body.dropFirst(indent + 2))
                case .array(let l) where !l.isEmpty: return pad + "- " + inline(item) + "\n"
                default: return pad + "- " + inline(item) + "\n"
                }
            }.joined()
        default: return pad + inline(v) + "\n"
        }
    }

    static func key(_ k: String) -> String { k.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" || $0 == "." } && !k.isEmpty ? k : quoted(k) }

    static func inline(_ v: JSONValue) -> String {
        switch v {
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .number(let n): return n == n.rounded() && abs(n) < 1e15 ? String(Int(n)) : String(n)
        case .string(let s):
            let special = s.isEmpty || s.contains(": ") || s.contains(" #") || s.hasPrefix("-") || s.hasPrefix("[") || s.hasPrefix("{")
                || s.hasPrefix("\"") || s.hasPrefix("'") || s.contains("\n") || ["true", "false", "null", "True", "False", "~"].contains(s) || Double(s) != nil
                || s.hasSuffix(":") || s.hasPrefix(" ") || s.hasSuffix(" ") || s.hasPrefix("|") || s.hasPrefix(">") || s.hasPrefix("&") || s.hasPrefix("*") || s.hasPrefix("!")
            return special ? quoted(s) : s
        case .array(let a): return "[" + a.map(inline).joined(separator: ", ") + "]"
        case .object(let o): return "{" + o.keys.sorted().map { key($0) + ": " + inline(o[$0]!) }.joined(separator: ", ") + "}"
        }
    }

    static func quoted(_ s: String) -> String {
        let d = (try? JSONSerialization.data(withJSONObject: [s], options: [.fragmentsAllowed])).flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
        return String(d.dropFirst().dropLast())
    }
}

/// One agent system's design, loaded from its folder.
public struct SystemProject: Sendable {
    public var root: String
    /// system.yaml
    public var system: JSONValue
    /// Every readable file under the folder, relative path → parsed value (JSON, YAML or JSON lines as an array).
    public var files: [String: JSONValue]
    /// Files that would not parse, relative path → the error.
    public var problems: [String: String]
    /// Opened from inside the app bundle (a reference): never written to.
    public var readOnly: Bool

    public var id: String { system["id"]?.string ?? (root as NSString).lastPathComponent }
    public var name: String { system["name"]?.string ?? id }
    public var version: String { system["version"]?.string ?? system["version"]?.double.map { String($0) } ?? "0" }
    public var reference: String? { system["reference"]?.string }

    public enum LoadError: Error, LocalizedError, Equatable {
        case notAProject(String)
        public var errorDescription: String? {
            switch self { case .notAProject(let p): return "\(p) has no system.yaml: not a system project" }
        }
    }

    public init(root: String, system: JSONValue, files: [String: JSONValue], problems: [String: String] = [:], readOnly: Bool = false) {
        self.root = root; self.system = system; self.files = files; self.problems = problems; self.readOnly = readOnly
    }

    /// Read every .json, .jsonl, .yaml/.yml file under `root` (other files, such as .txt dockets, are read on demand).
    public static func load(_ root: String, readOnly: Bool = false) throws -> SystemProject {
        let fm = FileManager.default
        let sys = ["system.yaml", "system.yml", "system.json"].map { (root as NSString).appendingPathComponent($0) }.first { fm.fileExists(atPath: $0) }
        guard let sysPath = sys else { throw LoadError.notAProject(root) }
        var files: [String: JSONValue] = [:], problems: [String: String] = [:]
        let base = URL(fileURLWithPath: root).standardizedFileURL.resolvingSymlinksInPath()
        if let e = fm.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
            for case let u as URL in e {
                let rel = String(u.standardizedFileURL.resolvingSymlinksInPath().path.dropFirst(base.path.count + 1))
                if rel.hasPrefix("emulator-state/") || rel.hasPrefix(".") { continue }
                let ext = u.pathExtension.lowercased()
                guard ["json", "jsonl", "yaml", "yml"].contains(ext), let d = try? Data(contentsOf: u) else { continue }
                do {
                    files[rel] = try parseFile(d, ext: ext)
                } catch {
                    problems[rel] = (error as? LocalizedError)?.errorDescription ?? "\(error)"
                }
            }
        }
        let sysRel = (sysPath as NSString).lastPathComponent
        return SystemProject(root: root, system: files[sysRel] ?? .object([:]), files: files, problems: problems, readOnly: readOnly)
    }

    static func parseFile(_ d: Data, ext: String) throws -> JSONValue {
        let text = String(decoding: d, as: UTF8.self)
        switch ext {
        case "json": return try JSONValue(data: d)
        case "jsonl": return .array(try text.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map { try JSONValue(data: Data($0.utf8)) })
        default: return try ProjectYAML.parse(text)
        }
    }

    // MARK: Reading parts

    public func file(_ rel: String) -> JSONValue? { files[rel] }

    /// A file by name with any of the usual extensions (`intake/restrictions` → .yaml, .yml or .json).
    public func any(_ stem: String) -> JSONValue? {
        for e in ["yaml", "yml", "json", "jsonl"] { if let v = files["\(stem).\(e)"] { return v } }
        return nil
    }

    /// Files in a folder, relative path → value, sorted by path.
    public func folder(_ dir: String) -> [(path: String, value: JSONValue)] {
        let pre = dir.hasSuffix("/") ? dir : dir + "/"
        return files.filter { $0.key.hasPrefix(pre) && !$0.key.dropFirst(pre.count).contains("/") }.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    /// Raw text of a non-JSON file (a docket version, a procedure).
    public func text(_ rel: String) -> String? {
        try? String(contentsOfFile: (root as NSString).appendingPathComponent(rel), encoding: .utf8)
    }

    public var useCases: [JSONValue] { files["intake/use_cases.json"]?["use_cases"]?.array ?? files["intake/use_cases.json"]?.array ?? [] }
    public var intentsFile: JSONValue { files["intake/intents.json"] ?? .object([:]) }
    public var intents: [JSONValue] { intentsFile["intents"]?.array ?? intentsFile.array ?? [] }
    public var restrictions: JSONValue { any("intake/restrictions") ?? .object([:]) }
    public var controlDefaults: JSONValue { any("intake/controls.defaults") ?? .object([:]) }
    public var inputGate: JSONValue { any("intake/input_gate") ?? .object([:]) }
    /// Recipes, each with an `id` (from `id`, `recipe` or the file name).
    public var recipes: [JSONValue] {
        folder("recipes").map { r in r.value["id"] == nil ? r.value.merging(["id": r.value["recipe"] ?? .string(Self.stem(r.path))]) : r.value }
    }

    /// A recipe's roles in the order they run: its `stages` (recipe v2, roles as a map) or its `roles` list.
    public static func orderedRoles(_ recipe: JSONValue) -> [(name: String, def: JSONValue)] {
        if case .object(let map)? = recipe["roles"] {
            var out: [(String, JSONValue)] = []
            for s in recipe["stages"]?.array ?? [] {
                guard let role = s["role"]?.string ?? s["id"]?.string, let d = map[role], !out.contains(where: { $0.0 == role }) else { continue }
                out.append((role, d.merging(["role": .string(role)])))
            }
            for k in map.keys.sorted() where !out.contains(where: { $0.0 == k }) { out.append((k, map[k]!.merging(["role": .string(k)]))) }
            return out
        }
        return (recipe["roles"]?.array ?? []).map { ($0["role"]?.string ?? $0["id"]?.string ?? "?", $0) }
    }
    public var agents: [JSONValue] { folder("agents").map { r in r.value["id"] == nil ? r.value.merging(["id": .string(Self.stem(r.path))]) : r.value } }
    public var models: [JSONValue] { any("models")?["models"]?.array ?? any("models")?.array ?? [] }
    public var manifest: JSONValue { any("package/manifest") ?? .object([:]) }
    public var requests: [JSONValue] { folder("data/requests").flatMap { r -> [JSONValue] in if case .array(let a) = r.value { return a }; return [r.value] } }

    /// Golden sets: each `evals/sets/<set>` with its items from `evals/items/<set>.jsonl`.
    public var evalSets: [(definition: JSONValue, items: [JSONValue])] {
        folder("evals/sets").map { r in
            let id = r.value["id"]?.string ?? Self.stem(r.path)
            let def = r.value["id"] == nil ? r.value.merging(["id": .string(id)]) : r.value
            return (def, files["evals/items/\(id).jsonl"]?.array ?? files["evals/items/\(id).json"]?.array ?? [])
        }
    }

    /// The register: obligations, reviewers, projects, profile, rules (by file stem).
    public func register(_ name: String) -> JSONValue? {
        let v = files["data/register/\(name).json"] ?? any("data/register/\(name)")
        return v?[name] ?? v
    }

    public static func stem(_ path: String) -> String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }
}

extension JSONValue {
    /// The elements when this is an array, else nil (`array` is [] for anything that is not one).
    public var arrayValue: [JSONValue]? { if case .array(let a) = self { return a }; return nil }

    /// This object with extra keys (existing keys win).
    public func merging(_ extra: [String: JSONValue]) -> JSONValue {
        guard case .object(var o) = self else { return self }
        for (k, v) in extra where o[k] == nil { o[k] = v }
        return .object(o)
    }

    /// This object with keys set (overwriting).
    public func setting(_ values: [String: JSONValue]) -> JSONValue {
        guard case .object(var o) = self else { return self }
        for (k, v) in values { o[k] = v }
        return .object(o)
    }

    /// Strings in an array (or a single string as one).
    public var strings: [String] { if case .string(let s) = self { return [s] }; return array.compactMap(\.string) }
}

/// Literals for building answers in code (`["status": "ok", "count": 3]`).
extension JSONValue: ExpressibleByStringLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(integerLiteral value: Int) { self = .number(Double(value)) }
    public init(floatLiteral value: Double) { self = .number(value) }
}
