import SwiftUI
import AppKit
import OneRoofCore

// LAB-2656 · V2 F9 batch 4 (gap analysis E17) · Presentation mode on any workbench canvas: the toolbar's Present
// (⌥⌘P) covers the workbench with the graph alone, read-only, and walks it step by step: the blocks walked so far lit,
// the rest dimmed, the current block holding the step's number, the wires walked carrying their step, and a card with
// the step's words (the designer's note from `<name>.notes.json`, or a sentence written from the graph, marked so).
// → / Space next, ← back, Home / End, Esc exits; nothing on the canvas can be edited while presenting.

@Observable
public final class PresentationModel {
    public let presentation: Presentation
    public private(set) var cursor = 0
    @ObservationIgnored weak var workbench: WorkbenchModel?
    @ObservationIgnored var saved: (states: [BlockID: BlockState], tokens: [BlockID: String], zoom: Double, pan: CGSize, selection: WorkbenchSelection, lock: String?)?

    /// LAB-2799: follow the current block (scroll and zoom to it and the blocks that led there) instead of fitting the
    /// whole graph. On by default when the whole graph fits only below `followBelowZoom` (a large graph), off for
    /// a small one; the header's Follow toggles it.
    public var follow = false { didSet { if follow != oldValue { frame() } } }
    /// Below this fit zoom the whole graph is too small to read (wire chips hide below 60 %).
    public static let followBelowZoom = 0.6

    public init(_ p: Presentation) { presentation = p }

    public var step: PresentationStep { presentation.steps[min(cursor, presentation.steps.count - 1)] }
    public var count: Int { presentation.steps.count }
    public var atStart: Bool { cursor == 0 }
    public var atEnd: Bool { cursor >= count - 1 }

    public func next() { move(to: cursor + 1) }
    public func back() { move(to: cursor - 1) }
    public func first() { move(to: 0) }
    public func last() { move(to: count - 1) }

    public func move(to i: Int) {
        cursor = max(0, min(count - 1, i))
        apply()
        frame()
        workbench?.announce("Step \(cursor) of \(count - 1): \(step.title). \(step.note)")
    }

    /// Rehearse-style lighting: walked blocks lit, the rest dimmed; the current block holds the step number. The
    /// opening card shows the graph plain.
    func apply() {
        guard let wb = workbench else { return }
        let s = step
        guard s.n > 0 else { wb.states = [:]; wb.tokens = [:]; return }
        let lit = Set(s.lit)
        var states: [BlockID: BlockState] = [:]
        for b in wb.graph.blocks + wb.graph.ghosts { states[b.id] = lit.contains(b.id) ? .lit : .dim }
        wb.states = states
        var tokens: [BlockID: String] = [:]
        if let b = s.block { tokens[b] = "\(s.n)" }
        wb.tokens = tokens
    }

    /// The view for this step: following, the current block and the blocks whose wires brought the walk there, at a
    /// readable zoom; otherwise (or on the opening and closing cards) the whole graph.
    func frame() {
        guard let wb = workbench else { return }
        let s = step
        guard follow, let b = s.block else { wb.fit(); return }
        var ids: Set<BlockID> = [b]
        for w in s.arriving { if let ww = wb.graph.wire(w) { ids.insert(ww.from.block) } }
        guard let r = CanvasNavigation.bounds(of: ids, in: wb.scene) else { wb.fit(); return }
        let pad = 80.0
        wb.reveal(CanvasRect(x: r.x - pad, y: r.y - pad, width: r.width + 2 * pad, height: r.height + 2 * pad), maxZoom: 1.0)
    }

    /// The step each walked wire was first walked at (for its chip).
    public var wireSteps: [(WireID, Int)] {
        var seen: [WireID: Int] = [:]
        for st in presentation.steps.prefix(cursor + 1) { for w in st.arriving where seen[w] == nil { seen[w] = st.n } }
        return seen.sorted { $0.value < $1.value }.map { ($0.key, $0.value) }
    }
}

public extension WorkbenchModel {
    var isPresenting: Bool { presenting != nil }

    /// Starts presentation mode on this canvas: the notes are the canvas's own (from `<name>.notes.json`), with `_intro`
    /// and `_outro` read from the file when there is one.
    @discardableResult
    func startPresentation(notes extra: [String: String] = [:]) -> PresentationModel {
        var notes: [String: String] = [:]
        if let url = definitionURL, let d = try? Data(contentsOf: CanvasSidecars.notesURL(for: url)),
           let file = try? JSONDecoder().decode([String: String].self, from: d) { notes = file }
        for (k, v) in self.notes { notes[k] = v }
        for (k, v) in extra { notes[k] = v }
        let p = PresentationModel(Presentation.make(graph, notes: notes, title: graph.settings["name"]?.string ?? title))
        p.workbench = self
        p.saved = (states, tokens, zoom, pan, selection, editor.structureLock)
        // Read-only while presenting: a stray Delete or drop is refused with this reason (moves still only move).
        editor.structureLock = "Presentation mode is read-only: press Esc to edit"
        selection = .none
        presenting = p
        p.follow = fitZoom < PresentationModel.followBelowZoom   // LAB-2799: a large graph follows its current block
        p.move(to: 0)
        return p
    }

    /// Back to the workbench as it was (lighting, zoom and selection restored).
    func stopPresentation() {
        guard let p = presenting else { return }
        presenting = nil
        if let s = p.saved { states = s.states; tokens = s.tokens; zoom = s.zoom; pan = s.pan; selection = s.selection; editor.structureLock = s.lock }
        else { states = [:]; tokens = [:] }
        announce("Presentation ended")
    }
}

struct PresentationView: View {
    @Bindable var model: WorkbenchModel
    @Bindable var presentation: PresentationModel
    var snapshot = false
    @Environment(\.wbTheme) private var t

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ZStack(alignment: .bottomLeading) {
                t.canvas.color
                WorkbenchCanvas(model: model, interactive: false)
                WalkedWireChips(model: model, presentation: presentation)
                card.padding(20)
            }
            .clipped()
            .background { if !snapshot { GeometryReader { geo in Color.clear.onAppear { fit(geo.size) }.onChange(of: geo.size) { _, s in fit(s) } } } }
        }
        .background(t.window.color)
        .background { if !snapshot { keys } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Presentation of \(presentation.presentation.title)")
    }

    private func fit(_ size: CGSize) {
        model.viewport = size
        presentation.frame()   // LAB-2799: fits, or follows the current block on a large graph
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("PRESENTING").wbFont(10, .bold).foregroundStyle(t.accentText.color)
                .padding(.horizontal, 6).padding(.vertical, 2).background(t.accent.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
            Text(presentation.presentation.title).wbFont(15, .semibold).foregroundStyle(t.text.color).lineLimit(1)
            Text("read-only").wbFont(11.5).foregroundStyle(t.text3.color)
            Spacer()
            Text(presentation.step.n == 0 ? "Opening" : presentation.atEnd ? "Closing" : "Step \(presentation.step.n) of \(presentation.count - 2)")
                .wbFont(12, .semibold, mono: true).foregroundStyle(t.text2.color)
                .accessibilityIdentifier("presentation.position")
            control(presentation.follow ? "Follow ✓" : "Follow", disabled: false) { presentation.follow.toggle() }
                .accessibilityIdentifier("presentation.follow")
            control("← Back", disabled: presentation.atStart) { presentation.back() }
            control(presentation.atEnd ? "Done" : "Next →", disabled: false, primary: true) { presentation.atEnd ? model.stopPresentation() : presentation.next() }
            control("Exit", disabled: false) { model.stopPresentation() }
        }
        .padding(.horizontal, 16).frame(height: 46)
        .background(t.canvas.color)
    }

    private func control(_ s: String, disabled: Bool, primary: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(s).wbFont(12.5, .semibold).foregroundStyle((primary ? t.runBarInk : t.text).color).lineLimit(1).fixedSize()
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background((primary ? t.accent : t.control).color, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(t.separator.color, lineWidth: primary ? 0 : 1))
        }
        .buttonStyle(.plain).disabled(disabled || snapshot).opacity(disabled ? 0.45 : 1)
        .accessibilityLabel(s)
    }

    private var card: some View {
        let s = presentation.step
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if s.n > 0 && s.block != nil {
                    Text("\(s.n)").wbFont(12, .bold, mono: true).foregroundStyle(t.runBarInk.color)
                        .frame(minWidth: 22, minHeight: 22).background(t.ring(.lit)!.color, in: Circle())
                }
                Text(s.title).wbFont(17, .bold).foregroundStyle(t.text.color).lineLimit(2)
            }
            Text(s.note).wbFont(13.5).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("presentation.note")
            HStack(spacing: 6) {
                Text(s.written ? "the designer's note" : s.block == nil ? "from the recipe" : "written from the graph · add a note on the canvas to replace it")
                    .wbFont(11).foregroundStyle((s.written ? t.accentText : t.text3).color)
                Spacer()
                dots
            }
        }
        .padding(16)
        .frame(width: 470, alignment: .leading)
        .background(t.surface.color, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.separator.color, lineWidth: 1))
        .shadow(color: .black.opacity(t.isDark ? 0.4 : 0.12), radius: 10, y: 3)
        .accessibilityElement(children: .combine)
    }

    private var dots: some View {
        HStack(spacing: 4) {
            ForEach(0..<presentation.count, id: \.self) { i in
                Circle().fill((i == presentation.cursor ? t.accent : i < presentation.cursor ? t.ring(.lit)! : t.separator).color).frame(width: 6, height: 6)
            }
        }
        .accessibilityHidden(true)
    }

    private var keys: some View {
        ZStack {
            Button("Next step") { presentation.next() }.keyboardShortcut(.rightArrow, modifiers: [])
            Button("Next step (space)") { presentation.next() }.keyboardShortcut(.space, modifiers: [])
            Button("Previous step") { presentation.back() }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("First step") { presentation.first() }.keyboardShortcut(.home, modifiers: [])
            Button("Last step") { presentation.last() }.keyboardShortcut(.end, modifiers: [])
            Button("Exit presentation") { model.stopPresentation() }.keyboardShortcut(.escape, modifiers: [])
        }
        .buttonStyle(.plain).frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
    }
}

/// The walked wires' chips: the step at which the walk crossed each wire, Rehearse's lit chip colour.
struct WalkedWireChips: View {
    @Bindable var model: WorkbenchModel
    @Bindable var presentation: PresentationModel
    @Environment(\.wbTheme) private var t

    var body: some View {
        if model.detail > .bars {
            ZStack(alignment: .topLeading) {
                ForEach(presentation.wireSteps, id: \.0) { w, n in
                    if let c = model.scene.curves[w] {
                        Text("→ \(n)").wbFont(10.5, .semibold, mono: true).foregroundStyle(t.runBarInk.color)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(t.ring(.lit)!.color, in: Capsule()).fixedSize()
                            .position(model.toScreen(c.midpoint))
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}
