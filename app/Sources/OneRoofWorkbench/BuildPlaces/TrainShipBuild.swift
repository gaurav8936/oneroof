import SwiftUI
import Observation
import OneRoofCore

// LAB-2626 · LAB-2627 · V2 F6 · Train Build (screen 05-1: the pipeline, compute zones, dataset chips, held-out lane,
// budget frame, the cheapest-first ladder in the method inspector, ending in the emulator) and Ship Build (screen 06-1:
// pinned parts → package → exam bar (real mode only) and package check → targets; "What changed" from GraphDiff).

// MARK: - Train

@Observable
public final class TrainingPipelineModel {
    public private(set) var pipeline: TrainingPipeline
    public private(set) var workbench: WorkbenchModel
    public let project: String?
    public let readOnly: Bool
    public var message: String?
    public var showsFile = false
    public var dataTag: String?
    public private(set) var lastRun: PipelineRunResult?
    public private(set) var running = false
    @ObservationIgnored public var engine: EmulatorEngine?
    /// Trials T3e: the hold asked before each save (the app sets it for a system project). `train/` is a file no trial
    /// run reads, so the hold lets it through; the hook keeps it honest if that ever changes.
    @ObservationIgnored public var saveAsLive: SaveAsLiveModel?

    public init(pipeline: TrainingPipeline, project: String? = nil, readOnly: Bool = true, engine: EmulatorEngine? = nil, dataTag: String? = "example data",
                lastRun: PipelineRunResult? = nil) {
        self.pipeline = pipeline; self.project = project; self.readOnly = readOnly; self.engine = engine; self.dataTag = dataTag; self.lastRun = lastRun
        workbench = WorkbenchModel(graph: Graph(), title: "", palette: [])
        rebuild()
        workbench.selection = .block("method")
    }

    func rebuild() {
        let fresh = workbench.graph.blocks.isEmpty
        let wb = WorkbenchModel.buildCanvas(pipeline.graph(), title: pipeline.file, tag: "PIPELINE", line: "for block \(pipeline.block) in \(pipeline.recipe)",
                                            keeping: fresh ? nil : workbench, lock: "Data, the method and its zone are set from the palette and the inspector: the pipeline file is the source.")
        var st: [BlockID: BlockState] = [:]
        if let r = lastRun, r.refused == nil {
            st["exam"] = r.verdict == .passes ? .lit : r.verdict == .fails ? .error : .wait
            if r.registered != nil { st["registry"] = .lit }
            if r.plugged { st["plug"] = .lit }
        }
        wb.states = st
        workbench = wb
        if fresh { wb.fit() }
    }

    func save() {
        guard let p = project, !readOnly else { return }
        if let h = saveAsLive {
            let pipe = pipeline
            h.changes = { [pipe.file: try BuildPlaceFiles.data(pipe.json()), pipe.jobFile: try BuildPlaceFiles.data(pipe.jobJSON())] }
            h.writeLive = { try pipe.save(project: p) }
            h.saveAsLive()
            return
        }
        do { try pipeline.save(project: p) } catch { message = "Could not save \(pipeline.file): \(error.localizedDescription)" }
    }

    /// Drops a dataset: C17 refuses a class the method's zone may not hold.
    public func add(_ ds: PipelineDataset) {
        do { try pipeline.add(ds); message = nil; save(); rebuild(); workbench.selection = .block("data.\(ds.id)") }
        catch { message = (error as? LocalizedError)?.errorDescription ?? "\(error)"; workbench.announce(message ?? "") }
    }

    public func move(to zone: String) {
        do { try pipeline.move(to: zone); message = nil; save(); rebuild() }
        catch { message = (error as? LocalizedError)?.errorDescription ?? "\(error)"; workbench.announce(message ?? "") }
    }

    public func remove(dataset id: String) { pipeline.remove(dataset: id); save(); rebuild() }

    public func nextMethodUp() {
        if let m = pipeline.nextMethodUp() { message = "Moved up to \(m.title) (\(m.compute), $\(String(format: "%.2f", m.costPerRun)) a run)." }
        else { message = "No rung left: every method failed the exam or lacks what it needs." }
        save(); rebuild()
    }

    /// "Run again": the classic rung trains on this Mac (seconds), examines on the held-out lane, registers and plugs
    /// into the emulator. Runs off the main thread; the canvas lights as it finishes.
    public func run(sync: Bool = false) {
        guard let p = project, let e = engine else { message = "Open a project and start its emulator to run the pipeline."; return }
        running = true
        let pipe = pipeline, ro = readOnly
        let work = { PipelineRunner.run(pipe, project: p, engine: e, readOnly: ro) }
        let finish: (PipelineRunResult) -> Void = { [weak self] r in
            guard let self else { return }
            self.running = false; self.lastRun = r; self.dataTag = nil
            self.message = r.refused
            self.pipeline.lastRun = r.line
            self.rebuild()
            self.workbench.announce(r.line)
        }
        if sync { finish(work()) } else { DispatchQueue.global(qos: .userInitiated).async { let r = work(); DispatchQueue.main.async { finish(r) } } }
    }

    public var fileText: String { (try? BuildPlaceFiles.data(pipeline.json())).map { String(decoding: $0, as: UTF8.self) } ?? "" }

    var tone: BuildPlaceRunBar.Tone {
        guard let r = lastRun else { return pipeline.problems.isEmpty ? .ready : .problem }
        if r.refused != nil { return .problem }
        return r.verdict == .passes ? .running : .warning
    }
    var headline: String {
        if running { return "Running" }
        guard let r = lastRun else { return pipeline.problems.isEmpty ? "Ready to run" : "Cannot run" }
        if r.refused != nil { return "Not run" }
        return r.verdict == .passes ? "Last run passed" : "Last run did not pass"
    }
    var line: String { lastRun?.line ?? pipeline.problems.first ?? "classic model on this Mac's CPU · held out: \(pipeline.heldOut.joined(separator: ", ")) · then registry and the emulator" }

    var palette: [(String, [BuildPaletteItem])] {
        let editable = !readOnly || project == nil
        func ds(_ id: String, _ k: PipelineDataset.Kind, _ cls: String, _ n: Int, _ note: String) -> PipelineDataset {
            PipelineDataset(id: id, kind: k, name: id.replacingOccurrences(of: "_", with: "-"), dataClass: cls, items: n, note: note)
        }
        return [
            ("Data", [
                BuildPaletteItem(id: "record_export", kind: .data, label: "Record export", sub: "scrubbed, de-duplicated", enabled: editable) { [weak self] in self?.add(ds("record_export_\(Int.random(in: 100...999))", .recordExport, "confidential", 0, "scrubbed")) },
                BuildPaletteItem(id: "label_next", kind: .person, label: "Label next", sub: "disagreements first", enabled: editable) { [weak self] in self?.add(ds("label_next_\(Int.random(in: 100...999))", .labelNext, "confidential", 0, "disagreements first")) },
                BuildPaletteItem(id: "synthetic", kind: .data, label: "Synthetic generator", sub: "by construction", enabled: editable) { [weak self] in self?.add(ds("synthetic_\(Int.random(in: 100...999))", .synthetic, "synthetic", 0, "by construction")) },
                BuildPaletteItem(id: "hard_negatives", kind: .data, label: "Hard negatives", sub: "same docket", enabled: editable) { [weak self] in self?.add(ds("hard_negatives", .hardNegatives, "synthetic", 0, "same docket")) },
                // LAB-2803: the labels the labelling queue collected, read from `<id>-labels.jsonl` (offered once one exists).
                BuildPaletteItem(id: "labels", kind: .person, label: "Collected labels", sub: "from the labelling queue",
                                 enabled: editable && project.flatMap { LabelsSource.dataset(project: $0, queue: LabellingQueue.load(project: $0)) } != nil) { [weak self] in
                    guard let self, let p = self.project, let d = LabelsSource.dataset(project: p, queue: LabellingQueue.load(project: p)),
                          !self.pipeline.datasets.contains(where: { $0.kind == .labels && $0.name == d.name }) else { return }
                    self.add(d)
                },
                BuildPaletteItem(id: "restricted", kind: .data, label: "Customer cases", sub: "restricted · stays inside the customer", enabled: editable) { [weak self] in self?.add(ds("customer_cases", .recordExport, "restricted", 0, "restricted")) },
            ]),
            ("Methods (cheapest first)", MethodRung.allCases.map { r in
                BuildPaletteItem(id: "method.\(r.rawValue)", kind: r.blockKind, label: r.title, sub: r.needsVerdicts > 0 ? "needs \(r.needsVerdicts) verdicts" : r.compute) {}
            }),
            ("Then", [
                BuildPaletteItem(id: "exam", kind: .gate, label: "Exam", sub: "better by more than noise?") {},
                BuildPaletteItem(id: "registry", kind: .write, label: "Registry", sub: "a new version") {},
                BuildPaletteItem(id: "plug", kind: .finish, label: "Plug into emulator", sub: "try it in the system") {},
            ]),
        ]
    }
}

public struct TrainingPipelineView: View {
    @Bindable var model: TrainingPipelineModel
    let theme: ThemeName
    var snapshot = false
    public init(model: TrainingPipelineModel, theme: ThemeName = .daylight) { self.model = model; self.theme = theme }
    init(model: TrainingPipelineModel, theme: ThemeName, snapshot: Bool) { self.model = model; self.theme = theme; self.snapshot = snapshot }

    public var body: some View {
        let t = theme.tokens
        BuildPlaceShell(workbench: model.workbench, palette: model.palette, showsFile: $model.showsFile, fileText: model.fileText,
                        help: "A pipeline is a recipe for making a model. It ends by plugging the new version into its slot on the emulator, so you see the system with it before Ship ever does.",
                        message: model.message, snapshot: snapshot) {
            EmptyView()
        } inspector: {
            TrainingInspector(model: model, scrolls: !snapshot, interactive: !snapshot)
        } runBar: {
            // Trials T4c: Train saves as it goes, so its panel compares train/ with the last commit.
            ImpactPanelHost(projectRoot: model.project, place: "Train", revision: model.fileText.hashValue, dirty: true, base: .head, scope: ["train/"])
            BuildPlaceRunBar(tone: model.tone, headline: model.headline, line: model.line,
                        buttons: [("Next method up", !model.readOnly, { model.nextMethodUp() }), ("Run again", model.engine != nil && !model.running, { model.run() })],
                        interactive: !snapshot)
        }
        .environment(\.wbTheme, t)
        .environment(\.colorScheme, t.isDark ? .dark : .light)
    }
}

struct TrainingInspector: View {
    @Bindable var model: TrainingPipelineModel
    var scrolls = true
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        let p = model.pipeline
        switch model.workbench.selection {
        case .block(let id) where id.hasPrefix("data."):
            if let d = p.datasets.first(where: { "data.\($0.id)" == id }) {
                BuildInspector(kicker: "Dataset", tag: model.dataTag, title: d.kind.title.capitalizedFirst, scrolls: scrolls) {
                    InspectorRow(key: "Dataset", value: d.name)
                    InspectorRow(key: "Version", value: d.version.map { "@" + $0.prefix(12) } ?? "not hashed yet")
                    InspectorRow(key: "Data class", value: d.dataClass)
                    InspectorRow(key: "Items", value: "\(d.items)")
                    if !d.note.isEmpty { InspectorRow(key: "Note", value: d.note) }
                    InspectorRow(key: "May train in", value: p.zones.filter { $0.allows(d.dataClass) }.map(\.title).joined(separator: ", "))
                    if interactive { SmallButton(title: "Remove from the pipeline", destructive: true) { model.remove(dataset: d.id) } }
                }
            }
        case .frame(let f) where f == "zone:compute":
            zones(p)
        default:
            method(p)
        }
    }

    private func zones(_ p: TrainingPipeline) -> some View {
        BuildInspector(kicker: "Compute zone", tag: nil, title: p.methodZone?.title ?? p.zone, scrolls: scrolls) {
            ForEach(p.zones) { z in
                let refusal = p.boundaryProblems(zone: z.id).first?.message
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(z.title).wbFont(12.5, .semibold).foregroundStyle(t.text.color)
                        Spacer()
                        if z.id == p.zone { Text("method runs here").wbFont(11).foregroundStyle(t.diffAddText.color) }
                        else if interactive { Button("Run here") { model.move(to: z.id) }.buttonStyle(.plain).wbFont(11.5, .semibold).foregroundStyle(t.accentText.color) }
                    }
                    Text("\(z.location) · \(z.gpu ? "GPU" : "CPU") · holds \(z.allows.joined(separator: ", "))").wbFont(11.5).foregroundStyle(t.text2.color)
                    if let r = refusal { Text("C17: \(r)").wbFont(11).foregroundStyle(t.needsText.color).fixedSize(horizontal: false, vertical: true) }
                }
                .padding(10).background(t.surface.color, in: RoundedRectangle(cornerRadius: 9))
            }
        }
    }

    private func method(_ p: TrainingPipeline) -> some View {
        BuildInspector(kicker: "Method", tag: model.dataTag, title: "Cheapest method that can pass", scrolls: scrolls) {
            ForEach(MethodRung.allCases, id: \.self) { r in
                let picked = r == p.method, tried = p.failed.contains(r), blocked = p.verdicts < r.needsVerdicts
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.title).wbFont(12.5, .semibold).foregroundStyle((blocked ? t.text3 : t.text).color)
                        Text(blocked ? "needs \(r.needsVerdicts) verdicts · have \(p.verdicts)" : tried ? "\(r.compute) · failed the exam" : "\(r.compute)\(picked ? " · picked" : "")")
                            .wbFont(11.5).foregroundStyle((blocked ? t.text3 : t.text2).color)
                    }
                    Spacer()
                    Text(r.costPerRun == 0 ? "$0.00" : String(format: "$%.2f", r.costPerRun)).wbFont(11.5, mono: true).foregroundStyle(t.text2.color)
                }
                .padding(10)
                .background((picked ? t.block(.small).fill : t.surface).color, in: RoundedRectangle(cornerRadius: 9))
            }
            InspectorRow(key: "Base", value: p.method == .classic ? "softmax regression, 9 pair features" : "ed-minilm-l6")
            InspectorRow(key: "Zone", value: "\(p.methodZone?.title ?? p.zone) (\(p.methodZone?.location ?? "?"))")
            InspectorRow(key: "Training pairs", value: model.lastRun.map { "\($0.trainPairs) · held out \($0.examPairs)" } ?? "\(p.datasets.first { $0.kind == .synthetic }?.items ?? 0) in the dataset")
            InspectorRow(key: "Exam", value: "\(p.examSet) · held-out agreement ≥ \(Measure.fmt(p.bar)) on its lower bound")
            InspectorRow(key: "Budget", value: "\(Int(p.budgetMinutes)) min · $\(String(format: "%.2f", p.budgetDollars))")
            InspectorBox(title: "Why not the next one up") {
                Text(MethodLadder.why(p.method, failed: p.failed, verdicts: p.verdicts, lastExam: model.lastRun.map { Measure($0.agreement)?.line ?? "" }))
                    .wbFont(12).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
            }
            if !p.problems.isEmpty { BuildPlaceNote(tone: .bad, title: "Cannot run", text: p.problems.joined(separator: "; ")) }
        }
    }
}

// MARK: - Ship

@Observable
public final class PackageComposerModel {
    public private(set) var composer: PackageComposer
    public private(set) var workbench: WorkbenchModel
    public let project: String?
    public let readOnly: Bool
    public var message: String?
    public var showsFile = false
    public var dataTag: String?

    public init(composer: PackageComposer, project: String? = nil, readOnly: Bool = true, dataTag: String? = "example data") {
        self.composer = composer; self.project = project; self.readOnly = readOnly; self.dataTag = dataTag
        workbench = WorkbenchModel(graph: Graph(), title: "", palette: [])
        rebuild()
        workbench.selection = .block("package")
    }

    /// Reloads the project's parts with new exam evidence (a run finished, a runtime connected).
    public func reload(evidence: [ExamEvidence]) {
        guard let p = project else { return }
        composer = PackageComposer.load(project: p, evidence: evidence)
        rebuild()
    }

    func rebuild() {
        let fresh = workbench.graph.blocks.isEmpty
        let wb = WorkbenchModel.buildCanvas(composer.graph(), title: "\(composer.name)-pack \(composer.version)", tag: "PACKAGE",
                                            line: composer.previous.map { "since \($0.version)" } ?? "first package", keeping: fresh ? nil : workbench,
                                            lock: "Pinned parts come from the project's files; gates and targets are fixed (D41). Change a part in its own place.")
        wb.states = composer.states()
        workbench = wb
        if fresh { wb.fit() }
    }

    public func compose() {
        guard let p = project else { return }
        do { let rel = try composer.compose(project: p, readOnly: readOnly); message = "Saved \(rel): the next package's \"What changed\" compares with it." }
        catch { message = (error as? LocalizedError)?.errorDescription ?? "\(error)" }
    }

    public func promote(_ t: PackageComposer.Target) {
        guard let p = project else { return }
        do { try composer.promote(to: t, project: p, readOnly: readOnly); message = "Promoted \(composer.version) to \(t.title)."; rebuild() }
        catch { message = (error as? LocalizedError)?.errorDescription ?? "\(error)"; workbench.announce(message ?? "") }
    }

    public var fileText: String { (try? BuildPlaceFiles.data(composer.manifest)).map { String(decoding: $0, as: UTF8.self) } ?? "" }

    var palette: [(String, [BuildPaletteItem])] {
        let c = composer
        return [
            ("From the project", [
                BuildPaletteItem(id: "contract", kind: .data, label: "Contract files", sub: "intake/") {},
                BuildPaletteItem(id: "recipes", kind: .data, label: "Recipes", sub: "recipes/") {},
                BuildPaletteItem(id: "model", kind: .small, label: "Model · registry", sub: "pinned version") {},
            ]),
            ("Images", c.parts.filter { $0.kind == .image }.map { p in BuildPaletteItem(id: "image.\(p.name)", kind: .code, label: p.name, sub: p.pinned ? "pinned tag" : "floating") {} }),
            ("Gate", [
                BuildPaletteItem(id: "gate.exam", kind: .gate, label: "Exam bar", sub: "must pass, real mode") {},
                BuildPaletteItem(id: "gate.package", kind: .gate, label: "Package check", sub: "no secrets, pinned") {},
                BuildPaletteItem(id: "gate.trials", kind: .gate, label: "Ship-gate trials", sub: "real mode, 3× each") {},
            ]),
            ("Targets", PackageComposer.Target.allCases.map { t in BuildPaletteItem(id: "target.\(t.rawValue)", kind: .finish, label: t.title.capitalizedFirst, sub: t.sub) {} }),
        ]
    }
}

public struct PackageComposerView: View {
    @Bindable var model: PackageComposerModel
    let theme: ThemeName
    var snapshot = false
    public init(model: PackageComposerModel, theme: ThemeName = .daylight) { self.model = model; self.theme = theme }
    init(model: PackageComposerModel, theme: ThemeName, snapshot: Bool) { self.model = model; self.theme = theme; self.snapshot = snapshot }

    public var body: some View {
        let t = theme.tokens
        let c = model.composer
        BuildPlaceShell(workbench: model.workbench, palette: model.palette, showsFile: $model.showsFile, fileText: model.fileText,
                        help: "Everything on the left is pinned to a version. The gates run in real mode: mocks are not allowed past them. The emulator is always the first target. Promote goes along Ship › Path, so its soak, approval and canary chips hold it too.",
                        message: model.message, snapshot: snapshot) {
            EmptyView()
        } inspector: {
            PackageInspector(model: model, scrolls: !snapshot)
        } runBar: {
            // Trials T4c: Ship's pins (package/) against the last commit.
            ImpactPanelHost(projectRoot: model.project, place: "Ship", revision: model.fileText.hashValue, dirty: true, base: .head, scope: ["package/"])
            BuildPlaceRunBar(tone: c.allGatesPass ? .ready : .problem, headline: c.runHeadline, line: c.runLine,
                        buttons: [("Save package \(c.version)", !model.readOnly, { model.compose() }),
                                  ("Promote to staging", c.blocked(.staging) == nil && !model.readOnly, { model.promote(.staging) })],
                        interactive: !snapshot)
        }
        .environment(\.wbTheme, t)
        .environment(\.colorScheme, t.isDark ? .dark : .light)
    }
}

struct PackageInspector: View {
    @Bindable var model: PackageComposerModel
    var scrolls = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        let c = model.composer
        switch model.workbench.selection {
        case .block("gate.exam"):
            BuildInspector(kicker: "Gate", tag: nil, title: "Exam bar · real mode only", scrolls: scrolls) {
                ForEach(c.bars.keys.sorted(), id: \.self) { set in
                    let ev = c.evidence.last { $0.run.set == set }
                    InspectorRow(key: set, value: ev.map { "\($0.mode) · \($0.source)" } ?? "not run", tint: ev?.isReal == true ? t.diffAddText : t.mockInk)
                }
                if c.examGate.ok { BuildPlaceNote(tone: .good, title: "Exam bar passes", text: c.examGate.passes.joined(separator: " · ")) }
                else { BuildPlaceNote(tone: .bad, title: "Blocked", text: c.examGate.reasons.joined(separator: "\n")) }
            }
        case .block("gate.package"):
            BuildInspector(kicker: "Gate", tag: nil, title: "Package check", scrolls: scrolls) {
                ForEach(PackageChecks.run(c.manifest), id: \.check) { f in InspectorRow(key: f.check, value: f.ok ? "✓ \(f.detail)" : f.detail, tint: f.ok ? nil : t.needsText) }
                InspectorRow(key: "Contract files", value: "\(c.presentContract.count) of \(PackageComposer.contractFiles.count)")
                if c.packageGate.ok { BuildPlaceNote(tone: .good, title: "Package check passes", text: c.packageGate.passes.joined(separator: " · ")) }
                else { BuildPlaceNote(tone: .bad, title: "Blocked", text: c.packageGate.reasons.joined(separator: "\n")) }
            }
        case .block("gate.trials"):
            // Trials T7f: the third gate, the Ship-gate set in real mode (3 runs each, all agreeing).
            ShipGateTrialsInspector(gate: c.trials, scrolls: scrolls)
        case .block(let id) where id.hasPrefix("target."):
            let target = PackageComposer.Target(rawValue: String(id.dropFirst(7))) ?? .emulator
            BuildInspector(kicker: "Target", tag: nil, title: target.title.capitalizedFirst, scrolls: scrolls) {
                if let b = c.blocked(target) { BuildPlaceNote(tone: .caution, title: "Not yet", text: b) }
                else { BuildPlaceNote(tone: .good, title: "May take \(c.version)", text: c.promotions.contains(target.rawValue) ? "promoted" : "both gates pass") }
            }
        case .block(let id) where id.hasPrefix("part."):
            let kind = PinnedPart.Kind(rawValue: String(id.dropFirst(5))) ?? .contract
            BuildInspector(kicker: "Pinned parts", tag: model.dataTag, title: kind.lane.capitalizedFirst, scrolls: scrolls) {
                ForEach(c.parts.filter { $0.kind == kind }) { p in InspectorRow(key: p.name, value: p.pinned ? p.version : "\(p.version) · unpinned", tint: p.pinned ? nil : t.needsText) }
            }
        default:
            BuildInspector(kicker: "Package", tag: model.dataTag, title: c.previous.map { "What changed since \($0.version)" } ?? "What this package holds", scrolls: scrolls) {
                ForEach(c.changes) { ch in
                    HStack(alignment: .top) {
                        Text(ch.name).wbFont(12, mono: true).foregroundStyle(t.text.color).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(ch.line).wbFont(12, ch.changed && ch.before != nil ? .semibold : .regular).foregroundStyle((ch.changed && ch.before != nil ? t.accentText : t.text2).color)
                    }
                    if let g = ch.graph { Text(g).wbFont(11).foregroundStyle(t.text2.color).padding(.leading, 8) }
                }
                if c.packageGate.ok { BuildPlaceNote(tone: .good, title: "Package check passes", text: c.packageGate.passes.joined(separator: " · ")) }
                else { BuildPlaceNote(tone: .bad, title: "Package check fails", text: c.packageGate.reasons.joined(separator: "\n")) }
                if let tg = c.trials, tg.applicable {
                    if tg.ok { BuildPlaceNote(tone: .good, title: "Ship-gate trials pass", text: tg.passes.joined(separator: " · ")) }
                    else { BuildPlaceNote(tone: tg.count(.rehearsed) == tg.rows.count ? .caution : .bad, title: "Ship-gate trials: \(tg.headline)",
                                          text: "Promote waits until every Ship-gate scenario passes in real mode, 3 runs each, all agreeing. Select the ship-gate trials gate for the rows.") }
                }
                if !c.evidence.contains(where: \.isReal) {
                    BuildPlaceNote(tone: .caution, title: "Exam must run in real mode",
                              text: "The exams so far ran on the emulator with mocked models: they rehearse the gate and never open it (D18). Connect a runtime, or plug real models into every slot the exam uses, and run it there.")
                }
            }
        }
    }
}


/// Trials T7f · The Ship-gate trials gate in the package composer's inspector: one row per Ship-gate scenario with its
/// status (passed, carried, stale, failed, unsteady, skipped, rehearsed, not run). Mock results show as rehearsed and
/// never open the gate; skipped counts as not passed.
struct ShipGateTrialsInspector: View {
    let gate: TrialsGate?
    var scrolls = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        BuildInspector(kicker: "Gate", tag: gate?.standIn == true ? "stand-in slots" : nil, title: "Ship-gate trials · real mode, 3×", scrolls: scrolls) {
            if let g = gate, g.applicable {
                InspectorRow(key: "Set", value: g.set?.source ?? "—")
                InspectorRow(key: "Real passes", value: "\(g.opened) of \(g.rows.count)" + (g.count(.carried) > 0 ? " · \(g.count(.carried)) carried" : ""))
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(g.rows) { r in
                        HStack(alignment: .top, spacing: 8) {
                            TrialsPill(text: r.status.rawValue, kind: Self.kind(r.status)).frame(width: 82, alignment: .leading)
                            VStack(alignment: .leading, spacing: 2) {
                                Text((r.code.map { "\($0) · " } ?? "") + r.id).wbFont(12, .semibold, mono: true).foregroundStyle(t.text.color).lineLimit(1).truncationMode(.middle)
                                Text(r.line).wbFont(11).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("ship.trials.\(r.id)")
                    }
                }
                ForEach(g.crossPlaceErrors, id: \.self) { e in InspectorRow(key: "Cross-place", value: e, tint: t.needsText) }
                if g.ok { BuildPlaceNote(tone: .good, title: "Ship-gate trials pass", text: g.passes.joined(separator: " · ")) }
                else if g.count(.rehearsed) == g.rows.count {
                    BuildPlaceNote(tone: .caution, title: "Rehearsed only", text: "These ran in all-mock: mocks rehearse the gate and never open it (D55). Run `roof trials run --mode real --ship-gate`.")
                } else {
                    BuildPlaceNote(tone: .bad, title: "Promote held", text: "Every Ship-gate scenario must pass in real mode, 3 runs each, all agreeing. Skipped counts as not passed.")
                }
            } else {
                BuildPlaceNote(tone: .caution, title: "No trials", text: "This project has no trials, so the Ship gate has nothing to hold.")
            }
        }
    }

    static func kind(_ s: TrialsGate.Status) -> TrialsPill.Kind {
        switch s {
        case .passed, .carried: return .pass
        case .failed, .unsteady: return .fail
        case .stale, .skipped, .rehearsed: return .amber
        case .notRun: return .neutral
        }
    }
}
