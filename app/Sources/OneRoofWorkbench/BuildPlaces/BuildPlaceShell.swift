import SwiftUI
import OneRoofCore

// LAB-2524 · V2 F6 · The shell the Evals, Train and Ship build workbenches share (screens 04-1, 05-1, 06-1): the place
// header (name, Check | Build, tabs, Designing / Running on), a palette of blocks for that place, the shared canvas
// (F1) with its toolbar, an optional panel under the canvas, an inspector and the run bar. Each place's model owns a
// `WorkbenchModel` whose graph is drawn from the place's own file (golden set, pipeline, package, exam-run plan); the
// structure is edited through the palette and the inspector, which write that file, so the canvas never holds a second
// copy of it (the system map's pattern, F7: moving blocks is free, rewiring by hand is refused with the reason).

/// A palette row: what it adds and what clicking it does.
public struct BuildPaletteItem: Identifiable {
    public var id: String
    public var kind: BlockKind
    public var label: String
    public var sub: String
    public var enabled: Bool
    public var action: () -> Void
    public init(id: String, kind: BlockKind, label: String, sub: String, enabled: Bool = true, action: @escaping () -> Void = {}) {
        self.id = id; self.kind = kind; self.label = label; self.sub = sub; self.enabled = enabled; self.action = action
    }
}

/// The place header in Build mode, for any place (the Factory keeps its own, F3).
public struct BuildPlaceHeader<Trailing: View>: View {
    let place: String
    @Binding var mode: PlaceMode
    let tabs: [String]
    @Binding var tab: String
    var hints: String
    var interactive: Bool
    let trailing: Trailing
    @Environment(\.wbTheme) private var t

    public init(place: String, mode: Binding<PlaceMode>, tabs: [String], tab: Binding<String>, hints: String = "⌘K add a block · ⌘Z undo · ⌘1 Check · ⌘2 Build",
                interactive: Bool = true, @ViewBuilder trailing: () -> Trailing) {
        self.place = place; _mode = mode; self.tabs = tabs; _tab = tab; self.hints = hints; self.interactive = interactive; self.trailing = trailing()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Text(place).wbFont(17, .semibold).foregroundStyle(t.text.color)
                ModeSwitch(mode: $mode, interactive: interactive)
                Spacer()
                Text(hints).wbFont(11.5).foregroundStyle(t.text3.color)
            }
            HStack(spacing: 22) {
                ForEach(tabs, id: \.self) { tb in
                    let on = tab == tb
                    let label = VStack(spacing: 6) {
                        Text(tb).wbFont(13, on ? .semibold : .regular).foregroundStyle((on ? t.text : t.text2).color)
                        Rectangle().fill(on ? t.text.color : .clear).frame(height: 2)
                    }.fixedSize()
                    if interactive {
                        Button { tab = tb } label: { label }.buttonStyle(.plain)
                            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                            .accessibilityIdentifier("place.tab.\(tb)")
                    } else { label }
                }
                Spacer()
                trailing
            }
        }
        .padding(.horizontal, 24).padding(.top, 12)
        .background(t.window.color)
        .overlay(alignment: .bottom) { Rectangle().fill(t.separator.color).frame(height: 1) }
    }
}

struct BuildPlacePalette: View {
    let sections: [(String, [BuildPaletteItem])]
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        Scrolling(enabled: interactive) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("BLOCKS").wbFont(11, .bold).foregroundStyle(t.text2.color)
                    Spacer()
                    Text("click to add").wbFont(11).foregroundStyle(t.text3.color)
                }
                .padding(.bottom, 4)
                ForEach(sections, id: \.0) { section in
                    Text(section.0.uppercased()).wbFont(10.5, .bold).foregroundStyle(t.text2.color).padding(.top, 8)
                    ForEach(section.1) { item in row(item) }
                }
            }
            .padding(12)
        }
        .background(t.sidebar.color)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Palette")
    }

    @ViewBuilder private func row(_ item: BuildPaletteItem) -> some View {
        let block = Block(id: item.id, kind: item.kind, typeRef: nil, label: item.label)
        let r = HStack(spacing: 10) {
            BlockFace(block: block, ghost: false, state: .normal, zoom: 0.2).frame(width: 30, height: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.label).wbFont(12.5, .semibold).foregroundStyle((item.enabled ? t.text : t.text3).color)
                Text(item.sub).wbFont(11).foregroundStyle(t.text2.color).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(t.surface.color, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(t.separator.color, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 9))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.label), \(item.sub)")
        .accessibilityIdentifier("palette.\(item.id)")
        .accessibilityAddTraits(.isButton)
        if interactive && item.enabled {
            r.onTapGesture { item.action() }.accessibilityAction { item.action() }
        } else { r }
    }
}

/// The toolbar over a build canvas: the file, its kind tag, a line, Tidy layout, − zoom +, Fit, 100%, Graph | File.
struct BuildToolbar: View {
    @Bindable var model: WorkbenchModel
    @Binding var showsFile: Bool
    var inspectorOpen: Binding<Bool>? = nil
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        HStack(spacing: 10) {
            Text(model.title).wbFont(15, .semibold, mono: true).foregroundStyle(t.text.color).lineLimit(1)
            Text(model.kindTag).wbFont(10, .bold).foregroundStyle(t.diffAddText.color)
                .padding(.horizontal, 6).padding(.vertical, 2).background(t.diffAddFill.color, in: RoundedRectangle(cornerRadius: 4))
            Text(model.version).wbFont(12).foregroundStyle(t.text2.color).lineLimit(1)
            Spacer(minLength: 8)
            button("Tidy layout") { model.tidy() }
            ZoomControls(model: model, id: "build", style: .toolbar, interactive: interactive, showPercent: true, keyboardShortcuts: true)
            CapabilityToggle(model: model, interactive: interactive)
            HStack(spacing: 0) {
                ForEach([false, true], id: \.self) { file in
                    let on = showsFile == file
                    let label = Text(file ? "File" : "Graph").wbFont(12, .semibold).fixedSize()
                        .foregroundStyle((on ? t.text : t.text2).color)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(on ? t.surface.color : .clear, in: RoundedRectangle(cornerRadius: 6))
                    if interactive { Button { showsFile = file } label: { label }.buttonStyle(.plain) } else { label }
                }
            }
            .padding(2)
            .background(t.control.color, in: RoundedRectangle(cornerRadius: 7))
            if let inspectorOpen {
                InspectorToggleButton(isOpen: inspectorOpen, interactive: interactive)
            }
        }
        .padding(.horizontal, 16).frame(height: 46)
        .background(t.canvas.color)
    }

    @ViewBuilder private func button(_ title: String, _ action: @escaping () -> Void) -> some View {
        let label = Text(title).wbFont(12.5, .medium).foregroundStyle(t.text.color)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(t.separatorStrong.color.opacity(0.6), lineWidth: 1))
        if interactive { Button(action: action) { label }.buttonStyle(.plain) } else { label }
    }
}

/// The run bar along the bottom: a tinted bar with a headline, a line and up to two buttons.
struct BuildPlaceRunBar: View {
    enum Tone { case ready, running, warning, problem }
    let tone: Tone
    let headline: String
    let line: String
    var buttons: [(String, Bool, () -> Void)] = []
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        HStack(spacing: 12) {
            Text("● \(headline)").wbFont(13, .bold).foregroundStyle(dot.color).fixedSize()
            Text(line).wbFont(12.5).foregroundStyle(t.runBarInk.color.opacity(0.92)).lineLimit(2)
                .accessibilityIdentifier("build.runline")
            Spacer(minLength: 8)
            ForEach(Array(buttons.enumerated()), id: \.offset) { i, b in
                let primary = i == buttons.count - 1
                let label = Text(b.0).wbFont(12.5, .semibold).fixedSize()
                    .foregroundStyle((primary ? RGB(0x1D1D1F) : t.runBarInk).color.opacity(b.1 ? 1 : 0.5))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background((primary ? t.runBarInk : RGB(0xFFFFFF).opacity(0)).color, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(t.runBarInk.color.opacity(0.6), lineWidth: primary ? 0 : 1))
                if interactive && b.1 { Button(action: b.2) { label }.buttonStyle(.plain) } else { label }
            }
        }
        .padding(.horizontal, 16).frame(height: 48)
        .background(fill.color)
        .accessibilityElement(children: .contain)
    }

    private var fill: RGB {
        switch tone { case .ready: return t.runBarReady; case .running: return t.runBarRunning; case .warning: return t.runBarWarnings; case .problem: return t.runBarProblems }
    }
    private var dot: RGB {
        switch tone { case .ready: return RGB(0x6FA8FF); case .running: return RGB(0x5FD38A); case .warning: return RGB(0xF5C26B); case .problem: return RGB(0xFF8A82) }
    }
}

/// Palette | toolbar + canvas + panel + help | inspector, then the run bar.
struct BuildPlaceShell<Panel: View, Inspector: View, RunBar: View>: View {
    @Bindable var workbench: WorkbenchModel
    let palette: [(String, [BuildPaletteItem])]
    @Binding var showsFile: Bool
    let fileText: String
    let help: String
    var message: String?
    var snapshot = false
    @State private var inspectorOpen = false
    @ViewBuilder var panel: Panel
    @ViewBuilder var inspector: Inspector
    @ViewBuilder var runBar: RunBar
    @Environment(\.wbTheme) private var t

    private var showsInspector: Bool { snapshot || inspectorOpen }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                BuildPlacePalette(sections: palette, interactive: !snapshot)
                    .frame(minHeight: 0, maxHeight: .infinity, alignment: .top).clipped()
                    .resizableColumn(.buildPalette, edge: .trailing)
                Divider()
                VStack(spacing: 0) {
                    BuildToolbar(model: workbench, showsFile: $showsFile, inspectorOpen: $inspectorOpen, interactive: !snapshot)
                        .zIndex(2)
                    Divider()
                    if showsFile {
                        Scrolling(enabled: !snapshot) {
                            Text(fileText).wbFont(12, mono: true).foregroundStyle(t.text.color).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .topLeading).padding(16)
                        }
                        .background(t.canvas.color)
                    } else {
                        Group {
                            if snapshot { WorkbenchCanvas(model: workbench, interactive: false) } else { CanvasHost(model: workbench, id: "build") }
                        }
                        .overlay(alignment: .bottomTrailing) {
                            if workbench.showsCapabilities {
                                CapabilityLegendView(model: workbench, interactive: !snapshot)
                            }
                        }
                        .frame(minHeight: 300)
                        panel
                    }
                    HStack {
                        Text(message ?? workbench.message ?? help).wbFont(12)
                            .foregroundStyle(((message ?? workbench.message) != nil ? t.needsText : t.text2).color).lineLimit(2)
                            .accessibilityIdentifier("build.message")
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16).frame(height: 40)
                    .background(t.canvas.color)
                }
                .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                if showsInspector {
                    Divider()
                    VStack(spacing: 0) {
                        InspectorCollapseBar(interactive: !snapshot) { inspectorOpen = false }
                        inspector.frame(minHeight: 0, maxHeight: .infinity, alignment: .top).clipped()
                    }
                    .background(t.surface.color)
                    .resizableColumn(.buildInspector, edge: .leading)
                }
            }
            runBar
        }
        .onChange(of: workbench.selection) { _, sel in
            if !snapshot && sel != .none { inspectorOpen = true }
        }
        .background { if !snapshot { WorkbenchShortcuts(model: workbench) } }
        .background(t.window.color)
    }
}

/// Inspector scaffolding: a kicker with an EXAMPLE DATA / LIVE tag, a title, then content.
struct BuildInspector<Content: View>: View {
    let kicker: String
    var tag: String?
    let title: String
    var scrolls = true
    @ViewBuilder var content: Content
    @Environment(\.wbTheme) private var t

    var body: some View {
        Scrolling(enabled: scrolls) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(kicker.uppercased()).wbFont(11, .bold).foregroundStyle(t.text2.color)
                    Spacer()
                    if let tag {
                        Text(tag.uppercased()).wbFont(10, .bold).foregroundStyle(t.mockInk.color)
                            .padding(.horizontal, 6).padding(.vertical, 2).background(t.mockFill.color, in: RoundedRectangle(cornerRadius: 4))
                    }
                }
                Text(title).wbFont(17, .semibold).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
                content
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(t.window.color)
    }
}

/// A coloured note box (green passes, amber caution, red refused).
struct BuildPlaceNote: View {
    enum Tone { case good, caution, bad }
    let tone: Tone
    let title: String
    let text: String
    @Environment(\.wbTheme) private var t
    var body: some View {
        let (fill, ink): (RGB, RGB) = {
            switch tone {
            case .good: return (t.diffAddFill, t.diffAddText)
            case .caution: return (t.mockFill, t.mockInk)
            case .bad: return (t.needsText.opacity(0.12).over(t.window), t.needsText)
            }
        }()
        return VStack(alignment: .leading, spacing: 4) {
            Text(title).wbFont(12.5, .semibold).foregroundStyle(ink.color)
            Text(text).wbFont(12).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(fill.color, in: RoundedRectangle(cornerRadius: 10))
    }
}

extension WorkbenchModel {
    /// A build place's canvas: no recipe checks, structure locked, the previous view kept.
    static func buildCanvas(_ g: Graph, title: String, tag: String, line: String, keeping old: WorkbenchModel?, lock: String) -> WorkbenchModel {
        var layout = GraphLayout()
        if let old {
            layout = old.layout.pruned(to: g)
        }
        let wb = WorkbenchModel(graph: g, layout: layout, title: title, kindTag: tag, version: line, savedTo: "", palette: [])
        wb.checks = []
        wb.editor.structureLock = lock
        if let old {
            wb.viewport = old.viewport; wb.zoom = old.zoom; wb.pan = old.pan
            if case .block(let b) = old.selection, g.block(b) != nil { wb.selection = .block(b) }
            if case .frame(let f) = old.selection, g.frame(f) != nil { wb.selection = .frame(f) }
        }
        return wb
    }
}

/// A one-line field that commits on Return (snapshots draw the value as text).
struct BuildField: View {
    let text: String
    var mono = false
    var interactive = true
    let commit: (String) -> Void
    @State private var draft = ""
    @Environment(\.wbTheme) private var t

    init(text: String, mono: Bool = false, interactive: Bool = true, commit: @escaping (String) -> Void) {
        self.text = text; self.mono = mono; self.interactive = interactive; self.commit = commit
    }

    var body: some View {
        if interactive {
            TextField("", text: $draft)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12.5, design: mono ? .monospaced : .default))
                .onAppear { draft = text }
                .onChange(of: text) { _, n in draft = n }
                .onSubmit { commit(draft) }
        } else {
            Text(text).wbFont(12.5, mono: mono).foregroundStyle(t.text.color)
                .padding(.horizontal, 8).padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .trailing)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(t.separatorStrong.color.opacity(0.6)))
        }
    }
}
