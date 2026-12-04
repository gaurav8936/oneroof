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

    public init(model: WorkbenchModel, theme: ThemeName = .daylight) { self.model = model; self.theme = theme }
    init(model: WorkbenchModel, theme: ThemeName, snapshot: Bool) { self.model = model; self.theme = theme; self.snapshot = snapshot }

    public var body: some View {
        let t = theme.tokens
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                PaletteView(model: model, interactive: !snapshot).frame(width: 232)
                Divider()
                VStack(spacing: 0) {
                    WorkbenchToolbar(model: model)
                    Divider()
                    Group {
                        if snapshot { WorkbenchCanvas(model: model, interactive: false) } else { CanvasHost(model: model) }
                    }
                    helpLine
                }
                Divider()
                InspectorView(model: model, scrolls: !snapshot).frame(width: 300)
            }
            RunBarView(model: model)
        }
        .background(t.window.color)
        .environment(\.wbTheme, t)
        .environment(\.colorScheme, t.isDark ? .dark : .light)
    }

    private var helpLine: some View {
        let t = theme.tokens
        return HStack(spacing: 14) {
            if let m = model.message {
                Text(m).foregroundStyle(t.needsText.color).accessibilityAddTraits(.updatesFrequently)
            } else {
                Text(model.modelsLine)
                Text("·")
                Text("drag a port to wire it · drop a block on a wire to insert it")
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
    @Environment(\.wbTheme) private var t

    var body: some View {
        HStack(spacing: 10) {
            Text(model.title).wbFont(15, .semibold, mono: true).foregroundStyle(t.text.color).lineLimit(1)
            Text(model.kindTag).wbFont(10, .bold).foregroundStyle(t.accentText.color)
                .padding(.horizontal, 6).padding(.vertical, 2).background(t.accent.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
            Text(model.version).wbFont(12).foregroundStyle(t.text2.color).lineLimit(1)
            Spacer(minLength: 8)
            Text("\(Int((model.zoom * 100).rounded())) %").wbFont(11, mono: true).foregroundStyle(t.text3.color)
                .accessibilityLabel("Zoom \(Int((model.zoom * 100).rounded())) percent")
            button("Tidy layout") { model.tidy() }.keyboardShortcut("l", modifiers: [.command, .shift])
            button("Fit") { withAnimation(WBMotion.snappy) { model.fit() } }
            button("100%") { withAnimation(WBMotion.snappy) { model.actualSize() } }
        }
        .padding(.horizontal, 16).frame(height: 46)
        .background(t.canvas.color)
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
                ForEach(model.palette, id: \.section) { section in
                    Text(section.section.uppercased()).wbFont(10.5, .bold).foregroundStyle(t.text2.color).padding(.top, 8)
                    ForEach(section.items) { item in row(item) }
                }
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
    @Environment(\.wbTheme) private var t

    var body: some View {
        Scrolling(enabled: scrolls) {
            VStack(alignment: .leading, spacing: 12) {
                switch model.selection {
                case .block(let id): if let b = model.graph.block(id) ?? model.graph.ghosts.first(where: { $0.id == id }) { block(b) }
                case .wire(let id): if let w = model.graph.wire(id) { wire(w) }
                case .frame(let id): if let f = model.graph.frame(id) { frame(f) }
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
            let ok = o.feeds(i)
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
        if let b = f.budget { ForEach(b.values.keys.sorted(), id: \.self) { k in row(k, b.values[k].map { "\($0.double.map { $0.formatted() } ?? $0.string ?? "…")" } ?? "") } }
    }
}

/// The run bar (§ 4.1): state colour, problems count, what is saved where, steps of undo.
struct RunBarView: View {
    @Bindable var model: WorkbenchModel
    @Environment(\.wbTheme) private var t

    var body: some View {
        HStack(spacing: 14) {
            Text("● Ready · 0 problems").wbFont(12.5, .semibold).foregroundStyle(t.runBarInk.color)
                .accessibilityLabel("Ready, no problems. Checks arrive with F2.")
            Text("saved: \(model.savedTo)").wbFont(12).foregroundStyle(t.runBarInk.color.opacity(0.8))
            Text("↶ \(model.undoSteps) steps of undo").wbFont(12).foregroundStyle(t.runBarInk.color.opacity(0.8))
            Spacer()
            Button("Undo") { model.undo() }.keyboardShortcut("z", modifiers: .command).disabled(!model.canUndo)
            Button("Redo") { model.redo() }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!model.canRedo)
        }
        .buttonStyle(.plain)
        .foregroundStyle(t.runBarInk.color)
        .padding(.horizontal, 16).frame(height: 44)
        .background(t.runBarReady.color)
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
