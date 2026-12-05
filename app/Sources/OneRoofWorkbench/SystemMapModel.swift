import SwiftUI
import Observation
import OneRoofCore

// LAB-2629 · V2 F7 · The emulator's system map (design reference V2 § 11.8, D42, D63): the whole system as one graph on
// the shared workbench canvas, its structure locked (`GraphEditor.structureLock`: moving blocks is fine, adding,
// deleting or rewiring is refused with the reason), its settings edited in the endpoint inspector and written to the
// file that owns them (`SystemMap.setZone`, the emulator's `PUT /emulator/slots/<agent>`). Recipes collapse to one
// block; the data-boundary overlay draws every flow out of a restricted zone; "Show case tokens" turns on the In flight
// overlay over the emulator's case store; a double-click opens the owning recipe's workbench beside the map, or hands
// it to the host (`onOpenRecipe`, F3's Factory place) when one is set.

/// What a double-click asks the host to open.
public struct SystemMapOpenRequest: Equatable, Sendable {
    public var recipe: String
    /// The block in the recipe's own ids (nil for a collapsed recipe or its frame).
    public var block: BlockID?
    public var definition: URL?
}

@Observable
public final class SystemMapModel {
    public private(set) var map: SystemMap
    @ObservationIgnored public let engine: EmulatorEngine?
    /// The map's canvas (rebuilt when a recipe collapses or expands).
    public private(set) var workbench: WorkbenchModel
    public private(set) var collapsed: Set<String> = []
    public private(set) var showsBoundary = true
    public private(set) var message: String?
    /// The owning recipe's workbench, open beside the map (D63's split view) when no host takes the double-click.
    public private(set) var split: WorkbenchModel?
    public private(set) var splitRecipe: String?
    /// The host's way to open a recipe in its own place (F3's Factory Build mode). nil: the map opens a split itself.
    @ObservationIgnored public var onOpenRecipe: ((SystemMapOpenRequest) -> Void)?
    /// Each model agent's mode (`mock`, `plug-in · command` …) and the emulator's recordings rows, by agent id.
    public private(set) var modes: [String: String] = [:]
    @ObservationIgnored private var recordingsCache: [String: JSONValue]?
    @ObservationIgnored let theme: ThemeName

    public static let lockReason = "The system map's structure is read-only: double-click a recipe to change it in its own workbench."

    public init(map: SystemMap, engine: EmulatorEngine?, theme: ThemeName = .daylight) {
        self.map = map; self.engine = engine; self.theme = theme
        workbench = WorkbenchModel(graph: Graph(), title: map.projectName, kindTag: "EMULATOR", palette: [])
        rebuild()
    }

    /// The project's map, on its emulator.
    public convenience init(project: SystemProject, engine: EmulatorEngine?) throws {
        self.init(map: try SystemMap.load(project: project), engine: engine)
    }

    // MARK: The canvas

    /// Builds the canvas from the map (keeping the view, the selection and the In flight overlay).
    func rebuild() {
        let old = workbench
        let g = tagged(map.graph(collapsed: collapsed))
        let wb = WorkbenchModel(graph: g, layout: map.layout(collapsed: collapsed, for: g), title: map.projectName, kindTag: "EMULATOR", version: versionLine(g), savedTo: "structure is read-only", palette: [])
        wb.checks = []
        wb.editor.structureLock = Self.lockReason
        wb.viewport = old.viewport
        wb.onOpenBlock = { [weak self] id in self?.open(id) }
        if case .block(let b) = old.selection, g.block(b) != nil { wb.selection = .block(b) }
        wb.boundaryFlows = showsBoundary ? ZoneBoundary.flows(g) : []
        // V2 F9 batch 3 (LAB-2638): the legend shows the whole project's coverage of the 85 (map blocks and project files).
        wb.showsCapabilities = old.showsCapabilities
        wb.capabilityLegend = old.capabilityLegend
        let root = map.projectRoot
        wb.legendProvider = { CapabilityOverlay.coverage(project: root) }   // read when the overlay is first switched on
        let source = old.inFlight?.source, polling = old.inFlight?.isPolling ?? false
        old.stopInFlight()
        workbench = wb
        if wb.graph.blocks.count > 0 { wb.fit() }
        if let source { wb.startInFlight(source: source, systemMap: true, poll: polling).inlineAnswers = false }
    }

    /// Model blocks carry MOCK or PLUG-IN from the emulator's slots.
    func tagged(_ g0: Graph) -> Graph {
        refreshModes()
        var g = g0
        for i in g.blocks.indices where [.small, .lm].contains(g.blocks[i].kind) {
            guard let a = slotKey(g.blocks[i]) else { continue }
            g.blocks[i].tag = (modes[a] ?? "mock") == "mock" ? .mock : .plugIn
        }
        return g
    }

    func refreshModes() {
        guard let e = engine else { return }
        let slots = e.call("GET", "/emulator/status")["slots"]?.object ?? [:]
        var m: [String: String] = [:]
        for (k, v) in slots { m[k] = Slot(json: v).map { $0.kind == .off ? "mock" : "plug-in · \($0.kind.rawValue)" } ?? "mock" }
        modes = m
    }

    func versionLine(_ g: Graph) -> String {
        let models = g.blocks.filter { [.small, .lm].contains($0.kind) }
        let real = models.filter { $0.tag == .plugIn }.count
        return "in-process · \(models.count - real) mock\(models.count - real == 1 ? "" : "s") · \(real) plugged in"
    }

    public func toggleCollapsed(_ recipe: String) {
        if collapsed.contains(recipe) { collapsed.remove(recipe) } else { collapsed.insert(recipe) }
        rebuild()
        workbench.announce("\(recipe) \(collapsed.contains(recipe) ? "collapsed" : "expanded")")
    }
    public func collapseAll() { collapsed = Set(map.recipes.map(\.id)); rebuild() }
    public func expandAll() { collapsed = []; rebuild() }

    public func setShowsBoundary(_ on: Bool) {
        showsBoundary = on
        workbench.boundaryFlows = on ? ZoneBoundary.flows(workbench.graph) : []
    }

    /// "Show case tokens": the In flight overlay over the emulator's case store, every case at its map block.
    public var showsTokens: Bool { workbench.isInFlight }
    @discardableResult
    public func setShowsTokens(_ on: Bool, poll: Bool = true) -> InFlightOverlayModel? {
        guard on else { workbench.stopInFlight(); return nil }
        guard let e = engine else { message = "No emulator is running for \(map.projectName)"; return nil }
        let graphs = Dictionary(map.recipes.map { ($0.id, $0.graph) }, uniquingKeysWith: { a, _ in a })
        let f = workbench.startInFlight(source: RuntimeCaseSource(engine: e, graphs: graphs), systemMap: true, poll: poll)
        f.inlineAnswers = false
        return f
    }

    // MARK: Settings: the slot (mock / real / command)

    public enum SlotChoice: String, CaseIterable, Sendable { case mock = "Mock", real = "Real", command = "Command" }

    /// The emulator slot a model block is played through (its agent id; the intake refinement is `refinement`).
    public func slotKey(_ b: Block) -> String? {
        guard [.small, .lm].contains(b.kind) else { return nil }
        if b.id == "intake.refinement" { return "refinement" }
        return b.typeRef?.agent ?? b.typeRef?.name
    }

    public func choice(for b: Block) -> SlotChoice? {
        guard let k = slotKey(b) else { return nil }
        let m = modes[k] ?? "mock"
        return m == "mock" ? .mock : m.hasSuffix("command") ? .command : .real
    }

    /// The slot as the emulator keeps it (nil: off, answers from recordings).
    public func slot(for b: Block) -> Slot? {
        guard let k = slotKey(b), let e = engine else { return nil }
        return (e.call("GET", "/emulator/status")["slots"]?[k]).flatMap(Slot.init(json:))
    }

    /// Mock = off (recordings); Real = a local model file (`path`); Command = an executable (`command`). Written through
    /// `PUT /emulator/slots/<agent>`, which the emulator keeps in its `state.json`. Refusals (a missing file, a hosted
    /// model on a restricted role) come back as the message.
    @discardableResult
    public func setSlot(_ blockId: BlockID, _ choice: SlotChoice, path: String? = nil, command: [String]? = nil) -> Bool {
        guard let e = engine else { message = "No emulator is running"; return false }
        guard let b = workbench.graph.block(blockId), let key = slotKey(b) else { message = "\(blockId) is real code: it has no slot"; return false }
        let body: JSONValue
        switch choice {
        case .mock: body = .object(["kind": "off"])
        case .real:
            guard let path, !path.isEmpty else { message = "Real needs a local model file (an ONNX or GGUF path) or a command"; return false }
            body = .object(["kind": "local-file", "path": .string(path)])
        case .command:
            guard let command, !command.isEmpty else { message = "Command needs the executable"; return false }
            body = .object(["kind": "command", "command": .array(command.map { .string($0) })])
        }
        let r = e.handle(method: "PUT", path: "/emulator/slots/\(key)", body: body)
        guard (200..<300).contains(r.status) else {
            message = r.json?["detail"]?.string ?? "the emulator refused the slot (\(r.status))"
            return false
        }
        message = nil
        recordingsCache = nil
        rebuild()
        workbench.announce("\(b.label): \(choice.rawValue.lowercased())")
        return true
    }

    /// "All mocks": every model slot off.
    public func allMocks() {
        guard let e = engine else { return }
        for b in workbench.graph.blocks { if let k = slotKey(b), (modes[k] ?? "mock") != "mock" { _ = e.handle(method: "PUT", path: "/emulator/slots/\(k)", body: .object(["kind": "off"])) } }
        rebuild()
    }
    public var isAllMocks: Bool { !modes.values.contains { $0 != "mock" } }

    /// The emulator's recordings row for a block's agent (count, on_missing, recorded_from), read once.
    public func endpoint(for b: Block) -> JSONValue? {
        guard let k = slotKey(b), let e = engine else { return nil }
        if recordingsCache == nil {
            var rows: [String: JSONValue] = [:]
            for r in e.call("GET", "/emulator/recordings")["roles"]?.array ?? [] { if let id = r["role"]?.string { rows[id] = r } }
            recordingsCache = rows
        }
        return recordingsCache?[k]
    }

    /// The conformance fixtures named after a block's agent (`conformance/<agent>.json`), when the project has them.
    public func fixtures(for b: Block) -> Int? {
        guard let a = b.typeRef?.agent else { return nil }
        let url = URL(fileURLWithPath: map.projectRoot).appendingPathComponent("conformance/\(a).json")
        guard let d = try? Data(contentsOf: url), let v = try? JSONValue(data: d) else { return nil }
        return v["cases"]?.array.count ?? v["fixtures"]?.array.count ?? v.array.count
    }

    // MARK: Settings: the data-class zone

    public func zoneClass(_ blockId: BlockID) -> DataClass? { SystemMap.zoneClass(of: blockId, in: workbench.graph) }
    public func zoneFile(_ blockId: BlockID) -> String? {
        map.zoneFile(for: blockId).map { $0.path.replacingOccurrences(of: map.projectRoot + "/", with: "") }
    }

    /// Puts the block in a zone of `dc` (nil: no zone) and writes the owner's layout sidecar.
    @discardableResult
    public func setZone(_ blockId: BlockID, _ dc: DataClass?) -> Bool {
        do { try map.setZone(blockId, dc) } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            return false
        }
        message = nil
        rebuild()
        let n = workbench.boundaryFlows.filter { $0.from == blockId || $0.to == blockId }.count
        workbench.announce("\(blockId): \(dc?.rawValue ?? "no") zone" + (n > 0 ? ". \(n) flow\(n == 1 ? "" : "s") leave it." : ""))
        return true
    }

    // MARK: Double-click: the owning workbench

    /// Opens the recipe that owns `blockId`: the host's place when it set `onOpenRecipe`, else a split view beside the map.
    public func open(_ blockId: BlockID) {
        let (r, local) = SystemMap.split(blockId)
        guard let rid = r, let recipe = map.recipe(rid) else {
            if blockId.hasPrefix("intake.") { message = "Intake is edited in the Intake place (its contract board)." }
            return
        }
        let req = SystemMapOpenRequest(recipe: rid, block: local.hasPrefix("recipe:") ? nil : local, definition: recipe.url)
        if let host = onOpenRecipe { host(req); return }
        do {
            let wb: WorkbenchModel
            if let url = recipe.url { wb = try WorkbenchModel.open(recipe: url) }
            else { wb = WorkbenchModel(graph: recipe.graph, title: rid) }
            if let b = req.block, wb.graph.block(b) != nil { wb.selection = .block(b) }
            split = wb; splitRecipe = rid
            workbench.announce("Opened \(rid) beside the map")
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
        }
    }

    public func closeSplit() { split = nil; splitRecipe = nil }

    // MARK: The run bar

    public var flowsOut: Int { workbench.boundaryFlows.filter { $0.fromClass == .restricted }.count }
    public var runLine: String {
        var parts: [String] = []
        if let f = workbench.inFlight { parts.append("\(f.cases.count) case\(f.cases.count == 1 ? "" : "s") in flight") }
        parts.append(flowsOut == 0 ? "nothing leaves a restricted zone" : "\(flowsOut) flow\(flowsOut == 1 ? "" : "s") leave a restricted zone")
        return parts.joined(separator: " · ")
    }
}
