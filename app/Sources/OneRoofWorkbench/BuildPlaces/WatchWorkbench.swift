import SwiftUI
import Observation
import OneRoofCore

// LAB-2644 · V2 F9 batch 3 · Evals › Build › Watch: drift watches on model slots, shadow blocks beside a live model, and
// the exam schedule (triggers), on one canvas. The run bar reads the drift watches on the emulator's record, runs the
// shadow on the samples (never shipped, never written) and fires the exams due on the clock. Changes write
// `evals/watch.yaml` and `triggers.yaml`.

@Observable
public final class WatchModel {
    public private(set) var design: WatchDesign
    public private(set) var workbench: WorkbenchModel
    public let project: String?
    public var message: String?
    public var showsFile = false
    public private(set) var readings: [String: DriftReading] = [:]
    public private(set) var shadowRuns: [String: ShadowRun] = [:]
    public private(set) var examFires: [WatchRunner.ExamFire] = []
    /// LAB-2797 · the judge's verdicts on each shadow's disagreements, and what the drifted watches started.
    public private(set) var judgements: [String: ShadowJudgement] = [:]
    public private(set) var driftFires: [TriggerFire] = []
    /// A plugged judge (a model-as-judge in real mode, a stub in tests); nil = the recorded verdicts.
    @ObservationIgnored public var judge: ((ShadowPair) -> ShadowVerdict?)?
    @ObservationIgnored public var judgeName: String?
    public private(set) var lastFired: [String: Date] = [:]
    @ObservationIgnored public var engine: EmulatorEngine?
    @ObservationIgnored public var now: () -> Date = { Date() }

    public init(design: WatchDesign, project: String? = nil, engine: EmulatorEngine? = nil) {
        self.design = design; self.project = project; self.engine = engine
        workbench = WorkbenchModel(graph: Graph(), title: "", palette: [])
        rebuild()
        if let s = design.shadows.first { workbench.selection = .block(WatchDesign.shadowBlock(s.id)) }
        else if let w = design.watches.first { workbench.selection = .block(WatchDesign.watchBlock(w.id)) }
    }

    public convenience init(project: String, readOnly: Bool? = nil, engine: EmulatorEngine? = nil) {
        self.init(design: WatchDesign.load(project: project, readOnly: readOnly), project: project, engine: engine)
    }

    public var readOnly: Bool { design.readOnly }

    func rebuild() {
        let fresh = workbench.graph.blocks.isEmpty
        let old = fresh ? nil : workbench
        let wb = WorkbenchModel(graph: design.graph(readings: readings, shadowRuns: shadowRuns, judgements: judgements), layout: design.layout(), title: WatchDesign.file, kindTag: "WATCH",
                                version: "\(design.watches.count) drift · \(design.shadows.count) shadow · \(design.schedule.count) scheduled exam\(design.schedule.count == 1 ? "" : "s")",
                                savedTo: "", palette: [])
        wb.checks = []
        wb.editor.structureLock = "Watches come from evals/watch.yaml and triggers.yaml: add one from the palette."
        if let old {
            wb.viewport = old.viewport; wb.zoom = old.zoom; wb.pan = old.pan
            if case .block(let b) = old.selection, wb.graph.block(b) != nil { wb.selection = .block(b) }
        }
        var st: [BlockID: BlockState] = [:]
        for w in design.watches {
            switch readings[w.id]?.verdict {
            case .drifted?: st[WatchDesign.watchBlock(w.id)] = .error
            case .holds?: st[WatchDesign.watchBlock(w.id)] = .lit
            default: if w.baseline == nil { st[WatchDesign.watchBlock(w.id)] = .dim }
            }
        }
        for s in design.shadows {
            if let r = shadowRuns[s.id], r.refused == nil {
                st[WatchDesign.shadowBlock(s.id)] = .lit
                st[WatchDesign.sinkBlock(s.id)] = r.disagreements.isEmpty ? .lit : .wait
            }
        }
        for f in examFires { st[WatchDesign.examBlock(f.set)] = f.failed ? .error : .lit }
        for (id, j) in judgements { st[WatchDesign.judgeBlock(id)] = j.trusted ? .lit : .wait }
        for f in driftFires { st[TriggerDesign.triggerBlock(f.trigger)] = .lit; st[TriggerDesign.targetBlock(f.starts)] = .lit }
        wb.states = st
        workbench = wb
        if fresh { wb.fit() }
    }

    func edit(_ done: String? = nil, _ change: (inout WatchDesign) throws -> Void) {
        var next = design
        do { try change(&next) } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            workbench.announce(message ?? "")
            return
        }
        design = next
        message = nil
        if let p = project, !readOnly {
            do { _ = try design.save(project: p) } catch { message = (error as? LocalizedError)?.errorDescription ?? "\(error)" }
        }
        rebuild()
        if let d = done { workbench.announce(d) }
    }

    public var selectedWatch: DriftWatch? {
        if case .block(let b) = workbench.selection, b.hasPrefix("watch:") { return design.watch(String(b.dropFirst(6))) }
        return nil
    }
    public var selectedShadow: ShadowBlock? {
        if case .block(let b) = workbench.selection {
            if b.hasPrefix("shadow:") { return design.shadow(String(b.dropFirst(7))) }
            if b.hasPrefix("disagreements:") { return design.shadow(String(b.dropFirst(14))) }
        }
        return nil
    }
    public var selectedTrigger: Trigger? {
        if case .block(let b) = workbench.selection, b.hasPrefix("trigger:") { return design.triggers.trigger(String(b.dropFirst(8))) }
        return nil
    }

    // MARK: Edits

    public func addWatch(on target: String) { var id = ""; edit("Added a drift watch") { id = try $0.addWatch(on: target) }; if !id.isEmpty { workbench.selection = .block(WatchDesign.watchBlock(id)) } }
    public func addShadow(beside t: String, candidate: String) { var id = ""; edit("Added a shadow") { id = try $0.addShadow(beside: t, candidate: candidate) }; if !id.isEmpty { workbench.selection = .block(WatchDesign.shadowBlock(id)) } }
    public func scheduleExam(_ set: String) { var id = ""; edit("Scheduled \(set)") { id = try $0.scheduleExam(set) }; if !id.isEmpty { workbench.selection = .block(TriggerDesign.triggerBlock(id)) } }
    public func onExamFail(_ set: String, starts: String) { edit("A failed \(set) exam starts \(TriggerDesign.targetTitle(starts))") { _ = try $0.onExamFail(set, starts: starts) } }
    public func setBar(_ id: String, _ bar: Double) { edit("Bar \(String(format: "%.2f", bar))") { try $0.updateWatch(id) { $0.bar = bar } } }
    public func setWindow(_ id: String, _ n: Int) { edit("Last \(n) cases") { try $0.updateWatch(id) { $0.window = n } } }
    public func remove(_ id: String) { edit("Removed") { try $0.remove(id) } }
    /// LAB-2797 · a drift on `watch` starts `starts` (default Train's pipeline).
    public func onDrift(_ watch: String, starts: String = "pipeline:train") {
        var id = ""
        edit("A drift on \(watch) starts \(TriggerDesign.targetTitle(starts))") { id = try $0.onDrift(watch, starts: starts) }
        if !id.isEmpty { workbench.selection = .block(TriggerDesign.triggerBlock(id)) }
    }

    // MARK: Runs on the emulator

    public func setBaseline(_ id: String) {
        guard let e = engine, let w = design.watch(id) else { message = "Start the emulator to take a baseline."; return }
        do {
            let b = try WatchRunner.baseline(w, engine: e, at: now())
            edit("Baseline taken: \(b.baseline?.line ?? "")") { try $0.updateWatch(id) { $0 = b } }
            read()
        } catch { message = (error as? LocalizedError)?.errorDescription ?? "\(error)"; workbench.announce(message ?? "") }
    }

    @discardableResult
    public func read() -> [DriftReading] {
        guard let e = engine else { message = "Start the emulator to read the watches."; return [] }
        var out: [DriftReading] = []
        for w in design.watches { let r = WatchRunner.read(w, engine: e); readings[w.id] = r; out.append(r) }
        message = out.first { $0.verdict == .drifted }?.line
        // LAB-2797 · a drifted watch fires its triggers (Train queued, an exam or a recipe as each says).
        if let p = project, let sp = try? SystemProject.load(p) {
            let fires = WatchRunner.fireDrifted(design, readings: out, engine: e, project: sp, at: now())
            driftFires += fires
            if !fires.isEmpty { message = (message.map { $0 + " · " } ?? "") + fires.map { "\($0.trigger): \($0.outcome) \(TriggerDesign.targetTitle($0.starts))" }.joined(separator: ", ") }
        }
        rebuild()
        workbench.announce(out.map(\.line).joined(separator: ". "))
        return out
    }

    @discardableResult
    public func runShadow(_ id: String) -> ShadowRun? {
        guard let e = engine, let p = project, let s = design.shadow(id) else { message = "Start the emulator to run the shadow."; return nil }
        let r = WatchRunner.shadow(s, engine: e, project: p)
        shadowRuns[id] = r
        message = r.refused
        // LAB-2797 · the judge, when one is plugged or verdicts are recorded for this shadow.
        if r.refused == nil, judge != nil || FileManager.default.fileExists(atPath: (p as NSString).appendingPathComponent(ShadowJudge.file(id))) {
            judgements[id] = ShadowJudge.judge(r, project: p, plugged: judge, name: judgeName)
        }
        rebuild()
        workbench.selection = .block(WatchDesign.sinkBlock(id))
        workbench.announce(r.line)
        return r
    }

    @discardableResult
    public func runDueExams() -> [WatchRunner.ExamFire] {
        guard let e = engine, let p = project, let sp = try? SystemProject.load(p) else { message = "Start the emulator to run the exams."; return [] }
        var plan = ExamRunPlan.load(project: p)
        let fires = WatchRunner.runDueExams(design, now: now(), lastFired: lastFired, engine: e, project: sp, plan: &plan)
        for f in fires { lastFired[f.trigger] = now() }
        if !fires.isEmpty, !readOnly { try? plan.save(project: p) }
        examFires += fires
        message = fires.isEmpty ? "No exam is due on the emulator's clock." : nil
        rebuild()
        return fires
    }

    public var fileText: String { (try? String(data: BuildPlaceFiles.data(design.json), encoding: .utf8)) ?? "" }

    var tone: BuildPlaceRunBar.Tone {
        if !design.problems.isEmpty || readings.values.contains(where: { $0.verdict == .drifted }) || examFires.last?.failed == true { return .problem }
        return readings.isEmpty && shadowRuns.isEmpty ? .ready : .running
    }
    var headline: String {
        if let p = design.problems.first { _ = p; return "\(design.problems.count) to fix" }
        if let d = readings.values.first(where: { $0.verdict == .drifted }) { return "\(d.watch) drifted" + (driftFires.isEmpty ? "" : " · \(driftFires.count) trigger\(driftFires.count == 1 ? "" : "s") fired") }
        if let s = shadowRuns.values.first { return s.chip }
        return "\(design.watches.count) watch\(design.watches.count == 1 ? "" : "es") · \(design.shadows.count) shadow"
    }
    var line: String {
        if let p = design.problems.first { return p }
        if let s = selectedShadow, let r = shadowRuns[s.id] { return r.line + (judgements[s.id].map { " · judge: " + $0.chip } ?? "") }
        if let r = readings.values.sorted(by: { $0.watch < $1.watch }).first { return r.line }
        if let f = examFires.last { return "\(f.set) ran on the schedule (\(f.trigger)): \(f.failed ? "failed its bar" : "passed")" + (f.started.isEmpty ? "" : " · started \(f.started.map(\.starts).joined(separator: ", "))") }
        return "A drift watch compares a baseline with the newest cases; a shadow runs a candidate beside the live model and never ships."
    }

    var palette: [(String, [BuildPaletteItem])] {
        let editable = !readOnly
        let slots = design.slots.keys.sorted()
        let first = slots.first { design.slots[$0] == "matcher" } ?? slots.first
        let cand = design.versions.last { v in first.map { design.slots[$0].map { v.hasPrefix($0 + " ") } ?? false } ?? false }
        return [("Watch", [
            BuildPaletteItem(id: "watch.drift", kind: .code, label: "Drift watch", sub: "on a model slot · PSI bar", enabled: editable && first != nil) { [weak self] in if let f = first { self?.addWatch(on: f) } },
            BuildPaletteItem(id: "watch.shadow", kind: .small, label: "Shadow", sub: cand.map { "\($0) beside the live model" } ?? "train a candidate first", enabled: editable && cand != nil) { [weak self] in
                if let f = first, let c = cand { self?.addShadow(beside: f, candidate: c) }
            },
            BuildPaletteItem(id: "watch.ondrift", kind: .gate, label: "On drift → Train", sub: "a watch_drifted trigger", enabled: editable && !design.watches.isEmpty) { [weak self] in
                guard let self else { return }
                self.onDrift(self.selectedWatch?.id ?? self.design.watches.first?.id ?? "any")
            },
        ]), ("Exam schedule", design.triggers.examSets.map { s in
            BuildPaletteItem(id: "schedule.\(s)", kind: .gate, label: "Exam · \(s)", sub: "every day at 02:00", enabled: editable) { [weak self] in self?.scheduleExam(s) }
        })]
    }
}

public struct WatchView: View {
    @Bindable var model: WatchModel
    let theme: ThemeName
    var snapshot = false
    public init(model: WatchModel, theme: ThemeName = .daylight) { self.model = model; self.theme = theme }
    init(model: WatchModel, theme: ThemeName, snapshot: Bool) { self.model = model; self.theme = theme; self.snapshot = snapshot }

    public var body: some View {
        let t = theme.tokens
        BuildPlaceShell(workbench: model.workbench, palette: model.palette, showsFile: $model.showsFile, fileText: model.fileText,
                        help: "Drift watches read the record; a shadow runs beside the live model on the samples and never ships or writes; scheduled exams are triggers.",
                        message: model.message, snapshot: snapshot) {
            EmptyView()
        } inspector: {
            WatchInspector(model: model, scrolls: !snapshot, interactive: !snapshot)
        } runBar: {
            BuildPlaceRunBar(tone: model.tone, headline: model.headline, line: model.line,
                             buttons: [("Read the watches", model.engine != nil, { model.read() }),
                                       ("Run the shadow", model.engine != nil && !model.design.shadows.isEmpty, { if let s = model.selectedShadow ?? model.design.shadows.first { model.runShadow(s.id) } }),
                                       ("Run due exams", model.engine != nil, { model.runDueExams() })],
                             interactive: !snapshot)
        }
        .environment(\.wbTheme, t)
        .environment(\.colorScheme, t.isDark ? .dark : .light)
    }
}

struct WatchInspector: View {
    @Bindable var model: WatchModel
    var scrolls = true
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        let d = model.design
        if let w = model.selectedWatch { watch(w, d) }
        else if let s = model.selectedShadow { shadow(s, d) }
        else if let tr = model.selectedTrigger {
            BuildInspector(kicker: tr.kind == .watchDrifted ? "On drift · \(tr.kind.title)" : "Exam schedule · \(tr.kind.title)", tag: d.readOnly ? "read-only" : nil, title: tr.id, scrolls: scrolls) {
                InspectorRow(key: "Starts", value: TriggerDesign.targetTitle(tr.starts))
                InspectorRow(key: "Says", value: tr.sentence)
                if let why = d.triggers.refusal(tr) { BuildPlaceNote(tone: .bad, title: "Won't fire", text: why) }
                Text("The schedule is a trigger: it is in triggers.yaml with the Emulator's other triggers.").wbFont(12).foregroundStyle(t.text2.color)
            }
        } else {
            BuildInspector(kicker: "Watch", title: d.projectName, scrolls: scrolls) { Text("Select a watch, a shadow or a scheduled exam.").wbFont(12.5).foregroundStyle(t.text2.color) }
        }
    }

    private func watch(_ w: DriftWatch, _ d: WatchDesign) -> some View {
        let edit = interactive && !d.readOnly
        let r = model.readings[w.id]
        return BuildInspector(kicker: "Drift watch", tag: d.readOnly ? "read-only" : nil, title: w.id, scrolls: scrolls) {
            InspectorRow(key: "Model slot", value: w.target)
            InspectorRow(key: "Measure", value: "label shares · PSI")
            InspectorRow(key: "Bar", value: String(format: "PSI < %.2f", w.bar))
            InspectorRow(key: "Window", value: "newest \(w.window) cases")
            if edit {
                HStack {
                    SmallButton(title: "Bar −0.05") { model.setBar(w.id, max(0.05, w.bar - 0.05)) }
                    SmallButton(title: "Bar +0.05") { model.setBar(w.id, min(2, w.bar + 0.05)) }
                }
            }
            if let b = w.baseline {
                InspectorRow(key: "Baseline", value: b.line)
                InspectorRow(key: "Taken from", value: "\(w.baselineFrom ?? "?")\(w.baselineAt.map { " · \($0.prefix(10))" } ?? "")")
            } else {
                BuildPlaceNote(tone: .caution, title: "No baseline", text: "Run a few samples, then take the baseline from the record.")
            }
            if let r {
                InspectorRow(key: "Now", value: r.recent.line)
                BuildPlaceNote(tone: r.verdict == .drifted ? .bad : r.verdict == .holds ? .good : .caution, title: r.verdict.rawValue, text: r.line)
            }
            if interactive && model.engine != nil && !d.readOnly { SmallButton(title: "Take the baseline from the record", primary: w.baseline == nil) { model.setBaseline(w.id) } }
            let starts = d.driftTriggers(for: w.id)
            InspectorRow(key: "On drift", value: starts.isEmpty ? "nothing starts" : starts.map { "\($0.id) → \(TriggerDesign.targetTitle($0.starts))" }.joined(separator: ", "))
            if edit && starts.isEmpty { SmallButton(title: "On drift, start Train") { model.onDrift(w.id) } }
            if edit { SmallButton(title: "Remove the watch", destructive: true) { model.remove(w.id) } }
        }
    }

    private func shadow(_ s: ShadowBlock, _ d: WatchDesign) -> some View {
        let r = model.shadowRuns[s.id]
        return BuildInspector(kicker: "Shadow · never ships", tag: d.readOnly ? "read-only" : nil, title: s.candidate, scrolls: scrolls) {
            InspectorRow(key: "Beside", value: s.beside)
            InspectorRow(key: "Runs on", value: s.on)
            InspectorRow(key: "Compared with", value: "the live model's recorded answers")
            InspectorRow(key: "Writes", value: "none · no case, no slot, no promotion")
            if let r {
                if let why = r.refused { BuildPlaceNote(tone: .bad, title: "Not run", text: why) }
                else {
                    InspectorRow(key: "Agrees", value: r.agreement.line)
                    InspectorRow(key: "Disagrees", value: "\(r.disagreements.count) of \(r.pairs.count)")
                    ForEach(r.disagreements.prefix(6)) { p in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(p.sample) · pair \(p.index + 1)").wbFont(11, .semibold, mono: true).foregroundStyle(t.text.color)
                            Text("live: \(p.incumbent) · \(s.candidate): \(p.candidate)").wbFont(11.5, .semibold).foregroundStyle(t.needsText.color)
                            Text(p.new).wbFont(11).foregroundStyle(t.text2.color).lineLimit(2)
                        }
                        .padding(6).frame(maxWidth: .infinity, alignment: .leading)
                        .background(t.control.color, in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
            if let j = model.judgements[s.id] {   // LAB-2797
                BuildPlaceNote(tone: j.trusted ? .good : .caution, title: "Judge: \(j.chip)", text: j.line)
                ForEach(Array(j.verdicts.prefix(4).enumerated()), id: \.offset) { _, v in InspectorRow(key: v.pair, value: v.winner + (v.why.map { " · \($0)" } ?? "")) }
            } else if r != nil, r?.refused == nil {
                Text("No judge verdicts yet: \(ShadowJudge.file(s.id)) holds recorded ones; no paid judge is called on the emulator.").wbFont(11.5).foregroundStyle(t.text2.color)
            }
            if interactive && model.engine != nil { SmallButton(title: "Run beside the live model", primary: true) { model.runShadow(s.id) } }
            if interactive && !d.readOnly { SmallButton(title: "Remove the shadow", destructive: true) { model.remove(s.id) } }
        }
    }
}
