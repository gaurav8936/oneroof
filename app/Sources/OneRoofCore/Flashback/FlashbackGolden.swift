import Foundation

/// LAB-2959 · judging a digest by checks, not vibes. A golden day is a fixed set of facts (synthetic, never the
/// owner's data) and the facts its digest must state. The check measures:
/// - **recall**: each expected fact appears in its section (a case-insensitive phrase match);
/// - **no invented lines**: every line cites at least one source, and every source it cites is one of the day's facts;
/// - **forbidden claims**: phrases that must not appear (e.g. a drift that did not happen);
/// - **cost and time**: the run's model spend is within its cap.
public enum FlashbackGolden {
    public struct Fact: Equatable, Sendable {
        public var section: Flashback.Section
        public var phrase: String
        public init(_ section: Flashback.Section, _ phrase: String) { self.section = section; self.phrase = phrase }
    }

    public struct Expectation: Sendable {
        public var name: String
        public var facts: [Fact]
        public var forbidden: [Fact]
        /// The least recall that passes (1.0 = every fact).
        public var minRecall: Double
        public init(name: String, facts: [Fact], forbidden: [Fact] = [], minRecall: Double = 1.0) {
            self.name = name; self.facts = facts; self.forbidden = forbidden; self.minRecall = minRecall
        }
    }

    public struct Report: Equatable, Sendable {
        public var name: String
        public var recall: Double
        public var missing: [String]
        public var unsourced: [String]       // line ids with no source
        public var unresolved: [String]      // "line id → source key" that is not a fact of the day
        public var forbiddenFound: [String]
        public var withinCap: Bool
        public var passed: Bool { recall >= minRecall - 1e-9 && unsourced.isEmpty && unresolved.isEmpty && forbiddenFound.isEmpty && withinCap }
        var minRecall: Double
        public var summary: String {
            var s: String = "\(name): recall \(Int((recall * 100).rounded()))%"
            if !missing.isEmpty { s += ", missing " + missing.joined(separator: "; ") }
            if !unsourced.isEmpty { s += ", \(unsourced.count) unsourced" }
            if !unresolved.isEmpty { s += ", \(unresolved.count) unresolved" }
            if !forbiddenFound.isEmpty { s += ", invented: " + forbiddenFound.joined(separator: "; ") }
            if !withinCap { s += ", over the cost cap" }
            s += passed ? " · PASS" : " · FAIL"
            return s
        }
    }

    static func text(_ i: Flashback.Item) -> String { (i.text + "\n" + i.detail + "\n" + (i.agent ?? "") + "\n" + (i.rule ?? "")).lowercased() }

    public static func check(_ d: Flashback.Digest, inputs: Flashback.Inputs, expect e: Expectation) -> Report {
        func found(_ f: Fact) -> Bool { d.items(f.section).contains { text($0).contains(f.phrase.lowercased()) } }
        let hit = e.facts.filter(found)
        let known = inputs.knownSources
        var unresolved: [String] = []
        for i in d.items { for s in i.sources where !known.contains(s.key) { unresolved.append(i.id + " → " + s.key) } }
        return Report(name: e.name, recall: e.facts.isEmpty ? 1 : Double(hit.count) / Double(e.facts.count),
                      missing: e.facts.filter { !found($0) }.map { "\($0.section.rawValue): \($0.phrase)" },
                      unsourced: d.items.filter { $0.sources.isEmpty }.map(\.id), unresolved: unresolved,
                      forbiddenFound: e.forbidden.filter(found).map { "\($0.section.rawValue): \($0.phrase)" },
                      withinCap: d.model.spentUSD <= d.model.capUSD + 1e-9, minRecall: e.minRecall)
    }
}
