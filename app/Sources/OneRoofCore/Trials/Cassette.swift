import Foundation

// LAB-2568 · Trials T7a · The cassette sink (design 08_trials § 6, D52). In mixed and real mode the slots a person
// chose answer for real, and every real answer goes to a per-run cassette: one file per stored run, next to the run in
// the app's support folder (`<trial-runs>/<project>/cassettes/<run>.json`), never into the project's
// `data/recordings/`, never into git. A run replays from its cassette: the same slots answer from it, nothing is
// called, and the normalised outcome comes out byte for byte the same.
//
// One cassette per (scenario, run index): a real-mode scenario runs 3 times and each run keeps its own answers, so an
// unsteady scenario can be replayed run by run.

/// The real answers one scenario run received, in order. Thread-safe: an engine records into it under its own lock,
/// and a parallel suite gives each scenario run its own cassette.
public final class TrialCassette: @unchecked Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var role: String
        /// The recording key of the input (`Recordings.key`, or the matcher's pair key).
        public var key: String
        /// sha256 of the payload sent (sorted keys), so a replay against a changed input is visible.
        public var inputHash: String
        public var output: JSONValue
        /// The slot's error when it failed (an error is replayed as the same error).
        public var error: String?
        /// The slot's kind (`command`, `local-file`, `hosted`, `stand-in`).
        public var slot: String
        /// The model it names (its pin, model id, file or executable).
        public var model: String?
        /// A labelled stand-in, not a real model.
        public var standIn: Bool
        /// What the answer cost (the slot's `costPerCallUSD`: a stand-in figure in this lane).
        public var costUSD: Double

        enum CodingKeys: String, CodingKey {
            case role, key, inputHash = "input_hash", output, error, slot, model, standIn = "stand_in", costUSD = "cost_usd"
        }

        public init(role: String, key: String, inputHash: String, output: JSONValue, error: String?, slot: String, model: String?, standIn: Bool, costUSD: Double) {
            self.role = role; self.key = key; self.inputHash = inputHash; self.output = output; self.error = error
            self.slot = slot; self.model = model; self.standIn = standIn; self.costUSD = costUSD
        }
    }

    public let scenario: ScenarioID
    /// 1-based run index (real mode runs each scenario 3 times).
    public let run: Int
    /// True: slots answer from `entries` and nothing runs. False: real answers are appended.
    public let replaying: Bool
    private var _entries: [Entry]
    private var used: [String: Int] = [:]
    private let lock = NSLock()

    public init(scenario: ScenarioID, run: Int = 1, entries: [Entry] = [], replaying: Bool = false) {
        self.scenario = scenario; self.run = run; self._entries = entries; self.replaying = replaying
    }

    public var entries: [Entry] { lock.lock(); defer { lock.unlock() }; return _entries }
    public var costUSD: Double { entries.reduce(0) { $0 + $1.costUSD } }
    public var calls: Int { entries.count }

    public func record(_ e: Entry) {
        lock.lock(); _entries.append(e); lock.unlock()
    }

    /// The next answer recorded for `role` and `key` (the same input asked twice gets its two answers in order).
    public func replay(role: String, key: String) -> Entry? {
        lock.lock(); defer { lock.unlock() }
        let k = role + "|" + key
        let n = used[k, default: 0]
        let matches = _entries.filter { $0.role == role && $0.key == key }
        guard n < matches.count else { return nil }
        used[k] = n + 1
        return matches[n]
    }

    /// A replaying copy of this cassette.
    public func replayer() -> TrialCassette { TrialCassette(scenario: scenario, run: run, entries: entries, replaying: true) }

    public var json: JSONValue {
        let enc = JSONEncoder()
        let list = entries.compactMap { (try? enc.encode($0)).flatMap { try? JSONValue(data: $0) } }
        return .object(["scenario": .string(scenario), "run": .number(Double(run)), "entries": .array(list)])
    }

    public convenience init?(json v: JSONValue, replaying: Bool = true) {
        guard let s = v["scenario"]?.string else { return nil }
        let dec = JSONDecoder()
        let list = (v["entries"]?.array ?? []).compactMap { e -> Entry? in
            guard let d = try? JSONSerialization.data(withJSONObject: e.any) else { return nil }
            return try? dec.decode(Entry.self, from: d)
        }
        self.init(scenario: s, run: Int(v["run"]?.double ?? 1), entries: list, replaying: replaying)
    }
}

/// Every cassette of one stored run: `<trial-runs>/<project>/cassettes/<run>.json`.
public struct CassetteBook: Sendable {
    public var cassettes: [TrialCassette]

    public init(_ cassettes: [TrialCassette] = []) { self.cassettes = cassettes }

    public func cassette(_ id: ScenarioID, run: Int = 1) -> TrialCassette? { cassettes.first { $0.scenario == id && $0.run == run } }
    public var costUSD: Double { cassettes.reduce(0) { $0 + $1.costUSD } }
    public var calls: Int { cassettes.reduce(0) { $0 + $1.calls } }
    public var standInCalls: Int { cassettes.reduce(0) { $0 + $1.entries.filter(\.standIn).count } }

    public static func folder(_ store: RunStore) -> String { (store.folder as NSString).appendingPathComponent("cassettes") }
    public static func path(_ store: RunStore, run: Int) -> String { (folder(store) as NSString).appendingPathComponent("\(run).json") }

    public var json: JSONValue {
        .object(["format": 1, "note": "real answers of one trial run (D52: never in data/recordings/)",
                 "cassettes": .array(cassettes.sorted { ($0.scenario, $0.run) < ($1.scenario, $1.run) }.map(\.json))])
    }

    /// Writes the book next to stored run `run`; returns its path.
    @discardableResult
    public func save(_ store: RunStore, run: Int) throws -> String {
        let p = Self.path(store, run: run)
        try FileManager.default.createDirectory(atPath: Self.folder(store), withIntermediateDirectories: true)
        let d = try JSONSerialization.data(withJSONObject: json.any, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try (d + Data("\n".utf8)).write(to: URL(fileURLWithPath: p), options: .atomic)
        return p
    }

    /// The book stored with run `run`, every cassette set to replay.
    public static func load(_ store: RunStore, run: Int) -> CassetteBook? {
        guard let d = FileManager.default.contents(atPath: path(store, run: run)), let v = try? JSONValue(data: d) else { return nil }
        return CassetteBook((v["cassettes"]?.array ?? []).compactMap { TrialCassette(json: $0, replaying: true) })
    }
}
