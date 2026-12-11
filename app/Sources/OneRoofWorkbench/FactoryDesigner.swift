import SwiftUI
import AppKit
import OneRoofCore

// LAB-2608 – LAB-2612 · LAB-2670 · V2 F3 · The Factory's Designer (design reference V2 § 11.3, screens 02-2 to 02-4):
// the workbench on a recipe file with an inspector you edit. A block shows who plays it, its ports, how it is served,
// its data classes, its mock status, the evidence for the choice and the checks on it, plus its retry and timeout
// badges and a note; a wire shows the condition picker built from the upstream block's declared values, "otherwise",
// the sentence people read, the type check and its live text; a review queue (gate) shows Who, Shows, Answers (each
// with its wire) and the SLA (its timeout wire); a frame shows its budget, an async lane its chunk dial, and collapse
// (D61); nothing selected shows the recipe's settings. Every edit is one undo step (FactoryDesign.swift); Save writes
// the recipe through the codec and the sidecars (layout.json without zoom, notes.json, .oneroof/view.json).

// MARK: - The model's Designer half

extension WorkbenchModel {
    public enum DesignerError: Error, LocalizedError {
        case readOnly, noFile, readOnlyBecause(String)
        public var errorDescription: String? {
            switch self {
            case .readOnlyBecause(let why): return why
            case .readOnly: return "The reference opens read-only: copy it to a new project to save your changes."
            case .noFile: return "This recipe has no file to save to."
            }
        }
    }

    /// Opens a recipe in the Designer: its sidecars (layout, zones, ghosts and their wires, notes, this person's view),
    /// Tidy by D61 for what has no position, groups collapsed by D61 when nobody has chosen, the project's checks.
    public static func designer(recipe url: URL, readOnly: Bool = false) throws -> WorkbenchModel {
        let data = try Data(contentsOf: url)
        let codec = RecipeCodec()
        var g = try codec.graph(from: data)
        let side = try CanvasSidecars.readLayout(definition: url)
        g.ghosts = side.layout.ghosts
        g = CanvasSidecars.merging(side.canvasFrames, into: g)
        g = CanvasSidecars.merging(ghostWires: CanvasSidecars.readGhostWires(definition: url), into: g)
        let options = TidyLayout.Options.d61(for: g)
        var layout = side.layout
        if !layout.unplaced(in: g).isEmpty { layout = TidyLayout(options).layout(g, existing: layout, scope: .unplaced) }
        let name = g.settings["recipe"]?.string ?? url.deletingPathExtension().lastPathComponent
        let m = WorkbenchModel(graph: g, layout: layout, title: name, kindTag: kindTag(g), version: versionLine(g), savedTo: relative(url))
        m.codec = codec; m.original = data; m.definitionURL = url
        m.designer = true; m.readOnly = readOnly; m.tidyOptions = options
        m.notes = (try? CanvasSidecars.readNotes(definition: url)) ?? [:]
        m.notesEdited = false
        let project = ViewStateStore.project(for: url).path
        m.projectPath = project
        if let v = ViewStateStore.state(for: url) { m.apply(v) } else { m.collapsed = D61.defaultCollapsed(g) }
        m.useChecks(CheckContext.load(project: project))
        m.palette = BlockTemplate.designerPalette(models: m.checkContext.registry.models)
        m.useProjectTypes(ProjectTypes.load(project: project))   // V2 F9 batch 4 (LAB-2655): Your types + their rules
        m.savedRevision = m.editor.revision
        return m
    }

    /// A ⇧⌘K hit in another recipe (LAB-2674): that recipe in the Designer with the hit's block selected.
    public static func designer(hit: BlockHit, readOnly: Bool = false) throws -> WorkbenchModel {
        let m = try designer(recipe: hit.url, readOnly: readOnly)
        if m.graph.block(hit.block) != nil {
            m.selection = .block(hit.block)
            m.zoomToSelection(onlyIfHidden: true)
        }
        m.announce("\(hit.label) in \(hit.recipe): \(hit.why)")
        return m
    }

    /// A builder recipe from the person's recipes folder in the Designer (LAB-2683): its file when it has one (saved
    /// back through the codec, untouched bytes kept), else a built-in, read-only, with the reason on Save.
    public static func designer(builder id: String, folder: URL = AgentRecipes.folder) throws -> WorkbenchModel {
        if let url = RecipesV2.fileURL(for: id, in: folder) { return try designer(recipe: url) }
        guard let r = RecipesV2.builtIn.first(where: { $0.id == id }) else { throw DesignerError.noFile }
        let g = try RecipeCodec().graph(from: Data(r.json.utf8))
        let options = TidyLayout.Options.d61(for: g)
        let m = WorkbenchModel(graph: g, layout: TidyLayout(options).layout(g), title: id, kindTag: kindTag(g), version: versionLine(g),
                               savedTo: "built in · read-only")
        m.designer = true; m.readOnly = true; m.tidyOptions = options
        m.readOnlyReason = "\(id) is built into One Roof: save a copy in Check › Recipes to change it."
        m.palette = BlockTemplate.designerPalette()
        m.savedRevision = m.editor.revision
        return m
    }

    /// A new recipe in `project/recipes/`: from a type (§ 10) or empty (§ 11.3), not saved yet.
    public static func newRecipe(_ type: RecipeType?, project: String, readOnly: Bool = false) throws -> WorkbenchModel {
        let id = FactoryLibrary.freshId(type.map { "new-\($0.id)" } ?? "untitled-recipe", project: project)
        let g = try type.map { try RecipeTypes.graph($0, id: id) } ?? RecipeTypes.empty(id: id)
        let options = TidyLayout.Options.d61(for: g)
        let m = WorkbenchModel(graph: g, layout: TidyLayout(options).layout(g), title: id, kindTag: kindTag(g), version: "new · not saved",
                               savedTo: "new · not saved")
        m.definitionURL = URL(fileURLWithPath: project).appendingPathComponent("recipes/\(id).yaml")
        m.original = nil
        m.designer = true; m.readOnly = readOnly; m.tidyOptions = options; m.projectPath = project
        m.useChecks(CheckContext.load(project: project))
        m.palette = BlockTemplate.designerPalette(models: m.checkContext.registry.models)
        m.useProjectTypes(ProjectTypes.load(project: project))   // V2 F9 batch 4 (LAB-2655)
        m.savedRevision = -1
        return m
    }

    static func kindTag(_ g: Graph) -> String { (g.settings["kind"]?.string ?? "builder") == "system" ? "SYSTEM CREW" : "BUILDER CREW" }

    static func versionLine(_ g: Graph) -> String {
        var parts = [WorkbenchPreview.versionText(g), g.settings["status"]?.string ?? "draft"]
        if let uc = g.settings["use_case"]?.string { parts.append("serves \(uc)") }
        return parts.joined(separator: " · ")
    }

    static func relative(_ url: URL) -> String {
        let p = ViewStateStore.project(for: url)
        return ViewStateStore.key(for: url, project: p)
    }

    /// Unsaved edits (graph or notes), or a recipe never saved.
    public var isDirty: Bool { _ = graph; return editor.revision != savedRevision || notesEdited }

    /// Why Save is off, or nil.
    public var saveRefusal: String? {
        if readOnly { return readOnlyReason ?? DesignerError.readOnly.errorDescription }
        if definitionURL == nil { return DesignerError.noFile.errorDescription }
        return nil
    }

    /// Writes the recipe file (only when its bytes change: untouched parts keep every byte) and its sidecars:
    /// `layout.json` (positions, frames, ghosts and their wires; no zoom), `notes.json`, this person's `view.json`.
    public func save() throws {
        if readOnly { throw readOnlyReason.map(DesignerError.readOnlyBecause) ?? DesignerError.readOnly }
        guard let url = definitionURL else { throw DesignerError.noFile }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try codec.file(from: graph, preserving: original)
        if data != original { try data.write(to: url, options: .atomic) }
        original = data
        try saveSidecars()
        savedRevision = editor.revision
        notesEdited = false
        savedTo = Self.relative(url)
        version = Self.versionLine(graph)
        announce("Saved \(savedTo)")
    }

    /// Save from the run bar: a refusal or an error shows under the canvas.
    public func saveFromRunBar() { fail { try save() } }

    // MARK: Trials T3e · Save draft / Save as live

    /// The recipe file's path in its project.
    var projectRelativePath: String? {
        guard let url = definitionURL, let root = projectPath else { return nil }
        let p = url.standardizedFileURL.path, r = (root as NSString).standardizingPath
        return p.hasPrefix(r + "/") ? String(p.dropFirst(r.count + 1)) : nil
    }

    /// Gives this Designer Save draft and Save as live, held by the project's must-pass trial sets. Only for a recipe
    /// inside a system project (a builder recipe or the read-only reference keeps its single Save).
    @discardableResult
    public func attachSaveAsLive(base: String = RunStore.defaultBase) -> SaveAsLiveModel? {
        guard !readOnly, let root = projectPath, let rel = projectRelativePath,
              ["system.yaml", "system.yml", "system.json"].contains(where: { FileManager.default.fileExists(atPath: (root as NSString).appendingPathComponent($0)) })
        else { return nil }
        let h = SaveAsLiveModel(place: "Factory", projectRoot: root, base: base)
        h.changes = { [weak self] in
            guard let self else { return [:] }
            if let why = self.saveRefusal { throw DesignerError.readOnlyBecause(why) }
            return [rel: try self.codec.file(from: self.graph, preserving: self.original)]
        }
        h.writeLive = { [weak self] in try self?.save() }
        saveAsLive = h
        return h
    }

    /// A draft saved earlier for this recipe (`.oneroof/drafts/…`) opened as an unsaved edit (one undo step).
    @discardableResult
    public func openSavedDraft() -> Bool {
        guard let root = projectPath, let rel = projectRelativePath, let d = SaveDrafts.read(rel, project: root), d != original,
              let g = try? codec.graph(from: d) else { return false }
        editor.startFrom(g, name: "Open the saved draft", options: tidyOptions)
        announce("Opened the saved draft of \(rel) (not live yet)")
        return true
    }

    // MARK: Edits (each one undo step; a refusal shows under the canvas)

    public func setCondition(_ w: WireID, _ c: Condition?) { fail { try editor.setCondition(w, c) } }
    public func setSays(_ w: WireID, _ s: String) { fail { try editor.setSays(w, s) } }
    public func addOtherwise(from b: BlockID, output: String, values: [String], to target: BlockID = "end") {
        if let id = fail({ try editor.addOtherwise(from: b, output: output, values: values, to: target) }) { selection = .wire(id) }
    }
    public func retarget(_ w: WireID, to b: BlockID) { fail { try editor.retarget(w, to: b) } }
    public func setPlayer(_ b: BlockID, by: String, model: String?) { fail { try editor.setPlayer(b, by: by, model: model) } }
    public func setRetries(_ b: BlockID, _ n: Int) { fail { try editor.setRetries(b, n) } }
    public func setTimeout(_ b: BlockID, _ s: String) { fail { try editor.setTimeout(b, s) } }
    public func fillSlot(_ slot: BlockID, as kind: BlockKind, model: String? = nil) {
        if let id = fail({ try editor.fillSlot(slot, as: kind, model: model) }) { selection = .block(id); announce("Filled \(id) with a \(kind.spoken)") }
    }
    public func setGateWho(_ b: BlockID, _ who: String) { fail { try editor.setGateWho(b, who) } }
    public func setGateShows(_ b: BlockID, _ shows: [String]) { fail { try editor.setGateShows(b, shows) } }
    public func setGateAnswers(_ b: BlockID, _ answers: [String]) { fail { try editor.setGateAnswers(b, answers) } }
    public func setAnswerTarget(_ b: BlockID, answer: String, to t: BlockID) { fail { try editor.setAnswerTarget(b, answer: answer, to: t) } }
    public func setSLA(_ b: BlockID, after: String, then t: String) { fail { try editor.setSLA(b, after: after, then: t) } }
    public func setBudget(_ f: FrameID, _ key: String, _ v: Double?) { fail { try editor.setBudget(f, key, v) } }
    public func makeAsyncLane(_ ids: [BlockID]) {
        if let f = fail({ try editor.makeAsyncLane(ids) }) { selection = .frame(f); announce("Async lane round \(ids.count) block\(ids.count == 1 ? "" : "s")") }
    }
    public func setChunk(_ f: FrameID, chunk: Int, overlap: Int) { fail { try editor.setChunk(f, chunk: chunk, overlap: overlap) } }
    public func setSetting(_ key: String, _ v: JSONValue?) { fail { try editor.setSetting(key, v) }; if key == "kind" { kindTag = Self.kindTag(graph) } }
    public func setFinish(_ key: String, _ v: String) { fail { try editor.setFinish(key, v) } }
    // LAB-2683: request and write blocks, retrieval settings.
    public func setRetrieval(_ b: BlockID, _ s: RetrievalSettings) { fail { try editor.setRetrieval(b, s) } }
    public func setWriteSystem(_ b: BlockID, _ s: String) { fail { try editor.setWriteSystem(b, s) } }
    public func setWriteKey(_ b: BlockID, _ k: String) { fail { try editor.setWriteKey(b, k) } }
    // LAB-2803: a routed write's route, edited in its inspector (each change one undo step).
    public func setWriteRouteBy(_ b: BlockID, _ by: String) { fail { try editor.setWriteRouteBy(b, by) } }
    public func setWriteRouteSystem(_ b: BlockID, value: String, system: String?) { fail { try editor.setWriteRouteSystem(b, value: value, system: system) } }
    public func setWriteAfter(_ b: BlockID, _ a: String?) { fail { try editor.setWriteAfter(b, a) } }
    public func setWriteField(_ b: BlockID, _ name: String, from: String?) { fail { try editor.setWriteField(b, name, from: from) } }
    public func setRequestFrom(_ b: BlockID, _ from: String) { fail { try editor.setRequestFrom(b, from) } }
    // LAB-2740: data stores and the retrieval index slot.
    public func setStorePath(_ b: BlockID, _ p: String) { fail { try editor.setStorePath(b, p) } }
    public func setStoreKind(_ b: BlockID, _ k: String) { fail { try editor.setStoreKind(b, k) } }
    public func setRetrievalIndex(_ b: BlockID, store: String?) { fail { try editor.setRetrievalIndex(b, store: store) } }
    /// A Register or Search index dropped from the palette on a retrieval block's index slot: the store is added left
    /// of the block and becomes its index (two undo steps: the block, then the index).
    @discardableResult
    public func dropIndex(_ t: BlockTemplate, on b: BlockID) -> BlockID? {
        guard t.part == .store, let at = layout.positions[b] else { return nil }
        guard let id = fail({ try editor.add(t, at: GraphPoint(x: at.x - 240, y: at.y + 120)) }) else { return nil }
        setRetrievalIndex(b, store: id)
        return id
    }

    /// Collapse or open a frame (D61): a view change, not an edit.
    public func toggleCollapsed(_ f: FrameID) {
        if collapsed.contains(f) { collapsed.remove(f) } else { collapsed.insert(f) }
        announce(collapsed.contains(f) ? "Collapsed \(f)" : "Opened \(f)")
    }

    /// "Start from a type" on an empty recipe: the type's blocks, one undo step; the recipe keeps its id and file.
    public func startFrom(_ type: RecipeType) {
        let id = graph.settings["recipe"]?.string ?? title
        guard let g = fail({ try RecipeTypes.graph(type, id: id, name: graph.settings["name"]?.string.flatMap { $0 == id ? nil : $0 }) }) else { return }
        tidyOptions = .d61(for: g)
        editor.startFrom(g, name: "Start from \(type.title)", options: tidyOptions)
        kindTag = Self.kindTag(graph)
        fit()
        announce("Started from \(type.title)")
    }

    /// The empty recipe's strip shows while the recipe has no stages.
    public var showsTypeStrip: Bool { designer && !graph.blocks.contains { $0.typeRef?.part == .role } }

    /// "3 problems before this can rehearse" (§ 11.3).
    public var readiness: [String] { RecipeTypes.readiness(graph) }

    /// Where a wire can be sent: every block that takes work (not the source itself), plus finish and end.
    func targets(excluding: BlockID) -> [BlockID] {
        var out = graph.blocks.filter { $0.id != excluding && ($0.typeRef?.part == .role || $0.kind == .gate || $0.typeRef?.part == .write) }.map(\.id)
        for t in ["finish", "end"] where !out.contains(t) { out.append(t) }
        return out
    }
}

// MARK: - Small controls (each has a look-alike for snapshots: ImageRenderer cannot draw platform views)

struct Option: Identifiable, Equatable { let id: String; let label: String }

struct FieldBox: View {
    let text: String
    var placeholder = ""
    var mono = false
    var interactive = true
    var commit: (String) -> Void = { _ in }
    @State private var draft = ""
    @Environment(\.wbTheme) private var t

    var body: some View {
        if interactive {
            TextField(placeholder, text: $draft)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12.5, design: mono ? .monospaced : .default))
                .onAppear { draft = text }
                .onChange(of: text) { _, n in draft = n }
                .onSubmit { commit(draft) }
        } else {
            Text(text.isEmpty ? placeholder : text).wbFont(12.5, mono: mono)
                .foregroundStyle((text.isEmpty ? t.text3 : t.text).color).lineLimit(1)
                .padding(.horizontal, 8).padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(t.surface.color, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(t.separatorStrong.color, lineWidth: 1))
        }
    }
}

struct ChoiceBox: View {
    let title: String
    let options: [Option]
    var interactive = true
    let pick: (String) -> Void
    @Environment(\.wbTheme) private var t

    var body: some View {
        if interactive {
            Menu { ForEach(options) { o in Button(o.label) { pick(o.id) } } } label: { look }
                .menuStyle(.borderlessButton).menuIndicator(.hidden)
        } else { look }
    }

    private var look: some View {
        HStack {
            Text(title).wbFont(12.5).foregroundStyle(t.text.color).lineLimit(1)
            Spacer(minLength: 4)
            Text("▾").wbFont(11).foregroundStyle(t.text2.color)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(t.surface.color, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(t.separatorStrong.color, lineWidth: 1))
    }
}

struct ValueChip: View {
    let value: String
    let on: Bool
    var interactive = true
    let toggle: () -> Void
    @Environment(\.wbTheme) private var t

    var body: some View {
        let label = Text(on ? "\(value) ✓" : value).wbFont(12, .semibold)
            .foregroundStyle((on ? t.window : t.text).color)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background((on ? t.text : t.surface).color, in: Capsule())
            .overlay(Capsule().stroke((on ? t.text : t.separatorStrong).color, lineWidth: 1))
        if interactive {
            Button(action: toggle) { label }.buttonStyle(.plain)
                .accessibilityLabel(value).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        } else { label }
    }
}

struct SmallButton: View {
    let title: String
    var primary = false
    var destructive = false
    var interactive = true
    let action: () -> Void
    @Environment(\.wbTheme) private var t

    var body: some View {
        let label = Text(title).wbFont(12.5, .semibold)
            .foregroundStyle((primary ? t.onAccent : destructive ? t.needsText : t.text).color)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background((primary ? t.accent : t.control).color, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke((destructive ? t.needsText : t.separator).color, lineWidth: 1))
        if interactive { Button(action: action) { label }.buttonStyle(.plain).accessibilityLabel(title) } else { label }
    }
}

/// A rounded box with a small caps title (MOVE IT WHEN, OTHERWISE, EVIDENCE FOR THIS CHOICE).
struct InspectorBox<Content: View>: View {
    let title: String
    var tint: RGB? = nil
    var edge: RGB? = nil
    @ViewBuilder var content: Content
    @Environment(\.wbTheme) private var t

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).wbFont(10.5, .bold).foregroundStyle((edge ?? t.text2).color)
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background((tint ?? t.control).color.opacity(tint == nil ? 0.55 : 1), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke((edge ?? t.separator).color, lineWidth: edge == nil ? 0 : 1.5))
    }
}

// MARK: - The Designer inspector

struct DesignerInspector: View {
    @Bindable var model: WorkbenchModel
    var scrolls = true
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        Scrolling(enabled: scrolls) {
            VStack(alignment: .leading, spacing: 12) { content }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(t.surface.color)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Inspector")
        .accessibilityIdentifier("designer.inspector")
    }

    @ViewBuilder private var content: some View {
        switch model.selection {
        case .block(let id):
            if let f = FrameCollapse.frame(ofProxy: id), let frame = model.graph.frame(f) {
                FrameInspector(model: model, frame: frame, interactive: interactive)
            } else if let ghost = model.graph.ghosts.first(where: { $0.id == id }) ?? model.layout.ghosts.first(where: { $0.id == id }) {
                SlotInspector(model: model, slot: ghost, interactive: interactive)
            } else if let b = model.graph.block(id) {
                if b.kind == .gate { ReviewQueueInspector(model: model, gate: b, interactive: interactive) }
                else if b.typeRef?.part == .write { WriteInspector(model: model, block: b, interactive: interactive) }
                else if b.typeRef?.part == .data { RequestInspector(model: model, block: b, interactive: interactive) }
                else if b.typeRef?.part == .store { StoreInspector(model: model, block: b, interactive: interactive) }   // LAB-2740
                else { BlockInspector(model: model, block: b, interactive: interactive) }
            }
        case .wire(let id):
            if let w = model.graph.wire(id) { WireInspector(model: model, wire: w, interactive: interactive) }
        case .frame(let id):
            if let f = model.graph.frame(id) { FrameInspector(model: model, frame: f, interactive: interactive) }
        case .blocks(let ids):
            InspectorHeader(title: "\(ids.count) BLOCKS", tag: nil)
            ForEach(ids.sorted(), id: \.self) { id in Text(model.graph.block(id)?.label ?? id).wbFont(12.5).foregroundStyle(t.text.color) }
            SmallButton(title: "Run in an async lane", interactive: interactive) { model.makeAsyncLane(ids.sorted()) }
            Text("An async lane runs its steps from a queue in chunks (its dial). Frame ▾ puts them in a zone or a lane; ⌥⌘0 zooms to them.")
                .wbFont(12).foregroundStyle(t.text2.color)
        case .none:
            RecipeSettingsInspector(model: model, interactive: interactive)
        }
    }
}

struct InspectorHeader: View {
    let title: String
    let tag: String?
    var tagTint: RGB? = nil
    @Environment(\.wbTheme) private var t
    var body: some View {
        HStack {
            Text(title).wbFont(11, .bold).foregroundStyle(t.text2.color)
            Spacer()
            if let tag {
                Text(tag.uppercased()).wbFont(10, .bold).foregroundStyle((tagTint ?? t.text).color)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background((tagTint ?? t.text).color.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
            }
        }
    }
}

struct InspectorRow: View {
    let key: String
    let value: String
    var tint: RGB? = nil
    @Environment(\.wbTheme) private var t
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(key).wbFont(12.5).foregroundStyle(t.text2.color)
            Spacer(minLength: 12)
            Text(value).wbFont(12, mono: true).foregroundStyle((tint ?? t.text).color).multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 2)
        .overlay(alignment: .bottom) { Rectangle().fill(t.separator.color).frame(height: 1).offset(y: 4) }
    }
}

/// The checks on one block or wire: green when all pass, else each problem in red.
struct ChecksBox: View {
    let problems: [CanvasProblem]
    let passing: String
    @Environment(\.wbTheme) private var t
    var body: some View {
        if problems.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Checks on this block: all pass").wbFont(12.5, .semibold).foregroundStyle(t.diffAddText.color)
                Text(passing).wbFont(12).foregroundStyle(t.diffAddText.color)
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(t.diffAddFill.color, in: RoundedRectangle(cornerRadius: 10))
        } else {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(problems) { p in
                    Text("\(p.check) · \(p.message)").wbFont(12.5, p.severity == .error ? .semibold : .regular)
                        .foregroundStyle((p.severity == .error ? t.needsText : t.mockInk).color)
                }
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background((problems.contains { $0.severity == .error } ? t.diffDelFill : t.mockFill).color, in: RoundedRectangle(cornerRadius: 10))
        }
    }
}

// MARK: Block (§ 11.3 Designer, screen 02-2)

struct BlockInspector: View {
    @Bindable var model: WorkbenchModel
    let block: Block
    var interactive = true
    @Environment(\.wbTheme) private var t
    @State private var note = ""

    var body: some View {
        let ev = BlockEvidence.of(block, in: model.graph, project: model.projectPath, registry: model.checkContext.registry)
        let problems = model.problems.filter { $0.blocks.contains(block.id) }
        VStack(alignment: .leading, spacing: 12) {
            InspectorHeader(title: "BLOCK", tag: tag, tagTint: t.block(block.kind).border)
            Text(block.label).wbFont(20, .semibold).foregroundStyle(t.text.color)
            if block.typeRef?.part == .role {
                Text("Plays it").wbFont(12.5, .semibold).foregroundStyle(t.text.color)
                ChoiceBox(title: ev.playsIt, options: playOptions, interactive: interactive) { pick($0) }
            }
            VStack(alignment: .leading, spacing: 8) {
                InspectorRow(key: "In", value: block.ports.inputs.isEmpty ? "—" : block.ports.inputs.map(\.type.rawValue).joined(separator: " · "))
                InspectorRow(key: "Out", value: outLine)
                if let s = ev.serving { InspectorRow(key: "Serving", value: s) }
                if !ev.dataClasses.isEmpty { InspectorRow(key: "Data classes", value: ev.dataClasses.joined(separator: " · ")) }
                if let e = ev.onEmulator { InspectorRow(key: "On the emulator", value: e, tint: e.hasPrefix("mock") ? t.mockInk : nil) }
                if let x = ev.exam { InspectorRow(key: "Exam", value: x) }
            }
            if !ev.evidence.isEmpty {
                InspectorBox(title: "Evidence for this choice") {
                    ForEach(ev.evidence, id: \.self) { Text($0).wbFont(12.5).foregroundStyle(t.text.color) }
                    Text("From train/datasets.yaml").wbFont(11.5).foregroundStyle(t.text2.color)
                }
            }
            if RetrievalSettings.isRetrieval(block, in: model.graph) { RetrievalBox(model: model, block: block, interactive: interactive) }
            if block.typeRef?.part == .role && (block.kind == .code || model.toolName(of: block.id) != nil) {
                ToolSlotBox(model: model, block: block, interactive: interactive)   // 2.2.0 (LAB-2986)
            }
            ChecksBox(problems: problems, passing: passingLine)
            badges
            notes
            HStack(spacing: 8) {
                if [.lm, .small].contains(block.kind) && block.tag != .real {
                    SmallButton(title: "Run in an async lane", interactive: interactive) { model.makeAsyncLane([block.id]) }
                }
                SmallButton(title: "Remove", destructive: true, interactive: interactive) { model.selection = .block(block.id); model.deleteSelection() }
            }
        }
        .onAppear { note = model.notes[block.id] ?? "" }
        .onChange(of: block.id) { _, id in note = model.notes[id] ?? "" }
    }

    private var tag: String {
        switch block.kind {
        case .small: return "small trained model"
        case .lm: return "language model"
        default: return block.kind.spoken
        }
    }

    private var outLine: String {
        let outs = block.ports.outputs.filter { $0.type != .result }
        guard !outs.isEmpty else { return "—" }
        return outs.map { p in p.type.rawValue + (p.values.map { " · " + $0.joined(separator: ", ") } ?? "") }.joined(separator: "\n")
    }

    private var passingLine: String {
        var parts: [String] = []
        if block.kind == .small { parts.append("a guard follows it") }
        if !block.ports.inputs.isEmpty { parts.append("its input types match") }
        if [.small, .lm].contains(block.kind) { parts.append("its model is pinned") }
        return parts.isEmpty ? "R0 and C1–C17 find nothing here" : parts.joined(separator: " · ")
    }

    private var playOptions: [Option] {
        var o = [Option(id: "code", label: "Code (exact, free)")]
        for m in model.checkContext.registry.models where m.kind != "code" {
            o.append(Option(id: "model:" + m.id, label: "\(m.id) · \(m.kind == "classic" ? "small trained model" : "language model")"))
        }
        o.append(Option(id: "person", label: "A person (review queue)"))
        return o
    }

    private func pick(_ id: String) {
        if id == "code" { model.setPlayer(block.id, by: "code", model: nil) }
        else if id == "person" { model.setPlayer(block.id, by: "person", model: nil) }
        else if id.hasPrefix("model:") {
            let m = String(id.dropFirst(6))
            let classic = model.checkContext.registry.entry(m)?.kind == "classic"
            model.setPlayer(block.id, by: classic ? "small-model" : "model", model: m)
        }
    }

    @ViewBuilder private var badges: some View {
        let retries = Int(block.properties["retries"]?.double ?? 0)
        InspectorBox(title: "Badges") {
            HStack {
                Text("Retries").wbFont(12.5).foregroundStyle(t.text2.color)
                Spacer()
                SmallButton(title: "−", interactive: interactive) { model.setRetries(block.id, max(0, retries - 1)) }
                Text("↻ \(retries)").wbFont(12.5, .semibold, mono: true).foregroundStyle(t.text.color).frame(minWidth: 34)
                SmallButton(title: "+", interactive: interactive) { model.setRetries(block.id, min(9, retries + 1)) }
            }
            HStack {
                Text("Timeout").wbFont(12.5).foregroundStyle(t.text2.color)
                Spacer()
                FieldBox(text: block.properties["timeout"]?.string ?? "", placeholder: "none (e.g. 30s)", mono: true, interactive: interactive) {
                    model.setTimeout(block.id, $0)
                }
                .frame(width: 130)
            }
        }
    }

    @ViewBuilder private var notes: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("NOTE").wbFont(10.5, .bold).foregroundStyle(t.text2.color)
            if interactive {
                TextEditor(text: $note)
                    .font(.system(size: 12.5))
                    .frame(minHeight: 54, maxHeight: 90)
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(t.separatorStrong.color, lineWidth: 1))
                    .onChange(of: note) { _, n in model.notes[block.id] = n.isEmpty ? nil : n }
                    .accessibilityLabel("Note on \(block.label)")
            } else {
                Text(model.notes[block.id] ?? "No note. Notes are kept in the recipe's notes.json and go into the PR description.")
                    .wbFont(12.5).foregroundStyle((model.notes[block.id] == nil ? t.text3 : t.text).color)
            }
        }
    }
}

// MARK: Wire (§ 6.2, screen 02-3)

/// The tests of § 6.2's picker.
enum WireTest: String, CaseIterable {
    case always = "always", oneOf = "is one of", not = "is not", atLeast = "≥", atMost = "≤", present = "is present", absent = "is absent"
    case verdict = "verdict is", roundsLeft = "rounds left", noRoundsLeft = "no rounds left", budgetLeft = "budget left", gateAnswer = "gate answer is"

    static func of(_ c: Condition?) -> WireTest {
        switch c {
        case nil: return .always
        case .outputIn?: return .oneOf
        case .outputNot?: return .not
        case .compare(_, let op, _)?: return op == .atLeast ? .atLeast : .atMost
        case .present?: return .present
        case .absent?: return .absent
        case .verdict?: return .verdict
        case .roundsLeft?: return .roundsLeft
        case .noRoundsLeft?: return .noRoundsLeft
        case .budgetLeft?, .noBudgetLeft?: return .budgetLeft
        case .gateAnswer?: return .gateAnswer
        case .all(let cs)?, .any(let cs)?: return cs.first.map { of($0) } ?? .always
        }
    }
}

struct WireInspector: View {
    @Bindable var model: WorkbenchModel
    let wire: GraphWire
    var interactive = true
    @Environment(\.wbTheme) private var t

    private var from: Block? { model.graph.block(wire.from.block) }
    private var to: Block? { model.graph.block(wire.to.block) }

    var body: some View {
        let reading = WireReading.otherwise(wire.id, in: model.graph)
        let problems = model.problems.filter { $0.wires.contains(wire.id) || ($0.check == "C9" && $0.blocks.contains(wire.from.block)) }
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("WIRE").wbFont(11, .bold).foregroundStyle(t.text2.color)
                Spacer()
                Text("\(wire.from.block).\(wire.from.port) → \(wire.to.block).\(wire.to.port)").wbFont(11, mono: true).foregroundStyle(t.text2.color).lineLimit(1)
            }
            Text("When does work move from \(from?.label ?? wire.from.block) to \(to?.label ?? wire.to.block)?")
                .wbFont(17, .semibold).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
            if wire.source == .transition { moveItWhen(reading) } else { fixedWire }
            if wire.source == .transition, let r = reading, wire.when != nil { otherwise(r) }
            VStack(alignment: .leading, spacing: 6) {
                Text("The sentence people read").wbFont(12.5, .semibold).foregroundStyle(t.text.color)
                FieldBox(text: wire.says ?? "", placeholder: "what this wire means, for people and agents", interactive: interactive) { model.setSays(wire.id, $0) }
            }
            typeCheck
            if !problems.isEmpty { ChecksBox(problems: problems, passing: "") }
            HStack {
                Text("Goes to").wbFont(12.5).foregroundStyle(t.text2.color)
                Spacer()
                ChoiceBox(title: to?.label ?? wire.to.block, options: model.targets(excluding: wire.from.block).map { Option(id: $0, label: model.graph.block($0)?.label ?? $0) },
                          interactive: interactive) { model.retarget(wire.id, to: $0) }
                    .frame(width: 160)
            }
            Text(WireReading.fileText(wire)).wbFont(11.5, mono: true).foregroundStyle(t.text2.color)
                .textSelection(.enabled)
                .accessibilityLabel("The wire in the recipe file")
            SmallButton(title: "Delete wire", destructive: true, interactive: interactive) { model.selection = .wire(wire.id); model.deleteSelection() }
        }
    }

    /// A gate answer, the SLA or the finish line's send-back: its condition is fixed by what it is.
    private var fixedWire: some View {
        InspectorBox(title: "Moves when") {
            Text(wire.source == .gateTimeout ? "nobody answers within the SLA" : wire.when?.chip ?? "always").wbFont(12.5, .semibold).foregroundStyle(t.text.color)
            Text(wire.source == .gateTimeout ? "Set the SLA on the review queue." : "Set it on the block it leaves.").wbFont(12).foregroundStyle(t.text2.color)
        }
    }

    @ViewBuilder private func moveItWhen(_ reading: (output: String, values: [String], routes: [WireReading.Route])?) -> some View {
        let test = WireTest.of(wire.when)
        let output = WireReading.reads(wire.when).first ?? reading?.output
        let outputs = (from?.ports.outputs ?? []).filter { $0.values != nil || $0.type == .result }
        let values = output.flatMap { o in from?.ports.output(o)?.values ?? (o == "verdict" ? ["PASS", "FAIL"] : nil) } ?? []
        let selected = selectedValues(wire.when)
        InspectorBox(title: "Move it when", tint: t.accent.opacity(0.07), edge: t.accent) {
            HStack(spacing: 8) {
                ChoiceBox(title: test == .always ? "—" : (output ?? "output"), options: outputs.map { Option(id: $0.name, label: $0.name) }, interactive: interactive) { o in
                    let vs = from?.ports.output(o)?.values ?? []
                    model.setCondition(wire.id, vs.isEmpty ? .present(o) : .outputIn(o, vs))
                }
                ChoiceBox(title: test.rawValue, options: testOptions(output != nil).map { Option(id: $0.rawValue, label: $0.rawValue) }, interactive: interactive) { raw in
                    if let t = WireTest(rawValue: raw) { model.setCondition(wire.id, condition(t, output: output, values: selected.isEmpty ? values : selected)) }
                }
            }
            if [.oneOf, .not, .verdict, .gateAnswer].contains(test), !values.isEmpty {
                WrapRow(values) { v in
                    ValueChip(value: v, on: selected.contains { $0.lowercased() == v.lowercased() }, interactive: interactive) { toggle(v, test: test, output: output, selected: selected) }
                }
            }
            if test == .atLeast || test == .atMost, case .compare(let o, let op, let n)? = wire.when {
                FieldBox(text: n.formatted(), placeholder: "a number", mono: true, interactive: interactive) { s in
                    if let x = Double(s) { model.setCondition(wire.id, .compare(o, op, x)) }
                }
            }
            Text(output.map { "The values come from \(from?.label ?? "the block")'s declared output \($0). Nothing here is typed as prose." }
                 ?? "Pick an output to read: its values come from the block's declaration.")
                .wbFont(12).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func otherwise(_ r: (output: String, values: [String], routes: [WireReading.Route])) -> some View {
        let missing = r.routes.filter { $0.targets.isEmpty }.map(\.value)
        let routed = Dictionary(grouping: r.routes.filter { !$0.targets.isEmpty }, by: { $0.targets.map { model.graph.block($0)?.label ?? $0 }.joined(separator: ", ") })
        return InspectorBox(title: "Otherwise", tint: missing.isEmpty ? nil : t.diffDelFill, edge: missing.isEmpty ? nil : t.needsText) {
            if r.routes.isEmpty {
                Text("This wire takes every value of \(r.output).").wbFont(12.5).foregroundStyle(t.text.color)
            }
            ForEach(routed.keys.sorted(), id: \.self) { k in
                (Text(routed[k]!.map(\.value).joined(separator: ", ") + " → ") + Text(k).bold()).wbFont(12.5).foregroundStyle(t.text.color)
            }
            if !missing.isEmpty {
                Text("\(missing.joined(separator: ", ")) → no path. C9 refuses a wire set that drops a value silently.")
                    .wbFont(12.5, .semibold).foregroundStyle(t.needsText.color).fixedSize(horizontal: false, vertical: true)
                SmallButton(title: "Record \(missing.joined(separator: ", ")), not sent on", interactive: interactive) {
                    model.addOtherwise(from: wire.from.block, output: r.output, values: missing)
                }
            } else {
                Text("Every value of \(r.output) has a path: the canvas refuses a wire set that drops one silently.").wbFont(12).foregroundStyle(t.text2.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var typeCheck: some View {
        let o = from?.ports.output(wire.from.port)?.type, i = to?.ports.input(wire.to.port)?.type
        let ok = o.flatMap { a in i.map { model.portTypes.feeds(a, $0) } } ?? true
        let text = o.flatMap { a in i.map { "\(a.rawValue) → \($0.rawValue)" } } ?? "\(wire.from.port) → \(wire.to.port)"
        return Text(verbatim: "Type check \(ok ? "passes" : "fails"): \(text)")
            .wbFont(12.5, .semibold).foregroundStyle((ok ? t.diffAddText : t.needsText).color)
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background((ok ? t.diffAddFill : t.diffDelFill).color, in: RoundedRectangle(cornerRadius: 10))
    }

    private func testOptions(_ hasOutput: Bool) -> [WireTest] {
        var ts: [WireTest] = [.always]
        if hasOutput { ts += [.oneOf, .not, .atLeast, .atMost, .present, .absent] }
        if from?.ports.output("verdict") != nil { ts.append(.verdict) }
        ts += [.roundsLeft, .noRoundsLeft, .budgetLeft]
        if model.graph.blocks.contains(where: { $0.kind == .gate }) { ts.append(.gateAnswer) }
        return ts
    }

    private func selectedValues(_ c: Condition?) -> [String] {
        switch c {
        case .outputIn(_, let vs)?, .outputNot(_, let vs)?: return vs
        case .verdict(let v)?: return [v.rawValue]
        case .gateAnswer(let a)?: return [a]
        case .all(let cs)?: return cs.flatMap(selectedValues)
        default: return []
        }
    }

    private func condition(_ test: WireTest, output: String?, values: [String]) -> Condition? {
        let o = output ?? "result"
        switch test {
        case .always: return nil
        case .oneOf: return .outputIn(o, values)
        case .not: return .outputNot(o, values.prefix(1).map { $0 })
        case .atLeast: return .compare(o, .atLeast, 0.5)
        case .atMost: return .compare(o, .atMost, 0.5)
        case .present: return .present(o)
        case .absent: return .absent(o)
        case .verdict: return .verdict(Condition.Verdict(rawValue: values.first?.uppercased() ?? "PASS") ?? .pass)
        case .roundsLeft: return .roundsLeft
        case .noRoundsLeft: return .noRoundsLeft
        case .budgetLeft: return .budgetLeft
        case .gateAnswer:
            let answers = model.graph.blocks.filter { $0.kind == .gate }.flatMap { $0.ports.outputs.map(\.name) }
            return .gateAnswer(answers.first ?? "approve")
        }
    }

    private func toggle(_ v: String, test: WireTest, output: String?, selected: [String]) {
        let o = output ?? "result"
        switch test {
        case .verdict: model.setCondition(wire.id, .verdict(Condition.Verdict(rawValue: v.uppercased()) ?? .pass))
        case .gateAnswer: model.setCondition(wire.id, .gateAnswer(v))
        default:
            var s = selected
            if let i = s.firstIndex(where: { $0.lowercased() == v.lowercased() }) { s.remove(at: i) } else { s.append(v) }
            let declared = model.graph.block(wire.from.block)?.ports.output(o)?.values ?? s
            s = declared.filter { d in s.contains { $0.lowercased() == d.lowercased() } }
            guard !s.isEmpty else { model.message = "Keep at least one value, or choose “always”."; return }
            model.setCondition(wire.id, test == .not ? .outputNot(o, s) : .outputIn(o, s))
        }
    }
}

/// Chips that wrap onto as many lines as they need.
struct WrapRow<Content: View>: View {
    let items: [String]
    @ViewBuilder let chip: (String) -> Content
    init(_ items: [String], @ViewBuilder chip: @escaping (String) -> Content) { self.items = items; self.chip = chip }
    var body: some View {
        // Rows by length (about 24 characters a row at the inspector's 300 pt width), so no chip is cut short.
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(Self.rows(items).enumerated()), id: \.offset) { _, row in
                HStack(spacing: 6) { ForEach(row, id: \.self) { chip($0).fixedSize() } }
            }
        }
    }

    static func rows(_ items: [String], width: Int = 24) -> [[String]] {
        var out: [[String]] = [], cur: [String] = [], n = 0
        for i in items {
            let w = i.count + 4
            if !cur.isEmpty && n + w > width { out.append(cur); cur = []; n = 0 }
            cur.append(i); n += w
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }
}

// MARK: Review queue (gate) slots: Who, Shows, Answers, SLA (LAB-2612)

struct ReviewQueueInspector: View {
    @Bindable var model: WorkbenchModel
    let gate: Block
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        let answers = gate.ports.outputs.map(\.name)
        let timeout = gate.properties["timeout"]
        let sla = timeout?["after"]?.string ?? ""
        let then = model.graph.wires.first { $0.from.block == gate.id && $0.source == .gateTimeout }?.to.block ?? timeout?["then"]?.string ?? "remind"
        VStack(alignment: .leading, spacing: 12) {
            InspectorHeader(title: "REVIEW QUEUE", tag: "gate", tagTint: t.block(.gate).ink)
            Text(gate.label).wbFont(20, .semibold).foregroundStyle(t.text.color)
            slot("Who") {
                ChoiceBox(title: who, options: whoOptions, interactive: interactive) { model.setGateWho(gate.id, $0) }
                if let a = gate.properties["asks"]?.string { Text("asks: “\(a)”").wbFont(11.5).foregroundStyle(t.text2.color) }
            }
            slot("Shows") {
                FieldBox(text: (gate.typeRef?.inputs ?? []).joined(separator: ", "), placeholder: "warrant, citations", interactive: interactive) { s in
                    model.setGateShows(gate.id, s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
                }
            }
            slot("Answers") {
                ForEach(answers, id: \.self) { a in
                    let target = model.graph.wires.first { $0.from.block == gate.id && ($0.source == .gateAnswer || $0.source == .gateNext) && $0.from.port == a }?.to.block
                    HStack {
                        Text(a).wbFont(12.5, .semibold, mono: true).foregroundStyle(t.text.color)
                        Text("→").wbFont(12.5).foregroundStyle(t.text2.color)
                        ChoiceBox(title: target.map { model.graph.block($0)?.label ?? $0 } ?? "no wire",
                                  options: (model.targets(excluding: "") ).map { Option(id: $0, label: model.graph.block($0)?.label ?? $0) },
                                  interactive: interactive) { model.setAnswerTarget(gate.id, answer: a, to: $0) }
                    }
                }
                FieldBox(text: answers.joined(separator: ", "), placeholder: "approve, reject", mono: true, interactive: interactive) { s in
                    model.setGateAnswers(gate.id, s.split(separator: ",").map(String.init))
                }
                Text("Each answer has a wire; a new answer goes to the end until you send it somewhere.").wbFont(11.5).foregroundStyle(t.text2.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            slot("SLA") {
                HStack {
                    FieldBox(text: sla, placeholder: "e.g. 24h", mono: true, interactive: interactive) { model.setSLA(gate.id, after: $0, then: then) }
                        .frame(width: 90)
                    Text("then").wbFont(12.5).foregroundStyle(t.text2.color)
                    ChoiceBox(title: then == "remind" ? "remind" : (model.graph.block(then)?.label ?? then),
                              options: [Option(id: "remind", label: "remind (wait)")] + model.targets(excluding: gate.id).map { Option(id: $0, label: model.graph.block($0)?.label ?? $0) },
                              interactive: interactive) { model.setSLA(gate.id, after: sla.isEmpty ? "24h" : sla, then: $0) }
                }
                Text(then == "remind" ? "No answer: the queue reminds and keeps waiting." : "No answer within \(sla): the timeout wire sends the case on.")
                    .wbFont(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
            }
            ChecksBox(problems: model.problems.filter { $0.blocks.contains(gate.id) }, passing: "it names someone on the team · every answer has a wire")
        }
    }

    private var who: String {
        let w = gate.properties["who"]?.string ?? gate.properties["asks"]?.string ?? ""
        guard let team = model.checkContext.team, let r = team.resolve(w) else { return w.isEmpty ? "nobody yet" : w }
        switch r {
        case .role(let c): return "\(c.name) · \(c.people.count) on the team"
        case .person(let p): return p.name
        }
    }

    private var whoOptions: [Option] {
        guard let team = model.checkContext.team else { return [Option(id: "owner", label: "owner")] }
        return team.roles.map { Option(id: $0.id, label: "\($0.name) (role · \($0.people.count))") } + team.people.map { Option(id: $0.id, label: $0.name) }
    }

    private func slot<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).wbFont(12.5, .semibold).foregroundStyle(t.text.color)
            c()
        }
    }
}

// MARK: Retrieval settings (build plan F3 row; gap analysis row 24)

struct RetrievalBox: View {
    @Bindable var model: WorkbenchModel
    let block: Block
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        let s = RetrievalSettings.of(block)
        InspectorBox(title: "Retrieval") {
            Text("Method").wbFont(12.5).foregroundStyle(t.text2.color)
            HStack(spacing: 6) {
                ForEach(RetrievalSettings.Method.allCases, id: \.self) { m in
                    ValueChip(value: m.label, on: s.method == m, interactive: interactive) {
                        var n = s; n.method = m; model.setRetrieval(block.id, n)
                    }
                }
            }
            HStack {
                Text("Top k").wbFont(12.5).foregroundStyle(t.text2.color)
                Spacer()
                SmallButton(title: "−", interactive: interactive) { var n = s; n.k = max(RetrievalSettings.kRange.lowerBound, s.k - 1); model.setRetrieval(block.id, n) }
                Text("\(s.k)").wbFont(12.5, .semibold, mono: true).foregroundStyle(t.text.color).frame(minWidth: 34)
                SmallButton(title: "+", interactive: interactive) { var n = s; n.k = min(RetrievalSettings.kRange.upperBound, s.k + 1); model.setRetrieval(block.id, n) }
            }
            // LAB-2740: the index is a drop slot: drop a Search index (or Register) from the palette, or pick a store.
            Text("Index").wbFont(12.5).foregroundStyle(t.text2.color)
            IndexSlot(model: model, block: block, index: s.index, interactive: interactive)
            Text(s.method == .bm25 ? "Keyword search: exact, free, no index to build." : "Needs an index of embeddings; a vector search's misses are not exact.")
                .wbFont(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// LAB-2740 · The retrieval block's index slot: a store's chip when set, else a dashed slot that takes a Register or
/// Search index dropped from the palette; the stores already on the canvas are offered too. The emulator reads it.
struct IndexSlot: View {
    @Bindable var model: WorkbenchModel
    let block: Block
    let index: String?
    var interactive = true
    @State private var targeted = false
    @Environment(\.wbTheme) private var t

    var body: some View {
        let stores = GraphEditor.stores(in: model.graph)
        let shape = RoundedRectangle(cornerRadius: 9)
        let slot = HStack(spacing: 8) {
            if let index {
                Text("▤ \(index)").wbFont(12.5, .semibold, mono: true).foregroundStyle(t.block(.data).border.color)
                Text(model.graph.block(index)?.properties["path"]?.string ?? "").wbFont(11.5, mono: true).foregroundStyle(t.text2.color).lineLimit(1)
                Spacer()
                SmallButton(title: "✕", interactive: interactive) { model.setRetrievalIndex(block.id, store: nil) }
            } else {
                Text("drop a Search index or Register here").wbFont(12).foregroundStyle(t.text3.color)
                Spacer()
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background((targeted ? t.control : t.canvas.opacity(0)).color, in: shape)
        .overlay(shape.stroke((index == nil ? t.separatorStrong : t.block(.data).border).color, style: StrokeStyle(lineWidth: 1.2, dash: index == nil ? [5, 4] : [])))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(index.map { "Index \($0)" } ?? "Index slot, empty")
        .accessibilityIdentifier("retrieval.indexSlot")
        if interactive {
            slot.dropDestination(for: BlockTemplateDrag.self) { items, _ in
                guard let tpl = items.first?.template, tpl.part == .store else { return false }
                return model.dropIndex(tpl, on: block.id) != nil
            } isTargeted: { targeted = $0 }
        } else { slot }
        if !stores.isEmpty {
            ChoiceBox(title: index ?? "or pick a store", options: stores.map { Option(id: $0, label: $0) }, interactive: interactive) {
                model.setRetrievalIndex(block.id, store: $0)
            }
        }
        Text("The emulator reads the top k and the index; vector and hybrid need embeddings it does not hold, so it runs BM25 and says so.")
            .wbFont(11).foregroundStyle(t.text3.color).fixedSize(horizontal: false, vertical: true)
    }
}

/// LAB-2740 · A data store's inspector: what kind it is, where it lives, which steps read it.
struct StoreInspector: View {
    @Bindable var model: WorkbenchModel
    let block: Block
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        let kind = block.properties["kind"]?.string ?? "register"
        let readers = model.graph.wires.filter { $0.from.block == block.id && $0.source == .reads }.map(\.to.block)
        VStack(alignment: .leading, spacing: 12) {
            InspectorHeader(title: kind == "index" ? "SEARCH INDEX" : "REGISTER", tag: "data store", tagTint: t.block(.data).border)
            Text(block.label).wbFont(20, .semibold).foregroundStyle(t.text.color)
            Text("Data a step reads, not a step. In the file: stores[] (\(block.id)).").wbFont(12.5).foregroundStyle(t.text2.color)
            Text("Kind").wbFont(12.5, .semibold).foregroundStyle(t.text.color)
            ChoiceBox(title: kind, options: EndBlockPorts.storeKinds.map { Option(id: $0, label: $0) }, interactive: interactive) { model.setStoreKind(block.id, $0) }
            Text("Lives at").wbFont(12.5, .semibold).foregroundStyle(t.text.color)
            FieldBox(text: block.properties["path"]?.string ?? "", placeholder: "data/register", mono: true, interactive: interactive) { model.setStorePath(block.id, $0) }
            InspectorRow(key: "Out", value: block.ports.outputs.map(\.type.rawValue).joined(separator: " · "))
            InspectorRow(key: "Read by", value: readers.isEmpty ? "no step yet: wire its output into one" : readers.joined(separator: ", "))
            if let missing = block.properties[RecipeCodec.missingReaders]?.strings, !missing.isEmpty {   // LAB-2799
                Text("Named in read_by but not a step here: \(missing.joined(separator: ", ")). Kept in the file; add the step or remove the name.")
                    .wbFont(12).foregroundStyle(t.needsText.color).fixedSize(horizontal: false, vertical: true)
            }
            ChecksBox(problems: model.problems.filter { $0.blocks.contains(block.id) }, passing: "a step reads it")
            SmallButton(title: "Remove", destructive: true, interactive: interactive) { model.selection = .block(block.id); model.deleteSelection() }
        }
    }
}

// MARK: Request and write blocks (LAB-2683: design reference V2 § 5.1, § 13.2)

struct RequestInspector: View {
    @Bindable var model: WorkbenchModel
    let block: Block
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        let from = block.properties["from"]?.string ?? "intake"
        VStack(alignment: .leading, spacing: 12) {
            InspectorHeader(title: "REQUEST", tag: "data", tagTint: t.block(.data).border)
            Text(block.label).wbFont(20, .semibold).foregroundStyle(t.text.color)
            Text("What starts the recipe. In the file: requests[] (\(block.id)).").wbFont(12.5).foregroundStyle(t.text2.color)
            Text("Comes from").wbFont(12.5, .semibold).foregroundStyle(t.text.color)
            ChoiceBox(title: from, options: RecipeV2.requestSources.map { Option(id: $0, label: $0) }, interactive: interactive) {
                model.setRequestFrom(block.id, $0)
            }
            InspectorRow(key: "Out", value: block.ports.outputs.map(\.type.rawValue).joined(separator: " · "))
            ChecksBox(problems: model.problems.filter { $0.blocks.contains(block.id) }, passing: "it leads to the first step")
            SmallButton(title: "Remove", destructive: true, interactive: interactive) { model.selection = .block(block.id); model.deleteSelection() }
        }
    }
}

struct WriteInspector: View {
    @Bindable var model: WorkbenchModel
    let block: Block
    var interactive = true
    @Environment(\.wbTheme) private var t
    @State private var newField = ""
    @State private var newSource = ""

    var body: some View {
        let fields: [(String, String)] = {
            guard case .object(let o)? = block.properties["fields"] else { return [] }
            return o.keys.sorted().map { ($0, o[$0]?.string ?? "") }
        }()
        let after = block.properties["after"]?.string
        let implied = GraphEditor.impliedAfter(block.id, in: model.graph)
        VStack(alignment: .leading, spacing: 12) {
            InspectorHeader(title: "WRITE", tag: "through the outbox", tagTint: t.block(.write).border)
            Text(block.label).wbFont(20, .semibold).foregroundStyle(t.text.color)
            labelled("System") {
                FieldBox(text: block.properties["system"]?.string ?? "", placeholder: "a stand-in or connector id", mono: true, interactive: interactive) {
                    model.setWriteSystem(block.id, $0)
                }
            }
            WriteRouteBox(model: model, block: block, interactive: interactive)   // LAB-2803 (polish)
            labelled("Idempotency key") {
                FieldBox(text: block.properties["key"]?.string ?? "", placeholder: "{case.id}:\(block.id)", mono: true, interactive: interactive) {
                    model.setWriteKey(block.id, $0)
                }
            }
            labelled("After") {
                ChoiceBox(title: after ?? (implied.map { "whenever reached (the wire says \($0))" } ?? "whenever reached"),
                          options: [Option(id: "", label: "whenever reached")] + GraphEditor.writeEvents(in: model.graph).map { Option(id: $0, label: $0) },
                          interactive: interactive) { model.setWriteAfter(block.id, $0.isEmpty ? nil : $0) }
            }
            InspectorBox(title: "Fields, from the case") {
                if fields.isEmpty { Text("No fields yet: the write sends the record it takes.").wbFont(12).foregroundStyle(t.text3.color) }
                ForEach(fields, id: \.0) { f in
                    HStack {
                        Text(f.0).wbFont(12.5, .semibold, mono: true).foregroundStyle(t.text.color)
                        Text("←").wbFont(12).foregroundStyle(t.text2.color)
                        Text(f.1).wbFont(12.5, mono: true).foregroundStyle(t.text.color).lineLimit(1)
                        Spacer()
                        SmallButton(title: "✕", interactive: interactive) { model.setWriteField(block.id, f.0, from: nil) }
                    }
                }
                if interactive {
                    HStack(spacing: 6) {
                        TextField("field", text: $newField).textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced))
                        TextField("from, e.g. warrant.title", text: $newSource).textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced))
                        SmallButton(title: "Add") { model.setWriteField(block.id, newField, from: newSource); newField = ""; newSource = "" }
                    }
                }
            }
            InspectorRow(key: "In", value: block.ports.inputs.map(\.type.rawValue).joined(separator: " · "))
            Text("C5: a language model's value reaches a write only through a verifier, a gate or a person.")
                .wbFont(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
            ChecksBox(problems: model.problems.filter { $0.blocks.contains(block.id) || $0.wires.contains { w in model.graph.wire(w)?.to.block == block.id } },
                      passing: "C5 finds no unverified model value here")
            SmallButton(title: "Remove", destructive: true, interactive: interactive) { model.selection = .block(block.id); model.deleteSelection() }
        }
    }

    private func labelled<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).wbFont(12.5, .semibold).foregroundStyle(t.text.color)
            c()
        }
    }
}

// MARK: Slot (a ghost)

struct SlotInspector: View {
    @Bindable var model: WorkbenchModel
    let slot: Block
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            InspectorHeader(title: "EMPTY SLOT", tag: "suggestion")
            Text(slot.label).wbFont(20, .semibold).foregroundStyle(t.text.color)
            if let s = slot.sub { Text(s).wbFont(12.5).foregroundStyle(t.text2.color) }
            InspectorRow(key: "Takes", value: slot.ports.inputs.map(\.type.rawValue).joined(separator: " · "))
            InspectorRow(key: "Gives", value: slot.ports.outputs.map(\.type.rawValue).joined(separator: " · "))
            Text("Fill it with").wbFont(12.5, .semibold).foregroundStyle(t.text.color)
            VStack(alignment: .leading, spacing: 6) {
                if slot.kind == .write || slot.typeRef?.part == .write {
                    SmallButton(title: "Write · to a system, through the outbox", primary: true, interactive: interactive) { model.fillSlot(slot.id, as: .write) }
                }
                SmallButton(title: "Code step · exact, free", interactive: interactive) { model.fillSlot(slot.id, as: .code) }
                if let m = model(kind: "classic") {
                    SmallButton(title: "Small trained model · \(m)", interactive: interactive) { model.fillSlot(slot.id, as: .small, model: m) }
                }
                if let m = model(kind: nil) {
                    SmallButton(title: "Language model · \(m)", interactive: interactive) { model.fillSlot(slot.id, as: .lm, model: m) }
                }
                SmallButton(title: "Person · a review queue", interactive: interactive) { model.fillSlot(slot.id, as: .person) }
            }
            Text("Or drag a block from the palette onto the slot. Open slots are allowed while you design; Rehearse stays off until they are filled or removed.")
                .wbFont(12).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
            SmallButton(title: "Remove the slot", destructive: true, interactive: interactive) { model.selection = .block(slot.id); model.deleteSelection() }
        }
    }

    /// The registry's first small trained model (`classic`) or language model (closed / open-weight).
    private func model(kind: String?) -> String? {
        let ms = model.checkContext.registry.models.filter { $0.kind != "code" }
        if let kind { return ms.first { $0.kind == kind }?.id }
        return ms.first { $0.kind != "classic" }?.id ?? (ms.isEmpty ? "claude-haiku-4-5" : nil)
    }
}

// MARK: Frame: budget, async lane, collapse

struct FrameInspector: View {
    @Bindable var model: WorkbenchModel
    let frame: GraphFrame
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            InspectorHeader(title: "FRAME", tag: frame.properties["async"] != nil ? "async lane" : frame.kind.rawValue)
            Text(FrameLabel.text(frame)).wbFont(14, .semibold).foregroundStyle(t.text.color)
            InspectorRow(key: "Holds", value: "\(frame.members.count) blocks")
            if frame.kind == .budget || frame.budget != nil { budget }
            if let a = frame.properties["async"] { chunkDial(a) }
            if frame.kind == .pattern { Text("Dragging a block out of this frame warns: the pattern's rule stops applying to it.").wbFont(12).foregroundStyle(t.text2.color) }
            if D61.collapsible(frame) {
                SmallButton(title: model.collapsed.contains(frame.id) ? "Open the frame" : "Collapse into one block", interactive: interactive) { model.toggleCollapsed(frame.id) }
                Text("D61: a long recipe collapses its groups instead of adding rows. Collapsed is yours alone (view.json), not part of the recipe.")
                    .wbFont(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var budget: some View {
        InspectorBox(title: "Budget") {
            ForEach([Option(id: "minutes", label: "Minutes a case"), Option(id: "per_case_usd", label: "Dollars a case"),
                     Option(id: "dollars", label: "Dollars a run"), Option(id: "rounds", label: "Rounds")]) { o in
                let key = o.id
                HStack {
                    Text(o.label).wbFont(12.5).foregroundStyle(t.text2.color)
                    Spacer()
                    FieldBox(text: frame.budget?.values[key]?.double.map { $0.formatted() } ?? "", placeholder: "—", mono: true, interactive: interactive) { s in
                        model.setBudget(frame.id, key, Double(s))
                    }
                    .frame(width: 90)
                }
            }
        }
    }

    private func chunkDial(_ a: JSONValue) -> some View {
        let chunk = Int(a["chunk"]?.double ?? 1), overlap = Int(a["overlap"]?.double ?? 0)
        return InspectorBox(title: "Chunk dial") {
            HStack {
                Text("Chunk").wbFont(12.5).foregroundStyle(t.text2.color)
                Spacer()
                SmallButton(title: "−", interactive: interactive) { model.setChunk(frame.id, chunk: max(1, chunk - 1), overlap: min(overlap, max(0, chunk - 2))) }
                Text("\(chunk) \(a["unit"]?.string ?? "items")").wbFont(12.5, .semibold, mono: true).foregroundStyle(t.text.color).frame(minWidth: 70)
                SmallButton(title: "+", interactive: interactive) { model.setChunk(frame.id, chunk: chunk + 1, overlap: overlap) }
            }
            HStack {
                Text("Overlap").wbFont(12.5).foregroundStyle(t.text2.color)
                Spacer()
                SmallButton(title: "−", interactive: interactive) { model.setChunk(frame.id, chunk: chunk, overlap: max(0, overlap - 1)) }
                Text("\(overlap)").wbFont(12.5, .semibold, mono: true).foregroundStyle(t.text.color).frame(minWidth: 70)
                SmallButton(title: "+", interactive: interactive) { model.setChunk(frame.id, chunk: chunk, overlap: overlap + 1) }
            }
            Text("Steps in this lane run from a queue, \(chunk) \(a["unit"]?.string ?? "items") at a time with \(overlap) of overlap.").wbFont(11.5).foregroundStyle(t.text2.color)
        }
    }
}

// MARK: The recipe's settings (nothing selected; screen 02-4)

struct RecipeSettingsInspector: View {
    @Bindable var model: WorkbenchModel
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        let s = model.graph.settings
        let budget = model.graph.frame("budget")?.budget
        let finish = model.graph.block("finish")
        let ready = model.readiness
        VStack(alignment: .leading, spacing: 12) {
            InspectorHeader(title: "RECIPE", tag: model.readOnly ? "read-only" : nil)
            Text("Settings for the whole recipe").wbFont(18, .semibold).foregroundStyle(t.text.color)
            labelled("Name") { FieldBox(text: s["name"]?.string ?? "", placeholder: model.title, interactive: interactive) { model.setSetting("name", .string($0)) } }
            labelled("What it is for, in one sentence") {
                FieldBox(text: s["summary"]?.string ?? "", placeholder: "Turn a new filing into a checked record.", interactive: interactive) { model.setSetting("summary", .string($0)) }
            }
            labelled("Kind of crew") {
                HStack(spacing: 0) {
                    ForEach(["system", "builder"], id: \.self) { k in
                        let on = (s["kind"]?.string ?? "builder") == k
                        let label = Text(k == "system" ? "System crew" : "Builder crew").wbFont(12.5, .semibold)
                            .foregroundStyle((on ? t.window : t.text).color)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background((on ? t.text : t.surface).color, in: RoundedRectangle(cornerRadius: 6))
                        if interactive { Button { model.setSetting("kind", .string(k)) } label: { label }.buttonStyle(.plain) } else { label }
                    }
                }
                .padding(2).background(t.control.color, in: RoundedRectangle(cornerRadius: 8))
                Text("A system crew runs inside the product. A builder crew builds or changes the product.").wbFont(11.5).foregroundStyle(t.text2.color)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Serves intent").wbFont(12.5).foregroundStyle(t.text2.color)
                    Spacer()
                    ChoiceBox(title: s["use_case"]?.string ?? "none yet", options: useCases, interactive: interactive) { model.setSetting("use_case", $0 == "-" ? nil : .string($0)) }
                        .frame(width: 160)
                }
                InspectorRow(key: "Budget", value: budgetLine(budget))
                HStack {
                    Text("Data class").wbFont(12.5).foregroundStyle(t.text2.color)
                    Spacer()
                    ChoiceBox(title: s["data_class"]?.string ?? "from the use case",
                              options: [Option(id: "-", label: "from the use case")] + DataClass.allCases.map { Option(id: $0.rawValue, label: $0.rawValue) },
                              interactive: interactive) { model.setSetting("data_class", $0 == "-" ? nil : .string($0)) }
                        .frame(width: 160)
                }
                HStack {
                    Text("Finish line").wbFont(12.5).foregroundStyle(t.text2.color)
                    Spacer()
                    FieldBox(text: finish?.properties["check"]?.string ?? "", placeholder: "a check that exits 0", mono: true, interactive: interactive) { model.setFinish("check", $0) }
                        .frame(width: 160)
                }
                InspectorRow(key: "Writes to", value: writesTo)
            }
            if budget != nil {
                HStack(spacing: 6) {
                    budgetField("Minutes", "minutes", budget)
                    budgetField("$ a case", "per_case_usd", budget)
                    budgetField("Rounds", "rounds", budget)
                }
            }
            if !ready.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(ready.count) problem\(ready.count == 1 ? "" : "s") before this can rehearse").wbFont(12.5, .semibold).foregroundStyle(t.needsText.color)
                    Text(ready.joined(separator: " · ")).wbFont(12).foregroundStyle(t.needsText.color).fixedSize(horizontal: false, vertical: true)
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(t.diffDelFill.color, in: RoundedRectangle(cornerRadius: 10))
            }
            if let r = model.saveRefusal, model.readOnly { Text(r).wbFont(12).foregroundStyle(t.mockInk.color).fixedSize(horizontal: false, vertical: true) }
            if model.designer { DrawRepoBox(model: model, interactive: interactive) }   // LAB-2799
            if model.designer { FieldZonesBox(model: model, interactive: interactive) }   // LAB-2802 (polish)
        }
    }

    private var useCases: [Option] {
        [Option(id: "-", label: "none")] + (model.checkContext.intake?.useCases ?? []).map { Option(id: $0.id, label: $0.id) }
    }

    private var writesTo: String {
        let ws = model.graph.roles.compactMap { r -> String? in r.properties["writes"].map { $0.strings.joined(separator: ", ") } }.filter { !$0.isEmpty }
        if !ws.isEmpty { return ws.joined(separator: " · ") }
        let result = model.graph.block("finish")?.properties["result"]?.string
        return result.map { "a \($0)" } ?? "nothing yet"
    }

    private func budgetLine(_ b: Budget?) -> String {
        guard let b else { return "none yet" }
        var parts: [String] = []
        if let m = b.minutes { parts.append(m < 1 ? "\(Int(m * 60)) s" : "\(m.formatted()) min") }
        if let d = b.perCaseDollars { parts.append("$\(String(format: "%.2f", d)) a case") }
        if let d = b.dollars { parts.append("$\(d.formatted())") }
        if let r = b.rounds { parts.append("\(r) round\(r == 1 ? "" : "s")") }
        return parts.isEmpty ? "none yet" : parts.joined(separator: " · ")
    }

    private func budgetField(_ label: String, _ key: String, _ b: Budget?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).wbFont(11).foregroundStyle(t.text2.color)
            FieldBox(text: b?.values[key]?.double.map { $0.formatted() } ?? "", placeholder: "—", mono: true, interactive: interactive) {
                model.setBudget("budget", key, Double($0))
            }
        }
    }

    private func labelled<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).wbFont(12.5, .semibold).foregroundStyle(t.text.color)
            c()
        }
    }
}

// MARK: - The empty recipe's type strip (§ 11.3, screen 02-4)

struct TypeStrip: View {
    @Bindable var model: WorkbenchModel
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Start from a type, or drag blocks into the slots").wbFont(13, .semibold).foregroundStyle(t.text.color)
                ForEach(RecipeTypes.all.filter { $0.crew == .system }.prefix(3)) { chip($0) }
            }
            HStack(spacing: 8) {
                ForEach(RecipeTypes.all.filter { $0.crew == .builder }.prefix(2)) { chip($0) }
                ForEach([RecipeTypes.named("two-answers-judge")!]) { chip($0) }
                Text("All \(RecipeTypes.all.count) types in the Library ›").wbFont(12.5).foregroundStyle(t.text2.color)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(t.surface.color, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.separator.color, lineWidth: 1))
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 4)
        .background(t.canvas.color)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Start from a type")
    }

    private func chip(_ type: RecipeType) -> some View {
        SmallButton(title: type.chip, interactive: interactive) { model.startFrom(type) }
            .accessibilityIdentifier("type.\(type.id)")
    }
}

// MARK: - The Designer's run bar (§ 4.1; screens 02-2 to 02-4)

struct DesignerRunBar: View {
    @Bindable var model: WorkbenchModel
    @Environment(\.wbTheme) private var t
    @State private var showProblems = false

    var body: some View {
        let errors = model.problems.filter { $0.severity == .error }
        let ready = model.readiness
        HStack(spacing: 14) {
            Button { showProblems.toggle() } label: {
                Text(summary(errors: errors, ready: ready)).wbFont(12.5, .semibold).foregroundStyle(t.runBarInk.color)
            }
            .accessibilityIdentifier("runbar.problems")
            .popover(isPresented: $showProblems) { ProblemsList(model: model).environment(\.wbTheme, t) }
            if let first = errors.first {
                Text(first.message).wbFont(12.5).foregroundStyle(t.runBarInk.color.opacity(0.92)).lineLimit(1)
                Spacer(minLength: 8)
                ForEach(first.fixes.filter(\.isGraphFix).prefix(2)) { f in
                    runButton(f.title, primary: false) { model.apply(f) }
                }
            } else {
                if let m = model.message, !ready.isEmpty {
                    Text(m).wbFont(12).foregroundStyle(t.runBarInk.color.opacity(0.85)).lineLimit(1)
                } else if !ready.isEmpty {
                    Text("open slots are allowed while you design; Rehearse stays off until they are filled or removed").wbFont(12).foregroundStyle(t.runBarInk.color.opacity(0.85)).lineLimit(1)
                } else {
                    (Text(model.isDirty ? "not saved · " : "saved to ") + Text(model.savedTo).font(.system(size: 12, design: .monospaced))
                     + Text(model.isDirty ? "" : " · layout in .layout.json")).wbFont(12).foregroundStyle(t.runBarInk.color.opacity(0.85)).lineLimit(1)
                }
                Text("↶ \(model.undoSteps) steps of undo").wbFont(12).foregroundStyle(t.runBarInk.color.opacity(0.8))
                Spacer(minLength: 8)
                if let p = model.projection { ProjectionChip(projection: p) }   // V2 F9 batch 3 (LAB-2638)
                runButton("Rehearse", primary: false, enabled: ready.isEmpty && model.rehearseProjectRoot != nil) { model.startRehearse() }
                    .help(ready.isEmpty ? "Rehearse the saved recipe on the emulator (⌘R)" : "Fill or remove the open slots first.")
                    .accessibilityIdentifier("runbar.rehearse")
            }
            // LAB-2683: ⌘Z / ⇧⌘Z are the Edit menu's, through the window's undo manager (`WindowUndoRouter`).
            WindowUndoAttachment(model: model).frame(width: 0, height: 0)
            if let h = model.saveAsLive {
                // Trials T3e: Save draft is never held; Save as live asks the must-pass trial sets first.
                SaveAsLiveButtons(model: h, enabled: model.saveRefusal == nil && model.isDirty)
            } else {
                runButton(model.isDirty && model.original == nil ? "Save draft" : "Save", primary: true, enabled: model.saveRefusal == nil && model.isDirty) { model.saveFromRunBar() }
                    .keyboardShortcut("s", modifiers: .command)
                    .help(model.saveRefusal ?? "Save the recipe file and its layout (⌘S)")
                    .accessibilityIdentifier("runbar.save")
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16).frame(height: 44)
        .background(colour(errors: errors, ready: ready).color)
    }

    private func summary(errors: [CanvasProblem], ready: [String]) -> String {
        if !errors.isEmpty { return "● \(errors.count) problem\(errors.count == 1 ? "" : "s")" }
        if !ready.isEmpty { return "● \(ready.count) problem\(ready.count == 1 ? "" : "s")" }
        let warnings = model.problems.count
        return warnings == 0 ? "● Ready · 0 problems" : "● Ready · \(warnings) warning\(warnings == 1 ? "" : "s")"
    }

    private func colour(errors: [CanvasProblem], ready: [String]) -> RGB {
        if !errors.isEmpty { return t.runBarProblems }
        if !ready.isEmpty { return t.runBarWarnings }
        return t.runBarReady
    }

    private func runButton(_ title: String, primary: Bool, enabled: Bool = true, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).wbFont(12.5, .semibold)
                .foregroundStyle((primary ? t.onAccent : t.text).color)
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background((primary ? t.accent : t.surface).color, in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.55)
        .accessibilityLabel(title)
    }
}
