import Foundation

/// The seat-use levels One Roof warns at: 75 % amber, 90 % red (Home's ticker and alerts, the rail's consumption card).
public enum SeatLevel {
    public static let warn: Double = 75
    public static let bad: Double = 90
    /// A seat at or over its warn level.
    public static func isWarn(_ percent: Double?) -> Bool { (percent ?? 0) >= warn }
}

/// LAB-3017 · the rail's agent consumption card: pinned at the rail's foot above Settings, compact by default (the
/// most-used seats as mini bars, a "+N" chip for the rest, a red dot when any seat is at its warn level), and a click
/// opens every seat above it. What it shows is decided here so tests can check it without a window.
public enum RailConsumption {
    /// One seat as the card sees it: its monogram ("C1") and its tighter window in percent (nil = no reading).
    public struct Seat: Equatable, Sendable {
        public var label: String
        public var percent: Double?
        public init(_ label: String, _ percent: Double?) { self.label = label; self.percent = percent }
    }

    /// Most used first; seats without a reading last; ties keep the seats' own order (C1 · C2 · CX …).
    public static func ranked<T>(_ items: [T], percent: (T) -> Double?) -> [T] {
        items.enumerated().sorted { a, b in
            switch (percent(a.element), percent(b.element)) {
            case let (x?, y?) where x != y: return x > y
            case (.some, nil): return true
            case (nil, .some): return false
            default: return a.offset < b.offset
            }
        }.map(\.element)
    }
    public static func ranked(_ seats: [Seat]) -> [Seat] { ranked(seats, percent: \.percent) }

    /// The compact card's rows: up to `limit` seats (2 in a short window, 3 otherwise), the rest counted in "+N".
    public static func compact<T>(_ items: [T], limit: Int, percent: (T) -> Double?) -> (shown: [T], more: Int) {
        let r = ranked(items, percent: percent), n = max(0, min(limit, r.count))
        return (Array(r.prefix(n)), r.count - n)
    }
    public static func compact(_ seats: [Seat], limit: Int) -> (shown: [Seat], more: Int) { compact(seats, limit: limit, percent: \.percent) }

    /// How many seats the compact card lists at a rail height: 3, or 2 when the rail is short.
    public static func compactLimit(railHeight: Double) -> Int { railHeight < shortRail ? 2 : 3 }
    /// Below this rail height the compact card lists two seats.
    public static let shortRail: Double = 600

    /// The red dot: any seat at its warn level.
    public static func warns(_ seats: [Seat]) -> Bool { seats.contains { SeatLevel.isWarn($0.percent) } }

    /// VoiceOver: "Agent consumption, C1 27%, CX 65%, GM quota unavailable" (most used first), plus the warning.
    public static func spoken(_ seats: [Seat]) -> String {
        let r = ranked(seats)
        guard !r.isEmpty else { return "Agent consumption, no seats set up" }
        let parts = r.map { s in s.percent.map { "\(s.label) \(Int($0.rounded()))%" } ?? "\(s.label) quota unavailable" }
        return (["Agent consumption"] + parts).joined(separator: ", ") + (warns(r) ? ", a seat is near its limit" : "")
    }

    /// The fill of a mini bar (0…1).
    public static func fraction(_ percent: Double?) -> Double { min(100, max(0, percent ?? 0)) / 100 }
}
