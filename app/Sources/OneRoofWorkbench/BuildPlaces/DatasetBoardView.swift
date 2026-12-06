import SwiftUI
import Observation
import UniformTypeIdentifiers
import OneRoofCore

// LAB-2650 · V2 F9 batch 1 · The dataset board (Emulator › Build › Dataset; V1 screen 07-3 "The dataset"): every file
// the emulator reads is a data block in the zone of its data class. Drop files from Finder onto a zone to add samples
// (copied in, never moved; the manifest entry written for you), drag a block to another zone to change its class, and
// the manifest check stays green. The reference refuses every change with the reason.

@Observable
public final class DatasetBoardModel {
    public private(set) var board: DatasetBoard
    public private(set) var workbench: WorkbenchModel
    public var message: String?
    public var showsFile = false
    /// The manifest check after the last change (`ProjectManifest.check`).
    public private(set) var check: SystemProjectChecks.ManifestReport
    /// The zone a palette "Add from Finder…" or a drop with no zone under it goes to.
    public var dropZone: DataClassZone = .synthetic
    /// The app opens an NSOpenPanel for "Add from Finder…" (the workbench module stays free of AppKit panels).
    @ObservationIgnored public var chooseFiles: (() -> [URL])?
    /// Called after the dataset changed (the emulator reloads its project).
    @ObservationIgnored public var onChanged: (() -> Void)?

    public init(board: DatasetBoard) {
        self.board = board
        check = ProjectManifest.check(board.project)
        workbench = WorkbenchModel(graph: Graph(), title: "", palette: [])
        rebuild()
    }

    public convenience init(project: String, readOnly: Bool? = nil) { self.init(board: DatasetBoard.load(project: project, readOnly: readOnly)) }

    func rebuild(relayout: Bool = false) {
        let fresh = workbench.graph.blocks.isEmpty
        let old = fresh ? nil : workbench
        let wb = WorkbenchModel(graph: board.graph(), layout: board.layout(), title: ProjectManifest.file, kindTag: "DATASET",
                                version: "\(board.files.count) files · \(DatasetBoard.size(board.totalBytes)) · \(board.readOnly ? "read-only" : "yours")", savedTo: "", palette: [])
        wb.checks = []
        wb.editor.structureLock = "The board is the manifest: drop a file from Finder to add a sample, drag a file to another zone to change its class."
        if let old {
            wb.viewport = old.viewport; wb.zoom = old.zoom; wb.pan = old.pan
            if case .block(let b) = old.selection, wb.graph.block(b) != nil { wb.selection = .block(b) }
        }
        var st: [BlockID: BlockState] = [:]
        for z in DataClassZone.allCases where board.refusal(zone: z) != nil && !board.readOnly { st["empty:\(z.rawValue)"] = .dim }
        for p in check.problems { st["file:\(p.file)"] = .error }
        wb.states = st
        wb.onBlocksDropped = { [weak self] moves in self?.dropped(moves) ?? false }
        workbench = wb
        if fresh || relayout { wb.fit() }
    }

    // MARK: Fold (LAB-2767)

    /// Folds or unfolds a group: a folded group is one block per zone (count and size).
    public func toggleFold(_ group: String) {
        board.toggleFold(group)
        rebuild(relayout: true)
        if board.foldedGroups.contains(group), let z = DataClassZone.allCases.first(where: { !board.files(in: $0, group: group).isEmpty }) {
            workbench.selection = .block(DatasetBoard.groupBlock(z, group))
        }
        workbench.announce(board.foldedGroups.contains(group) ? "Folded \(group)" : "Unfolded \(group)")
    }
    public var allFolded: Bool { !board.foldableGroups.isEmpty && Set(board.foldableGroups).isSubset(of: board.foldedGroups) }
    /// Folds every group of more than one file, or unfolds them all (the run bar's button).
    public func foldAllOrNone() {
        if allFolded { board.unfoldAll() } else { board.foldAll() }
        rebuild(relayout: true)
        workbench.announce(allFolded ? "Every group folded" : "Every group unfolded")
    }

    public func reclassify(group: String, from: DataClassZone, to z: DataClassZone) {
        do {
            try board.reclassify(group: group, from: from, to: z)
            changed("\(group) is \(z.rawValue) now")
            workbench.selection = .block(DatasetBoard.groupBlock(z, group))
        } catch { refuse(error) }
    }

    /// The zone under a point on the canvas (graph points).
    public func zone(at p: CanvasPoint) -> DataClassZone? {
        workbench.scene.frames.first { DataClassZone.of(frame: $0.key) != nil && $0.value.contains(p) }.flatMap { DataClassZone.of(frame: $0.key) }
    }

    /// A drag ended: a file block dropped inside another class zone changes class there.
    func dropped(_ moves: [BlockID: GraphPoint]) -> Bool {
        for (id, p) in moves {
            guard let g = DatasetBoard.group(of: id) else { continue }
            let centre = CanvasPoint(p.x + CanvasMetrics.blockWidth(.data) / 2, p.y + CanvasMetrics.blockHeight / 2)
            guard let z = zone(at: centre), z != g.zone else { continue }
            reclassify(group: g.group, from: g.zone, to: z)
            return true
        }
        for (id, p) in moves where id.hasPrefix("file:") {
            let path = String(id.dropFirst(5))
            let centre = CanvasPoint(p.x + CanvasMetrics.blockWidth(.data) / 2, p.y + CanvasMetrics.blockHeight / 2)
            guard let z = zone(at: centre), let f = board.files.first(where: { $0.path == path }), f.dataClass != z.rawValue else { continue }
            reclassify(path, to: z)
            return true
        }
        return false
    }

    func changed(_ line: String) {
        check = ProjectManifest.check(board.project)
        message = check.ok ? nil : "Manifest check: " + (check.problems.first.map { "\($0.file): \($0.message)" } ?? "")
        rebuild()
        workbench.announce(line + (check.ok ? ". The manifest check is green." : ""))
        onChanged?()
    }

    func refuse(_ error: Error) {
        message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
        workbench.announce(message ?? "")
    }

    /// Files from Finder dropped onto the board (at a canvas point, else into `dropZone`).
    @discardableResult
    public func add(_ urls: [URL], zone z: DataClassZone? = nil) -> [DatasetFile] {
        let zone = z ?? dropZone
        var added: [DatasetFile] = []
        for u in urls {
            do { added.append(try board.add(file: u, zone: zone)) } catch { refuse(error); return added }
        }
        if let last = added.last {
            changed("Added \(added.map(\.name).joined(separator: ", ")) to \(zone.rawValue)")
            workbench.selection = .block(last.blockId)
        }
        return added
    }

    public func reclassify(_ path: String, to z: DataClassZone) {
        do { try board.reclassify(path, to: z); changed("\((path as NSString).lastPathComponent) is \(z.rawValue) now"); workbench.selection = .block("file:\(path)") }
        catch { refuse(error) }
    }

    public func remove(_ path: String) {
        do { try board.remove(path); changed("Removed \((path as NSString).lastPathComponent)") } catch { refuse(error) }
    }

    public var fileText: String { (try? String(contentsOfFile: (board.project as NSString).appendingPathComponent(ProjectManifest.file), encoding: .utf8)) ?? "no manifest" }

    var tone: BuildPlaceRunBar.Tone { check.ok ? .ready : .problem }
    var headline: String { check.ok ? "Manifest check green" : "Manifest check fails" }
    var line: String {
        if let p = check.problems.first { return "\(p.file): \(p.message)" }
        let byZone = DataClassZone.allCases.map { "\(board.files(in: $0).count) \($0.rawValue)" }.joined(separator: " · ")
        return "\(check.files) files listed, \(DatasetBoard.size(check.bytes)) · \(byZone)" + (board.readOnly ? " · read-only reference" : "")
    }

    var palette: [(String, [BuildPaletteItem])] {
        [
            ("Add a sample", DataClassZone.allCases.map { z in
                let why = board.refusal(zone: z)
                return BuildPaletteItem(id: "add.\(z.rawValue)", kind: .data, label: "Into \(z.rawValue)", sub: why == nil ? "Add from Finder… or drop on the zone" : "not here",
                                        enabled: why == nil) { [weak self] in
                    guard let self else { return }
                    self.dropZone = z
                    if let urls = self.chooseFiles?(), !urls.isEmpty { self.add(urls, zone: z) }
                }
            }),
            ("Groups on the board (click to fold)", board.groups.prefix(8).map { g in
                BuildPaletteItem(id: "group.\(g)", kind: .data, label: String(g.split(separator: "/").map { String($0.prefix(22)) }.joined(separator: "/").prefix(30)),
                                 sub: "\(board.files.filter { $0.group == g }.count) files" + (board.foldedGroups.contains(g) ? " · folded" : "")) { [weak self] in self?.toggleFold(g) }
            }),
        ]
    }
}

public struct DatasetBoardView: View {
    @Bindable var model: DatasetBoardModel
    let theme: ThemeName
    var snapshot = false
    @State private var targeted = false
    public init(model: DatasetBoardModel, theme: ThemeName = .daylight) { self.model = model; self.theme = theme }
    init(model: DatasetBoardModel, theme: ThemeName, snapshot: Bool) { self.model = model; self.theme = theme; self.snapshot = snapshot }

    public var body: some View {
        let t = theme.tokens
        BuildPlaceShell(workbench: model.workbench, palette: model.palette, showsFile: $model.showsFile, fileText: model.fileText,
                        help: "Every file the emulator reads, in the zone of its data class. Drop files from Finder onto a zone to add samples; the MANIFEST is written for you.",
                        message: model.message, snapshot: snapshot) {
            EmptyView()
        } inspector: {
            DatasetInspector(model: model, scrolls: !snapshot, interactive: !snapshot)
        } runBar: {
            BuildPlaceRunBar(tone: model.tone, headline: model.headline, line: model.line,
                             buttons: [(model.allFolded ? "Unfold groups" : "Fold groups", !model.board.foldableGroups.isEmpty, { model.foldAllOrNone() })],
                             interactive: !snapshot)
        }
        .overlay {
            if targeted {
                RoundedRectangle(cornerRadius: 12).stroke(t.accent.color, style: StrokeStyle(lineWidth: 3, dash: [8, 5])).padding(4).allowsHitTesting(false)
            }
        }
        .onDrop(of: [UTType.fileURL], isTargeted: $targeted) { providers, location in
            drop(providers, at: location)
        }
        .environment(\.wbTheme, t)
        .environment(\.colorScheme, t.isDark ? .dark : .light)
    }

    /// Finder files: the zone under the drop point (the canvas starts after the 232-pt palette and the 46-pt toolbar),
    /// else the palette's zone.
    private func drop(_ providers: [NSItemProvider], at location: CGPoint) -> Bool {
        let wb = model.workbench
        let local = CGPoint(x: location.x - 233, y: location.y - 47)
        let p = CanvasPoint((local.x - wb.pan.width) / wb.zoom, (local.y - wb.pan.height) / wb.zoom)
        let zone = model.zone(at: p)
        let group = DispatchGroup()
        var urls: [URL] = []
        let lock = NSLock()
        for pr in providers where pr.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            _ = pr.loadObject(ofClass: URL.self) { u, _ in
                if let u { lock.lock(); urls.append(u); lock.unlock() }
                group.leave()
            }
        }
        group.notify(queue: .main) { model.add(urls.sorted { $0.path < $1.path }, zone: zone) }
        return !providers.isEmpty
    }
}

struct DatasetInspector: View {
    @Bindable var model: DatasetBoardModel
    var scrolls = true
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        switch model.workbench.selection {
        case .block(let b) where b.hasPrefix("file:"):
            if let f = model.board.files.first(where: { $0.blockId == b }) { file(f) }
        case .block(let b) where b.hasPrefix("group:"):
            if let g = DatasetBoard.group(of: b) { group(g.group, in: g.zone) }
        case .frame(let f) where DataClassZone.of(frame: f) != nil:
            zone(DataClassZone.of(frame: f)!)
        default:
            overview
        }
    }

    private var editable: Bool { interactive && !model.board.readOnly }

    private func file(_ f: DatasetFile) -> some View {
        BuildInspector(kicker: "Data block", tag: model.board.readOnly ? "read-only" : nil, title: f.name, scrolls: scrolls) {
            InspectorRow(key: "Path", value: f.path)
            InspectorRow(key: "Group", value: f.group)
            InspectorRow(key: "Class", value: f.dataClass)
            InspectorRow(key: "Source", value: f.source)
            InspectorRow(key: "Licence", value: f.licence)
            InspectorRow(key: "Size", value: DatasetBoard.size(f.bytes))
            InspectorRow(key: "sha256", value: String((f.sha256 ?? "—").prefix(16)) + "…")
            if let p = model.check.problems.first(where: { $0.file == f.path }) { BuildPlaceNote(tone: .bad, title: "Manifest check", text: p.message) }
            if editable {
                Text("Class").wbFont(12.5, .semibold).foregroundStyle(t.text.color)
                RehearseFlow(spacing: 6) {
                    ForEach(DataClassZone.allCases, id: \.self) { z in
                        ValueChip(value: z.rawValue, on: f.dataClass == z.rawValue, interactive: model.board.refusal(zone: z) == nil) { model.reclassify(f.path, to: z) }
                    }
                }
                SmallButton(title: "Take off the board", destructive: true) { model.remove(f.path) }
            }
            if model.board.foldableGroups.contains(f.group) { SmallButton(title: "Fold \(f.group)", interactive: interactive) { model.toggleFold(f.group) } }
        }
    }

    private func group(_ g: String, in z: DataClassZone) -> some View {
        let fs = model.board.files(in: z, group: g)
        return BuildInspector(kicker: "Folded group", tag: model.board.readOnly ? "read-only" : nil, title: g, scrolls: scrolls) {
            InspectorRow(key: "Zone", value: z.rawValue)
            InspectorRow(key: "Files", value: "\(fs.count)")
            InspectorRow(key: "Size", value: DatasetBoard.size(fs.reduce(0) { $0 + $1.bytes }))
            ForEach(fs.prefix(10), id: \.path) { f in Text(f.name).wbFont(11.5, mono: true).foregroundStyle(t.text2.color).lineLimit(1) }
            if fs.count > 10 { Text("and \(fs.count - 10) more").wbFont(11.5).foregroundStyle(t.text2.color) }
            if editable {
                Text("Class (every file in the group)").wbFont(12.5, .semibold).foregroundStyle(t.text.color)
                RehearseFlow(spacing: 6) {
                    ForEach(DataClassZone.allCases, id: \.self) { c in
                        ValueChip(value: c.rawValue, on: c == z, interactive: model.board.refusal(zone: c) == nil) { model.reclassify(group: g, from: z, to: c) }
                    }
                }
            }
            SmallButton(title: "Unfold", interactive: interactive) { model.toggleFold(g) }
        }
    }

    private func zone(_ z: DataClassZone) -> some View {
        let fs = model.board.files(in: z)
        return BuildInspector(kicker: "Class zone", title: z.rawValue.capitalizedFirst, scrolls: scrolls) {
            InspectorRow(key: "Files", value: "\(fs.count)")
            InspectorRow(key: "Size", value: DatasetBoard.size(fs.reduce(0) { $0 + $1.bytes }))
            if let why = model.board.refusal(zone: z) { BuildPlaceNote(tone: .caution, title: "Takes no files here", text: why) }
            else { BuildPlaceNote(tone: .good, title: "Drop files here", text: "Files dropped from Finder on this zone are copied into the project as \(z.rawValue) samples.") }
        }
    }

    private var overview: some View {
        let b = model.board
        return BuildInspector(kicker: "Dataset", tag: b.readOnly ? "read-only" : nil, title: "What does \(b.projectName) run on?", scrolls: scrolls) {
            InspectorRow(key: "Files", value: "\(b.files.count)")
            InspectorRow(key: "Size", value: DatasetBoard.size(b.totalBytes))
            ForEach(DataClassZone.allCases, id: \.self) { z in InspectorRow(key: z.rawValue.capitalizedFirst, value: "\(b.files(in: z).count)") }
            if model.check.ok { BuildPlaceNote(tone: .good, title: "Manifest check green", text: "Every file listed with its hash, class and source; nothing unlisted.") }
            else { BuildPlaceNote(tone: .bad, title: "Manifest check", text: model.check.problems.prefix(3).map { "\($0.file): \($0.message)" }.joined(separator: "\n")) }
        }
    }
}
