import Foundation
import OneRoofCore

/// What a row, card or pane shows as the session's one-line caption (COMPONENTS CaptionLine).
struct LiveCaption: Equatable {
    enum Tone { case normal, needs, now }
    var text: String
    var tone: Tone = .normal
    var step: Int?
    var steps: Int?
    /// "Right now …": the single action in progress.
    var now: String?
    /// "caption by on-device model" / "from the terminal" (tooltip).
    var source: String = "from the terminal"
}

extension AppModel {
    /// The caption for a session: the caption engine's latest, else a status line (never invented output).
    /// ONR-138 · the stop note of a hosted run, re-read at most every 3 s per run.
    private static var hostedStops: [String: (Date, String?)] = [:]
    static func hostedStop(record: String, now: Date = Date()) -> String? {
        if let c = hostedStops[record], now.timeIntervalSince(c.0) < 3 { return c.1 }
        let m = HostedStop.message(FileManager.default.contents(atPath: HostedStop.path(record: record)))
        hostedStops[record] = (now, m)
        return m
    }

    func caption(for item: BoardItem) -> LiveCaption {
        // A session that has ended says so, whatever its last live caption was ("Idle <1m" under Exited before).
        if item.status == .exited { return LiveCaption(text: "Exited") }
        // ONR-138: an open-weight run the provider refused (or that hit its budget) says so instead of "Idle".
        if item.status != .running, let rec = item.session.hostedLaunch?.recordPath, let stop = Self.hostedStop(record: rec) {
            return LiveCaption(text: stop, tone: .needs)
        }
        // LAB-2922: the program said what it is doing (OSC 7501): its own words beat a guessed caption.
        if let p = lastSnapshotSessions[item.liveAgent ?? ""]?.program, let line = Self.programCaption(p) {
            return LiveCaption(text: line, tone: p.state == .blocked ? .needs : .normal, source: "reported by " + (p.app ?? "the program"))
        }
        if let c = captions[item.id] { return c }
        let s = item.session
        switch item.status {
        case .needsYou: return LiveCaption(text: "Needs you", tone: .needs)
        case .planned, .next:
            let first = s.objective.isEmpty ? s.openingMessage : s.objective
            return LiveCaption(text: first.isEmpty ? (item.status == .next ? "Up next" : "Planned") : String(first.prefix(90)))
        case .exited: return LiveCaption(text: "Exited")
        case .doNotUse: return LiveCaption(text: "Parked · do not use")
        default:
            if !s.agent.isAgent { return LiveCaption(text: (s.launchDirectory as NSString).abbreviatingWithTildeInPath) }
            return LiveCaption(text: item.title ?? "no caption yet")
        }
    }
}

extension AppModel {
    /// LAB-2922: "Running tests · 42%" from a program's OSC 7501 record; nil when it gave no words and no progress.
    static func programCaption(_ p: ProgramStatusRecord) -> String? {
        let words = p.message ?? p.title
        let pct = p.progress.map { "\($0)%" }
        switch (words, pct) {
        case let (w?, p?): return w + " · " + p
        case let (w?, nil): return w
        case let (nil, p?): return (p == "100%" ? "Finishing" : "Working") + " · " + p
        default: return nil
        }
    }

    /// "2:00 AM" for a session scheduled tonight / nightly (S09 When, Schedules engine); nil otherwise.
    func scheduleLabel(_ item: BoardItem) -> String? { schedules[item.id] }
}
