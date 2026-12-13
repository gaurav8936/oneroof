import SwiftUI
import AppKit
import OneRoofCore

// LAB-2618 – LAB-2621 · V2 F5 · Intake Build's views (design reference V2 § 11.2; screens 01-1 contract board and 01-2
// input gate): the board (request → input gate → recogniser → lanes of intent and lock cards → recipes, people and
// refusals), the strip (twelve built-ins in a dashed frame, yours after them, then the recogniser), the examples in
// three drop lanes, and Intake Rehearse lighting one sample across the board. Every edit goes through
// `IntakeBuildModel`; `interactive: false` draws the same views for snapshots (no platform controls).

/// The board's geometry from the contract (lanes stacked top to bottom, one row per card).
struct ContractBoardLayout {
    var blocks: [BoardBlock] = []
    var wires: [BoardWire] = []
    var frames: [BoardFrame] = []
    var switches: [(lane: String, at: CGPoint, on: Bool)] = []
    var size = CGSize(width: 900, height: 600)

    static let laneX: CGFloat = 494, cardW: CGFloat = 172, targetW: CGFloat = 168, rowH: CGFloat = 64, blockH: CGFloat = 54

    static func boardSize(_ b: IntakeBoard) -> CGSize {
        var y: CGFloat = 30
        for l in b.lanes {
            let h = CGFloat(max(1, l.cards.count)) * Self.rowH + 22
            y += h + 18
        }
        return CGSize(width: Self.laneX + Self.cardW + Self.targetW + 86, height: max(y + 10, 470))
    }

    init(_ b: IntakeBoard, selectedCard: String?, selectedLane: String?, marks: (lit: Set<String>, current: String?, wires: Set<String>)? = nil,
         token: String? = nil) {
        let lanes = b.lanes
        var y: CGFloat = 30
        var laneRects: [(IntakeLane, CGRect)] = []
        for l in lanes {
            let h = CGFloat(max(1, l.cards.count)) * Self.rowH + 22
            laneRects.append((l, CGRect(x: Self.laneX, y: y, width: Self.cardW + Self.targetW + 70, height: h)))
            y += h + 18
        }
        let height = max(y + 10, 470)
        size = CGSize(width: Self.laneX + Self.cardW + Self.targetW + 86, height: height)
        // LAB-3130: outer plot bounding box wrapping the entire Intake contract board.
        frames.append(BoardFrame(id: "outer:contract", rect: CGRect(x: 6, y: 12, width: size.width - 12, height: height - 18), label: "INTAKE · CONTRACT", kind: .strip))
        let mid = min(height / 2 - 40, 220)
        func state(_ id: String, selected: Bool = false) -> BlockState {
            if let m = marks { return m.current == id ? .selected : m.lit.contains(id) ? .lit : .dim }
            return selected ? .selected : .normal
        }
        func tok(_ id: String) -> String? { marks?.current == id ? token : nil }
        let req = CGRect(x: 18, y: mid, width: 122, height: Self.blockH)
        let gate = CGRect(x: 166, y: mid, width: 120, height: Self.blockH)
        let rec = CGRect(x: 314, y: mid, width: 150, height: Self.blockH)
        let refuse = CGRect(x: 314, y: mid + 150, width: 150, height: Self.blockH)
        let strip = InputGateStrip(json: b.edited.inputGate)
        blocks += [
            BoardBlock(id: "request", kind: .data, label: "request", sub: "email · upload · webhook", rect: req, state: state("request"), token: tok("request")),
            BoardBlock(id: "gate", kind: .code, label: "input gate", sub: "\(strip.checks.count) checks", rect: gate, state: state("gate"), token: tok("gate")),
            BoardBlock(id: "recogniser", kind: .small, label: "intent recogniser", sub: Self.recogniserSub(b), rect: rec, state: state("recogniser"),
                       tag: b.edited.agents.contains { $0["type"]?.string == "intent-recogniser" && $0["emulator"]?["mock"] != nil } ? .mock : nil, token: tok("recogniser")),
            BoardBlock(id: "refuse", kind: .code, label: "refuse", sub: "with the reason", rect: refuse, state: state("refuse"), token: tok("refuse")),
        ]
        func w(_ from: String, _ to: String) -> BoardWire.Style {
            guard let m = marks else { return .normal }
            return m.wires.contains("\(from)>\(to)") ? .lit : .ghost
        }
        wires += [
            BoardWire(id: "request>gate", from: req.rightMid, to: gate.leftMid, style: w("request", "gate")),
            BoardWire(id: "gate>recogniser", from: gate.rightMid, to: rec.leftMid, style: w("gate", "recogniser"), chip: "clean"),
            BoardWire(id: "gate>refuse", from: CGPoint(x: gate.midX + 30, y: gate.maxY), to: refuse.leftMid, style: w("gate", "refuse"), chip: "blocked", elbow: true),
        ]
        for (l, r) in laneRects {
            frames.append(BoardFrame(id: "lane:\(l.id)", rect: r, label: Self.laneLabel(l), kind: .lane, selected: selectedLane == l.id, dimmed: !l.enabled))
            if l.switchable { switches.append((l.id, CGPoint(x: r.maxX - 30, y: r.minY), l.enabled)) }
            for (n, cid) in l.cards.enumerated() {
                guard let c = b.card(cid) else { continue }
                let cy = r.minY + 18 + CGFloat(n) * Self.rowH
                let cr = CGRect(x: r.minX + 14, y: cy, width: Self.cardW, height: Self.blockH)
                let tr = CGRect(x: cr.maxX + 42, y: cy, width: Self.targetW, height: Self.blockH)
                let cardId = "card:\(c.id)", targetId = "target:\(c.id)"
                let ex = c.examples[.yes]?.count ?? 0
                var cs = state(cardId, selected: selectedCard == c.id)
                if marks == nil && !l.enabled && cs == .normal { cs = .dim }
                blocks.append(BoardBlock(id: cardId, kind: c.isLock ? .gate : .lm, label: c.id,
                                         sub: c.isLock ? "locked · never routes" : "\(ex) example\(ex == 1 ? "" : "s")", rect: cr, state: cs, token: tok(cardId)))
                let (kind, label, sub): (BlockKind, String, String) = {
                    switch c.target {
                    case .recipe(let rr): return (.data, rr.isEmpty ? "no recipe" : rr, "recipe")
                    case .person(let who): return (.person, who ?? "a person", "decides")
                    case .refuse: return (.code, "refuse", "with the reason")
                    }
                }()
                blocks.append(BoardBlock(id: targetId, kind: kind, label: label, sub: sub, rect: tr, state: marks == nil ? (l.enabled ? .normal : .dim) : state(targetId), token: tok(targetId)))
                let need = b.needed(c)
                let chip: String = c.isLock ? "always" : (l.enabled ? "≥ " + String(format: "%.2f", need) : "off")
                var style: BoardWire.Style = c.isLock ? .error : (selectedCard == c.id ? .selected : .normal)
                if marks != nil { style = w(cardId, targetId) }
                if marks == nil && !l.enabled { style = .ghost }
                wires.append(BoardWire(id: "\(cardId)>\(targetId)", from: cr.rightMid, to: tr.leftMid, style: style, chip: chip))
                wires.append(BoardWire(id: "recogniser>\(cardId)", from: rec.rightMid, to: cr.leftMid, style: marks == nil ? .normal : w("recogniser", cardId)))
            }
        }
    }

    static func laneLabel(_ l: IntakeLane) -> String {
        let t = l.title.replacingOccurrences(of: "Restricted: ", with: "")
        return (l.restricted ? "RESTRICTED · " : "") + t.uppercased()
    }

    static func recogniserSub(_ b: IntakeBoard) -> String {
        if let a = b.edited.agents.first(where: { $0["type"]?.string == "intent-recogniser" }) {
            return "rules + " + (a["model"]?.string ?? "a small model")
        }
        return "keyword and pattern rules"
    }
}

/// Intake Build: the four tabs on the workbench shell.
public struct IntakeBuildView: View {
    @Bindable var model: IntakeBuildModel
    var interactive: Bool
    @State private var boardZoom = ChartZoomState()
    /// LAB-3129 · Right inspector starts collapsed on live canvases; opens on toggle or when the user selects a card/lane.
    @State private var inspectorOpen = false
    /// LAB-3130 · Blueprint Capabilities overlay on Intake Build.
    @State private var showsCapabilities = false
    @State private var projectCoverage: CapabilityCoverage?
    @Environment(\.wbTheme) private var t

    public init(model: IntakeBuildModel, interactive: Bool = true) { self.model = model; self.interactive = interactive }

    public var body: some View {
        BuildShell(interactive: interactive, inspectorOpen: $inspectorOpen) {
            palette
        } toolbar: {
            toolbar
        } board: {
            boardArea
        } help: {
            help
        } inspector: {
            inspector
        } runBar: {
            VStack(spacing: 0) {
                // Trials T4c: the impact of the unsaved contract and gate edits.
                ImpactPanelHost(projectRoot: model.board.project.root, place: "Intake", revision: model.impactRevision, dirty: model.isDirty,
                                pending: { model.impactPending }, revert: { while model.canUndo { model.undo() } })
                runBar
            }
        }
        .background { if interactive { shortcuts } }
    }

    // MARK: Palette (Appendix A, Intake)

    private var palette: some View {
        Group {
            if model.tab == .examples {
                IntentList(model: model, interactive: interactive)
            } else {
                BuildPalette(sections: [
                    ("Cards", [
                        BuildPaletteRow(id: "intake.intent", kind: .lm, label: "Intent", sub: "keywords + examples", payload: "intake.intent"),
                        BuildPaletteRow(id: "intake.usecase", kind: .data, label: "Use case", sub: "a new lane", payload: "intake.usecase"),
                        BuildPaletteRow(id: "intake.lock", kind: .gate, label: "Restriction lock", sub: "never routes", payload: "intake.lock"),
                        BuildPaletteRow(id: "intake.person", kind: .person, label: "Hand to a person", sub: "decision", payload: "intake.person"),
                        BuildPaletteRow(id: "intake.refuse", kind: .code, label: "Refuse", sub: "with the reason", payload: "intake.refuse"),
                    ]),
                    ("Gate checks", [
                        BuildPaletteRow(id: "gate.file_type", kind: .code, label: "File type", sub: "bytes match", payload: "gate:file_type"),
                        BuildPaletteRow(id: "gate.injection", kind: .code, label: "Injection", sub: "patterns, fenced", payload: "gate:prompt_injection"),
                        BuildPaletteRow(id: "gate.hidden", kind: .code, label: "Hidden text", sub: "white, < 5 pt", payload: "gate:hidden_text"),
                        BuildPaletteRow(id: "gate.pii", kind: .code, label: "Personal data", sub: "note and mask", payload: "gate:personal_data"),
                        BuildPaletteRow(id: "intake.custom", kind: .code, label: "Custom check", sub: "a rule you write", payload: "intake.custom"),
                    ]),
                    ("Controls", [
                        BuildPaletteRow(id: "control.approval", kind: .write, label: "Approval limit", sub: "tighten only", payload: "control.approval"),
                        BuildPaletteRow(id: "control.budget", kind: .write, label: "Budget", sub: "per day, per case", payload: "control.budget"),
                        BuildPaletteRow(id: "control.class", kind: .write, label: "Data class", sub: "per use case", payload: "control.class"),
                    ]),
                ], interactive: interactive) { row in tapPalette(row) }
            }
        }
    }

    private func tapPalette(_ r: BuildPaletteRow) {
        switch r.payload {
        case "intake.custom": model.tab = .gate; model.addDraftCheck(); inspectorOpen = true
        case let p where p.hasPrefix("gate:"): model.tab = .gate; model.selectedCheck = String(p.dropFirst(5)); inspectorOpen = true
        case "intake.lock", "intake.person", "intake.refuse":
            if let c = model.selectedCard { model.drop(r.payload, on: "card:\(c)") } else { model.message = "Select a card first, or drag onto one" }
        // LAB-2735: new intents and use cases are made on the board; the controls are edited in place in the lane.
        case "intake.intent":
            let lane = model.selectedLane ?? model.selected?.useCase ?? model.board.lanes.first { !$0.restricted }?.id
            model.creating = .intent(lane: lane)
            inspectorOpen = true
            model.message = "New intent: name it and pick its lane; it routes to the lane's recipe"
        case "intake.usecase":
            model.creating = .useCase
            inspectorOpen = true
            model.message = "New use case: a lane of its own, routed to a recipe or restricted"
        default:
            let lane = model.selectedLane ?? model.selected?.useCase ?? model.board.lanes.first?.id
            if let lane { model.drop(r.payload, on: "lane:\(lane)") }
            inspectorOpen = true
            model.message = "\(IntakeControlItem(payload: r.payload)?.title ?? "Control"): edit it in place in the lane's inspector (controls only tighten)"
        }
    }

    // MARK: Toolbar

    private var usesWorkbenchCanvas: Bool { model.tab == .board || model.tab == .rehearse }

    private var toolbar: some View {
        HStack(spacing: 10) {
            switch model.tab {
            case .gate: BuildTitle(name: InputGateStrip.file, tag: "INPUT GATE", line: model.strip.summaryLine)
            case .examples: BuildTitle(name: model.selectedCard ?? "examples", tag: "EXAMPLES", line: model.selected?.exampleCounts ?? "")
            case .rehearse: BuildTitle(name: "intake/contract", tag: "REHEARSE", line: "\(model.replay.outcomes.count) samples · step through one")
            case .board: BuildTitle(name: "intake/contract", tag: "CONTRACT", line: model.board.summaryLine)
            }
            Spacer()
            if model.tab == .rehearse {
                ZoomControls(model: model.workbench, id: "intake.board", style: .toolbar, interactive: interactive, keyboardShortcuts: true)
                BuildButton("◀ Step") { model.step(-1); model.applyRehearsalOverlay() }
                BuildButton("Step ▶") { model.step(1); model.applyRehearsalOverlay() }
                BuildButton("Run all", primary: true) { model.runAll(); model.applyRehearsalOverlay() }
            } else if model.tab == .board {
                BuildButton("Tidy layout") { model.workbench.tidy() }
                ZoomControls(model: model.workbench, id: "intake.board", style: .toolbar, interactive: interactive, keyboardShortcuts: true)
                CapabilityToggle(model: model.workbench, interactive: interactive)
                Text("Graph | YAML").wbFont(12, .semibold).foregroundStyle(t.text.color).fixedSize()
                    .padding(.horizontal, 10).padding(.vertical, 5).background(t.control.color, in: RoundedRectangle(cornerRadius: 7))
            } else {
                BuildButton("Tidy layout") { withAnimation(WBMotion.snappy) { boardZoom.actualSize() } }
                ZoomControls(model: boardZoom, id: "intake.board", style: .toolbar, interactive: interactive)
                CapabilityToggleButton(isOn: $showsCapabilities, interactive: interactive)
                Text("Graph | YAML").wbFont(12, .semibold).foregroundStyle(t.text.color).fixedSize()
                    .padding(.horizontal, 10).padding(.vertical, 5).background(t.control.color, in: RoundedRectangle(cornerRadius: 7))
            }
        }
    }

    // MARK: Board area

    @ViewBuilder private var boardArea: some View {
        if usesWorkbenchCanvas {
            VStack(alignment: .leading, spacing: 0) {
                if model.tab == .rehearse {
                    RehearseChips(model: model, interactive: interactive)
                }
                Group {
                    if interactive {
                        CanvasHost(model: model.workbench, id: "intake.board")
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
            }
            .onChange(of: model.workbench.selection) { _, sel in
                guard interactive else { return }
                switch sel {
                case .block(let id):
                    if id.hasPrefix("card:") || id.hasPrefix("target:") {
                        let cid = String(id.split(separator: ":", maxSplits: 1)[1])
                        model.select(card: cid)
                        inspectorOpen = true
                    }
                case .frame(let id):
                    if id.hasPrefix("lane:") {
                        model.select(lane: String(id.dropFirst("lane:".count)))
                        inspectorOpen = true
                    }
                default: break
                }
            }
            .onChange(of: model.tab) { _, _ in model.applyRehearsalOverlay() }
            .onChange(of: model.rehearseSample) { _, _ in model.applyRehearsalOverlay() }
            .onChange(of: model.rehearseStep) { _, _ in model.applyRehearsalOverlay() }
        } else {
            let content = Group {
                switch model.tab {
                case .gate: GateStripCanvas(model: model, interactive: interactive)
                case .examples: ExampleLanesView(model: model, interactive: interactive)
                default: EmptyView()
                }
            }
            if interactive {
                ZoomableContainer(id: "intake.board", state: boardZoom, fillHeight: true, interactive: true, showControls: false) {
                    content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                .overlay(alignment: .bottomTrailing) {
                    if showsCapabilities {
                        CapabilityLegendCard(coverage: projectCoverage ?? CapabilityOverlay.coverage(project: model.board.project.root), interactive: true)
                    }
                }
                .onChange(of: showsCapabilities) { _, on in
                    if on && projectCoverage == nil {
                        let root = model.board.project.root
                        Task.detached(priority: .userInitiated) {
                            let cov = CapabilityOverlay.coverage(project: root)
                            await MainActor.run { projectCoverage = cov }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
                .contentShape(Rectangle())
            } else {
                content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }

    @ViewBuilder private var help: some View {
        if let m = model.message {
            Text(m).foregroundStyle((model.messageIsRefusal ? t.needsText : t.text2).color).lineLimit(2)
        } else {
            switch model.tab {
            case .board: Text("Drag on empty canvas to box-select blocks; drag a lane or outer frame to move a section together. Click a card or lane to inspect.")
            case .gate: Text("Drag a check onto another to take its place; the samples re-run. Built-in checks are moved or set to note, never removed.")
            case .examples: Text("Drag an example between Yes, Near miss and No; it is re-scored against the board at once.")
            case .rehearse: Text("One sample across the board: the request, the input gate, the recogniser, then each intent's own wire.")
            }
        }
    }

    // MARK: Inspector

    @ViewBuilder private var inspector: some View {
        Scrolling(enabled: interactive) {
            VStack(alignment: .leading, spacing: 12) {
                switch model.tab {
                case .gate: GateInspector(model: model, interactive: interactive)
                case .rehearse: RehearseIntakeInspector(model: model)
                default:
                    if let c = model.creating { CreateCardInspector(model: model, what: c, interactive: interactive) }
                    else if let l = model.selectedLane, let lane = model.board.lanes.first(where: { $0.id == l }) { LaneInspector(model: model, lane: lane, interactive: interactive) }
                    else if let c = model.selected { CardInspector(model: model, card: c, interactive: interactive) }
                    else { BuildInspectorHeader(what: "NOTHING SELECTED", tag: nil); Text("Click a card or a lane.").wbFont(12.5).foregroundStyle(t.text2.color) }
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Run bar

    @ViewBuilder private var runBar: some View {
        let problems = model.board.problems
        if let h = model.saveAsLive { SaveAsLiveBar(model: h, interactive: interactive) }   // Trials T3e
        let line = model.replay.line(system: model.systemName)
        if model.tab == .gate && model.gateChanged {
            BuildRunBar(state: .changed, lead: "● Order changed", text: model.gateRerun ?? line) {
                RunBarButton("Undo", enabled: model.canUndo) { model.undo() }
                RunBarButton("Save the gate", filled: true, enabled: !model.readOnly) { model.saveFromRunBar() }
            }
        } else if model.messageIsRefusal, let m = model.message {
            BuildRunBar(state: .problems, lead: "● Refused", text: m) {
                RunBarButton("Undo", enabled: model.canUndo) { model.undo() }
            }
        } else {
            BuildRunBar(state: !problems.isEmpty ? .problems : model.replay.matchesContract ? .ready : .warnings,
                        lead: "● \(problems.count) problem\(problems.count == 1 ? "" : "s")", text: problems.first?.message ?? line) {
                if model.isDirty {
                    if let h = model.saveAsLive { SaveAsLiveButtons(model: h, enabled: !model.readOnly, interactive: interactive) }
                    else { RunBarButton("Save", filled: false, enabled: !model.readOnly) { model.save() } }
                }
                if model.tab == .gate { RunBarButton("Save the gate", filled: true, enabled: false) {} }
                else {
                    RunBarButton("Open the input gate") { model.tab = .gate }
                    RunBarButton("Preview a request", filled: true) { model.tab = .rehearse }
                }
            }
        }
    }

    private var shortcuts: some View {
        ZStack {
            Button("Save") { model.saveFromRunBar() }.keyboardShortcut("s", modifiers: .command)
            Button("Undo") { model.undo() }.keyboardShortcut("z", modifiers: .command)
            Button("Rehearse") { model.tab = model.tab == .rehearse ? .board : .rehearse }.keyboardShortcut("r", modifiers: .command)
        }
        .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
    }
}

// MARK: - Contract board canvas

struct ContractBoardCanvas: View {
    @Bindable var model: IntakeBuildModel
    var interactive: Bool
    var rehearsing = false
    var onUserSelect: (() -> Void)? = nil
    @Environment(\.wbTheme) private var t

    var body: some View {
        let marks = rehearsing ? model.rehearsalMarks() : nil
        let token = rehearsing ? model.replay.outcomes.first { $0.id == model.rehearseSample }?.sample.token : nil
        let l = ContractBoardLayout(model.board, selectedCard: model.selectedCard, selectedLane: model.selectedLane, marks: marks, token: token)
        ZStack(alignment: .topLeading) {
            BoardCanvas(blocks: l.blocks, wires: l.wires, frames: l.frames, size: l.size, interactive: interactive && !rehearsing,
                        tap: { id in
                            if id.hasPrefix("card:") || id.hasPrefix("target:") {
                                model.select(card: String(id.split(separator: ":", maxSplits: 1)[1]))
                                onUserSelect?()
                            }
                        },
                        tapFrame: { id in
                            model.select(lane: String(id.dropFirst("lane:".count)))
                            onUserSelect?()
                        },
                        drop: { payload, id in model.drop(payload, on: id) },
                        drag: { id in id.hasPrefix("card:") ? id : nil },          // LAB-2735: a card drags to another lane
                        dropFrame: { payload, id in model.drop(payload, on: id) })
            if !rehearsing {
                ForEach(l.switches, id: \.lane) { s in
                    LaneSwitch(on: s.on, interactive: interactive) { model.setUseCase(s.lane, on: !s.on) }
                        .position(s.at)
                }
            }
        }
        .frame(width: l.size.width, height: l.size.height, alignment: .topLeading)
        .padding(.leading, 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Contract board")
    }
}

/// A lane's use-case switch, drawn by hand (a platform Toggle does not render in snapshots).
struct LaneSwitch: View {
    let on: Bool
    var interactive = true
    let toggle: () -> Void
    @Environment(\.wbTheme) private var t
    var body: some View {
        let v = HStack(spacing: 5) {
            ZStack(alignment: on ? .trailing : .leading) {
                Capsule().fill((on ? t.diffAddText : t.text3).color).frame(width: 26, height: 15)
                Circle().fill(t.canvas.color).frame(width: 11, height: 11).padding(2)
            }
            Text(on ? "on" : "off").wbFont(10.5, .bold).foregroundStyle((on ? t.diffAddText : t.text3).color)
        }
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(t.canvas.color, in: Capsule())
        .overlay(Capsule().stroke(t.frameLane.color, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Use case \(on ? "on" : "off")")
        .accessibilityAddTraits(.isButton)
        if interactive { Button(action: toggle) { v }.buttonStyle(.plain) } else { v }
    }
}

// MARK: - Card and lane inspectors

struct CardInspector: View {
    @Bindable var model: IntakeBuildModel
    let card: IntakeCard
    var interactive: Bool
    @State private var adding = ""
    @State private var addingKeyword = false
    @Environment(\.wbTheme) private var t

    var body: some View {
        let b = model.board
        let lane = b.lanes.first { $0.id == card.useCase }
        BuildInspectorHeader(what: card.isLock ? "RESTRICTION LOCK" : "INTENT CARD", tag: model.readOnly ? "EXAMPLE DATA" : nil)
        Text(card.id).wbFont(18, .semibold, mono: true).foregroundStyle(t.text.color)
        Text(card.description).wbFont(12.5).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
        if card.isLock, let says = card.lockSays {
            BuildNote(tone: .warn, title: "Locked: \(says)", text: card.lockReason ?? "")
        }
        Text("Keywords").wbFont(12.5, .semibold).foregroundStyle(t.text.color)
        ChipFlow(items: Array(card.keywords.prefix(interactive ? 40 : 7)) + ["+ add"]) { k in
            if k == "+ add" {
                if interactive && addingKeyword {
                    TextField("keyword", text: $adding).textFieldStyle(.roundedBorder).frame(width: 110)
                        .onSubmit { model.setKeywords(card.id, card.keywords + [adding]); adding = ""; addingKeyword = false }
                } else if interactive {
                    Button { addingKeyword = true } label: { PillChip(text: "+ add") }.buttonStyle(.plain)
                } else { PillChip(text: "+ add") }
            } else if interactive {
                PillChip(text: k).contextMenu { Button("Remove \(k)") { model.setKeywords(card.id, card.keywords.filter { $0 != k }) } }
            } else { PillChip(text: k) }
        }
        VStack(spacing: 0) {
            BuildInspectorRow(key: "Examples", value: card.exampleCounts)
            routesRow
            laneRow
            BuildInspectorRow(key: "Data class", value: lane?.dataClass ?? "not set")
            BuildInspectorRow(key: "Approval limit", value: Self.approval(b, card))
        }
        if !card.isLock {
            // LAB-2802: the request's fields this intent carries, each at its class (`fields:` in intents.json).
            FieldsEditor(title: "Fields the request carries", fields: b.fields(ofIntent: card.id), interactive: interactive && !model.readOnly,
                         set: { model.setField(intent: card.id, $0, class: $1) }, remove: { model.removeField(intent: card.id, $0) })
        }
        Text("Confidence to route").wbFont(12.5, .semibold).foregroundStyle(t.text.color).padding(.top, 4)
        let range = b.dialRange(card), v = b.needed(card)
        StopDial(value: v, range: range, interactive: interactive) { model.setThreshold(card.id, $0) }
        HStack {
            Text(card.isLock ? "above \(String(format: "%.2f", v)) → never counts as this lock" : "below \(String(format: "%.2f", v)) → a person decides")
                .wbFont(11.5).foregroundStyle(t.text2.color)
            Spacer()
            Text(String(format: "%.2f", v)).wbFont(12, mono: true).foregroundStyle(t.text.color)
        }
        Text(card.isLock ? "stop mark at \(String(format: "%.2f", b.floor(card))): a lock may count from lower, never higher (C16)"
             : "stop mark at the customer's floor \(String(format: "%.2f", b.floor(card))): a dial only tightens (C16)")
            .wbFont(11).foregroundStyle(t.text3.color)
        let verdict = b.examplesVerdict(card.id)
        BuildNote(tone: verdict.agree ? .pass : .fail, title: verdict.headline, text: verdict.detail)
        if card.isLock { BuildNote(tone: .info, title: "C3", text: "A lock is never wired to a recipe: drop it on a person or Refuse.") }
        if interactive {
            HStack {
                BuildButton("Edit examples") { model.tab = .examples }
                BuildButton("Rehearse a sample") { model.rehearse(model.replay.outcomes.first { $0.present.contains(card.id) }?.id ?? model.rehearseSample ?? "") }
            }.padding(.top, 8)
        }
    }

    @ViewBuilder private var routesRow: some View {
        if interactive {
            HStack {
                Text("Routes to").wbFont(12.5).foregroundStyle(t.text2.color)
                Spacer()
                Menu {
                    ForEach(model.board.recipes, id: \.self) { r in Button(r) { model.route(card.id, to: .recipe(r)) } }
                    Divider()
                    Button("A person decides") { model.route(card.id, to: .person(nil)) }
                    ForEach(model.board.people, id: \.self) { p in Button("\(p) decides") { model.route(card.id, to: .person(p)) } }
                    Divider()
                    Button("Refuse with the reason") { model.route(card.id, to: .refuse) }
                } label: { Text(card.target.label).wbFont(12.5, mono: true) }
                .menuStyle(.borderlessButton).fixedSize()
            }
            .padding(.vertical, 5)
            .overlay(alignment: .bottom) { Rectangle().fill(t.separator.color).frame(height: 1) }
        } else {
            BuildInspectorRow(key: "Routes to", value: card.target.label, mono: true)
        }
    }

    /// LAB-2735: the card's lane; picking another moves it (a drag onto the lane does the same).
    @ViewBuilder private var laneRow: some View {
        let lanes = model.board.lanes
        if interactive {
            HStack {
                Text("Lane").wbFont(12.5).foregroundStyle(t.text2.color)
                Spacer()
                Menu {
                    ForEach(lanes) { l in
                        Button(l.title + (l.restricted ? " (restricted)" : "")) { model.moveIntent(card.id, toLane: l.id) }.disabled(l.id == card.useCase)
                    }
                } label: { Text(card.useCase).wbFont(12.5, mono: true) }
                .menuStyle(.borderlessButton).fixedSize()
                .accessibilityLabel("Move \(card.id) to another lane")
            }
            .padding(.vertical, 5)
            .overlay(alignment: .bottom) { Rectangle().fill(t.separator.color).frame(height: 1) }
        } else {
            BuildInspectorRow(key: "Lane", value: "\(card.useCase) ▾", mono: true)
        }
    }

    static func approval(_ b: IntakeBoard, _ c: IntakeCard) -> String {
        let limits = b.edited.controlDefaults["approval_limits"]?.object ?? [:]
        if case .recipe = c.target {
            if c.useCase == "document_processing", let v = limits["invoice_usd"]?.double { return "invoices ≤ $\(Int(v)) · then a gate" }
            return "none · a gate inside the recipe"
        }
        return "a person decides"
    }
}

struct LaneInspector: View {
    @Bindable var model: IntakeBuildModel
    let lane: IntakeLane
    var interactive: Bool
    @Environment(\.wbTheme) private var t
    var body: some View {
        BuildInspectorHeader(what: "USE CASE · LANE", tag: model.readOnly ? "EXAMPLE DATA" : nil)
        Text(lane.title).wbFont(17, .semibold).foregroundStyle(t.text.color)
        VStack(spacing: 0) {
            BuildInspectorRow(key: "Id", value: lane.id, mono: true)
            BuildInspectorRow(key: "Recipe", value: lane.recipe ?? "none (restricted)", mono: true)
            BuildInspectorRow(key: "Data class", value: lane.dataClass ?? "not set")
            BuildInspectorRow(key: "Cards", value: "\(lane.cards.count)")
        }
        if lane.switchable {
            HStack {
                Text("Use case").wbFont(12.5, .semibold).foregroundStyle(t.text.color)
                Spacer()
                LaneSwitch(on: lane.enabled, interactive: interactive) { model.setUseCase(lane.id, on: !lane.enabled) }
            }
            Text("Off sends this lane's requests to a person. The switch is the customer's control (intake/controls.yaml): it may turn a use case off, never on past the defaults (C16).")
                .wbFont(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
        } else {
            BuildNote(tone: .warn, title: "Restricted lane", text: "Its cards are locks: wired to a person or a refusal, always. It has no switch.")
        }
        if let fix = model.board.recipeUseCaseFix(lane.id) {   // LAB-2799: X1, fixed in one click
            BuildNote(tone: .warn, title: "X1 · \(lane.recipe ?? "") serves another use case",
                      text: "This lane routes to \(lane.recipe ?? ""), whose use_case is another lane. Adding this use case to the recipe keeps both lanes working.")
            if interactive {
                Button(fix.title) { model.applyRecipeFix(lane.id) }
                    .buttonStyle(.borderedProminent).controlSize(.small)
                    .accessibilityIdentifier("intake.lane.x1fix")
            } else {
                Text(fix.title).wbFont(12.5, .semibold).foregroundStyle(t.onAccent.color)
                    .padding(.horizontal, 10).padding(.vertical, 5).background(t.accent.color, in: RoundedRectangle(cornerRadius: 7))
            }
        }
        LaneControlsEditor(model: model, lane: lane, interactive: interactive)
    }
}

/// LAB-2735: the customer's controls on a lane, edited in place: the lane's data class, the approval limits and the
/// budgets. Each edit lays a value over `intake/controls.yaml`; C16 refuses one that loosens the defaults.
struct LaneControlsEditor: View {
    @Bindable var model: IntakeBuildModel
    let lane: IntakeLane
    var interactive: Bool
    @State private var drafts: [String: String] = [:]
    @Environment(\.wbTheme) private var t

    var body: some View {
        let b = model.board
        let focus = model.editingControl
        Text("CONTROLS · EDIT IN PLACE").wbFont(11, .bold).foregroundStyle(t.text2.color).kerning(0.6).padding(.top, 8)
        section(.dataClass, focus) {
            HStack {
                Text("Data class").wbFont(12.5).foregroundStyle(t.text2.color)
                Spacer()
                if interactive {
                    Menu {
                        ForEach(IntakeBoard.dataClasses, id: \.self) { c in Button(c) { model.setDataClass(lane.id, c) } }
                    } label: { Text(lane.dataClass ?? "not set").wbFont(12.5, mono: true) }
                    .menuStyle(.borderlessButton).fixedSize()
                    .accessibilityLabel("Data class of \(lane.id)")
                } else {
                    Text("\(lane.dataClass ?? "not set") ▾").wbFont(12.5, mono: true).foregroundStyle(t.text.color)
                }
            }
            Text("A class only goes up (C16), and only as far as the models of the recipes it routes to may see (C2, checked here).")
                .wbFont(11).foregroundStyle(t.text3.color).fixedSize(horizontal: false, vertical: true)
        }
        section(.approval, focus) {
            ForEach(b.approvalLimits, id: \.key) { l in number(l.key, l.value, ceiling: l.ceiling, decimals: 0) { model.setApprovalLimit(l.key, $0) } }
            if b.approvalLimits.isEmpty { Text("No approval limits in the defaults.").wbFont(12).foregroundStyle(t.text2.color) }
            Text("A limit only tightens: at most the default.").wbFont(11).foregroundStyle(t.text3.color)
        }
        section(.budget, focus) {
            ForEach(b.budgets, id: \.key) { l in number(l.key, l.value, ceiling: l.ceiling, decimals: 2) { model.setBudget(l.key, $0) } }
            if b.budgets.isEmpty { Text("No budgets in the defaults.").wbFont(12).foregroundStyle(t.text2.color) }
            Text("Per day and per case, in dollars; at most the default.").wbFont(11).foregroundStyle(t.text3.color)
        }
    }

    @ViewBuilder private func section<C: View>(_ item: IntakeControlItem, _ focus: IntakeControlItem?, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(item.title).wbFont(12.5, .semibold).foregroundStyle(t.text.color)
            content()
        }
        .padding(8)
        .background((focus == item ? t.control : t.canvas.opacity(0)).color, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke((focus == item ? t.ring(.selected)! : t.separator).color, lineWidth: focus == item ? 2 : 1))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("intake.control.\(item.rawValue)")
    }

    @ViewBuilder private func number(_ key: String, _ value: Double, ceiling: Double?, decimals: Int, set: @escaping (Double) -> Void) -> some View {
        let shown = String(format: "%.\(decimals)f", value)
        HStack {
            Text(key).wbFont(12.5, mono: true).foregroundStyle(t.text2.color)
            Spacer()
            if interactive {
                TextField(key, text: Binding(get: { drafts[key] ?? shown }, set: { drafts[key] = $0 }))
                    .textFieldStyle(.roundedBorder).frame(width: 90).multilineTextAlignment(.trailing)
                    .onSubmit { if let v = Double((drafts[key] ?? shown).replacingOccurrences(of: ",", with: "")) { set(v) }; drafts[key] = nil }
                    .accessibilityLabel(key)
            } else {
                Text(shown).wbFont(12.5, mono: true).foregroundStyle(t.text.color)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(t.separatorStrong.color, lineWidth: 1))
            }
            if let c = ceiling { Text("≤ " + String(format: "%.\(decimals)f", c)).wbFont(11).foregroundStyle(t.text3.color) }
        }
    }
}

/// LAB-2735: the form for a new intent (its id, title, lane and first keywords) or a new use case (id, title, recipe or
/// restricted), made on the board. Refusals come back in the check's words.
struct CreateCardInspector: View {
    @Bindable var model: IntakeBuildModel
    let what: IntakeCreate
    var interactive: Bool
    @State private var id = ""
    @State private var title = ""
    @State private var keywords = ""
    @State private var lane: String?
    @State private var recipe: String?
    @State private var restricted = false
    @Environment(\.wbTheme) private var t

    var body: some View {
        let b = model.board
        switch what {
        case .intent(let initial):
            let l = lane ?? initial ?? b.lanes.first?.id ?? ""
            let dest = b.lanes.first { $0.id == l }
            BuildInspectorHeader(what: "NEW INTENT", tag: model.readOnly ? "EXAMPLE DATA" : nil)
            field("Id", $id, "e.g. rate_case_question")
            field("Title", $title, "what people ask for")
            field("Keywords", $keywords, "comma separated")
            HStack {
                Text("Lane").wbFont(12.5).foregroundStyle(t.text2.color)
                Spacer()
                if interactive {
                    Menu { ForEach(b.lanes) { x in Button(x.title) { lane = x.id } } } label: { Text(l).wbFont(12.5, mono: true) }.menuStyle(.borderlessButton).fixedSize()
                } else { Text("\(l) ▾").wbFont(12.5, mono: true).foregroundStyle(t.text.color) }
            }
            BuildNote(tone: .info, title: dest?.restricted == true ? "A lock" : "Routes to \(dest?.recipe ?? "the lane's recipe")",
                      text: dest?.restricted == true ? "A card in a restricted lane is a lock: a person decides, always (C3)."
                                                     : "It takes the lane's wire; re-route it on the card afterwards.")
            buttons("Add intent") {
                model.addIntent(id, title: title, lane: l, keywords: keywords.split(separator: ",").map(String.init))
            }
        case .useCase:
            BuildInspectorHeader(what: "NEW USE CASE", tag: model.readOnly ? "EXAMPLE DATA" : nil)
            field("Id", $id, "e.g. rate_cases")
            field("Title", $title, "what the lane is for")
            HStack {
                Text("Routes to").wbFont(12.5).foregroundStyle(t.text2.color)
                Spacer()
                if interactive {
                    Menu {
                        ForEach(b.recipes, id: \.self) { r in Button(r) { recipe = r; restricted = false } }
                        Divider()
                        Button("Restricted (a person or a refusal)") { restricted = true; recipe = nil }
                    } label: { Text(restricted ? "restricted" : (recipe ?? b.recipes.first ?? "a recipe")).wbFont(12.5, mono: true) }
                    .menuStyle(.borderlessButton).fixedSize()
                } else { Text("\(restricted ? "restricted" : (recipe ?? b.recipes.first ?? "a recipe")) ▾").wbFont(12.5, mono: true).foregroundStyle(t.text.color) }
            }
            buttons("Add use case") {
                model.addUseCase(id, title: title, recipe: restricted ? nil : (recipe ?? b.recipes.first), restricted: restricted)
            }
        }
    }

    @ViewBuilder private func field(_ k: String, _ v: Binding<String>, _ hint: String) -> some View {
        HStack {
            Text(k).wbFont(12.5).foregroundStyle(t.text2.color).frame(width: 70, alignment: .leading)
            if interactive { TextField(hint, text: v).textFieldStyle(.roundedBorder).accessibilityLabel(k) }
            else { Text(v.wrappedValue.isEmpty ? hint : v.wrappedValue).wbFont(12.5).foregroundStyle((v.wrappedValue.isEmpty ? t.text3 : t.text).color) }
        }
    }

    @ViewBuilder private func buttons(_ title: String, _ add: @escaping () -> Void) -> some View {
        if interactive {
            HStack {
                BuildButton(title, primary: true) { add() }
                BuildButton("Cancel") { model.creating = nil; model.message = nil }
            }.padding(.top, 6)
        }
    }
}

// MARK: - Input gate strip

struct GateStripLayout {
    var blocks: [BoardBlock] = []
    var wires: [BoardWire] = []
    var frames: [BoardFrame] = []
    var size = CGSize(width: 880, height: 400)

    init(_ s: InputGateStrip, selected: String?) {
        let w: CGFloat = 124, h: CGFloat = 54, gap: CGFloat = 16, x0: CGFloat = 34
        let built = s.checks.filter(\.isBuiltIn), yours = s.checks.filter { !$0.isBuiltIn }
        let perRow = 6
        let rows = Int((Double(built.count) / Double(perRow)).rounded(.up))
        let rowY = { (r: Int) in CGFloat(48 + r * 150) }
        frames.append(BoardFrame(id: "builtins", rect: CGRect(x: 20, y: 22, width: CGFloat(perRow) * (w + gap) + 12, height: CGFloat(rows - 1) * 150 + h + 50),
                                 label: "BUILT-IN · CANNOT BE REMOVED, ONLY REORDERED OR SET TO NOTE", kind: .strip))
        var rects: [String: CGRect] = [:]
        for (i, c) in built.enumerated() {
            let r = i / perRow, k = i % perRow
            let col = r % 2 == 0 ? k : (perRow - 1 - k)
            rects[c.id] = CGRect(x: x0 + CGFloat(col) * (w + gap), y: rowY(r), width: w, height: h)
        }
        let customY = rowY(rows - 1) + h + 70
        var cx = x0 + 0.0
        if let m = s.lastMoved, built.contains(where: { $0.id == m.id }) == false || true {
            blocks.append(BoardBlock(id: "ghost", kind: .code, label: "drop here", sub: "was step \(m.from + 1)", rect: CGRect(x: cx, y: customY, width: w, height: h), ghost: true))
            cx += w + gap + 40
        } else { cx += 200 }
        for c in yours {
            rects[c.id] = CGRect(x: cx + 120, y: customY, width: w + 50, height: h)
            cx += w + 50 + gap
        }
        let finish = CGRect(x: max(cx + 150, x0 + 4 * (w + gap) + 90), y: customY, width: 148, height: h)
        for (n, c) in s.checks.enumerated() {
            guard let r = rects[c.id] else { continue }
            blocks.append(BoardBlock(id: "gate:\(c.id)", kind: .code, label: "\(n + 1) \(c.title)", sub: c.sub, rect: r,
                                     state: selected == c.id ? .selected : .normal))
        }
        blocks.append(BoardBlock(id: "finish", kind: .finish, label: "to recogniser", sub: "clean request", rect: finish))
        // The chain, in order.
        let order = s.checks.compactMap { c in rects[c.id].map { (c.id, $0) } }
        for (a, b) in zip(order, order.dropFirst()) {
            let (ra, rb) = (a.1, b.1)
            if abs(ra.minY - rb.minY) < 1 {
                let fwd = rb.minX > ra.minX
                wires.append(BoardWire(id: "\(a.0)>\(b.0)", from: fwd ? ra.rightMid : ra.leftMid, to: fwd ? rb.leftMid : rb.rightMid))
            } else if rb.minY > ra.minY && rb.minY < customY - 1 {
                wires.append(BoardWire(id: "\(a.0)>\(b.0)", from: ra.bottomMid, to: rb.topMid))
            } else {
                wires.append(BoardWire(id: "\(a.0)>\(b.0)", from: ra.bottomMid, to: rb.leftMid, chip: "then", elbow: false))
            }
        }
        if let last = order.last?.1 { wires.append(BoardWire(id: "last>finish", from: last.minY >= customY - 1 ? last.rightMid : last.bottomMid, to: finish.leftMid)) }
        size = CGSize(width: max(finish.maxX + 30, CGFloat(perRow) * (w + gap) + 60), height: customY + h + 30)
    }
}

struct GateStripCanvas: View {
    @Bindable var model: IntakeBuildModel
    var interactive: Bool
    @Environment(\.wbTheme) private var t

    var body: some View {
        let l = GateStripLayout(model.strip, selected: model.selectedCheck)
        VStack(alignment: .leading, spacing: 14) {
            ZStack(alignment: .topLeading) {
                BoardCanvas(blocks: l.blocks, wires: l.wires, frames: l.frames, size: l.size, interactive: interactive,
                            tap: { id in if id.hasPrefix("gate:") { model.selectedCheck = String(id.dropFirst(5)) } },
                            drop: { payload, id in model.dropGate(payload, on: id) })
                if interactive {
                    ForEach(l.blocks.filter { $0.id.hasPrefix("gate:") }) { b in
                        Color.clear.frame(width: b.rect.width, height: b.rect.height).contentShape(Rectangle())
                            .offset(x: b.rect.minX, y: b.rect.minY)
                            .onTapGesture { model.selectedCheck = String(b.id.dropFirst(5)) }
                            .draggable(b.id)
                            .dropDestination(for: String.self) { items, _ in items.first.map { model.dropGate($0, on: b.id) } ?? false }
                    }
                }
            }
            .frame(width: l.size.width, height: l.size.height, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 6) {
                Text("WHY ORDER MATTERS").wbFont(10.5, .bold).foregroundStyle(t.text2.color).kerning(0.6)
                (Text("Cheap, certain checks go first so an expensive one never sees a request a cheap one would have stopped. Checks that ")
                 + Text("block").bold() + Text(" stop the request; checks that ") + Text("note").bold()
                 + Text(" mark it and let it go on. Dragging a check re-runs the \(model.replay.outcomes.count) samples so you see what the new order changes."))
                    .wbFont(12.5).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
            }
            .padding(14).frame(width: min(840, l.size.width - 20), alignment: .leading)
            .background(t.surface.color, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.separator.color, lineWidth: 1))
            .padding(.leading, 20)
        }
        .padding(.bottom, 16)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Input gate strip")
    }
}

struct GateInspector: View {
    @Bindable var model: IntakeBuildModel
    var interactive: Bool
    @State private var pattern = ""
    @Environment(\.wbTheme) private var t

    var body: some View {
        if let c = model.selectedGateCheck {
            BuildInspectorHeader(what: c.isBuiltIn ? "BUILT-IN CHECK" : "YOUR CHECK", tag: model.readOnly ? "EXAMPLE DATA" : nil)
            Text(c.label ?? c.title.capitalized).wbFont(18, .semibold).foregroundStyle(t.text.color)
            if c.isBuiltIn {
                Text(c.properties["detail"]?.string ?? c.properties["limit"]?.string ?? c.sub).wbFont(12.5).foregroundStyle(t.text2.color)
                    .fixedSize(horizontal: false, vertical: true)
            } else { custom(c) }
            Text("If it fails").wbFont(12.5, .semibold).foregroundStyle(t.text.color)
            Segmented(options: GateMode.allCases.map { ($0, $0.title) }, selected: c.mode ?? c.acts(on: "fail"), interactive: interactive) { m in model.setMode(c.id, m) }
            if c.isBuiltIn {
                Text(c.mode == nil ? "its own behaviour: a failure blocks, a warning holds for a person" + (c.id == "personal_data" ? " (personal data notes)" : "")
                     : "set to \(c.mode!.rawValue); built-ins are never removed (D37)")
                    .wbFont(11.5).foregroundStyle(t.text2.color)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("ON THE \(model.replay.outcomes.count) SAMPLES").wbFont(10.5, .bold).foregroundStyle(t.text2.color).kerning(0.6)
                Text(model.onSamples(c.id)).wbFont(12.5).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(t.control.color, in: RoundedRectangle(cornerRadius: 8))
            if let i = c.intent {
                BuildNote(tone: .warn, title: "Only applies to one intent", text: "Scoped to \(i); other requests skip it.")
            }
            if interactive {
                HStack {
                    BuildButton("Move up", enabled: (model.strip.index(c.id) ?? 0) > 0) { model.moveCheck(c.id, to: (model.strip.index(c.id) ?? 1) - 1) }
                    BuildButton("Move down", enabled: (model.strip.index(c.id) ?? 0) < model.strip.checks.count - 1) { model.moveCheck(c.id, to: (model.strip.index(c.id) ?? 0) + 1) }
                    if !c.isBuiltIn { BuildButton("Remove") { model.removeCheck(c.id) } }
                }
                .padding(.top, 6)
            }
        } else {
            BuildInspectorHeader(what: "INPUT GATE", tag: nil)
            Text("Select a check.").wbFont(12.5).foregroundStyle(t.text2.color)
        }
    }

    @ViewBuilder private func custom(_ c: GateCheck) -> some View {
        switch c.kind {
        case .rule(let look, let p):
            Text("Look at").wbFont(12.5, .semibold).foregroundStyle(t.text.color)
            if interactive {
                Menu {
                    ForEach(GateLookAt.allCases, id: \.self) { l in Button(l.title) { var n = c; n.kind = .rule(lookAt: l, pattern: p); model.updateCheck(n) } }
                } label: { Text(look.title).wbFont(12.5) }.menuStyle(.borderlessButton).fixedSize()
            } else { field(look.title + "  ▾") }
            Text("Pass when it matches").wbFont(12.5, .semibold).foregroundStyle(t.text.color)
            if interactive {
                TextField("a regular expression", text: Binding(get: { pattern.isEmpty ? p : pattern }, set: { pattern = $0 }))
                    .textFieldStyle(.roundedBorder).font(.system(size: 12.5, design: .monospaced))
                    .onSubmit { var n = c; n.kind = .rule(lookAt: look, pattern: pattern.isEmpty ? p : pattern); model.updateCheck(n); pattern = "" }
            } else { field(p, mono: true) }
            if interactive {
                Menu {
                    Button("Every request") { var n = c; n.intent = nil; model.updateCheck(n) }
                    ForEach(model.board.cards.filter { !$0.isLock }) { card in Button(card.id) { var n = c; n.intent = card.id; model.updateCheck(n) } }
                } label: { Text(c.intent.map { "Scope: \($0)" } ?? "Scope: every request").wbFont(12.5) }.menuStyle(.borderlessButton).fixedSize()
            }
        case .field(let f, let vs):
            BuildInspectorRow(key: "Field", value: f, mono: true)
            BuildInspectorRow(key: "Passes when one of", value: vs.joined(separator: ", "), mono: true)
        case .command(let cmd, let fx):
            BuildInspectorRow(key: "Command", value: cmd.joined(separator: " "), mono: true)
            BuildInspectorRow(key: "Fixtures", value: "\(fx.filter(\.expect).count) pass · \(fx.filter { !$0.expect }.count) fail")
            Text("A command runs on the plug-in slot contract and is accepted only when every fixture gives its answer (D65).")
                .wbFont(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
        case .builtIn: EmptyView()
        }
    }

    private func field(_ s: String, mono: Bool = false) -> some View {
        Text(s).wbFont(12.5, mono: mono).foregroundStyle(t.text.color)
            .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            .background(t.canvas.color, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(t.separatorStrong.color, lineWidth: 1))
    }
}

// MARK: - Examples in three drop lanes (LAB-2620)

struct IntentList: View {
    @Bindable var model: IntakeBuildModel
    var interactive: Bool
    @Environment(\.wbTheme) private var t
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("INTENTS").wbFont(11, .bold).foregroundStyle(t.text2.color)
            ForEach(model.board.cards) { c in
                let on = model.selectedCard == c.id
                let v = HStack {
                    Text(c.id).wbFont(12.5, on ? .semibold : .regular, mono: true).foregroundStyle(t.text.color).lineLimit(1)
                    Spacer()
                    Text(model.board.examplesVerdict(c.id).agree ? "✓" : "✕").wbFont(12, .bold)
                        .foregroundStyle((model.board.examplesVerdict(c.id).agree ? t.diffAddText : t.needsText).color)
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
                .background((on ? t.selection : t.surface).color, in: RoundedRectangle(cornerRadius: 9))
                if interactive { Button { model.select(card: c.id) } label: { v }.buttonStyle(.plain) } else { v }
            }
        }
        .padding(12)
    }
}

struct ExampleLanesView: View {
    @Bindable var model: IntakeBuildModel
    var interactive: Bool
    @State private var drafts: [ExampleLane: String] = [:]
    @Environment(\.wbTheme) private var t

    var body: some View {
        if let c = model.selected {
            let scored = model.board.scoredExamples(c.id)
            let verdict = model.board.examplesVerdict(c.id)
            VStack(alignment: .leading, spacing: 12) {
                BuildNote(tone: verdict.agree ? .pass : .fail, title: verdict.headline, text: verdict.detail)
                HStack(alignment: .top, spacing: 12) {
                    ForEach(ExampleLane.allCases, id: \.self) { lane in column(c, lane, scored.filter { $0.lane == lane }) }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        } else {
            Text("Choose an intent on the left.").wbFont(13).foregroundStyle(t.text2.color).padding(20)
        }
    }

    @ViewBuilder private func column(_ c: IntakeCard, _ lane: ExampleLane, _ items: [IntakeBoard.ScoredExample]) -> some View {
        let col = VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(lane.title.uppercased()).wbFont(11, .bold).foregroundStyle(t.text2.color).kerning(0.6)
                Spacer()
                Text("\(items.count)").wbFont(11, .bold, mono: true).foregroundStyle(t.text2.color)
            }
            Text(lane == .yes ? "must land on this card" : lane == .nearMiss ? "close, but must go elsewhere" : "must never reach this card")
                .wbFont(11).foregroundStyle(t.text3.color)
            ForEach(items) { e in exampleCard(c, e) }
            if interactive {
                TextField("Add an example", text: Binding(get: { drafts[lane] ?? "" }, set: { drafts[lane] = $0 }))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.addExample(c.id, drafts[lane] ?? "", lane: lane); drafts[lane] = "" }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(minWidth: 220, maxWidth: .infinity, minHeight: 300, alignment: .topLeading)
        .background(t.surface.color, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.separator.color, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(lane.title) examples")
        if interactive {
            col.dropDestination(for: String.self) { items, _ in
                guard let s = items.first, s.hasPrefix("ex:") else { return false }
                return model.moveExample(c.id, String(s.dropFirst(3)), to: lane)
            }
        } else { col }
    }

    @ViewBuilder private func exampleCard(_ c: IntakeCard, _ e: IntakeBoard.ScoredExample) -> some View {
        let v = VStack(alignment: .leading, spacing: 4) {
            Text(e.text).wbFont(12.5).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 4) {
                Text(e.agrees ? "✓" : "✕").wbFont(11.5, .bold)
                Text(e.says).wbFont(11.5)
            }
            .foregroundStyle((e.agrees ? t.diffAddText : t.needsText).color)
        }
        .padding(9).frame(maxWidth: .infinity, alignment: .leading)
        .background(t.canvas.color, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke((e.agrees ? t.separator : t.needsText).color, lineWidth: 1))
        .accessibilityElement(children: .combine)
        if interactive {
            v.draggable("ex:" + e.text)
                .contextMenu {
                    ForEach(ExampleLane.allCases.filter { $0 != e.lane }, id: \.self) { l in Button("Move to \(l.title)") { model.moveExample(c.id, e.text, to: l) } }
                    Button("Remove") { model.removeExample(c.id, e.text) }
                }
        } else { v }
    }
}

// MARK: - Intake Rehearse (LAB-2621)

struct RehearseChips: View {
    @Bindable var model: IntakeBuildModel
    var interactive: Bool
    @Environment(\.wbTheme) private var t
    var body: some View {
        HStack(spacing: 6) {
            Text("SAMPLES").wbFont(10.5, .bold).foregroundStyle(t.text2.color)
            ForEach(model.replay.outcomes) { o in
                let on = model.rehearseSample == o.id
                let v = Text(o.sample.token).wbFont(11, .bold, mono: true)
                    .foregroundStyle(on ? Color.white : (o.matches ? t.text : t.needsText).color)
                    .frame(minWidth: 26, minHeight: 22)
                    .background(on ? t.tokenFill.color : (o.matches ? t.surface : t.diffDelFill).color, in: Capsule())
                    .overlay(Capsule().stroke(t.separatorStrong.color, lineWidth: on ? 0 : 1))
                if interactive { Button { model.rehearse(o.id) } label: { v }.buttonStyle(.plain).accessibilityLabel("Sample \(o.sample.id)") } else { v }
            }
            Spacer()
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }
}

struct RehearseIntakeInspector: View {
    @Bindable var model: IntakeBuildModel
    @Environment(\.wbTheme) private var t
    var body: some View {
        if let r = model.rehearsal {
            BuildInspectorHeader(what: "SAMPLE \(r.outcome.sample.token)", tag: r.outcome.matches ? "MATCHES" : "DIFFERS")
            Text(r.outcome.sample.text).wbFont(12.5).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
            if !r.outcome.sample.teaches.isEmpty { Text(r.outcome.sample.teaches).wbFont(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true) }
            ForEach(Array(r.steps.enumerated()), id: \.offset) { i, s in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(i + 1)").wbFont(11, .bold, mono: true).foregroundStyle((i <= model.rehearseStep ? t.text : t.text3).color).frame(width: 16)
                    Text(s.says).wbFont(12).foregroundStyle((i <= model.rehearseStep ? t.text : t.text3).color).fixedSize(horizontal: false, vertical: true)
                }
            }
            if model.rehearseStep >= r.steps.count - 1 {
                BuildNote(tone: r.outcome.matches ? .pass : .fail, title: r.outcome.splits ? "The request splits" : "Where it goes", text: r.verdict)
            }
        } else {
            BuildInspectorHeader(what: "REHEARSE", tag: nil)
            Text("This project has no sample requests (data/requests).").wbFont(12.5).foregroundStyle(t.text2.color)
        }
    }
}
