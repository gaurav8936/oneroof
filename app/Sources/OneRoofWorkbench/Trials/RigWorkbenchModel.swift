import SwiftUI
import Observation
import OneRoofCore

// LAB-2706 · LAB-2707 · LAB-2708 · Trials T2b–T2d · the Rig tab's state (design 08_trials § 5.2, screen 02_rig). One per
// open project, held by the Trials place: the board (`RigBoard`: lanes, blocks, wires, tags from the newest stored run,
// X problems, contracts, invariants), where each block sits (`trials/rig.layout.json`, D67), what is selected, and the
// few writes the tab makes: positions, "Pull in from the project" (`trials/rig.yaml`) and an invariant switched on or
// off. Nothing here runs a scenario.

public enum RigSelection: Equatable, Sendable {
    case none
    case block(String)
    case wire(String)
}

@Observable
public final class RigWorkbenchModel {
    public let projectRoot: String
    public private(set) var board: RigBoard?
    public private(set) var layout = GraphLayout()
    public var selection: RigSelection = .none
    /// Graph | YAML (the YAML side shows `trials/rig.yaml` as written, or as it would be pulled).
    public var showsYAML = false
    public var message: String?
    /// Milliseconds the last build took (project, checks, board).
    public private(set) var buildMs: Double?
    @ObservationIgnored private var project: SystemProject?
    @ObservationIgnored private var run: StoredRun?

    public init(projectRoot: String) { self.projectRoot = projectRoot }

    /// Builds the board from the project's files and the given stored run (the Trials place passes its newest).
    public func load(project p: SystemProject? = nil, run: StoredRun? = nil, map: SystemMap? = nil) {
        let t0 = Date()
        self.run = run
        guard let p = p ?? (try? SystemProject.load(projectRoot)) else {
            message = "No system project at \(projectRoot)"
            board = nil
            return
        }
        project = p
        let ctx = CheckContext.loadWithCrossPlace(project: projectRoot)
        let b = RigBoard.build(project: p, context: ctx, run: run, map: map)
        board = b
        layout = b.layout(saved: RigLayoutFile.read(projectRoot))
        if case .block(let id) = selection, b.block(id) == nil { selection = .none }
        if case .wire(let id) = selection, b.wire(id) == nil { selection = .none }
        buildMs = Date().timeIntervalSince(t0) * 1000
    }

    /// Re-reads the files with the same run (after a write).
    public func reload() { load(run: run) }

    /// A new stored run: tags, contracts and the invariants panel follow it.
    public func useRun(_ r: StoredRun?) { load(project: project, run: r) }

    // MARK: Selection

    public var selectedBlock: RigBlock? { if case .block(let id) = selection { return board?.block(id) }; return nil }
    public var selectedWire: RigWire? { if case .wire(let id) = selection { return board?.wire(id) }; return nil }
    public var contract: RigContract? { selectedWire.flatMap { board?.contracts[$0.id] } }

    public func select(_ s: RigSelection) { selection = selection == s ? .none : s }

    /// The problems a block or wire carries (X1–X12).
    public func problems(block id: String) -> [CanvasProblem] { board?.blockProblems[id] ?? [] }
    public func problems(wire id: String) -> [CanvasProblem] { board?.wireProblems[id] ?? [] }
    public func severity(block id: String) -> CanvasProblem.Severity? { problems(block: id).map(\.severity).min() }
    public func severity(wire id: String) -> CanvasProblem.Severity? { problems(wire: id).map(\.severity).min() }

    // MARK: Positions (D67)

    public func position(_ id: String) -> GraphPoint { layout.positions[id] ?? GraphPoint(x: 0, y: 0) }

    /// Moves a block (and the probes and faults pinned to it) while dragging; `save` writes the sidecar.
    public func move(_ id: String, by dx: Double, _ dy: Double, from start: [String: GraphPoint]) {
        guard let board else { return }
        for m in [id] + board.attachments(to: id).map(\.id) {
            guard let p = start[m] else { continue }
            layout.positions[m] = GraphPoint(x: p.x + dx, y: p.y + dy)
        }
    }

    /// The positions a drag starts from (the block and what is pinned to it).
    public func dragStart(_ id: String) -> [String: GraphPoint] {
        var out: [String: GraphPoint] = [:]
        for m in [id] + (board?.attachments(to: id).map(\.id) ?? []) { out[m] = layout.positions[m] }
        return out
    }

    /// Writes `trials/rig.layout.json`; a read-only project keeps positions for this session only.
    @discardableResult
    public func saveLayout() -> Bool {
        guard let board else { return false }
        if board.readOnly {
            message = "\(board.project) is read-only: positions last until you close it (make a copy to keep them)"
            return false
        }
        do {
            try RigLayoutFile.write(layout, projectRoot: projectRoot)
            message = "Positions saved to \(RigBoard.layoutFile)"
            return true
        } catch {
            message = "Could not write \(RigBoard.layoutFile): \(error.localizedDescription)"
            return false
        }
    }

    /// Tidy layout: every block back where the default puts it (and the sidecar written).
    public func tidy() {
        guard let board else { return }
        layout = board.defaultLayout()
        saveLayout()
    }

    // MARK: Writes to the rig

    /// Pull in from the project: writes `trials/rig.yaml` from the project's files, places at their current versions.
    @discardableResult
    public func pullIn() -> Bool {
        guard let p = project ?? (try? SystemProject.load(projectRoot)) else { return false }
        if board?.readOnly == true || p.readOnly || p.system["read_only"]?.bool == true {
            message = "\(p.name) is read-only: pull in on a copy (roof trials rig --pull --dry-run shows the file)"
            return false
        }
        let text = Rig.pulledText(p)
        do {
            let u = URL(fileURLWithPath: projectRoot).appendingPathComponent(Rig.file)
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: u, atomically: true, encoding: .utf8)
            message = "Pulled \(Rig.file) in from the project"
        } catch {
            message = "Could not write \(Rig.file): \(error.localizedDescription)"
            return false
        }
        project = nil
        reload()
        return true
    }

    /// Switches an invariant on or off in `trials/rig.yaml` (writing the pulled rig first when there is none).
    @discardableResult
    public func setInvariant(_ id: String, on: Bool) -> Bool {
        guard var rig = board?.rig, Rig.invariantIds.contains(id) else { return false }
        if board?.readOnly == true {
            message = "\(board!.project) is read-only: switch invariants on a copy"
            return false
        }
        rig.invariants[id] = on
        do {
            let u = URL(fileURLWithPath: projectRoot).appendingPathComponent(Rig.file)
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try RigCodec.encode(rig).write(to: u, atomically: true, encoding: .utf8)
            message = "\(id) \(on ? "on" : "off") in \(Rig.file)"
        } catch {
            message = "Could not write \(Rig.file): \(error.localizedDescription)"
            return false
        }
        project = nil
        reload()
        return true
    }

    /// The YAML side: the rig file as written, else as it would be pulled.
    public var yaml: String {
        let u = URL(fileURLWithPath: projectRoot).appendingPathComponent(Rig.file)
        if let s = try? String(contentsOf: u, encoding: .utf8) { return s }
        return board.map { RigCodec.encode($0.rig) } ?? ""
    }

    /// The run bar's line: the first problem and what to do, or "no problems".
    public var problemLine: String {
        guard let b = board else { return message ?? "" }
        guard let first = b.problems.sorted(by: { $0.severity < $1.severity }).first else { return "no cross-place problems · X1–\(b.checkIds.last ?? "X11") clean" }
        return "\(first.check): \(first.message)"
    }

    /// The canvas's extent (every block placed, plus a margin).
    public var extent: CGSize {
        guard let b = board else { return CGSize(width: 800, height: 400) }
        var w = 0.0, h = 0.0
        for blk in b.blocks {
            let p = position(blk.id), s = b.size(of: blk.id)
            w = max(w, p.x + s.width); h = max(h, p.y + s.height)
        }
        return CGSize(width: w + 40, height: h + 40)
    }
}
