import SwiftUI
import Observation
import OneRoofCore

// LAB-2637 · V2 F9 batch 2 · The trigger palette ("starts", gap analysis W8, § 2 #5), drawn in the Emulator's Build mode
// (tab "Triggers"): trigger blocks in a STARTS lane, each wired to what it starts with its sentence on the wire. The
// palette adds the seven kinds; the inspector sets a schedule's cron (with its sentence and the next three fires), the
// request a trigger sends, a threshold or a label. "Fire now" sends a trigger's request through the emulator's own intake
// and runs the case; "Run what is due" fires every schedule due on the emulator's clock. Changes write `triggers.yaml`.

@Observable
public final class TriggersModel {
    public private(set) var design: TriggerDesign
    public private(set) var workbench: WorkbenchModel
    public let project: String?
    public var message: String?
    public var showsFile = false
    public private(set) var savedFiles: [String] = []
    /// What fired, newest last.
    public private(set) var fired: [TriggerFire] = []
    /// When each trigger last fired on this emulator.
    public private(set) var lastFired: [String: Date] = [:]
    /// The emulator a trigger fires into (the app passes the open project's in-process one).
    @ObservationIgnored public var engine: EmulatorEngine?
    @ObservationIgnored public var now: () -> Date = { Date() }
    @ObservationIgnored public var saveAsLive: SaveAsLiveModel?

    public init(design: TriggerDesign, project: String? = nil, engine: EmulatorEngine? = nil) {
        self.design = design; self.project = project; self.engine = engine
        if let d = engine?.stateDir { lastFired = TriggerLedger.load(stateDir: d) }   // LAB-2788: shared with the launchd job
        workbench = WorkbenchModel(graph: Graph(), title: "", palette: [])
        rebuild()
        if let t = design.triggers.first(where: { !$0.implied }) ?? design.triggers.first { workbench.selection = .block(TriggerDesign.triggerBlock(t.id)) }
    }

    public convenience init(project: String, readOnly: Bool? = nil, engine: EmulatorEngine? = nil) {
        self.init(design: TriggerDesign.load(project: project, readOnly: readOnly), project: project, engine: engine)
    }

    public var readOnly: Bool { design.readOnly }

    func rebuild() {
        let fresh = workbench.graph.blocks.isEmpty
        let old = fresh ? nil : workbench
        let wb = WorkbenchModel(graph: design.graph(), layout: design.layout(), title: TriggerDesign.file, kindTag: "STARTS",
                                version: "\(design.triggers.count) triggers · \(design.triggers.filter { !$0.implied }.count) written", savedTo: "", palette: [])
        wb.checks = []
        wb.editor.structureLock = "Triggers come from triggers.yaml: add one from the palette, set what it starts in the inspector."
        if let old {
            wb.viewport = old.viewport; wb.zoom = old.zoom; wb.pan = old.pan
            if case .block(let b) = old.selection, wb.graph.block(b) != nil { wb.selection = .block(b) }
        }
        var st: [BlockID: BlockState] = [:]
        for t in design.triggers {
            if design.refusal(t) != nil { st[TriggerDesign.triggerBlock(t.id)] = .error }
            else if fired.last?.trigger == t.id { st[TriggerDesign.triggerBlock(t.id)] = .lit; st[TriggerDesign.targetBlock(t.starts)] = .lit }
            else if t.implied { st[TriggerDesign.triggerBlock(t.id)] = .dim }
        }
        wb.states = st
        workbench = wb
        if fresh { wb.fit() }
    }

    func edit(_ done: String? = nil, _ change: (inout TriggerDesign) throws -> Void) {
        var next = design
        do { try change(&next) } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            workbench.announce(message ?? "")
            return
        }
        design = next
        message = nil
        save()
        rebuild()
        if let d = done { workbench.announce(d) }
    }

    func save() {
        guard let p = project, !readOnly else { return }
        if let h = saveAsLive {
            let d = design
            h.changes = { [TriggerDesign.file: Data(d.text.utf8)] }
            h.writeLive = { _ = try d.save(project: p) }
            h.saveAsLive()
            return
        }
        do { savedFiles = try design.save(project: p) } catch { message = (error as? LocalizedError)?.errorDescription ?? "\(error)" }
    }

    public var selected: Trigger? {
        if case .block(let b) = workbench.selection, b.hasPrefix("trigger:") { return design.trigger(String(b.dropFirst(8))) }
        return nil
    }

    public func add(_ k: Trigger.Kind) {
        var id = ""
        edit("Added a \(k.title.lowercased()) trigger") { id = try $0.add(k) }
        if !id.isEmpty { workbench.selection = .block(TriggerDesign.triggerBlock(id)) }
    }
    public func setCron(_ id: String, _ c: String) { edit("Schedule \(c)") { try $0.setCron(id, c) } }
    public func rewire(_ id: String, _ to: String) { edit("Starts \(TriggerDesign.targetTitle(to))") { try $0.rewire(id, to: to) } }
    public func setRequest(_ id: String, _ r: String?) { edit { try $0.update(id) { $0.request = r } } }
    public func setSetting(_ id: String, _ k: String, _ v: JSONValue) { edit { try $0.update(id) { $0.settings[k] = v } } }
    public func remove(_ id: String) { edit("Removed the trigger") { try $0.remove(id) } }

    /// Fires a trigger on the emulator now (its request through intake; the case is run when it routes to its recipe).
    @discardableResult
    public func fire(_ id: String) -> TriggerFire? {
        guard let t = design.trigger(id) else { return nil }
        guard let e = engine, let p = project, let sp = try? SystemProject.load(p) else { message = "Start the emulator to fire a trigger."; return nil }
        let f = TriggerRunner.fire(t, engine: e, project: sp, at: now())
        fired.append(f)
        lastFired[id] = now()
        if let d = e.stateDir { try? TriggerLedger.record([f], at: now(), stateDir: d, by: "app") }   // LAB-2788
        message = f.outcome == "started" ? nil : f.detail
        rebuild()
        workbench.announce(f.detail)
        return f
    }

    /// Fires every schedule due on the emulator's clock.
    @discardableResult
    public func runDue() -> [TriggerFire] {
        let due = design.due(TriggerInputs(now: now(), lastFired: lastFired)).filter { $0.trigger.kind == .schedule }
        if due.isEmpty { message = "Nothing is due on the emulator's clock."; return [] }
        return due.compactMap { fire($0.trigger.id) }
    }

    // MARK: LAB-2788 · fire while One Roof is closed

    /// The `oneroof-harness` the launchd job runs (the app passes the one beside it; nil = not offered).
    @ObservationIgnored public var harnessExecutable: String?
    /// Where the job's files are written (default `<app support>/launchd/<label>/`).
    @ObservationIgnored public var launchdFolder: ((LaunchdTriggerJob) -> String)?
    /// The files the last "Fire while closed" wrote.
    public private(set) var launchdFiles: [String] = []

    /// Writes the launchd agent (plist, install.sh, uninstall.sh) for this project. Nothing is installed: the help line
    /// names the install script for the owner to run.
    @discardableResult
    public func writeLaunchdJob() -> LaunchdTriggerJob? {
        guard let p = project else { message = "Open a project to schedule its triggers."; return nil }
        guard let exe = harnessExecutable else { message = "oneroof-harness was not found beside One Roof: the job needs it to run."; return nil }
        do {
            let job = try LaunchdTriggerJob.forProject(p, executable: exe, readOnly: readOnly)
            let dir = launchdFolder?(job) ?? job.defaultFolder
            launchdFiles = try job.write(to: dir)
            message = "Written, not installed: run bash \((dir as NSString).appendingPathComponent("install.sh")) to fire schedules while One Roof is closed."
            workbench.announce(message ?? "")
            return job
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            workbench.announce(message ?? "")
            return nil
        }
    }

    public var fileText: String { design.text }

    var tone: BuildPlaceRunBar.Tone { design.problems.isEmpty ? (fired.last.map { $0.outcome == "started" ? .running : .warning } ?? .ready) : .problem }
    var headline: String {
        if !design.problems.isEmpty { return "\(design.problems.count) to fix" }
        if let f = fired.last { return f.outcome == "started" ? "\(f.trigger) started \(f.recipe ?? f.starts)" : "\(f.trigger): \(f.outcome)" }
        return "\(design.triggers.count) triggers"
    }
    var line: String {
        if let p = design.problems.first { return p }
        if let f = fired.last { return f.detail + (f.caseId.map { " · case \($0)" } ?? "") }
        let next = design.triggers.compactMap { t in t.cron?.next(after: now(), timeZone: t.zone).map { (t, $0) } }.min { $0.1 < $1.1 }
        return next.map { "next: \($0.0.id) · \($0.0.sentence) · \(Self.when($0.1))" } ?? "Intake requests start every recipe; add a schedule, a webhook or a threshold from the palette."
    }

    static func when(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "EEE d MMM HH:mm"; f.timeZone = TimeZone(identifier: "UTC"); f.locale = Locale(identifier: "en_GB")
        return f.string(from: d) + " UTC"
    }

    var palette: [(String, [BuildPaletteItem])] {
        let editable = !readOnly
        return [("Starts", Trigger.Kind.allCases.map { k in
            BuildPaletteItem(id: "trigger.\(k.rawValue)", kind: k == .schedule ? .gate : k == .request ? .data : k == .recordThreshold || k == .examFailed ? .small : .code,
                             label: k.title, sub: k.sub, enabled: editable) { [weak self] in self?.add(k) }
        })]
    }
}

public struct TriggersView: View {
    @Bindable var model: TriggersModel
    let theme: ThemeName
    var snapshot = false
    public init(model: TriggersModel, theme: ThemeName = .daylight) { self.model = model; self.theme = theme }
    init(model: TriggersModel, theme: ThemeName, snapshot: Bool) { self.model = model; self.theme = theme; self.snapshot = snapshot }

    public var body: some View {
        let t = theme.tokens
        let sel = model.selected
        BuildPlaceShell(workbench: model.workbench, palette: model.palette, showsFile: $model.showsFile, fileText: model.fileText,
                        help: "A trigger starts a recipe, Train's pipeline, an exam or the nightly package. On the emulator it fires into intake and nothing outside is called.",
                        message: model.message, snapshot: snapshot) {
            EmptyView()
        } inspector: {
            TriggersInspector(model: model, scrolls: !snapshot, interactive: !snapshot)
        } runBar: {
            BuildPlaceRunBar(tone: model.tone, headline: model.headline, line: model.line,
                             buttons: [("Fire while closed…", model.harnessExecutable != nil && !model.readOnly, { model.writeLaunchdJob() }),
                                       ("Run what is due", model.engine != nil, { model.runDue() }),
                                       ("Fire now", model.engine != nil && sel != nil, { if let s = sel { model.fire(s.id) } })],
                             interactive: !snapshot)
        }
        .environment(\.wbTheme, t)
        .environment(\.colorScheme, t.isDark ? .dark : .light)
    }
}

struct TriggersInspector: View {
    @Bindable var model: TriggersModel
    var scrolls = true
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        let d = model.design
        if let tr = model.selected { trigger(tr, d) }
        else { BuildInspector(kicker: "Triggers", title: d.projectName, scrolls: scrolls) { Text("Select a trigger.").wbFont(12.5).foregroundStyle(t.text2.color) } }
    }

    private func trigger(_ tr: Trigger, _ d: TriggerDesign) -> some View {
        let edit = interactive && !d.readOnly
        return BuildInspector(kicker: "Trigger · \(tr.kind.title)", tag: d.readOnly ? "read-only" : tr.implied ? "implied" : nil, title: tr.id, scrolls: scrolls) {
            slot("Starts") {
                ChoiceBox(title: TriggerDesign.targetTitle(tr.starts), options: d.targets.map { Option(id: $0, label: TriggerDesign.targetTitle($0)) }, interactive: edit && !tr.implied) { model.rewire(tr.id, $0) }
            }
            InspectorRow(key: "Says", value: tr.sentence)
            switch tr.kind {
            case .schedule:
                slot("Cron dial") {
                    FieldBox(text: tr.settings["cron"]?.string ?? "", placeholder: "0 7 * * 1-5", mono: true, interactive: edit) { model.setCron(tr.id, $0) }
                    if let c = tr.cron {
                        let next = c.fires(from: model.now(), to: model.now().addingTimeInterval(14 * 86_400), timeZone: tr.zone).prefix(3)
                        ForEach(Array(next.enumerated()), id: \.offset) { _, n in Text(TriggersModel.when(n)).wbFont(11.5, mono: true).foregroundStyle(t.text2.color) }
                    }
                }
            case .recordThreshold:
                InspectorRow(key: "After", value: "\(Int(tr.settings["count"]?.double ?? 0)) new \(tr.settings["of"]?.string ?? "verdicts")")
                if edit {
                    HStack {
                        SmallButton(title: "−10") { model.setSetting(tr.id, "count", .number(max(1, (tr.settings["count"]?.double ?? 50) - 10))) }
                        SmallButton(title: "+10") { model.setSetting(tr.id, "count", .number((tr.settings["count"]?.double ?? 50) + 10)) }
                    }
                }
            case .linear: slot("Label") { FieldBox(text: tr.settings["label"]?.string ?? "", interactive: edit) { model.setSetting(tr.id, "label", .string($0)) } }
            case .webhook: slot("Path") { FieldBox(text: tr.settings["path"]?.string ?? "", mono: true, interactive: edit) { model.setSetting(tr.id, "path", .string($0)) } }
            case .folder: slot("Folder") { FieldBox(text: tr.settings["path"]?.string ?? "", mono: true, interactive: edit) { model.setSetting(tr.id, "path", .string($0)) } }
            case .examFailed:
                slot("Exam set") { ChoiceBox(title: tr.settings["set"]?.string ?? "none", options: d.examSets.map { Option(id: $0, label: $0) }, interactive: edit) { model.setSetting(tr.id, "set", .string($0)) } }
            case .request: InspectorRow(key: "Channel", value: tr.settings["channel"]?.string ?? "any")
            case .watchDrifted:   // LAB-2797
                slot("Watch") { FieldBox(text: tr.settings["watch"]?.string ?? "any", placeholder: "a watch id, or any", mono: true, interactive: edit) { model.setSetting(tr.id, "watch", .string($0)) } }
                Text("Evals › Watch fires it when a drift reading crosses its bar.").wbFont(11.5).foregroundStyle(t.text2.color)
            }
            if [.schedule, .webhook, .folder].contains(tr.kind) {
                slot("Sends") {
                    ChoiceBox(title: tr.request ?? "nothing", options: d.samples.map { Option(id: $0, label: $0) }, interactive: edit) { model.setRequest(tr.id, $0) }
                }
            }
            if let why = d.refusal(tr) { BuildPlaceNote(tone: .bad, title: "Won't fire", text: why) }
            let mine = model.fired.filter { $0.trigger == tr.id }.suffix(3)
            if !mine.isEmpty {
                slot("Fired") { ForEach(Array(mine.enumerated()), id: \.offset) { _, f in InspectorRow(key: f.outcome, value: f.caseId.map { "\($0) · \(f.state ?? "")" } ?? f.detail) } }
            }
            if interactive && model.engine != nil { SmallButton(title: "Fire now on the emulator", primary: true) { model.fire(tr.id) } }
            if edit && !tr.implied { SmallButton(title: "Remove the trigger", destructive: true) { model.remove(tr.id) } }
        }
    }

    private func slot<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).wbFont(12.5, .semibold).foregroundStyle(t.text.color)
            c()
        }
    }
}
