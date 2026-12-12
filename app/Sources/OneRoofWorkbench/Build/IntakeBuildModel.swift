import SwiftUI
import Observation
import OneRoofCore

// LAB-2523 · LAB-2618 – LAB-2621 · V2 F5 · Intake Build's state: the contract board and the input gate strip of the
// open project, the replay of its samples after every change (the run bar's sentence), the selection, refusals in the
// check's words, undo, Intake Rehearse's cursor, and save. Pure state over OneRoofCore; the views only call these.

/// LAB-2735: the three control palette items, each edited in place in the lane's inspector.
public enum IntakeControlItem: String, CaseIterable, Sendable {
    case approval, budget, dataClass = "class"
    public init?(payload: String) {
        guard payload.hasPrefix("control.") else { return nil }
        self.init(rawValue: String(payload.dropFirst(8)))
    }
    public var title: String { switch self { case .approval: return "Approval limit"; case .budget: return "Budget"; case .dataClass: return "Data class" } }
}

/// LAB-2735: what the inspector's "new" form makes.
public enum IntakeCreate: Equatable, Sendable {
    /// A new intent card in a lane.
    case intent(lane: String?)
    case useCase
}

public enum IntakeBuildTab: String, CaseIterable, Sendable {
    case board, gate, examples, rehearse
    public var title: String {
        switch self { case .board: return "Contract board"; case .gate: return "Input gate"; case .examples: return "Examples"; case .rehearse: return "Rehearse" }
    }
}

@Observable
public final class IntakeBuildModel {
    public private(set) var board: IntakeBoard
    public private(set) var strip: InputGateStrip
    /// The strip as last saved (the run bar says "Order changed" while it differs).
    public private(set) var savedStrip: InputGateStrip
    public private(set) var replay: IntakeReplayResult
    /// The replay before the last gate change ("re-ran 12 samples: same outcomes, 3 ms less per request").
    public private(set) var gateRerun: String?
    /// LAB-3131 · Live WorkbenchCanvas model for Contract board & Rehearse (Figma marquee select, multi-block group drag, draggable section & outer frames).
    public private(set) var workbench: WorkbenchModel

    public static let lockReason = "Use the palette and inspector to edit the intake contract; drag blocks, selections or frames freely to arrange."

    public var tab: IntakeBuildTab = .board
    public var selectedCard: String?
    public var selectedLane: String?
    public var selectedCheck: String?
    /// The last refusal or note, under the board.
    public var message: String?
    public var messageIsRefusal = false
    public var savedTo: String?
    /// Trials T3e: Save draft / Save as live with the hold (the app sets it for a system project; nil keeps Save).
    public var saveAsLive: SaveAsLiveModel?

    // Intake Rehearse
    public var rehearseSample: String?
    public var rehearseStep = 0

    /// One board undo step: the board as it was, and (LAB-2802) a file the step wrote at once (the X1 fix edits the
    /// recipe file, not the staged intake files) with its bytes before, put back by the undo.
    struct BoardStep {
        var board: IntakeBoard
        var file: (rel: String, bytes: Data)? = nil
    }
    @ObservationIgnored var boardUndo: [BoardStep] = []
    @ObservationIgnored var stripUndo: [InputGateStrip] = []
    @ObservationIgnored let runner: GateCommandRunner

    public var systemName: String { board.project.name }
    public var readOnly: Bool { board.project.readOnly }

    public init(board: IntakeBoard, runner: GateCommandRunner = .shared) {
        self.board = board
        self.runner = runner
        let s = InputGateStrip(json: board.project.inputGate)
        let r = IntakeReplay.run(board.edited, strip: s, runner: runner)
        strip = s; savedStrip = s
        replay = r
        selectedCard = board.cards.first { !$0.isLock }?.id
        selectedCheck = s.checks.first { !$0.isBuiltIn }?.id ?? s.checks.first?.id
        rehearseSample = r.outcomes.first { $0.splits }?.id ?? r.outcomes.first?.id
        workbench = WorkbenchModel(graph: Graph(), title: "intake/contract", kindTag: "CONTRACT", version: board.summaryLine, savedTo: "", palette: [])
        rebuildWorkbench(keeping: nil)
    }

    public convenience init(project root: String, readOnly: Bool = false) throws {
        self.init(board: try IntakeBoard.load(root, readOnly: readOnly))
    }

    public var isDirty: Bool { !board.dirty.isEmpty || strip != savedStrip }
    public var gateChanged: Bool { strip != savedStrip }

    func rerun() {
        replay = IntakeReplay.run(board.edited, strip: strip, runner: runner)
        rebuildWorkbench(keeping: workbench)
    }

    // MARK: WorkbenchCanvas projection (LAB-3131)

    /// Rebuilds the shared `WorkbenchModel` from `board` + `strip`, preserving user layout & view transform.
    public func rebuildWorkbench(keeping old: WorkbenchModel?) {
        let (g, initialLayout, states) = Self.makeContractGraph(board: board, strip: strip)
        var layout = initialLayout
        if let old, !old.graph.blocks.isEmpty {
            let pruned = old.layout.pruned(to: g)
            for (k, v) in pruned.positions { layout.positions[k] = v }
        }
        let wb = WorkbenchModel(graph: g, layout: layout, title: "intake/contract", kindTag: "CONTRACT",
                                version: board.summaryLine, savedTo: "", palette: [])
        wb.checks = []
        wb.editor.structureLock = Self.lockReason
        wb.states = states
        let root = board.project.root
        wb.legendProvider = { CapabilityOverlay.coverage(project: root) }
        if let old, !old.graph.blocks.isEmpty {
            wb.viewport = old.viewport; wb.zoom = old.zoom; wb.pan = old.pan
            wb.showsCapabilities = old.showsCapabilities
            wb.capabilityLegend = old.capabilityLegend
            if case .block(let b) = old.selection, g.block(b) != nil { wb.selection = .block(b) }
            if case .blocks(let bs) = old.selection { wb.selection = .of(bs.filter { g.block($0) != nil }) }
            if case .frame(let f) = old.selection, g.frame(f) != nil { wb.selection = .frame(f) }
        } else {
            wb.fit()
        }
        wb.onBlocksDropped = { [weak self, weak wb] dropped in
            guard let self, let wb, dropped.count == 1, let (bid, pt) = dropped.first, bid.hasPrefix("card:") else { return false }
            let cardId = String(bid.dropFirst(5))
            let currentLane = self.board.card(cardId)?.useCase
            let cp = CanvasPoint(pt.x + 80, pt.y + 28)
            for f in wb.graph.frames where f.id.hasPrefix("lane:") {
                let laneId = String(f.id.dropFirst(5))
                if laneId != currentLane, let r = wb.scene.frames[f.id], r.contains(cp) {
                    return self.drop("card:\(cardId)", on: "lane:\(laneId)")
                }
            }
            return false
        }
        workbench = wb
        applyRehearsalOverlay()
    }

    /// Applies (or clears) rehearsal highlighting + token pills on `workbench` when on the Rehearse tab.
    public func applyRehearsalOverlay() {
        guard tab == .rehearse else {
            let (_, _, baseStates) = Self.makeContractGraph(board: board, strip: strip)
            workbench.states = baseStates
            workbench.tokens = [:]
            return
        }
        let marks = rehearsalMarks()
        let token = replay.outcomes.first { $0.id == rehearseSample }?.sample.token
        var st: [BlockID: BlockState] = [:]
        var toks: [BlockID: String] = [:]
        for b in workbench.graph.blocks {
            if marks.current == b.id {
                st[b.id] = .selected
                if let token { toks[b.id] = token }
            } else if marks.lit.contains(b.id) {
                st[b.id] = .lit
            } else {
                st[b.id] = .dim
            }
        }
        workbench.states = st
        workbench.tokens = toks
    }

    private static func makeContractGraph(board b: IntakeBoard, strip: InputGateStrip) -> (Graph, GraphLayout, [BlockID: BlockState]) {
        var blocks: [Block] = []
        var wires: [GraphWire] = []
        var frames: [GraphFrame] = []
        var positions: [BlockID: GraphPoint] = [:]
        var states: [BlockID: BlockState] = [:]

        let lanes = b.lanes
        let laneX: Double = 560, targetX: Double = 810, rowH: Double = 84
        var y: Double = 40
        var laneRows: [(IntakeLane, Double, [BlockID])] = []
        for l in lanes {
            let startY = y
            var members: [BlockID] = []
            for (idx, cid) in l.cards.enumerated() {
                guard let c = b.card(cid) else { continue }
                let cy = startY + Double(idx) * rowH
                let cardId = "card:\(c.id)", targetId = "target:\(c.id)"
                let ex = c.examples[.yes]?.count ?? 0
                let cardBlock = Block(
                    id: cardId,
                    kind: c.isLock ? .gate : .lm,
                    typeRef: TypeRef(c.isLock ? .gate : .role, c.id, inputs: ["in"], outputs: ["out"],
                                     inputDecls: ["in": PortDecl(.any)], outputDecls: ["out": PortDecl(.any)]),
                    label: c.id,
                    sub: c.isLock ? "locked · never routes" : "\(ex) example\(ex == 1 ? "" : "s")"
                )
                let (tKind, tLabel, tSub): (BlockKind, String, String) = {
                    switch c.target {
                    case .recipe(let rr): return (.data, rr.isEmpty ? "no recipe" : rr, "recipe")
                    case .person(let who): return (.person, who ?? "a person", "decides")
                    case .refuse: return (.code, "refuse", "with the reason")
                    }
                }()
                let targetBlock = Block(
                    id: targetId,
                    kind: tKind,
                    typeRef: TypeRef(tKind == .data ? .data : tKind == .person ? .gate : .role, targetId, inputs: ["in"],
                                     inputDecls: ["in": PortDecl(.any)]),
                    label: tLabel,
                    sub: tSub
                )
                blocks.append(cardBlock)
                blocks.append(targetBlock)
                positions[cardId] = GraphPoint(x: laneX, y: cy)
                positions[targetId] = GraphPoint(x: targetX, y: cy)
                members.append(cardId); members.append(targetId)
                if !l.enabled {
                    states[cardId] = .dim
                    states[targetId] = .dim
                }
                let need = b.needed(c)
                let chip = c.isLock ? "always" : (l.enabled ? "≥ " + String(format: "%.2f", need) : "off")
                var cw = GraphWire(id: "w.\(cardId).\(targetId)", from: PortRef(cardId, "out"), to: PortRef(targetId, "in"))
                cw.properties["chip"] = .string(chip)
                if !l.enabled { cw.properties["ghost"] = true }
                wires.append(cw)
                wires.append(GraphWire(id: "w.rec.\(cardId)", from: PortRef("recogniser", "out"), to: PortRef(cardId, "in")))
            }
            let h = Double(max(1, l.cards.count)) * rowH
            laneRows.append((l, startY, members))
            y += h + 36
        }

        let mid = max(80, min(y / 2 - 40, 240))
        let mocked = b.edited.agents.contains { $0["type"]?.string == "intent-recogniser" && $0["emulator"]?["mock"] != nil }
        let recSub: String = {
            if let a = b.edited.agents.first(where: { $0["type"]?.string == "intent-recogniser" }) {
                return "rules + " + (a["model"]?.string ?? "a small model")
            }
            return "keyword and pattern rules"
        }()

        let leadBlocks: [Block] = [
            Block(id: "request", kind: .data, typeRef: TypeRef(.data, "request", outputs: ["out"], outputDecls: ["out": PortDecl(.any)]),
                  label: "request", sub: "email · upload · webhook"),
            Block(id: "gate", kind: .code, typeRef: TypeRef(.role, "input-gate", inputs: ["in"], outputs: ["clean", "blocked"],
                  inputDecls: ["in": PortDecl(.any)], outputDecls: ["clean": PortDecl(.any), "blocked": PortDecl(.any)]),
                  label: "input gate", sub: "\(strip.checks.count) checks"),
            Block(id: "recogniser", kind: .small, typeRef: TypeRef(.role, "intent-recogniser", inputs: ["in"], outputs: ["out"], agent: "intent-recogniser",
                  inputDecls: ["in": PortDecl(.any)], outputDecls: ["out": PortDecl(.any)]),
                  label: "intent recogniser", sub: recSub, tag: mocked ? .mock : nil),
            Block(id: "refuse", kind: .code, typeRef: TypeRef(.role, "refuse", inputs: ["in"], inputDecls: ["in": PortDecl(.any)]),
                  label: "refuse", sub: "with the reason"),
        ]
        blocks = leadBlocks + blocks
        positions["request"] = GraphPoint(x: 20, y: mid)
        positions["gate"] = GraphPoint(x: 200, y: mid)
        positions["recogniser"] = GraphPoint(x: 380, y: mid)
        positions["refuse"] = GraphPoint(x: 380, y: mid + 150)

        var wGateRec = GraphWire(id: "w.gate.rec", from: PortRef("gate", "clean"), to: PortRef("recogniser", "in"))
        wGateRec.properties["chip"] = "clean"
        var wGateRef = GraphWire(id: "w.gate.ref", from: PortRef("gate", "blocked"), to: PortRef("refuse", "in"))
        wGateRef.properties["chip"] = "blocked"
        wires = [
            GraphWire(id: "w.req.gate", from: PortRef("request", "out"), to: PortRef("gate", "in")),
            wGateRec,
            wGateRef,
        ] + wires

        for (l, _, members) in laneRows where !members.isEmpty {
            let title = l.title.replacingOccurrences(of: "Restricted: ", with: "")
            let label = (l.restricted ? "RESTRICTED · " : "") + title.uppercased()
            frames.append(GraphFrame(id: "lane:\(l.id)", kind: .lane, members: members, properties: ["title": .string(label)]))
        }
        if !blocks.isEmpty {
            frames.append(GraphFrame(id: "budget", kind: .budget, members: blocks.map(\.id), properties: ["title": "INTAKE · CONTRACT"]))
        }

        let g = Graph(blocks: blocks, wires: wires, frames: frames, settings: ["intake": "contract"])
        let l = GraphLayout(positions: positions)
        return (g, l, states)
    }

    /// Run a board edit; a refusal becomes the message and changes nothing.
    @discardableResult
    func perform(_ what: String, _ f: (inout IntakeBoard) throws -> Void) -> Bool {
        var b = board
        do {
            try f(&b)
            boardUndo.append(BoardStep(board: board)); if boardUndo.count > 50 { boardUndo.removeFirst() }
            board = b
            message = what; messageIsRefusal = false
            rerun()
            return true
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            messageIsRefusal = true
            return false
        }
    }

    func performStrip(_ what: String, _ f: (inout InputGateStrip) throws -> Void) -> Bool {
        var s = strip
        do {
            try f(&s)
            stripUndo.append(strip); if stripUndo.count > 50 { stripUndo.removeFirst() }
            let before = replay
            strip = s
            rerun()
            gateRerun = "\(what) · " + replay.rerunLine(from: before)
            message = nil; messageIsRefusal = false
            return true
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            messageIsRefusal = true
            return false
        }
    }

    // MARK: Board actions

    public var selected: IntakeCard? { selectedCard.flatMap { board.card($0) } }

    /// LAB-2739 · Trials' "Open in Intake": open at the block a failure replay stood on. The input gate opens the Input
    /// gate tab; the recogniser and the intent steps open the Contract board at the intent (`intent`); the decision, the
    /// allow-list, a refusal or a person open the board at the case's lane (`useCase`). Unknown ids leave the board as is.
    /// Returns what it selected, for the message.
    @discardableResult
    public func focus(step: String, intent: String? = nil, useCase: String? = nil) -> String? {
        switch step {
        case "intake.input_gate":
            tab = .gate
            return "the input gate"
        case "intake.intent_scoring", "intake.classify", "intake.refinement", "intake.schema":
            tab = .board
            if let i = intent, board.card(i) != nil { select(card: i); return "intent \(i)" }
            if let u = useCase, board.lanes.contains(where: { $0.id == u }) { select(lane: u); return "use case \(u)" }
            return nil
        default:
            tab = .board
            if let u = useCase, board.lanes.contains(where: { $0.id == u }) { select(lane: u); return "use case \(u)" }
            if let i = intent, board.card(i) != nil { select(card: i); return "intent \(i)" }
            return nil
        }
    }

    public func select(card id: String) { selectedCard = id; selectedLane = nil; creating = nil; editingControl = nil }
    public func select(lane id: String) { selectedLane = id; selectedCard = nil; creating = nil }

    @discardableResult public func route(_ id: String, to t: IntakeTarget) -> Bool { perform("\(id) → \(t.label)") { try $0.route(id, to: t) } }
    @discardableResult public func setThreshold(_ id: String, _ v: Double) -> Bool { perform("\(id) routes from \(String(format: "%.2f", v))") { try $0.setThreshold(id, v) } }
    @discardableResult public func setUseCase(_ id: String, on: Bool) -> Bool { perform("\(id) switched \(on ? "on" : "off")") { try $0.setUseCase(id, on: on) } }
    @discardableResult public func moveExample(_ id: String, _ text: String, to lane: ExampleLane) -> Bool {
        perform("moved to \(lane.title.lowercased()): re-scored") { try $0.moveExample(id, text, to: lane) }
    }
    @discardableResult public func addExample(_ id: String, _ text: String, lane: ExampleLane) -> Bool { perform("added to \(lane.title.lowercased())") { try $0.addExample(id, text, lane: lane) } }
    @discardableResult public func removeExample(_ id: String, _ text: String) -> Bool { perform("example removed") { try $0.removeExample(id, text) } }
    @discardableResult public func setKeywords(_ id: String, _ ks: [String]) -> Bool { perform("keywords changed") { try $0.setKeywords(id, ks) } }

    // LAB-2735: lanes, new cards and the controls, edited on the board.
    @discardableResult public func moveIntent(_ id: String, toLane lane: String) -> Bool {
        let ok = perform("\(id) moved to \(lane)") { try $0.moveIntent(id, toLane: lane) }
        if ok { select(card: id) }
        return ok
    }
    @discardableResult public func addIntent(_ id: String, title: String = "", lane: String, keywords: [String] = []) -> Bool {
        let slug = IntakeBoard.slugId(id)
        let ok = perform("intent \(slug) added to \(lane)") { try $0.addIntent(id: id, title: title, lane: lane, keywords: keywords) }
        if ok { select(card: slug) }
        return ok
    }
    @discardableResult public func addUseCase(_ id: String, title: String = "", recipe: String?, restricted: Bool) -> Bool {
        let slug = IntakeBoard.slugId(id)
        let ok = perform("use case \(slug) added") { try $0.addUseCase(id: id, title: title, recipe: recipe, restricted: restricted) }
        if ok { select(lane: slug) }
        return ok
    }
    @discardableResult public func setApprovalLimit(_ key: String, _ v: Double) -> Bool { perform("\(key) ≤ \(Int(v))") { try $0.setApprovalLimit(key, v) } }
    @discardableResult public func setBudget(_ key: String, _ v: Double) -> Bool { perform("\(key) \(String(format: "%.2f", v))") { try $0.setBudget(key, v) } }
    /// LAB-2799: the X1 one-click fix for a lane (see `IntakeBoard.recipeUseCaseFix`), applied to the recipe file now.
    @discardableResult public func applyRecipeFix(_ lane: String) -> Bool {
        guard let fix = board.recipeUseCaseFix(lane) else { return false }
        if readOnly { message = "The example is read-only: copy it to a project of your own to change its recipes"; messageIsRefusal = true; return false }
        do {
            // LAB-2802: undoable. The recipe's bytes before are kept with the step, so ⌘Z puts the file back.
            guard case .file(let e) = fix.action, let before = FileManager.default.contents(atPath: (board.project.root as NSString).appendingPathComponent(e.file)) else {
                throw ProjectFixes.FixError.notAFileFix
            }
            try ProjectFixes.apply(fix, project: board.project.root)
            boardUndo.append(BoardStep(board: board, file: (e.file, before))); if boardUndo.count > 50 { boardUndo.removeFirst() }
            message = fix.title.replacingOccurrences(of: "Add ", with: "Added ") + " (the recipe file is written now; Undo puts it back)"; messageIsRefusal = false
            return true
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"; messageIsRefusal = true
            return false
        }
    }
        @discardableResult public func setDataClass(_ useCase: String, _ c: String) -> Bool { perform("\(useCase) carries \(c) data") { try $0.setDataClass(useCase: useCase, c) } }

    /// The control a palette item opened in the lane's inspector, edited in place there (LAB-2735).
    public var editingControl: IntakeControlItem?
    /// LAB-2735: a new intent or use case being made on the board (the inspector shows its form).
    public var creating: IntakeCreate?

    /// A palette card dropped on a card: lock it to a person, hand it to a person, or refuse it. LAB-2735: a card
    /// dragged onto another lane (its frame or one of its cards) moves there; a control opens in that lane's inspector.
    @discardableResult public func drop(_ payload: String, on target: String) -> Bool {
        if payload.hasPrefix("card:") {
            let id = String(payload.dropFirst(5))
            let lane: String? = target.hasPrefix("lane:") ? String(target.dropFirst(5))
                : board.card(String(target.split(separator: ":", maxSplits: 1).last ?? ""))?.useCase
            guard let lane, lane != board.card(id)?.useCase else { return false }
            return moveIntent(id, toLane: lane)
        }
        if let c = IntakeControlItem(payload: payload) {
            let lane = target.hasPrefix("lane:") ? String(target.dropFirst(5)) : board.card(String(target.split(separator: ":", maxSplits: 1).last ?? ""))?.useCase
            if let lane { select(lane: lane) }
            editingControl = c
            return true
        }
        guard target.hasPrefix("card:") || target.hasPrefix("target:") else { return false }
        let id = String(target.split(separator: ":", maxSplits: 1).last ?? "")
        switch payload {
        case "intake.lock", "intake.person": return route(id, to: .person(nil))
        case "intake.refuse": return route(id, to: .refuse)
        default: return false
        }
    }

    // MARK: Gate actions

    public var selectedGateCheck: GateCheck? { selectedCheck.flatMap { id in strip.checks.first { $0.id == id } } }

    @discardableResult public func moveCheck(_ id: String, to index: Int) -> Bool {
        let from = strip.index(id) ?? 0
        return performStrip("\(id) moved from step \(from + 1) to \(index + 1)") { $0.move(id, to: index) }
    }
    @discardableResult public func setMode(_ id: String, _ m: GateMode?) -> Bool { performStrip("\(id) set to \(m?.rawValue ?? "its own behaviour")") { $0.setMode(id, m) } }
    @discardableResult public func removeCheck(_ id: String) -> Bool { performStrip("\(id) removed") { try $0.remove(id) } }
    @discardableResult public func addCheck(_ c: GateCheck) -> Bool {
        let ok = performStrip("\(c.title) added") { try $0.add(c, runner: runner) }
        if ok { selectedCheck = c.id }
        return ok
    }
    @discardableResult public func updateCheck(_ c: GateCheck) -> Bool { performStrip("\(c.title) changed") { try $0.update(c, runner: runner) } }

    /// The palette's "Custom check": a draft rule you then write.
    @discardableResult public func addDraftCheck() -> Bool {
        var n = 1
        while strip.index("your_check_\(n)") != nil { n += 1 }
        return addCheck(GateCheck(id: "your_check_\(n)", kind: .rule(lookAt: .textAndFirstPage, pattern: #"\S"#), mode: .note, properties: [:], label: "Your check \(n)"))
    }

    /// A gate block dropped on another: the dragged check takes the target's place.
    @discardableResult public func dropGate(_ payload: String, on target: String) -> Bool {
        if payload == "intake.custom" { return addDraftCheck() }
        guard payload.hasPrefix("gate:"), let to = strip.index(String(target.dropFirst("gate:".count))) else { return false }
        return moveCheck(String(payload.dropFirst("gate:".count)), to: to)
    }

    /// What one check found across the samples ("11 pass · 1 noted (r09 …)").
    public func onSamples(_ id: String) -> String {
        var hits: [(String, GateMode, String)] = []
        for o in replay.outcomes {
            if let f = strip.findings(o.safety).first(where: { $0.check == id }) { hits.append((o.sample.id, f.acts, f.detail)) }
            else if let c = o.safety["checks"]?.array.first(where: { $0["name"]?.string == id && $0["status"]?.string != "pass" }) {
                let st = c["status"]?.string ?? ""
                hits.append((o.sample.id, st == "fail" ? .block : st == "warn" ? .hold : .note, c["detail"]?.string ?? ""))
            }
        }
        let n = replay.outcomes.count
        if hits.isEmpty { return "\(n) pass" }
        let byMode = Dictionary(grouping: hits, by: \.1)
        let parts = [GateMode.block, .hold, .note].compactMap { m -> String? in
            guard let hs = byMode[m] else { return nil }
            let verb = m == .block ? "blocked" : m == .hold ? "held" : "noted"
            return "\(hs.count) \(verb) (" + hs.prefix(2).map { "sample \($0.0.filter(\.isNumber))" }.joined(separator: ", ") + ")"
        }
        return "\(n - hits.count) pass · " + parts.joined(separator: " · ")
    }

    // MARK: Undo and save

    public var canUndo: Bool { !boardUndo.isEmpty || !stripUndo.isEmpty }

    public func undo() {
        if tab == .gate, let s = stripUndo.popLast() { strip = s; gateRerun = nil; rerun(); return }
        if let b = boardUndo.popLast() {
            if let f = b.file {
                do { try f.bytes.write(to: URL(fileURLWithPath: board.project.root).appendingPathComponent(f.rel), options: .atomic) } catch {
                    boardUndo.append(b)
                    message = "could not undo: \((error as? LocalizedError)?.errorDescription ?? "\(error)")"; messageIsRefusal = true; return
                }
                message = "undone: \(f.rel) is as it was"
            } else { message = "undone" }
            board = b.board; rerun(); messageIsRefusal = false; return
        }
        if let s = stripUndo.popLast() { strip = s; gateRerun = nil; rerun() }
    }

    /// Trials T3e: the bytes Save would write (the touched intake files and the gate file), nothing written.
    public func pendingChanges() throws -> [String: Data?] {
        var out = try board.pendingChanges()
        if strip != savedStrip, let t = try ProjectEdits.text(project: board.project.root, rel: InputGateStrip.file, value: strip.json) {
            out[InputGateStrip.file] = Data(t.utf8)
        }
        return out
    }

    /// Gives Intake Save draft and Save as live, held by the project's must-pass trial sets.
    @discardableResult
    public func attachSaveAsLive(base: String = RunStore.defaultBase) -> SaveAsLiveModel? {
        guard !readOnly else { return nil }
        let h = SaveAsLiveModel(place: "Intake", projectRoot: board.project.root, base: base)
        h.changes = { [weak self] in try self?.pendingChanges() ?? [:] }
        h.writeLive = { [weak self] in
            guard let self else { return }
            if !self.save() { throw ProjectEdits.SaveError.unreadable(self.message ?? "the intake files") }
        }
        saveAsLive = h
        return h
    }

    /// The run bar's Save and ⌘S: Save as live through the hold when there is one.
    public func saveFromRunBar() { if let h = saveAsLive { h.saveAsLive() } else { save() } }

    /// LAB-2763 · Trials T3c: drafts saved earlier (`.oneroof/drafts/intake/…` and the gate file) opened as unsaved edits,
    /// one undo step, the way the Factory offers its draft back. Returns the files it took (none: nothing changes).
    @discardableResult
    public func openSavedDrafts() -> [String] {
        let root = board.project.root
        let folder = (root as NSString).appendingPathComponent(SaveDrafts.folder)
        var rels: [String] = []
        if let en = FileManager.default.enumerator(atPath: (folder as NSString).appendingPathComponent("intake")) {
            for case let r as String in en where !r.hasPrefix(".") { rels.append("intake/" + r) }
        }
        if SaveDrafts.read(InputGateStrip.file, project: root) != nil, !rels.contains(InputGateStrip.file) { rels.append(InputGateStrip.file) }
        var took: [String] = []
        var b = board, st = strip
        for rel in rels.sorted() {
            guard let d = SaveDrafts.read(rel, project: root), let v = try? ImpactSnapshot.parse(d, path: rel) else { continue }
            if rel == InputGateStrip.file {
                let s = InputGateStrip(json: v)
                if s != st { st = s; took.append(rel) }
            } else if b.adoptDraft(rel, v) { took.append(rel) }
        }
        guard !took.isEmpty else { return [] }
        boardUndo.append(BoardStep(board: board)); stripUndo.append(strip)
        board = b; strip = st
        rerun()
        message = "Opened the saved draft of " + took.joined(separator: ", ") + " (not live yet)"; messageIsRefusal = false
        return took
    }

    /// Write the touched intake files and the gate file (order and formatting kept).
    @discardableResult
    public func save() -> Bool {
        do {
            var written = try board.save()
            if strip != savedStrip {
                written += try ProjectEdits.save([InputGateStrip.file: strip.json], project: board.project.root, readOnly: readOnly)
                savedStrip = strip
            }
            savedTo = written.isEmpty ? "nothing to save" : "saved " + written.joined(separator: ", ")
            message = savedTo; messageIsRefusal = false; gateRerun = nil
            boardUndo = []; stripUndo = []
            return true
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"; messageIsRefusal = true
            return false
        }
    }

    // MARK: Intake Rehearse

    public var rehearsal: IntakeRehearsal? {
        guard let id = rehearseSample, let o = replay.outcomes.first(where: { $0.id == id }) else { return nil }
        return IntakeRehearsal(o)
    }

    public func rehearse(_ id: String) { rehearseSample = id; rehearseStep = 0; tab = .rehearse }
    public func step(_ d: Int) {
        guard let r = rehearsal else { return }
        rehearseStep = min(max(0, rehearseStep + d), r.steps.count - 1)
    }
    public func runAll() { rehearseStep = max(0, (rehearsal?.steps.count ?? 1) - 1) }

    /// The board ids the rehearsal has lit up to the cursor, the current one, and the wires lit ("from>to").
    public func rehearsalMarks() -> (lit: Set<String>, current: String?, wires: Set<String>) {
        guard let r = rehearsal else { return ([], nil, []) }
        func bid(_ b: IntakeRehearseStep.Block, from: IntakeRehearseStep.Block?) -> String {
            switch b {
            case .request: return "request"
            case .gate: return "gate"
            case .recogniser: return "recogniser"
            case .card(let c): return "card:\(c)"
            case .target(let t):
                if case .card(let c)? = from { return "target:\(c)" }
                return t.contains("refused") ? "refuse" : (from == .gate ? "gate" : "recogniser")
            }
        }
        var lit = Set<String>(), wires = Set<String>()
        var current: String?
        for (i, s) in r.steps.enumerated() where i <= rehearseStep {
            let to = bid(s.block, from: s.lit?.from)
            lit.insert(to); current = to
            if let l = s.lit { wires.insert(bid(l.from, from: nil) + ">" + to) }
        }
        return (lit, current, wires)
    }
}
