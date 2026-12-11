import Foundation

/// LAB-2957 · the learnings ledger: what agents and loops learned each day, deduplicated across days with a count of
/// the days each one came up, kept in `<flashback>/learnings.json` on this Mac.
///
/// Three kinds: **agent** (a gotcha written, a memory note from a correction), **loop** (a loop run that failed, in its
/// own words), and **proposal** (a rule broken on two or more days: a hook or check that would have caught it). A
/// proposal is only ever shown to the owner; nothing here writes a rule.
public enum FlashbackLearnings {
    public enum Kind: String, Codable, Sendable { case agent, loop, proposal }

    public struct Entry: Codable, Equatable, Sendable {
        public var key: String
        public var kind: Kind
        public var title: String
        public var detail: String
        public var firstSeen: Date
        public var lastSeen: Date
        /// The local days (yyyy-MM-dd) it came up on.
        public var days: [String]
        public var sources: [Flashback.Source]
        public init(key: String, kind: Kind, title: String, detail: String = "", firstSeen: Date, lastSeen: Date, days: [String], sources: [Flashback.Source]) {
            self.key = key; self.kind = kind; self.title = title; self.detail = detail; self.firstSeen = firstSeen; self.lastSeen = lastSeen
            self.days = days; self.sources = sources
        }
    }

    public struct Ledger: Codable, Equatable, Sendable {
        public var version = 1
        public var entries: [String: Entry] = [:]
        public init() {}

        /// Add today's sightings: a known key gains the day (once per day) and the new sources; a new key is added.
        public mutating func record(_ seen: [Entry]) {
            for e in seen {
                if var old = entries[e.key] {
                    for d in e.days where !old.days.contains(d) { old.days.append(d) }
                    old.days.sort()
                    if e.lastSeen >= old.lastSeen { old.title = e.title; old.detail = e.detail }   // the newest wording
                    old.lastSeen = max(old.lastSeen, e.lastSeen)
                    old.firstSeen = min(old.firstSeen, e.firstSeen)
                    for s in e.sources where !old.sources.contains(s) { old.sources.append(s) }
                    if old.sources.count > 20 { old.sources = Array(old.sources.suffix(20)) }
                    entries[e.key] = old
                } else {
                    entries[e.key] = e
                }
            }
        }

        /// Entries that came up on two days or more, most days first, newest first on a tie.
        public func recurring(limit: Int = 10) -> [Entry] {
            entries.values.filter { $0.days.count > 1 }
                .sorted { $0.days.count != $1.days.count ? $0.days.count > $1.days.count : $0.lastSeen > $1.lastSeen }
                .prefix(limit).map { $0 }
        }
    }

    public static func path(root: String = Flashback.root) -> String { root + "/learnings.json" }

    public static func load(root: String = Flashback.root) -> Ledger {
        FileManager.default.contents(atPath: path(root: root)).flatMap { try? Flashback.decoder().decode(Ledger.self, from: $0) } ?? Ledger()
    }

    public static func save(_ l: Ledger, root: String = Flashback.root) throws {
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        try Flashback.encoder().encode(l).write(to: URL(fileURLWithPath: path(root: root)), options: .atomic)
    }

    // MARK: Keys (dedupe)

    static let stop: Set<String> = ["a", "an", "the", "and", "or", "of", "to", "in", "on", "for", "is", "it", "its", "be", "by", "with",
                                    "when", "while", "that", "this", "from", "at", "as", "not", "no", "never", "md"]

    /// The same lesson written twice (another day, another file name, other word order) gets the same key: its
    /// significant words, lowercased, singular-ish, sorted, at most eight.
    public static func key(_ kind: Kind, _ title: String) -> String {
        let words = title.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
            .filter { $0.count > 1 && !stop.contains($0) && !($0.allSatisfy(\.isNumber) && $0.count == 8) }
            .map { $0.count > 4 && $0.hasSuffix("s") ? String($0.dropLast()) : $0 }
        return kind.rawValue + ":" + Array(Set(words)).sorted().prefix(8).joined(separator: "-")
    }

    // MARK: Reading the day's sources

    /// A gotcha file (`YYYYMMDD_<symptom>.md`): its first heading, else the file name in words.
    public static func gotcha(path: String, text: String, at: Date, day: String) -> Entry {
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let title = heading(text) ?? words(fromSlug: name)
        let body = firstParagraph(text)
        return Entry(key: key(.agent, title), kind: .agent, title: "Gotcha: " + title, detail: body, firstSeen: at, lastSeen: at,
                     days: [day], sources: [Flashback.Source(.gotcha, ref: (path as NSString).lastPathComponent, label: "gotcha", path: path)])
    }

    /// A memory note (`feedback_*.md`, front matter `description:`): a correction the owner made, kept for next time.
    public static func memory(path: String, text: String, at: Date, day: String) -> Entry {
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let desc = frontMatter(text)["description"] ?? frontMatter(text)["name"]
        let title = desc.map { Flashback.oneLine($0, 140) } ?? heading(text) ?? words(fromSlug: name.replacingOccurrences(of: "feedback_", with: ""))
        return Entry(key: key(.agent, words(fromSlug: name.replacingOccurrences(of: "feedback_", with: ""))), kind: .agent, title: "Correction: " + title,
                     detail: "", firstSeen: at, lastSeen: at, days: [day],
                     sources: [Flashback.Source(.memory, ref: (path as NSString).lastPathComponent, label: "memory", path: path)])
    }

    /// A failed loop run: the loop and the reason (numbers and ids dropped from the key, so the same failure on two
    /// nights is one entry).
    public static func loopRun(_ r: Flashback.LoopRunFact, day: String) -> Entry {
        let reason = Flashback.oneLine(r.summary.isEmpty ? r.result : r.summary, 140)
        let k = key(.loop, r.loop + " " + reason.replacingOccurrences(of: #"[0-9a-f]{6,}|\d+"#, with: " ", options: .regularExpression))
        return Entry(key: k, kind: .loop, title: "\(r.title): \(reason)", detail: "", firstSeen: r.at, lastSeen: r.at, days: [day],
                     sources: [Flashback.Source(.loopRun, ref: r.id, label: r.loop, path: r.journal)])
    }

    /// A drift rule broken today becomes a proposal sighting; on its second day it shows under Getting better at.
    public static func proposal(_ f: FlashbackDrift.Finding, day: String) -> Entry {
        let at = f.at ?? Date()
        return Entry(key: "proposal:" + f.rule, kind: .proposal, title: "Catch \"\(f.rule)\" before it lands",
                     detail: "Proposal: a hook or check for this rule. Last time: " + f.text + ". " + f.fix,
                     firstSeen: at, lastSeen: at, days: [day], sources: f.sources)
    }

    static func heading(_ text: String) -> String? {
        for l in text.split(separator: "\n").prefix(40) {
            let t = l.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("# ") { return String(t.dropFirst(2)).trimmingCharacters(in: .whitespaces) }
        }
        return nil
    }

    static func firstParagraph(_ text: String) -> String {
        var inFront = false
        for (n, l) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let t = l.trimmingCharacters(in: .whitespaces)
            if n == 0 && t == "---" { inFront = true; continue }
            if inFront { if t == "---" { inFront = false }; continue }
            if t.isEmpty || t.hasPrefix("#") || t.hasPrefix(">") || t.hasPrefix("|") || t.hasPrefix("```") { continue }
            // "**Found:** 2026-… · **Scope:** …" is the note's metadata line, not what it says.
            if t.hasPrefix("**"), t.prefix(24).contains(":**") { continue }
            return Flashback.oneLine(t.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: ""), 220)
        }
        return ""
    }

    static func frontMatter(_ text: String) -> [String: String] {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else { return [:] }
        var out: [String: String] = [:]
        for l in lines.dropFirst() {
            if l.trimmingCharacters(in: .whitespaces) == "---" { break }
            guard let c = l.firstIndex(of: ":") else { continue }
            out[String(l[..<c]).trimmingCharacters(in: .whitespaces)] = String(l[l.index(after: c)...]).trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        }
        return out
    }

    /// "20261210_deleting_anaconda_breaks_x" → "Deleting anaconda breaks x".
    public static func words(fromSlug s: String) -> String {
        var parts = s.split(whereSeparator: { $0 == "_" || $0 == "-" }).map(String.init)
        if let f = parts.first, f.count == 8, f.allSatisfy(\.isNumber) { parts.removeFirst() }
        let joined = parts.joined(separator: " ")
        return joined.prefix(1).uppercased() + joined.dropFirst()
    }
}
