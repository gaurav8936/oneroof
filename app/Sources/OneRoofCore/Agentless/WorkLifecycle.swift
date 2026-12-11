import Foundation

// LAB-2977 · Agentless 4: the session lifecycle. Work sessions start through the Objectives runner (in the owner's
// chosen permission mode), are watched every few seconds, hand off when their account's window is nearly spent (the
// runner's rotation asks for a handoff file and restarts the step elsewhere) and close early when the step's done-when
// is reached or the session has stalled. This file decides; the app acts. One Roof never answers an agent's
// permission prompt: a session that needs you is left alone, never closed, never typed into.

public enum WorkLifecycle {
    public enum Verdict: Equatable, Sendable {
        /// Planned, or launched and not running yet.
        case starting
        case working
        /// Waiting on the owner (a permission prompt or a question). One Roof does nothing.
        case needsYou
        /// The done-when marker is written and the session is still open: close it early.
        case closeDone(String)
        /// Quiet for this many minutes without a marker: close it early (or look at it).
        case closeStalled(Int)
        /// Its account is nearly spent: hand the step to another account.
        case handOff(String)
        /// Done and closed.
        case finished(String)
        case failed(String)
        /// A dry run: nothing was started.
        case dryRun

        public var title: String {
            switch self {
            case .starting: return "starting"
            case .working: return "working"
            case .needsYou: return "needs you"
            case .closeDone: return "done-when reached"
            case .closeStalled: return "stalled"
            case .handOff: return "window nearly spent"
            case .finished: return "finished"
            case .failed: return "failed"
            case .dryRun: return "dry run"
            }
        }

        /// The words under the row.
        public var detail: String {
            switch self {
            case .starting: return "Waiting for its session to start."
            case .working: return "Working. One Roof watches its status."
            case .needsYou: return "Waiting for you. One Roof never answers an agent's permission prompt."
            case .closeDone(let t): return "Its done-when marker says: \(t)"
            case .closeStalled(let m): return "No activity for \(m) min and no done-when marker."
            case .handOff(let t): return "\(t). It writes a handoff at its next stop; the step then moves to another account."
            case .finished(let t): return t.isEmpty ? "Finished." : "Finished: \(t)"
            case .failed(let t): return "Failed: \(t)"
            case .dryRun: return "Dry run: would start in your chosen permission mode. Nothing was started."
            }
        }

        /// A close-early action applies.
        public var closesEarly: Bool {
            switch self { case .closeDone, .closeStalled: return true; default: return false }
        }
    }

    /// What the watcher knows about one step.
    public struct Input: Equatable, Sendable {
        public var status: SessionStatus?
        public var live: Bool
        public var marker: StepResult?
        /// Minutes since the session's status last changed.
        public var quietMinutes: Double
        public var usage: SeatUsage?
        public var rotating: Bool

        public init(status: SessionStatus?, live: Bool, marker: StepResult?, quietMinutes: Double, usage: SeatUsage?, rotating: Bool = false) {
            self.status = status; self.live = live; self.marker = marker; self.quietMinutes = quietMinutes
            self.usage = usage; self.rotating = rotating
        }
    }

    public static let stallMinutes: Double = 20

    public static func verdict(_ i: Input, policy: RoutingPolicy, stallMinutes: Double = stallMinutes) -> Verdict {
        if let m = i.marker {
            if !m.ok { return .failed(m.text) }
            return i.live ? .closeDone(m.text) : .finished(m.text)
        }
        guard let s = i.status else { return .starting }
        // A prompt for the owner beats everything: nothing is closed or typed while it waits.
        if s == .needsYou { return .needsYou }
        if [.planned, .next].contains(s) || (!i.live && s != .exited) { return .starting }
        if s == .exited { return .failed("the session ended without a done-when marker") }
        if let u = i.usage, !u.stale {
            let now = Date()
            if let f = u.fiveHour, f >= policy.skipFiveHour, u.fiveHourResets.map({ $0 > now }) ?? true { return .handOff("\(u.seat) at \(Int(f.rounded()))% of its 5 h window") }
            if let w = u.sevenDay, w >= policy.skipSevenDay, u.sevenDayResets.map({ $0 > now }) ?? true { return .handOff("\(u.seat) at \(Int(w.rounded()))% of its week") }
        }
        if i.rotating { return .handOff("asked for a handoff") }
        if s != .running, i.quietMinutes >= stallMinutes { return .closeStalled(Int(i.quietMinutes)) }
        return .working
    }

    /// Close early without asking: only when the owner turned it on, and only for a reached done-when or a stall.
    public static func closesWithoutAsking(_ v: Verdict, allowed: Bool) -> Bool { allowed && v.closesEarly }

    /// The confirm before closing early.
    public static func confirm(_ v: Verdict, step: String, session: String) -> (title: String, message: String) {
        switch v {
        case .closeDone(let t):
            return ("Close \(session)?", "Step \(step) reached its done-when (\(t)). Closing frees its account for other work. Its conversation stays in History.")
        case .closeStalled(let m):
            return ("Close \(session)?", "Step \(step) has had no activity for \(m) minutes and wrote no done-when marker. Closing ends the session; the step stays open, so you can start it again.")
        default:
            return ("Close \(session)?", "The session ends. Its conversation stays in History.")
        }
    }

    /// One line of the lifecycle log (kept in memory and in One Roof's data folder).
    public struct LogEntry: Codable, Equatable, Sendable, Identifiable {
        public var at: Date
        public var objective: String
        public var step: String
        public var what: String
        public var reason: String
        public var id: String { "\(at.timeIntervalSince1970)·\(step)·\(what)" }
        public init(at: Date = Date(), objective: String, step: String, what: String, reason: String) {
            self.at = at; self.objective = objective; self.step = step; self.what = what; self.reason = reason
        }
    }
}
