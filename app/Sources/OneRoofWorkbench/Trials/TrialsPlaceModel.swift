import SwiftUI
import Observation
import OneRoofCore

// LAB-2558 · LAB-2703 · LAB-2559 · LAB-2561 · Trials T1 · the Trials place's state (design 08_trials § 2, § 5.1, § 5.6,
// § 5.7). One model per open project: the stored runs (T0l), the selected run, its Overview and run facts, the system
// map coloured by that run (F7's map, every recipe collapsed), and a failure replayed on the map through F4's overlay
// model (`RehearseOverlayModel.load(_:)` fed a `TrialReplay`'s steps in map ids). Nothing here runs a scenario except
// Run all / Re-run failed, which store a new run the same way `roof trials run` does.

/// The ten tabs in the handoff's order. Check: Overview, Runs, Efficacy, Coverage, Impact. Build: Rig, Scenarios, Cast,
/// Suites, Faults (§ 1.3). Tabs a later phase brings say which.
public enum TrialsTab: String, CaseIterable, Identifiable, Sendable {
    case overview, rig, scenarios, cast, suites, runs, efficacy, coverage, faults, impact
    /// ONR-89 · Run: the QA plans and their runs' results.
    case plans, results
    public var id: String { rawValue }
    public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    public var mode: PlaceMode {
        if [.plans, .results].contains(self) { return .run }
        return [.rig, .scenarios, .cast, .suites, .faults].contains(self) ? .build : .check
    }
    /// nil: built now; else the Trials phase that brings it.
    public var comes: String? {
        switch self {
        case .overview, .runs, .cast, .rig, .efficacy, .coverage, .suites, .faults, .plans, .results: return nil
        case .scenarios: return nil   // Trials T2e (ScenarioWorkbenchPage, LAB-2562)
        case .impact: return nil   // Trials T4 (ImpactPage)
        }
    }
    /// What the tab will answer (§ 5's table), shown on its placeholder.
    public var answers: String {
        switch self {
        case .overview: return "Does the whole system still work, and how well?"
        case .rig: return "What is the system under test, and do its parts fit? The system map as the canvas, with lanes for cast, stand-ins and sources, and X1–X12 on its wires."
        case .scenarios: return "What story must the system handle? Given / When / Then, the expected path and its probes, Graph | Text with one undo."
        case .cast: return "Who answers at each gate, and how? One card per person, rules that match top to bottom, timing on the virtual clock."
        case .suites: return "Which scenarios run when, and what do they hold back? Columns of scenario cards and the trigger → set → hold graph."
        case .runs: return "What happened in this run, and where did it fail?"
        case .efficacy: return "How well does the system work, and how sure are we? Four kinds of right, each with n and a Wilson interval."
        case .coverage: return "What does no scenario exercise? Blocks, wires, intents, gate answers, cast rules and fault kinds, with gaps to draft."
        case .faults: return "Does the system fail safe? Drag a fault onto a block, say what safe means, read safe or unsafe."
        case .impact: return "What did this one change do to the whole system? Better, worse, changed or same per scenario, before you save."
        case .plans: return "What should be tested in One Roof itself? A plan's scenarios, tied to a project, an initiative and issues, run as a new session."
        case .results: return "What did the tester find? Each run's results by scenario, filtered by project, initiative, plan and area."
        }
    }
    /// Check opens the Overview; Build opens its first built tab (Cast while Rig and Scenarios are still to come, T2g).
    public static func first(_ m: PlaceMode) -> TrialsTab {
        switch m {
        case .check: return .overview
        case .build: return allCases.first { $0.mode == .build && $0.comes == nil } ?? .rig
        case .run: return .plans
        }
    }
}

/// What "Open in its place" asks the host to open.
public struct TrialsOpenRequest: Equatable, Sendable {
    public enum Target: String, Sendable { case intake, factory }
    public var target: Target
    public var recipe: String?
    /// The recipe's own block id, or the intake step id (`intake.intent_scoring`).
    public var block: String?
    public var definition: URL?
    /// LAB-2739: for Intake, the intent and use case the replay points at, so Intake Build selects them (F5's `focus`).
    public var intent: String? = nil
    public var useCase: String? = nil
}

@Observable
public final class TrialsPlaceModel {
    public typealias ReplayShows = TrialReplay.Shows

    public var tab: TrialsTab = .overview {
        didSet {
            if tab == .cast && castPageModel == nil { _ = castPage }
            if tab == .rig { openRig() }
            if tab == .efficacy || tab == .coverage { t5.completePages() }   // Trials T5: by run, fidelity, heat canvas
            if tab == .impact { openImpact() }   // Trials T4b
            if tab == .suites { _ = suitesPage }   // Trials T3b
            if tab == .scenarios { _ = scenariosPage }   // Trials T2e
            if tab == .faults { faults.open(project: project, store: store, selected: run) }   // Trials T6b
        }
    }
    /// Check | Build: switching jumps to the mode's first tab; a tab's mode is the mode (§ 1.3).
    public var mode: PlaceMode {
        get { tab.mode }
        set { if newValue != tab.mode { tab = .first(newValue) } }
    }

    /// ONR-89 · QA › Run's model, given by the app (it starts the sessions).
    public var qaRun: QARunModel?

    public let projectRoot: String
    public private(set) var project: SystemProject?
    public private(set) var map: SystemMap?
    public private(set) var store: RunStore?
    public private(set) var runs: [StoredRunSummary] = []
    public private(set) var run: StoredRun?
    public private(set) var previous: StoredRun?
    public private(set) var overview: TrialsOverview?
    /// The system map, recipes collapsed, coloured by the selected run (green passed, red failed here, a badge per block).
    public private(set) var heatMap: WorkbenchModel?
    public private(set) var replay: TrialReplay?
    public private(set) var replayCanvas: WorkbenchModel?
    public private(set) var replayShows: ReplayShows = .both
    /// Path only (the blocks either path crossed) or the whole map.
    public private(set) var replayWholeMap = false
    /// Runs page: the outcome diff against the run before.
    public var comparing = false
    public var message: String?
    public private(set) var isRunning = false
    /// Milliseconds the last open took (project, map, stored run, overview, coloured map).
    public private(set) var openMs: Double?
    public var acceptNote = ""
    /// Trials T2b (LAB-2706): the Rig tab's model, built the first time the tab opens (RigWorkbenchModel.swift).
    public private(set) var rig: RigWorkbenchModel?
    public private(set) var acceptOutput: [String] = []
    /// Trials T2g: the Cast page (made on first use, kept while the place is open).
    public private(set) var castPageModel: CastPageModel?
    /// Trials T5: Efficacy, Fidelity and Coverage for the selected run (TrialsCheckT5.swift).
    public let t5 = TrialsT5State()
    /// Trials T4b: the Impact page (made on first use; reloaded each time the tab opens, so it shows the newest change).
    public private(set) var impactPageModel: ImpactPageModel?
    /// Trials T3b: the Suites page (made on first use, reloaded with the place).
    public private(set) var suitesPageModel: SuitesPageModel?
    /// Trials T2e (LAB-2562): the scenario workbench (made on first use, kept while the place is open).
    public private(set) var scenariosPageModel: ScenarioWorkbenchPageModel?
    /// Trials T3f: who signs an acceptance (a team.yaml id).
    public var acceptSigner = ""
    /// Trials T6b: the Faults workbench (FaultsWorkbench.swift), read when the tab opens.
    public let faults = FaultsWorkbenchState()
    public internal(set) var isRunningFaults = false

    /// The host opens a block in Intake or the Factory (the app sets it).
    @ObservationIgnored public var onOpen: ((TrialsOpenRequest) -> Void)?
    /// The one sentence's links: "evals", "trials", "factory".
    @ObservationIgnored public var onPlace: ((String) -> Void)?
    @ObservationIgnored let base: String
    @ObservationIgnored let now: () -> Date

    public init(projectRoot: String, base: String = RunStore.defaultBase, now: @escaping () -> Date = Date.init) {
        self.projectRoot = projectRoot; self.base = base; self.now = now
    }

    // MARK: Loading

    /// Reads the project, its map and its stored runs, and opens the newest run.
    public func load() {
        let t0 = Date()
        do {
            let p = try SystemProject.load(projectRoot)
            project = p
            store = RunStore(project: p, base: base)
            map = try? SystemMap.load(project: p)
        } catch {
            message = "No system project at \(projectRoot): " + ((error as? LocalizedError)?.errorDescription ?? "\(error)")
            return
        }
        runs = store?.list() ?? []
        if let n = runs.first?.number { select(n) } else { run = nil; overview = nil; heatMap = nil; rig?.load(project: project, run: nil, map: map) }
        openMs = Date().timeIntervalSince(t0) * 1000
        suitesPageModel?.load()   // Trials T3b
    }

    /// Opens one stored run: its Overview, its facts and the map coloured by it.
    public func select(_ n: Int) {
        guard let store else { return }
        do { run = try store.load(n) } catch { message = (error as? LocalizedError)?.errorDescription; return }
        // Trials T3g (LAB-2716): the previous run is only compared against (the banner, the Runs page's outcome diff), so
        // it is read without its evidence; the run list is passed on rather than read again.
        previous = store.previous(n, evidence: false)
        guard let run else { return }
        var ov = TrialsOverview.build(run: run, previous: previous, map: map, allRuns: runs, now: now())
        t5.refresh(project: project, map: map, store: store, run: run, listed: runs)   // Trials T5: the live tiles, Efficacy, Coverage
        ov.applyT5(efficacy: t5.efficacy, coverage: t5.coverage)
        // Trials T6c: the nightly Faults set feeds the safe-under-faults tile when the selected run ran no fault story.
        if !run.scenarios.contains(where: { $0.tags.contains("fault") }) {
            ov.applyFaults(from: runs.prefix(12).compactMap { try? store.load($0.number) }, selected: run)
        }
        overview = ov
        if tab == .efficacy || tab == .coverage { t5.completePages() }
        heatMap = map.map { Self.heatCanvas($0, ov.heat) }
        if let r = replay, run.scenario(r.scenario) == nil { closeReplay() }
        castPageModel?.runChanged(run)
        rig?.load(project: project, run: run, map: map)
    }

    /// Builds the Rig tab's board (once; a new stored run or a reload rebuilds it).
    public func openRig() {
        guard rig?.board == nil else { return }
        let m = rig ?? RigWorkbenchModel(projectRoot: projectRoot)
        rig = m
        m.load(project: project, run: run, map: map)
    }

    /// The collapsed map as a read-only canvas, coloured by `heat`.
    static func heatCanvas(_ map: SystemMap, _ heat: [String: BlockHeat]) -> WorkbenchModel {
        let collapsed = Set(map.recipes.map(\.id))
        let g = map.graph(collapsed: collapsed)
        let wb = WorkbenchModel(graph: g, layout: map.layout(collapsed: collapsed, for: g), title: map.projectName, kindTag: "TRIALS",
                                version: "last run", savedTo: "read-only", palette: [])
        wb.checks = []
        wb.editor.structureLock = "The QA map is read-only: open a recipe in the Factory to change it."
        var states: [BlockID: BlockState] = [:], tokens: [BlockID: String] = [:]
        for b in g.blocks {
            let h = heat[b.id]
            states[b.id] = h?.state ?? .dim
            if let n = h?.scenarios, n > 0 { tokens[b.id] = "\(n)" }
        }
        wb.states = states
        wb.tokens = tokens
        return wb
    }

    public var latest: StoredRunSummary? { runs.first }
    public var failing: [StoredScenario] { run?.scenarios.filter { $0.failed || $0.result == "changed" } ?? [] }

    // MARK: Running

    /// Runs every scenario (or only `ids`) all-mock off the main thread, stores the run and opens it.
    /// Trials T2g: `cast` runs with the Cast page's rules (saved or not); `asker` lets a paused gate ask the owner (the
    /// scenarios then run one at a time).
    public func runAll(only ids: [ScenarioID]? = nil, trigger: String = "app · Run all", wait: Bool = false, cast: Cast? = nil, asker: CastAsker? = nil,
                       set setName: String? = nil, done: (() -> Void)? = nil) {
        guard let p = project, let store, !isRunning else { return }
        isRunning = true
        message = ids == nil || trigger.hasPrefix("app · Run all") ? "Running every scenario…" : "Re-running \(ids!.count) failed scenario(s)…"
        let work = { [weak self] in
            let loaded = ScenarioCodec.load(p)
            let chosen = ids.map { want in loaded.scenarios.filter { want.contains($0.id) } } ?? loaded.scenarios
            var runner = ScenarioRunner(project: p)
            if let cast { runner.cast = cast }
            if let asker { runner.asker = asker; runner.parallel = false }
            var suite = runner.run(chosen)
            if ids == nil { suite.problems = loaded.problems }
            Baselines.compare(&suite, project: p)
            let stored = try? store.store(suite, project: p, scenarios: loaded.scenarios, trigger: trigger, set: setName ?? ids.map { "only " + $0.joined(separator: ",") } ?? "all")
            let finish = {
                guard let self else { return }
                self.isRunning = false
                self.runs = store.list()
                if let s = stored { self.select(s.number); self.message = "Run #\(s.number): \(s.score) · \(s.failed) failed · \(s.changed) changed" }
                else { self.message = "The run finished but could not be stored in \(store.folder)" }
                done?()
            }
            if Thread.isMainThread { finish() } else { DispatchQueue.main.async(execute: finish) }
        }
        if wait { work() } else { DispatchQueue.global(qos: .userInitiated).async(execute: work) }
    }

    /// LAB-2753 · The Overview's Run all: every scenario, and when the cast (the Cast page's draft, else
    /// `trials/cast.yaml`) has someone set to Pause and ask me or Record my answers, the run pauses at their gates and
    /// asks on the Cast page (the tab opens when the first question comes), exactly as the Cast page's own paused run.
    /// `answer` answers at once (tests). With nobody pausing it is the plain Run all.
    public func runAllFromOverview(wait: Bool = false, answer: ((CastQuestion) -> String?)? = nil, done: (() -> Void)? = nil) {
        guard let p = project, !isRunning else { return }
        let cast = castPageModel?.doc ?? CastDocument.load(p).doc
        guard cast.people.contains(where: { $0.mode != .script }), let c = castPage else {
            runAll(wait: wait, done: done)
            return
        }
        let all = ScenarioCodec.load(p).scenarios.map(\.id)
        let names = c.asking.map(c.name).joined(separator: ", ")
        c.runPaused(all, wait: wait, answer: answer, trigger: "app · Run all (pauses for \(names))", done: done)
    }

    /// The Cast page for this project (made once).
    /// Trials T4b: opens the Impact page on the newest pending change (a Build place's, else what git sees).
    public func openImpact(sync: Bool = false) {
        if impactPageModel == nil {
            let m = ImpactPageModel(projectRoot: projectRoot, storeBase: base, now: now)
            // Trials T3f: Impact's Save and accept is signed with a team.yaml id (a name, or nobody, is refused).
            m.signers = signers
            m.signer = acceptSigner.isEmpty ? nil : acceptSigner
            let root = projectRoot, now = self.now
            m.onSaveAndAccept = { preview, pending, signer in
                let p = try SystemProject.load(root)
                let by = try Signers.check(signer.map { [$0] } ?? [], project: p, signatures: (try? TrialSuites.load(p))??.defaults.signatures ?? 1)
                let rows = preview.rows.filter { $0.verdict == .changed || $0.verdict == .better }
                return try SignedAccept.saveAndAcceptImpact(project: p, pending: pending,
                                                            accept: rows.compactMap { r in r.after.outcome.map { (r.id, $0, r.verdict.rawValue) } },
                                                            headline: preview.diff.headline, by: by, at: now())
            }
            impactPageModel = m
        }
        impactPageModel?.readOnly = project?.readOnly ?? false
        impactPageModel?.load(sync: sync)
    }

    public var castPage: CastPageModel? {
        if let c = castPageModel { return c }
        guard let p = project else { return nil }
        let c = CastPageModel(project: p, run: run)
        c.place = self
        castPageModel = c
        return c
    }

    /// The scenario workbench for this project (made once).
    public var scenariosPage: ScenarioWorkbenchPageModel? {
        if let s = scenariosPageModel { return s }
        guard project != nil else { return nil }
        let s = ScenarioWorkbenchPageModel(projectRoot: projectRoot, base: base)
        s.load()
        scenariosPageModel = s
        return s
    }

    /// The Suites page for this project (made once; "Run <set>" runs that set's members).
    public var suitesPage: SuitesPageModel? {
        if let s = suitesPageModel { return s }
        guard project != nil else { return nil }
        let s = SuitesPageModel(projectRoot: projectRoot, base: base, now: now)
        s.onRun = { [weak self, weak s] id in
            guard let self, let s, let members = s.members[id], !members.isEmpty else { return }
            self.runAll(only: members, trigger: "app · Run \(s.suites?.set(id)?.name ?? id)", set: id) { s.load() }
        }
        s.load()
        suitesPageModel = s
        return s
    }

    /// Team ids that may sign (team.yaml people, role cards, signers).
    public var signers: [(id: String, what: String)] { project.map(Signers.all) ?? [] }

    public func rerunFailed(wait: Bool = false) {
        let ids = failing.map(\.id)
        guard !ids.isEmpty else { message = "Nothing failed in this run."; return }
        runAll(only: ids, trigger: "app · Re-run failed", wait: wait)
    }

    // MARK: Failure replayed

    /// Replays one scenario of the selected run on the map, standing on its divergence step.
    public func openReplay(_ id: ScenarioID) {
        guard let run, let p = project, let map else { return }
        do {
            let r = try TrialReplay.build(run: run, scenario: id, project: p, map: map)
            replay = r
            acceptNote = ""; acceptOutput = []
            tab = .runs
            buildReplayCanvas()
        } catch { message = (error as? LocalizedError)?.errorDescription ?? "\(error)" }
    }

    public func closeReplay() { replay = nil; replayCanvas = nil; replayShows = .both }

    public func showReplay(_ s: ReplayShows) { replayShows = s; buildReplayCanvas() }
    public func setReplayWholeMap(_ on: Bool) { replayWholeMap = on; buildReplayCanvas() }

    func buildReplayCanvas() {
        guard let r = replay, let map, let p = project else { return }
        let full = map.graph()
        let g: Graph, layout: GraphLayout
        if replayWholeMap { g = full; layout = map.layout(for: full) } else { g = r.focus(full); layout = TidyLayout().layout(g) }
        let wb = WorkbenchModel(graph: g, layout: layout, title: "\(r.scenario) · run #\(r.run)", kindTag: "REPLAY", version: "run #\(r.run)",
                                savedTo: "read-only", palette: [])
        wb.checks = []
        wb.editor.structureLock = "A replay is read-only: open the block in its place to change it."
        let session = RehearseSession(project: p, recipe: "system-map", recipeFile: "", graph: g, blockers: [], all: [])
        let overlay = RehearseOverlayModel(session: session)
        overlay.redAfterDivergence = true   // LAB-2739: the actual path turns red after the divergence (the handoff's look)
        overlay.workbench = wb
        wb.rehearse = overlay
        overlay.load(r.overlay(replayShows))
        if replayShows != .expected, let d = r.divergence { overlay.move(to: d.step - 1) } else { overlay.toEnd() }
        replayCanvas = wb
    }

    public var replayCursor: Int { replayCanvas?.rehearse?.cursor ?? 0 }
    public func stepForward() { replayCanvas?.rehearse?.stepForward() }
    public func stepBack() { replayCanvas?.rehearse?.stepBack() }
    public func moveReplay(to i: Int) { replayCanvas?.rehearse?.move(to: i) }

    // MARK: The two ways out

    /// Where "Open in its place" goes for the divergence block: Intake for an intake step, the Factory for a recipe block.
    public var openTarget: TrialsOpenRequest? {
        guard let b = replay?.divergence?.block else { return nil }
        if b.hasPrefix("intake.") {
            return TrialsOpenRequest(target: .intake, recipe: nil, block: b, definition: nil, intent: replayIntent, useCase: replayUseCase)
        }
        let (r, local) = SystemMap.split(b)
        guard let r else { return nil }
        return TrialsOpenRequest(target: .factory, recipe: r, block: local.hasPrefix("recipe:") ? nil : local, definition: map?.recipe(r)?.url)
    }

    /// The intent the recogniser got wrong: the scored intent nearest the threshold (the near miss), else the top one.
    var replayIntent: String? {
        guard let saw = replay?.saw, !saw.scores.isEmpty else { return nil }
        if let th = saw.threshold { return saw.scores.min { abs($0.score - th) < abs($1.score - th) }?.intent }
        return saw.scores.first?.intent
    }

    /// The use case the replayed case was routed to (the stored intake answer).
    var replayUseCase: String? {
        guard let r = replay else { return nil }
        return run?.scenario(r.scenario)?.evidence?.intake["use_case"]?.string
    }

    public var openLabel: String {
        guard let t = openTarget else { return "Open in its place" }
        return t.target == .intake ? "Open \(TrialsOverview.blockName(t.block ?? "")) in Intake" : "Open \(t.block ?? t.recipe ?? "the recipe") in the Factory"
    }

    public func openInPlace() {
        guard let t = openTarget else { message = "Nothing to open: this replay has no divergence."; return }
        guard let onOpen else { message = "Open in its place: \(openLabel) (the app opens it)"; return }
        onOpen(t)
    }

    /// The two ways out, signed (Trials T3f, D89): a failed scenario's "Accept new behaviour" edits its broken probes and
    /// appends `accepted:` (`roof trials accept --behaviour`); a changed one's writes its baseline (accept the
    /// differences). Both are signed by `acceptSigner`, a team.yaml id; a name is refused.
    public func accept() {
        guard let r = replay else { return }
        let note = acceptNote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !note.isEmpty else { acceptOutput = ["Write why the new behaviour is right first: an acceptance carries a note."]; return }
        if acceptSigner.isEmpty, let first = signers.first { acceptSigner = first.id }
        let failed = run?.scenario(r.scenario)?.failed ?? false
        var lines: [String] = []
        let cli = TrialsCLI(cwd: projectRoot, out: { lines.append($0) }, err: { lines.append($0) })
        let code = cli.run(["accept"] + (failed ? ["--behaviour"] : []) + [r.scenario, "--project", projectRoot, "--note", note, "--by", acceptSigner])
        acceptOutput = lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        message = code == 0 ? "Accepted \(r.scenario), signed \(acceptSigner): " + (failed ? "its probes now say what it does (accepted: in the file)" : "baseline written")
            : "Not accepted: see the lines under the button"
        if code == 0 { load() }
    }

    /// Trials T3f: the scenario's acceptance history (newest first), for the replay and the Runs page.
    public func history(_ id: ScenarioID) -> [SignedAccept.HistoryRow] {
        project.map { SignedAccept.history($0).filter { $0.scenario == id } } ?? []
    }

    /// The one-line headline the run bar shows on the Runs page.
    public var runBarLine: String? {
        guard let run else { return nil }
        if run.ok && run.changed == 0 { return nil }
        return "\(run.failed + run.changed) of \(run.total) not passing · a must-pass failure crossing a change holds Save as live"
    }
}

public extension TrialsOpenRequest {
    /// The same request in F7's form, for the Factory's `openFromMap` (F3), when it names a recipe.
    var mapRequest: SystemMapOpenRequest? {
        recipe.map { SystemMapOpenRequest(recipe: $0, block: block, definition: definition) }
    }
}
