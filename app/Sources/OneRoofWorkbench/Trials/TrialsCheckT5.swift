import SwiftUI
import Observation
import OneRoofCore

// LAB-2721 · LAB-2722 · LAB-2723 · LAB-2563 · LAB-2564 · Trials T5 · the Efficacy and Coverage pages' state (design
// 08_trials § 5.8, § 5.9). Read from the stored runs only (the selected run for Efficacy and Fidelity; the latest run of
// each trial set for Coverage), made when a run is selected, so neither page runs anything. Drafting a gap writes a
// ghost scenario through the F4 draft path (`CoverageDraft`) into the project; the reference is read-only and says so.

@Observable
public final class TrialsT5State {
    public internal(set) var efficacy: EfficacyReport?
    public internal(set) var fidelity: FidelityReport?
    public internal(set) var coverage: CoverageReport?
    /// The full system map coloured by coverage heat (red never exercised, green exercised, a badge counting scenarios).
    public internal(set) var coverageMap: WorkbenchModel?
    /// Heat, or gaps only (exercised blocks dimmed).
    public var gapsOnly = false { didSet { if gapsOnly != oldValue { rebuildCanvas() } } }
    /// The last draft's result, in words.
    public internal(set) var draftMessage: String?
    public internal(set) var drafted: [String: String] = [:]
    /// Milliseconds the last computation took (efficacy + fidelity + coverage from stored runs).
    public internal(set) var computeMs: Double?

    @ObservationIgnored var map: SystemMap?
    @ObservationIgnored var project: SystemProject?
    public init() {}

    @ObservationIgnored var store: RunStore?
    @ObservationIgnored var run: StoredRun?
    @ObservationIgnored var scenarios: [Scenario] = []
    /// The page-only parts (by run, fidelity, the heat canvas) are made for this run.
    @ObservationIgnored var pagesRun: Int?

    /// What the Overview's tiles need, for the selected run: efficacy (without the by-run chart) and coverage's counters
    /// and gaps. Cheap enough for the Overview's 300 ms open; the rest waits for the Efficacy or Coverage tab.
    func refresh(project p: SystemProject?, map: SystemMap?, store: RunStore?, run: StoredRun?, listed: [StoredRunSummary]? = nil) {
        let t0 = Date()
        self.project = p; self.map = map; self.store = store; self.run = run; pagesRun = nil
        fidelity = nil; coverageMap = nil
        guard let p, let run else { efficacy = nil; coverage = nil; scenarios = []; return }
        scenarios = ScenarioCodec.load(p).scenarios
        efficacy = Efficacy.build(run: run, store: nil, project: p, scenarios: scenarios)
        // Coverage over the latest run of each trial set, the selected run standing in for its own set (not read again).
        let runs = [run] + (store.map { Coverage.latestPerSet($0, except: run.set, listed: listed) } ?? [])
        let team = TeamRegistry.load(project: p.root)
        coverage = Coverage.build(project: p, map: map, runs: runs, scenarios: scenarios, names: { w in team?.person(w)?.name ?? w })
        computeMs = Date().timeIntervalSince(t0) * 1000
    }

    /// The Efficacy and Coverage pages' own parts: right outcome by run and the comparison, fidelity, the heat canvas.
    func completePages() {
        guard let p = project, let run, pagesRun != run.number else { return }
        let t0 = Date()
        if let store, var e = efficacy {
            e.byRun = Efficacy.byRun(store: store, scenarios: scenarios)
            let upTo = e.byRun.filter { $0.run <= run.number }
            if upTo.count >= 2 { e.compare = Efficacy.compareLine(upTo[upTo.count - 1], upTo[upTo.count - 2]) }
            // Trials T7g: real and mixed points on cost against right outcome, from the newest stored runs in those modes.
            Efficacy.applyRealPoints(&e, store: store, scenarios: scenarios)
            efficacy = e
        }
        fidelity = Fidelity.build(run: run, project: p, scenarios: scenarios)
        rebuildCanvas()
        pagesRun = run.number
        computeMs = (computeMs ?? 0) + Date().timeIntervalSince(t0) * 1000
    }

    func rebuildCanvas() {
        guard let map, let c = coverage else { coverageMap = nil; return }
        coverageMap = Self.heatCanvas(map, c, gapsOnly: gapsOnly)
    }

    /// The whole map (recipes open, as the handoff's coverage board), read-only, tinted by heat.
    static func heatCanvas(_ map: SystemMap, _ c: CoverageReport, gapsOnly: Bool) -> WorkbenchModel {
        let g = map.graph()
        let wb = WorkbenchModel(graph: g, layout: map.layout(for: g), title: map.projectName, kindTag: "COVERAGE", version: "heat",
                                savedTo: "read-only", palette: [])
        wb.checks = []
        wb.editor.structureLock = "Coverage is read-only: open a recipe in the Factory to change it."
        var states: [BlockID: BlockState] = [:], tokens: [BlockID: String] = [:], heat: [BlockID: Int] = [:]
        for b in g.blocks {
            let h = c.heat[b.id]
            let n = h?.count ?? 0
            states[b.id] = n == 0 ? .error : (gapsOnly ? .dim : .lit)
            tokens[b.id] = "\(n)"
            heat[b.id] = n == 0 ? 0 : max(1, h?.level ?? 1)   // LAB-2756: red → light → dark green
        }
        wb.states = states
        wb.tokens = tokens
        wb.heat = heat
        return wb
    }

    /// Drafts a ghost for a gap and writes it into the project (`trials/scenarios/gap-….yaml`).
    func draft(_ gap: CoverageGap) {
        guard let p = project else { return }
        do {
            let (path, r) = try CoverageDraft.write(gap, project: p, map: map)
            let rel = path.hasPrefix(p.root + "/") ? String(path.dropFirst(p.root.count + 1)) : path
            drafted[gap.id] = rel
            draftMessage = "Drafted \(r.draft.scenario.id) as a ghost in \(rel): \(r.reachesGap ? "it reaches the gap" : "it starts nearby; change it to reach the gap") · \(r.outcome). It joins no trial set until you delete `ghost: true`."
        } catch {
            draftMessage = "Not drafted: " + ((error as? LocalizedError)?.errorDescription ?? "\(error)")
        }
    }
}

public extension TrialsPlaceModel {
    func draftGap(_ gap: CoverageGap) {
        t5.draft(gap)
        message = t5.draftMessage
    }

    /// LAB-2755: an Intake example as a ghost scenario.
    func draftExample(_ e: IntakeExampleSource) {
        t5.draftExample(e)
        message = t5.draftMessage
    }

    /// LAB-2755: the first trial set's missing drafts from New System answer 6.
    func draftAnswer6() {
        t5.draftAnswer6()
        message = t5.draftMessage
    }
}

extension TrialsT5State {
    /// LAB-2755 · The Intake examples a scenario can be drafted from (every intent card's examples).
    public var intakeExamples: [IntakeExampleSource] { project.map(ScenarioSources.intakeExamples) ?? [] }
    /// New System answer 6, when the project was made by New system and has it.
    public var answer6: String? { project.flatMap(ScenarioSources.answer6) }

    func draftExample(_ e: IntakeExampleSource) {
        guard let p = project else { return }
        do {
            let (path, r) = try ScenarioSources.write(e, project: p)
            let rel = path.hasPrefix(p.root + "/") ? String(path.dropFirst(p.root.count + 1)) : path
            drafted[e.id] = rel
            draftMessage = "Drafted \(r.draft.scenario.id) from the Intake example \(e.label) as a ghost in \(rel): \(r.outcome)" + (r.reachesGap ? "" : " · it does not do what the example means: look at the card")
        } catch {
            draftMessage = "Not drafted: " + ((error as? LocalizedError)?.errorDescription ?? "\(error)")
        }
    }

    func draftAnswer6() {
        guard let p = project else { return }
        do {
            let files = try ScenarioSources.draftFromAnswer6(p)
            for f in files { drafted["answer6:" + f] = f }
            draftMessage = files.isEmpty ? "Every draft from answer 6 is already in the project" : "Drafted \(files.count) ghost scenario\(files.count == 1 ? "" : "s") from answer 6: " + files.joined(separator: ", ")
        } catch {
            draftMessage = "Not drafted: " + ((error as? LocalizedError)?.errorDescription ?? "\(error)")
        }
    }
}
