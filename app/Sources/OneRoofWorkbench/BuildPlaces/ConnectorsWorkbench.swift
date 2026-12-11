import SwiftUI
import Observation
import OneRoofCore

// LAB-2643 · V2 F9 batch 2 · Ship › Build › Connectors (gap analysis W3, § 2 #6): the write blocks of the project's
// recipes on the left, a connector block per outside system in the middle (with its Key slot), the environments'
// secret blocks on the right. The write block's inspector holds the field-mapping strip: each record field picks the
// connector field it fills. A secret goes into a Key slot by name; a value is refused (C14). On the emulator a write
// goes to its stand-in, and the inspector shows the payload the connector would send for it.

@Observable
public final class ConnectorsModel {
    public private(set) var design: ConnectorDesign
    public private(set) var workbench: WorkbenchModel
    public let project: String?
    public var message: String?
    public var showsFile = false
    public private(set) var savedFiles: [String] = []
    /// The latest stand-in write per write block (`<recipe>/<block>`), handed in by the app from the emulator.
    public var recorded: [String: StandInWrite] = [:]
    @ObservationIgnored public var saveAsLive: SaveAsLiveModel?

    public init(design: ConnectorDesign, project: String? = nil) {
        self.design = design; self.project = project
        workbench = WorkbenchModel(graph: Graph(), title: "", palette: [])
        rebuild()
        if let w = design.writes.first { workbench.selection = .block(ConnectorDesign.writeBlock(w)) }
    }

    public convenience init(project: String, readOnly: Bool? = nil) { self.init(design: ConnectorDesign.load(project: project, readOnly: readOnly), project: project) }

    public var readOnly: Bool { design.readOnly }

    func rebuild() {
        let fresh = workbench.graph.blocks.isEmpty
        let old = fresh ? nil : workbench
        var layout = design.layout()
        if let old { for (k, v) in old.layout.positions where layout.positions[k] != nil && !k.hasPrefix("secret:") { layout.positions[k] = v } }
        let wb = WorkbenchModel(graph: design.graph(), layout: layout, title: ConnectorDesign.file, kindTag: "CONNECTORS",
                                version: "\(design.writes.count) write blocks · \(design.connectors.filter { !$0.implied }.count) connectors · \(design.secrets.count) secrets",
                                savedTo: "", palette: [])
        wb.checks = []
        wb.editor.structureLock = "Connectors come from ship/connectors.yaml: map fields in a write block's inspector, drag a secret onto a Key slot."
        if let old {
            wb.viewport = old.viewport; wb.zoom = old.zoom; wb.pan = old.pan
            if case .block(let b) = old.selection, wb.graph.block(b) != nil { wb.selection = .block(b) }
        }
        var st: [BlockID: BlockState] = [:]
        for c in design.connectors where c.implied { st[ConnectorDesign.connectorBlock(c.id)] = .dim }
        for w in design.writes where design.isMapped(w) { st[ConnectorDesign.writeBlock(w)] = .lit }   // LAB-2803: every routed system
        wb.states = st
        wb.onBlocksDropped = { [weak self] moves in self?.dropped(moves) ?? false }
        workbench = wb
        if fresh { wb.fit() }
    }

    /// A secret block dropped on a connector fills its Key slot.
    func dropped(_ moves: [BlockID: GraphPoint]) -> Bool {
        for (id, p) in moves where id.hasPrefix("secret:") {
            let name = String(id.dropFirst(7))
            let centre = CanvasPoint(p.x + CanvasMetrics.blockWidth(.write) / 2, p.y + CanvasMetrics.blockHeight / 2)
            guard let hit = design.connectors.first(where: { c in
                guard let q = workbench.layout.positions[ConnectorDesign.connectorBlock(c.id)] else { return false }
                return CanvasRect(x: q.x - 20, y: q.y - 20, width: CanvasMetrics.blockWidth(.code) + 40, height: CanvasMetrics.blockHeight + 40).contains(centre)
            }) else { continue }
            setKey(hit.id, name)
            rebuild()
            return true
        }
        return false
    }

    func edit(_ done: String? = nil, _ change: (inout ConnectorDesign) throws -> Void) {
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
            h.changes = { [ConnectorDesign.file: Data(d.text.utf8)] }
            h.writeLive = { _ = try d.save(project: p) }
            h.saveAsLive()
            return
        }
        do { savedFiles = try design.save(project: p) } catch { message = (error as? LocalizedError)?.errorDescription ?? "\(error)" }
    }

    // MARK: Actions

    public var selectedWrite: WriteBlockRef? {
        if case .block(let b) = workbench.selection, b.hasPrefix("write:") { return design.write(String(b.dropFirst(6))) }
        return nil
    }
    public var selectedConnector: Connector? {
        if case .block(let b) = workbench.selection, b.hasPrefix("connector:") { return design.connector(String(b.dropFirst(10))) }
        if let w = selectedWrite { return design.connector(serving: w) }
        return nil
    }

    public func addConnector(system: String, kind: String) {
        var id = ""
        edit("Added a \(Connector.kindTitle(kind) ?? kind) connector for \(system)") { id = try $0.addConnector(system: system, kind: kind) }
        if !id.isEmpty { workbench.selection = .block(ConnectorDesign.connectorBlock(id)) }
    }
    public func removeConnector(_ id: String) { edit("Removed the connector") { try $0.removeConnector(id) } }
    public func setKey(_ id: String, _ name: String?) { edit(name.map { "\($0) in the Key slot" } ?? "Key slot emptied") { try $0.setKey(id, secret: name) } }
    public func map(_ write: String, _ field: String, to cf: String, on id: String) { edit("\(field) → \(cf)") { try $0.map(write: write, field: field, to: cf, on: id) } }
    public func unmap(_ write: String, _ cf: String, on id: String) { edit("\(cf) unmapped") { try $0.unmap(write: write, connectorField: cf, on: id) } }
    public func mapSameNames(_ write: String, on id: String) { edit("Mapped the fields with the same names") { try $0.mapSameNames(write: write, on: id) } }
    public func setFields(_ id: String, _ text: String) { edit { try $0.setFields(id, text.components(separatedBy: ",")) } }

    public var fileText: String { design.text }

    var tone: BuildPlaceRunBar.Tone { design.problems.isEmpty ? .ready : design.problems.contains { $0.contains("no field") || $0.contains("no record field") } ? .problem : .warning }
    var headline: String {
        let mapped = design.writes.filter(design.isMapped).count   // LAB-2803: a routed write counts once every system is mapped
        return "\(mapped) of \(design.writes.count) write blocks mapped"
    }
    var line: String { design.problems.first ?? "Every write goes to a connector; on the emulator, to its stand-in · \(readOnly ? "read-only reference" : savedFiles.isEmpty ? ConnectorDesign.file : "saved " + savedFiles.joined(separator: ", "))" }

    var palette: [(String, [BuildPaletteItem])] {
        let editable = !readOnly
        // LAB-2803: for a routed write, the first of its systems that has no connector yet.
        let unserved = selectedWrite.flatMap { w in w.allSystems.first { s in design.connectors.first { $0.system == s }?.implied ?? true } }
        let system = unserved ?? selectedWrite?.allSystems.first ?? selectedConnector?.system ?? design.writes.first?.allSystems.first ?? "crm"
        return [("Connectors", Connector.kinds.map { k in
            BuildPaletteItem(id: "connector.\(k)", kind: .code, label: Connector.kindTitle(k) ?? k, sub: "for \(system)", enabled: editable) { [weak self] in self?.addConnector(system: system, kind: k) }
        }), ("Secrets", design.secrets.keys.sorted().map { n in
            BuildPaletteItem(id: "secret.\(n)", kind: .write, label: n, sub: "onto the selected connector's Key slot", enabled: editable && selectedConnector.map { !$0.implied } == true) { [weak self] in
                guard let c = self?.selectedConnector else { return }
                self?.setKey(c.id, n)
            }
        })]
    }
}

public struct ConnectorsView: View {
    @Bindable var model: ConnectorsModel
    let theme: ThemeName
    var snapshot = false
    public init(model: ConnectorsModel, theme: ThemeName = .daylight) { self.model = model; self.theme = theme }
    init(model: ConnectorsModel, theme: ThemeName, snapshot: Bool) { self.model = model; self.theme = theme; self.snapshot = snapshot }

    public var body: some View {
        let t = theme.tokens
        BuildPlaceShell(workbench: model.workbench, palette: model.palette, showsFile: $model.showsFile, fileText: model.fileText,
                        help: "A connector serves the system a write block names. Map each record field to a connector field; its Key slot takes a secret by name, never a value (C14). On the emulator every write goes to its stand-in.",
                        message: model.message, snapshot: snapshot) {
            EmptyView()
        } inspector: {
            ConnectorsInspector(model: model, scrolls: !snapshot, interactive: !snapshot)
        } runBar: {
            BuildPlaceRunBar(tone: model.tone, headline: model.headline, line: model.line, interactive: !snapshot)
        }
        .environment(\.wbTheme, t)
        .environment(\.colorScheme, t.isDark ? .dark : .light)
    }
}

struct ConnectorsInspector: View {
    @Bindable var model: ConnectorsModel
    var scrolls = true
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        let d = model.design
        if let w = model.selectedWrite { write(w, d) }
        else if let c = model.selectedConnector { connector(c, d) }
        else { BuildInspector(kicker: "Connectors", title: d.projectName, scrolls: scrolls) { Text("Select a write block or a connector.").wbFont(12.5).foregroundStyle(t.text2.color) } }
    }

    private func write(_ w: WriteBlockRef, _ d: ConnectorDesign) -> some View {
        BuildInspector(kicker: "Write block · field mapping", tag: d.readOnly ? "read-only" : nil, title: w.block, scrolls: scrolls) {
            InspectorRow(key: "Recipe", value: w.recipe)
            InspectorRow(key: w.routed.isEmpty ? "Writes to" : "Writes to (by document type)", value: w.systemsLine)
            if let s = w.says { Text(s).wbFont(12).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true) }
            // LAB-2803: one mapping strip per system the write names (a routed write names several).
            let systems = w.allSystems
            ForEach(systems, id: \.self) { sys in
                systemMapping(w, sys, d, routed: systems.count > 1)
            }
        }
    }

    @ViewBuilder private func systemMapping(_ w: WriteBlockRef, _ sys: String, _ d: ConnectorDesign, routed: Bool) -> some View {
        let c = d.connectors.first { $0.system == sys }
        let m = c?.mapping(for: w.id) ?? []
        VStack(alignment: .leading, spacing: 8) {
            if routed {
                Text("→ \(sys)").wbFont(12.5, .bold, mono: true).foregroundStyle(t.text.color).padding(.top, 4)
                    .accessibilityIdentifier("connectors.route.\(sys)")
            }
            if let c, !c.implied {
                slot("Record field → \(c.name) field") {
                    ForEach(w.fields, id: \.self) { f in
                        let to = m.first { $0.1 == f }?.0
                        HStack {
                            Text(f).wbFont(12, mono: true).foregroundStyle(t.text.color).lineLimit(1)
                            Spacer()
                            ChoiceBox(title: to ?? "not sent", options: [Option(id: "", label: "not sent")] + c.fields.map { Option(id: $0, label: $0) },
                                      interactive: interactive && !d.readOnly) { pick in
                                if pick.isEmpty { if let to { model.unmap(w.id, to, on: c.id) } } else { model.map(w.id, f, to: pick, on: c.id) }
                            }
                            .frame(width: 130)
                        }
                    }
                }
                if interactive && !d.readOnly { SmallButton(title: "Map the same names") { model.mapSameNames(w.id, on: c.id) } }
                if let rec = model.recorded[w.id], rec.system == sys, let payload = d.payload(for: rec, recipe: w.recipe) {
                    slot("Would send (from the stand-in's last write)") {
                        ForEach(payload.keys.sorted(), id: \.self) { k in InspectorRow(key: k, value: String((payload[k]!.string ?? payload[k]!.text).prefix(48))) }
                    }
                }
            } else {
                BuildPlaceNote(tone: .caution, title: "Stand-in only", text: "\(sys) has no connector yet. On the emulator the stand-in records the write; add a connector from the palette to map its fields.")
            }
        }
    }

    private func connector(_ c: Connector, _ d: ConnectorDesign) -> some View {
        BuildInspector(kicker: "Connector · \(Connector.kindTitle(c.kind) ?? c.kind)", tag: d.readOnly ? "read-only" : nil, title: c.name, scrolls: scrolls) {
            InspectorRow(key: "System", value: c.system)
            // 2.2.0 (LAB-2992): the connection it uses is a Settings › Connectors one (one credential, no copy here).
            if let p = model.project, let link = ShipConnectorLinks.resolve(project: p, registry: ConnectionRegistry.load()).first(where: { $0.id == c.id }) {
                slot("Settings connection") {
                    InspectorRow(key: "Uses", value: link.connection ?? "none named")
                    Text(link.problem ?? "Resolved in Settings › Connectors: its account and secret live there.")
                        .wbFont(11).foregroundStyle((link.resolved ? t.text2 : t.needsText).color).fixedSize(horizontal: false, vertical: true)
                }
            }
            slot("Key slot") {
                ChoiceBox(title: c.key ?? "empty", options: [Option(id: "", label: "empty")] + d.secrets.keys.sorted().map { Option(id: $0, label: $0) },
                          interactive: interactive && !d.readOnly && !c.implied) { model.setKey(c.id, $0.isEmpty ? nil : $0) }
                Text("A secret by name; its value stays in Keychain or the cluster.").wbFont(11).foregroundStyle(t.text2.color)
            }
            slot("Fields (\(c.fields.count))") {
                FieldBox(text: c.fields.joined(separator: ", "), placeholder: "title, assignees, …", mono: true, interactive: interactive && !d.readOnly && !c.implied) { model.setFields(c.id, $0) }
            }
            slot("Maps") {
                ForEach(c.maps, id: \.write) { m in InspectorRow(key: m.write, value: "\(m.fields.count) field\(m.fields.count == 1 ? "" : "s")") }
                if c.maps.isEmpty { Text("No write block mapped yet.").wbFont(11.5).foregroundStyle(t.text2.color) }
            }
            if interactive && !d.readOnly && !c.implied { SmallButton(title: "Remove the connector", destructive: true) { model.removeConnector(c.id) } }
        }
    }

    private func slot<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).wbFont(12.5, .semibold).foregroundStyle(t.text.color)
            c()
        }
    }
}
