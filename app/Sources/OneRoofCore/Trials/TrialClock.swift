import Foundation

// LAB-2697 · Trials T0h · The virtual clock (D75; provisional Q3: people and schedules only). The emulator reads its
// clock for the times people and schedules make: when a case started waiting at a gate, when a gate times out (and
// its `then`: a reminder, the deputy, the end or a stage), when a person answered, and a cast member's
// `answers_after`. In Trials the clock is virtual: it stands still while the model and code steps run (their `ms`
// stays measured, so `within: {seconds}` still means something) and it jumps when the runner lets time pass for the
// people. "Answers after 2 h" costs no wall time, and the same scenario stamps the same times on every run.
//
// The person's own emulator keeps the wall clock (`WallClock`), so nothing changes for it.

/// The clock the emulator reads for people and schedules (never for measuring a step).
public protocol TrialClock: AnyObject, Sendable {
    func now() -> Date
    /// Seconds the clock has moved since the run started (0 for the wall clock: it is not a run's clock).
    var elapsed: Double { get }
}

/// The real time: the person's own emulator, and anything outside Trials.
public final class WallClock: TrialClock, @unchecked Sendable {
    public init() {}
    public func now() -> Date { Date() }
    public var elapsed: Double { 0 }
}

/// A clock that only moves when it is told to. It starts at a fixed instant, so two runs stamp the same times.
public final class VirtualClock: TrialClock, @unchecked Sendable {
    /// 2015-01-01T00:00:00Z: Acme's year; any fixed instant works.
    public static let epoch = Date(timeIntervalSince1970: 1_420_070_400)
    public let start: Date
    private var offset: Double = 0
    private let lock = NSLock()

    public init(start: Date = VirtualClock.epoch) { self.start = start }

    public func now() -> Date { lock.lock(); defer { lock.unlock() }; return start.addingTimeInterval(offset) }
    public var elapsed: Double { lock.lock(); defer { lock.unlock() }; return offset }

    /// Let `seconds` pass (never backwards).
    public func advance(by seconds: Double) {
        guard seconds > 0, seconds.isFinite else { return }
        lock.lock(); offset += seconds; lock.unlock()
    }
}

public enum TrialTime {
    /// "2h", "30m", "45s", "3d", "1h30m", a bare number = minutes (the recipe format's rule); nil when unreadable.
    public static func seconds(_ text: String?) -> Double? {
        guard let t = text?.trimmingCharacters(in: .whitespaces).lowercased(), !t.isEmpty else { return nil }
        if let single = RecipeV2.seconds(t) { return single }
        // Compound: 1h30m, 2d4h.
        var total = 0.0, num = ""
        for ch in t {
            if ch.isNumber || ch == "." { num.append(ch); continue }
            guard let n = Double(num), let unit = ["s": 1.0, "m": 60, "h": 3600, "d": 86_400][String(ch)] else { return nil }
            total += n * unit; num = ""
        }
        return num.isEmpty ? total : nil
    }

    /// Seconds from a value as files write it: text ("2h") or a number (minutes, like a bare number in text).
    public static func seconds(_ v: JSONValue?) -> Double? {
        switch v {
        case .string(let s)?: return seconds(s)
        case .number(let n)?: return n * 60
        default: return nil
        }
    }

    /// An offset on the run's clock as people read it: `+0`, `+45s`, `+2h`, `+72h`, `+146h`, `+1h30m`; days past a week
    /// (`+9d4h`).
    public static func offset(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        guard s > 0 else { return "+0" }
        let d = s / 86_400, h = (s % 86_400) / 3600, m = (s % 3600) / 60, sec = s % 60
        var parts: [String] = []
        if d > 7 { parts.append("\(d)d"); if h > 0 { parts.append("\(h)h") } }
        else if d > 0 || h > 0 { parts.append("\(d * 24 + h)h") }
        if m > 0 { parts.append("\(m)m") }
        if sec > 0 { parts.append("\(sec)s") }
        return "+" + parts.joined()
    }
}
