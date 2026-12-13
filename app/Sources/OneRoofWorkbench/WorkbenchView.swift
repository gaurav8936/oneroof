import SwiftUI
import OneRoofCore

// LAB-2592 · V2 F1 · The workbench shell (design reference V2 § 4.1): palette (232) | toolbar + canvas + help line |
// inspector (300), run bar along the bottom. Part 1 draws and edits the graph; checks (F2), the condition picker (F3)
// and Rehearse (F4) fill the inspector and run bar later.

public struct WorkbenchView: View {
    @Bindable var model: WorkbenchModel
    let theme: ThemeName
    /// Snapshots render without the AppKit event catcher (ImageRenderer cannot draw an NSView).
    var snapshot = false
    /// LAB-3129 · Right inspector starts collapsed on live canvases so the diagram gets full width; opens on toggle or selection.
    @State private var inspectorOpen = false

    public init(model: WorkbenchModel, theme: ThemeName = .daylight) { self.model = model; self.theme = theme }
    init(model: WorkbenchModel, theme: ThemeName, snapshot: Bool) { self.model = model; self.theme = theme; self.snapshot = snapshot }

    public var body: some View {
        // V2 F9 batch 4 (LAB-2656): presentation mode replaces the workbench with the read-only walk.
        if let p = model.presenting {
            let t = theme.tokens
            PresentationView(model: model, presentation: p, snapshot: snapshot)
                .environment(\.wbTheme, t).environment(\.colorScheme, t.isDark ? .dark : .light)
        } else { workbench }
    }

    private var workbench: some View {
        let t = theme.tokens
        let showInspector = snapshot || inspectorOpen
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                PaletteView(model: model, interactive: !snapshot).resizableColumn(.designerPalette, edge: .trailing)   // LAB-3097
                Divider()
                VStack(spacing: 0) {
                    WorkbenchToolbar(model: model, interactive: !snapshot, inspectorOpen: $inspectorOpen)
                        .zIndex(2)
                    Divider()
                    if model.isReplayingRun { RunReplayHeader(model: model, interactive: !snapshot) }   // V2 F9 batch 1 (LAB-2649)
                    else { RehearseHeader(model: model, interactive: !snapshot) }   // V2 F4 (nothing while designing)
                    // V2 F3: the empty recipe's "Start from a type" strip (§ 11.3).
                    if model.showsTypeStrip && model.rehearse == nil && model.inFlight == nil { TypeStrip(model: model, interactive: !snapshot) }
                    InFlightHeader(model: model)   // V2 F7 (nothing while designing)
                    Group {
                        if model.viewMode == .yaml { YAMLView(model: model, interactive: !snapshot) }
                        else if snapshot { WorkbenchCanvas(model: model, interactive: false) } else { CanvasHost(model: model, id: "designer") }
                    }
                    .overlay { VersionsLayer(model: model, interactive: !snapshot) }   // V2 F9: compare, history, ⇧⌘K
                    .overlay(alignment: .bottomTrailing) { if model.showsCapabilities && model.viewMode == .graph { CapabilityLegendView(model: model, interactive: !snapshot) } }   // V2 F9 batch 3 (LAB-2638)
                    .overlay(alignment: .bottomLeading) { if model.showsFieldZones && model.viewMode == .graph { FieldZoneLegend(model: model) } }   // LAB-2802 (polish)
                    if model.viewMode == .graph { if model.isRehearsing { RehearseSummaryCard(model: model) } else if model.isInFlight { InFlightHelpLine(model: model) } else { helpLine } }
                }
                if showInspector {
                    Divider()
                    VStack(spacing: 0) {
                        InspectorCollapseBar(interactive: !snapshot) { inspectorOpen = false }
                        Group {
                            if let r = model.rehearse { RehearseInspector(model: model, rehearse: r, scrolls: !snapshot) }
                            else if let f = model.inFlight { InFlightInspector(model: model, inFlight: f, scrolls: !snapshot) }   // V2 F7
                            else { InspectorView(model: model, scrolls: !snapshot, interactive: !snapshot) }
                        }
                    }
                    .resizableColumn(.designerInspector, edge: .leading)   // LAB-3097
                }
            }
            if let rr = model.runReplay, model.isReplayingRun { RunReplayRunBar(model: model, replay: rr) }   // V2 F9 batch 1 (LAB-2649)
            else if let r = model.rehearse { RehearseRunBar(model: model, rehearse: r) }
            else if let f = model.inFlight { InFlightRunBar(model: model, inFlight: f) }   // V2 F7
            else { RunBarView(model: model) }
        }
        .onChange(of: model.selection) { _, sel in
            if !snapshot && sel != .none { inspectorOpen = true }
        }
        .background { if !snapshot { WorkbenchShortcuts(model: model); ClipboardShortcuts(model: model) } }   // + ⌘C / ⌘V (F9 batch 4, LAB-2654)
        .background(t.window.color)
        .environment(\.wbTheme, t)
        .environment(\.colorScheme, t.isDark ? .dark : .light)
    }

    private var helpLine: some View {
        let t = theme.tokens
        return HStack(spacing: 14) {
            if let m = model.message {
                Text(m).foregroundStyle((model.messageIsWarning ? t.mockInk : t.needsText).color).accessibilityAddTraits(.updatesFrequently)
            } else if model.selection.blockIds.count > 1 {
                Text("\(model.selection.blockIds.count) blocks selected · drag one to move them all · ⌥⌘0 zooms to them")
            } else {
                Text(model.modelsLine)
                Text("·")
                Text("⌘K adds a block · ⌥→ wires to the next · drag on empty canvas to select")
            }
            Spacer()
        }
        .wbFont(12).foregroundStyle(t.text2.color)
        .padding(.horizontal, 16).frame(height: 30)
        .background(t.canvas.color)
    }
}

struct WorkbenchToolbar: View {
    @Bindable var model: WorkbenchModel
    /// False for snapshots: a `Menu` is a platform view ImageRenderer cannot draw.
    var interactive = true
    /// LAB-2797 · nil: the full row when it fits the toolbar's width, else the compact row (its view toggles in one
    /// "View ▾" overflow menu). true / false force one (tests measure both).
    var compact: Bool? = nil
    var inspectorOpen: Binding<Bool>? = nil
    @Environment(\.wbTheme) private var t

    var body: some View {
        Group {
            switch compact {
            case true?: row(compact: true)
            case false?: row(compact: false)
            case nil: ViewThatFits(in: .horizontal) { row(compact: false); row(compact: true) }
            }
        }
        .padding(.horizontal, 16).frame(height: 46)
        .background(t.canvas.color)
    }

    /// What the compact row moves into "View ▾" (the view toggles; the modes and menus stay on the row).
    static let overflowItems = ["Tidy layout", "Zoom in", "Zoom out", "Fit", "Selection", "100%", "Present", "Capabilities", "Search"]

    private func row(compact: Bool) -> some View {
        HStack(spacing: 8) {
            Text(model.title).wbFont(15, .semibold, mono: true).foregroundStyle(t.text.color).lineLimit(1).fixedSize(horizontal: !compact && !model.designer, vertical: false)
            Text(model.kindTag).wbFont(10, .bold).foregroundStyle(t.accentText.color).fixedSize()
                .padding(.horizontal, 6).padding(.vertical, 2).background(t.accent.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
            if !model.designer || compact {
                Text(model.version).wbFont(12).foregroundStyle(t.text2.color).lineLimit(1)
                    .fixedSize(horizontal: !compact, vertical: false)
                    .layoutPriority(-1)
            }
            Spacer(minLength: 4)
            if model.viewMode == .graph && !interactive {
                Text("Frame ▾").wbFont(12.5, .medium).foregroundStyle(t.text.color).fixedSize()
            }
            if model.viewMode == .graph && interactive {
                Menu {
                    ForEach(DataClass.allCases, id: \.self) { c in
                        Button("\(c.rawValue.capitalized) zone round the selection") { model.frameSelection(.zone, dataClass: c) }
                    }
                    Divider()
                    Button("Lane round the selection") { model.frameSelection(.lane) }
                } label: { Text("Frame ▾").wbFont(12.5, .medium).foregroundStyle(t.text.color) }
                .menuStyle(.borderlessButton).fixedSize()
                .disabled(model.selection.blockIds.isEmpty)
                .accessibilityLabel("Frame the selection")
            }
            if compact {
                if model.viewMode == .graph { overflowMenu; compactKeys }
            } else {
                if model.viewMode == .graph {
                    button(model.designer ? "Tidy" : "Tidy layout") { model.tidy() }.keyboardShortcut("l", modifiers: [.command, .shift])
                    ZoomControls(model: model, id: "designer", style: .toolbar, interactive: interactive, showPercent: true, showActualSize: true, keyboardShortcuts: true)
                    if !model.designer { button("Selection") { withAnimation(WBMotion.snappy) { model.zoomToSelection() } }.disabled(model.selection == .none) }
                    if !model.designer { button("Present") { model.startPresentation() }.keyboardShortcut("p", modifiers: [.command, .option]) }
                    else if interactive {
                        Button("Present") { model.startPresentation() }.keyboardShortcut("p", modifiers: [.command, .option])
                            .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
                    }
                }
            }
            VersionsToolbarItems(model: model, interactive: interactive, showsSearch: !compact && !model.designer)   // V2 F9
            if !compact { CapabilityToggle(model: model, interactive: interactive) }   // V2 F9 batch 3 (LAB-2638)
            // V2 F4; in the Factory's Designer, Rehearse is a tab of the Build header instead (V2 F3, the toolbar is full).
            if !model.designer { RehearseToolbarButton(model: model, interactive: interactive) }
            graphYAML
            if let inspectorOpen {
                InspectorToggleButton(isOpen: inspectorOpen, interactive: interactive)
            }
        }
    }

    /// LAB-3104 · the compact row's keys. A shortcut on an item inside a closed SwiftUI `Menu` never fires, so with the
    /// row compact (the Designer at any usual window width) ⌘= / ⌘− / ⇧⌘L / ⌥⌘P did nothing. The same actions as hidden
    /// buttons on the row keep the keys working; the menu items still show the keys.
    @ViewBuilder private var compactKeys: some View {
        if interactive {
            ZStack {
                Button("Zoom in") { withAnimation(WBMotion.snappy) { model.zoomIn() } }.keyboardShortcut("=", modifiers: .command)
                Button("Zoom in") { withAnimation(WBMotion.snappy) { model.zoomIn() } }.keyboardShortcut("+", modifiers: .command)
                Button("Zoom out") { withAnimation(WBMotion.snappy) { model.zoomOut() } }.keyboardShortcut("-", modifiers: .command)
                Button("Tidy layout") { model.tidy() }.keyboardShortcut("l", modifiers: [.command, .shift])
                Button("Present") { model.startPresentation() }.keyboardShortcut("p", modifiers: [.command, .option])
            }
            .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
        }
    }

    /// LAB-2797 · the compact row's overflow: layout and zoom, the Capabilities overlay (ticked when on) and Search.
    @ViewBuilder private var overflowMenu: some View {
        let label = Text(model.showsCapabilities ? "View ▾ ●" : "View ▾").wbFont(12.5, .medium).foregroundStyle((model.showsCapabilities ? t.accentText : t.text).color)
        if interactive {
            Menu {
                Button("Tidy layout") { model.tidy() }.keyboardShortcut("l", modifiers: [.command, .shift])
                Button("Zoom in") { withAnimation(WBMotion.snappy) { model.zoomIn() } }.keyboardShortcut("=", modifiers: .command)
                Button("Zoom out") { withAnimation(WBMotion.snappy) { model.zoomOut() } }.keyboardShortcut("-", modifiers: .command)
                Button("Fit") { withAnimation(WBMotion.snappy) { model.fit() } }
                if !model.designer { Button("Zoom to the selection") { withAnimation(WBMotion.snappy) { model.zoomToSelection() } }.disabled(model.selection == .none) }
                Button("100%") { withAnimation(WBMotion.snappy) { model.actualSize() } }
                Button("Present") { model.startPresentation() }.keyboardShortcut("p", modifiers: [.command, .option])   // V2 F9 batch 4 (LAB-2656)
                Divider()
                Button((model.showsCapabilities ? "✓ " : "") + "Capabilities") { model.toggleCapabilities() }
                Button((model.showsFieldZones ? "✓ " : "") + "Field zones") { model.toggleFieldZones() }   // LAB-2802 (polish)
                Button("Search ⇧⌘K") { model.openProjectSearch() }
            } label: { label }
            .menuStyle(.borderlessButton).fixedSize()
            .accessibilityLabel("View: layout, zoom, capabilities and search")
            .accessibilityIdentifier("toolbar.overflow")
        } else {
            label.fixedSize().accessibilityIdentifier("toolbar.overflow")
        }
    }

    /// Graph | YAML (§ 4.1 toolbar, § 13.3; ⌘⇧Y).
    private var graphYAML: some View {
        HStack(spacing: 0) {
            ForEach([WorkbenchViewMode.graph, .yaml], id: \.self) { mode in
                let on = model.viewMode == mode
                Button { if !on { model.toggleViewMode() } } label: {
                    Text(mode == .graph ? "Graph" : "YAML").wbFont(12, .semibold).fixedSize()
                        .foregroundStyle((on ? t.text : t.text2).color)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(on ? t.surface.color : .clear, in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(mode == .graph ? "Graph" : "YAML")
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(2)
        .background(t.control.color, in: RoundedRectangle(cornerRadius: 7))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Graph or YAML, command shift Y")
    }

    private func button(_ s: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(s).wbFont(12.5, .medium).foregroundStyle(t.text.color)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(t.control.color, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(t.separator.color, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(s)
    }
}

/// The palette (§ 4.1, Appendix A recipe set): each item drags as a `BlockTemplate`; a click adds it after the
/// selected block (the keyboard path until ⌘K lands in part 2).
struct PaletteView: View {
    @Bindable var model: WorkbenchModel
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        Scrolling(enabled: interactive) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("BLOCKS").wbFont(11, .bold).foregroundStyle(t.text2.color)
                    Spacer()
                    Text("drag onto the canvas").wbFont(11).foregroundStyle(t.text3.color)
                }
                .padding(.bottom, 4)
                ForEach(model.palette.filter { !$0.items.isEmpty }, id: \.section) { section in
                    Text(section.section.uppercased()).wbFont(10.5, .bold).foregroundStyle(t.text2.color).padding(.top, 8)
                    ForEach(section.items) { item in row(item) }
                }
                PartsPaletteSection(model: model, interactive: interactive)   // V2 F9
            }
            .padding(12)
        }
        .background(t.sidebar.color)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Palette")
    }

    @ViewBuilder private func row(_ item: BlockTemplate) -> some View {
        let r = HStack(spacing: 10) {
            BlockFace(block: item.block(id: item.id), ghost: false, state: .normal, zoom: 0.2)
                .frame(width: 30, height: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.label).wbFont(12.5, .semibold).foregroundStyle(t.text.color)
                if let s = item.sub { Text(s).wbFont(11).foregroundStyle(t.text2.color).lineLimit(1) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(t.surface.color, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(t.separator.color, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 9))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.label), \(item.kind.spoken)")
        .accessibilityHint("Adds it after the selected block")
        .accessibilityIdentifier("palette.\(item.id)")
        .accessibilityAddTraits(.isButton)
        if interactive {
            r.onTapGesture { model.addFromPalette(item) }
                .accessibilityAction { model.addFromPalette(item) }
                .draggable(BlockTemplateDrag(item)) {
                    BlockFace(block: item.block(id: item.id), ghost: false, state: .normal, zoom: 1)
                        .frame(width: CanvasMetrics.blockWidth(item.kind), height: CanvasMetrics.blockHeight)
                        .environment(\.wbTheme, t)
                }
        } else { r }
    }
}

/// The inspector (§ 4.1): what is selected and its type tag, then its fields. Read-only in part 1; editing and
/// evidence arrive with F3.
struct InspectorView: View {
    @Bindable var model: WorkbenchModel
    var scrolls = true
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        if model.designer { DesignerInspector(model: model, scrolls: scrolls, interactive: interactive) } else { preview }
    }

    private var preview: some View {
        Scrolling(enabled: scrolls) {
            VStack(alignment: .leading, spacing: 12) {
                switch model.selection {
                case .block(let id): if let b = model.graph.block(id) ?? model.graph.ghosts.first(where: { $0.id == id }) { block(b) }
                case .wire(let id): if let w = model.graph.wire(id) { wire(w) }
                case .frame(let id): if let f = model.graph.frame(id) { frame(f) }
                case .blocks(let ids):
                    header("\(ids.count) BLOCKS", tag: nil)
                    ForEach(ids.sorted(), id: \.self) { id in
                        Text(model.graph.block(id)?.label ?? id).wbFont(12.5).foregroundStyle(t.text.color)
                    }
                    Text("Frame ▾ puts them in a zone or a lane; ⌥⌘0 zooms to them; Delete removes them.").wbFont(12).foregroundStyle(t.text2.color)
                case .none:
                    header("NOTHING SELECTED", tag: nil)
                    Text("Click a block, a wire or a frame. Drag a port to wire two blocks; the canvas joins an output only to an input of the same type.")
                        .wbFont(12.5).foregroundStyle(t.text2.color)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(t.surface.color)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Inspector")
    }

    private func header(_ s: String, tag: String?) -> some View {
        HStack {
            Text(s).wbFont(11, .bold).foregroundStyle(t.text2.color)
            Spacer()
            if let tag { Text(tag.uppercased()).wbFont(10, .bold).foregroundStyle(t.text.color).padding(.horizontal, 6).padding(.vertical, 2).background(t.control.color, in: RoundedRectangle(cornerRadius: 4)) }
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(k).wbFont(12.5).foregroundStyle(t.text2.color)
            Spacer(minLength: 12)
            Text(v).wbFont(12, mono: true).foregroundStyle(t.text.color).multilineTextAlignment(.trailing)
        }
    }

    @ViewBuilder private func block(_ b: Block) -> some View {
        header("BLOCK", tag: b.kind.spoken)
        Text(b.label).wbFont(20, .semibold).foregroundStyle(t.text.color)
        if let s = b.sub { Text(s).wbFont(12.5).foregroundStyle(t.text2.color) }
        row("Id", b.id)
        row("In", b.ports.inputs.isEmpty ? "—" : b.ports.inputs.map { "\($0.name): \($0.type)" }.joined(separator: "\n"))
        row("Out", b.ports.outputs.isEmpty ? "—" : b.ports.outputs.map { "\($0.name): \($0.type)" }.joined(separator: "\n"))
        if let tr = b.typeRef { row("Plays it", "\(tr.part.rawValue) · \(tr.name)") }
        if b.tag == .plugIn, let f = b.properties["model_file"]?.string { row("Model file", f) }
        if let p = model.problems.first(where: { $0.blocks.contains(b.id) }) {
            Text("\(p.check) · \(p.message)").wbFont(12.5, .semibold).foregroundStyle(t.needsText.color)
                .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                .background(t.diffDelFill.color, in: RoundedRectangle(cornerRadius: 8))
        }
        if let n = model.notes[b.id] {
            Text("NOTE").wbFont(10.5, .bold).foregroundStyle(t.text2.color).padding(.top, 4)
            Text(n).wbFont(12.5).foregroundStyle(t.text.color)
        }
        Text(model.speech.sentence(b)).wbFont(12).foregroundStyle(t.text2.color).padding(.top, 4)
    }

    @ViewBuilder private func wire(_ w: GraphWire) -> some View {
        header("WIRE", tag: w.isSendBack ? "send-back" : nil)
        Text("\(w.from.block).\(w.from.port) → \(w.to.block).\(w.to.port)").wbFont(12, mono: true).foregroundStyle(t.text.color)
        row("When", w.when?.chip ?? "always")
        if let s = w.says { Text("“\(s)”").wbFont(12.5).foregroundStyle(t.text2.color) }
        let o = model.graph.block(w.from.block)?.ports.output(w.from.port)?.type
        let i = model.graph.block(w.to.block)?.ports.input(w.to.port)?.type
        if let o, let i {
            let ok = model.portTypes.feeds(o, i)
            Text(verbatim: "Type check \(ok ? "passes" : "fails"): \(o.rawValue) → \(i.rawValue)")
                .wbFont(12.5, .semibold).foregroundStyle((ok ? t.diffAddText : t.needsText).color)
                .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                .background((ok ? t.diffAddFill : t.diffDelFill).color, in: RoundedRectangle(cornerRadius: 8))
        }
        Text(model.speech.wire(w)).wbFont(12).foregroundStyle(t.text2.color)
    }

    @ViewBuilder private func frame(_ f: GraphFrame) -> some View {
        header("FRAME", tag: f.kind.rawValue)
        Text(FrameLabel.text(f)).wbFont(14, .semibold).foregroundStyle(t.text.color)
        row("Holds", "\(f.members.count) blocks")
        if f.kind == .zone { row("Data class", f.dataClass?.rawValue ?? "not set") }
        if f.kind == .pattern { Text("Dragging a block out of this frame warns: the pattern's rule stops applying to it.").wbFont(12).foregroundStyle(t.text2.color) }
        if let b = f.budget { ForEach(b.values.keys.sorted(), id: \.self) { k in row(k, b.values[k].map { "\($0.double.map { $0.formatted() } ?? $0.string ?? "…")" } ?? "") } }
    }
}

/// The run bar (§ 4.1): state colour, problems count, what is saved where, steps of undo.
struct RunBarView: View {
    @Bindable var model: WorkbenchModel
    @Environment(\.wbTheme) private var t
    @State private var showProblems = false

    var body: some View {
        if model.designer {
            // Trials T4c: the impact of the unsaved recipe, above the run bar, while it is not saved.
            VStack(spacing: 0) {
                ImpactPanelHost(projectRoot: model.impactProjectRoot, place: "Factory", revision: model.impactRevision, dirty: model.isDirty,
                                pending: { model.impactPending })
                if let h = model.saveAsLive { SaveAsLiveBar(model: h) }   // Trials T3e: the hold, above the run bar
                DesignerRunBar(model: model)
            }
        } else { preview }
    }

    private var preview: some View {
        HStack(spacing: 14) {
            // F2: the canvas checks' count; click for the list and its fixes (⌘' selects the next problem).
            Button { showProblems.toggle() } label: {
                Text(CanvasChecks.summary(model.problems)).wbFont(12.5, .semibold).foregroundStyle(t.runBarInk.color)
            }
            .accessibilityLabel(CanvasChecks.summary(model.problems).dropFirst(2))
            .accessibilityIdentifier("runbar.problems")
            .popover(isPresented: $showProblems) { ProblemsList(model: model).environment(\.wbTheme, t) }
            if model.safeFixCount > 0 {
                Button("Fix all safe") { model.fixAllSafe() }.accessibilityIdentifier("runbar.fixAllSafe")
            }
            Text("saved: \(model.savedTo)").wbFont(12).foregroundStyle(t.runBarInk.color.opacity(0.8))
            Text("↶ \(model.undoSteps) steps of undo").wbFont(12).foregroundStyle(t.runBarInk.color.opacity(0.8))
            Spacer()
            if let p = model.projection { ProjectionChip(projection: p) }   // V2 F9 batch 3 (LAB-2638)
            Button("Undo") { model.undo() }.keyboardShortcut("z", modifiers: .command).disabled(!model.canUndo)
            Button("Redo") { model.redo() }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!model.canRedo)
        }
        .buttonStyle(.plain)
        .foregroundStyle(t.runBarInk.color)
        .padding(.horizontal, 16).frame(height: 44)
        .background(model.runBarColour(t).color)
    }
}

/// A ScrollView, or the plain content for snapshots (ImageRenderer does not draw a ScrollView's platform view).
struct Scrolling<Content: View>: View {
    var enabled: Bool
    @ViewBuilder var content: Content
    var body: some View {
        if enabled { ScrollView { content } } else { VStack(spacing: 0) { content; Spacer(minLength: 0) } }
    }
}
