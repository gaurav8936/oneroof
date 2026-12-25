import Foundation
import CryptoKit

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
    /// R4 (Codex #7): the Mac (pairing) that made this plan; Start and status go only there.
    let mac: String

    init?(draft: WorkDraft, answer: MacAnswer, op: String = UUID().uuidString, mac: String = "") {
        guard answer.ok, let steps = answer.steps, let fp = answer.fingerprint, !fp.isEmpty else { return nil }
        self.draft = draft; self.steps = steps; self.fingerprint = fp; self.op = op; self.mac = mac
    }

    init(pending p: PendingStart) {
        draft = p.draft; steps = p.steps; fingerprint = p.fingerprint; op = p.op; mac = p.mac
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

/// R3/R4: a Start that was sent (or is being sent) and not answered yet, kept across the sheet closing (UserDefaults),
/// so a lost answer is reconciled with the same op on the same Mac and never becomes a second Start. One record per
/// Mac (pairing): another Mac never receives its draft or its checks, and a record waits while its Mac is away.
struct PendingStart: Codable, Equatable {
    let draft: WorkDraft
    let steps: [MacPlanStep]
    let fingerprint: String
    let op: String
    let mac: String
    static let key = "work.pendingStarts"
    /// R5 (Codex #7): the single record an earlier build kept (no Mac recorded). It stays visible until the owner
    /// reconciles or forgets it; it is never guessed onto a Mac and never silently dropped.
    static let legacyKey = "work.pendingStart"
    static let unknownMac = "?"
    private struct Legacy: Codable { let draft: WorkDraft; let steps: [MacPlanStep]; let fingerprint: String; let op: String }

    init(_ p: WorkPreview) { draft = p.draft; steps = p.steps; fingerprint = p.fingerprint; op = p.op; mac = p.mac }
    private init(legacy l: Legacy) { draft = l.draft; steps = l.steps; fingerprint = l.fingerprint; op = l.op; mac = Self.unknownMac }

    static func all(_ d: UserDefaults = .standard) -> [String: PendingStart] {
        var a = d.data(forKey: key).flatMap { try? JSONDecoder().decode([String: PendingStart].self, from: $0) } ?? [:]
        if let old = d.data(forKey: legacyKey).flatMap({ try? JSONDecoder().decode(Legacy.self, from: $0) }) {
            a[unknownMac] = PendingStart(legacy: old)
        }
        return a
    }
    func save(_ d: UserDefaults = .standard) {
        var a = Self.all(d)
        a[mac] = self
        d.set(try? JSONEncoder().encode(a), forKey: Self.key)
    }
    static func load(mac: String, _ d: UserDefaults = .standard) -> PendingStart? { all(d)[mac] }
    /// Clears only the record of `op` on `mac` (an answer for another op never clears it).
    static func clear(mac: String, op: String, _ d: UserDefaults = .standard) {
        var a = all(d)
        guard a[mac]?.op == op else { return }
        if mac == unknownMac { d.removeObject(forKey: legacyKey); return }
        a[mac] = nil
        d.set(try? JSONEncoder().encode(a), forKey: key)
    }
}

/// R5 · which Mac the Work sheet works with: the oldest pending Start's Mac (so it is never left behind), else the
/// first paired Mac. After Forget it moves on to the next pending Start, or back to the first paired Mac.
enum WorkSheetBinding {
    static func pick(_ pendings: [String: PendingStart], fallback: String?) -> (mac: String?, pending: PendingStart?) {
        if let p = pendings.values.sorted(by: { $0.op < $1.op }).first { return (p.mac, p) }
        return (fallback, nil)
    }

    /// One paired Mac's identity: its key (keys mode), else a hash of its pairing token, which a new pairing (even with
    /// the same name) replaces (R5, Codex #8). The token itself is never stored.
    static func macId(macKey: String?, token: String, name: String) -> String {
        if let k = macKey, !k.isEmpty { return k }
        guard !token.isEmpty else { return "name:" + name }
        return "token:" + SHA256.hash(data: Data(token.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }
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
