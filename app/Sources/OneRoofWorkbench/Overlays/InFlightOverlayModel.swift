import SwiftUI
import Observation
import OneRoofCore

// LAB-2525 / LAB-2628 · V2 F7 · The In flight overlay's state (design reference V2 § 12.2, D35: an overlay on the same
// canvas, the F4 Rehearse pattern). It reads one `InFlightSource` (the emulator's case store, or the Factory's builder
// runs), places each live case on a block, and writes the two hooks F1 left for overlays: `tokens` (the case id, with
// `· r2` for a send-back round, `+N` when several sit at one block) and `states` (`wait` on a gate a person must answer).
// The stage tiles, the budget arcs, the inline gate answers and the inspector read this model.
//
// Cost when idle: `poll()` reads only the source's fingerprint (one `GET /audit?limit=1` on the emulator, a string over
// the runs for the Factory); the snapshot is read only when the fingerprint changed. The poll loop backs off from
// `fastInterval` to `idleInterval` after three unchanged polls and stops when the overlay is turned off.

@Observable
public final class InFlightOverlayModel {
    public let source: InFlightSource
    /// The recipe this canvas shows (nil: every case, the system map).
    public let recipe: String?
    /// A case → its block on this canvas, nil when it is not on it.
    @ObservationIgnored let place: (InFlightCase) -> BlockID?
    @ObservationIgnored let spanBlock: (InFlightSpan) -> BlockID?

    public private(set) var snapshot = InFlightSnapshot()
    public private(set) var tiles: [InFlightTile] = []
    /// The last refusal or error (a decision the emulator refused, a source that cannot be read).
    public private(set) var message: String?
    /// Who answers gates from the canvas (the decision's `reviewer`).
    public var reviewer = "owner"
    /// The case the inspector shows notes for (a token click or the first waiting case).
    public var focused: String?
    /// A note per case, sent with Change… (and with any answer when filled in).
    public var notes: [String: String] = [:]
    /// The answer card under each waiting gate (§ 12.2). The system map turns it off: at map scale the cards cover the
    /// graph, so its gates are answered from the inspector's WAITING ON YOU list and the run bar.
    public var inlineAnswers = true

    // Cost counters (read by the idle test and the notes).
    public private(set) var polls = 0
    public private(set) var reads = 0
    @ObservationIgnored public private(set) var lastFingerprint: String?
    @ObservationIgnored weak var workbench: WorkbenchModel?
    @ObservationIgnored var loop: Task<Void, Never>?
    @ObservationIgnored var unchanged = 0
    @ObservationIgnored public var fastInterval: Double = 1
    @ObservationIgnored public var idleInterval: Double = 5

    public init(source: InFlightSource, recipe: String?, place: @escaping (InFlightCase) -> BlockID?, spanBlock: @escaping (InFlightSpan) -> BlockID?) {
        self.source = source; self.recipe = recipe; self.place = place; self.spanBlock = spanBlock
    }

    deinit { loop?.cancel() }

    // MARK: What the canvas shows

    /// The cases on this canvas, oldest first.
    public var cases: [InFlightCase] { snapshot.cases.filter { place($0) != nil } }
    /// Cases waiting on a person on this canvas, oldest first.
    public var waiting: [InFlightCase] { cases.filter(\.waitsOnPerson) }
    public func cases(at block: BlockID) -> [InFlightCase] { cases.filter { place($0) == block } }
    public func block(of c: InFlightCase) -> BlockID? { place(c) }
    public var focusedCase: InFlightCase? { cases.first { $0.id == focused } ?? waiting.first ?? cases.first }
    /// No case over its round limit / budget (the run bar's last words).
    public var overLimit: [InFlightCase] { cases.filter { ($0.budgetUsed ?? 0) > 1 } }
    public var recent: InFlightRecent? { recipe.flatMap { snapshot.recent[$0] } }

    /// "2 in flight · 1 waiting on you".
    public var summary: String { "\(cases.count) in flight · \(waiting.count) waiting on you" }
    public var budgetLine: String {
        var s = String(format: "budget used today $%.2f", snapshot.dollarsToday)
        if let d = snapshot.dailyBudget { s += " of $" + InFlightFormat.money(d) }
        return s
    }

    // MARK: Reading the source

    /// One poll: the fingerprint, and the snapshot only when it changed. Returns whether it changed.
    @discardableResult
    public func poll() -> Bool {
        polls += 1
        let f = source.fingerprint()
        guard f != lastFingerprint else { unchanged += 1; return false }
        lastFingerprint = f
        unchanged = 0
        reload()
        return true
    }

    /// Reads the snapshot now and writes the canvas.
    public func reload() {
        reads += 1
        do { snapshot = try source.snapshot(); message = nil } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
        }
        if let wb = workbench {
            tiles = InFlightTiles.of(wb.graph, cases: cases, spans: snapshot.spans.filter { s in recipe == nil || s.recipe == recipe }, place: place, spanBlock: spanBlock)
        }
        if let f = focused, !cases.contains(where: { $0.id == f }) { focused = nil }
        apply()
    }

    /// Polls on the main actor until stopped: every `fastInterval` while things move, every `idleInterval` after three
    /// unchanged polls.
    public func startPolling() {
        loop?.cancel()
        loop = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.poll()
                let wait = self.unchanged >= 3 ? self.idleInterval : self.fastInterval
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            }
        }
    }

    public func stopPolling() { loop?.cancel(); loop = nil }
    public var isPolling: Bool { loop != nil }

    // MARK: Answering a gate on the canvas (§ 12.2: Approve / Change… / Cancel)

    /// Answers the gate `c` waits at; the case goes on (the emulator's `decide()`, the Factory's `answerGate`), and the
    /// canvas reads the source again at once.
    @discardableResult
    public func answer(_ c: InFlightCase, _ a: String) -> Bool {
        guard let g = c.gate else { message = "\(c.label) is not waiting at a gate"; return false }
        do {
            try source.answer(caseId: c.id, gate: g, answer: a, note: notes[c.id], reviewer: reviewer)
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            workbench?.announce("Could not answer: \(message ?? "")")
            return false
        }
        notes[c.id] = nil
        message = nil
        lastFingerprint = nil
        unchanged = 0
        poll()
        let now = snapshot.cases.first { $0.id == c.id }
        let whereNow = now.flatMap { place($0) }.map { "now at \($0)" } ?? "done"
        workbench?.announce("\(c.label): \(a) at \(g). \(whereNow).")
        return true
    }

    /// "Approve", "Change…", "Cancel" (an answer that needs words carries an ellipsis).
    public static func buttonTitle(_ a: String) -> String {
        let t = a.prefix(1).uppercased() + a.dropFirst()
        return ["change", "correct"].contains(a) ? t + "…" : t
    }

    // MARK: Writing the canvas

    func apply() {
        guard let wb = workbench else { return }
        var tokens: [BlockID: String] = [:], states: [BlockID: BlockState] = [:]
        var byBlock: [BlockID: [InFlightCase]] = [:]
        for c in cases { if let b = place(c) { byBlock[b, default: []].append(c) } }
        for (b, cs) in byBlock {
            tokens[b] = cs.count == 1 ? cs[0].token : "\(cs[0].token) +\(cs.count - 1)"
            if cs.contains(where: \.waitsOnPerson) { states[b] = .wait }
        }
        wb.tokens = tokens
        wb.states = states
    }
}

// MARK: The hook on the workbench (additive, as F4's Rehearse: F3's Factory "In flight" tab and the system map host it)

public extension WorkbenchModel {
    /// True while the In flight overlay is on.
    var isInFlight: Bool { inFlight != nil }

    /// Turns In flight on for this canvas. A recipe canvas (the default) shows its recipe's cases at their own block
    /// ids; `systemMap: true` shows every case at its map id (`SystemMap.mapId`, a collapsed recipe's block when its
    /// frame is collapsed). Rehearse goes off. `poll: false` leaves polling to the caller (tests, snapshots).
    @discardableResult
    func startInFlight(source: InFlightSource, systemMap: Bool = false, poll: Bool = true) -> InFlightOverlayModel {
        stopRehearse()
        inFlight?.stopPolling()
        let recipe = systemMap ? nil : (graph.settings["recipe"]?.string ?? title)
        let model = InFlightOverlayModel(
            source: source, recipe: recipe,
            place: { [weak self] c in
                guard let self, let b = c.block else { return nil }
                if systemMap {
                    let id = SystemMap.mapId(traceBlock: b, recipe: c.recipe)
                    if self.graph.block(id) != nil { return id }
                    if let r = c.recipe, self.graph.block(SystemMap.collapsedId(r)) != nil { return SystemMap.collapsedId(r) }
                    return nil
                }
                return c.recipe == recipe && self.graph.block(b) != nil ? b : nil
            },
            spanBlock: { [weak self] s in
                guard let self else { return nil }
                let id = systemMap ? SystemMap.mapId(traceBlock: s.block, recipe: s.recipe) : s.block
                return self.graph.block(id) != nil ? id : nil
            })
        model.workbench = self
        inFlight = model
        model.poll()
        if poll { model.startPolling() }
        announce("In flight: " + model.summary)
        return model
    }

    /// Back to designing: stops polling, clears tokens and states.
    func stopInFlight() {
        guard let f = inFlight else { return }
        f.stopPolling()
        inFlight = nil
        guard rehearse == nil else { return }   // Rehearse owns the states and tokens now
        states = [:]; tokens = [:]
        announce("Back to designing")
    }
}
