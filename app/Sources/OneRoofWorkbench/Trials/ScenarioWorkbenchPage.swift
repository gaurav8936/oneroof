import SwiftUI
import Observation
import OneRoofCore

// LAB-2562 · Trials T2e · Trials › Scenarios, the scenario workbench (design 08_trials § 5.3, handoff 03_scenario).
// Left: BLOCKS (inputs, cast, expectations, steps) that drag onto the canvas, or are picked with the keyboard and placed
// on the selected target. Middle: the story's header (◀ ▶ through the stories, Graph | YAML), the Given / When / Then
// strip, then two bands: the expected path (request → Intake → the recipe's stages → its gate with who answers → the
// systems it writes to) and then · probes (pink probes hung from the stop where their proof lives; within, never and
// expect path hang from the band), with cast answers as data blocks under their gate. Right: the probe inspector (its
// fields, matchers for writes, the last six results, its YAML live). The run bar: the last run's line, Run this
// scenario, Save. All logic is `ScenarioWorkbench` (OneRoofCore); this file draws it.

@Observable
public final class ScenarioWorkbenchPageModel {
    public let projectRoot: String
    public private(set) var project: SystemProject?
    /// The stories this page can open (`trials/scenarios/*`, `trials/faults/*`), sorted.
    public private(set) var files: [String] = []
    public private(set) var workbench: ScenarioWorkbench?
    /// Bumped on every change to the story, so the views redraw.
    public private(set) var revision = 0
    public var showYAML = false
    public var yamlDraft = ""
    public var message: String?
    public private(set) var lastRun: ScenarioRun?
    @ObservationIgnored let base: String

    public init(projectRoot: String, base: String = RunStore.defaultBase) {
        self.projectRoot = projectRoot; self.base = base
    }

    public func load() {
        guard let p = try? SystemProject.load(projectRoot) else { message = "The project does not open"; return }
        project = p
        // Stories first, then fault stories (each sorted), so the page opens on the first sample story.
        files = p.files.keys.filter { ScenarioCodec.isScenarioFile($0) }.sorted { a, b in
            let fa = a.contains("/faults/"), fb = b.contains("/faults/")
            return fa == fb ? a < b : !fa
        }
        if workbench == nil, let first = files.first { open(first) }
    }

    public func open(_ rel: String) {
        guard let p = project else { return }
        do {
            let wb = try ScenarioWorkbench.open(project: p, file: rel, store: RunStore(project: p, base: base))
            attach(wb)
            message = nil
        } catch { message = (error as? LocalizedError)?.errorDescription ?? "\(error)" }
    }

    /// A new story (`+ New`): empty given / when / then, safe on the emulator.
    public func newStory() {
        guard let p = project else { return }
        var n = 1
        let ids = Set(files.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension })
        while ids.contains("new-story-\(n)") { n += 1 }
        attach(ScenarioWorkbench.new(project: p, id: "new-story-\(n)", store: RunStore(project: p, base: base)))
    }

    func attach(_ wb: ScenarioWorkbench) {
        wb.undo.onChange = { [weak self] _ in self?.changed() }
        workbench = wb; lastRun = nil
        changed()
    }

    func changed() { revision += 1; yamlDraft = workbench?.yaml ?? "" }

    /// ◀ ▶: the story before / after this one.
    public func step(_ d: Int) {
        guard let f = workbench?.file, let i = files.firstIndex(of: f) else { return }
        let j = i + d
        if files.indices.contains(j) { open(files[j]) }
    }

    /// A gesture (drop, inspector edit, key) with its refusal shown as the message.
    public func act(_ f: (ScenarioWorkbench) throws -> Void) {
        guard let wb = workbench else { return }
        message = nil
        do { try f(wb) } catch { message = (error as? LocalizedError)?.errorDescription ?? "\(error)" }
        revision += 1
    }

    public func applyYAML() { act { try $0.applyYAML(yamlDraft) } }

    public func run() {
        act { wb in lastRun = try wb.run() }
    }

    public func save() {
        act { wb in
            let rel = try wb.save()
            message = "Saved \(rel)"
            if !files.contains(rel) { files = (files + [rel]).sorted() }
        }
    }

    /// The run bar's line: "Passed · 9 steps · 0.4 s · 6 of 6 probes held", or the stored run's.
    public var runLine: String {
        guard let r = lastRun else { return workbench.map { "\($0.probes.count) probe\($0.probes.count == 1 ? "" : "s") · not run since opened" } ?? "" }
        let held = r.probes.filter { $0.status == .held }.count
        let state: String
        switch r.result {
        case .pass: state = "Passed"
        case .fail: state = "Failed"
        case .skipped(let why): state = "Skipped: \(why)"
        case .changed: state = "Changed"
        default: state = "Unsteady"
        }
        return "\(state) · \(r.evidence?.trace.count ?? 0) steps · \(String(format: "%.1f", r.seconds)) s · all-mock · \(held) of \(r.probes.count) probes held"
    }
}

/// The palette item as dragged text ("palette:<index>").
private func dragText(_ i: Int) -> String { "palette:\(i)" }

struct ScenarioWorkbenchPage: View {
    @Bindable var model: ScenarioWorkbenchPageModel
    var snapshot = false
    @Environment(\.wbTheme) private var t

    var body: some View {
        let _ = model.revision
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Scrolling(enabled: !snapshot) { palette.padding(14) }.frame(width: 232)
                Divider()
                Scrolling(enabled: !snapshot) {
                    VStack(alignment: .leading, spacing: 14) {
                        head
                        if let m = model.message { Text(m).wbFont(12).foregroundStyle(t.text2.color) }
                        if model.workbench != nil {
                            strip
                            if model.showYAML { yamlView } else { bands }
                            Text("The top row is the expected path, drawn on the rig's blocks. Pink probes hang where the proof is. Drag a probe from the left onto a block or wire (or pick it and a target with the keyboard and press Return); the inspector fills in what it can see there.")
                                .wbFont(11.5).foregroundStyle(t.text3.color)
                        }
                    }
                    .padding(.horizontal, 20).padding(.vertical, 16)
                }
                .frame(maxWidth: .infinity)
                Divider()
                Scrolling(enabled: !snapshot) { inspector.padding(16) }.frame(width: 300)
            }
            runBar
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Scenarios, \(model.workbench?.scenario.id ?? "no story")")
    }

    // MARK: Palette

    private func section(_ title: String, _ items: [(Int, ScenarioPaletteItem)]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).wbFont(11, .bold).foregroundStyle(t.text2.color).padding(.top, 6)
            ForEach(items, id: \.0) { i, item in paletteRow(i, item) }
        }
    }

    private func paletteRow(_ i: Int, _ item: ScenarioPaletteItem) -> some View {
        let wb = model.workbench
        let selected = wb?.paletteSelection == i
        let (colors, sub): (BlockColors, String) = {
            switch item {
            case .sample(let s): return (t.block(.data), "Acme sample · \(s)")
            case .written: return (t.block(.data), "subject, body, files")
            case .followUp: return (t.block(.data), "same case, later")
            case .person(let p): return (t.block(.person), wb?.team.first { $0.id == p }?.name ?? p)
            case .probe(let k): return (t.rig(.probe), ScenarioWorkbench.probeHint(k))
            case .wait: return (t.block(.finish), "until a gate, or n minutes")
            case .fault: return (t.rig(.fault), "at a block")
            }
        }()
        let title: String = {
            if case .person(let p) = item { return wb?.team.first { $0.id == p }?.name ?? p }
            if case .sample = item { return "Request from a sample" }
            return item.title
        }()
        let row = HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 5).fill(colors.fill.color).overlay(RoundedRectangle(cornerRadius: 5).stroke(colors.border.color, lineWidth: 1.25))
                .frame(width: 26, height: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).wbFont(12, .semibold).foregroundStyle(t.text.color).lineLimit(1)
                Text(sub).wbFont(10.5).foregroundStyle(t.text3.color).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background((selected ? t.selection : t.canvas).color, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(t.separator.color, lineWidth: 1))
        return Group {
            if snapshot { row } else {
                row.draggable(dragText(i))
                    .onTapGesture { model.act { try $0.perform(.palette(i)) } }
                    .accessibilityLabel("\(title), \(sub)")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction(named: "Pick") { model.act { try $0.perform(.palette(i)) } }
            }
        }
    }

    private var palette: some View {
        let items = Array((model.workbench?.palette ?? []).enumerated()).map { ($0.offset, $0.element) }
        func of(_ f: (ScenarioPaletteItem) -> Bool) -> [(Int, ScenarioPaletteItem)] { items.filter { f($0.1) } }
        let samples = of { if case .sample = $0 { return true }; return false }
        return VStack(alignment: .leading, spacing: 4) {
            HStack { Text("BLOCKS").wbFont(11, .bold).foregroundStyle(t.text2.color); Spacer(); Text("drag onto the canvas").wbFont(10.5).foregroundStyle(t.text3.color) }
            section("INPUTS", Array(samples.prefix(snapshot ? 2 : samples.count)) + of { if case .written = $0 { return true }; if case .followUp = $0 { return true }; return false })
            section("CAST", Array(of { if case .person = $0 { return true }; return false }.prefix(snapshot ? 3 : 50)))
            section("EXPECTATIONS", of { if case .probe = $0 { return true }; return false })
            section("STEPS", of { if case .wait = $0 { return true }; if case .fault = $0 { return true }; return false })
        }
    }

    // MARK: Header and strip

    private var head: some View {
        let wb = model.workbench
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text(wb.map { s in (s.scenario.extra["code"]?.string.map { "\($0) · " } ?? "") + (s.scenario.title ?? s.scenario.id) } ?? "No story yet")
                    .wbFont(15, .semibold).foregroundStyle(t.text.color).lineLimit(1)
                TrialsPill(text: "SCENARIO", kind: .neutral)
                if wb?.isDirty == true { TrialsPill(text: "unsaved", kind: .amber) }
                if wb?.project.readOnly == true { TrialsPill(text: "read-only reference", kind: .neutral) }
                Spacer()
                if let src = wb?.scenario.traces?.source?.ref { Text("from \(src)").wbFont(11.5).foregroundStyle(t.text3.color).lineLimit(1) }
            }
            HStack(spacing: 8) {
                TrialsButton(title: "◀", interactive: !snapshot) { model.step(-1) }
                TrialsButton(title: "▶", interactive: !snapshot) { model.step(1) }
                TrialsButton(title: model.showYAML ? "Graph | YAML ▸ YAML" : "Graph | YAML ▸ Graph", interactive: !snapshot) {
                    if model.showYAML { model.applyYAML() }
                    model.showYAML.toggle()
                }
                TrialsButton(title: "Undo", enabled: wb?.undo.canUndo == true, interactive: !snapshot) { model.act { try $0.perform(.undo) } }
                TrialsButton(title: "Redo", enabled: wb?.undo.canRedo == true, interactive: !snapshot) { model.act { try $0.perform(.redo) } }
                TrialsButton(title: "+ New", interactive: !snapshot) { model.newStory() }
                Spacer()
                Text(wb?.file ?? "not saved yet").wbFont(11, mono: true).foregroundStyle(t.text3.color)
            }
        }
    }

    private var strip: some View {
        let s = model.workbench?.strip ?? (given: "", when: "", then: "")
        return HStack(alignment: .top, spacing: 12) {
            stripCard("GIVEN", s.given, target: .given)
            stripCard("WHEN", s.when, target: nil)
            stripCard("THEN", s.then, target: nil)
        }
    }

    private func stripCard(_ title: String, _ text: String, target: ScenarioDropTarget?) -> some View {
        let card = VStack(alignment: .leading, spacing: 6) {
            Text(title).wbFont(11, .bold).foregroundStyle(t.accentText.color)
            Text(text).wbFont(12.5).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true).lineLimit(snapshot ? 4 : nil)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(t.canvas.color, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.separator.color, lineWidth: 1))
        .accessibilityElement(children: .combine)
        return Group { if let target, !snapshot { card.modifier(DropOn(model: model, target: target)) } else { card } }
    }

    // MARK: Bands

    private var bands: some View {
        let wb = model.workbench
        let stops = wb?.stops ?? []
        let chips = wb?.probeChips ?? []
        let answers = wb?.answerChips ?? []
        return VStack(alignment: .leading, spacing: 12) {
            band("EXPECTED PATH") {
                // The app scrolls the band sideways; a snapshot (ImageRenderer draws no scroll view) wraps it in rows of five.
                if snapshot {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(stride(from: 0, to: stops.count, by: 5)), id: \.self) { start in
                            pathRow(stops, Array(start..<min(start + 5, stops.count)), chips: chips, answers: answers)
                        }
                    }
                } else {
                    ScrollView(.horizontal) { pathRow(stops, Array(stops.indices), chips: chips, answers: answers).padding(4) }
                }
            }
            band("THEN · PROBES") {
                let loose = chips.filter { $0.anchor == nil }
                if loose.isEmpty && chips.isEmpty {
                    Text("No probes yet: drop Within, Never or Expect path here, or a probe on a block above.").wbFont(12).foregroundStyle(t.text3.color)
                }
                HStack(spacing: 10) { ForEach(loose) { probeView($0) } ; Spacer(minLength: 0) }
            }
            .modifier(DropOn(model: model, target: .probes, enabled: !snapshot))
        }
    }

    private func pathRow(_ stops: [ScenarioWorkbench.Stop], _ idx: [Int], chips: [ScenarioWorkbench.ProbeChip], answers: [ScenarioWorkbench.AnswerChip]) -> some View {
        HStack(alignment: .top, spacing: 6) {
            ForEach(idx, id: \.self) { i in
                let s = stops[i]
                if i > 0 { wireArrow(from: stops[i - 1].id, to: s.id) }
                VStack(spacing: 6) {
                    stopView(s)
                    ForEach(chips.filter { $0.anchor == s.id }) { c in Text("↓").wbFont(10).foregroundStyle(t.text3.color); probeView(c) }
                    ForEach(answers.filter { $0.gate == s.id }) { a in Text("↑").wbFont(10).foregroundStyle(t.text3.color); answerView(a) }
                }
            }
        }
    }

    private func band<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).wbFont(10.5, .bold).foregroundStyle(t.text2.color)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(t.canvas.color, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(t.separator.color, lineWidth: 1))
            c()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(t.rigLaneFill.color, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.rigLaneEdge.color, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }

    private func colors(_ k: ScenarioWorkbench.Stop.Kind) -> BlockColors {
        switch k {
        case .request: return t.block(.data)
        case .intake: return t.rig(.place)
        case .stage: return t.block(.code)
        case .gate: return t.block(.person)
        case .system: return t.block(.write)
        }
    }

    private func stopView(_ s: ScenarioWorkbench.Stop) -> some View {
        let c = colors(s.kind)
        let selected = model.workbench.flatMap { wb in wb.targetSelection.flatMap { wb.targets.indices.contains($0) ? wb.targets[$0] : nil } } == .stop(s.id)
        let v = VStack(alignment: .leading, spacing: 2) {
            Text(s.label).wbFont(12, .semibold).foregroundStyle(c.ink.color).lineLimit(1)
            Text(s.sub).wbFont(10.5).foregroundStyle(c.sub.color).lineLimit(1)
        }
        .frame(width: 118, alignment: .leading)
        .padding(.horizontal, 9).padding(.vertical, 7)
        .background(c.fill.color, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke((selected ? t.rigWireSelected : c.border).color, lineWidth: s.kind == .intake ? 2.5 : selected ? 2 : 1.25))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(s.kind.rawValue) \(s.label), \(s.sub)")
        return Group {
            if snapshot || s.kind == .request { v } else {
                v.modifier(DropOn(model: model, target: .stop(s.id)))
                    .onTapGesture { model.act { wb in if let i = wb.targetIndex(.stop(s.id)) { try wb.perform(.target(i)) } } }
            }
        }
    }

    /// The wire between two stops: a pinned wire (on the path probe) draws in the selected colour; it takes drops.
    private func wireArrow(from: String, to: String) -> some View {
        let wb = model.workbench
        let w = wb?.wires.first { $0.from == from && $0.to == to }
        let pinned = w.map { w in (wb?.probes.first { $0.kind == .expectPath }?.value["wires"]?.array ?? []).contains { $0["from"]?.string == w.from && $0["to"]?.string == w.to } } ?? false
        let v = Text("→").wbFont(14, .semibold).foregroundStyle((pinned ? t.rigWireSelected : t.rigWire).color).frame(width: 16).padding(.top, 12)
            .accessibilityLabel(w.map { "wire \($0.id)" + (pinned ? ", pinned" : "") } ?? "next")
        return Group { if let w, !snapshot { v.modifier(DropOn(model: model, target: .wire(w.id))) } else { v } }
    }

    private func probeView(_ c: ScenarioWorkbench.ProbeChip) -> some View {
        let col = t.rig(.probe)
        let selected = model.workbench?.selectedProbe == c.index
        let v = HStack(spacing: 6) {
            if let s = c.status {
                Circle().fill((s == .held ? t.rigPass : s == .broke ? t.rigFail : t.text3).color).frame(width: 7, height: 7)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text("◎ " + c.label).wbFont(11.5, .semibold).foregroundStyle(col.ink.color).lineLimit(1)
                Text(c.sub).wbFont(10.5).foregroundStyle(col.sub.color).lineLimit(1)
            }
        }
        .frame(width: 118, alignment: .leading)
        .padding(.horizontal, 9).padding(.vertical, 6)
        .background(col.fill.color, in: UnevenRoundedRectangle(topLeadingRadius: 14, bottomLeadingRadius: 14, bottomTrailingRadius: 4, topTrailingRadius: 4))
        .overlay(UnevenRoundedRectangle(topLeadingRadius: 14, bottomLeadingRadius: 14, bottomTrailingRadius: 4, topTrailingRadius: 4)
            .stroke((selected ? t.rigWireSelected : col.border).color, lineWidth: selected ? 2 : 1.25))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("probe \(c.label), \(c.sub)" + (c.status.map { ", last run \($0.rawValue)" } ?? ""))
        return Group {
            if snapshot { v } else {
                v.onTapGesture { model.act { try $0.perform(.selectProbe(c.index)) } }
                    .accessibilityAction(named: "Move up") { model.act { $0.moveProbe(c.index, by: -1) } }
                    .accessibilityAction(named: "Move down") { model.act { $0.moveProbe(c.index, by: 1) } }
                    .accessibilityAction(named: "Delete") { model.act { $0.removeProbe(c.index) } }
            }
        }
    }

    private func answerView(_ a: ScenarioWorkbench.AnswerChip) -> some View {
        let c = t.block(.data)
        let v = VStack(alignment: .leading, spacing: 1) {
            Text("cast answer").wbFont(11.5, .semibold).foregroundStyle(c.ink.color)
            Text("\(a.answer)" + (a.after.map { " after \($0)" } ?? "")).wbFont(10.5).foregroundStyle(c.sub.color).lineLimit(1)
        }
        .frame(width: 118, alignment: .leading)
        .padding(.horizontal, 9).padding(.vertical, 6)
        .background(c.fill.color, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(c.border.color, lineWidth: 1.25))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("cast answer: \(a.name) answers \(a.answer)")
        return Group { if snapshot { v } else { v.modifier(DropOn(model: model, target: .answer(a.index))) } }
    }

    private var yamlView: some View {
        TextEditor(text: $model.yamlDraft)
            .font(.system(size: 12, design: .monospaced))
            .frame(minHeight: 360)
            .padding(8)
            .background(t.canvas.color, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.separator.color, lineWidth: 1))
            .accessibilityLabel("The story as YAML")
    }

    // MARK: Inspector

    private var inspector: some View {
        let wb = model.workbench
        return VStack(alignment: .leading, spacing: 10) {
            if let ins = wb?.inspector() {
                HStack {
                    Text("PROBE · \(ScenarioWorkbench.probeTitle(ins.kind).uppercased())").wbFont(11, .bold).foregroundStyle(t.text2.color)
                    Spacer()
                    if !snapshot {
                        TrialsButton(title: "↑") { model.act { try $0.perform(.moveUp) } }
                        TrialsButton(title: "↓") { model.act { try $0.perform(.moveDown) } }
                        TrialsButton(title: "✕") { model.act { try $0.perform(.delete) } }
                    }
                }
                Text(ins.title).wbFont(14, .semibold).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
                if ins.kind == .writes && !ins.systems.isEmpty {
                    Text("SYSTEM").wbFont(10.5, .bold).foregroundStyle(t.text3.color)
                    Text(ins.systems.joined(separator: " · ")).wbFont(12, mono: true).foregroundStyle(t.text.color)
                }
                Text("FIELDS").wbFont(10.5, .bold).foregroundStyle(t.text3.color)
                ForEach(Array(ins.rows.enumerated()), id: \.offset) { _, r in
                    FieldRow(key: r.key, value: r.value, interactive: !snapshot) { text in model.act { try $0.setField(ins.index, r.key, text) } }
                }
                if !snapshot { AddFieldRow { k, v in model.act { try $0.setField(ins.index, k, v) } } }
                if ins.kind == .writes {
                    Text("matchers: = value · mentions text · after \(ins.afterEvents.first ?? "an event") · count").wbFont(10.5).foregroundStyle(t.text3.color)
                }
                Text("LAST 6 RUNS").wbFont(10.5, .bold).foregroundStyle(t.text3.color)
                HStack(spacing: 5) {
                    if ins.lastSix.isEmpty { Text("no stored run yet").wbFont(11).foregroundStyle(t.text3.color) }
                    ForEach(Array(ins.lastSix.enumerated()), id: \.offset) { _, s in
                        RoundedRectangle(cornerRadius: 4).fill((s == .held ? t.rigPass : s == .broke ? t.rigFail : t.control).color)
                            .frame(width: 18, height: 18)
                            .overlay(Text(s == .held ? "✓" : s == .broke ? "✕" : "").wbFont(10, .bold).foregroundStyle(t.rigTagInk.color))
                            .accessibilityLabel(s?.rawValue ?? "not in that run")
                    }
                }
                Text(ins.yaml).wbFont(11, mono: true).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("PROBE INSPECTOR").wbFont(11, .bold).foregroundStyle(t.text2.color)
                Text("Select a probe to see its fields, the last six results and its YAML.").wbFont(12).foregroundStyle(t.text3.color)
                if let wb, !wb.answerChips.isEmpty {
                    Text("WHO ANSWERS").wbFont(10.5, .bold).foregroundStyle(t.text3.color).padding(.top, 8)
                    ForEach(wb.answerChips) { a in
                        Text("\(a.name) · \(a.answer)" + (a.gate.map { " at \($0)" } ?? "")).wbFont(12).foregroundStyle(t.text.color)
                    }
                }
            }
        }
    }

    // MARK: Run bar

    private var runBar: some View {
        let failed = model.lastRun.map { if case .fail = $0.result { return true }; return false } ?? false
        return HStack(spacing: 12) {
            Text("●").foregroundStyle((model.lastRun == nil ? t.text3 : failed ? t.rigFail : t.rigPass).color)
            Text(model.runLine).wbFont(12.5, .semibold).foregroundStyle(t.text.color).lineLimit(1)
            Spacer()
            TrialsButton(title: "Save", enabled: model.workbench?.isDirty == true && model.project?.readOnly == false, interactive: !snapshot) { model.save() }
            TrialsButton(title: "▶ Run this scenario", primary: true, interactive: !snapshot) { model.run() }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(t.window.color)
        .overlay(alignment: .top) { Rectangle().fill(t.separator.color).frame(height: 1) }
    }
}

/// A palette item dropped on a target (the dragged text names the palette row).
private struct DropOn: ViewModifier {
    let model: ScenarioWorkbenchPageModel
    let target: ScenarioDropTarget
    var enabled = true
    func body(content: Content) -> some View {
        if enabled {
            content.dropDestination(for: String.self) { items, _ in
                guard let s = items.first, s.hasPrefix("palette:"), let i = Int(s.dropFirst("palette:".count)),
                      let wb = model.workbench, wb.palette.indices.contains(i) else { return false }
                model.act { try $0.drop(wb.palette[i], on: target) }
                return true
            }
        } else { content }
    }
}

/// One inspector field: its key and a text field (Return applies; empty removes).
private struct FieldRow: View {
    let key: String
    let value: String
    var interactive = true
    let set: (String) -> Void
    @State private var text = ""
    @Environment(\.wbTheme) private var t
    var body: some View {
        HStack {
            Text(key).wbFont(11.5, mono: true).foregroundStyle(t.text.color).lineLimit(1)
            Spacer(minLength: 6)
            if interactive {
                TextField(key, text: $text).textFieldStyle(.plain).multilineTextAlignment(.trailing)
                    .font(.system(size: 11.5, design: .monospaced)).onSubmit { set(text) }
                    .onAppear { text = value }.onChange(of: value) { _, v in text = v }
                    .accessibilityLabel("\(key), \(value)")
            } else {
                Text(value).wbFont(11.5, mono: true).foregroundStyle(t.text2.color).lineLimit(1)
            }
        }
        .padding(.vertical, 3)
        .overlay(alignment: .bottom) { Rectangle().fill(t.separator.color).frame(height: 1) }
    }
}

private struct AddFieldRow: View {
    let add: (String, String) -> Void
    @State private var key = ""
    @State private var value = ""
    var body: some View {
        HStack {
            TextField("field", text: $key).textFieldStyle(.roundedBorder).font(.system(size: 11.5, design: .monospaced))
            TextField("value", text: $value).textFieldStyle(.roundedBorder).font(.system(size: 11.5, design: .monospaced))
                .onSubmit { add(key, value); key = ""; value = "" }
        }
        .accessibilityLabel("Add a field")
    }
}

extension ScenarioWorkbench {
    /// The palette's second line for an expectation (handoff wording).
    static func probeHint(_ k: Probe.Kind) -> String {
        switch k {
        case .routedTo: return "intent, recipe"
        case .asks: return "a person, a gate"
        case .writes: return "system, fields"
        case .never: return "something that must not happen"
        case .within: return "time, $, calls"
        case .expectPath: return "the blocks in order, pinned wires"
        case .tap: return "record a value, no check"
        case .toPerson: return "intake hands it to a person"
        case .refused: return "intake refuses it"
        case .followUp: return "a follow-up joins the case"
        }
    }
}
