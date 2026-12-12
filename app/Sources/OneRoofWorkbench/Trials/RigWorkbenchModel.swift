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

    // MARK: Zoom and scroll (LAB-2758)

    /// nil = fit the whole rig in the view (the default); otherwise a fixed scale and the canvas scrolls.
    public var zoom: Double?
    public static let zoomSteps: [Double] = [0.25, 0.33, 0.5, 0.67, 0.8, 1.0, 1.25, 1.5, 2.0]

    /// The scale the canvas draws at, given the scale that fits.
    public func scale(fit: Double) -> Double { zoom ?? fit }
    public func zoomIn(from fit: Double) { let z = scale(fit: fit); zoom = Self.zoomSteps.first { $0 > z + 0.001 } ?? Self.zoomSteps.last }
    public func zoomOut(from fit: Double) { let z = scale(fit: fit); zoom = Self.zoomSteps.last { $0 < z - 0.001 } ?? Self.zoomSteps.first }
    public func zoomToFit() { zoom = nil }
    public func actualSize() { zoom = 1.0 }
    public func setZoom(_ value: Double) {
        let lo = Self.zoomSteps.first ?? 0.25, hi = Self.zoomSteps.last ?? 2.0
        zoom = min(hi, max(lo, value))
    }
    public func zoom(by factor: Double, from fit: Double) {
        let lo = Self.zoomSteps.first ?? 0.25, hi = Self.zoomSteps.last ?? 2.0
        zoom = min(hi, max(lo, scale(fit: fit) * factor))
    }
    /// "Fit" or "125 %".
    public func zoomLabel(fit: Double) -> String { zoom == nil ? "Fit · \(Int((fit * 100).rounded())) %" : "\(Int((zoom! * 100).rounded())) %" }

    // MARK: Wires by click (LAB-2758)

    /// A block's rectangle on the canvas (`origin` shifts the layout so nothing sits at a negative position).
    public func rect(_ id: String, origin: CGPoint) -> CGRect {
        guard let b = board else { return .zero }
        let p = position(id), s = b.size(of: id)
        return CGRect(x: p.x + origin.x, y: p.y + origin.y, width: s.width, height: s.height)
    }

    /// The two ends of a wire: the facing edges of its blocks.
    public static func ends(_ a: CGRect, _ b: CGRect) -> (CGPoint, CGPoint, vertical: Bool) {
        if b.minX > a.maxX + 12 { return (CGPoint(x: a.maxX, y: a.midY), CGPoint(x: b.minX, y: b.midY), false) }
        if a.minX > b.maxX + 12 { return (CGPoint(x: a.minX, y: a.midY), CGPoint(x: b.maxX, y: b.midY), false) }
        if b.minY > a.maxY { return (CGPoint(x: a.midX, y: a.maxY), CGPoint(x: b.midX, y: b.minY), true) }
        return (CGPoint(x: a.midX, y: a.minY), CGPoint(x: b.midX, y: b.maxY), true)
    }

    /// Points along a wire's curve (the same cubic the canvas draws).
    public static func samples(_ p: CGPoint, _ q: CGPoint, vertical: Bool, n: Int = 24) -> [CGPoint] {
        let c1: CGPoint, c2: CGPoint
        if vertical { let dy = (q.y - p.y) / 2; c1 = CGPoint(x: p.x, y: p.y + dy); c2 = CGPoint(x: q.x, y: q.y - dy) }
        else { let dx = (q.x - p.x) / 2; c1 = CGPoint(x: p.x + dx, y: p.y); c2 = CGPoint(x: q.x - dx, y: q.y) }
        return (0...n).map { i in
            let t = Double(i) / Double(n), u = 1 - t
            let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
            return CGPoint(x: a * p.x + b * c1.x + c * c2.x + d * q.x, y: a * p.y + b * c1.y + c * c2.y + d * q.y)
        }
    }

    /// The wire whose curve passes within `tolerance` points of `point` (canvas coordinates, unscaled), nearest first;
    /// nil when none does. Every wire can be clicked, with or without a label chip.
    public func wire(at point: CGPoint, origin: CGPoint, tolerance: Double = 6) -> String? {
        guard let b = board else { return nil }
        var best: (String, Double)?
        for w in b.wires {
            let (p, q, v) = Self.ends(rect(w.from, origin: origin), rect(w.to, origin: origin))
            let pts = Self.samples(p, q, vertical: v)
            var d = Double.infinity
            for (a, c) in zip(pts, pts.dropFirst()) { d = min(d, Self.distance(point, a, c)) }
            if d <= tolerance, best == nil || d < best!.1 { best = (w.id, d) }
        }
        return best?.0
    }

    static func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> Double {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        let t = len2 == 0 ? 0 : max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
        let x = a.x + t * dx - p.x, y = a.y + t * dy - p.y
        return (x * x + y * y).squareRoot()
    }

    /// A click on the canvas background: the wire under it (selected, or deselected when it was), else nothing.
    public func click(at point: CGPoint, origin: CGPoint) {
        if let w = wire(at: point, origin: origin) { select(.wire(w)) } else { selection = .none }
    }

    /// The block under a point (canvas coordinates), topmost (attachments first).
    public func block(at point: CGPoint, origin: CGPoint) -> String? {
        guard let b = board else { return nil }
        return b.blocks.reversed().first { rect($0.id, origin: origin).contains(point) }?.id
    }

    /// The origin the canvas uses: the layout shifted so every lane and block sits at a positive position.
    public var origin: CGPoint {
        guard let b = board else { return CGPoint(x: 28, y: 28) }
        let lanes = b.laneRects(layout)
        let minX = min(lanes.map(\.rect.x).min() ?? 0, b.blocks.map { position($0.id).x }.min() ?? 0)
        let minY = min(lanes.map(\.rect.y).min() ?? 0, b.blocks.map { position($0.id).y }.min() ?? 0)
        return CGPoint(x: 28 - minX, y: 28 - minY)
    }

    // MARK: Drops from the palette (LAB-2758)

    /// A palette item dropped on the canvas at `point` (canvas coordinates): writes the rig or a scenario, then reloads.
    @discardableResult
    public func drop(_ title: String, at point: CGPoint?, onto target: String? = nil) -> Bool {
        guard let item = RigDropItem.from(title) else {
            message = "\(title) is part of the system: it comes from the project's files (Pull in from the project), not from a drop"
            return false
        }
        guard let board else { return false }
        let onto = target ?? point.flatMap { block(at: $0, origin: origin) }
        do {
            let r = try RigDrops.drop(item, onto: onto, board: board, projectRoot: projectRoot)
            message = r.message
            if !r.files.isEmpty { project = nil; reload() }
            if let onto, self.board?.block(onto) != nil { selection = .block(onto) }
            return !r.files.isEmpty
        } catch {
            message = "Not added: " + ((error as? LocalizedError)?.errorDescription ?? "\(error)")
            return false
        }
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
