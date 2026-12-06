import SwiftUI
import Observation
import OneRoofCore

// LAB-2636 · V2 F9 batch 2 · Agents › Build › Models (gap analysis W4, § 2 #16; V1 screen 03-4): models as blocks in kind
// lanes, data-class zones on the right (a wire per zone a model may enter), the gateway with its fallback ladders and a
// circuit-breaker block. Dragging a model onto a zone lets it enter that zone; a hosted model dropped on the restricted
// zone is refused with C2's reason. Every change writes `models.yaml`.

@Observable
public final class ModelCatalogueModel {
    public private(set) var design: ModelCatalogueDesign
    public private(set) var workbench: WorkbenchModel
    public let project: String?
    public var message: String?
    public var showsFile = false
    public private(set) var savedFiles: [String] = []
    @ObservationIgnored public var saveAsLive: SaveAsLiveModel?

    public init(design: ModelCatalogueDesign, project: String? = nil) {
        self.design = design; self.project = project
        workbench = WorkbenchModel(graph: Graph(), title: "", palette: [])
        rebuild()
        if let m = design.models.first(where: \.isHosted) ?? design.models.first { workbench.selection = .block(ModelCatalogueDesign.modelBlock(m.id)) }
    }

    public convenience init(project: String, readOnly: Bool? = nil) { self.init(design: ModelCatalogueDesign.load(project: project, readOnly: readOnly), project: project) }

    public var readOnly: Bool { design.readOnly }

    func rebuild(reset: [BlockID] = []) {
        let fresh = workbench.graph.blocks.isEmpty
        let old = fresh ? nil : workbench
        var layout = design.layout()
        if let old { for (k, v) in old.layout.positions where layout.positions[k] != nil && !reset.contains(k) { layout.positions[k] = v } }
        let wb = WorkbenchModel(graph: design.graph(), layout: layout, title: ModelCatalogueDesign.file, kindTag: "MODELS",
                                version: "\(design.models.count) models · \(design.ladders.count) ladder\(design.ladders.count == 1 ? "" : "s")\(design.breaker == nil ? "" : " · breaker")",
                                savedTo: "", palette: [])
        wb.checks = []
        wb.editor.structureLock = "The catalogue is models.yaml: drag a model onto a zone to let it see that class, change the ladder and the breaker in the inspector."
        if let old {
            wb.viewport = old.viewport; wb.zoom = old.zoom; wb.pan = old.pan
            if case .block(let b) = old.selection, wb.graph.block(b) != nil { wb.selection = .block(b) }
        }
        var st: [BlockID: BlockState] = [:]
        for m in design.models where m.isHosted && m.dataClasses.contains("restricted") { st[ModelCatalogueDesign.modelBlock(m.id)] = .error }
        for l in design.ladders { st[ModelCatalogueDesign.modelBlock(l.primary)] = st[ModelCatalogueDesign.modelBlock(l.primary)] ?? .lit }
        wb.states = st
        wb.onBlocksDropped = { [weak self] moves in self?.dropped(moves) ?? false }
        workbench = wb
        if fresh { wb.fit() }
    }

    /// A model dropped on a zone frame enters that zone (C2 refuses a hosted model in the restricted zone); it goes back
    /// to its lane either way.
    func dropped(_ moves: [BlockID: GraphPoint]) -> Bool {
        for (id, p) in moves where id.hasPrefix("model:") {
            let m = String(id.dropFirst(6))
            let centre = CanvasPoint(p.x + CanvasMetrics.blockWidth(.lm) / 2, p.y + CanvasMetrics.blockHeight / 2)
            guard let z = workbench.scene.frames.first(where: { $0.key.hasPrefix("zone:") && $0.value.grownBy(30).contains(centre) }).flatMap({ ModelCatalogueDesign.zone(of: $0.key) }) else { continue }
            edit("\(m) may see \(z) data", reset: [id]) { try $0.allow(m, z) }
            if message != nil { rebuild(reset: [id]) }
            return true
        }
        return false
    }

    func edit(_ done: String? = nil, reset: [BlockID] = [], _ change: (inout ModelCatalogueDesign) throws -> Void) {
        var next = design
        do { try change(&next) } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            workbench.announce(message ?? "")
            return
        }
        design = next
        message = nil
        save()
        rebuild(reset: reset)
        if let d = done { workbench.announce(d) }
    }

    func save() {
        guard let p = project, !readOnly else { return }
        if let h = saveAsLive {
            let d = design
            h.changes = { [ModelCatalogueDesign.file: Data(d.text.utf8)] }
            h.writeLive = { _ = try d.save(project: p) }
            h.saveAsLive()
            return
        }
        do { savedFiles = try design.save(project: p) } catch { message = (error as? LocalizedError)?.errorDescription ?? "\(error)" }
    }

    public var selectedModel: CatalogueModel? {
        if case .block(let b) = workbench.selection, b.hasPrefix("model:") { return design.model(String(b.dropFirst(6))) }
        return nil
    }

    public func allow(_ m: String, _ z: String) { edit("\(m) may see \(z) data") { try $0.allow(m, z) } }
    public func disallow(_ m: String, _ z: String) { edit("\(m) may no longer see \(z) data") { try $0.disallow(m, z) } }
    public func setServing(_ m: String, _ s: String) { edit("\(m) served by \(s)") { try $0.setServing(m, s) } }
    public func setCostTier(_ m: String, _ c: String) { edit("\(m) cost \(c)") { try $0.setCostTier(m, c) } }
    public func addRung(_ r: String, to p: String) { edit("\(r) catches \(p)'s calls") { try $0.addRung(r, to: p) } }
    public func removeRung(_ r: String, from p: String) { edit("\(r) off \(p)'s ladder") { try $0.removeRung(r, from: p) } }
    public func setBreaker(_ b: CircuitBreaker?) { edit(b.map { "Breaker \($0.line)" } ?? "Breaker off") { try $0.setBreaker(b) } }
    public func addModel(kind: String) {
        var id = ""
        edit("Added a model") { id = try $0.addModel(id: "new-\(kind)-model", kind: kind) }
        if !id.isEmpty { workbench.selection = .block(ModelCatalogueDesign.modelBlock(id)) }
    }
    public func removeModel(_ m: String) { edit("Removed \(m)") { try $0.removeModel(m) } }

    public var fileText: String { design.text }

    var tone: BuildPlaceRunBar.Tone { design.problems.isEmpty ? .ready : .problem }
    var headline: String { design.problems.isEmpty ? "No hosted model in the restricted zone" : "\(design.problems.count) to fix" }
    var line: String {
        if let p = design.problems.first { return p }
        let hosted = design.models.filter(\.isHosted).count
        return "\(hosted) hosted · \(design.models.count - hosted) run inside · C2 holds · \(readOnly ? "read-only reference" : savedFiles.isEmpty ? ModelCatalogueDesign.file : "saved " + savedFiles.joined(separator: ", "))"
    }

    var palette: [(String, [BuildPaletteItem])] {
        let editable = !readOnly
        let sel = selectedModel
        return [
            ("Models", ModelCatalogueDesign.kinds.map { k in
                BuildPaletteItem(id: "model.\(k)", kind: k == "classic" ? .small : k == "code" ? .code : .lm, label: ModelCatalogueDesign.kindTitle(k),
                                 sub: ModelCatalogueDesign.servingLine(k), enabled: editable) { [weak self] in self?.addModel(kind: k) }
            }),
            ("Gateway", [
                BuildPaletteItem(id: "rung", kind: .lm, label: "Fallback rung", sub: "under the selected model", enabled: editable && sel != nil) { [weak self] in
                    guard let self, let s = sel else { return }
                    let tail = self.design.ladder(for: s.id)?.all.last ?? s.id
                    let pick = self.design.models.first { m in !(self.design.ladder(for: s.id)?.all.contains(m.id) ?? false) && m.id != s.id && self.design.rungRefusal(m.id, under: tail) == nil }
                    if let p = pick { self.addRung(p.id, to: s.id) } else { self.message = "No model can catch \(s.id)'s calls without widening where data goes (C2)." }
                },
                BuildPaletteItem(id: "breaker", kind: .small, label: "Circuit breaker", sub: "opens after n failures", enabled: editable && design.breaker == nil) { [weak self] in self?.setBreaker(CircuitBreaker()) },
            ]),
        ]
    }
}

extension CanvasRect {
    func grownBy(_ d: Double) -> CanvasRect { CanvasRect(x: x - d, y: y - d, width: width + 2 * d, height: height + 2 * d) }
}

public struct ModelCatalogueView: View {
    @Bindable var model: ModelCatalogueModel
    let theme: ThemeName
    var snapshot = false
    public init(model: ModelCatalogueModel, theme: ThemeName = .daylight) { self.model = model; self.theme = theme }
    init(model: ModelCatalogueModel, theme: ThemeName, snapshot: Bool) { self.model = model; self.theme = theme; self.snapshot = snapshot }

    public var body: some View {
        let t = theme.tokens
        BuildPlaceShell(workbench: model.workbench, palette: model.palette, showsFile: $model.showsFile, fileText: model.fileText,
                        help: "Models sit in kind lanes; a wire to a zone means it may see that class. A hosted model never enters the restricted zone (C2). A fallback rung must see everything the model above it sees.",
                        message: model.message, snapshot: snapshot) {
            EmptyView()
        } inspector: {
            ModelCatalogueInspector(model: model, scrolls: !snapshot, interactive: !snapshot)
        } runBar: {
            BuildPlaceRunBar(tone: model.tone, headline: model.headline, line: model.line, interactive: !snapshot)
        }
        .environment(\.wbTheme, t)
        .environment(\.colorScheme, t.isDark ? .dark : .light)
    }
}

struct ModelCatalogueInspector: View {
    @Bindable var model: ModelCatalogueModel
    var scrolls = true
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        let d = model.design
        if let m = model.selectedModel { modelView(m, d) }
        else if case .block(let b) = model.workbench.selection, b == ModelCatalogueDesign.breakerBlock || b == ModelCatalogueDesign.gatewayBlock { gateway(d) }
        else if case .block(let b) = model.workbench.selection, b.hasPrefix("zone:") { zone(String(b.dropFirst(5)), d) }
        else { BuildInspector(kicker: "Models", title: d.projectName, scrolls: scrolls) { Text("Select a model, a zone or the gateway.").wbFont(12.5).foregroundStyle(t.text2.color) } }
    }

    private func modelView(_ m: CatalogueModel, _ d: ModelCatalogueDesign) -> some View {
        let edit = interactive && !d.readOnly
        return BuildInspector(kicker: "Model · \(ModelCatalogueDesign.kindTitle(m.kind))", tag: d.readOnly ? "read-only" : nil, title: m.id, scrolls: scrolls) {
            InspectorRow(key: "Versions", value: m.versions.isEmpty ? "none (unpinned)" : m.versions.joined(separator: ", "))
            InspectorRow(key: "Hosted", value: m.isHosted ? "yes: data leaves the boundary" : "no: runs inside")
            slot("Serving") { ChoiceBox(title: m.serving, options: ModelCatalogueDesign.servings.map { Option(id: $0, label: $0) }, interactive: edit) { model.setServing(m.id, $0) } }
            slot("Cost tier") { ChoiceBox(title: m.costTier ?? "none", options: ModelCatalogueDesign.costTiers.map { Option(id: $0, label: $0) }, interactive: edit) { model.setCostTier(m.id, $0) } }
            slot("May see") {
                ForEach(ModelCatalogueDesign.zones, id: \.self) { z in
                    HStack {
                        Text(z).wbFont(12.5).foregroundStyle(t.text.color)
                        Spacer()
                        if m.sees(z) {
                            Text("✓").wbFont(12.5, .semibold).foregroundStyle(t.diffAddText.color)
                            if edit { SmallButton(title: "Out", destructive: true) { model.disallow(m.id, z) } }
                        } else if z == "restricted" && m.isHosted {
                            Text("hosted: C2").wbFont(11).foregroundStyle(t.needsText.color)
                        } else if edit { SmallButton(title: "Let in") { model.allow(m.id, z) } }
                    }
                }
            }
            if let l = d.ladder(for: m.id) {
                slot("Fallback ladder") {
                    ForEach(Array(l.all.enumerated()), id: \.offset) { i, r in
                        HStack {
                            Text("\(i + 1). \(r)").wbFont(12, mono: true).foregroundStyle(t.text.color)
                            Spacer()
                            if i > 0 && edit { SmallButton(title: "Off", destructive: true) { model.removeRung(r, from: m.id) } }
                        }
                    }
                }
            }
            if let u = d.inUse[m.id] { InspectorRow(key: "Used by", value: u.joined(separator: ", ")) }
            if edit && d.inUse[m.id] == nil { SmallButton(title: "Remove the model", destructive: true) { model.removeModel(m.id) } }
        }
    }

    private func gateway(_ d: ModelCatalogueDesign) -> some View {
        BuildInspector(kicker: "Gateway", tag: d.readOnly ? "read-only" : nil, title: "Fallback ladders and breaker", scrolls: scrolls) {
            ForEach(d.ladders) { l in InspectorRow(key: l.primary, value: l.rungs.isEmpty ? "no rungs" : "then " + l.rungs.joined(separator: ", then ")) }
            if d.ladders.isEmpty { Text("No ladder yet: select a hosted model and add a fallback rung from the palette.").wbFont(11.5).foregroundStyle(t.text2.color) }
            if let b = d.breaker {
                slot("Circuit breaker") {
                    InspectorRow(key: "Opens after", value: "\(b.opensAfter) in \(TeamDesign.fmt(b.withinSeconds)) s")
                    InspectorRow(key: "Retries after", value: "\(TeamDesign.fmt(b.retryAfterSeconds)) s")
                    InspectorRow(key: "On", value: b.on.joined(separator: ", "))
                    if interactive && !d.readOnly {
                        HStack {
                            SmallButton(title: "−") { var x = b; x.opensAfter = max(1, b.opensAfter - 1); model.setBreaker(x) }
                            SmallButton(title: "+") { var x = b; x.opensAfter = b.opensAfter + 1; model.setBreaker(x) }
                            SmallButton(title: "Off", destructive: true) { model.setBreaker(nil) }
                        }
                    }
                }
            }
            Text("The breaker never calls a model here: Rehearse and the tests replay outcomes through it.").wbFont(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func zone(_ z: String, _ d: ModelCatalogueDesign) -> some View {
        BuildInspector(kicker: "Data-class zone", title: z, scrolls: scrolls) {
            ForEach(d.models.filter { $0.sees(z) }) { m in InspectorRow(key: m.id, value: m.isHosted ? "hosted" : "inside") }
            if z == "restricted" { BuildPlaceNote(tone: .good, title: "C2", text: "Restricted data never leaves the boundary: no hosted model may enter this zone.") }
        }
    }

    private func slot<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).wbFont(12.5, .semibold).foregroundStyle(t.text.color)
            c()
        }
    }
}
