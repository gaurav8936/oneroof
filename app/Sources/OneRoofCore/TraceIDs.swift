import CryptoKit
import Foundation

/// ONR-151 (owner 2026-12-17: "the whole system of IDs visible at each level so that I can give you that information
/// for debugging"). One Roof names everything the way LangSmith does:
///
/// - project: where the traces are filed: `oneroof-local` for dev builds, `oneroof` for releases.
/// - thread_id: one session for its whole life, across restarts (the session's own id).
/// - trace_id: one turn: from something new reaching the lead (the owner's message, an answer, a review result, a
///   scheduled start) until the lead is at rest again. It is the turn's root run id (the lead's run in that turn).
/// - run_id: one agent in a turn (the lead, a companion, a subagent, a helper, a background shell).
/// - parent_run_id: the run that started it (the lead's run in the turn it was started in; none for the lead).
/// - dotted_order: LangSmith's sortable path `<start>Z<run id>[.<start>Z<run id>…]`, so a tree rebuilds from rows alone.
///
/// Ids are deterministic UUIDs from their parts, so the app and roofd (a separate process) compute the same ids without
/// talking to each other; only the turns are written down (`<support>/traces/<thread>.json`).
public enum TraceIDs {
    public static let threadEnv = "ONEROOF_THREAD_ID"
    public static let traceEnv = "ONEROOF_TRACE_ID"
    public static let runEnv = "ONEROOF_RUN_ID"
    public static let parentRunEnv = "ONEROOF_PARENT_RUN_ID"

    /// A name-based UUID (version 5 layout) from `seed`.
    public static func uuid(_ seed: String) -> String {
        var b = Array(SHA256.hash(data: Data(("oneroof-trace|" + seed).utf8)).prefix(16))
        b[6] = (b[6] & 0x0F) | 0x50
        b[8] = (b[8] & 0x3F) | 0x80
        let h = b.map { String(format: "%02x", $0) }.joined()
        let i = h.startIndex
        func s(_ a: Int, _ z: Int) -> Substring { h[h.index(i, offsetBy: a)..<h.index(i, offsetBy: z)] }
        return "\(s(0, 8))-\(s(8, 12))-\(s(12, 16))-\(s(16, 20))-\(s(20, 32))"
    }

    public static func threadId(session: String) -> String { session.lowercased() }
    public static func traceId(thread: String, turn: Int) -> String { uuid("turn|\(thread)|\(turn)") }
    /// A crew member's run: its own session (or runtime) id inside the thread.
    public static func runId(thread: String, member: String) -> String { uuid("run|\(thread)|\(member)") }

    public static func project(version: String) -> String { version.contains("-dev") ? "oneroof-local" : "oneroof" }

    /// LangSmith's time part of a dotted order: `20261217T180428123456Z`.
    public static func stamp(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd'T'HHmmss"
        let micro = Int((d.timeIntervalSince1970 - floor(d.timeIntervalSince1970)) * 1_000_000)
        return f.string(from: d) + String(format: "%06d", micro) + "Z"
    }
    public static func dotted(parent: String?, start: Date, run: String) -> String {
        (parent.map { $0 + "." } ?? "") + stamp(start) + run
    }
}

/// The turns of one thread. A turn opens when the lead starts working (or needs you) and closes once it has been at
/// rest for `grace` seconds, so a flicker between tool calls does not split a turn.
public struct TraceTurns: Codable, Equatable, Sendable {
    public struct Turn: Codable, Equatable, Sendable {
        public var n: Int
        public var traceId: String
        public var startedAt: Date
        public var endedAt: Date?
    }
    public var thread: String
    public var turns: [Turn] = []
    /// When the lead was first seen at rest in the open turn.
    public var restSince: Date?
    public static let grace: TimeInterval = 5

    public init(thread: String) { self.thread = thread }

    public var open: Turn? { turns.last.flatMap { $0.endedAt == nil ? $0 : nil } }

    /// Feeds the lead's status. Returns true when something changed (to save).
    @discardableResult
    public mutating func observe(_ status: SessionStatus, at now: Date) -> Bool {
        let busy = status == .running || status == .needsYou
        if busy {
            if open == nil {
                let n = (turns.last?.n ?? 0) + 1
                turns.append(Turn(n: n, traceId: TraceIDs.traceId(thread: thread, turn: n), startedAt: now))
                restSince = nil
                return true
            }
            if restSince != nil { restSince = nil; return true }
            return false
        }
        guard open != nil else { return false }
        if let since = restSince {
            if now.timeIntervalSince(since) >= Self.grace || status == .exited {
                turns[turns.count - 1].endedAt = since
                restSince = nil
                return true
            }
            return false
        }
        restSince = now
        return true
    }

    /// The turn a member started at `date` belongs to: the latest turn that began at or before it (the first one if
    /// it predates every turn: a companion on standby starts with the lead, before its first turn).
    public func turn(at date: Date) -> Turn? {
        turns.last { $0.startedAt <= date.addingTimeInterval(1) } ?? turns.first
    }

    /// The current turn for a child starting now: the open one, else the last one.
    public var current: Turn? { open ?? turns.last }

    // MARK: storage

    public static var defaultDir: String { NSHomeDirectory() + "/Library/Application Support/One Roof/traces" }
    static func path(_ dir: String, _ thread: String) -> String { dir + "/" + thread + ".json" }

    public static func load(thread: String, dir: String = defaultDir) -> TraceTurns {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        guard let d = FileManager.default.contents(atPath: path(dir, thread)),
              let t = try? dec.decode(TraceTurns.self, from: d), t.thread == thread else { return TraceTurns(thread: thread) }
        return t
    }

    public func save(dir: String = TraceTurns.defaultDir) {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.sortedKeys]
        try? enc.encode(self).write(to: URL(fileURLWithPath: Self.path(dir, thread)), options: .atomic)
    }
}

/// What the "More information" popover shows for one row.
public struct TraceInfo: Equatable, Sendable {
    public struct Line: Equatable, Sendable, Identifiable {
        public var label: String
        public var value: String
        public var meaning: String
        public var id: String { label }
    }
    public var title: String
    public var lines: [Line]

    /// The lead: thread, its current (or last) turn's trace, and its run in that turn.
    public static func lead(sessionId: String, name: String, agent: String, model: String?, runtime: String?,
                            agentSessionId: String?, turns: TraceTurns, project: String) -> TraceInfo {
        let thread = TraceIDs.threadId(session: sessionId)
        var l: [Line] = [Line(label: "Project", value: project, meaning: "Where traces are filed (LangSmith project)"),
                         Line(label: "Session (thread_id)", value: thread, meaning: "This session, for its whole life")]
        if let t = turns.current {
            l.append(Line(label: "Turn (trace_id)", value: t.traceId, meaning: "Turn \(t.n)\(t.endedAt == nil ? ", in progress" : ", the last one")"))
            l.append(Line(label: "Lead (run_id)", value: t.traceId, meaning: "The lead's run in this turn (the root of the trace)"))
            l.append(Line(label: "dotted_order", value: TraceIDs.dotted(parent: nil, start: t.startedAt, run: t.traceId), meaning: "Sortable path of this run"))
        } else {
            l.append(Line(label: "Turn (trace_id)", value: "none yet", meaning: "A turn starts when the lead first works"))
        }
        l.append(Line(label: "Parent (parent_run_id)", value: "none", meaning: "The lead is the top of the tree"))
        l += extras(role: "lead", agent: agent, model: model, runtime: runtime, agentSessionId: agentSessionId)
        return TraceInfo(title: "\(name) · lead", lines: l)
    }

    /// A crew member: its run in the turn it was started in, under the lead's run (or under `parentMember`'s run for a
    /// subagent's own subagent).
    public static func member(leadSessionId: String, member: String, title: String, role: String, agent: String?,
                              model: String?, runtime: String?, agentSessionId: String?, startedAt: Date?,
                              parentMember: (id: String, startedAt: Date?)? = nil, turns: TraceTurns, project: String) -> TraceInfo {
        let thread = TraceIDs.threadId(session: leadSessionId)
        let run = TraceIDs.runId(thread: thread, member: member)
        let turn = turns.turn(at: startedAt ?? Date())
        var l: [Line] = [Line(label: "Project", value: project, meaning: "Where traces are filed (LangSmith project)"),
                         Line(label: "Session (thread_id)", value: thread, meaning: "The lead's session, for its whole life")]
        if let t = turn {
            l.append(Line(label: "Turn (trace_id)", value: t.traceId, meaning: "Turn \(t.n): the turn it was started in"))
        } else {
            l.append(Line(label: "Turn (trace_id)", value: "none yet", meaning: "Started before the lead's first turn"))
        }
        l.append(Line(label: "This agent (run_id)", value: run, meaning: "This \(role)'s run"))
        let parentRun: String? = parentMember.map { TraceIDs.runId(thread: thread, member: $0.id) } ?? turn?.traceId
        l.append(Line(label: "Started by (parent_run_id)", value: parentRun ?? "the lead (no turn yet)",
                      meaning: parentMember == nil ? "The lead's run in that turn" : "The subagent that started it"))
        if let t = turn {
            let leadPath = TraceIDs.dotted(parent: nil, start: t.startedAt, run: t.traceId)
            let parentPath = parentMember.map { TraceIDs.dotted(parent: leadPath, start: $0.startedAt ?? t.startedAt,
                                                                run: TraceIDs.runId(thread: thread, member: $0.id)) } ?? leadPath
            l.append(Line(label: "dotted_order", value: TraceIDs.dotted(parent: parentPath, start: startedAt ?? t.startedAt, run: run),
                          meaning: "Sortable path of this run"))
        }
        l += extras(role: role, agent: agent, model: model, runtime: runtime, agentSessionId: agentSessionId)
        return TraceInfo(title: title, lines: l)
    }

    static func extras(role: String, agent: String?, model: String?, runtime: String?, agentSessionId: String?) -> [Line] {
        var l = [Line(label: "Role", value: role, meaning: "lead · companion · subagent · helper · background")]
        if let agent { l.append(Line(label: "Agent", value: agent, meaning: "The program running it")) }
        if let model, !model.isEmpty { l.append(Line(label: "Model", value: model, meaning: "The model it was started with")) }
        if let runtime, !runtime.isEmpty { l.append(Line(label: "Runtime (roof id)", value: runtime, meaning: "Its handle in `roof session …`")) }
        if let agentSessionId, !agentSessionId.isEmpty {
            l.append(Line(label: "Agent's own session", value: agentSessionId, meaning: "The agent's own conversation id (resume)"))
        }
        return l
    }

    /// Everything as plain text, for "Copy all".
    public var text: String { ([title] + lines.map { "\($0.label): \($0.value)" }).joined(separator: "\n") }
}

/// ONR-151 · the trace variables a child gets: the lead's thread, the turn it starts in, its own run, its parent's run.
public enum TraceEnv {
    /// For a child started inside `parentEnv` (a lead or a subagent), with roofd id `childId`. `turns` is the lead's.
    public static func child(parentEnv: [String: String], childId: String, turns: (String) -> TraceTurns) -> [String: String] {
        guard let thread = parentEnv[TraceIDs.threadEnv], !thread.isEmpty else { return [:] }
        let turn = turns(thread).current
        var env = [TraceIDs.threadEnv: thread, TraceIDs.runEnv: TraceIDs.runId(thread: thread, member: childId)]
        let trace = parentEnv[TraceIDs.traceEnv].flatMap { $0.isEmpty ? nil : $0 } ?? turn?.traceId
        if let trace { env[TraceIDs.traceEnv] = trace }
        // A subagent's own child hangs under the subagent; the lead's children under the lead's run in the turn.
        if let parentRun = parentEnv[TraceIDs.runEnv], !parentRun.isEmpty { env[TraceIDs.parentRunEnv] = parentRun }
        else if let trace { env[TraceIDs.parentRunEnv] = trace }
        return env
    }
}
