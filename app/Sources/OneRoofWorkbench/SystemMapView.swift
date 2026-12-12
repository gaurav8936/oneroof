import SwiftUI
import OneRoofCore

// LAB-2629 · V2 F7 · The system map's shell (screen 07-1): header (project, EMULATOR, mocks and plugged-in count; All
// mocks | Mixed, Show case tokens, Data boundary, Collapse all), the shared canvas (structure locked), the endpoint
// inspector (Mock / Real / Command, recordings, on_missing, fixtures, the data-class zone and the file it is written
// to, open the owning workbench), the run bar, and the owning recipe's workbench in a split beside the map after a
// double-click.

public struct SystemMapView: View {
    @Bindable var model: SystemMapModel
    let theme: ThemeName
    var snapshot = false
    /// LAB-3129 · Right inspector starts collapsed on live canvases so the system map gets full width; opens on toggle or selection.
    @State private var inspectorOpen = false

    public init(model: SystemMapModel, theme: ThemeName = .daylight) { self.model = model; self.theme = theme }
    init(model: SystemMapModel, theme: ThemeName, snapshot: Bool) { self.model = model; self.theme = theme; self.snapshot = snapshot }

    public var body: some View {
        let t = theme.tokens
        let showInspector = snapshot || inspectorOpen
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    SystemMapHeader(model: model, interactive: !snapshot, inspectorOpen: $inspectorOpen)
                        .zIndex(2)
                    Divider()
                    InFlightHeader(model: model.workbench)
                    Group {
                        if snapshot { WorkbenchCanvas(model: model.workbench, interactive: false) } else { CanvasHost(model: model.workbench, id: "system.map") }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if model.workbench.showsCapabilities {
                            CapabilityLegendView(model: model.workbench, interactive: !snapshot)
                        }
                    }
                    helpLine(t)
                }
                .frame(minWidth: 320, maxWidth: .infinity)
                .clipped()
                if let s = model.split {
                    Divider()
                    VStack(spacing: 0) {
                        HStack {
                            Text("OPEN BESIDE THE MAP · \((model.splitRecipe ?? "").uppercased())").wbFont(10.5, .bold).foregroundStyle(t.text2.color)
                            Spacer()
                            Button("Close") { model.closeSplit() }.buttonStyle(.plain).wbFont(12, .medium).foregroundStyle(t.accentText.color)
                                .accessibilityIdentifier("systemmap.closeSplit")
                        }
                        .padding(.horizontal, 12).frame(height: 30).background(t.canvas.color)
                        Divider()
                        WorkbenchView(model: s, theme: theme, snapshot: snapshot)
                    }
                    .frame(width: 880)
                    .clipped()
                } else if showInspector {
                    Divider()
                    VStack(spacing: 0) {
                        InspectorCollapseBar(title: "ENDPOINT", interactive: !snapshot) { inspectorOpen = false }
                        Group {
                            if let f = model.workbench.inFlight, !f.waiting.isEmpty, model.workbench.selection == .none {
                                InFlightInspector(model: model.workbench, inFlight: f, scrolls: !snapshot)
                            } else {
                                SystemMapInspector(model: model, scrolls: !snapshot)
                            }
                        }
                    }
                    .resizableColumn(.buildInspector, edge: .leading)
                }
            }
            runBar(t)
        }
        .onChange(of: model.workbench.selection) { _, sel in
            if !snapshot && sel != .none { inspectorOpen = true }
        }
        .background { if !snapshot { WorkbenchShortcuts(model: model.workbench) } }
        .background(t.window.color)
        .environment(\.wbTheme, t)
        .environment(\.colorScheme, t.isDark ? .dark : .light)
    }

    private func helpLine(_ t: ThemeTokens) -> some View {
        HStack {
            Text(model.message ?? model.workbench.message ?? "Each recipe collapses to a frame; double-click to open it in its workbench. Tokens are cases running now. Every model block shows whether it is a mock with recordings or a plugged-in model.")
                .wbFont(12).foregroundStyle((model.message != nil || model.workbench.message != nil ? t.needsText : t.text2).color).lineLimit(2)
                .accessibilityIdentifier("systemmap.message")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).frame(height: 34)
        .background(t.canvas.color)
    }

    private func runBar(_ t: ThemeTokens) -> some View {
        HStack(spacing: 14) {
            Text(model.engine == nil ? "No emulator" : "● Emulator running").wbFont(12.5, .semibold).foregroundStyle(t.runBarInk.color)
            Text(model.runLine).wbFont(12).foregroundStyle(t.runBarInk.color.opacity(0.85)).accessibilityIdentifier("systemmap.runline")
            Spacer()
            if let f = model.workbench.inFlight, let c = f.waiting.first, let a = c.answers.first {
                Button { f.answer(c, a) } label: {
                    Text("\(InFlightOverlayModel.buttonTitle(a)) \(c.label)").wbFont(12.5, .semibold).foregroundStyle(t.text.color)
                        .padding(.horizontal, 10).padding(.vertical, 5).background(t.canvas.color, in: RoundedRectangle(cornerRadius: 7))
                }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16).frame(height: 44)
        .background((model.flowsOut > 0 ? t.runBarProblems : t.runBarRunning).color)
    }
}

struct SystemMapHeader: View {
    @Bindable var model: SystemMapModel
    var interactive = true
    var inspectorOpen: Binding<Bool>? = nil
    @Environment(\.wbTheme) private var t

    var body: some View {
        HStack(spacing: 10) {
            Text(model.map.projectName).wbFont(15, .semibold).foregroundStyle(t.text.color).lineLimit(1)
            Text("EMULATOR").wbFont(10, .bold).foregroundStyle(t.diffAddText.color)
                .padding(.horizontal, 6).padding(.vertical, 2).background(t.diffAddFill.color, in: RoundedRectangle(cornerRadius: 4))
            Text(model.workbench.version).wbFont(12).foregroundStyle(t.text2.color).lineLimit(1)
            Spacer(minLength: 8)
            segment(["All mocks", "Mixed"], selected: model.isAllMocks ? 0 : 1) { i in if i == 0 { model.allMocks() } }
            toggle("Tokens", on: model.showsTokens) { model.setShowsTokens(!model.showsTokens) }
            toggle("Boundary", on: model.showsBoundary) { model.setShowsBoundary(!model.showsBoundary) }
            toggle(model.collapsed.isEmpty ? "Collapse all" : "Expand all", on: false) {
                if model.collapsed.isEmpty { model.collapseAll() } else { model.expandAll() }
            }
            ZoomControls(model: model.workbench, id: "system.map", style: .toolbar, interactive: interactive, showPercent: true, keyboardShortcuts: true)
            CapabilityToggle(model: model.workbench, interactive: interactive)
            if let inspectorOpen {
                InspectorToggleButton(isOpen: inspectorOpen, interactive: interactive)
            }
        }
        .padding(.horizontal, 16).frame(height: 46)
        .background(t.canvas.color)
    }

    private func segment(_ items: [String], selected: Int, _ action: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, s in
                Button { action(i) } label: {
                    Text(s).wbFont(12, .semibold).foregroundStyle((i == selected ? t.canvas : t.text).color)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(i == selected ? t.text.color : .clear, in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(i == selected ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(2)
        .background(t.control.color, in: RoundedRectangle(cornerRadius: 7))
    }

    private func toggle(_ s: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(s).wbFont(12.5, .medium).foregroundStyle((on ? t.canvas : t.text).color)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background((on ? t.text : t.control).color, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(t.separator.color, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(s)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

/// The endpoint inspector (§ 11.8): the selected block's settings, written to the file that owns them.
struct SystemMapInspector: View {
    @Bindable var model: SystemMapModel
    var scrolls = true
    @Environment(\.wbTheme) private var t
    @State private var path = ""
    @State private var command = ""

    var body: some View {
        Scrolling(enabled: scrolls) {
            VStack(alignment: .leading, spacing: 12) {
                switch model.workbench.selection {
                case .block(let id): if let b = model.workbench.graph.block(id) { block(b) }
                case .frame(let id): if let f = model.workbench.graph.frame(id) { frame(f) }
                case .wire(let id): if let w = model.workbench.graph.wire(id) { wire(w) }
                default:
                    header("SYSTEM MAP")
                    Text("\(model.map.recipes.count) recipes · \(model.workbench.graph.blocks.count) blocks").wbFont(17, .semibold).foregroundStyle(t.text.color)
                    Text("Click a block for its endpoint: mock, real or command, and its data-class zone. Double-click opens the recipe that owns it. The structure is read-only here.")
                        .wbFont(12.5).foregroundStyle(t.text2.color)
                    if !model.workbench.boundaryFlows.isEmpty {
                        Text("FLOWS OUT OF A RESTRICTED ZONE").wbFont(10.5, .bold).foregroundStyle(t.needsText.color).padding(.top, 4)
                        ForEach(model.workbench.boundaryFlows) { f in
                            Text("\(f.from) → \(f.to) · \(f.chip)").wbFont(11.5, mono: true).foregroundStyle(t.text.color)
                        }
                    }
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(t.surface.color)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Endpoint")
    }

    private func header(_ s: String) -> some View {
        HStack {
            Text(s).wbFont(11, .bold).foregroundStyle(t.text2.color)
            Spacer()
            if model.engine != nil {
                Text("EMULATOR DATA").wbFont(10, .bold).foregroundStyle(t.mockInk.color)
                    .padding(.horizontal, 6).padding(.vertical, 2).background(t.mockFill.color, in: RoundedRectangle(cornerRadius: 4))
            }
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(k).wbFont(12.5).foregroundStyle(t.text2.color)
            Spacer(minLength: 12)
            Text(v).wbFont(12, mono: true).foregroundStyle(t.text.color).multilineTextAlignment(.trailing).lineLimit(2)
        }
    }

    @ViewBuilder private func block(_ b: Block) -> some View {
        header("ENDPOINT")
        Text(b.label).wbFont(20, .semibold).foregroundStyle(t.text.color)
        if let r = SystemMap.split(b.id).recipe { row("Recipe", r) }
        if let choice = model.choice(for: b) {
            HStack(spacing: 0) {
                ForEach(SystemMapModel.SlotChoice.allCases, id: \.self) { c in
                    Button {
                        switch c {
                        case .mock: model.setSlot(b.id, .mock)
                        case .real: model.setSlot(b.id, .real, path: path)
                        case .command: model.setSlot(b.id, .command, command: command.split(separator: " ").map(String.init))
                        }
                    } label: {
                        Text(c.rawValue).wbFont(12.5, .semibold).foregroundStyle((c == choice ? t.canvas : t.text).color)
                            .padding(.horizontal, 12).padding(.vertical, 5)
                            .background(c == choice ? t.text.color : .clear, in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("systemmap.slot.\(c.rawValue.lowercased())")
                    .accessibilityAddTraits(c == choice ? [.isButton, .isSelected] : .isButton)
                }
            }
            .padding(2).background(t.control.color, in: RoundedRectangle(cornerRadius: 7))
            if scrolls {
                TextField("Real: a local model file (.onnx, .gguf)", text: $path).textFieldStyle(.roundedBorder).wbFont(12)
                TextField("Command: an executable and its arguments", text: $command).textFieldStyle(.roundedBorder).wbFont(12)
            }
            if let k = model.slotKey(b) { row("Slot", k) }
            row("Mode", model.modes[model.slotKey(b) ?? ""] ?? "mock")
            if let e = model.endpoint(for: b) {
                row("Recordings", "\(Int(e["recordings"]?.double ?? 0)) · keyed by content hash")
                if let c = e["covered"]?.double, let n = e["inputs"]?.double { row("Covered", "\(Int(c)) of \(Int(n)) inputs") }
                row("On missing", e["on_missing"]?.string ?? "—")
            }
            if let n = model.fixtures(for: b) { row("Conformance", "\(n) fixtures") }
            VStack(alignment: .leading, spacing: 4) {
                Text("PLUG IN THE REAL MODEL").wbFont(10.5, .bold).foregroundStyle(t.text2.color)
                Text("Point Real at a local model file, or Command at an executable (one JSON request on stdin, one JSON answer on stdout). Hosted models stay off for restricted and confidential roles.")
                    .wbFont(12).foregroundStyle(t.text.color)
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(t.control.color, in: RoundedRectangle(cornerRadius: 8))
        } else {
            row("Plays it", b.kind == .person ? "a person" : b.kind == .gate ? "a person at a gate" : "real code")
            if let a = b.typeRef?.agent { row("Agent", a) }
        }
        zonePicker(b.id)
        if SystemMap.split(b.id).recipe != nil {
            Button("Open in its workbench (double-click)") { model.open(b.id) }
                .buttonStyle(.plain).wbFont(12.5, .semibold).foregroundStyle(t.accentText.color)
                .accessibilityIdentifier("systemmap.open")
        }
        if let f = model.workbench.inFlight {
            ForEach(f.cases(at: b.id)) { c in
                Text("\(c.token) · \(c.state)\(c.note.map { " · \($0)" } ?? "")").wbFont(12).foregroundStyle(t.text.color)
            }
        }
    }

    @ViewBuilder private func zonePicker(_ id: BlockID) -> some View {
        let current = model.zoneClass(id)
        Text("DATA-CLASS ZONE").wbFont(10.5, .bold).foregroundStyle(t.text2.color).padding(.top, 4)
        RehearseFlow(spacing: 4) {
            ForEach([nil] + DataClass.allCases.map { Optional($0) }, id: \.self) { (c: DataClass?) in
                let on = current == c
                Button { model.setZone(id, c) } label: {
                    Text(c?.rawValue ?? "none").wbFont(11, .semibold).lineLimit(1).fixedSize()
                        .foregroundStyle((on ? t.canvas : t.zone(c).ink).color)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(on ? t.zone(c).edge.color : t.zone(c).fill.color, in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(t.zone(c).edge.color, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("systemmap.zone.\(c?.rawValue ?? "none")")
            }
        }
        if let f = model.zoneFile(id) { row("Written to", f) }
        let out = model.workbench.boundaryFlows.filter { $0.from == id }
        if !out.isEmpty { Text("\(out.count) flow\(out.count == 1 ? "" : "s") leave this block's zone.").wbFont(12, .semibold).foregroundStyle(t.needsText.color) }
    }

    @ViewBuilder private func frame(_ f: GraphFrame) -> some View {
        header(f.kind == .zone ? "ZONE" : "RECIPE")
        Text(f.kind == .zone ? (f.dataClass?.rawValue ?? "zone") : (f.pattern ?? f.id)).wbFont(18, .semibold).foregroundStyle(t.text.color)
        row("Holds", "\(f.members.count) blocks")
        if let r = f.properties["recipe"]?.string {
            Button(model.collapsed.contains(r) ? "Expand" : "Collapse to one block") { model.toggleCollapsed(r) }
                .buttonStyle(.plain).wbFont(12.5, .semibold).foregroundStyle(t.accentText.color)
            Button("Open in its workbench") { model.open(SystemMap.collapsedId(r)) }
                .buttonStyle(.plain).wbFont(12.5, .semibold).foregroundStyle(t.accentText.color)
        }
        if f.properties["derived"]?.bool == true { Text("From the recipe's data_class: change it in the recipe file.").wbFont(12).foregroundStyle(t.text2.color) }
    }

    @ViewBuilder private func wire(_ w: GraphWire) -> some View {
        header("FLOW")
        Text("\(w.from.block) → \(w.to.block)").wbFont(12, mono: true).foregroundStyle(t.text.color)
        row("When", w.when?.chip ?? "always")
        if let f = model.workbench.boundaryFlows.first(where: { $0.wire == w.id }) {
            Text("Data leaves the \(f.fromClass.rawValue) zone here (\(f.chip)).").wbFont(12.5, .semibold).foregroundStyle(t.needsText.color)
        }
    }
}
