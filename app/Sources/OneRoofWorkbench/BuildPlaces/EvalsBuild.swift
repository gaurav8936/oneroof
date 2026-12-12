import SwiftUI
import Observation
import OneRoofCore

// LAB-2624 · LAB-2625 · LAB-2651 · V2 F6 · Evals Build (screen 04-1): the golden set builder (sources → set → bars →
// exam, the bars drawn with their intervals under the canvas, dragged to re-score, D39) and the exam-run workbench
// (which golden sets × which versions × when, as trigger blocks).

@Observable
public final class GoldenSetBuilderModel {
    public private(set) var design: GoldenSetDesign
    public private(set) var workbench: WorkbenchModel
    public let project: String?
    public let readOnly: Bool
    /// "EXAMPLE DATA" while the numbers are the reference's or a stand-in; nil once measured on the person's project.
    public var dataTag: String?
    public var message: String?
    public var showsFile = false
    @ObservationIgnored public var engine: EmulatorEngine?

    public static let lockReason = "Sources, bars and the judge are added from the palette and set in the inspector: the golden set file is the source."

    public init(design: GoldenSetDesign, project: String? = nil, readOnly: Bool = true, engine: EmulatorEngine? = nil, dataTag: String? = "example data") {
        self.design = design; self.project = project; self.readOnly = readOnly; self.engine = engine; self.dataTag = dataTag
        workbench = WorkbenchModel(graph: Graph(), title: "", palette: [])
        rebuild()
        if design.sources.contains(where: { $0.kind == .synthetic }), let s = design.sources.first(where: { $0.kind == .synthetic }) {
            workbench.selection = .block(GoldenSetDesign.sourceBlockId(s))
        }
    }

    /// The set from the project, measured on its emulator when one is given.
    public convenience init?(project: String, set: String, readOnly: Bool, engine: EmulatorEngine?) {
        guard var d = GoldenSetDesign.load(project: project, set: set) else { return nil }
        if let e = engine { d.measure(engine: e, project: project) }
        self.init(design: d, project: project, readOnly: readOnly, engine: engine, dataTag: readOnly ? "example data" : nil)
    }

    /// Apply measurements computed asynchronously on a background thread without blocking initial canvas open (LAB-3129).
    public func applyMeasured(_ measured: GoldenSetDesign) {
        self.design = measured
        rebuild()
    }

    func rebuild() {
        let g = design.graph()
        let wb = WorkbenchModel.buildCanvas(g, title: "evals/\(design.id).v\(design.version)", tag: "GOLDEN SET",
                                            line: "\(design.total) cases · frozen when promoted", keeping: workbench.graph.blocks.isEmpty ? nil : workbench, lock: Self.lockReason)
        wb.states = design.states()
        let fresh = workbench.graph.blocks.isEmpty
        workbench = wb
        if fresh { wb.fit() }
    }

    // MARK: Edits

    /// Dragging a bar's dial (or its strip): the new value, every bar re-scored (D39).
    public func setBar(_ metric: String, _ value: Double) {
        let before = design.allBars.first { $0.metric == metric }?.verdict
        design.setBar(metric, (value * 1000).rounded() / 1000)
        let after = design.allBars.first { $0.metric == metric }
        rebuild()
        if let a = after, a.verdict != before { workbench.announce("\(a.title): \(a.verdict.rawValue)") }
    }

    public func addSource(_ kind: GoldenSource.Kind) {
        var count: Int?
        if kind == .failedRealCases, let e = engine {
            // Failed real cases come from the record: decisions a person corrected or rejected.
            let work = e.call("GET", "/record/work?limit=500")["work"]?.array ?? []
            count = work.filter { ($0["kind"]?.string ?? "").contains("decision") && ["correct", "reject"].contains($0["result"]?.string ?? "") }.count
        }
        let s = design.addSource(kind, count: count)
        rebuild()
        workbench.selection = .block(GoldenSetDesign.sourceBlockId(s))
        workbench.announce("\(kind.title) added: \(s.count) cases")
    }

    public func addBar(_ metric: String) {
        guard design.addBar(metric) else { message = "\(MetricsPalette.spec(metric).title) is already a bar"; return }
        message = nil
        rebuild()
        workbench.selection = .block(GoldenSetDesign.barBlockId(MetricsPalette.spec(metric).id))
    }

    public func remove(_ blockId: BlockID) {
        if blockId.hasPrefix("source.") { design.removeSource(String(blockId.dropFirst(7))) }
        else if blockId.hasPrefix("bar.") { design.removeBar(String(blockId.dropFirst(4))) }
        else if blockId == GoldenSetDesign.judgeBlockId { design.judge = nil }
        rebuild()
    }

    public func setCount(_ id: String, _ n: Int) { design.setCount(id, n); rebuild() }
    public func setTemplate(_ id: String, _ t: String) { design.setTemplate(id, t); rebuild() }

    /// "Freeze as vN": refused on the reference, over the synthetic cap, or with no bar.
    @discardableResult
    public func freeze() -> String? {
        guard let p = project else { message = "Open a project to freeze a golden set."; return nil }
        do {
            let rel = try design.freeze(project: p, readOnly: readOnly)
            message = "Frozen to \(rel): Ship can pin it."
            rebuild()
            return rel
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            return nil
        }
    }

    public var fileText: String {
        (try? BuildPlaceFiles.data(design.frozenJSON(itemsHash: nil))).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    var tone: BuildPlaceRunBar.Tone {
        if !design.failing.isEmpty || design.overCap { return .problem }
        if !design.notProven.isEmpty || design.allBars.contains(where: { $0.verdict == .noData }) { return .warning }
        return .running
    }

    var selectedSource: GoldenSource? {
        guard case .block(let b) = workbench.selection, b.hasPrefix("source.") else { return nil }
        return design.sources.first { GoldenSetDesign.sourceBlockId($0) == b }
    }
    var selectedBar: GoldenBar? {
        guard case .block(let b) = workbench.selection, b.hasPrefix("bar.") else { return nil }
        return design.allBars.first { GoldenSetDesign.barBlockId($0.metric) == b }
    }

    var palette: [(String, [BuildPaletteItem])] {
        let editable = !readOnly || project == nil
        return [
            ("Sources", [
                BuildPaletteItem(id: "sample_requests", kind: .data, label: "Sample requests", sub: "from the contract", enabled: editable) { [weak self] in self?.addSource(.sampleRequests) },
                BuildPaletteItem(id: "failed_real_cases", kind: .data, label: "Failed real cases", sub: "from the record", enabled: editable) { [weak self] in self?.addSource(.failedRealCases) },
                BuildPaletteItem(id: "synthetic", kind: .data, label: "Synthetic generator", sub: "label by construction", enabled: editable) { [weak self] in self?.addSource(.synthetic) },
                BuildPaletteItem(id: "adversarial", kind: .data, label: "Adversarial template", sub: "injected, encrypted", enabled: editable) { [weak self] in self?.addSource(.adversarial) },
                BuildPaletteItem(id: "benchmark", kind: .data, label: "Benchmark", sub: "a public set, its own key", enabled: editable) { [weak self] in self?.addSource(.benchmark) },
            ]),
            ("Bars", [
                BuildPaletteItem(id: "bar.rate", kind: .gate, label: "Rate ≥ bar", sub: "with its interval", enabled: editable) { [weak self] in self?.addBar("material_recall") },
                BuildPaletteItem(id: "bar.upper", kind: .gate, label: "Upper bound ≤ bar", sub: "for rare errors", enabled: editable) { [weak self] in self?.addBar("false_route_rate") },
            ]),
            ("Graders", [
                BuildPaletteItem(id: "judge", kind: .lm, label: "Judge grader", sub: "agreement with people, with n", enabled: editable) { [weak self] in self?.addBar("judge_agreement") },
            ]),
            ("Metrics", MetricsPalette.all.filter { !["material_recall", "false_route_rate", "judge_agreement"].contains($0.id) }.map { m in
                BuildPaletteItem(id: "metric.\(m.id)", kind: .gate, label: m.title, sub: "\(m.direction.glyph) \(Measure.fmt(m.defaultBar)) · \(m.note)", enabled: editable) { [weak self] in self?.addBar(m.id) }
            }),
        ]
    }
}

public struct GoldenSetBuilderView: View {
    @Bindable var model: GoldenSetBuilderModel
    let theme: ThemeName
    var snapshot = false
    public init(model: GoldenSetBuilderModel, theme: ThemeName = .daylight) { self.model = model; self.theme = theme }
    init(model: GoldenSetBuilderModel, theme: ThemeName, snapshot: Bool) { self.model = model; self.theme = theme; self.snapshot = snapshot }

    public var body: some View {
        let t = theme.tokens
        BuildPlaceShell(workbench: model.workbench, palette: model.palette, showsFile: $model.showsFile, fileText: model.fileText,
                        help: "A bar passes only when the whole interval clears it. Drag a bar's dashed line to re-score the set.",
                        message: model.message, snapshot: snapshot) {
            BarsPanel(model: model, interactive: !snapshot)
        } inspector: {
            GoldenSetInspector(model: model, scrolls: !snapshot, interactive: !snapshot)
        } runBar: {
            // Trials T4c: Evals saves as it goes, so its panel compares evals/ with the last commit.
            ImpactPanelHost(projectRoot: model.project, place: "Evals", revision: model.fileText.hashValue, dirty: true, base: .head, scope: ["evals/"])
            BuildPlaceRunBar(tone: model.tone, headline: model.design.runHeadline, line: model.design.runLine,
                        buttons: [("Add real cases", !model.readOnly || model.project == nil, { model.addSource(.failedRealCases) }),
                                  ("Freeze as v\(model.design.version)", model.design.freezeProblems.isEmpty, { model.freeze() })],
                        interactive: !snapshot)
        }
        .environment(\.wbTheme, t)
        .environment(\.colorScheme, t.isDark ? .dark : .light)
    }
}

/// "THE BARS, WITH INTERVALS": each bar's strip with its interval and a dashed bar you drag (D39).
struct BarsPanel: View {
    @Bindable var model: GoldenSetBuilderModel
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("THE BARS, WITH INTERVALS · \((model.design.examines.first ?? model.design.id).uppercased())").wbFont(11, .bold).foregroundStyle(t.text2.color)
                Spacer()
                if let tag = model.dataTag {
                    Text(tag.uppercased()).wbFont(10, .bold).foregroundStyle(t.mockInk.color)
                        .padding(.horizontal, 6).padding(.vertical, 2).background(t.mockFill.color, in: RoundedRectangle(cornerRadius: 4))
                }
            }
            ForEach(model.design.allBars) { b in row(b) }
            Text("Rates are drawn on their own scale; error rates from 0. A dashed line is the bar. A bar passes only when the whole interval clears it, so a small set cannot pass by luck.\(model.design.measuredFrom.map { " Measured: \($0)." } ?? "")")
                .wbFont(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background(t.surface.color, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.separator.color, lineWidth: 1))
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(t.canvas.color)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("The bars, with intervals")
    }

    private func color(_ v: BarVerdict) -> RGB {
        switch v { case .passes: return t.diffAddText; case .notProven: return t.mockInk; case .fails: return t.needsText; case .noData: return t.text3 }
    }

    @ViewBuilder private func row(_ b: GoldenBar) -> some View {
        let spec = MetricsPalette.spec(b.metric)
        let lo = min(spec.scale.lowerBound, b.measured?.lo ?? 1, b.bar), hi = max(spec.scale.upperBound, b.bar)
        HStack(spacing: 12) {
            Text(b.title).wbFont(12.5, .medium).foregroundStyle(t.text.color).frame(width: 140, alignment: .leading)
            GeometryReader { geo in
                let w = geo.size.width
                let x = { (v: Double) in CGFloat((v - lo) / max(0.0001, hi - lo)) * w }
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).fill(t.control.color.opacity(0.7)).frame(height: 10)
                    if let m = b.measured {
                        RoundedRectangle(cornerRadius: 3).fill(color(b.verdict).color.opacity(0.35))
                            .frame(width: max(3, x(m.hi) - x(m.lo)), height: 10).offset(x: x(m.lo))
                        Rectangle().fill(color(b.verdict).color).frame(width: 2.5, height: 14).offset(x: x(m.value) - 1)
                    }
                    Path { p in p.move(to: CGPoint(x: x(b.bar), y: 0)); p.addLine(to: CGPoint(x: x(b.bar), y: 22)) }
                        .stroke(t.text.color, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
                        .frame(height: 22)
                }
                .frame(height: 22)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                    guard interactive else { return }
                    let v = lo + Double(min(max(0, g.location.x), w) / max(1, w)) * (hi - lo)
                    model.setBar(b.metric, v)
                })
            }
            .frame(height: 22)
            .accessibilityElement()
            .accessibilityLabel("\(b.title) bar \(Measure.fmt(b.bar))")
            .accessibilityValue(b.line)
            .accessibilityAdjustableAction { dir in
                let step = (hi - lo) / 100
                model.setBar(b.metric, b.bar + (dir == .increment ? step : -step))
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(b.measured?.line(bar: b.bar, b.direction) ?? "no data").wbFont(12, mono: true).foregroundStyle(t.text.color)
                Text(b.verdict.rawValue).wbFont(12, .semibold).foregroundStyle(color(b.verdict).color)
            }
            .frame(width: 170, alignment: .leading)
        }
    }
}

struct GoldenSetInspector: View {
    @Bindable var model: GoldenSetBuilderModel
    var scrolls = true
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        let d = model.design
        if let s = model.selectedSource {
            BuildInspector(kicker: "Source", tag: model.dataTag, title: s.kind.title.capitalizedFirst, scrolls: scrolls) {
                if let tpl = s.template {
                    Text("Template").wbFont(12, .semibold).foregroundStyle(t.text2.color)
                    let options = s.kind == .adversarial ? GoldenTemplates.adversarial : GoldenTemplates.synthetic
                    if interactive {
                        Picker("", selection: Binding(get: { tpl }, set: { model.setTemplate(s.id, $0) })) {
                            ForEach(options, id: \.self) { Text($0).tag($0) }
                        }.labelsHidden()
                    } else {
                        Text("\(tpl) ▾").wbFont(12.5).foregroundStyle(t.text.color).padding(8).frame(maxWidth: .infinity, alignment: .leading)
                            .overlay(RoundedRectangle(cornerRadius: 7).stroke(t.separatorStrong.color.opacity(0.6)))
                    }
                }
                HStack {
                    Text("Cases").wbFont(12.5).foregroundStyle(t.text2.color)
                    Spacer()
                    BuildField(text: "\(s.count)", mono: true, interactive: interactive) { v in if let n = Int(v) { model.setCount(s.id, n) } }.frame(width: 80)
                }
                InspectorRow(key: "Labels", value: s.labels)
                InspectorRow(key: "Share of the set", value: "\(Int((d.share(s) * 100).rounded()))%\(s.kind == .synthetic ? " · cap 80%" : "")",
                             tint: s.kind == .synthetic && d.overCap ? t.needsText : nil)
                if let seed = s.seed { InspectorRow(key: "Seed", value: "\(seed)") }
                if let bm = s.benchmark, let src = EvalSources.table[bm] {
                    InspectorRow(key: "Benchmark", value: bm)
                    InspectorRow(key: "Licence", value: src.licence)
                    Text(EvalSources.shipLine).wbFont(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
                }
                if !s.isReal && d.realCount < d.builtCount {
                    BuildPlaceNote(tone: .caution, title: "Mostly built",
                              text: "Real cases are only \(d.realCount). The bars report real and synthetic separately so a model can't pass on synthetic alone.")
                }
                if interactive { SmallButton(title: "Remove this source", destructive: true) { model.remove(GoldenSetDesign.sourceBlockId(s)) } }
            }
        } else if let b = model.selectedBar {
            BuildInspector(kicker: b.metric == "judge_agreement" ? "Judge grader" : "Bar", tag: model.dataTag, title: b.label, scrolls: scrolls) {
                InspectorRow(key: "Passes when", value: "the \(b.direction.boundWord) \(b.direction == .atLeast ? "reaches" : "stays under") \(Measure.fmt(b.bar))")
                if interactive {
                    let spec = MetricsPalette.spec(b.metric)
                    Slider(value: Binding(get: { b.bar }, set: { model.setBar(b.metric, $0) }), in: min(spec.scale.lowerBound, b.bar)...max(spec.scale.upperBound, b.bar))
                        .accessibilityLabel("Bar for \(b.title)")
                }
                InspectorRow(key: "Measured", value: b.measured.map { b.everyItem ? $0.everyItemLine(b.direction) : "\($0.line) · n=\($0.n)" } ?? "no data")
                InspectorRow(key: "Real only", value: b.real.map { "\($0.line) · n=\($0.n)" } ?? "—")
                InspectorRow(key: "Synthetic only", value: b.synthetic.map { "\($0.line) · n=\($0.n)" } ?? "—")
                InspectorRow(key: "Verdict", value: b.verdict.rawValue, tint: b.verdict == .passes ? t.diffAddText : b.verdict == .fails ? t.needsText : t.mockInk)
                if b.metric == "judge_agreement", let j = d.judge {
                    InspectorRow(key: "Judge", value: j.model)
                    Text(j.line).wbFont(12).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
                    if let k = j.kappa { InspectorRow(key: "Cohen's kappa", value: String(format: "%.2f", k)) }
                    Text("Pairs come from evals/judges/\(j.id).jsonl: each item graded by the judge and by a person.").wbFont(11.5).foregroundStyle(t.text2.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if b.verdict == .notProven {
                    BuildPlaceNote(tone: .caution, title: "Not proven yet", text: "The interval straddles the bar. More cases narrow it: add real cases before freezing.")
                }
                if interactive { SmallButton(title: "Remove this bar", destructive: true) { model.remove(GoldenSetDesign.barBlockId(b.metric)) } }
            }
        } else {
            BuildInspector(kicker: "Golden set", tag: model.dataTag, title: "\(d.id) v\(d.version)", scrolls: scrolls) {
                InspectorRow(key: "Cases", value: "\(d.total)")
                InspectorRow(key: "Real", value: "\(d.realCount)")
                InspectorRow(key: "Built (synthetic, adversarial, benchmark)", value: "\(d.builtCount)")
                InspectorRow(key: "Synthetic share", value: "\(Int((d.syntheticShare * 100).rounded()))% · cap 80%", tint: d.overCap ? t.needsText : nil)
                InspectorRow(key: "Bars proven", value: "\(d.proven) of \(d.allBars.count)")
                if let m = d.measuredFrom { InspectorRow(key: "Measured on", value: m) }
                Text("Freezing writes evals/frozen/\(d.id).v\(d.version).yaml; Ship pins a set by that file. Numbers from the emulator rehearse the bars; only real-mode results promote (D18).")
                    .wbFont(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
                if !d.freezeProblems.isEmpty { BuildPlaceNote(tone: .bad, title: "Cannot freeze yet", text: d.freezeProblems.joined(separator: "; ")) }
            }
        }
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

// MARK: - Exam runs (LAB-2651)

@Observable
public final class ExamRunsModel {
    public private(set) var plan: ExamRunPlan
    public private(set) var workbench: WorkbenchModel
    public let project: String?
    public let readOnly: Bool
    public var message: String?
    public var showsFile = false
    @ObservationIgnored public var engine: EmulatorEngine?
    /// Trials T3e: the hold asked before each save (the app sets it for a system project). `evals/` is a file no trial
    /// run reads, so the hold lets it through; the hook keeps it honest if that ever changes.
    @ObservationIgnored public var saveAsLive: SaveAsLiveModel?

    public init(plan: ExamRunPlan, project: String? = nil, readOnly: Bool = true, engine: EmulatorEngine? = nil) {
        self.plan = plan; self.project = project; self.readOnly = readOnly; self.engine = engine
        workbench = WorkbenchModel(graph: Graph(), title: "", palette: [])
        rebuild()
    }

    func rebuild() {
        let fresh = workbench.graph.blocks.isEmpty
        let wb = WorkbenchModel.buildCanvas(plan.graph(), title: ExamRunPlan.file, tag: "EXAM RUNS", line: "\(plan.cells.count) set × version · \(plan.triggers.count) triggers",
                                            keeping: fresh ? nil : workbench, lock: "Sets, versions and triggers are added from the palette; the plan file is the source.")
        var st: [BlockID: BlockState] = [:]
        for v in plan.versions {
            let rs = plan.results.filter { $0.version == v.id }
            if let last = rs.last { st[ExamRunPlan.versionBlock(v)] = last.passed ? .lit : .error }
        }
        wb.states = st
        workbench = wb
        if fresh { wb.fit() }
    }

    public func addTrigger(_ k: ExamTrigger.Kind) {
        var n = 1
        while plan.triggers.contains(where: { $0.id == "\(k.rawValue)\(n == 1 ? "" : "_\(n)")" }) { n += 1 }
        plan.triggers.append(ExamTrigger(id: "\(k.rawValue)\(n == 1 ? "" : "_\(n)")", kind: k, hour: k == .schedule ? 2 : nil, every: k == .onVerdicts ? 50 : nil))
        save(); rebuild()
    }

    public func addVersion(_ v: ExamRunPlan.VersionRef) {
        guard !plan.versions.contains(v) else { return }
        plan.versions.append(v); save(); rebuild()
    }

    public func remove(_ blockId: BlockID) {
        if blockId.hasPrefix("trigger.") { plan.triggers.removeAll { ExamRunPlan.triggerBlock($0) == blockId } }
        if blockId.hasPrefix("version.") { plan.versions.removeAll { ExamRunPlan.versionBlock($0) == blockId } }
        if blockId.hasPrefix("set.") { plan.sets.removeAll { ExamRunPlan.setBlock($0) == blockId } }
        save(); rebuild()
    }

    /// Fires an event (by hand: every cell, or one set) and runs what it makes due on the emulator.
    @discardableResult
    public func fire(_ e: ExamEvent, trigger: String) -> [ExamRunPlan.Result] {
        guard let eng = engine else { message = "Start the emulator to run exams."; return [] }
        let due = plan.due(e)
        guard !due.isEmpty else { message = "Nothing is due for that event."; return [] }
        let rs = plan.run(due, trigger: trigger, engine: eng)
        message = "\(rs.count) exam run\(rs.count == 1 ? "" : "s") on the emulator (mock: they rehearse, never promote) · \(rs.filter(\.passed).count) passed"
        save(); rebuild()
        return rs
    }

    func save() {
        guard let p = project, !readOnly else { return }
        if let h = saveAsLive {
            let plan = self.plan
            h.changes = { [ExamRunPlan.file: try BuildPlaceFiles.data(plan.json)] }
            h.writeLive = { try plan.save(project: p) }
            h.saveAsLive()
            return
        }
        do { try plan.save(project: p) } catch { message = "Could not save \(ExamRunPlan.file): \(error.localizedDescription)" }
    }

    public var fileText: String { (try? BuildPlaceFiles.data(plan.json)).map { String(decoding: $0, as: UTF8.self) } ?? "" }

    var palette: [(String, [BuildPaletteItem])] {
        [("When", ExamTrigger.Kind.allCases.map { k in
            BuildPaletteItem(id: "trigger.\(k.rawValue)", kind: .gate, label: k.title.capitalizedFirst,
                             sub: k == .schedule ? "daily, an hour you pick" : k == .onVerdicts ? "every N new verdicts" : k == .onPackage ? "each composed package" : k == .onModelVersion ? "each registry version" : "Run now") { [weak self] in self?.addTrigger(k) }
        })]
    }
}

public struct ExamRunsView: View {
    @Bindable var model: ExamRunsModel
    let theme: ThemeName
    var snapshot = false
    public init(model: ExamRunsModel, theme: ThemeName = .daylight) { self.model = model; self.theme = theme }
    init(model: ExamRunsModel, theme: ThemeName, snapshot: Bool) { self.model = model; self.theme = theme; self.snapshot = snapshot }

    public var body: some View {
        let t = theme.tokens
        let p = model.plan
        let ran = p.results.count, passed = p.results.filter(\.passed).count
        BuildPlaceShell(workbench: model.workbench, palette: model.palette, showsFile: $model.showsFile, fileText: model.fileText,
                        help: "Which golden sets examine which versions, and when. Every run is labelled by its mode: emulator runs rehearse, real-mode runs promote.",
                        message: model.message, snapshot: snapshot) {
            EmptyView()
        } inspector: {
            ExamRunsInspector(model: model, scrolls: !snapshot, interactive: !snapshot)
        } runBar: {
            ImpactPanelHost(projectRoot: model.project, place: "Evals", revision: model.fileText.hashValue, dirty: true, base: .head, scope: ["evals/"])
            BuildPlaceRunBar(tone: ran == 0 ? .ready : passed == ran ? .running : .warning,
                        headline: "\(p.cells.count) planned", line: ran == 0 ? "no exam has run from this plan yet" : "\(ran) runs · \(passed) passed · newest \(p.results.last.map { "\($0.set) on \($0.version), \($0.mode)" } ?? "")",
                        buttons: [("Run all now", model.engine != nil, { model.fire(.manual(setId: nil, versionId: nil), trigger: "manual") })], interactive: !snapshot)
        }
        .environment(\.wbTheme, t)
        .environment(\.colorScheme, t.isDark ? .dark : .light)
    }
}

struct ExamRunsInspector: View {
    @Bindable var model: ExamRunsModel
    var scrolls = true
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        let p = model.plan
        BuildInspector(kicker: "Exam runs", tag: nil, title: "Which sets × which versions × when", scrolls: scrolls) {
            Text("THE MATRIX").wbFont(10.5, .bold).foregroundStyle(t.text2.color)
            ForEach(p.sets) { s in
                VStack(alignment: .leading, spacing: 4) {
                    Text(s.label).wbFont(12.5, .semibold).foregroundStyle(t.text.color)
                    ForEach(p.cells.filter { $0.set == s }) { c in
                        HStack {
                            Text(c.version.name).wbFont(12).foregroundStyle(t.text2.color)
                            Spacer()
                            if let r = p.last(c) {
                                Text(r.passed ? "passed" : "failed").wbFont(11.5, .semibold).foregroundStyle((r.passed ? t.diffAddText : t.needsText).color)
                                Text(r.mode.contains("mock") ? "mock" : "real").wbFont(11, mono: true).foregroundStyle(t.text3.color)
                            } else { Text("not run").wbFont(11.5).foregroundStyle(t.text3.color) }
                            if interactive {
                                Button("Run") { model.fire(.manual(setId: c.set.id, versionId: c.version.id), trigger: "manual") }
                                    .buttonStyle(.plain).wbFont(11.5, .semibold).foregroundStyle(t.accentText.color)
                            }
                        }
                    }
                }
                .padding(10).background(t.surface.color, in: RoundedRectangle(cornerRadius: 9))
            }
            Text("TRIGGERS").wbFont(10.5, .bold).foregroundStyle(t.text2.color).padding(.top, 4)
            ForEach(p.triggers) { tr in
                HStack {
                    Text(tr.kind.title.capitalizedFirst).wbFont(12.5).foregroundStyle(t.text.color)
                    Spacer()
                    Text(tr.label).wbFont(12).foregroundStyle(t.text2.color)
                }
            }
            Text("Runs from this plan use the emulator: they rehearse the bars and never open Ship's gate (D18). A connected runtime runs them in real mode.")
                .wbFont(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
        }
    }
}
