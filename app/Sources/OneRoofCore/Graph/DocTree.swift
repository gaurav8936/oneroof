import Foundation

// LAB-2478 · V2 F0 · The file as written: an ordered tree of a definition file (JSON syntax or the YAML subset) that
// keeps what `JSONValue` drops — key order, how each scalar was written (`0.0`, quoting), YAML comments and blank
// lines, and each single-line entry's original text — so the canvas can save a file back with only the lines it
// changed (design reference V2 § 13.3: stable key order, comments kept where the block still exists).
//
// Reading: JSON syntax by `DocJSON` below (an order-keeping reader; `JSONSerialization` loses key order), the YAML
// subset by `RecipeYAML` (the recipe parser, which builds this tree). Writing: JSON in the exporter's style
// (`json.dumps(indent=2, ensure_ascii=False)`, the Acme 2015 files), YAML in block style with flow maps and lists
// kept inline. `DocTree.merge` lays a freshly built tree over the original, keeping every node whose value did not
// change, so an unchanged file comes back byte for byte and a changed one differs only where it changed.

/// One value in a definition file.
public struct DocNode: Equatable, Sendable {
    public enum Value: Equatable, Sendable {
        case scalar(JSONValue)
        case list([DocNode])
        case map([DocEntry])
    }

    public var value: Value
    /// The scalar (or a YAML flow collection) exactly as written; nil for a value built in memory.
    public var raw: String?
    /// YAML: written inline as `{…}` / `[…]`.
    public var flow: Bool
    /// YAML list item: the whole-line comments and blank lines (as "") just above it.
    public var comments: [String]
    /// YAML list item: the `# …` after it on its line (a block item only; a one-line item keeps it in `line`).
    public var trailing: String?
    /// YAML list item: its line after `- `, as written (one-line items only).
    public var line: String?

    public init(_ value: Value, raw: String? = nil, flow: Bool = false, comments: [String] = [], trailing: String? = nil, line: String? = nil) {
        self.value = value; self.raw = raw; self.flow = flow; self.comments = comments; self.trailing = trailing; self.line = line
    }

    public static func scalar(_ v: JSONValue) -> DocNode { DocNode(.scalar(v)) }
    public static func string(_ s: String) -> DocNode { DocNode(.scalar(.string(s))) }
    public static func list(_ items: [DocNode], flow: Bool = false) -> DocNode { DocNode(.list(items), flow: flow) }
    public static func map(_ entries: [DocEntry], flow: Bool = false) -> DocNode { DocNode(.map(entries), flow: flow) }
    public static func strings(_ xs: [String], flow: Bool = true) -> DocNode { .list(xs.map { .string($0) }, flow: flow) }

    /// A JSON value as a fresh node (object keys sorted, so the result is the same on every run).
    public static func from(_ v: JSONValue, flow: Bool = false) -> DocNode {
        switch v {
        case .array(let a): return .list(a.map { from($0, flow: true) }, flow: flow || a.allSatisfy(\.isScalar))
        case .object(let o): return .map(o.keys.sorted().map { DocEntry($0, from(o[$0]!, flow: true)) }, flow: flow)
        default: return .scalar(v)
        }
    }

    /// The value without formatting (objects lose their order; a repeated key keeps its last value).
    public var json: JSONValue {
        switch value {
        case .scalar(let v): return v
        case .list(let a): return .array(a.map(\.json))
        case .map(let es):
            var o: [String: JSONValue] = [:]
            for e in es { o[e.key] = e.value.json }
            return .object(o)
        }
    }

    public var entries: [DocEntry] { if case .map(let es) = value { return es }; return [] }
    public var items: [DocNode] { if case .list(let a) = value { return a }; return [] }
    public var isMap: Bool { if case .map = value { return true }; return false }
    public var isList: Bool { if case .list = value { return true }; return false }
    public var scalarValue: JSONValue? { if case .scalar(let v) = value { return v }; return nil }

    public subscript(_ key: String) -> DocNode? { entries.last { $0.key == key }?.value }
}

/// One key of a map, with the comments above it and, for a one-line entry, the line as written.
public struct DocEntry: Equatable, Sendable {
    public var key: String
    public var value: DocNode
    public var comments: [String]
    /// The `# …` on a `key:` line whose value is a block below it.
    public var trailing: String?
    /// YAML: the whole line as written (`version: 3   # …`), for a one-line value.
    public var line: String?

    public init(_ key: String, _ value: DocNode, comments: [String] = [], trailing: String? = nil, line: String? = nil) {
        self.key = key; self.value = value; self.comments = comments; self.trailing = trailing; self.line = line
    }
}

extension JSONValue {
    var isScalar: Bool { switch self { case .array, .object: return false; default: return true } }
}

/// A whole definition file: the root value, its syntax and what sits around it.
public struct DocFile: Equatable, Sendable {
    public enum Syntax: Equatable, Sendable {
        /// JSON; `indent` nil = one line (`json.dumps` without indent).
        case json(indent: Int?)
        case yaml
    }
    public var root: DocNode
    public var syntax: Syntax
    /// Text after the last value (JSON), e.g. "\n".
    public var ending: String
    /// YAML: comment and blank lines after the last value.
    public var trailer: [String]

    public init(root: DocNode, syntax: Syntax, ending: String = "\n", trailer: [String] = []) {
        self.root = root; self.syntax = syntax; self.ending = ending; self.trailer = trailer
    }

    /// Reads JSON syntax (the file starts with `{` or `[`) or the YAML subset.
    public static func parse(_ text: String) throws -> DocFile {
        let t = text.drop { $0 == " " || $0 == "\n" || $0 == "\t" || $0 == "\r" }
        if t.hasPrefix("{") || t.hasPrefix("[") { return try DocJSON.parse(text) }
        return try RecipeYAML.parseDocument(text)
    }

    /// The file's text.
    public var text: String {
        switch syntax {
        case .json(let indent): return DocJSON.write(root, indent: indent) + ending
        case .yaml: return DocYAML.write(self)
        }
    }
}

// MARK: - Merge (keep what did not change)

public enum DocTree {
    /// Same value, ignoring formatting and object key order. Scalars compare by their text, so `true` and "true",
    /// `0.0` and `0` are the same value (the runtime reads every scalar as text).
    public static func equivalent(_ a: DocNode, _ b: DocNode) -> Bool { equivalent(a.json, b.json) }

    public static func equivalent(_ a: JSONValue, _ b: JSONValue) -> Bool {
        switch (a, b) {
        case (.array(let x), .array(let y)): return x.count == y.count && zip(x, y).allSatisfy { equivalent($0, $1) }
        case (.object(let x), .object(let y)):
            return Set(x.keys) == Set(y.keys) && x.allSatisfy { k, v in equivalent(v, y[k]!) }
        case (.null, .null): return true
        case (.null, _), (_, .null), (.array, _), (_, .array), (.object, _), (_, .object): return false
        default:
            if case .number(let m) = a, case .number(let n) = b { return m == n }
            return a.string == b.string
        }
    }

    /// The new tree laid over the old one: every node of `new` that is equivalent to its counterpart in `old` is taken
    /// from `old` (with its formatting and comments); map keys keep the old order, new keys go after them; list items
    /// are matched by identity (`id`, `from`→`to`, or the scalar) and follow the new order. Comments stay with a key or
    /// item that is still there.
    public static func merge(_ old: DocNode?, _ new: DocNode) -> DocNode {
        guard let old else { return new }
        if equivalent(old, new), sameOrder(old, new) { return old }
        switch (old.value, new.value) {
        case (.map(let oe), .map(let ne)):
            var out: [DocEntry] = []
            let newByKey = Dictionary(ne.map { ($0.key, $0) }, uniquingKeysWith: { _, b in b })
            for e in oe {
                guard let n = newByKey[e.key] else { continue }
                let v = merge(e.value, n.value)
                let kept = v == e.value
                out.append(DocEntry(e.key, v, comments: e.comments, trailing: e.trailing, line: kept ? e.line : nil))
            }
            let oldKeys = Set(oe.map(\.key))
            out += ne.filter { !oldKeys.contains($0.key) }
            return DocNode(.map(out), flow: old.flow, comments: old.comments, trailing: old.trailing)
        case (.list(let oi), .list(let ni)):
            var pool = Dictionary(grouping: oi.enumerated().map { (identity(of: oi, at: $0.offset), $0.element) }, by: \.0).mapValues { $0.map(\.1) }
            var out: [DocNode] = []
            for (n, item) in ni.enumerated() {
                let key = identity(of: ni, at: n)
                if var bucket = pool[key], !bucket.isEmpty {
                    let o = bucket.removeFirst(); pool[key] = bucket
                    var m = merge(o, item)
                    if m != o { m.comments = o.comments; m.trailing = o.trailing; m.line = nil }
                    out.append(m)
                } else {
                    out.append(item)
                }
            }
            return DocNode(.list(out), flow: old.flow, comments: old.comments, trailing: old.trailing)
        default:
            var n = new
            n.comments = old.comments; n.trailing = old.trailing
            if case .scalar = new.value { n.flow = false } else { n.flow = old.flow && new.flow }
            // A string that was written in double quotes stays in double quotes (when no escape but \" is needed).
            if case .scalar(.string(let s)) = new.value, old.raw?.hasPrefix("\"") == true,
               !s.unicodeScalars.contains(where: { $0.value < 0x20 || $0 == "\\" }) {
                n.raw = DocJSON.quote(s)
            }
            return n
        }
    }

    /// Map keys and list items in the same order (values already known to be equivalent).
    static func sameOrder(_ a: DocNode, _ b: DocNode) -> Bool {
        switch (a.value, b.value) {
        case (.map(let x), .map(let y)):
            let ys = y.map(\.key)
            return x.map(\.key) == ys && zip(x, y).allSatisfy { sameOrder($0.value, $1.value) }
        case (.list(let x), .list(let y)): return zip(x, y).allSatisfy { sameOrder($0, $1) }
        default: return true
        }
    }

    /// How a list item is recognised across edits: its `id` (stages, gates, transitions), `from`→`to`, a port's `name`, else its
    /// value; repeated identities are numbered in order.
    static func identity(of items: [DocNode], at i: Int) -> String {
        func base(_ n: DocNode) -> String {
            if n.isMap {
                if let id = n["id"]?.scalarValue?.string { return "id:" + id }
                if let f = n["from"]?.scalarValue?.string, let t = n["to"]?.scalarValue?.string { return "t:\(f)>\(t)" }
                if let r = n["role"]?.scalarValue?.string { return "role:" + r }
                if let p = n["name"]?.scalarValue?.string { return "name:" + p }
            }
            return "v:" + n.json.text
        }
        let b = base(items[i])
        let n = items[..<i].filter { base($0) == b }.count
        return n == 0 ? b : "\(b)#\(n + 1)"
    }
}

// MARK: - JSON syntax

enum DocJSON {
    struct Failure: Error, LocalizedError { let message: String; var errorDescription: String? { message } }

    /// Reads JSON keeping key order and each scalar's text.
    static func parse(_ text: String) throws -> DocFile {
        let s = Array(text.unicodeScalars)
        var i = 0
        func ws() { while i < s.count, s[i] == " " || s[i] == "\n" || s[i] == "\t" || s[i] == "\r" { i += 1 } }
        func fail(_ m: String) -> Failure { Failure(message: "JSON at character \(i): \(m)") }
        var indent: Int?
        func noteIndent(_ start: Int) {
            // The first value inside the root container, on its own line, sets the indent.
            guard indent == nil else { return }
            var j = start - 1, n = 0
            while j >= 0, s[j] == " " { n += 1; j -= 1 }
            indent = j >= 0 && s[j] == "\n" ? n : 0
        }
        func string() throws -> String {
            guard i < s.count, s[i] == "\"" else { throw fail("expected a string") }
            i += 1
            var out = String.UnicodeScalarView()
            while i < s.count, s[i] != "\"" {
                if s[i] == "\\" {
                    i += 1
                    guard i < s.count else { break }
                    switch s[i] {
                    case "n": out.append("\n"); case "t": out.append("\t"); case "r": out.append("\r")
                    case "b": out.append("\u{8}"); case "f": out.append("\u{c}")
                    case "u":
                        func hex() throws -> UInt32 {
                            guard i + 4 < s.count, let v = UInt32(String(String.UnicodeScalarView(s[(i + 1)...(i + 4)])), radix: 16) else { throw fail("bad \\u escape") }
                            i += 4; return v
                        }
                        var v = try hex()
                        if (0xD800..<0xDC00).contains(v), i + 2 < s.count, s[i + 1] == "\\", s[i + 2] == "u" {
                            i += 2; let lo = try hex(); v = 0x10000 + ((v - 0xD800) << 10) + (lo - 0xDC00)
                        }
                        out.append(Unicode.Scalar(v) ?? "\u{FFFD}")
                    default: out.append(s[i])
                    }
                } else { out.append(s[i]) }
                i += 1
            }
            guard i < s.count else { throw fail("string not closed") }
            i += 1
            return String(out)
        }
        func value(depth: Int) throws -> DocNode {
            ws()
            guard i < s.count else { throw fail("unexpected end") }
            let start = i
            switch s[i] {
            case "{":
                i += 1; var es: [DocEntry] = []
                ws()
                if i < s.count, s[i] == "}" { i += 1; return .map([]) }
                while true {
                    ws(); if depth == 0 { noteIndent(i) }
                    let k = try string(); ws()
                    guard i < s.count, s[i] == ":" else { throw fail("expected :") }
                    i += 1
                    es.append(DocEntry(k, try value(depth: depth + 1))); ws()
                    guard i < s.count else { throw fail("object not closed") }
                    if s[i] == "," { i += 1; continue }
                    if s[i] == "}" { i += 1; return .map(es) }
                    throw fail("expected , or }")
                }
            case "[":
                i += 1; var a: [DocNode] = []
                ws()
                if i < s.count, s[i] == "]" { i += 1; return .list([]) }
                while true {
                    ws(); if depth == 0 { noteIndent(i) }
                    a.append(try value(depth: depth + 1)); ws()
                    guard i < s.count else { throw fail("array not closed") }
                    if s[i] == "," { i += 1; continue }
                    if s[i] == "]" { i += 1; return .list(a) }
                    throw fail("expected , or ]")
                }
            case "\"":
                let v = try string()
                return DocNode(.scalar(.string(v)), raw: String(String.UnicodeScalarView(s[start..<i])))
            default:
                while i < s.count, !",]} \n\t\r".unicodeScalars.contains(s[i]) { i += 1 }
                let word = String(String.UnicodeScalarView(s[start..<i]))
                let v: JSONValue
                switch word {
                case "true": v = .bool(true)
                case "false": v = .bool(false)
                case "null": v = .null
                default:
                    guard let d = Double(word) else { throw fail("cannot read \(word)") }
                    v = .number(d)
                }
                return DocNode(.scalar(v), raw: word)
            }
        }
        let root = try value(depth: 0)
        let ending = String(String.UnicodeScalarView(s[i...]))
        guard ending.allSatisfy(\.isWhitespace) else { throw fail("text after the value") }
        return DocFile(root: root, syntax: .json(indent: indent == 0 ? nil : indent ?? 2), ending: ending)
    }

    /// `json.dumps(value, ensure_ascii=False, indent=indent)`, with scalars that were read keeping their text.
    static func write(_ n: DocNode, indent: Int?, level: Int = 0) -> String {
        switch n.value {
        case .scalar(let v): return n.raw ?? scalar(v)
        case .list(let a):
            if a.isEmpty { return "[]" }
            guard let w = indent else { return "[" + a.map { write($0, indent: nil) }.joined(separator: ", ") + "]" }
            let pad = String(repeating: " ", count: w * (level + 1))
            return "[\n" + a.map { pad + write($0, indent: w, level: level + 1) }.joined(separator: ",\n")
                + "\n" + String(repeating: " ", count: w * level) + "]"
        case .map(let es):
            if es.isEmpty { return "{}" }
            guard let w = indent else { return "{" + es.map { quote($0.key) + ": " + write($0.value, indent: nil) }.joined(separator: ", ") + "}" }
            let pad = String(repeating: " ", count: w * (level + 1))
            return "{\n" + es.map { pad + quote($0.key) + ": " + write($0.value, indent: w, level: level + 1) }.joined(separator: ",\n")
                + "\n" + String(repeating: " ", count: w * level) + "}"
        }
    }

    static func scalar(_ v: JSONValue) -> String {
        switch v {
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .number(let d): return number(d)
        case .string(let s): return quote(s)
        default: return "null"
        }
    }

    static func number(_ d: Double) -> String {
        if d == d.rounded(), abs(d) < 1e15 { return String(Int(d)) }
        return "\(d)"
    }

    /// Python's string escaping with `ensure_ascii=False`: quotes, backslashes and control characters only.
    static func quote(_ s: String) -> String {
        var out = "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{8}": out += "\\b"
            case "\u{c}": out += "\\f"
            default:
                if u.value < 0x20 { out += String(format: "\\u%04x", u.value) } else { out.unicodeScalars.append(u) }
            }
        }
        return out + "\""
    }
}

// MARK: - YAML syntax (the subset `RecipeYAML` reads)

enum DocYAML {
    static let step = 2

    static func write(_ f: DocFile) -> String {
        var lines: [String] = []
        switch f.root.value {
        case .map(let es): map(es, indent: 0, into: &lines)
        case .list(let a): list(a, indent: 0, into: &lines)
        case .scalar(let v): lines.append(scalar(v))
        }
        lines += f.trailer
        return lines.joined(separator: "\n") + (f.ending.isEmpty ? "" : "\n")
    }

    static func pad(_ n: Int) -> String { String(repeating: " ", count: n) }
    static func comment(_ c: String, _ indent: Int) -> String { c.isEmpty ? "" : pad(indent) + c }
    static func withTrailing(_ s: String, _ t: String?) -> String { t.map { s + "  " + $0 } ?? s }

    /// Map entries at `indent`; with `first`, the first entry's line starts with that prefix (a list item's `- `).
    static func map(_ es: [DocEntry], indent: Int, first: String? = nil, into lines: inout [String]) {
        for (n, e) in es.enumerated() {
            let lead = n == 0 && first != nil ? first! : pad(indent)
            if n > 0 || first == nil { lines += e.comments.map { comment($0, indent) } }
            if let l = e.line { lines.append(lead + l); continue }
            let key = keyText(e.key)
            switch e.value.value {
            case .scalar(let v): lines.append(withTrailing(lead + key + ": " + (e.value.raw ?? scalar(v)), e.trailing))
            case .map(let sub) where e.value.flow || sub.isEmpty:
                lines.append(withTrailing(lead + key + ": " + (e.value.raw ?? flow(e.value)), e.trailing))
            case .list(let sub) where e.value.flow || sub.isEmpty:
                lines.append(withTrailing(lead + key + ": " + (e.value.raw ?? flow(e.value)), e.trailing))
            case .map(let sub):
                lines.append(withTrailing(lead + key + ":", e.trailing))
                map(sub, indent: indent + step, into: &lines)
            case .list(let sub):
                lines.append(withTrailing(lead + key + ":", e.trailing))
                list(sub, indent: indent + step, into: &lines)
            }
        }
    }

    static func list(_ items: [DocNode], indent: Int, into lines: inout [String]) {
        for it in items {
            let dash = pad(indent) + "- "
            switch it.value {
            case .map(let es) where !it.flow && !es.isEmpty:
                lines += (es.first?.comments ?? []).map { comment($0, indent) }
                map(es, indent: indent + step, first: dash, into: &lines)
            case .list(let sub) where !it.flow && !sub.isEmpty:
                lines += it.comments.map { comment($0, indent) }
                lines.append(withTrailing(pad(indent) + "-", it.trailing))
                list(sub, indent: indent + step, into: &lines)
            default:
                lines += it.comments.map { comment($0, indent) }
                if let l = it.line { lines.append(dash + l); continue }
                let body: String
                if case .scalar(let v) = it.value { body = it.raw ?? scalar(v) } else { body = it.raw ?? flow(it) }
                lines.append(withTrailing(dash + body, it.trailing))
            }
        }
    }

    static func flow(_ n: DocNode) -> String {
        switch n.value {
        case .scalar(let v): return n.raw ?? scalar(v, inFlow: true)
        case .list(let a): return "[" + a.map(flow).joined(separator: ", ") + "]"
        case .map(let es): return "{" + es.map { keyText($0.key) + ": " + flow($0.value) }.joined(separator: ", ") + "}"
        }
    }

    static func keyText(_ k: String) -> String {
        k.isEmpty || k.contains(where: { ":#{}[],\"'".contains($0) }) || k.hasPrefix("-") ? "\"\(k)\"" : k
    }

    /// A scalar as the subset reads it back: plain when that gives the same value, else double-quoted.
    static func scalar(_ v: JSONValue, inFlow: Bool = false) -> String {
        switch v {
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .number(let d): return DocJSON.number(d)
        case .string(let s):
            let special = s.isEmpty || s != s.trimmingCharacters(in: .whitespaces) || s.contains(": ") || s.hasSuffix(":")
                || s.contains(" #") || s.contains("\n") || "-?:,[]{}#&*!|>'\"%@`".contains(s.first!)
                || (inFlow && s.contains(where: { ",[]{}".contains($0) }))
                || RecipeYAML.plain(s) != .string(s)
            return special ? "\"" + s.replacingOccurrences(of: "\"", with: "\\\"") + "\"" : s
        default: return "null"
        }
    }
}
