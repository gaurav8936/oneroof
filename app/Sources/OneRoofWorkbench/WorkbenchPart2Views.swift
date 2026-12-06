import SwiftUI
import AppKit
import UniformTypeIdentifiers
import OneRoofCore

// LAB-2519 / LAB-2596 / LAB-2600 / LAB-2601 / LAB-2652 · V2 F1 part 2 · The views part 2 adds: drops (palette → canvas,
// wire or slot; Finder model files), the minimap, the ⌘K block search, the YAML view, the window shortcuts, and the
// Wires and Problems rotors.

// MARK: - Drops

/// Palette blocks (`BlockTemplateDrag`) and Finder files (`URL`) dropped anywhere on the canvas. The model decides:
/// slot, wire, frame or empty canvas for a block; a model block or empty canvas for a model file.
struct CanvasDrops: ViewModifier {
    @Bindable var model: WorkbenchModel
    var enabled: Bool
    func body(content: Content) -> some View {
        if !enabled { content } else {
            content
                .dropDestination(for: BlockTemplateDrag.self) { items, location in
                    guard let first = items.first else { return false }
                    return model.drop(first.template, atScreen: location)
                }
                .background(Color.clear.dropDestination(for: URL.self) { urls, location in
                    model.dropFiles(urls, atScreen: location)
                })
        }
    }
}

// MARK: - Minimap (LAB-2652)

/// Bottom right, for graphs over about 30 blocks: blocks as small bars in their kind's colour, frames, the viewport as
/// a blue box, problems as red dots. A click or drag centres the view there.
struct MinimapView: View {
    @Bindable var model: WorkbenchModel
    var interactive: Bool
    @Environment(\.wbTheme) private var t

    var body: some View {
        let m = model.minimap
        Canvas { ctx, _ in
            for f in model.graph.frames {
                guard let r = model.scene.frames[f.id] else { continue }
                let q = m.toMap(r)
                ctx.stroke(Path(roundedRect: CGRect(x: q.x, y: q.y, width: q.width, height: q.height), cornerRadius: 2),
                           with: .color((f.kind == .zone ? t.zone(f.dataClass).edge : t.minimapEdge).color), lineWidth: 0.8)
            }
            for p in model.scene.blocks {
                let q = m.toMap(p.rect)
                let c = t.block(p.block.kind, ghost: p.isGhost)
                let sel = model.selection.blockIds.contains(p.block.id)
                ctx.fill(Path(CGRect(x: q.x, y: q.y, width: max(q.width, 2), height: max(q.height, 1.5))), with: .color((sel ? t.wireLive : c.border).color))
            }
            for id in model.problemBlocks {
                guard let r = model.scene.placed(id)?.rect else { continue }
                let c = m.toMap(r.mid)
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - 3.5, y: c.y - 3.5, width: 7, height: 7)), with: .color(t.problemDot.color))
            }
            let v = m.toMap(model.visibleRect)
            ctx.stroke(Path(roundedRect: CGRect(x: v.x, y: v.y, width: v.width, height: v.height), cornerRadius: 2),
                       with: .color(t.minimapViewport.color), lineWidth: 1.5)
        }
        .frame(width: MinimapGeometry.size.width, height: MinimapGeometry.size.height)
        .background(t.minimapFill.color.opacity(0.94), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(t.minimapEdge.color, lineWidth: 1))
        .contentShape(Rectangle())
        .gesture(interactive ? DragGesture(minimumDistance: 0).onChanged { v in model.minimapPan(to: v.location) } : nil)
        .accessibilityElement()
        .accessibilityLabel("Minimap, \(model.graph.blocks.count) blocks, \(model.problems.count) problem\(model.problems.count == 1 ? "" : "s")")
        .accessibilityHint("Click to move the view there")
        .accessibilityIdentifier("workbench.minimap")
        .accessibilitySortPriority(0)
    }
}

// MARK: - ⌘K block search

/// The block palette's search (§ 14): type, ↑↓, Return adds (after the selected block, into the selected wire, into a
/// slot, or at the released wire's end, already wired); Esc closes. It looks like the app's Search ⌘K
/// (`V2SearchPalette`), which this library cannot import.
struct BlockSearchPanel: View {
    @Bindable var model: WorkbenchModel
    var interactive: Bool
    @Environment(\.wbTheme) private var t
    @FocusState private var focused: Bool

    private var title: String {
        guard let s = model.search else { return "" }
        switch s.place {
        case .after(let b?): return "Add after \(model.graph.block(b)?.label ?? b)"
        case .after(nil): return "Add a block"
        case .wire: return "Insert into the wire"
        case .release(let from, _): return "Wire \(model.graph.block(from.block)?.label ?? from.block) into…"
        case .slot: return "Fill the slot"
        }
    }

    var body: some View {
        let results = model.searchResults
        let index = model.search?.index ?? 0
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title.uppercased()).wbFont(10.5, .bold).foregroundStyle(t.text2.color)
                Spacer()
                if case .takes(let ty)? = model.search?.filter { Text("takes \(ty.rawValue)").wbFont(10.5, mono: true).foregroundStyle(t.text3.color) }
                if case .fits(let a, let b)? = model.search?.filter { Text("\(a.rawValue) → \(b.rawValue)").wbFont(10.5, mono: true).foregroundStyle(t.text3.color) }
            }
            .padding(.horizontal, 14).padding(.top, 10)
            field.padding(.horizontal, 14).padding(.vertical, 8)
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                if results.isEmpty {
                    Text("No block fits.").wbFont(12.5).foregroundStyle(t.text2.color).padding(14)
                }
                ForEach(Array(results.prefix(8).enumerated()), id: \.element.id) { i, item in
                    row(item, on: i == index)
                        .contentShape(Rectangle())
                        .onTapGesture { if interactive { model.commitSearch(item) } }
                }
            }
            .padding(.vertical, 4)
            Divider()
            Text("↩ add · ↑↓ move · esc close").wbFont(10.5).foregroundStyle(t.text3.color).padding(.horizontal, 14).padding(.vertical, 7)
        }
        .frame(width: 420)
        .background(t.surface.color, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.separatorStrong.color, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Add a block")
        .accessibilityIdentifier("workbench.search")
        .accessibilitySortPriority(20_000)
    }

    @ViewBuilder private var field: some View {
        if interactive {
            TextField("Find a block", text: Binding(get: { model.search?.query ?? "" }, set: { model.search?.query = $0; model.search?.index = 0 }))
                .textFieldStyle(.plain).wbFont(15).foregroundStyle(t.text.color)
                .focused($focused)
                .onSubmit { model.commitSearch() }
                .onKeyPress(.downArrow) { model.moveSearch(1); return .handled }
                .onKeyPress(.upArrow) { model.moveSearch(-1); return .handled }
                .onExitCommand { model.cancelSearch() }
                .onAppear { focused = true }
        } else {
            Text((model.search?.query).flatMap { $0.isEmpty ? nil : $0 } ?? "Find a block").wbFont(15)
                .foregroundStyle((model.search?.query.isEmpty ?? true ? t.text3 : t.text).color)
        }
    }

    private func row(_ item: BlockTemplate, on: Bool) -> some View {
        HStack(spacing: 10) {
            BlockFace(block: item.block(id: item.id), ghost: false, state: .normal, zoom: 0.2).frame(width: 30, height: 18)
            Text(item.label).wbFont(13, .semibold).foregroundStyle(t.text.color).lineLimit(1).fixedSize()
            if let s = item.sub { Text(s).wbFont(12).foregroundStyle(t.text2.color).lineLimit(1) }
            Spacer(minLength: 8)
            Text(item.kind.spoken).wbFont(11).foregroundStyle(t.text3.color)
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(on ? t.accent.color.opacity(0.16) : .clear)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.label), \(item.kind.spoken)")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - YAML view (§ 13.3)

/// The definition file as text. Edits apply with ⌘↩ (or by switching back to Graph) as ONE undo step on the canvas's
/// stack; the text view keeps no undo of its own (`allowsUndo = false`), so ⌘Z means the same thing in both views.
struct YAMLView: View {
    @Bindable var model: WorkbenchModel
    var interactive: Bool
    @Environment(\.wbTheme) private var t

    var body: some View {
        VStack(spacing: 0) {
            if let b = model.unmodelledBanner { banner(b, error: false) }
            if let e = model.yamlError { banner("The file does not read, so nothing changed: \(e)", error: true) }
            if interactive {
                YAMLTextView(text: $model.yamlDraft, theme: t, onApply: { model.applyYAML() })
            } else {
                Text(model.yamlDraft).wbFont(12, mono: true).foregroundStyle(t.text.color)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(12).clipped()
            }
            HStack(spacing: 10) {
                Text(model.yamlEdited ? "edited · ⌘↩ applies · ⌘Z drops the edit" : "the file the canvas writes · edits apply as one undo step")
                    .wbFont(12).foregroundStyle(t.text2.color)
                Spacer()
                Button { model.applyYAML() } label: {
                    Text("Apply ⌘↩").wbFont(12, .medium).foregroundStyle((model.yamlEdited ? t.text : t.text3).color)
                        .padding(.horizontal, 10).padding(.vertical, 3)
                        .background(t.control.color, in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!model.yamlEdited)
                .accessibilityLabel("Apply the YAML edit")
            }
            .padding(.horizontal, 16).frame(height: 30).background(t.canvas.color)
        }
        .background(t.canvas.color)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("YAML of \(model.title)")
        .accessibilityIdentifier("workbench.yaml")
    }

    private func banner(_ s: String, error: Bool) -> some View {
        Text(s).wbFont(12.5, .medium).foregroundStyle((error ? t.needsText : t.text).color)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 8)
            .background((error ? t.diffDelFill : t.control).color)
            .accessibilityAddTraits(.isStaticText)
    }
}

/// A plain NSTextView: monospaced, no undo of its own, no smart quotes or substitutions.
struct YAMLTextView: NSViewRepresentable {
    @Binding var text: String
    var theme: ThemeTokens
    var onApply: () -> Void

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let tv = scroll.documentView as! NSTextView
        tv.allowsUndo = false
        tv.isRichText = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        tv.textContainerInset = NSSize(width: 10, height: 10)
        tv.delegate = context.coordinator
        tv.string = text
        tv.setAccessibilityIdentifier("workbench.yaml.text")
        apply(theme, to: tv)
        return scroll
    }

    func updateNSView(_ v: NSScrollView, context: Context) {
        guard let tv = v.documentView as? NSTextView else { return }
        context.coordinator.parent = self
        if tv.string != text { tv.string = text }
        apply(theme, to: tv)
    }

    private func apply(_ t: ThemeTokens, to tv: NSTextView) {
        tv.backgroundColor = NSColor(t.canvas.color)
        tv.textColor = NSColor(t.text.color)
        tv.insertionPointColor = NSColor(t.text.color)
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: YAMLTextView
        init(_ p: YAMLTextView) { parent = p }
        func textDidChange(_ n: Notification) {
            guard let tv = n.object as? NSTextView else { return }
            parent.text = tv.string
        }
    }
}

// MARK: - Window shortcuts

/// Shortcuts that work wherever focus is in the workbench window (SwiftUI's key-equivalent buttons are asked before
/// the main menu, so ⌘K here adds a block rather than opening the app's Search). Hidden, zero-size buttons.
struct WorkbenchShortcuts: View {
    @Bindable var model: WorkbenchModel
    var body: some View {
        ZStack {
            Button("Graph or YAML") { model.toggleViewMode() }.keyboardShortcut("y", modifiers: [.command, .shift])
            if model.viewMode == .graph {
                Button("Add a block") { model.openSearch() }.keyboardShortcut("k", modifiers: .command)
                Button("Next problem") { model.selectNextProblem() }.keyboardShortcut("'", modifiers: .command)
                Button("Zoom to selection") { withAnimation(WBMotion.snappy) { model.zoomToSelection() } }.keyboardShortcut("0", modifiers: [.command, .option])
                Button("Select all blocks") { model.selectAll() }.keyboardShortcut("a", modifiers: .command)
                Button("Wire to the next block") { model.wireToNeighbour(.right) }.keyboardShortcut(.rightArrow, modifiers: .option)
                Button("Wire to the block below") { model.wireToNeighbour(.down) }.keyboardShortcut(.downArrow, modifiers: .option)
            }
        }
        .buttonStyle(.plain)
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }
}

// MARK: - Rotors (LAB-2600)

extension WorkbenchA11y {
    struct WireEntry: Identifiable { let id: WireID; let label: String }
    struct ProblemEntry { let problem: String; let target: String; let label: String }

    /// The Wires rotor: every wire in graph order, read with its condition.
    static func wireRotor(_ m: WorkbenchModel) -> [WireEntry] {
        m.scene.wireOrder.compactMap { id in m.graph.wire(id).map { WireEntry(id: id, label: m.speech.wire($0)) } }
    }

    /// The Problems rotor: each problem, landing on its first block (or wire).
    static func problemRotor(_ m: WorkbenchModel) -> [ProblemEntry] {
        m.problems.compactMap { p in
            (p.blocks.first ?? p.wires.first).map { ProblemEntry(problem: p.id, target: $0, label: "\(p.check): \(p.message)") }
        }
    }
}
