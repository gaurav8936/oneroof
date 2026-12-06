import SwiftUI
import Observation
import OneRoofCore

// LAB-2634 · V2 F9 batch 1 · The labelling queue designer (Train › Build › Labelling queue): label-next drawn as a queue
// workbench in the review queue's shape (the Factory's gate inspector: Who · Shows · Answers · SLA), fed by the
// reviewers' corrections, rejections and escalations, with its `label` answer wired to Train's label-next dataset block.
// F6's build-place pattern: the canvas is drawn from `train/labelling/<id>.yaml`; the palette and the inspector change
// it and write it (with the queue as fed, `<id>.jsonl`). The cases come from the open project's emulator record.

@Observable
public final class LabellingQueueModel {
    public private(set) var queue: LabellingQueue
    public private(set) var items: [LabellingQueue.Item]
    public private(set) var workbench: WorkbenchModel
    public let project: String?
    public let readOnly: Bool
    public let team: TeamRegistry?
    public let recipes: [String]
    public var message: String?
    public var showsFile = false
    public var dataTag: String?
    /// Reads the record again (the emulator's cases and work); the app sets it.
    @ObservationIgnored public var readRecord: (() -> (cases: [JSONValue], work: [JSONValue]))?
    @ObservationIgnored public var saveAsLive: SaveAsLiveModel?
    /// Train's pipeline hears the new label-next count (the app points it at the pipeline model).
    @ObservationIgnored public var onFed: ((Int) -> Void)?

    public init(queue: LabellingQueue, cases: [JSONValue] = [], work: [JSONValue] = [], project: String? = nil, readOnly: Bool = true,
                team: TeamRegistry? = nil, recipes: [String] = [], dataTag: String? = nil) {
        self.queue = queue; self.project = project; self.readOnly = readOnly; self.team = team; self.recipes = recipes; self.dataTag = dataTag
        let collected = project.map { queue.labels(project: $0) } ?? []
        labels = collected
        items = queue.items(cases: cases, work: work, done: queue.done(collected))
        lastRecord = (cases, work)
        labeller = Self.defaultLabeller(queue: queue, team: team)
        workbench = WorkbenchModel(graph: Graph(), title: "", palette: [])
        rebuild()
        workbench.selection = .block(LabellingQueue.queueBlock)
    }

    /// The project's saved queue (else the default), its team and recipes, over the given record.
    public convenience init(project: String, readOnly: Bool, cases: [JSONValue], work: [JSONValue]) {
        let recipes = ((try? FileManager.default.contentsOfDirectory(atPath: (project as NSString).appendingPathComponent("recipes"))) ?? [])
            .filter { $0.hasSuffix(".yaml") }.map { ($0 as NSString).deletingPathExtension }.sorted()
        self.init(queue: LabellingQueue.load(project: project), cases: cases, work: work, project: project, readOnly: readOnly,
                  team: TeamRegistry.load(project: project), recipes: recipes, dataTag: readOnly ? "example data" : nil)
    }

    /// How many cases Train's label-next block takes now.
    public var labelNext: Int { queue.batchCount(items) }

    // MARK: Labels (LAB-2767)

    /// The labels collected so far (the labels file).
    public private(set) var labels: [LabellingQueue.Label] = []
    /// Who is labelling: a person in the Who card (the first by default).
    public var labeller: String?
    @ObservationIgnored private var lastRecord: (cases: [JSONValue], work: [JSONValue]) = ([], [])

    static func defaultLabeller(queue: LabellingQueue, team: TeamRegistry?) -> String? {
        guard let w = queue.who, let t = team else { return nil }
        switch t.resolve(w) { case .role(let r)?: return r.people.first; case .person(let p)?: return p.id; case nil: return nil }
    }

    /// The people who may label (the Who card's people, or the Who person).
    public var labellers: [TeamPerson] {
        guard let w = queue.who, let t = team else { return [] }
        switch t.resolve(w) { case .role(let r)?: return r.people.compactMap(t.person); case .person(let p)?: return [p]; case nil: return [] }
    }

    /// Labels that went to Train (newest per case).
    public var labelledForTrain: [LabellingQueue.Label] { queue.labelledForTrain(labels) }

    /// Records an answer for a case in the queue (the inspector's answer buttons): written to the labels file, the case
    /// leaves the queue (unless the answer reminds), and Train hears the new count.
    @discardableResult
    public func answer(_ caseId: String, _ answer: String, label: String? = nil) -> Bool {
        guard let p = project else { message = "Open a project to collect labels."; return false }
        guard let item = items.first(where: { $0.caseId == caseId }) else { message = "\(caseId) is not in the queue."; return false }
        guard let by = labeller else { message = "Pick who is labelling: a person in the Who card."; return false }
        do {
            let l = try queue.record(project: p, item: item, answer: answer, label: label, by: by, readOnly: readOnly)
            labels.append(l)
            items = queue.items(cases: lastRecord.cases, work: lastRecord.work, done: queue.done(labels))
            message = nil
            save()
            rebuild()
            workbench.announce("\(caseId): \(answer)" + (l.label.map { " “\($0)”" } ?? "") + " · \(labelledForTrain.count) labelled for Train")
            return true
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            workbench.announce(message ?? "")
            return false
        }
    }

    func rebuild() {
        let fresh = workbench.graph.blocks.isEmpty
        let old = fresh ? nil : workbench
        var layout = queue.layout()
        if let old { for (k, v) in old.layout.positions where layout.positions[k] != nil { layout.positions[k] = v } }
        let wb = WorkbenchModel(graph: queue.graph(items: items, team: team, labelled: queue.labelledForTrain(labels).count), layout: layout, title: queue.file, kindTag: "LABELLING QUEUE",
                                version: "feeds Train › \(queue.feeds.replacingOccurrences(of: "_", with: "-")) · same shape as a review queue", savedTo: "", palette: [])
        wb.checks = []
        wb.editor.structureLock = "The queue is set from the palette and the inspector: its file is the source."
        if let old {
            wb.viewport = old.viewport; wb.zoom = old.zoom; wb.pan = old.pan
            if case .block(let b) = old.selection, wb.graph.block(b) != nil { wb.selection = .block(b) }
        }
        var st: [BlockID: BlockState] = [:]
        for s in LabellingQueue.Signal.allCases { st["signal.\(s.rawValue)"] = queue.order.contains(s) ? (queue.counts(items)[s] ?? 0) > 0 ? .lit : .normal : .dim }
        if labelNext > 0 { st["train"] = .lit; st[LabellingQueue.queueBlock] = .lit }
        if !queue.problems(team: team).isEmpty { st[LabellingQueue.queueBlock] = .error }
        wb.states = st
        if labelNext > 0 { wb.tokens = ["train": "\(labelNext)"] }
        workbench = wb
        if fresh { wb.fit() }
    }

    func edit(_ change: (inout LabellingQueue) -> Void) {
        if readOnly && project != nil { message = "The reference is read-only: copy it to design its labelling queue."; return }
        change(&queue)
        if !labellers.contains(where: { $0.id == labeller }) { labeller = Self.defaultLabeller(queue: queue, team: team) }
        message = queue.problems(team: team).first
        save()
        rebuild()
    }

    /// Reads the record again and feeds the queue (the run bar's Refresh).
    public func refresh() {
        guard let r = readRecord?() else { return }
        lastRecord = (r.cases, r.work)
        if let p = project { labels = queue.labels(project: p) }
        items = queue.items(cases: r.cases, work: r.work, done: queue.done(labels))
        save()
        rebuild()
        workbench.announce("\(items.count) cases in the queue; the next batch sends \(labelNext) to Train.")
    }

    func save() {
        guard let p = project, !readOnly, queue.problems(team: team).isEmpty else { onFed?(labelNext); return }
        let q = queue, its = items
        if let h = saveAsLive {
            h.changes = { [q.file: try BuildPlaceFiles.data(q.json)] }
            h.writeLive = { _ = try q.save(project: p, items: its, readOnly: false) }
            h.saveAsLive()
        } else {
            do { _ = try q.save(project: p, items: its, readOnly: false) } catch { message = (error as? LocalizedError)?.errorDescription ?? "\(error)" }
        }
        onFed?(labelNext)
    }

    // MARK: Actions

    public func setWho(_ w: String?) { edit { $0.setWho(w) } }
    public func toggle(_ s: LabellingQueue.Signal) { edit { $0.toggle(s) } }
    public func move(_ s: LabellingQueue.Signal, by d: Int) { edit { $0.move(s, by: d) } }
    public func setAnswer(_ a: String, to target: String) { edit { $0.setAnswer(a, to: target) } }
    public func setAnswers(_ ids: [String]) { edit { $0.setAnswers(ids) } }
    public func toggleShows(_ f: String) { edit { $0.toggleShows(f) } }
    public func setBatch(_ n: Int) { edit { $0.setBatch(n) } }
    public func setSLA(hours: Double?, then: String) { edit { $0.setSLA(hours: hours, then: then) } }
    public func toggleSource(_ r: String) { edit { $0.toggleSource(r) } }

    public var fileText: String { (try? BuildPlaceFiles.data(queue.json)).map { String(decoding: $0, as: UTF8.self) } ?? "" }

    var tone: BuildPlaceRunBar.Tone { !queue.problems(team: team).isEmpty ? .problem : labelNext > 0 ? .running : .ready }
    var headline: String { !queue.problems(team: team).isEmpty ? "Cannot feed Train" : labelNext > 0 ? "Feeding Train" : "Queue empty" }
    var line: String {
        if let p = queue.problems(team: team).first { return p }
        let c = queue.counts(items)
        let parts = queue.order.compactMap { s in c[s].map { "\($0) \(s.title)" } }
        let done = labelledForTrain.count
        return "\(items.count) case\(items.count == 1 ? "" : "s") · " + (parts.isEmpty ? "no signal yet" : parts.joined(separator: " · ")) + " · next batch \(labelNext) → Train › label next"
            + (done > 0 ? " · \(done) labelled" : "")
    }

    var palette: [(String, [BuildPaletteItem])] {
        let editable = !readOnly || project == nil
        return [
            ("Signals (click to turn on or off)", LabellingQueue.Signal.allCases.map { s in
                BuildPaletteItem(id: "signal.\(s.rawValue)", kind: .data, label: s.title.capitalizedFirst, sub: queue.order.contains(s) ? "on · \(s.why)" : "off", enabled: editable) { [weak self] in self?.toggle(s) }
            }),
            ("Answers", [
                BuildPaletteItem(id: "answer.escalate", kind: .person, label: "Escalate", sub: "a second opinion from a card", enabled: editable && !queue.answers.contains { $0.id == "escalate" }) { [weak self] in
                    guard let self else { return }
                    let card = self.team?.roles.first { $0.registerRole == "escalation" }?.id ?? self.team?.roles.last?.id ?? "remind"
                    self.edit { $0.answers.append(.init("escalate", to: card)) }
                },
                BuildPaletteItem(id: "answer.label", kind: .data, label: "Label → Train", sub: "the answer that teaches", enabled: editable && !queue.answers.contains { $0.to == "train" }) { [weak self] in
                    self?.edit { q in if let i = q.answers.firstIndex(where: { $0.id == "label" }) { q.answers[i].to = "train" } else { q.answers.insert(.init("label", to: "train"), at: 0) } }
                },
            ]),
            ("Same as a review queue", [
                BuildPaletteItem(id: "sla", kind: .code, label: "SLA", sub: queue.slaHours.map { "\(TeamDesign.fmt($0))h then \(queue.slaThen)" } ?? "none", enabled: editable) { [weak self] in
                    guard let self else { return }
                    self.setSLA(hours: self.queue.slaHours == nil ? 72 : nil, then: self.queue.slaThen)
                },
            ]),
        ]
    }
}

public struct LabellingQueueView: View {
    @Bindable var model: LabellingQueueModel
    let theme: ThemeName
    var snapshot = false
    public init(model: LabellingQueueModel, theme: ThemeName = .daylight) { self.model = model; self.theme = theme }
    init(model: LabellingQueueModel, theme: ThemeName, snapshot: Bool) { self.model = model; self.theme = theme; self.snapshot = snapshot }

    public var body: some View {
        let t = theme.tokens
        BuildPlaceShell(workbench: model.workbench, palette: model.palette, showsFile: $model.showsFile, fileText: model.fileText,
                        help: "Label next, as a queue: what a reviewer corrected teaches most, so it comes first. A label goes to Train's label-next block; the pipeline trains on it next.",
                        message: model.message, snapshot: snapshot) {
            EmptyView()
        } inspector: {
            LabellingInspector(model: model, scrolls: !snapshot, interactive: !snapshot)
        } runBar: {
            BuildPlaceRunBar(tone: model.tone, headline: model.headline, line: model.line,
                             buttons: [("Refresh from the record", model.readRecord != nil, { model.refresh() })], interactive: !snapshot)
        }
        .environment(\.wbTheme, t)
        .environment(\.colorScheme, t.isDark ? .dark : .light)
    }
}

struct LabellingInspector: View {
    @Bindable var model: LabellingQueueModel
    var scrolls = true
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        switch model.workbench.selection {
        case .block(let b) where b.hasPrefix("signal."):
            if let s = LabellingQueue.Signal(rawValue: String(b.dropFirst(7))) { signal(s) }
        case .block("train"):
            train
        default:
            queue
        }
    }

    private var editable: Bool { interactive && !(model.readOnly && model.project != nil) }

    private var queue: some View {
        let q = model.queue
        return BuildInspector(kicker: "Labelling queue", tag: model.dataTag, title: "Label next", scrolls: scrolls) {
            slot("Who") {
                ChoiceBox(title: whoTitle, options: (model.team?.roles ?? []).map { Option(id: $0.id, label: "\($0.name) (role · \($0.people.count))") },
                          interactive: editable) { model.setWho($0) }
            }
            slot("Shows") {
                RehearseFlow(spacing: 6) {
                    ForEach(LabellingQueue.showOptions, id: \.self) { f in ValueChip(value: f, on: q.shows.contains(f), interactive: editable) { model.toggleShows(f) } }
                }
            }
            slot("Answers") {
                ForEach(q.answers, id: \.id) { a in
                    HStack {
                        Text(a.id).wbFont(12.5, .semibold, mono: true).foregroundStyle(t.text.color)
                        Text("→").wbFont(12.5).foregroundStyle(t.text2.color)
                        ChoiceBox(title: target(a.to), options: targets, interactive: editable) { model.setAnswer(a.id, to: $0) }
                    }
                }
                FieldBox(text: q.answers.map(\.id).joined(separator: ", "), placeholder: "label, skip, unsure", mono: true, interactive: editable) { s in
                    model.setAnswers(s.split(separator: ",").map(String.init))
                }
            }
            slot("SLA") {
                HStack {
                    FieldBox(text: q.slaHours.map { "\(TeamDesign.fmt($0))h" } ?? "", placeholder: "e.g. 72h", mono: true, interactive: editable) { s in
                        let h = Double(s.trimmingCharacters(in: CharacterSet(charactersIn: "h ")))
                        model.setSLA(hours: h, then: q.slaThen)
                    }
                    .frame(width: 90)
                    Text("then").wbFont(12.5).foregroundStyle(t.text2.color)
                    ChoiceBox(title: target(q.slaThen), options: targets.filter { $0.id != "train" }, interactive: editable) { model.setSLA(hours: q.slaHours ?? 72, then: $0) }
                }
            }
            slot("Order (first is labelled first)") {
                ForEach(Array(q.order.enumerated()), id: \.element) { i, s in
                    HStack {
                        Text("\(i + 1). \(s.title)").wbFont(12.5).foregroundStyle(t.text.color)
                        Spacer()
                        Text("\(model.queue.counts(model.items)[s] ?? 0)").wbFont(12, mono: true).foregroundStyle(t.text2.color)
                        if editable {
                            SmallButton(title: "↑") { model.move(s, by: -1) }
                            SmallButton(title: "↓") { model.move(s, by: 1) }
                        }
                    }
                }
            }
            slot("Batch") {
                HStack {
                    SmallButton(title: "−", interactive: editable) { model.setBatch(q.batch - 5) }
                    Text("\(q.batch) cases").wbFont(12.5, .semibold, mono: true).foregroundStyle(t.text.color).frame(minWidth: 70)
                    SmallButton(title: "+", interactive: editable) { model.setBatch(q.batch + 5) }
                }
            }
            if !model.recipes.isEmpty {
                slot("Reads the review queues of") {
                    RehearseFlow(spacing: 6) {
                        ForEach(model.recipes, id: \.self) { r in ValueChip(value: r, on: q.sources.isEmpty || q.sources.contains(r), interactive: editable) { model.toggleSource(r) } }
                    }
                }
            }
            labelSection
            if let p = q.problems(team: model.team).first { BuildPlaceNote(tone: .bad, title: "Cannot feed Train", text: p) }
            else { BuildPlaceNote(tone: .good, title: "Feeds Train", text: "\(model.labelNext) case\(model.labelNext == 1 ? "" : "s") in the next batch go to Train's label-next block.") }
        }
    }

    /// LAB-2767 · the next cases to label: who is labelling, then per case its signal, a label field and one button per
    /// answer. A label wired to Train needs the label text.
    @ViewBuilder private var labelSection: some View {
        let canLabel = interactive && !model.readOnly && model.project != nil
        slot("Label the next batch (\(model.labelNext))") {
            if !model.labellers.isEmpty {
                ChoiceBox(title: model.labeller.flatMap { id in model.labellers.first { $0.id == id }?.name } ?? "who is labelling",
                          options: model.labellers.map { Option(id: $0.id, label: $0.name) }, interactive: canLabel) { model.labeller = $0 }
            }
            ForEach(Array(model.items.prefix(min(5, model.labelNext))), id: \.caseId) { i in LabelRow(model: model, item: i, interactive: canLabel) }
            if model.items.isEmpty { Text("Nothing to label: the queue is empty.").wbFont(12).foregroundStyle(t.text2.color) }
            if !model.labelledForTrain.isEmpty {
                Text("\(model.labelledForTrain.count) labelled for Train · \(model.queue.labelsFile)").wbFont(11.5, mono: true).foregroundStyle(t.text2.color)
            }
            if model.readOnly && model.project != nil { Text("The reference is read-only: copy it to collect labels.").wbFont(11.5).foregroundStyle(t.text2.color) }
        }
    }

    private func signal(_ s: LabellingQueue.Signal) -> some View {
        let its = model.items.filter { $0.signal == s }
        return BuildInspector(kicker: "Signal", tag: model.dataTag, title: s.title.capitalizedFirst, scrolls: scrolls) {
            InspectorRow(key: "Means", value: s.why)
            InspectorRow(key: "In the queue", value: model.queue.order.contains(s) ? "#\((model.queue.order.firstIndex(of: s) ?? 0) + 1)" : "off")
            InspectorRow(key: "Cases now", value: "\(its.count)")
            ForEach(its.prefix(8), id: \.caseId) { i in
                Text("\(i.caseId) · \(i.recipe ?? "intake") · \(i.text.prefix(60))").wbFont(11.5, mono: true).foregroundStyle(t.text2.color).lineLimit(1)
            }
            if editable { SmallButton(title: model.queue.order.contains(s) ? "Turn off" : "Turn on") { model.toggle(s) } }
        }
    }

    private var train: some View {
        BuildInspector(kicker: "Train › label next", tag: model.dataTag, title: "The pipeline's label-next block", scrolls: scrolls) {
            InspectorRow(key: "Dataset", value: model.queue.feeds)
            InspectorRow(key: "Items", value: "\(model.labelNext)")
            InspectorRow(key: "Class", value: model.queue.dataClass)
            InspectorRow(key: "Written to", value: model.queue.feedFile)
            InspectorRow(key: "Labelled", value: "\(model.labelledForTrain.count) in \(model.queue.labelsFile)")
            Text("Train's pipeline counts this queue's next batch in its label-next block; the cases stay in the record.").wbFont(11.5).foregroundStyle(t.text2.color)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var whoTitle: String {
        guard let w = model.queue.who else { return "nobody yet" }
        switch model.team?.resolve(w) {
        case .role(let r)?: return "\(r.name) · \(r.people.count) on the team"
        case .person(let p)?: return p.name
        case nil: return w
        }
    }

    private var targets: [Option] {
        [Option(id: "train", label: "Train › label next"), Option(id: "drop", label: "dropped"), Option(id: "remind", label: "remind (wait)")]
            + (model.team?.roles ?? []).map { Option(id: $0.id, label: $0.name) }
    }

    private func target(_ id: String) -> String { targets.first { $0.id == id }?.label ?? id }

    private func slot<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).wbFont(12.5, .semibold).foregroundStyle(t.text.color)
            c()
        }
    }
}

/// One case to label: id, signal, the text start, a label field and one button per answer (LAB-2767).
struct LabelRow: View {
    @Bindable var model: LabellingQueueModel
    let item: LabellingQueue.Item
    var interactive = true
    @State private var text = ""
    @Environment(\.wbTheme) private var t

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(item.caseId).wbFont(12, .semibold, mono: true).foregroundStyle(t.text.color)
                Text(item.why).wbFont(11).foregroundStyle(t.text2.color).lineLimit(1)
            }
            if !item.text.isEmpty { Text(item.text.prefix(80)).wbFont(11).foregroundStyle(t.text2.color).lineLimit(1) }
            FieldBox(text: text, placeholder: "the right answer", mono: true, interactive: interactive) { text = $0 }
            HStack(spacing: 6) {
                ForEach(model.queue.answers, id: \.id) { a in
                    SmallButton(title: a.id, primary: a.to == "train", interactive: interactive) { _ = model.answer(item.caseId, a.id, label: text) }
                        .accessibilityIdentifier("label.\(item.caseId).\(a.id)")
                }
            }
        }
        .padding(8)
        .background(t.control.color.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Label \(item.caseId)")
    }
}
