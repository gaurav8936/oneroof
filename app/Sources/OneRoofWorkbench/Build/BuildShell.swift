import SwiftUI
import AppKit
import OneRoofCore

// LAB-2523 · V2 F5 · The shared pieces of the Intake and Agents Build workbenches (design reference V2 § 4.1; screens
// 01-1, 01-2, 03-1): the place header (place, Check | Build, tabs, the app's pickers on the right), the shell (palette
// 232 | toolbar + board + help line | inspector 300, run bar along the bottom), a palette section, and a small board
// canvas that draws blocks with F1's shapes (`BlockFace`), wires with chips, and frames (lanes, the built-in strip, the
// agent's output). These boards are laid out by their place (lanes, a chain, six slots round an agent), not by Tidy.

/// The header for a place's Build mode: place name, Check | Build, the shortcut hints, then the tabs.
public struct PlaceBuildHeader<Trailing: View>: View {
    let place: String
    @Binding var mode: PlaceMode
    let tabs: [(id: String, title: String, enabled: Bool)]
    @Binding var tab: String
    var interactive: Bool
    let trailing: Trailing
    @Environment(\.wbTheme) private var t

    public init(place: String, mode: Binding<PlaceMode>, tabs: [(id: String, title: String, enabled: Bool)], tab: Binding<String>,
                interactive: Bool = true, @ViewBuilder trailing: () -> Trailing) {
        self.place = place; _mode = mode; self.tabs = tabs; _tab = tab; self.interactive = interactive; self.trailing = trailing()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Text(place).wbFont(17, .semibold).foregroundStyle(t.text.color)
                ModeSwitch(mode: $mode, interactive: interactive)
                Spacer()
                Text("⌘K add a block · ⌘Z undo · ⌘R rehearse · ⌘S save · ⌘1 Check · ⌘2 Build").wbFont(11.5).foregroundStyle(t.text3.color)
            }
            HStack(spacing: 22) {
                ForEach(tabs, id: \.id) { tb in tabButton(tb) }
                Spacer()
                trailing
            }
        }
        .padding(.horizontal, 24).padding(.top, 12)
        .background(t.window.color)
        .overlay(alignment: .bottom) { Rectangle().fill(t.separator.color).frame(height: 1) }
    }

    @ViewBuilder private func tabButton(_ tb: (id: String, title: String, enabled: Bool)) -> some View {
        let on = tab == tb.id
        let label = VStack(spacing: 6) {
            Text(tb.title).wbFont(13, on ? .semibold : .regular).foregroundStyle((tb.enabled ? (on ? t.text : t.text2) : t.text3).color)
            Rectangle().fill(on ? t.text.color : .clear).frame(height: 2)
        }.fixedSize()
        if interactive {
            Button { if tb.enabled { tab = tb.id } } label: { label }
                .buttonStyle(.plain).disabled(!tb.enabled)
                .help(tb.enabled ? tb.title : "\(tb.title) lives in Check for now")
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("\(place.lowercased()).tab.\(tb.id)")
        } else { label }
    }
}

/// Palette | toolbar + board + help | collapsible inspector, and the run bar (§ 4.1).
struct BuildShell<Palette: View, Toolbar: View, Board: View, Help: View, Inspector: View, RunBar: View>: View {
    var interactive: Bool
    var externalInspectorOpen: Binding<Bool>?
    @State private var ownedInspectorOpen = false
    let palette: Palette
    let toolbar: Toolbar
    let board: Board
    let help: Help
    let inspector: Inspector
    let runBar: RunBar
    @Environment(\.wbTheme) private var t

    init(
        interactive: Bool = true,
        inspectorOpen: Binding<Bool>? = nil,
        @ViewBuilder palette: () -> Palette,
        @ViewBuilder toolbar: () -> Toolbar,
        @ViewBuilder board: () -> Board,
        @ViewBuilder help: () -> Help,
        @ViewBuilder inspector: () -> Inspector,
        @ViewBuilder runBar: () -> RunBar
    ) {
        self.interactive = interactive
        self.externalInspectorOpen = inspectorOpen
        self.palette = palette()
        self.toolbar = toolbar()
        self.board = board()
        self.help = help()
        self.inspector = inspector()
        self.runBar = runBar()
    }

    private var inspectorBinding: Binding<Bool> {
        externalInspectorOpen ?? $ownedInspectorOpen
    }

    private var showsInspector: Bool {
        !interactive || inspectorBinding.wrappedValue
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                palette.frame(minHeight: 0, maxHeight: .infinity, alignment: .top).clipped().background(t.sidebar.color)
                    .resizableColumn(.buildPalette, edge: .trailing)   // LAB-3097
                Divider()
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        toolbar
                        InspectorToggleButton(isOpen: inspectorBinding, interactive: interactive)
                    }
                    .padding(.horizontal, 16).frame(height: 46).background(t.canvas.color)
                    .zIndex(2)
                    Divider()
                    board.frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading).background(t.canvas.color).clipped().contentShape(Rectangle())
                    help.wbFont(12).foregroundStyle(t.text2.color).padding(.horizontal, 16).padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading).background(t.canvas.color)
                }
                .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                if showsInspector {
                    Divider()
                    VStack(spacing: 0) {
                        InspectorCollapseBar(interactive: interactive) { inspectorBinding.wrappedValue = false }
                        inspector.frame(minHeight: 0, maxHeight: .infinity, alignment: .top).clipped()
                    }
                    .background(t.surface.color)
                    .resizableColumn(.buildInspector, edge: .leading)   // LAB-3097
                }
            }
            runBar
        }
        .background(t.window.color)
    }
}

/// The toolbar's left side: name in mono, a kind tag, the version line.
struct BuildTitle: View {
    let name: String
    let tag: String
    let line: String
    @Environment(\.wbTheme) private var t
    var body: some View {
        HStack(spacing: 10) {
            Text(name).wbFont(15, .semibold, mono: true).foregroundStyle(t.text.color).lineLimit(1)
            Text(tag).wbFont(10, .bold).foregroundStyle(t.accentText.color).fixedSize()
                .padding(.horizontal, 6).padding(.vertical, 2).background(t.accent.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
            Text(line).wbFont(12).foregroundStyle(t.text2.color).lineLimit(1).layoutPriority(-1)
        }
    }
}

/// A plain button in the toolbar's and inspector's style.
struct BuildButton: View {
    let title: String
    var primary = false
    var enabled = true
    let action: () -> Void
    @Environment(\.wbTheme) private var t
    init(_ title: String, primary: Bool = false, enabled: Bool = true, action: @escaping () -> Void) {
        self.title = title; self.primary = primary; self.enabled = enabled; self.action = action
    }
    var body: some View {
        Button(action: action) {
            Text(title).wbFont(12.5, .medium).foregroundStyle((primary ? t.onAccent : t.text).color.opacity(enabled ? 1 : 0.45)).fixedSize()
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background((primary ? t.accent : t.control).color, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(t.separator.color, lineWidth: primary ? 0 : 1))
        }
        .buttonStyle(.plain).disabled(!enabled).accessibilityLabel(title)
    }
}

/// A run-bar button (white on the bar's colour, or outlined).
struct RunBarButton: View {
    let title: String
    var filled = false
    var enabled = true
    let action: () -> Void
    @Environment(\.wbTheme) private var t
    init(_ title: String, filled: Bool = false, enabled: Bool = true, action: @escaping () -> Void) {
        self.title = title; self.filled = filled; self.enabled = enabled; self.action = action
    }
    var body: some View {
        Button(action: action) {
            Text(title).wbFont(12.5, .semibold)
                .foregroundStyle(filled ? Color.black : t.runBarInk.color)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(filled ? t.runBarInk.color : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(t.runBarInk.color.opacity(0.7), lineWidth: filled ? 0 : 1))
                .opacity(enabled ? 1 : 0.5)
        }
        .buttonStyle(.plain).disabled(!enabled).accessibilityLabel(title)
    }
}

/// The run bar: a state colour, a bold lead ("● 0 problems"), a sentence, and actions.
struct BuildRunBar<Actions: View>: View {
    enum State { case ready, problems, warnings, changed }
    let state: State
    let lead: String
    let text: String
    @ViewBuilder var actions: Actions
    @Environment(\.wbTheme) private var t
    var body: some View {
        HStack(spacing: 12) {
            Text(lead).wbFont(12.5, .bold).foregroundStyle(leadColour)
            Text(text).wbFont(12.5).foregroundStyle(t.runBarInk.color).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 8)
            actions
        }
        .padding(.horizontal, 16).frame(height: 48)
        .background(bar.color)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Run bar")
    }
    private var bar: RGB {
        switch state { case .ready, .changed: return t.runBarReady; case .problems: return t.runBarProblems; case .warnings: return t.runBarWarnings }
    }
    private var leadColour: Color {
        switch state { case .ready, .changed: return t.ring(.selected)!.color.opacity(0.95); case .problems: return t.ring(.error)!.color; case .warnings: return t.mockInk.color }
    }
}

/// A palette section: an upper-case title and rows (shape swatch, name, one line). A row drags its `payload` and a
/// click runs `tap`.
struct BuildPaletteRow: Identifiable {
    var id: String
    var kind: BlockKind
    var label: String
    var sub: String
    var payload: String
    var badge: String? = nil
    var dark = false
}

struct BuildPalette: View {
    let sections: [(title: String, rows: [BuildPaletteRow])]
    var interactive = true
    var tap: (BuildPaletteRow) -> Void = { _ in }
    @Environment(\.wbTheme) private var t

    var body: some View {
        Scrolling(enabled: interactive) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("BLOCKS").wbFont(11, .bold).foregroundStyle(t.text2.color)
                    Spacer()
                    Text("drag onto the canvas").wbFont(11).foregroundStyle(t.text3.color)
                }
                Text("Find a block  ⌘K").wbFont(12.5).foregroundStyle(t.text3.color)
                    .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                    .background(t.control.color, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(t.separator.color, lineWidth: 1))
                    .padding(.vertical, 4)
                ForEach(sections, id: \.title) { s in
                    Text(s.title.uppercased()).wbFont(10.5, .bold).foregroundStyle(t.text2.color).padding(.top, 8)
                    ForEach(s.rows) { row($0) }
                }
            }
            .padding(12)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Palette")
    }

    @ViewBuilder private func row(_ r: BuildPaletteRow) -> some View {
        let c = t.block(r.kind)
        let v = HStack(spacing: 10) {
            BlockShape(kind: r.kind).fill((r.dark ? t.text : c.fill).color)
                .overlay(BlockShape(kind: r.kind).stroke(c.border.color, lineWidth: 1))
                .frame(width: 30, height: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(r.label).wbFont(12.5, .semibold).foregroundStyle(t.text.color).lineLimit(1)
                Text(r.sub).wbFont(11).foregroundStyle(t.text2.color).lineLimit(1)
            }
            Spacer(minLength: 0)
            if let b = r.badge {
                Text(b).wbFont(9.5, .bold).foregroundStyle(t.diffAddText.color)
                    .padding(.horizontal, 5).padding(.vertical, 1).background(t.diffAddFill.color, in: Capsule())
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(t.surface.color, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(t.separator.color, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 9))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(r.label), \(r.sub)")
        .accessibilityIdentifier("palette.\(r.id)")
        .accessibilityAddTraits(.isButton)
        if interactive {
            v.onTapGesture { tap(r) }.accessibilityAction { tap(r) }.draggable(r.payload)
        } else { v }
    }
}

// MARK: - The board canvas

/// A block on a place board.
struct BoardBlock: Identifiable, Equatable {
    var id: String
    var kind: BlockKind
    var label: String
    var sub: String?
    var rect: CGRect
    var state: BlockState = .normal
    var ghost = false
    var tag: RunTag? = nil
    var token: String? = nil
    /// Drawn dark (the Permissions slot, screen 03-1).
    var dark = false
}

struct BoardWire: Identifiable, Equatable {
    enum Style { case normal, error, lit, ghost, selected }
    var id: String
    var from: CGPoint
    var to: CGPoint
    var style: Style = .normal
    var chip: String? = nil
    /// Draw as a vertical drop (from the bottom of one block to the side of another).
    var elbow = false
}

struct BoardFrame: Identifiable, Equatable {
    enum Kind { case lane, strip, out }
    var id: String
    var rect: CGRect
    var label: String
    var kind: Kind
    var selected = false
    var dimmed = false
}

extension CGRect {
    var leftMid: CGPoint { CGPoint(x: minX, y: midY) }
    var rightMid: CGPoint { CGPoint(x: maxX, y: midY) }
    var bottomMid: CGPoint { CGPoint(x: midX, y: maxY) }
    var topMid: CGPoint { CGPoint(x: midX, y: minY) }
}

/// Draws frames, then wires, then blocks and chips, on a dot grid. Taps go to `tap(blockId)`; a frame's label taps go
/// to `tapFrame`.
struct BoardCanvas: View {
    var blocks: [BoardBlock]
    var wires: [BoardWire]
    var frames: [BoardFrame] = []
    var size: CGSize
    var interactive = true
    var tap: (String) -> Void = { _ in }
    var tapFrame: (String) -> Void = { _ in }
    var drop: ((String, String) -> Bool)? = nil
    /// LAB-2735: the payload a block drags with (nil = it does not drag), and drops onto a frame (a lane).
    var drag: ((String) -> String?)? = nil
    var dropFrame: ((String, String) -> Bool)? = nil
    @Environment(\.wbTheme) private var t

    var body: some View {
        ZStack(alignment: .topLeading) {
            GridLayer(zoom: 1, pan: .zero, dot: t.canvasDot)
            ForEach(frames) { f in frame(f) }
            Canvas { ctx, _ in
                for w in wires { draw(w, in: &ctx) }
            }
            .allowsHitTesting(false)
            ForEach(blocks) { b in block(b) }
            ForEach(wires.filter { $0.chip != nil }) { w in chip(w) }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    @ViewBuilder private func frame(_ f: BoardFrame) -> some View {
        let stroke: StrokeStyle = f.kind == .lane ? StrokeStyle(lineWidth: 1) : StrokeStyle(lineWidth: 1.2, dash: [5, 4])
        let r = RoundedRectangle(cornerRadius: 12)
        ZStack(alignment: .topLeading) {
            r.fill((f.kind == .out ? t.framePatternFill : t.canvas.opacity(0)).color)
            r.stroke((f.selected ? t.ring(.selected)! : f.kind == .lane ? t.frameLane : t.framePattern).color, style: stroke)
            Text(f.label).wbFont(10.5, .bold).foregroundStyle((f.dimmed ? t.text3 : t.text).color).kerning(0.6)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(t.canvas.color, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(t.frameLane.color, lineWidth: 1))
                .offset(x: 12, y: -10)
                .onTapGesture { if interactive { tapFrame(f.id) } }
        }
        .frame(width: f.rect.width, height: f.rect.height)
        .opacity(f.dimmed ? 0.55 : 1)
        .modifier(FrameDrop(id: f.id, drop: interactive ? dropFrame : nil))
        .offset(x: f.rect.minX, y: f.rect.minY)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(f.label)
    }

    private func colour(_ s: BoardWire.Style) -> Color {
        switch s {
        case .normal: return t.wireForward.color
        case .error: return t.ring(.error)!.color
        case .lit: return t.ring(.lit)!.color
        case .ghost: return t.wireGhost.color
        case .selected: return t.ring(.selected)!.color
        }
    }

    private func path(_ w: BoardWire) -> Path {
        var p = Path()
        p.move(to: w.from)
        if w.elbow {
            p.addLine(to: CGPoint(x: w.from.x, y: w.to.y - 12))
            p.addQuadCurve(to: CGPoint(x: w.from.x + 12, y: w.to.y), control: CGPoint(x: w.from.x, y: w.to.y))
            p.addLine(to: w.to)
        } else {
            let dx = max(30, abs(w.to.x - w.from.x) * 0.5)
            p.addCurve(to: w.to, control1: CGPoint(x: w.from.x + dx, y: w.from.y), control2: CGPoint(x: w.to.x - dx, y: w.to.y))
        }
        return p
    }

    private func draw(_ w: BoardWire, in ctx: inout GraphicsContext) {
        let c = colour(w.style)
        let p = path(w)
        if w.style == .lit { ctx.stroke(p, with: .color(c.opacity(0.28)), lineWidth: 7) }
        ctx.stroke(p, with: .color(c), style: StrokeStyle(lineWidth: w.style == .normal || w.style == .ghost ? 1.6 : 2.4, dash: w.style == .ghost ? [5, 4] : []))
        // The arrow head and the two port circles.
        let a = w.to, back = CGPoint(x: a.x - 9, y: a.y)
        var head = Path()
        head.move(to: a); head.addLine(to: CGPoint(x: back.x, y: a.y - 5)); head.addLine(to: CGPoint(x: back.x, y: a.y + 5)); head.closeSubpath()
        ctx.fill(head, with: .color(c))
        for pt in [w.from, w.to] {
            let r = CGRect(x: pt.x - 4.5, y: pt.y - 4.5, width: 9, height: 9)
            ctx.fill(Path(ellipseIn: r), with: .color(t.portFill.color))
            ctx.stroke(Path(ellipseIn: r), with: .color(t.portEdge.color), lineWidth: 1)
        }
    }

    @ViewBuilder private func chip(_ w: BoardWire) -> some View {
        let mid = w.elbow ? CGPoint(x: w.from.x, y: (w.from.y + w.to.y) / 2) : CGPoint(x: (w.from.x + w.to.x) / 2, y: (w.from.y + w.to.y) / 2 - (w.style == .error ? 12 : 10))
        let c = colour(w.style == .ghost ? .normal : w.style)
        Text(w.chip ?? "").wbFont(10.5, .bold)
            .foregroundStyle(w.style == .normal ? t.text.color : c)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(t.canvas.color, in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(w.style == .normal ? t.separatorStrong.color : c, lineWidth: 1))
            .fixedSize()
            .position(mid)
            .allowsHitTesting(false)
    }

    @ViewBuilder private func block(_ b: BoardBlock) -> some View {
        let face = Group {
            if b.dark {
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 3).fill(t.text.color)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("⇥ " + b.label).wbFont(12.5, .semibold).foregroundStyle(t.window.color)
                        if let s = b.sub { Text(s).wbFont(11).foregroundStyle(t.window.color.opacity(0.8)) }
                    }.padding(.leading, 12).padding(.top, 11)
                    if b.state == .error || b.state == .selected { RoundedRectangle(cornerRadius: 3).stroke(t.ring(b.state)!.color, lineWidth: 3) }
                }
            } else {
                BlockFace(block: Block(id: b.id, kind: b.kind, typeRef: nil, label: b.label, sub: b.sub, tag: b.tag), ghost: b.ghost, state: b.state, zoom: 1, token: b.token)
            }
        }
        let v = face.frame(width: b.rect.width, height: b.rect.height)
            .contentShape(Rectangle())
            .offset(x: b.rect.minX, y: b.rect.minY)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(b.label)\(b.sub.map { ", \($0)" } ?? "")")
            .accessibilityAddTraits(b.state == .selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityIdentifier("board.\(b.id)")
        if interactive {
            if let drop {
                v.onTapGesture { tap(b.id) }.accessibilityAction { tap(b.id) }
                    .dropDestination(for: String.self) { items, _ in items.first.map { drop($0, b.id) } ?? false }
                    .modifier(BlockDrag(payload: drag?(b.id)))
            } else {
                v.onTapGesture { tap(b.id) }.accessibilityAction { tap(b.id) }
            }
        } else { v }
    }
}

/// LAB-2735: a frame that takes drops (a lane a card is dragged onto).
struct FrameDrop: ViewModifier {
    let id: String
    let drop: ((String, String) -> Bool)?
    func body(content: Content) -> some View {
        if let drop { content.dropDestination(for: String.self) { items, _ in items.first.map { drop($0, id) } ?? false } }
        else { content }
    }
}

/// LAB-2735: a block that drags with a payload.
struct BlockDrag: ViewModifier {
    let payload: String?
    func body(content: Content) -> some View {
        if let payload { content.draggable(payload) } else { content }
    }
}

// MARK: - Inspector parts

struct BuildInspectorHeader: View {
    let what: String
    var tag: String? = "EXAMPLE DATA"
    @Environment(\.wbTheme) private var t
    var body: some View {
        HStack {
            Text(what).wbFont(11, .bold).foregroundStyle(t.text2.color).kerning(0.6)
            Spacer()
            if let tag {
                Text(tag).wbFont(10, .bold).foregroundStyle(t.mockInk.color)
                    .padding(.horizontal, 6).padding(.vertical, 2).background(t.mockFill.color, in: RoundedRectangle(cornerRadius: 4))
            }
        }
    }
}

struct BuildInspectorRow: View {
    let key: String
    let value: String
    var mono = false
    var valueColour: RGB? = nil
    @Environment(\.wbTheme) private var t
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(key).wbFont(12.5).foregroundStyle(t.text2.color)
            Spacer(minLength: 10)
            Text(value).wbFont(12.5, valueColour == nil ? .regular : .semibold, mono: mono).foregroundStyle((valueColour ?? t.text).color).multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 5)
        .overlay(alignment: .bottom) { Rectangle().fill(t.separator.color).frame(height: 1) }
    }
}

/// A coloured note box: green (passes), red (refused), amber (a note), grey (advice).
struct BuildNote: View {
    enum Tone { case pass, fail, warn, info }
    let tone: Tone
    let title: String
    let text: String
    @Environment(\.wbTheme) private var t
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).wbFont(12.5, .semibold).foregroundStyle(ink.color)
            if !text.isEmpty { Text(text).wbFont(12).foregroundStyle((tone == .info ? t.text : ink).color).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(fill.color, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }
    private var ink: RGB { switch tone { case .pass: return t.diffAddText; case .fail: return t.needsText; case .warn: return t.mockInk; case .info: return t.text2 } }
    private var fill: RGB { switch tone { case .pass: return t.diffAddFill; case .fail: return t.diffDelFill; case .warn: return t.mockFill; case .info: return t.control } }
}

/// A chip that reads like the screens' keyword pills.
struct PillChip: View {
    let text: String
    var mono = false
    var tone: BuildNote.Tone? = nil
    @Environment(\.wbTheme) private var t
    var body: some View {
        Text(text).wbFont(12, .medium, mono: mono).foregroundStyle((tone == .fail ? t.needsText : tone == .pass ? t.diffAddText : t.text).color)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background((tone == .fail ? t.diffDelFill : tone == .pass ? t.diffAddFill : t.surface).color, in: Capsule())
            .overlay(Capsule().stroke(t.separatorStrong.color, lineWidth: 1))
            .fixedSize()
    }
}

/// A segmented choice drawn by hand (snapshots cannot draw a platform `Picker`).
struct Segmented<T: Hashable>: View {
    let options: [(T, String)]
    let selected: T?
    var interactive = true
    let pick: (T) -> Void
    @Environment(\.wbTheme) private var t
    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, o in
                let on = o.0 == selected
                let label = Text(o.1).wbFont(12.5, .semibold).foregroundStyle((on ? t.window : t.text).color)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background((on ? t.text : t.surface).color)
                if interactive { Button { pick(o.0) } label: { label }.buttonStyle(.plain).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton) }
                else { label }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(t.separatorStrong.color, lineWidth: 1))
        .fixedSize()
    }
}

/// A flow of chips that wraps.
struct ChipFlow<Content: View>: View {
    let items: [String]
    @ViewBuilder var chip: (String) -> Content
    var body: some View {
        FlowLayout(spacing: 6) { ForEach(items, id: \.self) { chip($0) } }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 260
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for s in subviews {
            let d = s.sizeThatFits(.unspecified)
            if x + d.width > w && x > 0 { x = 0; y += row + spacing; row = 0 }
            x += d.width + spacing; row = max(row, d.height)
        }
        return CGSize(width: w, height: y + row)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for s in subviews {
            let d = s.sizeThatFits(.unspecified)
            if x + d.width > bounds.maxX && x > bounds.minX { x = bounds.minX; y += row + spacing; row = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(d))
            x += d.width + spacing; row = max(row, d.height)
        }
    }
}

/// A drawn slider with a stop mark (the confidence dial, § 11.2): the track left of the stop is hatched off-limits.
struct StopDial: View {
    let value: Double
    let range: ClosedRange<Double>
    /// The whole scale drawn (0.3 … 0.99).
    var scale: ClosedRange<Double> = 0.3...0.99
    var interactive = true
    let set: (Double) -> Void
    @Environment(\.wbTheme) private var t

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            let x = { (v: Double) in CGFloat((v - scale.lowerBound) / (scale.upperBound - scale.lowerBound)) * w }
            ZStack(alignment: .leading) {
                Capsule().fill(t.separator.color).frame(height: 6)
                Capsule().fill(t.ring(.selected)!.color).frame(width: max(6, x(value)), height: 6)
                // Off-limits side of the stop mark.
                let lo = x(range.lowerBound), hi = x(range.upperBound)
                Rectangle().fill(t.text3.color.opacity(0.35)).frame(width: max(0, lo), height: 6).opacity(lo > 1 ? 1 : 0)
                Rectangle().fill(t.text3.color.opacity(0.35)).frame(width: max(0, w - hi), height: 6).offset(x: hi).opacity(w - hi > 1 ? 1 : 0)
                ForEach([range.lowerBound, range.upperBound].filter { $0 > scale.lowerBound + 0.001 && $0 < scale.upperBound - 0.001 }, id: \.self) { s in
                    Rectangle().fill(t.text.color).frame(width: 2, height: 16).offset(x: x(s) - 1)
                }
                Circle().fill(t.canvas.color).overlay(Circle().stroke(t.ring(.selected)!.color, lineWidth: 2.5))
                    .frame(width: 18, height: 18).offset(x: x(value) - 9)
            }
            .frame(height: 20)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onEnded { d in
                guard interactive else { return }
                let v = scale.lowerBound + Double(min(max(0, d.location.x / w), 1)) * (scale.upperBound - scale.lowerBound)
                set((v * 100).rounded() / 100)
            })
        }
        .frame(height: 20)
        .accessibilityElement()
        .accessibilityLabel("Confidence to route")
        .accessibilityValue(String(format: "%.2f", value))
        .accessibilityAdjustableAction { dir in
            guard interactive else { return }
            set(((value + (dir == .increment ? 0.01 : -0.01)) * 100).rounded() / 100)
        }
    }
}
