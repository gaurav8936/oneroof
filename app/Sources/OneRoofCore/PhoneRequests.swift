import Foundation

// ONR-98 · Actions the iPad (through this Mac's helper) asks the app to take: the ones only the app can do, because the
// state lives in the app (a session's review loop, its name and stickers, a launch with an orchestrator, an agentless
// plan). The helper writes one JSON file per request into ~/Library/Application Support/One Roof/phone-requests/; the
// app reads the folder every second, does the action with the same functions its own buttons call, and writes
// `<id>.result.json` next to it. The helper waits a few seconds for the result; with the app closed nothing happens
// and the request expires (the iPad says to open One Roof on the Mac). `app.json` says the app is reading the folder.

public struct PhoneRequest: Codable, Equatable, Sendable {
    public var id: String
    public var action: String
    /// The Mac's row id (a saved session's id, or "adopted-<runtime id>"); empty for actions on no session.
    public var session: String?
    public var args: [String: String]
    /// Seconds since 1970 when the helper wrote it.
    public var created: Double

    public init(id: String, action: String, session: String? = nil, args: [String: String] = [:], created: Double) {
        self.id = id; self.action = action; self.session = session; self.args = args; self.created = created
    }

    public func arg(_ k: String) -> String { (args[k] ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
}

public struct PhoneRequestStep: Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var kind: String
    public var seat: String?
    public var model: String?
    public var reason: String?
    public var mode: String?
    public var after: [String]
    public init(id: String, title: String, kind: String, seat: String?, model: String?, reason: String?, mode: String?, after: [String]) {
        self.id = id; self.title = title; self.kind = kind; self.seat = seat; self.model = model; self.reason = reason
        self.mode = mode; self.after = after
    }
}

public struct PhoneRequestResult: Codable, Equatable, Sendable {
    public var id: String
    public var ok: Bool
    public var message: String
    /// The row id a launch created.
    public var session: String?
    /// A work plan's steps (work.plan).
    public var steps: [PhoneRequestStep]?
    /// Review R1 (Codex #1): the plan's fingerprint; work.start runs only when the plan it makes still has it.
    public var fingerprint: String?
    public var done: Double

    public init(id: String, ok: Bool, message: String, session: String? = nil, steps: [PhoneRequestStep]? = nil,
                fingerprint: String? = nil, done: Double) {
        self.id = id; self.ok = ok; self.message = message; self.session = session; self.steps = steps
        self.fingerprint = fingerprint; self.done = done
    }
}

public enum PhoneRequests {
    public static let folderName = "phone-requests"
    /// What this app can do (the helper reads it from app.json and the iPad shows only these buttons).
    public static let actions = ["review.goOn", "review.stop", "session.rename", "session.sticker", "session.issue", "session.schedule",
                                 "session.new", "work.plan", "work.start", crewAction, "session.continue"]
    /// A request older than this is answered "expired" and never acted on (the iPad stopped waiting long ago).
    public static let maxAge: Double = 120
    /// Results are kept this long (review R1, Codex #2): a retried request with the same id gets the first answer
    /// back instead of acting twice, so they outlive any retry.
    public static let resultAge: Double = 86_400

    public static func folder(support: String = Workspace.appSupport) -> String {
        (support as NSString).appendingPathComponent(folderName)
    }

    /// Ids are the helper's uuid4 hex: letters, digits and dashes only, so a file name can never leave the folder.
    public static func validId(_ id: String) -> Bool {
        (8...64).contains(id.count) && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }

    /// Requests waiting, oldest first: `<id>.json` files that decode, have a valid id matching their name, and no result yet.
    public static func pending(folder: String) -> [PhoneRequest] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: folder) else { return [] }
        var out: [PhoneRequest] = []
        for n in names where n.hasSuffix(".json") && !n.hasSuffix(".result.json") && n != "app.json" {
            let id = String(n.dropLast(5))
            guard validId(id), !fm.fileExists(atPath: resultPath(folder, id)),
                  let d = fm.contents(atPath: (folder as NSString).appendingPathComponent(n)),
                  let r = try? JSONDecoder().decode(PhoneRequest.self, from: d), r.id == id else { continue }
            out.append(r)
        }
        return out.sorted { $0.created < $1.created }
    }

    public static func resultPath(_ folder: String, _ id: String) -> String {
        (folder as NSString).appendingPathComponent(id + ".result.json")
    }

    /// Writes the result (atomically) and removes the request, so it is acted on at most once.
    public static func finish(folder: String, _ r: PhoneRequestResult) {
        guard validId(r.id), let d = try? JSONEncoder().encode(r) else { return }
        try? d.write(to: URL(fileURLWithPath: resultPath(folder, r.id)), options: .atomic)
        try? FileManager.default.removeItem(atPath: (folder as NSString).appendingPathComponent(r.id + ".json"))
    }

    /// True when the request is too old to act on.
    public static func expired(_ r: PhoneRequest, now: Double) -> Bool { now - r.created > maxAge }

    /// Says the app reads the folder: its version, the actions it takes and when it last looked.
    public static func heartbeat(folder: String, version: String, now: Double) {
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let o: [String: Any] = ["version": version, "actions": actions, "at": now, "pid": ProcessInfo.processInfo.processIdentifier]
        guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]) else { return }
        try? d.write(to: URL(fileURLWithPath: (folder as NSString).appendingPathComponent("app.json")), options: .atomic)
    }

    /// Removes results nobody collected (and requests left behind with a result).
    public static func sweep(folder: String, now: Double) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: folder) else { return }
        for n in names where n.hasSuffix(".result.json") {
            let p = (folder as NSString).appendingPathComponent(n)
            let t = (try? fm.attributesOfItem(atPath: p)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? now
            if now - t > resultAge { try? fm.removeItem(atPath: p) }
        }
    }

    /// Review R1/R2 (Codex #1, #2): what a work plan commits to: every input the start runs with (the resolved folder,
    /// the objective, done-when and budget) and each step with its seat, model and permission mode. A Start whose fresh
    /// plan differs from the previewed one is refused. FNV-1a 64 over the fields, hex.
    public static func fingerprint(_ steps: [PhoneRequestStep], repo: String, objective: String, doneWhen: String, budget: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        let head = [repo, objective, doneWhen, budget].joined(separator: "\u{1f}")
        let body = steps.map { [$0.id, $0.title, $0.kind, $0.seat ?? "-", $0.model ?? "-", $0.mode ?? "-",
                                $0.after.joined(separator: ",")].joined(separator: "\u{1f}") }
            .joined(separator: "\u{1e}")
        for b in (head + "\u{1d}" + body).utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return String(h, radix: 16)
    }

    /// Review R1 (Antigravity #2): an explicit reviewer is never the lead itself (an adversarial review of yourself).
    /// Nil = Auto (the planner's pick from another family).
    public static func reviewerOverride(_ raw: String, lead: String) -> String? {
        let r = raw.trimmingCharacters(in: .whitespaces).lowercased()
        return r.isEmpty || r == "auto" || r == lead.lowercased() ? nil : r
    }

    /// A sticker name the iPad may toggle: a built-in sticker other than the status ones, or a short custom one.
    public static func stickerAllowed(_ tag: String) -> Bool {
        let t = tag.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, t.count <= 24, !t.contains(where: { $0.isNewline }) else { return false }
        return Sticker.resolve(t).id != "dnu"
    }

    /// A Linear key like ONR-98.
    public static func issueKey(_ s: String) -> String? {
        let k = s.trimmingCharacters(in: .whitespaces).uppercased()
        let parts = k.split(separator: "-")
        guard parts.count == 2, (1...10).contains(parts[0].count), parts[0].allSatisfy({ $0.isLetter || $0.isNumber }),
              parts[0].first?.isLetter == true, !parts[1].isEmpty, parts[1].allSatisfy(\.isNumber) else { return nil }
        return k
    }

    /// Review rounds and subagent caps as the New Session sheet offers them.
    public static func rounds(_ s: String) -> Int { max(1, min(5, Int(s) ?? 3)) }
    /// The helper caps New Session offers (Up to 1 · 2 · 3 · 5), or 0 (off). 2026-12-17 validation: "1" (offered on the
    /// Mac) was read as off, so a request for one helper silently got none.
    public static func subagents(_ s: String) -> Int { [0, 1, 2, 3, 5].contains(Int(s) ?? 0) ? (Int(s) ?? 0) : 0 }

    /// Review R2 (Codex #2) · the seat (account) and model picked on the phone, for a launch the app makes: the seat must
    /// be one of this agent's accounts on the Mac ("Claude2", the helper's seat ids), the model a plain CLI model id (the
    /// helper's own rule, workplus.launch_model). Empty = the agent's default account / model. Nil values mean default.
    public static func seatAndModel(seat: String, model: String, agent: AgentKind,
                                    accounts: [String]) -> Result<(account: String?, model: String?), PhoneCrewError> {
        var account: String? = nil
        if !seat.isEmpty {
            guard let a = accounts.first(where: { $0.caseInsensitiveCompare(seat) == .orderedSame }) else {
                return .failure(.init("\(seat) is not a \(agent.displayName) seat on this Mac."))
            }
            account = a
        }
        guard !model.isEmpty else { return .success((account, nil)) }
        guard [AgentKind.claude, .codex, .gemini, .kimi].contains(agent),
              model.range(of: #"\A[a-zA-Z0-9][a-zA-Z0-9._:/+-]{0,149}\z"#, options: .regularExpression) != nil else {
            return .failure(.init("\(model) can't be set as the model for \(agent.displayName) from the iPhone."))
        }
        return .success((account, model))
    }

    /// ONR-154 · the action the app adds to its heartbeat when `session.new` takes a crew (`crew`, `companions`, `helpers`).
    public static let crewAction = "session.new.crew"
    public static let crewPresets = ["solo", "reviewed", "verified", "team", "custom"]

    /// ONR-154 · New Session's Crew, as asked for from the iPhone or iPad, worked out with the same plan the Mac's sheet
    /// uses (CrewPresetPlan), so a preset means the same agents on both.
    ///   crew        solo · reviewed · verified (Reviewed + verified) · team · custom
    ///   companions  custom only: "role:agent,role:agent" (e.g. "reviewer:codex,verifier:kimi"), in order
    ///   helpers     agents the lead may hand work to ("codex,kimi"); none = every switched-on agent
    ///   subagents   the helper cap (0 · 1 · 2 · 3 · 5); Team defaults to 3
    /// Returns the crew to save, or the reason it can't be started (said to the person, nothing started).
    public static func crewPlan(crew: String, companions: String, helpers: String, subagents: String, two: Bool,
                                lead: AgentKind, reviewer: AgentKind, reviewerModel: String?,
                                enabled: [AgentKind], roles: [CompanionRole]) -> Result<PhoneCrewPlan, PhoneCrewError> {
        let preset = crew.lowercased()
        guard crewPresets.contains(preset) else { return .failure(.init("Crew is one of Solo, Reviewed, Reviewed + verified, Team or Custom.")) }
        let usable = enabled.filter { $0.isCodingAgent && !$0.isHosted }   // ONR-131: never an Operator
        var list: [Companion] = []
        switch preset {
        case "solo":
            break
        case "reviewed", "verified", "team":
            guard reviewer != lead, usable.contains(reviewer) else {
                return .failure(.init("No other agent is turned on to review \(lead.displayName). Turn one on in Settings, or pick Solo."))
            }
            list = CrewPresetPlan.companions(verified: preset == "verified", lead: lead, reviewer: reviewer,
                                             reviewerModel: reviewerModel, twoReviewers: two, enabled: usable)
        default:   // custom
            var n: [String: Int] = [:]
            var perChange = Set<AgentKind>()
            for part in companions.split(separator: ",") {
                let bits = part.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                guard bits.count == 2, !bits[0].isEmpty else { return .failure(.init("A companion is written role:agent (\(part)).")) }
                guard let role = roles.first(where: { $0.id == bits[0] }) else { return .failure(.init("This Mac has no companion role \(bits[0]).")) }
                guard let a = AgentKind(rawValue: bits[1].lowercased()), a.isCodingAgent, !a.isHosted else {
                    return .failure(.init("\(bits[1]) can't be a companion: pick a coding agent."))
                }
                guard a != lead else { return .failure(.init("\(a.displayName) leads this session, so it can't also be its \(role.title.lowercased()).")) }
                guard usable.contains(a) else { return .failure(.init("\(a.displayName) is turned off in Settings on the Mac.")) }
                // As on the Mac's Crew screen: one agent checks each change once (it may still have a plan or end role).
                if role.trigger == .eachChange, !perChange.insert(a).inserted {
                    return .failure(.init("\(a.displayName) already checks each change; pick another agent for the \(role.title.lowercased())."))
                }
                n[role.id, default: 0] += 1
                list.append(Companion(id: "\(role.id)-\(n[role.id]!)", role: role.id, agent: a))
                guard list.count <= 6 else { return .failure(.init("Up to six companions.")) }
            }
        }
        // Review R1 (Codex #2): an omitted list means every switched-on agent; an explicit list is kept as asked (an
        // unknown name or a list with none switched on is refused, Team included: never widened to every agent).
        let names = helpers.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        var wanted = Set<AgentKind>()
        for n in names {
            guard let a = AgentKind(rawValue: n), a.isCodingAgent, !a.isHosted else { return .failure(.init("\(n) can't be a helper: pick a coding agent.")) }
            wanted.insert(a)
        }
        var cap = Self.subagents(subagents)
        if preset == "team", cap == 0 { cap = 3 }
        let allowed: [AgentKind] = names.isEmpty ? usable : usable.filter { wanted.contains($0) }
        if cap > 0, allowed.isEmpty { return .failure(.init("None of the helper agents picked is turned on on the Mac.")) }
        return .success(PhoneCrewPlan(companions: list, cap: cap, allowed: cap > 0 ? allowed : [],
                                      mode: cap > 0 ? .managed : .off))
    }
}

public extension PhoneRequests {
    /// Review R8 (Codex #1) · the orchestration a phone Crew launch saves: review loop from the per-change companions,
    /// the Crew, and the engine pinned from Settings exactly as every other new session (ONR-149: the chosen engine
    /// when its runtime passed its check, else native with the notice). `roster` is the delegation roster already
    /// limited to the plan's helpers; `initialCommit` is the repo's HEAD (read only when the review loop is on).
    static func crewOrchestration(plan: PhoneCrewPlan, roles: [CompanionRole], rounds: Int, roster: [DelegationSlot],
                                  initialCommit: () -> String?, chosen: OrchestrationSDKBackend,
                                  runtime: ReviewEngineRuntimeStatus?) -> SessionOrchestration {
        let checkers = plan.eachChange(roles: roles)
        let review = !checkers.isEmpty
        var o = SessionOrchestration(
            maxSubagents: plan.cap, allowMeteredSubagents: false, delegationRoster: roster,
            adversarialReviewEnabled: review,
            reviewerAgent: checkers.first?.agent, reviewerModel: checkers.first?.model,
            maxReviewRounds: rounds, reviewPhase: review ? .awaitingDeliverable : .inactive,
            initialCommit: review ? initialCommit() : nil,
            dualReview: review ? checkers.filter { $0.role == CompanionRole.reviewer.id }.count > 1 : nil)
        o.crew = CrewSetup(companions: plan.companions, roundsPerChange: rounds,
                           subagents: SubagentPolicy(mode: plan.mode, cap: plan.cap, allowed: plan.allowed))
        let pinned = ReviewEngine.pin(chosen: chosen, runtime: runtime)
        o.engine = pinned.engine.rawValue
        o.engineNotice = pinned.notice
        return o
    }
}

/// ONR-154 · what `PhoneRequests.crewPlan` decided: the companions (in order; the first per-change one is the review
/// loop's reviewer) and the subagent policy.
public struct PhoneCrewPlan: Equatable, Sendable {
    public var companions: [Companion]
    public var cap: Int
    public var allowed: [AgentKind]
    public var mode: SubagentMode

    /// The companions that check each change, one per agent (what the review loop runs).
    public func eachChange(roles: [CompanionRole]) -> [Companion] {
        CrewSetup(companions: companions).eachChange(roles: roles)
    }
}

public struct PhoneCrewError: Error, Equatable, Sendable {
    public var message: String
    public init(_ m: String) { message = m }
}

/// Review R1 (Antigravity #1): requests being handled. The app reads the folder every second; an action that answers
/// later (a Linear lookup) must not be taken again on the next read, so a request is in flight from the read that
/// takes it until its result is written. Main-thread use only.
public final class PhoneRequestQueue {
    public private(set) var inFlight: Set<String> = []
    public init() {}

    /// Waiting requests not already being handled, now marked in flight.
    public func take(folder: String) -> [PhoneRequest] {
        let out = PhoneRequests.pending(folder: folder).filter { !inFlight.contains($0.id) }
        for r in out { inFlight.insert(r.id) }
        return out
    }

    /// Writes the result and lets the id go (its result file keeps it from being read again).
    public func finish(folder: String, _ r: PhoneRequestResult) {
        PhoneRequests.finish(folder: folder, r)
        inFlight.remove(r.id)
    }
}
