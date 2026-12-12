import SwiftUI
import AppKit
import Observation
import OneRoofCore

// LAB-2622 · LAB-2623 · LAB-2642 · V2 F5 · Agents Build (design reference V2 § 9, § 9.3, § 11.4; screens 03-1 and
// 00-2): the agent builder (the agent in the middle, six slots around it, a type picker above), the Model slot's data
// check (C2) and side-by-side compare (D38), the Instructions slot's prompt strip, the Permissions slot's tiles, and the
// Agent types gallery. State in `AgentBuilderModel`; every edit goes through OneRoofCore's `AgentBuilder`.

public enum AgentsBuildTab: String, CaseIterable, Sendable {
    case builder, types, record, models
    /// V2 F9 batch 1 (LAB-2633): the team workbench (role cards, people, approval limits); the app hosts it.
    case team
    public var title: String {
        switch self { case .builder: return "Agent builder"; case .types: return "Agent types"; case .record: return "Record"; case .models: return "Models"; case .team: return "Team" }
    }
    /// Record stays in Check for now (a V1 page). V2 F9 batch 2 (LAB-2636): Models is the model catalogue workbench; the
    /// app hosts it.
    public var available: Bool { self == .builder || self == .types || self == .team || self == .models }
    /// LAB-2767 · Team and Models read team.yaml and models.yaml, not an agent, so they open on a project with no agents;
    /// the builder and the types need an agent to stand on.
    public var needsAgent: Bool { self == .builder || self == .types || self == .record }
    public func available(hasAgents: Bool) -> Bool { available && (hasAgents || !needsAgent) }
    /// The tab Agents › Build opens on: the remembered one when it can open, else Team for a project with no agents.
    public static func opening(_ remembered: AgentsBuildTab, hasAgents: Bool) -> AgentsBuildTab {
        remembered.available(hasAgents: hasAgents) ? remembered : hasAgents ? .builder : .team
    }
}

@Observable
public final class AgentBuilderModel {
    public private(set) var builder: AgentBuilder
    public private(set) var slots: [AgentSlot: AgentSlotState] = [:]
    public private(set) var compare: ModelCompare?
    public private(set) var modelCheck: ModelDataCheck
    public var tab: AgentsBuildTab = .builder
    public var selectedSlot: AgentSlot = .model
    public var message: String?
    public var messageIsRefusal = false
    public var savedTo: String?
    /// The app's hooks (Open Evals, Rehearse this agent).
    @ObservationIgnored public var openEvals: (() -> Void)?
    @ObservationIgnored public var rehearse: ((String) -> Void)?
    @ObservationIgnored var history: [AgentBuilder] = []
    /// Trials T3e: Save draft / Save as live with the hold (the app sets it for a system project; nil keeps Save).
    public var saveAsLive: SaveAsLiveModel?
    /// LAB-3131 · Live WorkbenchCanvas model for Agents › Build (Figma marquee select, multi-block group drag, draggable section & outer frames).
    public private(set) var workbench: WorkbenchModel

    public static let lockReason = "Drop blocks from the palette or edit slots in the inspector; drag blocks, selections or frames freely to arrange."

    public init(builder: AgentBuilder) {
        self.builder = builder
        modelCheck = builder.modelCheck(builder.model)
        workbench = WorkbenchModel(graph: Graph(), title: builder.agentId, kindTag: (builder.type?.name ?? "AGENT").uppercased(), version: builder.versionLine, savedTo: "", palette: [])
        refresh()
    }

    public convenience init(project root: String, agent: String, readOnly: Bool = false) throws {
        self.init(builder: try AgentBuilder.load(root, agent: agent, readOnly: readOnly))
    }

    public var readOnly: Bool { builder.project.readOnly }
    public var agents: [String] { AgentBuilder.agents(builder.project) }
    public var problems: [String] { AgentSlot.allCases.compactMap { s in slots[s]?.problem.map { "\(s.title): \($0)" } } }

    func refresh() {
        modelCheck = builder.modelCheck(builder.model)
        var out: [AgentSlot: AgentSlotState] = [:]
        for s in AgentSlot.allCases {
            var st = builder.slot(s)
            if s == .model { st.problem = modelCheck.passes ? nil : "data check fails" }
            out[s] = st
        }
        slots = out
        if let c = builder.comparing { compare = builder.compare(c) } else { compare = nil }
        rebuildWorkbench(keeping: workbench)
    }

    // MARK: WorkbenchCanvas projection (LAB-3131)

    public func rebuildWorkbench(keeping old: WorkbenchModel?) {
        let b = builder
        var blocks: [Block] = []
        var wires: [GraphWire] = []
        var positions: [BlockID: GraphPoint] = [:]
        var states: [BlockID: BlockState] = [:]

        let agentBlock = Block(
            id: "agent",
            kind: .lm,
            typeRef: TypeRef(.role, b.agentId, inputs: ["model", "harness", "instructions"], outputs: ["context", "permissions", "exam"], agent: b.agentId,
                             inputDecls: ["model": PortDecl(.any), "harness": PortDecl(.any), "instructions": PortDecl(.any)],
                             outputDecls: ["context": PortDecl(.any), "permissions": PortDecl(.any), "exam": PortDecl(.any)]),
            label: b.agentId,
            sub: "\((b.type?.name ?? "agent").lowercased()) · v\(b.version)",
            properties: ["model": .string(b.model)]
        )
        blocks.append(agentBlock)
        positions["agent"] = GraphPoint(x: 340, y: 180)
        states["agent"] = .selected

        let slotPos: [AgentSlot: GraphPoint] = [
            .model: GraphPoint(x: 40, y: 40),
            .harness: GraphPoint(x: 40, y: 180),
            .instructions: GraphPoint(x: 40, y: 320),
            .context: GraphPoint(x: 640, y: 40),
            .permissions: GraphPoint(x: 640, y: 180),
            .exam: GraphPoint(x: 640, y: 320),
        ]
        for s in AgentSlot.allCases {
            guard let pt = slotPos[s], let st = slots[s] else { continue }
            let left = pt.x < 340
            let bid = "slot:\(s.rawValue)"
            let kind: BlockKind = s == .model ? (b.info(b.model).kind == "closed" ? .lm : .small) : s == .harness ? .code : s == .permissions ? .write : .data
            let tag: RunTag? = s == .model && b.agent["emulator"]?["mock"] != nil ? .mock : nil
            let ladderSub = s == .model && !b.fallbackLadder.isEmpty ? " → " + b.fallbackLadder.joined(separator: " → ") : ""
            let tr = left
                ? TypeRef(.data, bid, outputs: ["out"], outputDecls: ["out": PortDecl(.any)])
                : TypeRef(.data, bid, inputs: ["in"], inputDecls: ["in": PortDecl(.any)])
            blocks.append(Block(id: bid, kind: kind, typeRef: tr, label: s.title, sub: st.value + ladderSub, tag: tag))
            positions[bid] = pt
            if st.problem != nil && s != .harness {
                states[bid] = .error
            } else if !st.filled {
                states[bid] = .dim
            }
            var w = left
                ? GraphWire(id: "w.\(s.rawValue).agent", from: PortRef(bid, "out"), to: PortRef("agent", s.rawValue))
                : GraphWire(id: "w.agent.\(s.rawValue)", from: PortRef("agent", s.rawValue), to: PortRef(bid, "in"))
            if let chip = st.chip { w.properties["chip"] = .string(chip) }
            wires.append(w)
        }

        var coreMembers = ["slot:model", "slot:harness", "slot:instructions"]
        if let c = compare {
            let cid = "slot:compare"
            blocks.append(Block(id: cid, kind: c.candidate.kind == "closed" ? .lm : .small,
                                typeRef: TypeRef(.data, cid, outputs: ["out"], outputDecls: ["out": PortDecl(.any)]),
                                label: c.candidate.model, sub: "side by side · not picked"))
            positions[cid] = GraphPoint(x: 40, y: 110)
            states[cid] = c.candidateCheck.passes ? .wait : .error
            var cw = GraphWire(id: "w.compare.agent", from: PortRef(cid, "out"), to: PortRef("agent", "model"))
            cw.properties["chip"] = "compare"
            cw.properties["ghost"] = true
            wires.append(cw)
            coreMembers.append(cid)
        }

        let outLabel = "OUT · " + (b.type?.gives.map { $0.rawValue.uppercased() }.joined(separator: ", ") ?? "—")
        let frames: [GraphFrame] = [
            GraphFrame(id: "lane:core", kind: .lane, members: coreMembers, properties: ["title": "MODEL · HARNESS · PROMPT", "short": "CORE"]),
            GraphFrame(id: "lane:guardrails", kind: .lane, members: ["slot:context", "slot:permissions", "slot:exam"], properties: ["title": "CONTEXT · PERMISSIONS · EXAM", "short": "GUARDRAILS"]),
            GraphFrame(id: "pattern:out", kind: .pattern, members: ["agent"], properties: ["title": .string(outLabel)]),
            GraphFrame(id: "budget", kind: .budget, members: blocks.map(\.id), properties: ["title": .string("AGENT · \(b.agentId.uppercased())")]),
        ]

        let g = Graph(blocks: blocks, wires: wires, frames: frames, settings: ["agent": .string(b.agentId)])
        var layout = GraphLayout(positions: positions)
        if let old, !old.graph.blocks.isEmpty, old.title == b.agentId {
            let pruned = old.layout.pruned(to: g)
            for (k, v) in pruned.positions { layout.positions[k] = v }
        }
        let wb = WorkbenchModel(graph: g, layout: layout, title: b.agentId, kindTag: (b.type?.name ?? "AGENT").uppercased(),
                                version: b.versionLine, savedTo: "", palette: [])
        wb.checks = []
        wb.editor.structureLock = Self.lockReason
        wb.states = states
        let root = b.project.root
        wb.legendProvider = { CapabilityOverlay.coverage(project: root) }
        if let old, !old.graph.blocks.isEmpty, old.title == b.agentId {
            wb.viewport = old.viewport; wb.zoom = old.zoom; wb.pan = old.pan
            wb.showsCapabilities = old.showsCapabilities
            wb.capabilityLegend = old.capabilityLegend
            if case .block(let bl) = old.selection, g.block(bl) != nil { wb.selection = .block(bl) }
            if case .blocks(let bs) = old.selection { wb.selection = .of(bs.filter { g.block($0) != nil }) }
            if case .frame(let f) = old.selection, g.frame(f) != nil { wb.selection = .frame(f) }
        } else {
            wb.fit()
        }
        workbench = wb
    }

    @discardableResult
    func perform(_ what: String, _ f: (inout AgentBuilder) throws -> Void) -> Bool {
        var b = builder
        do {
            try f(&b)
            history.append(builder); if history.count > 50 { history.removeFirst() }
            builder = b
            message = what; messageIsRefusal = false
            refresh()
            return true
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"; messageIsRefusal = true
            return false
        }
    }

    public func open(_ agent: String) {
        do {
            builder = try AgentBuilder(project: builder.project, agent: agent)
            history = []; message = nil; messageIsRefusal = false; selectedSlot = .model; comparingVersion = nil
            refresh()
            if saveAsLive != nil { openSavedDraft() }   // Trials T3c: a saved draft of this agent comes back
        } catch { message = (error as? LocalizedError)?.errorDescription ?? "\(error)"; messageIsRefusal = true }
    }

    @discardableResult public func setType(_ id: String) -> Bool { perform("type set to \(id); the slots were re-checked") { try $0.setType(id) } }
    /// D38: a second model on the Model slot is compared; nothing changes until one is picked.
    public func compareWith(_ m: String) {
        guard m != builder.model else { builder.comparing = nil; refresh(); return }
        builder.comparing = m
        selectedSlot = .model
        refresh()
        message = "comparing \(builder.model) with \(m) on \(compare?.rows.count ?? 0) samples: nothing changes until you pick one"; messageIsRefusal = false
    }
    public func cancelCompare() { builder.comparing = nil; refresh(); message = nil }
    @discardableResult public func pick(_ m: String) -> Bool { perform("\(m) plays it now") { try $0.pick(m) } }
    @discardableResult public func setHarness(_ h: String) -> Bool { perform("harness \(h)") { $0.setHarness(h) } }
    @discardableResult public func addContext(_ c: String) -> Bool { perform("\(c) added to the context") { $0.addContext(c) } }
    @discardableResult public func removeContext(_ c: String) -> Bool { perform("\(c) removed") { $0.removeContext(c) } }
    @discardableResult public func addInput(_ n: String, _ t: PortType) -> Bool { perform("input \(n) (\(t.rawValue))") { try $0.addInput(n, t) } }
    @discardableResult public func setExam(_ s: String?) -> Bool { perform(s.map { "exam \($0)" } ?? "exam removed") { try $0.setExam(s) } }
    @discardableResult public func setTile(_ v: PermissionTile.Verb, _ r: String, on: Bool) -> Bool { perform("\(v.rawValue) \(r) \(on ? "on" : "off")") { $0.setTile(v, r, on: on) } }
    @discardableResult public func setDataClass(_ c: String, on: Bool) -> Bool { perform("data class \(c) \(on ? "on" : "off")") { $0.setDataClass(c, on: on) } }
    @discardableResult public func moveSection(_ id: String, to i: Int) -> Bool { perform("section moved: a new version on save") { $0.moveSection(id, to: i) } }
    @discardableResult public func editSection(_ id: String, _ body: String) -> Bool { perform("section edited: a new version on save") { $0.editSection(id, body: body) } }
    @discardableResult public func addSection(_ body: String) -> Bool { perform("section added: a new version on save") { $0.addSection(body) } }
    // LAB-2735: the Model slot's fallback ladder (models.yaml's gateway) and Compare with an earlier version.
    @discardableResult public func addFallback(_ m: String) -> Bool { perform("\(m) catches \(builder.model)'s calls when it is down: saved to models.yaml") { try $0.addFallback(m) } }
    @discardableResult public func removeFallback(_ m: String) -> Bool { perform("\(m) is off the ladder") { try $0.removeFallback(m) } }
    /// The earlier version being compared with the prompt now (nil = none).
    public var comparingVersion: Int?
    public var versionDiff: PromptVersionDiff? { comparingVersion.flatMap { builder.compare(version: $0) } }
    /// The version "Compare with" offers: the one before the current (or the saved text while the prompt is edited).
    public var previousVersion: Int? {
        let earlier = builder.promptVersions.filter { $0 < builder.version }
        if let v = earlier.last { return v }
        return builder.instructionsEdited ? builder.version : nil
    }
    public func compareWithVersion(_ v: Int?) {
        comparingVersion = v
        if v != nil { selectedSlot = .instructions }
        message = versionDiff.map { "Compare with v\($0.from): " + $0.summary }; messageIsRefusal = false
    }

    /// A palette block dropped on a slot (or clicked): a model compares, a harness sets, a tool joins the context,
    /// an eval set becomes the exam, a permission preset applies.
    @discardableResult public func drop(_ payload: String, on slot: AgentSlot? = nil) -> Bool {
        let parts = payload.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return false }
        switch parts[0] {
        case "model": compareWith(parts[1]); return true
        case "harness": selectedSlot = .harness; return setHarness(parts[1])
        case "tool": selectedSlot = .context; return addContext(parts[1])
        case "exam": selectedSlot = .exam; return setExam(parts[1])
        case "perm":
            selectedSlot = .permissions
            if parts[1] == "case-only" {
                return perform("writes to its case only") { b in
                    for r in b.resources where r != "case" { b.setTile(.write, r, on: false) }
                    b.setTile(.write, "case", on: true)
                }
            }
            return true
        default: return false
        }
    }

    public var canUndo: Bool { !history.isEmpty }
    public func undo() { if let b = history.popLast() { builder = b; refresh(); message = "undone"; messageIsRefusal = false } }

    /// Gives Agents Save draft and Save as live, held by the project's must-pass trial sets.
    @discardableResult
    public func attachSaveAsLive(base: String = RunStore.defaultBase) -> SaveAsLiveModel? {
        guard !readOnly else { return nil }
        let h = SaveAsLiveModel(place: "Agents", projectRoot: builder.project.root, base: base)
        h.changes = { [weak self] in try self?.builder.pendingChanges() ?? [:] }
        h.writeLive = { [weak self] in
            guard let self else { return }
            if !self.save() { throw ProjectEdits.SaveError.unreadable(self.message ?? "the agent file") }
        }
        saveAsLive = h
        return h
    }

    /// The run bar's Save and ⌘S: Save as live through the hold when there is one.
    public func saveFromRunBar() { if let h = saveAsLive { h.saveAsLive() } else { save() } }

    /// LAB-2763 · Trials T3c: a draft saved earlier for this agent (`.oneroof/drafts/…`) opened as unsaved edits, one undo
    /// step, the way the Factory offers its draft back. Returns the files it took.
    @discardableResult
    public func openSavedDraft() -> [String] {
        let root = builder.project.root
        var drafts: [String: Data] = [:]
        for rel in builder.draftFiles { if let d = SaveDrafts.read(rel, project: root) { drafts[rel] = d } }
        guard !drafts.isEmpty else { return [] }
        var b = builder
        let took = b.adoptDraft(drafts)
        guard !took.isEmpty else { return [] }
        history.append(builder)
        builder = b
        refresh()
        message = "Opened the saved draft of " + took.joined(separator: ", ") + " (not live yet)"; messageIsRefusal = false
        return took
    }

    @discardableResult
    public func save() -> Bool {
        do {
            let w = try builder.save()
            savedTo = w.isEmpty ? "nothing to save" : "saved " + w.joined(separator: ", ")
            message = savedTo; messageIsRefusal = false; history = []
            refresh()
            return true
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"; messageIsRefusal = true
            return false
        }
    }
}

// MARK: - The view

public struct AgentsBuildView: View {
    @Bindable var model: AgentBuilderModel
    var interactive: Bool
    /// LAB-3129 · Right inspector starts collapsed on live canvases; opens on toggle or when the user selects a slot.
    @State private var inspectorOpen = false
    @Environment(\.wbTheme) private var t

    public init(model: AgentBuilderModel, interactive: Bool = true) { self.model = model; self.interactive = interactive }

    public var body: some View {
        if model.tab == .types {
            AgentTypesGallery(project: model.builder.project, interactive: interactive) { id in model.tab = .builder; model.setType(id) }
        } else {
            BuildShell(interactive: interactive, inspectorOpen: $inspectorOpen) {
                palette
            } toolbar: {
                HStack(spacing: 10) {
                    BuildTitle(name: model.builder.agentId, tag: (model.builder.type?.name ?? "AGENT").uppercased(), line: model.builder.versionLine)
                    Spacer()
                    if interactive {
                        Menu {
                            ForEach(model.agents, id: \.self) { a in Button(a) { model.open(a) } }
                        } label: { Text("Open another agent ▾").wbFont(12.5, .medium) }.menuStyle(.borderlessButton).fixedSize()
                    }
                    // LAB-2735: the prompt against an earlier version (instructions_history), in the Instructions slot.
                    BuildButton(model.comparingVersion != nil ? "Stop comparing" : "Compare with v\(model.previousVersion ?? max(1, model.builder.version - 1))",
                                enabled: model.previousVersion != nil || model.comparingVersion != nil) {
                        model.compareWithVersion(model.comparingVersion != nil ? nil : model.previousVersion)
                    }
                    BuildButton("Tidy layout") { model.workbench.tidy() }
                    ZoomControls(model: model.workbench, id: "agents.builder", style: .toolbar, interactive: interactive, keyboardShortcuts: true)
                    CapabilityToggle(model: model.workbench, interactive: interactive)
                    Text("Graph | YAML").wbFont(12, .semibold).foregroundStyle(t.text.color)
                        .padding(.horizontal, 10).padding(.vertical, 5).background(t.control.color, in: RoundedRectangle(cornerRadius: 7))
                }
            } board: {
                VStack(alignment: .leading, spacing: 0) {
                    TypeChips(model: model, interactive: interactive)
                    Group {
                        if interactive {
                            CanvasHost(model: model.workbench, id: "agents.builder")
                        } else {
                            WorkbenchCanvas(model: model.workbench, interactive: false)
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if model.workbench.showsCapabilities {
                            CapabilityLegendView(model: model.workbench, interactive: interactive)
                        }
                    }
                    .onAppear {
                        if interactive { DispatchQueue.main.async { model.workbench.fit() } }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Agent builder, \(model.builder.agentId), six slots")
                }
                .onChange(of: model.workbench.selection) { _, sel in
                    guard interactive else { return }
                    if case .block(let id) = sel {
                        if id.hasPrefix("slot:"), let s = AgentSlot(rawValue: String(id.dropFirst(5))) {
                            model.selectedSlot = s
                            inspectorOpen = true
                        } else if id == "slot:compare" {
                            model.selectedSlot = .model
                            inspectorOpen = true
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } help: {
                if let m = model.message { Text(m).foregroundStyle((model.messageIsRefusal ? t.needsText : t.text2).color).lineLimit(2) }
                else {
                    Text(Self.helpLine(model.builder.type))
                }
            } inspector: {
                Scrolling(enabled: interactive) {
                    VStack(alignment: .leading, spacing: 12) { AgentSlotInspector(model: model, interactive: interactive) }
                        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                }
            } runBar: {
                VStack(spacing: 0) {
                    // Trials T4c: the impact of the unsaved agent edits.
                    ImpactPanelHost(projectRoot: model.builder.project.root, place: "Agents", revision: model.impactRevision, dirty: model.builder.dirty,
                                    pending: { model.impactPending }, revert: { while model.canUndo { model.undo() } })
                    runBar
                }
            }
            .background { if interactive { shortcuts } }
        }
    }

    static func helpLine(_ type: AgentType?) -> String {
        guard let t = type else { return "Pick a type above: it sets which slots must be filled and what goes out. Drop a block from the left on a slot, or drag it off to empty it." }
        let takes = t.takes.map(\.rawValue).joined(separator: ", "), gives = t.gives.map(\.rawValue).joined(separator: ", ")
        return "The type sets which slots must be filled and what goes out: a\("AEIOU".contains(t.name.first!) ? "n" : "") \(t.name.lowercased()) takes \(takes) in and gives \(gives) (\(t.rule)). Drop a block from the left on a slot, or drag it off to empty it."
    }

    private var palette: some View {
        let b = model.builder
        let models = b.catalogue.map { m in
            BuildPaletteRow(id: "model.\(m.model)", kind: m.kind == "closed" ? .lm : .small, label: m.model,
                            sub: ([m.kind] + (m.allowed.isEmpty ? [] : [m.allowed.sorted { ControlsModel.rank($0) < ControlsModel.rank($1) }.joined(separator: ", ")])).joined(separator: " · "),
                            payload: "model:\(m.model)")
        }
        var harnesses = Array(Set(b.project.agents.compactMap { $0["harness"]?.string })).sorted()
        if !harnesses.contains("Claude Code CLI") { harnesses.append("Claude Code CLI") }
        let tools = Array(Set(b.project.agents.flatMap { $0["tools_context"]?.strings ?? [] })).sorted()
        return BuildPalette(sections: [
            ("Models", models),
            ("Harnesses", harnesses.map { BuildPaletteRow(id: "harness.\($0)", kind: .code, label: $0, sub: "harness", payload: "harness:\($0)") }),
            ("Tools and context", tools.map { BuildPaletteRow(id: "tool.\($0)", kind: .data, label: $0, sub: "context", payload: "tool:\($0)") }),
            ("Exams", b.examSets.map { BuildPaletteRow(id: "exam.\($0)", kind: .data, label: $0, sub: "eval set", payload: "exam:\($0)") }),
            ("Permissions", [
                BuildPaletteRow(id: "perm.case", kind: .code, label: "Writes to its case", sub: "only", payload: "perm:case-only", dark: true),
                BuildPaletteRow(id: "perm.classes", kind: .code, label: "Data classes", sub: b.dataClasses.joined(separator: " · "), payload: "perm:classes", dark: true),
            ]),
        ], interactive: interactive) { row in
            model.drop(row.payload)
            inspectorOpen = true
        }
    }

    @ViewBuilder private var runBar: some View {
        let ps = model.problems
        if let h = model.saveAsLive { SaveAsLiveBar(model: h, interactive: interactive) }   // Trials T3e
        if model.messageIsRefusal, let m = model.message {
            BuildRunBar(state: .problems, lead: "● Refused", text: m) { RunBarButton("Undo", enabled: model.canUndo) { model.undo() } }
        } else {
            BuildRunBar(state: ps.isEmpty ? .ready : .problems, lead: "● \(ps.count) problem\(ps.count == 1 ? "" : "s")",
                        text: ps.first ?? "every slot is filled; the data check passes on \(Set(model.builder.uses.map(\.recipe)).count) recipe(s)") {
                if model.builder.dirty {
                    if let h = model.saveAsLive { SaveAsLiveButtons(model: h, enabled: !model.readOnly, interactive: interactive) }
                    else { RunBarButton("Save", enabled: !model.readOnly) { model.save() } }
                }
                RunBarButton("Open Evals") { model.openEvals?() }
                RunBarButton("Rehearse this agent", filled: true) { model.rehearse?(model.builder.agentId) }
            }
        }
    }

    private var shortcuts: some View {
        ZStack {
            Button("Save") { model.saveFromRunBar() }.keyboardShortcut("s", modifiers: .command)
            Button("Undo") { model.undo() }.keyboardShortcut("z", modifiers: .command)
        }
        .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
    }
}

struct TypeChips: View {
    @Bindable var model: AgentBuilderModel
    var interactive: Bool
    @Environment(\.wbTheme) private var t
    var body: some View {
        FlowLayout(spacing: 8) {
            Text("TYPE").wbFont(11, .bold).foregroundStyle(t.text2.color).padding(.vertical, 6)
            ForEach(AgentBuilder.pickerTypes) { ty in
                let on = model.builder.type?.id == ty.id
                let fits = model.builder.typeProblem(ty) == nil
                let v = Text(ty.name).wbFont(12.5, .medium).foregroundStyle((on ? t.window : fits ? t.text : t.text3).color)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background((on ? t.text : t.surface).color, in: Capsule())
                    .overlay(Capsule().stroke(t.separatorStrong.color, lineWidth: on ? 0 : 1))
                    .help(fits ? ty.rule : (model.builder.typeProblem(ty) ?? ""))
                if interactive { Button { model.setType(ty.id) } label: { v }.buttonStyle(.plain).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton) }
                else { v }
            }
            let what = Text("What each type is ›").wbFont(12.5).foregroundStyle(t.text2.color).padding(.vertical, 5)
            if interactive { Button { model.tab = .types } label: { what }.buttonStyle(.plain) } else { what }
        }
        .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 4)
    }
}

/// The agent in the middle, six slots round it (§ 9.3, screen 03-1).
struct AgentBuilderCanvas: View {
    @Bindable var model: AgentBuilderModel
    var zoomState: ChartZoomState
    var interactive: Bool
    var onUserSelect: (() -> Void)? = nil

    static let slotRects: [AgentSlot: CGRect] = [
        .model: CGRect(x: 40, y: 40, width: 170, height: 56),
        .harness: CGRect(x: 40, y: 180, width: 170, height: 56),
        .instructions: CGRect(x: 40, y: 320, width: 170, height: 56),
        .context: CGRect(x: 660, y: 40, width: 170, height: 56),
        .permissions: CGRect(x: 660, y: 180, width: 170, height: 56),
        .exam: CGRect(x: 660, y: 320, width: 170, height: 56),
    ]
    static let agentRect = CGRect(x: 345, y: 174, width: 185, height: 68)

    var body: some View {
        let b = model.builder
        var blocks: [BoardBlock] = []
        var wires: [BoardWire] = []
        let a = Self.agentRect
        blocks.append(BoardBlock(id: "agent", kind: .lm, label: b.agentId, sub: "\((b.type?.name ?? "agent").lowercased()) · v\(b.version)", rect: a, state: .selected))
        for s in AgentSlot.allCases {
            guard let r = Self.slotRects[s], let st = model.slots[s] else { continue }
            let left = r.minX < a.minX
            let kind: BlockKind = s == .model ? (model.builder.info(b.model).kind == "closed" ? .lm : .small) : s == .harness ? .code : .data
            var state: BlockState = model.selectedSlot == s ? .selected : .normal
            if st.problem != nil && (s == .exam || s == .model || s == .permissions || s == .instructions || s == .context) { state = model.selectedSlot == s ? .selected : .error }
            let tag: RunTag? = s == .model && b.agent["emulator"]?["mock"] != nil ? .mock : nil
            let ladderSub = s == .model && !b.fallbackLadder.isEmpty ? " → " + b.fallbackLadder.joined(separator: " → ") : ""   // LAB-2735
            blocks.append(BoardBlock(id: "slot:\(s.rawValue)", kind: kind, label: s.title, sub: st.value + ladderSub, rect: r, state: state, ghost: !st.filled, tag: tag,
                                     dark: s == .permissions && st.filled))
            let from = left ? r.rightMid : r.leftMid
            let to = CGPoint(x: left ? a.minX : a.maxX, y: a.midY + CGFloat(r.midY < a.midY ? -12 : r.midY > a.maxY ? 12 : 0))
            let style: BoardWire.Style = st.chip == "missing" || (st.problem != nil && s != .exam) ? .error : (s == .model ? .selected : .normal)
            wires.append(BoardWire(id: "\(s.rawValue)>agent", from: left ? from : to, to: left ? to : from, style: style, chip: st.chip))
        }
        var frames: [BoardFrame] = [
            // LAB-3130: outer bounding box + left/right section frames so Agents Build matches every other Build canvas.
            BoardFrame(id: "outer:agent", rect: CGRect(x: 12, y: 12, width: 846, height: 378), label: "AGENT · \(b.agentId.uppercased())", kind: .strip),
            BoardFrame(id: "section:core", rect: CGRect(x: 26, y: 24, width: 198, height: 360), label: "MODEL · HARNESS · PROMPT", kind: .lane),
            BoardFrame(id: "section:guardrails", rect: CGRect(x: 646, y: 24, width: 198, height: 360), label: "CONTEXT · PERMISSIONS · EXAM", kind: .lane),
            BoardFrame(id: "out", rect: a.insetBy(dx: -45, dy: -55), label: "OUT · " + (b.type?.gives.map { $0.rawValue.uppercased() }.joined(separator: ", ") ?? "—"), kind: .out),
        ]
        if let c = model.compare {
            let r = CGRect(x: 40, y: 104, width: 170, height: 50)
            blocks.append(BoardBlock(id: "slot:compare", kind: c.candidate.kind == "closed" ? .lm : .small, label: c.candidate.model, sub: "side by side · not picked",
                                     rect: r, state: c.candidateCheck.passes ? .wait : .error, ghost: true))
            wires.append(BoardWire(id: "compare>agent", from: r.rightMid, to: CGPoint(x: a.minX, y: a.midY - 4), style: .ghost, chip: "compare"))
            frames.append(BoardFrame(id: "modelslot", rect: CGRect(x: 30, y: 28, width: 190, height: 134), label: "MODEL SLOT · 2 MODELS", kind: .strip))
        }
        return ZoomableContainer(id: "agents.builder", state: zoomState, contentSize: CGSize(width: 880, height: 400), fillHeight: true, interactive: interactive, showControls: false) {
            BoardCanvas(blocks: blocks, wires: wires, frames: frames, size: CGSize(width: 870, height: 400), interactive: interactive,
                        tap: { id in
                            if id.hasPrefix("slot:"), let s = AgentSlot(rawValue: String(id.dropFirst(5))) {
                                model.selectedSlot = s
                                onUserSelect?()
                            } else if id == "slot:compare" {
                                model.selectedSlot = .model
                                onUserSelect?()
                            }
                        },
                        drop: { payload, id in
                            let s = id.hasPrefix("slot:") ? AgentSlot(rawValue: String(id.dropFirst(5))) : nil
                            onUserSelect?()
                            return model.drop(payload, on: s)
                        })
                .padding(.leading, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Agent builder, \(b.agentId), six slots")
    }
}

// MARK: - Slot inspectors

struct AgentSlotInspector: View {
    @Bindable var model: AgentBuilderModel
    var interactive: Bool
    @State private var newSection = ""
    @State private var editing: String?
    @State private var editText = ""
    @Environment(\.wbTheme) private var t

    var body: some View {
        let b = model.builder
        BuildInspectorHeader(what: "SLOT · \(model.selectedSlot.title.uppercased())", tag: model.readOnly ? "EXAMPLE DATA" : nil)
        switch model.selectedSlot {
        case .model: modelSlot(b)
        case .harness:
            Text(b.agent["harness"]?.string ?? "no harness").wbFont(18, .semibold, mono: true).foregroundStyle(t.text.color)
            Text("The loop the agent runs in: plan, call, stop. Drop a harness from the left to change it.").wbFont(12).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
        case .instructions:
            if let d = model.versionDiff { versionDiffView(d) }
            promptStrip(b)
        case .context: context(b)
        case .permissions: permissions(b)
        case .exam:
            let st = model.slots[.exam]
            Text(b.agent["exam"]?.string ?? "no exam").wbFont(18, .semibold, mono: true).foregroundStyle(t.text.color)
            if let p = st?.problem { BuildNote(tone: .fail, title: "Exam slot is empty", text: p.prefix(1).uppercased() + p.dropFirst()) }
            else { BuildNote(tone: .pass, title: "Exam attached", text: "Ship promotes this agent only when its exam passes in real mode (C12, D41).") }
        }
    }

    @ViewBuilder private func modelSlot(_ b: AgentBuilder) -> some View {
        let i = b.info(b.model)
        Text(b.model).wbFont(18, .semibold, mono: true).foregroundStyle(t.text.color)
        VStack(spacing: 0) {
            BuildInspectorRow(key: "Kind", value: "\(i.kind)\(i.hosted ? " · hosted" : " · runs inside")")
            BuildInspectorRow(key: "Allowed data", value: i.allowed.isEmpty ? "any" : i.allowed.sorted { ControlsModel.rank($0) < ControlsModel.rank($1) }.joined(separator: " · "))
            BuildInspectorRow(key: "Cost a case", value: "cost tier · \(i.costTier)")
            BuildInspectorRow(key: "On the emulator", value: i.onTarget, valueColour: i.onTarget.hasPrefix("mock") ? t.mockInk : nil)
        }
        BuildNote(tone: model.modelCheck.passes ? .pass : .fail, title: model.modelCheck.headline, text: model.modelCheck.detail)
        if let c = model.compare {
            compareView(c)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("TRY ANOTHER MODEL IN THIS SLOT").wbFont(10.5, .bold).foregroundStyle(t.text2.color).kerning(0.6)
                let other = b.catalogue.first { $0.model != b.model && $0.allowed.contains { b.dataClasses.contains($0) } }?.model ?? "another model"
                Text("Drop \(other) on the slot to run both on the \(b.recordingsCount) samples side by side. Nothing changes until you pick one.")
                    .wbFont(12).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
                if interactive {
                    FlowLayout(spacing: 6) {
                        ForEach(b.catalogue.filter { $0.model != b.model }, id: \.model) { m in
                            Button { model.compareWith(m.model) } label: { PillChip(text: m.model, mono: true) }.buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(t.control.color, in: RoundedRectangle(cornerRadius: 8))
        }
        ladder(b)
        if let p = model.slots[.exam]?.problem, model.slots[.exam]?.filled == false {
            BuildNote(tone: .fail, title: "Exam slot is empty", text: p.prefix(1).uppercased() + p.dropFirst())
        }
    }

    /// LAB-2735: the fallback ladder for the slot's model (F9 batch 2's gateway): if it is down, then each rung in turn.
    /// A rung must pass the slot's data check and may see every class the one above it sees.
    @ViewBuilder private func ladder(_ b: AgentBuilder) -> some View {
        let rungs = b.fallbackLadder
        VStack(alignment: .leading, spacing: 6) {
            Text("FALLBACK LADDER").wbFont(10.5, .bold).foregroundStyle(t.text2.color).kerning(0.6)
            FlowLayout(spacing: 6) {
                PillChip(text: b.model, mono: true)
                ForEach(rungs, id: \.self) { r in
                    if interactive {
                        PillChip(text: "→ " + r, mono: true).contextMenu { Button("Take \(r) off the ladder") { model.removeFallback(r) } }
                            .accessibilityAction(named: "Take off the ladder") { model.removeFallback(r) }
                    } else { PillChip(text: "→ " + r, mono: true) }
                }
            }
            if rungs.isEmpty { Text("No fallback: a call fails when \(b.model) is down.").wbFont(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true) }
            let candidates = b.fallbackCandidates
            if interactive {
                Menu {
                    ForEach(candidates, id: \.self) { m in Button(m) { model.addFallback(m) } }
                    if candidates.isEmpty { Text("No model can catch for \(([b.model] + rungs).last!) here") }
                } label: { Text("+ Add a fallback ▾").wbFont(12, .medium) }
                .menuStyle(.borderlessButton).fixedSize()
                .accessibilityLabel("Add a fallback model")
            } else {
                Text("+ Add a fallback ▾ · \(candidates.isEmpty ? "none fits" : candidates.joined(separator: ", "))").wbFont(12).foregroundStyle(t.text2.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(rungs.isEmpty ? "The gateway tries the next rung when a call times out or the server errors; a rung never widens where data goes (C2)."
                 : (b.catalogueDesign.breaker?.line ?? "")).wbFont(11).foregroundStyle(t.text3.color).fixedSize(horizontal: false, vertical: true)
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(t.control.color, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("agent.ladder")
    }

    /// LAB-2735: "Compare with vN": the earlier prompt against the current one, line by line.
    @ViewBuilder private func versionDiffView(_ d: PromptVersionDiff) -> some View {
        Text("COMPARE WITH V\(d.from)").wbFont(10.5, .bold).foregroundStyle(t.text2.color).kerning(0.6)
        Text(d.summary).wbFont(12, .semibold).foregroundStyle(t.text.color)
        VStack(alignment: .leading, spacing: 2) {
            ForEach(d.lines) { l in
                HStack(alignment: .top, spacing: 6) {
                    Text(l.change == .added ? "+" : l.change == .removed ? "−" : " ").wbFont(12, .bold, mono: true)
                        .foregroundStyle((l.change == .added ? t.diffAddText : l.change == .removed ? t.needsText : t.text3).color).frame(width: 10)
                    Text(l.text).wbFont(11.5).foregroundStyle((l.change == .same ? t.text2 : t.text).color).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 2).padding(.horizontal, 4)
                .background((l.change == .added ? t.diffAddFill : l.change == .removed ? t.diffDelFill : t.canvas.opacity(0)).color, in: RoundedRectangle(cornerRadius: 4))
            }
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .background(t.canvas.color, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("agent.versionDiff")
    }

    @ViewBuilder private func compareView(_ c: ModelCompare) -> some View {
        Text("SIDE BY SIDE · \(c.rows.count) SAMPLES").wbFont(10.5, .bold).foregroundStyle(t.text2.color).kerning(0.6)
        HStack(alignment: .top, spacing: 8) {
            column(c.current, c.currentCheck, current: true)
            column(c.candidate, c.candidateCheck, current: false)
        }
        ForEach(c.rows.prefix(interactive ? 12 : 3)) { r in
            VStack(alignment: .leading, spacing: 3) {
                Text(r.sample).wbFont(11, .bold, mono: true).foregroundStyle(t.text2.color)
                Text(r.current).wbFont(11.5).foregroundStyle(t.text.color).lineLimit(3)
                Text(r.candidate).wbFont(11.5).foregroundStyle(t.text2.color).lineLimit(2)
            }
            .padding(8).frame(maxWidth: .infinity, alignment: .leading)
            .background(t.canvas.color, in: RoundedRectangle(cornerRadius: 8))
        }
        if interactive {
            HStack {
                BuildButton("Pick \(c.candidate.model)", primary: true, enabled: c.candidateCheck.passes) { model.pick(c.candidate.model) }
                BuildButton("Keep \(c.current.model)") { model.cancelCompare() }
            }
        }
    }

    private func column(_ i: ModelSlotInfo, _ check: ModelDataCheck, current: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(current ? "NOW" : "TRYING").wbFont(9.5, .bold).foregroundStyle(t.text3.color)
            Text(i.model).wbFont(11.5, .semibold, mono: true).foregroundStyle(t.text.color).lineLimit(1)
            Text("\(i.kind) · \(i.costTier)").wbFont(11).foregroundStyle(t.text2.color)
            Text(check.passes ? "✓ data check" : "✕ data check (C2)").wbFont(11, .semibold).foregroundStyle((check.passes ? t.diffAddText : t.needsText).color)
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .background(t.control.color, in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder private func promptStrip(_ b: AgentBuilder) -> some View {
        let strip = b.promptStrip
        let chips = b.chips
        Text(b.instructionsFile ?? "instructions").wbFont(16, .semibold, mono: true).foregroundStyle(t.text.color)
        Text("v\(b.version)\(b.instructionsEdited ? " → v\(b.version + 1) on save" : "") · \(strip.count) sections · drag to reorder").wbFont(12).foregroundStyle(t.text2.color)
        ForEach(Array(strip.enumerated()), id: \.element.id) { n, s in
            let card = VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("≡ \(s.title)").wbFont(11, .bold).foregroundStyle(t.text2.color)
                    Spacer()
                    if interactive {
                        Button("↑") { model.moveSection(s.id, to: n - 1) }.buttonStyle(.plain).disabled(n == 0).accessibilityLabel("Move \(s.title) up")
                        Button("↓") { model.moveSection(s.id, to: n + 1) }.buttonStyle(.plain).disabled(n == strip.count - 1).accessibilityLabel("Move \(s.title) down")
                    }
                }
                if interactive && editing == s.id {
                    TextField("section", text: $editText, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(2...6)
                        .onSubmit { model.editSection(s.id, editText); editing = nil }
                } else {
                    Text(s.body).wbFont(12).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
                        .onTapGesture(count: 2) { if interactive { editing = s.id; editText = s.body } }
                }
                let own = chips.filter { $0.section == s.id }
                if !own.isEmpty {
                    FlowLayout(spacing: 4) {
                        ForEach(own) { c in PillChip(text: "\(c.name) · \(c.resolved ?? "?")", mono: true, tone: c.ok ? .pass : .fail).help(c.problem ?? "fits") }
                    }
                }
            }
            .padding(8).frame(maxWidth: .infinity, alignment: .leading)
            .background(t.canvas.color, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke((own(chips, s).contains { !$0.ok } ? t.needsText : t.separator).color, lineWidth: 1))
            if interactive {
                card.draggable("section:\(s.id)")
                    .dropDestination(for: String.self) { items, _ in
                        guard let p = items.first, p.hasPrefix("section:") else { return false }
                        return model.moveSection(String(p.dropFirst(8)), to: n)
                    }
            } else { card }
        }
        if let bad = chips.first(where: { !$0.ok }) { BuildNote(tone: .fail, title: "A context chip does not fit", text: bad.problem ?? "") }
        if interactive {
            TextField("Add a section (use {{name}} for an input or context item)", text: $newSection, axis: .vertical).textFieldStyle(.roundedBorder)
                .onSubmit { model.addSection(newSection); newSection = "" }
        }
    }

    private func own(_ chips: [PromptChip], _ s: PromptSection) -> [PromptChip] { chips.filter { $0.section == s.id } }

    @ViewBuilder private func context(_ b: AgentBuilder) -> some View {
        Text("Tools and data").wbFont(16, .semibold).foregroundStyle(t.text.color)
        if let p = b.typeProblem(b.type) { BuildNote(tone: .fail, title: "The type does not fit", text: p) }
        Text("INPUTS").wbFont(10.5, .bold).foregroundStyle(t.text2.color)
        ForEach(b.inputs, id: \.name) { i in BuildInspectorRow(key: i.name, value: i.type.rawValue, mono: true) }
        if interactive {
            Menu {
                ForEach([PortType.request, .document, .pairs, .changes, .fields, .citations, .verified, .warrant, .verdict, .register, .queue, .intents, .scope, .handoff], id: \.self) { ty in Button(ty.rawValue) { model.addInput(ty.rawValue, ty) } }
            } label: { Text("+ an input").wbFont(12.5) }.menuStyle(.borderlessButton).fixedSize()
        }
        Text("CONTEXT").wbFont(10.5, .bold).foregroundStyle(t.text2.color).padding(.top, 4)
        FlowLayout(spacing: 6) {
            ForEach(b.toolsContext, id: \.self) { c in
                if interactive { PillChip(text: c).contextMenu { Button("Remove \(c)") { model.removeContext(c) } } } else { PillChip(text: c) }
            }
        }
    }

    @ViewBuilder private func permissions(_ b: AgentBuilder) -> some View {
        Text("read / write / call × resources").wbFont(14, .semibold).foregroundStyle(t.text.color)
        let tiles = b.tiles
        let resources = b.resources
        Grid(horizontalSpacing: 4, verticalSpacing: 4) {
            GridRow {
                Text("").frame(width: 80)
                ForEach(["read", "write"], id: \.self) { v in Text(v).wbFont(10.5, .bold).foregroundStyle(t.text2.color).frame(maxWidth: .infinity) }
            }
            ForEach(resources, id: \.self) { r in
                GridRow {
                    Text(r).wbFont(11.5, mono: true).foregroundStyle(t.text.color).frame(width: 80, alignment: .leading).lineLimit(1)
                    ForEach([PermissionTile.Verb.read, .write], id: \.self) { v in
                        if let tile = tiles.first(where: { $0.verb == v && $0.resource == r }) { tileView(tile) }
                    }
                }
            }
        }
        let calls = tiles.filter { $0.verb == .call }
        if !calls.isEmpty {
            Text("CALL").wbFont(10.5, .bold).foregroundStyle(t.text2.color).padding(.top, 4)
            FlowLayout(spacing: 4) { ForEach(calls) { tileView($0, wide: true) } }
        }
        if let red = tiles.first(where: { $0.on && $0.beyondRecipe }) {
            BuildNote(tone: .fail, title: "Writes beyond its recipe", text: red.why ?? "")
        } else if b.recipeWrites == nil {
            BuildNote(tone: .info, title: "In no recipe yet", text: "Its writes are checked against a recipe once one uses it.")
        } else {
            BuildNote(tone: .pass, title: "Within its recipe", text: "Every write is one its recipe makes: \(b.recipeWrites!.sorted().joined(separator: ", ")).")
        }
        Text("DATA CLASSES").wbFont(10.5, .bold).foregroundStyle(t.text2.color).padding(.top, 4)
        HStack(spacing: 6) {
            ForEach(["public", "confidential", "restricted"], id: \.self) { c in
                let on = b.dataClasses.contains(c)
                let v = PillChip(text: (on ? "✓ " : "") + c, tone: on ? .pass : nil)
                if interactive { Button { model.setDataClass(c, on: !on) } label: { v }.buttonStyle(.plain) } else { v }
            }
        }
        // LAB-2802: the fields this agent is given, each at its own class (C2 traces them from this block downstream).
        FieldsEditor(title: "Fields this agent is given", fields: b.fields, interactive: interactive && !model.readOnly,
                     set: { model.setField($0, class: $1) }, remove: { model.removeField($0) })
            .padding(.top, 4)
    }

    @ViewBuilder private func tileView(_ tile: PermissionTile, wide: Bool = false) -> some View {
        let fill: RGB = tile.on ? (tile.beyondRecipe ? t.ring(.error)! : t.text) : t.control
        let v = Text(wide ? tile.resource : (tile.on ? "✓" : "–")).wbFont(11.5, .semibold, mono: wide)
            .foregroundStyle((tile.on ? t.window : t.text3).color)
            .frame(maxWidth: wide ? nil : .infinity, minHeight: 24).padding(.horizontal, wide ? 8 : 0)
            .background(fill.color, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke((tile.beyondRecipe ? t.ring(.error)! : t.separator).color, lineWidth: 1))
            .accessibilityLabel("\(tile.verb.rawValue) \(tile.resource), \(tile.on ? "on" : "off")\(tile.beyondRecipe ? ", beyond the recipe" : "")")
        if interactive { Button { model.setTile(tile.verb, tile.resource, on: !tile.on) } label: { v }.buttonStyle(.plain).help(tile.why ?? "") } else { v }
    }
}


// MARK: - Agent types (screen 00-2)

public struct AgentTypesGallery: View {
    let project: SystemProject?
    var interactive: Bool
    var use: (String) -> Void
    @Environment(\.wbTheme) private var t

    public init(project: SystemProject?, interactive: Bool = true, use: @escaping (String) -> Void = { _ in }) {
        self.project = project; self.interactive = interactive; self.use = use
    }

    static let shapes: [String: (BlockKind, String)] = [
        "reader": (.lm, "language model"), "escalation-reader": (.lm, "language model"), "matcher": (.small, "small trained model"),
        "intent-recogniser": (.small, "small trained model"), "interpreter": (.lm, "language model"), "judge": (.lm, "language model"),
        "verifier": (.code, "code"), "guard": (.code, "code"), "router": (.code, "code"), "reviewer": (.person, "a person"),
        "lead": (.lm, "language model"), "maker": (.lm, "language model"), "checker": (.lm, "language model"), "splitter": (.lm, "language model"),
    ]

    public var body: some View {
        let all = AgentBuilder.pickerTypes
        let content = VStack(alignment: .leading, spacing: 16) {
            Text("Fourteen kinds of agent, each a block with known ports and rules.").wbFont(26, .bold).foregroundStyle(t.text.color)
            Text("A type is a starting point in the agent builder and a block in the palette. It fixes what goes in and out and which checks apply; you choose the model, tools and permissions.")
                .wbFont(13.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
            section("Inside a system", "the crews you design for a customer; each step writes a work record with decided_by", Array(all.prefix(10)))
            section("Builder crews", "the agents that build software; measured in our builders' record", Array(all.suffix(4)))
            if let p = project, interactive { YourTypesSection(project: p.root) }   // V2 F9 batch 4 (LAB-2655): the type editor
        }
        .padding(28).frame(maxWidth: .infinity, alignment: .topLeading)
        if interactive { ScrollView { content } } else { content }
    }

    private func section(_ title: String, _ sub: String, _ types: [AgentType]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(title).wbFont(17, .bold).foregroundStyle(t.text.color)
                Text(sub).wbFont(12).foregroundStyle(t.text2.color)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), alignment: .leading, spacing: 12) {
                ForEach(types) { card($0) }
            }
        }
    }

    @ViewBuilder private func card(_ ty: AgentType) -> some View {
        let (kind, who) = Self.shapes[ty.id] ?? (.lm, "language model")
        let example = project?.agents.first { $0["type"]?.string == ty.id }
        let v = VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                BlockShape(kind: kind).fill(t.block(kind).fill.color).overlay(BlockShape(kind: kind).stroke(t.block(kind).border.color, lineWidth: 1)).frame(width: 36, height: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(ty.name).wbFont(14, .semibold).foregroundStyle(t.text.color)
                    Text(who).wbFont(11, .semibold).foregroundStyle(t.block(kind).ink.color)
                }
            }
            HStack(spacing: 4) {
                PillChip(text: ty.takes.map(\.rawValue).joined(separator: ", "), mono: true)
                Text("→").wbFont(12).foregroundStyle(t.text2.color)
                PillChip(text: ty.gives.map(\.rawValue).joined(separator: ", "), mono: true)
            }
            (Text("Rule: ").bold() + Text(ty.rule)).wbFont(12).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
            Divider()
            (Text("\(project?.name ?? "Example"): ").bold() + Text(example.map { "\($0["id"]?.string ?? "") · \($0["model"]?.string ?? "")" } ?? "none yet"))
                .wbFont(11.5).foregroundStyle(t.text2.color)
        }
        .padding(14).frame(maxWidth: .infinity, minHeight: 170, alignment: .topLeading)
        .background(t.surface.color, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.separator.color, lineWidth: 1))
        if interactive { Button { use(ty.id) } label: { v }.buttonStyle(.plain).help("Use \(ty.name) for the open agent") } else { v }
    }
}
