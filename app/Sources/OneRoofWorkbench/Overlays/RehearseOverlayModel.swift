import SwiftUI
import Observation
import OneRoofCore

// LAB-2522 / LAB-2616 · V2 F4 · The Rehearse overlay's state (design reference V2 § 12.1, D34: an overlay on the same
// canvas). It holds one `RehearseSession` (the recipe, its scenarios as chips, the blockers) and the rehearsal being
// stepped. Every rehearsal comes from `RehearseSession.rehearse`, the function `roof trials rehearse` calls, so the
// overlay's step model and the CLI's JSON are one value (`RehearseOverlayTests`).
//
// What it writes to the workbench: `states` (dim, lit, wait, error) and `tokens` (the sample number on the current
// block), the two hooks F1 left for Rehearse. The lit wires, their chips and the ghosted expectation are drawn by
// `RehearseCanvasLayer` from this model. The host (F3's Factory Build mode, or the toolbar's Rehearse button) calls
// `WorkbenchModel.startRehearse(project:)` and `stopRehearse()`; nothing else in the workbench changes.

@Observable
public final class RehearseOverlayModel {
    public struct Chip: Identifiable, Equatable, Sendable {
        public var id: ScenarioID
        /// `r01`, or the scenario id for a variant.
        public var label: String
        /// The expected outcome: routed · review · person · refused · finished.
        public var outcome: String
        public var ghost: Bool
        /// nil until rehearsed; then whether it matched its scenario.
        public var matched: Bool?
    }

    public let session: RehearseSession
    public private(set) var chips: [Chip]
    public private(set) var selected: ScenarioID?
    public private(set) var rehearsal: Rehearsal?
    /// The current step (0-based) of `rehearsal`.
    public private(set) var cursor = 0
    /// The last "Make this a scenario" draft and what happened to it.
    public private(set) var draft: ScenarioDraft?
    public private(set) var draftMessage: String?
    /// LAB-2687: how strict "Make this a scenario" is (outcome only by default; full pins the path and budget).
    public var draftLevel: DraftLevel = .outcome
    @ObservationIgnored weak var workbench: WorkbenchModel?
    @ObservationIgnored private var cache: [ScenarioID: Rehearsal] = [:]

    public init(session: RehearseSession) {
        self.session = session
        chips = session.scenarios.map {
            Chip(id: $0.id, label: Rehearse.chip($0), outcome: Rehearse.outcomeLabel($0.expect.outcome), ghost: $0.extra["ghost"]?.bool == true, matched: nil)
        }
    }

    /// Why Rehearse is off (ghost blocks, error problems): shown instead of the chips; nothing runs.
    public var blockers: [String] { session.blockers }
    public var isRefused: Bool { !session.blockers.isEmpty }
    public var current: RehearsalStep? { rehearsal.flatMap { $0.steps.indices.contains(cursor) ? $0.steps[cursor] : nil } }
    public var atStart: Bool { cursor == 0 }
    public var atEnd: Bool { rehearsal.map { cursor >= $0.steps.count - 1 } ?? true }
    /// The step a block ran as, the latest one up to the cursor (what the inspector shows for a selected block).
    public func step(for block: BlockID) -> RehearsalStep? {
        rehearsal?.steps.prefix(cursor + 1).last { $0.block == block } ?? rehearsal?.steps.last { $0.block == block }
    }

    // MARK: Driving it

    /// Picks a chip (or any scenario by id or sample): rehearses it and stands on its first step.
    public func pick(_ key: String) {
        guard !isRefused else { return }
        guard let r = rehearse(key) else { return }
        selected = r.scenario
        rehearsal = r
        cursor = 0
        draft = nil; draftMessage = nil
        apply()
        workbench?.announce("Rehearsing \(r.chip): \(r.steps.count) steps. " + describe(r.steps[0]))
    }

    /// Shows a rehearsal made elsewhere (Scenarios' Replay, § 22.12: "RehearseOverlay fed a ScenarioRun"), at its start.
    public func load(_ r: Rehearsal) {
        selected = r.scenario
        rehearsal = r
        cursor = 0
        draft = nil; draftMessage = nil
        apply()
    }

    public func stepForward() { move(to: cursor + 1) }
    public func stepBack() { move(to: cursor - 1) }
    /// To the last step of the current sample.
    public func toEnd() { if let r = rehearsal { move(to: r.steps.count - 1) } }

    /// Jumps to a step (a click in the step list).
    public func move(to i: Int) {
        guard let r = rehearsal else { return }
        let n = min(max(0, i), r.steps.count - 1)
        guard n != cursor else { return }
        cursor = n
        apply()
        workbench?.announce(describe(r.steps[n]))
    }

    /// "Run all N": rehearses every chip, marks each ✓ or ✕, and leaves the selected one (else the first) at its end.
    public func runAll() {
        guard !isRefused else { return }
        for c in chips { _ = rehearse(c.id) }
        if selected == nil, let first = chips.first { pick(first.id) }
        toEnd()
        let ok = chips.filter { $0.matched == true }.count
        workbench?.announce("Rehearsed \(chips.count) samples: \(ok) match, \(chips.count - ok) do not.")
    }

    @discardableResult
    func rehearse(_ key: String) -> Rehearsal? {
        let id = session.scenario(key)?.id ?? key
        if let r = cache[id] { return r }
        guard let r = try? session.rehearse(key) else { workbench?.message = "No scenario \(key) for \(session.recipe)"; return nil }
        cache[r.scenario] = r
        if let i = chips.firstIndex(where: { $0.id == r.scenario }) { chips[i].matched = r.matches }
        return r
    }

    func describe(_ s: RehearsalStep) -> String {
        var line = "Step \(s.n): \(s.name), \(s.tag)"
        if let r = s.result { line += ", \(r)" }
        if let h = s.hops.first { line += ". Wire to \(h.to) when \(h.chip)" }
        if s.diverges { line += ". Diverges from the scenario here" }
        return line
    }

    // MARK: Expected vs actual (what the canvas layer draws)

    /// Blocks lit so far.
    public var litBlocks: Set<BlockID> { rehearsal?.litBlocks(through: cursor) ?? [] }
    /// Wires fired so far, in order (the last is the one that just fired).
    public var firedHops: [RehearsalHop] { rehearsal?.firedHops(through: cursor) ?? [] }
    /// The scenario's expectation: ghosted under the actual path.
    public var expectedBlocks: [BlockID] { rehearsal?.expected.blocks ?? [] }
    public var expectedWires: [WireID] { rehearsal?.expected.wires ?? [] }
    /// LAB-2739: draw the actual path red after the divergence (Trials' Failure replayed). Off by default, so
    /// Rehearse looks as it did.
    public var redAfterDivergence = false
    /// How many fired wires come before the divergence (the rest are "after it"); nil when there is none or the option
    /// is off.
    public var hopsBeforeDivergence: Int? {
        guard redAfterDivergence, let r = rehearsal, let d = r.divergence else { return nil }
        return r.steps.prefix(max(0, d.step - 1)).flatMap(\.hops).filter(\.onGraph).count
    }
    /// The divergent block, once the cursor has reached it.
    public var divergentBlock: BlockID? {
        guard let d = rehearsal?.divergence, cursor >= d.step - 1 else { return nil }
        return d.block
    }

    /// The token on the current block: the sample's number (`01` for r01), as § 5.2 draws it.
    public var token: String {
        guard let r = rehearsal else { return "" }
        let digits = r.chip.drop { !$0.isNumber }.prefix { $0.isNumber }
        return digits.isEmpty ? String(r.chip.prefix(3)) : String(digits)
    }

    /// Writes the block states and the token for the cursor.
    func apply() {
        guard let wb = workbench else { return }
        guard let r = rehearsal, !isRefused else { wb.states = [:]; wb.tokens = [:]; return }
        var states: [BlockID: BlockState] = [:]
        let lit = r.litBlocks(through: cursor)
        for b in wb.graph.blocks { states[b.id] = lit.contains(b.id) ? .lit : .dim }
        if let s = current, s.phase != .intake {
            states[s.block] = s.tag == "waits" ? .wait : .lit
        }
        if let d = divergentBlock { states[d] = .error }
        wb.states = states
        var tokens: [BlockID: String] = [:]
        if let s = current, s.phase != .intake, wb.graph.block(s.block) != nil { tokens[s.block] = token }
        else if let first = r.steps.dropFirst().first, wb.graph.block(first.block) != nil { tokens[first.block] = token }
        wb.tokens = tokens
    }

    // MARK: Make this a scenario (H5d)

    /// Drafts a ghost scenario from the current rehearsal and saves it into the project's `trials/scenarios/` folder when the
    /// project is writable; a reference keeps the draft here to copy (`draft.yaml`).
    @discardableResult
    public func makeScenario(write: Bool = true) -> ScenarioDraft? {
        guard let r = rehearsal else { return nil }
        // LAB-2767 · a run replay feeds this overlay a run record: it drafts nothing (the button is hidden too).
        if let wb = workbench, wb.isReplayingRun {
            draftMessage = "A replayed run is a record, not a scenario: draft one from a sample in Rehearse."
            return nil
        }
        do {
            let d = try session.draft(r.scenario, rehearsal: r, level: draftLevel)
            draft = d
            if write {
                do {
                    try session.write(d)
                    draftMessage = "Saved \(d.file) as a ghost scenario: the suite skips it until you delete `ghost: true`."
                } catch {
                    draftMessage = ((error as? LocalizedError)?.errorDescription ?? "\(error)") + ". The draft is below to copy."
                }
            } else {
                draftMessage = "Drafted \(d.file) (not saved)."
            }
            workbench?.announce(draftMessage ?? "")
            return d
        } catch {
            draftMessage = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            return nil
        }
    }
}

// MARK: The hook on the workbench (additive: F3's Factory Build mode hosts it)

public extension WorkbenchModel {
    /// True while the Rehearse overlay is on.
    var isRehearsing: Bool { rehearse != nil }

    /// The system project the definition lives in (`<project>/recipes/<file>`), when it was opened from a file.
    var rehearseProjectRoot: String? { definitionURL.map { ViewStateStore.project(for: $0).path } }

    /// Turns the Rehearse overlay on for this recipe in `project` (default: the definition's project). The canvas's
    /// graph decides the blockers (its ghosts included); the run itself is the saved files on a fresh emulator.
    @discardableResult
    func startRehearse(project: String? = nil, pick key: String? = nil) -> RehearseOverlayModel? {
        guard let root = project ?? rehearseProjectRoot else {
            message = "Rehearse needs the recipe's project folder"; messageIsWarning = false
            return nil
        }
        let recipe = graph.settings["recipe"]?.string ?? title
        let session: RehearseSession
        do { session = try RehearseSession.open(projectRoot: root, recipe: recipe, graph: graph, ghosts: layout.ghosts) } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"; messageIsWarning = false
            return nil
        }
        let r = RehearseOverlayModel(session: session)
        r.workbench = self
        rehearse = r
        if r.isRefused {
            announce("Rehearse is off: " + r.blockers.joined(separator: ". "))
        } else if let k = key ?? r.chips.first?.id {
            r.pick(k)
        }
        return r
    }

    /// Back to designing: clears the overlay's states and tokens.
    func stopRehearse() {
        guard rehearse != nil else { return }
        rehearse = nil
        states = [:]; tokens = [:]
        announce("Back to designing")
    }

    /// The canvas changed since the rehearsal opened (an edit while rehearsing): the overlay offers to rehearse again.
    var rehearseIsStale: Bool { rehearse.map { $0.session.graph != graph } ?? false }

    /// Rehearse again on the current canvas, keeping the selected sample and step.
    func rehearseAgain() {
        let key = rehearse?.selected, at = rehearse?.cursor ?? 0, root = rehearse?.session.project.root
        stopRehearse()
        if let r = startRehearse(project: root, pick: key) { r.move(to: at) }
    }
}
