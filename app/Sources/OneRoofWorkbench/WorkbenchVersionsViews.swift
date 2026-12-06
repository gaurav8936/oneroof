import SwiftUI
import AppKit
import OneRoofCore

// LAB-2630 / LAB-2631 / LAB-2632 · V2 F9 · The views: the compare overlay over the canvas (added green, removed as red
// ghosts, changed amber; gap analysis E1), the History list, ⇧⌘K project search, the toolbar's Compare menu and the
// palette's Parts section with version chips (E7).

extension ThemeTokens {
    /// The diff colours: the app's diff tokens for added / removed, the MOCK amber for changed (no new hex).
    func diffInk(_ m: DiffMark) -> RGB {
        switch m {
        case .added: return diffAddText
        case .removed: return diffDelText
        case .changed: return mockInk
        case .same: return separatorStrong
        }
    }
    func diffFill(_ m: DiffMark) -> RGB {
        switch m {
        case .added: return diffAddFill
        case .removed: return diffDelFill
        case .changed: return mockFill
        case .same: return surface
        }
    }
}

/// Everything F9 draws over the canvas area: the compare marks and header, History, ⇧⌘K, and their shortcuts.
struct VersionsLayer: View {
    @Bindable var model: WorkbenchModel
    var interactive: Bool
    @Environment(\.wbTheme) private var t

    var body: some View {
        let overlay = model.viewMode == .graph ? model.diffOverlay : nil
        ZStack(alignment: .topLeading) {
            if let o = overlay {
                Canvas { ctx, _ in draw(o, &ctx) }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                CompareHeader(model: model, overlay: o, interactive: interactive).padding(12)
            }
            if model.versions.historyOpen {
                HStack { Spacer(); HistoryPanel(model: model, interactive: interactive).padding(12) }
            }
            if model.versions.projectSearch != nil {
                HStack { Spacer(); ProjectSearchPanel(model: model, interactive: interactive); Spacer() }.padding(.top, 56)
            }
        }
        .background { if interactive { VersionsShortcuts(model: model) } }
    }

    private func rect(_ r: CanvasRect) -> CGRect {
        let o = model.toScreen(CanvasPoint(r.x, r.y))
        return CGRect(x: o.x, y: o.y, width: r.width * model.zoom, height: r.height * model.zoom)
    }

    private func draw(_ o: DiffOverlay, _ ctx: inout GraphicsContext) {
        let z = model.zoom
        // Wires under blocks.
        for (id, c) in o.scene.curves {
            let m = o.mark(wire: id)
            guard m != .same else { continue }
            var p = Path()
            p.move(to: model.toScreen(c.p0)); p.addCurve(to: model.toScreen(c.p1), control1: model.toScreen(c.c1), control2: model.toScreen(c.c2))
            let style = m == .removed ? StrokeStyle(lineWidth: max(1.5, 2.5 * z), lineCap: .round, dash: [6 * z, 5 * z])
                                      : StrokeStyle(lineWidth: max(2, 3.5 * z), lineCap: .round)
            ctx.stroke(p, with: .color(t.diffInk(m).color.opacity(m == .removed ? 0.9 : 0.75)), style: style)
        }
        for pb in o.scene.blocks {
            let m = o.mark(block: pb.block.id)
            guard m != .same else { continue }
            let r = rect(pb.rect).insetBy(dx: -3 * z, dy: -3 * z)
            let shape = Path(roundedRect: r, cornerRadius: 12 * z)
            if m == .removed {
                // A red ghost where the block was: tinted, dashed, its name struck through.
                ctx.fill(shape, with: .color(t.diffFill(.removed).color.opacity(0.9)))
                ctx.stroke(shape, with: .color(t.diffInk(.removed).color), style: StrokeStyle(lineWidth: max(1.5, 2 * z), dash: [6 * z, 4 * z]))
                if z >= 0.3 {
                    ctx.draw(Text(pb.block.label).font(.system(size: 13 * z, weight: .semibold)).strikethrough().foregroundStyle(t.diffInk(.removed).color),
                             at: CGPoint(x: r.midX, y: r.midY))
                }
            } else {
                ctx.stroke(shape, with: .color(t.diffInk(m).color), style: StrokeStyle(lineWidth: max(2, 3 * z)))
                if z >= 0.3 {
                    let tag = m == .added ? "NEW" : "CHANGED"
                    let pt = CGPoint(x: r.maxX - 4 * z, y: r.minY - 2 * z)
                    let label = ctx.resolve(Text(tag).font(.system(size: max(8, 9.5 * z), weight: .bold)).foregroundStyle(t.diffInk(m).color))
                    let size = label.measure(in: CGSize(width: 200, height: 40))
                    let pill = CGRect(x: pt.x - size.width - 10, y: pt.y - size.height / 2 - 2, width: size.width + 10, height: size.height + 4)
                    ctx.fill(Path(roundedRect: pill, cornerRadius: pill.height / 2), with: .color(t.diffFill(m).color))
                    ctx.stroke(Path(roundedRect: pill, cornerRadius: pill.height / 2), with: .color(t.diffInk(m).color), lineWidth: 1)
                    ctx.draw(label, at: CGPoint(x: pill.midX, y: pill.midY))
                }
            }
        }
    }
}

/// "COMPARE WITH 75e1edb · 6 wires added …", the legend, Copy "What changed", Close.
struct CompareHeader: View {
    @Bindable var model: WorkbenchModel
    let overlay: DiffOverlay
    var interactive: Bool
    @Environment(\.wbTheme) private var t

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("COMPARE WITH \(overlay.label.uppercased())").wbFont(10.5, .bold).foregroundStyle(t.text2.color)
                Spacer(minLength: 8)
                if interactive {
                    small("Copy What changed") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(model.whatChangedText ?? "", forType: .string)
                        model.announce("What changed copied")
                    }
                    small("Close") { model.closeCompare() }.keyboardShortcut(.cancelAction)
                }
            }
            Text(overlay.diff.summary).wbFont(12.5, .semibold).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                legend(.added, "added"); legend(.removed, "removed"); legend(.changed, "changed")
            }
            ForEach(Array(changedLines.prefix(6).enumerated()), id: \.offset) { _, line in
                Text(line).wbFont(11, mono: true).foregroundStyle(t.text2.color).lineLimit(1)
            }
        }
        .padding(12)
        .frame(width: 380, alignment: .leading)
        .background(t.surface.color, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.separatorStrong.color, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(overlay.announcement)
        .accessibilityIdentifier("workbench.compare")
    }

    /// The first changes, one line each (wires first: they are what a recipe change usually is).
    private var changedLines: [String] {
        let d = overlay.diff
        return d.addedWires.map { "+ " + GraphDiff.wireText($0) } + d.removedWires.map { "- " + GraphDiff.wireText($0) }
            + d.changedWires.map { c in "~ \(c.id)" + (c.condition.map { ": \($0.beforeText) → \($0.afterText)" } ?? (c.rewired ? ": rewired" : "")) }
            + d.addedBlocks.map { "+ \($0.id)" } + d.removedBlocks.map { "- \($0.id)" } + d.changedBlocks.map { "~ \($0.id): \($0.fields.map(\.name).joined(separator: ", "))" }
    }

    private func legend(_ m: DiffMark, _ s: String) -> some View {
        Text(s).wbFont(10.5, .semibold).foregroundStyle(t.diffInk(m).color)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(t.diffFill(m).color, in: Capsule())
            .overlay(Capsule().stroke(t.diffInk(m).color, lineWidth: 1))
    }

    private func small(_ s: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(s).wbFont(11.5, .medium).foregroundStyle(t.text.color)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(t.control.color, in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain).accessibilityLabel(s)
    }
}

/// The recipe's commits (git log --follow); a click compares the canvas with that version.
struct HistoryPanel: View {
    @Bindable var model: WorkbenchModel
    var interactive: Bool
    @Environment(\.wbTheme) private var t

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("HISTORY").wbFont(10.5, .bold).foregroundStyle(t.text2.color)
                Text(model.recipeFile?.lastPathComponent ?? "").wbFont(10.5, mono: true).foregroundStyle(t.text3.color).lineLimit(1)
                Spacer()
                if interactive {
                    Button { model.versions.historyOpen = false } label: { Text("✕").wbFont(12).foregroundStyle(t.text2.color) }
                        .buttonStyle(.plain).accessibilityLabel("Close history")
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            Divider()
            if let note = model.versions.historyNote {
                Text(note).wbFont(12).foregroundStyle(t.text2.color).padding(12).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(model.versions.history) { e in
                let on = model.versions.base?.label == e.short
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(e.short).wbFont(11, .semibold, mono: true).foregroundStyle((on ? t.accentText : t.text).color)
                        Text(String(e.date.prefix(10))).wbFont(11).foregroundStyle(t.text3.color)
                        Spacer(minLength: 0)
                        Text(e.author).wbFont(11).foregroundStyle(t.text3.color).lineLimit(1)
                    }
                    Text(e.subject).wbFont(12).foregroundStyle(t.text2.color).lineLimit(2)
                }
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(on ? t.selection.color : .clear)
                .contentShape(Rectangle())
                .onTapGesture { if interactive { model.compare(with: e) } }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Compare with \(e.short), \(e.subject)")
                .accessibilityAddTraits(.isButton)
            }
        }
        .frame(width: 320, alignment: .leading)
        .background(t.surface.color, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.separatorStrong.color, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("History")
        .accessibilityIdentifier("workbench.history")
    }
}

/// ⇧⌘K over every recipe in the project.
struct ProjectSearchPanel: View {
    @Bindable var model: WorkbenchModel
    var interactive: Bool
    @Environment(\.wbTheme) private var t
    @FocusState private var focused: Bool

    var body: some View {
        let results = model.projectSearchResults
        let index = model.versions.projectSearch?.index ?? 0
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("SEARCH THE PROJECT").wbFont(10.5, .bold).foregroundStyle(t.text2.color)
                Spacer()
                Text("\(results.count) block\(results.count == 1 ? "" : "s")").wbFont(10.5, mono: true).foregroundStyle(t.text3.color)
            }
            .padding(.horizontal, 14).padding(.top, 10)
            field.padding(.horizontal, 14).padding(.vertical, 8)
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                if results.isEmpty { Text("No block matches.").wbFont(12.5).foregroundStyle(t.text2.color).padding(14) }
                ForEach(Array(results.prefix(10).enumerated()), id: \.element.id) { i, hit in
                    row(hit, on: i == index).contentShape(Rectangle())
                        .onTapGesture { if interactive { model.commitProjectSearch(hit) } }
                }
            }
            .padding(.vertical, 4)
            Divider()
            Text("↩ go · ↑↓ move · esc close · where is guard used · hosted · unpinned · kind:gate · takes:citations")
                .wbFont(10.5).foregroundStyle(t.text3.color).padding(.horizontal, 14).padding(.vertical, 7)
        }
        .frame(width: 560)
        .background(t.surface.color, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.separatorStrong.color, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Search the project")
        .accessibilityIdentifier("workbench.projectSearch")
        .accessibilitySortPriority(20_000)
    }

    @ViewBuilder private var field: some View {
        if interactive {
            TextField("Find blocks in every recipe", text: Binding(get: { model.versions.projectSearch?.query ?? "" },
                                                                   set: { model.versions.projectSearch?.query = $0; model.versions.projectSearch?.index = 0 }))
                .textFieldStyle(.plain).wbFont(15).foregroundStyle(t.text.color)
                .focused($focused)
                .onSubmit { model.commitProjectSearch() }
                .onKeyPress(.downArrow) { model.moveProjectSearch(1); return .handled }
                .onKeyPress(.upArrow) { model.moveProjectSearch(-1); return .handled }
                .onExitCommand { model.cancelProjectSearch() }
                .onAppear { focused = true }
        } else {
            let q = model.versions.projectSearch?.query ?? ""
            Text(q.isEmpty ? "Find blocks in every recipe" : q).wbFont(15).foregroundStyle((q.isEmpty ? t.text3 : t.text).color)
        }
    }

    private func row(_ hit: BlockHit, on: Bool) -> some View {
        HStack(spacing: 10) {
            BlockFace(block: Block(id: hit.block, kind: hit.kind, typeRef: nil, label: hit.label), ghost: false, state: .normal, zoom: 0.2)
                .frame(width: 30, height: 18)
            Text(hit.label).wbFont(13, .semibold).foregroundStyle(t.text.color).lineLimit(1).fixedSize()
            Text(hit.recipe).wbFont(11.5, mono: true).foregroundStyle(t.text2.color).lineLimit(1)
            Spacer(minLength: 8)
            Text(hit.why).wbFont(11).foregroundStyle(t.text3.color).lineLimit(1)
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(on ? t.selection.color : .clear)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(hit.label) in \(hit.recipe), \(hit.why)")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

/// ⇧⌘K (project search), ⌥⌘H (history); hidden key-equivalent buttons like `WorkbenchShortcuts`.
struct VersionsShortcuts: View {
    @Bindable var model: WorkbenchModel
    var body: some View {
        ZStack {
            Button("Search the project") { model.openProjectSearch() }.keyboardShortcut("k", modifiers: [.command, .shift])
            Button("History") { model.openHistory() }.keyboardShortcut("h", modifiers: [.command, .option])
        }
        .buttonStyle(.plain).frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
    }
}

/// The toolbar's "Compare ▾" (with saved, History…, close) and "Search project".
struct VersionsToolbarItems: View {
    @Bindable var model: WorkbenchModel
    var interactive = true
    /// LAB-2797: false in the compact toolbar (Search moves into "View ▾").
    var showsSearch = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        if model.viewMode == .graph {
            if interactive {
                Menu {
                    Button("Compare with saved") { model.compareWithSaved() }
                    Button("History…  ⌥⌘H") { model.openHistory() }
                    Divider()
                    Button("Close compare") { model.closeCompare() }.disabled(model.versions.base == nil)
                } label: { Text("Compare ▾").wbFont(12.5, .medium).foregroundStyle(t.text.color) }
                    .menuStyle(.borderlessButton).fixedSize()
                    .accessibilityLabel("Compare with another version")
                if showsSearch {
                    Button { model.openProjectSearch() } label: {
                        Text("Search ⇧⌘K").wbFont(12.5, .medium).foregroundStyle(t.text.color)
                    }
                    .buttonStyle(.plain).accessibilityLabel("Search the project")
                }
            } else {
                Text("Compare ▾").wbFont(12.5, .medium).foregroundStyle((model.versions.base == nil ? t.text : t.accentText).color)
            }
        }
    }
}

/// The palette's Parts section (E7): each part with its version chips (a click uses that version, linked), the parts
/// this recipe uses with their status (Update, Detach), and "Save as part" for the selected pattern frame.
struct PartsPaletteSection: View {
    @Bindable var model: WorkbenchModel
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("PARTS").wbFont(10.5, .bold).foregroundStyle(t.text2.color).padding(.top, 8)
            if model.versions.parts.isEmpty {
                Text(model.projectRoot == nil ? "Parts live in a project's parts/ folder." : "No parts yet: select a pattern frame and save it.")
                    .wbFont(11).foregroundStyle(t.text3.color).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(model.versions.parts) { p in partRow(p) }
            let uses = model.graph.partUses
            if !uses.isEmpty {
                Text("IN THIS RECIPE").wbFont(10, .bold).foregroundStyle(t.text3.color).padding(.top, 4)
                ForEach(uses, id: \.frame) { u in useRow(u) }
            }
            saveRow
            if let note = model.versions.partsNote { Text(note).wbFont(11).foregroundStyle(t.text2.color).lineLimit(2) }
        }
        .onAppear { if interactive { model.reloadParts() } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Parts")
    }

    private func partRow(_ p: Part) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(p.name).wbFont(12.5, .semibold).foregroundStyle(t.text.color).lineLimit(1)
                Spacer(minLength: 4)
                Text(p.id).wbFont(10.5, mono: true).foregroundStyle(t.text3.color).lineLimit(1)
            }
            HStack(spacing: 4) {
                ForEach(p.versions.map(\.version), id: \.self) { v in chip(p, v) }
                Spacer(minLength: 2)
                if interactive && p.latest > 1 {
                    Button { model.previewBumpAll(p.id) } label: {
                        Text("Bump all users").wbFont(10.5, .semibold).foregroundStyle(t.accentText.color)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Bump every recipe using \(p.name) to v\(p.latest): shows each recipe's diff first")
                }
            }
            if let plan = model.versions.bumpPlan, plan.part == p.id { bumpPreview(plan) }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(t.surface.color, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(t.framePattern.color, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Part \(p.name), latest v\(p.latest)")
        .accessibilityIdentifier("palette.part.\(p.id)")
    }

    /// LAB-2672: each recipe's diff before anything is written; Bump applies, one undo per recipe.
    private func bumpPreview(_ plan: PartsBump.Plan) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(plan.summary).wbFont(11, .semibold).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
            ForEach(plan.items, id: \.recipe) { item in
                Text(item.preview).wbFont(10, mono: true).foregroundStyle(t.text2.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(6).background(t.control.color, in: RoundedRectangle(cornerRadius: 7))
                    .accessibilityLabel("Diff for \(item.name): \(item.diff.summary)")
            }
            if interactive {
                HStack(spacing: 8) {
                    Button("Bump") { model.applyBumpAll() }.accessibilityLabel("Bump these recipes")
                    Button("Cancel") { model.cancelBumpAll() }
                }
                .font(.system(size: 11.5))
            }
        }
        .padding(.top, 4)
    }

    private func chip(_ p: Part, _ v: Int) -> some View {
        let latest = v == p.latest
        let label = Text("v\(v)").wbFont(10.5, latest ? .bold : .medium, mono: true)
            .foregroundStyle((latest ? t.accentText : t.text2).color)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background((latest ? t.accent.color.opacity(0.12) : t.control.color), in: Capsule())
            .overlay(Capsule().stroke(t.separator.color, lineWidth: 1))
        return Group {
            if interactive {
                Button { model.usePart(p.id, version: v) } label: { label }.buttonStyle(.plain)
            } else { label }
        }
        .accessibilityLabel("Use \(p.name) v\(v)\(latest ? ", latest" : "")")
        .accessibilityAddTraits(.isButton)
    }

    private func useRow(_ u: PartUse) -> some View {
        let status = model.partStatus(u)
        let (text, ink): (String, DiffMark) = {
            switch status {
            case .current: return ("v\(u.ref.version) · current", .same)
            case .behind(let n): return ("v\(u.ref.version) · v\(n) out", .changed)
            case .edited: return ("v\(u.ref.version) · edited here", .changed)
            case .missing: return ("v\(u.ref.version) · missing", .removed)
            }
        }()
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(u.ref.id).wbFont(11.5, .semibold, mono: true).foregroundStyle(t.text.color).lineLimit(1)
                Spacer(minLength: 4)
                Text(text).wbFont(10.5, .semibold).foregroundStyle((ink == .same ? t.text2 : t.diffInk(ink)).color)
            }
            if interactive {
                HStack(spacing: 6) {
                    if case .behind(let n) = status { small("Update to v\(n)") { model.updatePart(u, to: n) } }
                    small("Detach") { model.detachPart(u) }
                }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(t.surface2.color, in: RoundedRectangle(cornerRadius: 9))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(u.ref) in this recipe, \(text)")
    }

    @ViewBuilder private var saveRow: some View {
        let frame = model.partCandidateFrame
        let can = frame != nil || !model.selection.blockIds.isEmpty
        if interactive {
            HStack(spacing: 6) {
                TextField("part-id", text: Binding(get: { model.versions.newPartId }, set: { model.versions.newPartId = $0 })).textFieldStyle(.roundedBorder).wbFont(11.5, mono: true)
                small("Save as part") {
                    let id = model.versions.newPartId.isEmpty ? (frame.map { String($0.id.dropFirst(6)).replacingOccurrences(of: "_", with: "-") } ?? "") : model.versions.newPartId
                    if model.saveAsPart(id) != nil { model.versions.newPartId = "" }
                }
                .disabled(!can || model.projectRoot == nil)
            }
            .padding(.top, 2)
        } else if can {
            Text("Save \(frame?.id ?? "selection") as part").wbFont(11).foregroundStyle(t.text2.color)
        }
    }

    private func small(_ s: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(s).wbFont(11, .medium).foregroundStyle(t.text.color)
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(t.control.color, in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain).accessibilityLabel(s)
    }
}
