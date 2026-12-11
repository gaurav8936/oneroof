import Foundation

// LAB-2967 · Agent design 2 · Context preparation. Before a step runs, the orchestrator assembles its context pack:
//   instructions   the agent's instructions (pinned: part of the system's version)
//   files          the project files the agent names as context (the price list, the brand template): pre-fetched,
//                  pinned by content hash, re-read when the hash changes
//   staged         the upstream outputs the step reads, by reference to the run's staging (fetched on demand)
//   tools          the commands the role may call
// A pack's version is the hash of its items' hashes, so a step records exactly which pack it ran with; the stable part
// (instructions, files, tools) comes first so it can be a cached prompt prefix. Freshness: pinned items are valid
// while their hash holds; `run` items are "data now" (this run's values, never reused across runs); `ttl` items are
// re-read after their time.

public enum Freshness: Codable, Equatable, Sendable {
    /// Valid while the content hash holds (instructions, versioned files).
    case pinned
    /// This run's data: re-read every run ("data now").
    case run
    /// Re-read after so many seconds (a live list that changes on its own).
    case ttl(Double)

    public var label: String {
        switch self {
        case .pinned: return "pinned by hash"
        case .run: return "data now (this run)"
        case .ttl(let s): return "re-read after \(Int(s)) s"
        }
    }
}

public struct ContextItem: Codable, Equatable, Sendable {
    /// instructions · file · staged · tool
    public var kind: String
    public var name: String
    /// A project-relative path, a staging ref, or a command.
    public var source: String
    public var sha: String
    public var bytes: Int
    public var prefetch: Bool
    public var freshness: Freshness
    public init(kind: String, name: String, source: String, sha: String, bytes: Int, prefetch: Bool, freshness: Freshness) {
        self.kind = kind; self.name = name; self.source = source; self.sha = sha; self.bytes = bytes; self.prefetch = prefetch; self.freshness = freshness
    }
    public var tokens: Int { max(1, bytes / 4) }
}

public struct ContextPack: Codable, Equatable, Sendable {
    public var step: String
    public var version: String
    public var items: [ContextItem]
    public init(step: String, items: [ContextItem]) {
        self.step = step
        // Stable items first: the cacheable prefix.
        self.items = items.sorted { (Self.rank($0), $0.name) < (Self.rank($1), $1.name) }
        self.version = "pack:" + String(sha256Hex(Data(self.items.map { $0.kind + ":" + $0.name + ":" + $0.sha }.joined(separator: "\n").utf8)).prefix(12))
    }
    static func rank(_ i: ContextItem) -> Int { i.freshness == .pinned ? 0 : 1 }

    public var tokens: Int { items.map(\.tokens).reduce(0, +) }
    /// The pinned prefix a provider can cache between calls.
    public var cacheablePrefixTokens: Int { items.filter { $0.freshness == .pinned }.map(\.tokens).reduce(0, +) }
    /// The items whose content is passed by reference (staged), not pasted.
    public var byReference: [ContextItem] { items.filter { $0.kind == "staged" } }

    public var json: JSONValue {
        .object(["step": .string(step), "version": .string(version), "tokens_estimate": .number(Double(tokens)),
                 "cacheable_prefix_tokens": .number(Double(cacheablePrefixTokens)),
                 "items": .array(items.map { i in .object(["kind": .string(i.kind), "name": .string(i.name), "source": .string(i.source),
                                                           "sha": .string(i.sha), "bytes": .number(Double(i.bytes)),
                                                           "prefetch": .bool(i.prefetch), "freshness": .string(i.freshness.label)]) })])
    }
}

public enum ContextPacks {
    /// The pack for one step: its agent's instructions and context files, its tools, and the staged inputs it reads.
    /// `files` reads a project-relative file (nil when missing); `staged` gives a port's ref when the run has one.
    public static func build(contract: RoleContract, agent: JSONValue, files: (String) -> Data?, staged: (String) -> StagedRef?) -> ContextPack {
        var items: [ContextItem] = []
        if let ins = agent["instructions"]?.string, !ins.isEmpty {
            let d = Data(ins.utf8)
            items.append(ContextItem(kind: "instructions", name: "instructions", source: "agents/\(contract.agent).yaml",
                                     sha: String(sha256Hex(d).prefix(12)), bytes: d.count, prefetch: true, freshness: .pinned))
        }
        for c in agent["tools_context"]?.strings ?? [] where c.contains("/") || c.contains(".") {
            if let d = files(c) {
                items.append(ContextItem(kind: "file", name: (c as NSString).lastPathComponent, source: c,
                                         sha: String(sha256Hex(d).prefix(12)), bytes: d.count, prefetch: true, freshness: .pinned))
            }
        }
        for t in contract.tools where t.hasPrefix("tools/") {
            let d = files(t) ?? Data(t.utf8)
            items.append(ContextItem(kind: "tool", name: (t as NSString).lastPathComponent, source: t,
                                     sha: String(sha256Hex(d).prefix(12)), bytes: min(d.count, 400), prefetch: true, freshness: .pinned))
        }
        for p in contract.inputs {
            guard let r = staged(p.name) else { continue }
            items.append(ContextItem(kind: "staged", name: p.name, source: r.ref, sha: r.ref.replacingOccurrences(of: "ref:", with: ""),
                                     bytes: r.bytes, prefetch: false, freshness: .run))
        }
        return ContextPack(step: contract.id, items: items)
    }
}

/// Packs (and answers) kept between runs: a hit when the step's pack version and input hash match and every item is
/// still fresh.
public struct PackCache: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var step: String
        public var packVersion: String
        public var inputHash: String
        public var builtAt: Double
        public var answer: JSONValue
        /// The shortest ttl among the pack's items (nil: only pinned and run items).
        public var ttl: Double?
    }
    public var entries: [String: Entry] = [:]
    public init() {}

    static func key(_ step: String, _ pack: String, _ input: String) -> String { step + "|" + pack + "|" + input }

    public enum Lookup: Equatable, Sendable { case hit(JSONValue), miss, stale }

    public func lookup(step: String, packVersion: String, inputHash: String, now: Double) -> Lookup {
        guard let e = entries[Self.key(step, packVersion, inputHash)] else { return .miss }
        if let ttl = e.ttl, now - e.builtAt > ttl { return .stale }
        return .hit(e.answer)
    }

    public mutating func store(step: String, pack: ContextPack, inputHash: String, answer: JSONValue, now: Double) {
        let ttls = pack.items.compactMap { i -> Double? in if case .ttl(let s) = i.freshness { return s }; return nil }
        entries[Self.key(step, pack.version, inputHash)] = Entry(step: step, packVersion: pack.version, inputHash: inputHash, builtAt: now,
                                                                answer: answer, ttl: ttls.min())
    }

    public static func load(_ path: String) -> PackCache {
        guard let d = FileManager.default.contents(atPath: path), let c = try? JSONDecoder().decode(PackCache.self, from: d) else { return PackCache() }
        return c
    }
    public func save(_ path: String) {
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? JSONEncoder().encode(self).write(to: URL(fileURLWithPath: path))
    }
}
