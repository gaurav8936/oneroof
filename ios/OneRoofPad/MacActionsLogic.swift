import Foundation

// ONR-98 review R1/R2 · the iPad's rules for actions the Mac's app takes, kept free of SwiftUI so Tests/run.sh can
// check them: a Work Start runs only the plan the owner previewed (same inputs, the Mac's fingerprint) under one
// operation id (a retry replays the first answer, never starts twice); the reviewer list never offers the lead; a
// late answer for another system or request is dropped.

struct MacPlanStep: Codable, Hashable, Identifiable {
    let id: String
    let title: String
    let kind: String
    let seat: String?
    let model: String?
    let reason: String?
    let mode: String?
    let after: [String]
}

struct MacAnswer: Codable {
    let ok: Bool
    let message: String?
    let queued: Bool?
    let session: String?
    let steps: [MacPlanStep]?
    let fingerprint: String?
    let replayed: Bool?
    /// R3: Check again found no record of the operation (never sent, or its answer was swept after a day).
    var unknown: Bool? = nil
    var text: String { message ?? (ok ? "Done." : "The Mac could not do that.") }
}

/// What the owner typed in + New › Work….
struct WorkDraft: Equatable, Codable {
    var objective = ""
    var doneWhen = ""
    var repo = "~/Projects"
    var budget = ""
    var body: [String: String] { ["objective": objective, "doneWhen": doneWhen, "repo": repo, "budget": budget] }
    var plannable: Bool { !objective.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// A plan the Mac returned for one exact draft. Start sends that draft (never the live fields), the Mac's fingerprint
/// and one operation id for this preview.
struct WorkPreview: Equatable {
    let draft: WorkDraft
    let steps: [MacPlanStep]
    let fingerprint: String
    let op: String

    init?(draft: WorkDraft, answer: MacAnswer, op: String = UUID().uuidString) {
        guard answer.ok, let steps = answer.steps, let fp = answer.fingerprint, !fp.isEmpty else { return nil }
        self.draft = draft; self.steps = steps; self.fingerprint = fp; self.op = op
    }

    init(pending p: PendingStart) {
        draft = p.draft; steps = p.steps; fingerprint = p.fingerprint; op = p.op
    }

    /// Still the plan on screen: the fields are exactly what was planned.
    func matches(_ current: WorkDraft) -> Bool { current == draft }

    var startable: Bool { !steps.isEmpty && !steps.contains { $0.seat == nil } }

    var startBody: [String: String] {
        var b = draft.body
        b["fingerprint"] = fingerprint
        b["op"] = op
        return b
    }
}

/// R3: a Start that was sent (or is being sent) and not answered yet, kept across the sheet closing (UserDefaults),
/// so a lost answer is reconciled with the same op and never becomes a second Start.
struct PendingStart: Codable, Equatable {
    let draft: WorkDraft
    let steps: [MacPlanStep]
    let fingerprint: String
    let op: String
    static let key = "work.pendingStart"

    init(_ p: WorkPreview) { draft = p.draft; steps = p.steps; fingerprint = p.fingerprint; op = p.op }

    func save(_ d: UserDefaults = .standard) { d.set(try? JSONEncoder().encode(self), forKey: Self.key) }
    static func load(_ d: UserDefaults = .standard) -> PendingStart? {
        d.data(forKey: key).flatMap { try? JSONDecoder().decode(PendingStart.self, from: $0) }
    }
    static func clear(_ d: UserDefaults = .standard) { d.removeObject(forKey: key) }
}

/// Where a Start stands: nothing yet, sent and waiting on the Mac (only "Check again", which never sends a Start),
/// answered (started or refused), or unknown to the Mac (nothing to reconcile: plan again).
enum WorkStartState: Equatable {
    case idle, pending, started, refused, unknown

    /// Plan is open again after a refusal or an unknown Start (R3: never while one is pending or started).
    static func canPlan(_ s: WorkStartState, busy: Bool) -> Bool { !busy && [.idle, .refused, .unknown].contains(s) }

    /// The Start button: only for an idle, current, startable preview.
    static func canStart(_ s: WorkStartState, preview: WorkPreview?, current: WorkDraft, busy: Bool) -> Bool {
        guard !busy, s == .idle, let p = preview else { return false }
        return p.matches(current) && p.startable
    }

    /// What an answer to Start means for the button.
    static func after(_ a: MacAnswer) -> WorkStartState {
        if a.unknown == true { return .unknown }
        if a.queued == true { return .pending }
        return a.ok ? .started : .refused
    }
}

enum MacReviewers {
    static let all = [("auto", "Auto · different family"), ("claude", "Claude"), ("codex", "Codex"), ("gemini", "Gemini"),
                      ("agy", "Antigravity"), ("kimi", "Kimi")]
    /// The reviewer choices for a lead: never the lead itself (an adversarial review of yourself).
    static func choices(lead: String) -> [(String, String)] { all.filter { $0.0 == "auto" || $0.0 != lead.lowercased() } }
    /// A picked reviewer that became the lead goes back to Auto.
    static func valid(_ picked: String, lead: String) -> String { picked.lowercased() == lead.lowercased() ? "auto" : picked }
}

/// An answer that belongs to one key (a system, a request): a late answer for another key is dropped, and sending
/// clears the old answer so a failure never shows the previous decision.
struct KeyedAnswer<T> {
    private(set) var key: String?
    private(set) var value: T?
    private(set) var token = 0

    /// Starts a request for `key`: the old answer goes; returns the token the answer must bring back.
    mutating func send(for key: String?) -> Int {
        self.key = key; value = nil; token += 1
        return token
    }

    /// Keeps `v` only when it answers the latest request for the same key.
    mutating func accept(_ v: T?, key: String?, token: Int) -> Bool {
        guard token == self.token, key == self.key else { return false }
        value = v
        return true
    }

    /// The key changed (another system): nothing old stays visible, and in-flight answers are dropped.
    mutating func reset(for key: String?) {
        if key != self.key { self.key = key; value = nil; token += 1 }
    }
}
