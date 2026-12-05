import Foundation

// LAB-2540 · SCN-H0a · Scenarios, the system test (design reference § 22). A scenario is a story the whole system must
// get right: one request, what the people at its gates say, and what must be true afterwards. H0 models the outcome
// level; the path and budget levels, people and faults (H1) are kept as written and reported "not checkable yet",
// never as a pass. Every key this version does not know is kept verbatim and written back (`extra`), so a file from a
// newer One Roof opens, saves and runs without losing anything.
//
// File: `scenarios/<id>.yaml` in a system project (§ 22.5), the ProjectYAML subset. ScenarioCodec reads and writes it.

public typealias ScenarioID = String

/// How the model roles answer during a run (§ 22.4). H0 runs `mock` only.
public enum RunMode: String, Codable, Sendable, CaseIterable { case mock, mixed, real }

/// Where a scenario runs (§ 22.4). H0 runs on the emulator only.
public enum TargetKind: String, Codable, Sendable, CaseIterable { case emulator, staging, customer }

public struct Scenario: Equatable, Sendable, Identifiable {
    public var id: ScenarioID
    public var title: String?
    public var tags: [String]?
    /// The scenario this one starts from (§ 22.5.2). After `ScenarioCodec.resolve` the parent's keys are merged in.
    public var extends: ScenarioID?
    public var traces: Traces?
    public var request: ScenarioRequest?
    /// `PUT /control` overrides for this scenario only.
    public var controls: JSONValue?
    public var expect: Expectation
    public var modes: [RunMode]?
    public var safeOn: [TargetKind]?
    /// Keys H0 does not model yet (`people`, `faults`, …) and any key a newer One Roof wrote.
    public var extra: [String: JSONValue]
    /// Trials T0e: the `then:` probes as written (nil = the file has none). They are already compiled into `expect`.
    public var probes: [Probe]?
    /// Trials T0e: how the file was spelled (given / when / then), so the codec writes it back the same way.
    public var spelling: Spelling?

    /// A story written with `given:` / `when:` / `then:`.
    public struct Spelling: Equatable, Sendable {
        public var given = false
        /// `given:` was a list (the design's form) rather than one map.
        public var givenList = false
        public var when = false
        /// Keys under `when:` other than people, faults and controls (kept and written back).
        public var whenExtra: [String: JSONValue] = [:]
        /// The file's own `expect:` next to `then:` (nil = none), written back as it was.
        public var writtenExpect: JSONValue?
        public init(given: Bool = false, givenList: Bool = false, when: Bool = false, whenExtra: [String: JSONValue] = [:], writtenExpect: JSONValue? = nil) {
            self.given = given; self.givenList = givenList; self.when = when; self.whenExtra = whenExtra; self.writtenExpect = writtenExpect
        }
    }

    public init(id: ScenarioID, title: String? = nil, tags: [String]? = nil, extends: ScenarioID? = nil, traces: Traces? = nil,
                request: ScenarioRequest? = nil, controls: JSONValue? = nil, expect: Expectation = Expectation(),
                modes: [RunMode]? = nil, safeOn: [TargetKind]? = nil, extra: [String: JSONValue] = [:],
                probes: [Probe]? = nil, spelling: Spelling? = nil) {
        self.id = id; self.title = title; self.tags = tags; self.extends = extends; self.traces = traces; self.request = request
        self.controls = controls; self.expect = expect; self.modes = modes; self.safeOn = safeOn; self.extra = extra
        self.probes = probes; self.spelling = spelling
    }

    /// Runs in this mode (no `modes:` = every mode).
    public func allows(_ mode: RunMode) -> Bool { modes?.contains(mode) ?? true }
}

/// What a scenario proves: the use case, the intents, where it came from, the issue it closes.
public struct Traces: Equatable, Sendable {
    public var useCase: String?
    public var intents: [String]?
    public var source: ScenarioSource?
    public var issue: String?
    public var extra: [String: JSONValue]

    public init(useCase: String? = nil, intents: [String]? = nil, source: ScenarioSource? = nil, issue: String? = nil, extra: [String: JSONValue] = [:]) {
        self.useCase = useCase; self.intents = intents; self.source = source; self.issue = issue; self.extra = extra
    }
}

/// Where a scenario came from (§ 22.3): `{kind: sample, ref: data/requests/r01.json}`, `{kind: hand}`, …
public struct ScenarioSource: Equatable, Sendable {
    public var kind: String
    public var ref: String?
    public var extra: [String: JSONValue]

    public init(kind: String, ref: String? = nil, extra: [String: JSONValue] = [:]) { self.kind = kind; self.ref = ref; self.extra = extra }
}

/// The request a scenario sends: a sample from `data/requests/` by id (with optional overrides), or written inline.
public enum ScenarioRequest: Equatable, Sendable {
    /// `request: {sample: r01}`; any other key overrides the sample's own (e.g. a different `text`).
    case sample(String, overrides: [String: JSONValue])
    /// `request: {channel, sender, text, attachments}`.
    case inline(JSONValue)
}

/// What must be true afterwards (§ 22.3). H0 checks the outcome level; `path`, `budget` and anything else stay in
/// `extra` until H1 and are reported as not checkable yet.
public struct Expectation: Equatable, Sendable {
    public var outcome: OutcomeExpect?
    public var extra: [String: JSONValue]

    public init(outcome: OutcomeExpect? = nil, extra: [String: JSONValue] = [:]) { self.outcome = outcome; self.extra = extra }
}

/// Where the story ended.
public enum ScenarioEnd: String, Codable, Sendable, CaseIterable { case person, refusal, finish }

/// The outcome level: where it ended. Every field is optional; only what is written is checked (expectations are
/// loose by design, D48).
public struct OutcomeExpect: Equatable, Sendable {
    public var decision: String?
    public var intentsPresent: [String]?
    /// `.some(nil)` is `recipe: null` (must have no recipe); `nil` is "not said".
    public var recipe: String??
    public var ends: ScenarioEnd?
    /// The case state before the people answer.
    public var state: String?
    public var review: ReviewExpect?
    public var reasonContains: String?
    /// `after_people` (H1) and unknown keys.
    public var extra: [String: JSONValue]

    public init(decision: String? = nil, intentsPresent: [String]? = nil, recipe: String?? = nil, ends: ScenarioEnd? = nil, state: String? = nil,
                review: ReviewExpect? = nil, reasonContains: String? = nil, extra: [String: JSONValue] = [:]) {
        self.decision = decision; self.intentsPresent = intentsPresent; self.recipe = recipe; self.ends = ends; self.state = state
        self.review = review; self.reasonContains = reasonContains; self.extra = extra
    }
}

/// The review the case waits in: queue slug, reviewer id, escalated or not.
public struct ReviewExpect: Equatable, Sendable {
    public var queue: String?
    public var reviewer: String?
    public var escalated: Bool?
    public var extra: [String: JSONValue]

    public init(queue: String? = nil, reviewer: String? = nil, escalated: Bool? = nil, extra: [String: JSONValue] = [:]) {
        self.queue = queue; self.reviewer = reviewer; self.escalated = escalated; self.extra = extra
    }
}
