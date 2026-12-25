import SwiftUI
import PencilKit

// LAB-2876 · iPad v6 · full parity: every Settings pane of the Mac app (General … Evals, as SettingsView.v2Panes) read from
// the Mac, and the Workbench canvas: the system map (intake, then each recipe's stages, people, writes and wires) laid
// out in columns, with pan and pinch, a tap that opens a block's inspector, and the Pencil to draw over it (kept on this
// iPad per recipe). The structure is read-only, as on the Mac (GraphEditor.structureLock); changing a setting or a recipe
// stays on the Mac. Needs helper 0.15.0 (bridge/parity.py). `python3 ios/parity-check.py` checks the iPad reaches all of it.

// MARK: - What the helper sends

struct MacSettingItem: Codable, Hashable { let key: String; let value: JSONValue?
    /// helper 0.20.0: a name shown as written (Settings › Connectors' titles: "GitHub", "HTTP / REST").
    var label: String?
    static func == (a: Self, b: Self) -> Bool { a.key == b.key }
    func hash(into h: inout Hasher) { h.combine(key) }
}
struct MacSettingsPane: Codable, Hashable, Identifiable {
    let name: String
    let items: [MacSettingItem]
    var id: String { name }
}
struct MacSettingsPage: Codable { let panes: [MacSettingsPane]; let read: Bool; let note: String? }

struct WBBlock: Codable, Hashable, Identifiable {
    let id: String
    let label: String
    let kind: String?
    let agent: String?
    let model: String?
    let inputs: [String]?
    let outputs: [String]?
    let canOnly: String?
    let sub: String?
}
struct WBWire: Codable, Hashable { let id: String?; let from: String; let to: String; let says: String?; let when: String? }
struct WBRecipe: Codable, Hashable, Identifiable {
    let id: String
    let name: String
    let useCase: String?
    let pattern: String?
    let lead: String?
    let blocks: [WBBlock]
    let wires: [WBWire]
    let file: String?
}
struct WBRoute: Codable, Hashable { let from: String; let to: String; let useCase: String?; let recipe: String }
struct WorkbenchPage: Codable {
    let intake: [WBBlock]
    let recipes: [WBRecipe]
    let routes: [WBRoute]
    let projects: [String]?
    let project: String?
}

extension BridgeClient {
    func macSettings() async throws -> MacSettingsPage { try await request("GET", "/api/mac-settings") }
    func workbench(project: String? = nil) async throws -> WorkbenchPage {
        try await request("GET", "/api/workbench" + (project.map { "?project=" + ($0.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? $0) } ?? ""))
    }
}

private func parityError(_ e: Error) -> String { DeskError.explain(e).replacingOccurrences(of: DeskError.helperNeeded, with: "0.15.0") }

// MARK: - Settings: this iPad and One Roof on the Mac

enum PadSettingsSide: String, CaseIterable {
    case iPad, mac
    var title: String { self == .iPad ? "This iPad" : "One Roof on the Mac" }
}

struct PadSettings: View {
    @AppStorage("padSettingsSide") private var side: PadSettingsSide = .iPad
    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $side) { ForEach(PadSettingsSide.allCases, id: \.self) { Text($0.title).tag($0) } }
                .pickerStyle(.segmented).padding(.horizontal).padding(.vertical, 8)
            switch side {
            case .iPad: SettingsView()
            case .mac: PadMacSettings()
            }
        }
    }
}

struct PadMacSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @AppStorage("padMacSettingsPane") private var pane = "General"
    @State private var page: MacSettingsPage?
    @State private var error: String?
    private var look: Look { Look(stored: lookName) }

    var body: some View {
        NavigationSplitView {
            List(page?.panes ?? [], selection: Binding(get: { pane }, set: { pane = $0 ?? "General" })) { p in
                Label(p.name, systemImage: Self.symbol(p.name)).tag(p.name)
            }
            .navigationTitle("Mac Settings")
            .refreshable { await load() }
        } detail: {
            List {
                if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                if let note = page?.note { Text(note).foregroundStyle(look.text2) }
                if let p = page?.panes.first(where: { $0.name == pane }) {
                    Section(p.name.uppercased()) {
                        if p.items.isEmpty { Text("Nothing saved for this pane on the Mac yet.").foregroundStyle(look.text3) }
                        ForEach(p.items, id: \.key) { item in row(item) }
                    }
                }
                Section {
                    Label("Change these in One Roof's Settings on the Mac (⌘,). The Mac app owns them and writes them back whole, so a change made here would be lost.",
                          systemImage: "desktopcomputer").font(.caption).foregroundStyle(.secondary)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(look.window)
            .navigationTitle(pane)
        }
        .task { await load() }
    }

    static func symbol(_ name: String) -> String {
        switch name {
        case "General": return "gearshape"; case "Appearance": return "paintpalette"; case "Seats & accounts": return "person.2"
        case "Notifications": return "bell.badge"; case "On-device model": return "cpu"; case "Foundations": return "building.columns"
        case "Learn": return "graduationcap"; case "Shortcuts": return "keyboard"; case "Updates": return "arrow.down.circle"
        case "Permissions": return "lock.shield"; case "Linear": return "square.grid.2x2"; case "Evals": return "chart.bar.xaxis"
        case "Connectors": return "point.3.connected.trianglepath.dotted"
        default: return "circle"
        }
    }

    /// "notifyLongCommands" → "Notify long commands".
    static func words(_ key: String) -> String {
        var out = ""
        for (i, ch) in key.enumerated() {
            if ch.isUppercase && i > 0 { out += " " + ch.lowercased() } else if ch == "." { out += " · " } else { out.append(ch) }
        }
        return out.prefix(1).uppercased() + out.dropFirst()
    }

    @ViewBuilder private func row(_ item: MacSettingItem) -> some View {
        let raw = item.value?.raw
        let title = item.label ?? Self.words(item.key)
        if let b = raw as? Bool {
            LabeledContent(title) {
                Image(systemName: b ? "checkmark.circle.fill" : "circle").foregroundStyle(b ? .green : look.text3)
            }
        } else if let s = raw as? String {
            LabeledContent(title, value: s.isEmpty ? "—" : s)
        } else if let d = raw as? Double {
            LabeledContent(title, value: d == d.rounded() ? "\(Int(d))" : String(format: "%.2f", d))
        } else if let v = item.value {
            DisclosureGroup(title) {
                Text(v.pretty).font(.caption.monospaced()).foregroundStyle(look.text).textSelection(.enabled)
            }
        } else {
            LabeledContent(title, value: "—")
        }
    }

    private func load() async {
        guard let c = model.client else { return }
        do { page = try await c.macSettings(); error = nil } catch { self.error = parityError(error) }
    }
}

// MARK: - Workbench canvas

/// Columns from the wires (a block's column = the longest path to it), rows in order within a column.
enum WBLayout {
    static let w: CGFloat = 190, h: CGFloat = 74, gapX: CGFloat = 70, gapY: CGFloat = 26, perBand = 4

    static func positions(blocks: [WBBlock], wires: [WBWire]) -> [String: CGPoint] {
        let ids = blocks.map(\.id)
        var col = Dictionary(uniqueKeysWithValues: ids.map { ($0, 0) })
        let forward = wires.filter { w in
            guard let a = ids.firstIndex(of: w.from), let b = ids.firstIndex(of: w.to) else { return false }
            return a < b   // back edges (loops back to a step) do not push columns
        }
        for _ in 0..<ids.count {
            var moved = false
            for w in forward where (col[w.to] ?? 0) < (col[w.from] ?? 0) + 1 { col[w.to] = (col[w.from] ?? 0) + 1; moved = true }
            if !moved { break }
        }
        // A long pipeline wraps into bands of `perBand` columns (a 13-inch iPad shows about five at full size).
        var rowIn: [Int: Int] = [:]
        for id in ids { rowIn[col[id] ?? 0, default: 0] += 1 }
        let tallest = max(1, rowIn.values.max() ?? 1)
        let bandHeight = CGFloat(tallest) * (h + gapY) + 50
        var placed: [Int: Int] = [:], out: [String: CGPoint] = [:]
        for id in ids {
            let c = col[id] ?? 0, r = placed[c, default: 0]
            placed[c] = r + 1
            let band = c / perBand, x = c % perBand
            out[id] = CGPoint(x: CGFloat(x) * (w + gapX) + w / 2 + 30, y: CGFloat(band) * bandHeight + CGFloat(r) * (h + gapY) + h / 2 + 30)
        }
        return out
    }
}

struct PadWorkbench: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @AppStorage("padWorkbenchRecipe") private var recipeId = "intake"
    @AppStorage("padToolsProject") private var useCase = ""  // ONR-97
    @State private var page: WorkbenchPage?
    @State private var error: String?
    @State private var selected: WBBlock?
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var drawing = false
    @State private var fitRequest = 0
    @State private var canvas = PKCanvasView()
    private var look: Look { Look(stored: lookName) }

    private var graph: (blocks: [WBBlock], wires: [WBWire], title: String) {
        guard let page else { return ([], [], "") }
        if let r = page.recipes.first(where: { $0.id == recipeId }) { return (r.blocks, r.wires, r.name) }
        // Intake: its steps in a line, then the decision's three ways out (a recipe per use case, a person, refused).
        var blocks = page.intake.filter { !["intake.refused", "intake.person"].contains($0.id) }
        var wires = zip(blocks, blocks.dropFirst()).map { WBWire(id: nil, from: $0.id, to: $1.id, says: nil, when: nil) }
        for r in page.recipes {
            let b = WBBlock(id: "recipe:\(r.id)", label: r.name, kind: "recipe", agent: r.useCase, model: nil, inputs: nil, outputs: nil, canOnly: nil, sub: r.pattern)
            blocks.append(b); wires.append(WBWire(id: nil, from: "intake.decision", to: b.id, says: r.useCase, when: nil))
        }
        for id in ["intake.person", "intake.refused"] {
            if let b = page.intake.first(where: { $0.id == id }) { blocks.append(b); wires.append(WBWire(id: nil, from: "intake.decision", to: id, says: nil, when: nil)) }
        }
        return (blocks, wires, "Intake → recipes")
    }

    var body: some View {
        let g = graph
        let pos = WBLayout.positions(blocks: g.blocks, wires: g.wires)
        let size = CGSize(width: (pos.values.map(\.x).max() ?? 0) + WBLayout.w, height: (pos.values.map(\.y).max() ?? 0) + WBLayout.h + 40)
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        chip("Intake", "intake")
                        ForEach(page?.recipes ?? []) { r in chip(r.name, r.id) }
                    }
                }
                Spacer(minLength: 4)
                Button { withAnimation { fitRequest += 1 } } label: { Image(systemName: "arrow.up.left.and.down.right.magnifyingglass") }
                Toggle(isOn: $drawing) { Image(systemName: "pencil.tip") }.toggleStyle(.button)
                if drawing { Button { canvas.drawing = PKDrawing(); saveDrawing() } label: { Image(systemName: "trash") } }
            }
            .padding(.horizontal).padding(.vertical, 8)
            if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).padding(.horizontal) }
            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    look.window
                    ZStack(alignment: .topLeading) {
                        Canvas { ctx, _ in
                            for w in g.wires {
                                guard let a = pos[w.from], let b = pos[w.to] else { continue }
                                var p = Path()
                                let start = CGPoint(x: a.x + WBLayout.w / 2, y: a.y), end = CGPoint(x: b.x - WBLayout.w / 2, y: b.y)
                                p.move(to: start)
                                if end.x > start.x {
                                    p.addCurve(to: end, control1: CGPoint(x: start.x + 40, y: start.y), control2: CGPoint(x: end.x - 40, y: end.y))
                                } else {   // a loop back: under the blocks
                                    let low = max(a.y, b.y) + WBLayout.h / 2 + 18
                                    p.addCurve(to: CGPoint(x: b.x, y: b.y + WBLayout.h / 2), control1: CGPoint(x: start.x + 30, y: low), control2: CGPoint(x: b.x, y: low))
                                }
                                ctx.stroke(p, with: .color(look.text3.opacity(0.7)), style: StrokeStyle(lineWidth: 1.5, dash: w.when?.contains("escalate") == true ? [4, 3] : []))
                            }
                        }
                        .frame(width: size.width, height: size.height)
                        ForEach(g.blocks) { b in
                            if let p = pos[b.id] { block(b).position(p) }
                        }
                        PencilLayer(canvas: canvas, active: drawing) { saveDrawing() }
                            .frame(width: size.width, height: size.height)
                            .allowsHitTesting(drawing)
                    }
                    .frame(width: size.width, height: size.height, alignment: .topLeading)
                    .scaleEffect(scale, anchor: .topLeading)
                    .offset(offset)
                }
                .clipped()
                .contentShape(Rectangle())
                .onAppear { fit(size, in: geo.size) }
                .onChange(of: "\(recipeId)|\(g.blocks.count)") { fit(size, in: geo.size) }
                .onChange(of: fitRequest) { fit(size, in: geo.size) }
                .gesture(drawing ? nil : SimultaneousGesture(
                    DragGesture().onChanged { v in offset = CGSize(width: lastOffset.width + v.translation.width, height: lastOffset.height + v.translation.height) }
                        .onEnded { _ in lastOffset = offset },
                    MagnifyGesture().onChanged { v in scale = min(3, max(0.3, lastScale * v.magnification)) }.onEnded { _ in lastScale = scale }))
            }
            Text("\(g.title) · \(g.blocks.count) blocks · \(g.wires.count) wires · read-only: change a recipe in the Factory on the Mac")
                .font(.caption).foregroundStyle(look.text3).padding(6)
        }
        .background(look.window)
        .sheet(item: $selected) { b in inspector(b) }
        .task { await load() }
        .onChange(of: recipeId) { loadDrawing() }
    }

    /// The whole map in view (never larger than 1:1, never smaller than a third), centred across, from the top.
    private func fit(_ content: CGSize, in view: CGSize) {
        guard content.width > 0, view.width > 0 else { return }
        let s = max(0.33, min(1, (view.width - 20) / content.width, (view.height - 20) / content.height))
        scale = s; lastScale = s
        offset = CGSize(width: max(0, (view.width - content.width * s) / 2), height: 0)
        lastOffset = offset
    }

    private func chip(_ t: String, _ id: String) -> some View {
        Button { recipeId = id } label: {
            Text(t).font(.caption.weight(.semibold)).lineLimit(1).fixedSize()
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(Capsule().fill(recipeId == id ? look.accent : look.chip))
                .foregroundStyle(recipeId == id ? look.accentInk : look.text)
        }
        .buttonStyle(.plain)
    }

    private func color(_ kind: String?) -> Color {
        switch kind ?? "" {
        case "model": return .purple
        case "small-model", "small": return .indigo
        case "person": return .orange
        case "write": return .teal
        case "finish": return .gray
        case "recipe": return .blue
        case "data": return .brown
        default: return look.accent
        }
    }

    private func block(_ b: WBBlock) -> some View {
        Button { selected = b } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Circle().fill(color(b.kind)).frame(width: 8, height: 8)
                    Text(b.label).font(.callout.weight(.semibold)).foregroundStyle(look.text).lineLimit(1)
                }
                Text(b.model ?? b.agent ?? b.sub ?? b.kind ?? "").font(.caption2.monospaced()).foregroundStyle(look.text2).lineLimit(1)
                Text((b.kind ?? "") + (b.canOnly.map { " · can only \($0)" } ?? "")).font(.caption2).foregroundStyle(look.text3).lineLimit(1)
            }
            .padding(10)
            .frame(width: WBLayout.w, height: WBLayout.h, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(look.chip))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(color(b.kind).opacity(0.7), lineWidth: 1.5))
        }
        .buttonStyle(.plain)
    }

    private func inspector(_ b: WBBlock) -> some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Kind", value: b.kind ?? "—")
                    if let a = b.agent { LabeledContent("Agent", value: a) }
                    if let m = b.model { LabeledContent("Model", value: m) }
                    if let c = b.canOnly { LabeledContent("Can only", value: c) }
                    if let s = b.sub { LabeledContent("Does", value: s) }
                }
                if let i = b.inputs, !i.isEmpty { Section("IN") { ForEach(i, id: \.self) { Text($0).font(.callout.monospaced()) } } }
                if let o = b.outputs, !o.isEmpty { Section("OUT") { ForEach(o, id: \.self) { Text($0).font(.callout.monospaced()) } } }
                let g = graph
                let into = g.wires.filter { $0.to == b.id }, out = g.wires.filter { $0.from == b.id }
                if !into.isEmpty || !out.isEmpty {
                    Section("WIRES") {
                        ForEach(Array((into + out).enumerated()), id: \.offset) { _, w in
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(short(w.from)) → \(short(w.to))").font(.callout.monospaced())
                                if let s = w.says ?? w.when { Text(s).font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                    }
                }
                Section { Label("Change it in the recipe's workbench on the Mac (Factory › Build).", systemImage: "desktopcomputer").font(.caption).foregroundStyle(.secondary) }
            }
            .navigationTitle(b.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { selected = nil } } }
        }
    }

    private func short(_ id: String) -> String { id.split(separator: "/").last.map(String.init) ?? id }

    // The Pencil drawing, kept on this iPad per project and recipe.
    private var drawingFile: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("workbench-ink")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("\(page?.project ?? "project")-\(recipeId).drawing")
    }
    private func saveDrawing() { try? canvas.drawing.dataRepresentation().write(to: drawingFile) }
    private func loadDrawing() { canvas.drawing = (try? Data(contentsOf: drawingFile)).flatMap { try? PKDrawing(data: $0) } ?? PKDrawing() }

    private func load() async {
        guard let c = model.client else { return }
        do { page = try await c.workbench(project: useCase.nilIfEmpty); error = nil; loadDrawing() } catch { self.error = parityError(error) }
    }
}

/// PencilKit over the map: the Pencil draws, a finger still pans the map when drawing is off.
private struct PencilLayer: UIViewRepresentable {
    let canvas: PKCanvasView
    let active: Bool
    let changed: () -> Void
    func makeUIView(context: Context) -> PKCanvasView {
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.drawingPolicy = .anyInput
        canvas.tool = PKInkingTool(.pen, color: .systemOrange, width: 3)
        canvas.isScrollEnabled = false
        canvas.delegate = context.coordinator
        return canvas
    }
    func updateUIView(_ v: PKCanvasView, context: Context) { v.isUserInteractionEnabled = active }
    func makeCoordinator() -> Coordinator { Coordinator(changed) }
    final class Coordinator: NSObject, PKCanvasViewDelegate {
        let changed: () -> Void
        init(_ c: @escaping () -> Void) { changed = c }
        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) { changed() }
    }
}
