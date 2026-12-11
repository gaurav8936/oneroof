import Foundation

// LAB-2975 · Agentless 2: the live subscription and quota tracker. The app already reads every seat's usage every
// 30 s (Usage.all: Claude's status-line files, Codex's session logs, Antigravity's `agy usage`); this keeps a short
// history of those readings and forecasts, per account and window, when the window runs out at the current pace, or
// how much of it would go unused at its reset. A backtest over the history says how good the forecast has been.

/// One reading of one window.
public struct QuotaSample: Codable, Equatable, Sendable {
    public var seat: String
    public var window: QuotaWindow
    public var percent: Double
    public var at: Date
    public var resets: Date?

    public init(seat: String, window: QuotaWindow, percent: Double, at: Date, resets: Date?) {
        self.seat = seat; self.window = window; self.percent = percent; self.at = at; self.resets = resets
    }
}

/// What a window will do at the current pace.
public struct QuotaForecast: Equatable, Sendable, Identifiable {
    public var seat: String
    public var window: QuotaWindow
    public var used: Double
    public var resets: Date?
    /// Percentage points per hour.
    public var pacePerHour: Double?
    /// When it reaches 100 % at this pace, if that is before it resets.
    public var runsOut: Date?
    /// The share left unused when it resets at this pace (0 when it runs out first).
    public var unusedAtReset: Double?
    /// The share used by the end of today at this pace (nil when it resets before then).
    public var endOfDay: Double?
    /// How the pace was measured: "pace over the last 3 h", "average since the window opened".
    public var basis: String
    /// The window has reset since the reading (its numbers are the old window's).
    public var resetPassed = false

    public var id: String { seat + "·" + window.rawValue }

    /// "runs out in 2 h 10 m" · "about 40% unused when it resets in 1 d 4 h" · "no pace yet".
    public func summary(now: Date = Date()) -> String {
        if resetPassed { return "reset since the last reading" }
        if let r = runsOut { return "runs out in \(QuotaTracker.span(r.timeIntervalSince(now))) at this pace" }
        if let u = unusedAtReset, let r = resets {
            return "about \(Int(u.rounded()))% unused when it resets in \(QuotaTracker.span(r.timeIntervalSince(now)))"
        }
        return "no pace yet"
    }
}

public enum QuotaTracker {
    /// Samples closer than this to the last kept one for the same seat and window are not kept.
    public static let minGap: TimeInterval = 300
    public static let keepDays: Double = 8

    /// Today's readings as samples (stale readings are skipped).
    public static func samples(_ usage: [SeatUsage], now: Date = Date()) -> [QuotaSample] {
        usage.filter { now.timeIntervalSince($0.updated) < 6 * 3600 }.flatMap { u in
            QuotaWindow.allCases.compactMap { w in
                w.used(u).map { QuotaSample(seat: u.seat, window: w, percent: $0, at: min(u.updated, now), resets: w.resets(u)) }
            }
        }
    }

    /// Adds new samples to the history: one per seat and window every `minGap` (a change of reset always counts),
    /// and drops samples older than `keepDays`.
    public static func merge(_ history: [QuotaSample], _ new: [QuotaSample], now: Date = Date()) -> [QuotaSample] {
        var out = history.filter { now.timeIntervalSince($0.at) < keepDays * 86_400 }
        for s in new {
            let last = out.last { $0.seat == s.seat && $0.window == s.window }
            if let l = last, s.at.timeIntervalSince(l.at) < minGap, !resetChanged(l, s) { continue }
            if let l = last, l.at == s.at { continue }
            out.append(s)
        }
        return out.sorted { $0.at < $1.at }
    }

    static func resetChanged(_ a: QuotaSample, _ b: QuotaSample) -> Bool {
        guard let x = a.resets, let y = b.resets else { return (a.resets == nil) != (b.resets == nil) }
        return abs(x.timeIntervalSince(y)) > 600
    }

    /// The samples from the same window as `resets` (the same reset time, give or take 10 minutes).
    static func sameWindow(_ history: [QuotaSample], seat: String, window: QuotaWindow, resets: Date?) -> [QuotaSample] {
        history.filter { s in
            guard s.seat == seat, s.window == window else { return false }
            guard let a = s.resets, let b = resets else { return s.resets == nil && resets == nil }
            return abs(a.timeIntervalSince(b)) <= 600
        }
    }

    /// The forecast for one window. Pace: the change over the recent samples in this window (the last 3 h for the 5 h
    /// window, 24 h for the week) when they span at least 20 minutes; else the average since the window opened.
    public static func forecast(seat: String, window: QuotaWindow, used: Double, resets: Date?, history: [QuotaSample],
                                now: Date = Date()) -> QuotaForecast {
        var f = QuotaForecast(seat: seat, window: window, used: used, resets: resets, pacePerHour: nil, runsOut: nil,
                              unusedAtReset: nil, endOfDay: nil, basis: "no pace yet")
        // The window reset after this reading: the reading describes the old window, so there is no pace to project.
        if let r = resets, r <= now {
            f.basis = "the window reset \(span(now.timeIntervalSince(r))) ago; waiting for a fresh reading"
            f.resetPassed = true
            return f
        }
        let recentSpan: TimeInterval = window == .fiveHour ? 3 * 3600 : 24 * 3600
        let recent = sameWindow(history, seat: seat, window: window, resets: resets)
            .filter { now.timeIntervalSince($0.at) <= recentSpan && $0.at <= now }
        if let first = recent.first, now.timeIntervalSince(first.at) >= 20 * 60 {
            let hours = now.timeIntervalSince(first.at) / 3600
            f.pacePerHour = max(0, (used - first.percent) / hours)
            f.basis = "pace over the last \(span(now.timeIntervalSince(first.at)))"
        } else if let r = resets {
            let elapsed = window.length - r.timeIntervalSince(now)
            if elapsed >= 10 * 60 {
                f.pacePerHour = max(0, used / (elapsed / 3600))
                f.basis = "average since the window opened \(span(elapsed)) ago"
            }
        }
        guard let pace = f.pacePerHour else { return f }
        let left = max(0, 100 - used)
        if let r = resets {
            let hoursToReset = max(0, r.timeIntervalSince(now) / 3600)
            if pace > 0, left / pace < hoursToReset {
                f.runsOut = now.addingTimeInterval(left / pace * 3600)
                f.unusedAtReset = 0
            } else {
                f.unusedAtReset = max(0, left - pace * hoursToReset)
            }
        } else if pace > 0 {
            f.runsOut = now.addingTimeInterval(left / pace * 3600)
        }
        let endOfToday = Calendar.current.startOfDay(for: now).addingTimeInterval(86_400)
        if resets.map({ $0 > endOfToday }) ?? true {
            f.endOfDay = min(100, used + pace * endOfToday.timeIntervalSince(now) / 3600)
        }
        return f
    }

    /// Every window of every seat in the readings, forecast from the history.
    public static func forecasts(_ usage: [SeatUsage], history: [QuotaSample], now: Date = Date()) -> [QuotaForecast] {
        usage.flatMap { u in
            QuotaWindow.allCases.compactMap { w in
                w.used(u).map { forecast(seat: u.seat, window: w, used: $0, resets: w.resets(u), history: history, now: now) }
            }
        }
    }

    /// How good the forecast has been: for every sample with an earlier one in the same window at least `ahead` before
    /// it, forecast that sample from the history up to the earlier one and compare. Returns (checks, mean error in
    /// percentage points), or nil with no checks yet.
    public static func backtest(_ history: [QuotaSample], ahead: TimeInterval = 3600) -> (checks: Int, meanError: Double)? {
        var errors: [Double] = []
        let groups = Dictionary(grouping: history) { "\($0.seat)·\($0.window.rawValue)·\(Int(($0.resets?.timeIntervalSince1970 ?? 0) / 1200))" }
        for (_, g) in groups {
            let s = g.sorted { $0.at < $1.at }
            for (i, target) in s.enumerated() {
                guard let base = s[..<i].last(where: { target.at.timeIntervalSince($0.at) >= ahead }) else { continue }
                let past = Array(s[...s.firstIndex(of: base)!])
                let f = forecast(seat: base.seat, window: base.window, used: base.percent, resets: base.resets, history: past, now: base.at)
                guard let pace = f.pacePerHour else { continue }
                let predicted = min(100, base.percent + pace * target.at.timeIntervalSince(base.at) / 3600)
                errors.append(abs(predicted - target.percent))
            }
        }
        guard !errors.isEmpty else { return nil }
        return (errors.count, errors.reduce(0, +) / Double(errors.count))
    }

    /// "2 h 10 m", "1 d 4 h", "25 m".
    public static func span(_ seconds: TimeInterval) -> String {
        let m = max(0, Int(seconds / 60))
        if m < 60 { return "\(m) m" }
        if m < 24 * 60 { return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) m" }
        let h = m / 60
        return h % 24 == 0 ? "\(h / 24) d" : "\(h / 24) d \(h % 24) h"
    }

    // MARK: Store (One Roof's data folder; never the agents' own folders)

    public static var file: String { Workspace.appSupport + "/usage-history.json" }

    public static func load(_ path: String = file) -> [QuotaSample] {
        let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970
        return (try? Data(contentsOf: URL(fileURLWithPath: path))).flatMap { try? d.decode([QuotaSample].self, from: $0) } ?? []
    }

    public static func save(_ history: [QuotaSample], _ path: String = file) {
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970
        if let d = try? e.encode(history) { try? d.write(to: URL(fileURLWithPath: path), options: .atomic) }
    }
}

public extension SeatUsage {
    /// A reading built outside the usage feed (self-test fixtures): SeatUsage's memberwise init is internal.
    static func reading(seat: String, fiveHour: Double?, fiveHourResets: Date?, sevenDay: Double?, sevenDayResets: Date?,
                        updated: Date) -> SeatUsage {
        SeatUsage(seat: seat, fiveHour: fiveHour, fiveHourResets: fiveHourResets, sevenDay: sevenDay,
                  sevenDayResets: sevenDayResets, updated: updated)
    }
}
