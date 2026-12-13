import SwiftUI
import OneRoofCore

// LAB-2526 · V2 F8 · New system (design reference V2 § 11.1, screen 00-4, D43). Left: six questions. Right: the first
// graph, redrawn as you type, labelled with the archetype it chose, with cards under it that say why each block is
// there; missing answers show as ghost blocks. Click a block to read "why this block". Create project and Start from
// Acme 2015 instead are the host's (the app's New system window); the drawing and the plan are `NewSystemPlan`.

public enum NewSystemTab: String, CaseIterable, Sendable {
    case start, shape, agents, recipes
    public var title: String {
        switch self {
        case .start: return "Start a use case"
        case .shape: return "Shape language"
        case .agents: return "Agent types"
        case .recipes: return "Recipe types"
        }
    }
    /// The shape-language sheet lives in the workbench preview; here it is greyed.
    public var available: Bool { self != .shape }
}

@MainActor
public final class NewSystemModel: ObservableObject {
    @Published public var answers: SixAnswers { didSet { plan = NewSystemPlan(answers); if let s = selected, plan.block(s) == nil { selected = nil }; if createdProject == nil { rehearsal = nil } } }
    @Published public private(set) var plan: NewSystemPlan
    @Published public var selected: String?
    @Published public var tab: NewSystemTab = .start
    @Published public var mode: PlaceMode = .build
    /// A line under the buttons: why Create project failed, or where the project went.
    @Published public var message: String?
    /// The host's Create project (writes the folder) and Start from Acme 2015 instead.
    public var create: (SixAnswers) -> Void = { _ in }
    public var startFromReference: () -> Void = {}
    /// LAB-2737: the reference to draft from (the host's) and the project Create project wrote, for Rehearse.
    public var referencePath: String?
    @Published public var createdProject: String?
    /// The last in-window rehearsal: one stand-in sample through the drafted system on the emulator.
    @Published public private(set) var rehearsal: Rehearsal?
    /// Where it ran (a scratch folder before Create project).
    @Published public private(set) var rehearsedIn: String?

    /// Rehearse: the answers as they stand, on the emulator with the archetype's stand-ins (a scratch copy until the
    /// project is created; the created project after). Nothing is saved; nothing hosted is called.
    public func rehearse() {
        guard let ref = referencePath else { message = "This build has no reference to rehearse from."; return }
        guard canCreate else { message = plan.problems.joined(separator: "; "); return }
        do {
            let r = try NewSystem.rehearse(answers, reference: ref, project: createdProject)
            rehearsal = r.rehearsal; rehearsedIn = r.project
            message = "Rehearsed \(r.rehearsal.chip) on \(r.rehearsal.recipe): \(r.rehearsal.steps.count) steps, " + (r.rehearsal.matches ? "matches its draft" : "does not match: \(r.rehearsal.actualOutcome)")
                + (createdProject == nil ? " (a scratch copy; Create project keeps it)" : "")
        } catch {
            rehearsal = nil
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
        }
    }

    public init(answers: SixAnswers = SixAnswers()) {
        self.answers = answers
        plan = NewSystemPlan(answers)
    }

    public func select(_ id: String) { selected = selected == id ? nil : id }
    public var selectedBlock: NewSystemBlock? { selected.flatMap(plan.block) }
    public var canCreate: Bool { plan.problems.isEmpty }

    public func binding(_ n: Int) -> Binding<String> {
        Binding(get: { self.answers.answer(n) }, set: { self.answers.set(n, $0) })
    }
}

/// The New system page: the place header, the six questions and the first draft.
public struct NewSystemPage: View {
    @ObservedObject var model: NewSystemModel
    var interactive: Bool
    /// The header's right side (DESIGNING / RUNNING ON in the app).
    var trailing: AnyView
    @Environment(\.wbTheme) private var t

    public init(model: NewSystemModel, interactive: Bool = true, trailing: AnyView = AnyView(EmptyView())) {
        self.model = model; self.interactive = interactive; self.trailing = trailing
    }

    public var body: some View {
        VStack(spacing: 0) {
            PlaceBuildHeader(place: "New Use Case", mode: $model.mode, tabs: NewSystemTab.allCases.map { ($0.rawValue, $0.title, $0.available) },
                             tab: Binding(get: { model.tab.rawValue }, set: { model.tab = NewSystemTab(rawValue: $0) ?? .start }),
                             interactive: interactive) { trailing }
            switch model.tab {
            case .agents: AgentTypesGallery(project: nil, interactive: interactive)
            case .recipes: RecipeTypesGallery(interactive: interactive)
            default:
                HStack(spacing: 0) {
                    NewSystemQuestions(model: model, interactive: interactive)
                        .frame(width: 460)
                        .background(t.window.color)
                    Rectangle().fill(t.separator.color).frame(width: 1)
                    NewSystemDraft(model: model, interactive: interactive)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(t.canvas.color)
                }
            }
        }
        .background(t.window.color)
    }
}

/// Left: the six questions (§ 11.1).
struct NewSystemQuestions: View {
    @ObservedObject var model: NewSystemModel
    var interactive: Bool
    @Environment(\.wbTheme) private var t

    var body: some View {
        Scrolling(enabled: interactive) {
            VStack(alignment: .leading, spacing: 12) {
                Text("NEW USE CASE · STEP 1 OF 2").wbFont(11, .bold).kerning(0.6).foregroundStyle(t.text2.color)
                Text("Answer six questions. The studio draws a first use case you then edit with blocks.")
                    .wbFont(24, .bold).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
                Text("Plain answers are enough. Each one adds or changes blocks on the right as you type; nothing is saved until you create the use case.")
                    .wbFont(13).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    field("Name of the use case", text: Binding(get: { model.answers.name }, set: { model.answers.name = $0 }), value: model.answers.name, placeholder: "e.g. Rule desk")
                    field("Customer", text: Binding(get: { model.answers.customer }, set: { model.answers.customer = $0 }), value: model.answers.customer, placeholder: "optional")
                }
                ForEach(NewSystemQuestion.all) { q in question(q) }
                HStack(spacing: 10) {
                    BuildButton("Create use case", primary: true, enabled: model.canCreate) { model.create(model.answers) }
                        .accessibilityIdentifier("newsystem.create")
                    BuildButton("Start from Acme 2015 instead") { model.startFromReference() }
                        .accessibilityIdentifier("newsystem.reference")
                }
                .padding(.top, 4)
                // LAB-2737: Rehearse in the window: one stand-in sample through the drafted system on the emulator.
                HStack(spacing: 10) {
                    BuildButton("Rehearse a sample", enabled: model.canCreate) { model.rehearse() }
                        .accessibilityIdentifier("newsystem.rehearse")
                    Text(model.createdProject == nil ? "on a scratch copy · stand-ins only" : "on the created project").wbFont(11.5).foregroundStyle(t.text3.color)
                }
                ForEach(model.plan.problems, id: \.self) { Text("✕ " + $0).wbFont(12).foregroundStyle(t.needsText.color) }
                if let m = model.message { Text(m).wbFont(12).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true) }
            }
            .padding(.horizontal, 24).padding(.vertical, 20)
        }
    }

    @ViewBuilder private func field(_ label: String, text: Binding<String>, value: String, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).wbFont(11.5, .semibold).foregroundStyle(t.text2.color)
            box(text: text, value: value, placeholder: placeholder, focused: false)
        }
    }

    @ViewBuilder private func question(_ q: NewSystemQuestion) -> some View {
        let empty = !model.answers.answered(q.n)
        let highlight = empty && model.plan.missing.first == q.n && model.answers.answered(1)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Text("\(q.n) ·").wbFont(12.5).foregroundStyle(t.text2.color)
                Text(q.prompt).wbFont(12.5, .semibold).foregroundStyle(t.text.color)
            }
            box(text: model.binding(q.n), value: model.answers.answer(q.n), placeholder: q.placeholder, focused: highlight)
        }
        .padding(14)
        .background(t.window.color, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke((highlight ? t.accent : t.separator).color, lineWidth: highlight ? 1.5 : 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Question \(q.n): \(q.prompt)")
    }

    /// A text box; snapshots draw it as text (ImageRenderer cannot draw a text field).
    @ViewBuilder private func box(text: Binding<String>, value: String, placeholder: String, focused: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7)
        Group {
            if interactive {
                TextField(placeholder, text: text).textFieldStyle(.plain).wbFont(13).foregroundStyle(t.text.color)
            } else {
                Text(value.isEmpty ? placeholder : value).wbFont(13).foregroundStyle((value.isEmpty ? t.text3 : t.text).color).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 9).padding(.vertical, 7)
        .background(t.window.color, in: shape)
        .overlay(shape.stroke((focused ? t.accent : t.separatorStrong).color, lineWidth: 1))
    }
}

/// Right: the first draft, its archetype, the graph and the reason cards.
struct NewSystemDraft: View {
    @ObservedObject var model: NewSystemModel
    var interactive: Bool
    @Environment(\.wbTheme) private var t
    @State private var zoom = ChartZoomState()

    static let block = CGSize(width: 136, height: 58)
    static let cell = CGSize(width: 168, height: 104)
    static let origin = CGPoint(x: 24, y: 30)

    static func rect(_ b: NewSystemBlock) -> CGRect {
        CGRect(x: origin.x + b.col * cell.width, y: origin.y + b.row * cell.height, width: block.width, height: block.height)
    }

    static func size(_ p: NewSystemPlan) -> CGSize {
        let maxX = p.blocks.map { rect($0).maxX }.max() ?? 0, maxY = p.blocks.map { rect($0).maxY }.max() ?? 0
        return CGSize(width: maxX + origin.x + 16, height: maxY + origin.y)
    }

    var body: some View {
        let p = model.plan
        Scrolling(enabled: interactive) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Text("First draft").wbFont(15, .semibold).foregroundStyle(t.text.color)
                    Text(p.archetypeLine + (p.archetypeGuessed ? " · GUESSED" : "")).wbFont(10.5, .bold).kerning(0.4).foregroundStyle(t.accentText.color)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(t.accent.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                        .accessibilityIdentifier("newsystem.archetype")
                    Spacer()
                    ZoomControls(model: zoom, id: "newsystem.graph", style: .toolbar, interactive: interactive, showPercent: true, showActualSize: true)
                    Text("EXAMPLE DATA").wbFont(10.5, .bold).kerning(0.4).foregroundStyle(t.mockInk.color)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(t.mockInk.color.opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
                        .help("The first draft runs on the archetype's stand-in samples and recordings until you add your own.")
                }
                let size = Self.size(p)
                ZoomableContainer(id: "newsystem.graph", state: zoom, contentSize: size, interactive: interactive, showControls: false, initialFit: true) {
                    ZStack(alignment: .topLeading) {
                        NewSystemWires(plan: p, selected: model.selected).frame(width: size.width, height: size.height)
                        BoardCanvas(blocks: p.blocks.map { b in
                            BoardBlock(id: b.id, kind: b.kind, label: b.label, sub: b.sub, rect: Self.rect(b),
                                       state: model.selected == b.id ? .selected : .normal, ghost: b.ghost, tag: b.tag,
                                       dark: b.kind == .write && !b.ghost)
                        }, wires: [], size: size, interactive: interactive, tap: { model.select($0) })
                    }
                    .frame(width: size.width, height: size.height, alignment: .topLeading)
                }
                if let b = model.selectedBlock { why(b) }
                if let r = model.rehearsal { rehearsed(r) }
                cards(p)
            }
            .padding(.horizontal, 24).padding(.vertical, 20)
        }
    }

    @ViewBuilder private func why(_ b: NewSystemBlock) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("WHY THIS BLOCK · \(b.label.uppercased())").wbFont(11, .bold).kerning(0.5).foregroundStyle(t.text2.color)
                if let ty = b.agentType, let name = AgentType.all.first(where: { $0.id == ty })?.name {
                    Text("agent type \(name)" + (b.agent.map { " · agents/\($0).yaml" } ?? "")).wbFont(11, mono: true).foregroundStyle(t.text3.color)
                }
            }
            Text(b.why).wbFont(13).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14).frame(maxWidth: 860, alignment: .leading)
        .background(t.window.color, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.accent.color, lineWidth: 1.2))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("newsystem.why")
    }

    /// LAB-2737: the in-window rehearsal: the sample, every step with its mode, and expected against actual.
    @ViewBuilder private func rehearsed(_ r: Rehearsal) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("REHEARSED · \(r.chip.uppercased()) ON \(r.recipe.uppercased())").wbFont(11, .bold).kerning(0.5).foregroundStyle(t.text2.color)
                Text(r.matches ? "✓ matches" : "✕ does not match").wbFont(12, .semibold).foregroundStyle((r.matches ? t.diffAddText : t.needsText).color)
                Spacer()
                Text("\(r.summary.steps) steps · \(r.summary.mocks) mocks · " + (r.summary.hostedCalls == 0 ? "nothing hosted" : "\(r.summary.hostedCalls) hosted"))
                    .wbFont(11.5).foregroundStyle(t.text2.color)
            }
            FlowLayout(spacing: 6) {
                ForEach(r.steps, id: \.n) { s in
                    Text("\(s.n) \(s.name)" + (s.result.map { " · \($0)" } ?? "")).wbFont(11, mono: true)
                        .foregroundStyle((s.diverges ? t.needsText : t.text).color)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background((s.tag == "mock" ? t.mockFill : t.control).color, in: RoundedRectangle(cornerRadius: 6))
                }
            }
            Text("Expected: \(r.expected.outcome) · actual: \(r.actualOutcome)").wbFont(12).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14).frame(maxWidth: 860, alignment: .leading)
        .background(t.window.color, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke((r.matches ? t.diffAddText : t.needsText).color.opacity(0.6), lineWidth: 1.2))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("newsystem.rehearsal")
    }

    @ViewBuilder private func cards(_ p: NewSystemPlan) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 250, maximum: 290), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
            ForEach(p.cards) { c in
                VStack(alignment: .leading, spacing: 7) {
                    Text(c.title).wbFont(11, .bold).kerning(c.missing ? 0 : 0.5).foregroundStyle((c.missing ? t.needsText : t.text2).color)
                    Text(c.text).wbFont(12.5).foregroundStyle((c.missing ? t.needsText : t.text).color).fixedSize(horizontal: false, vertical: true)
                }
                .padding(14).frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
                .background((c.missing ? t.needsText.color.opacity(0.1) : t.window.color), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke((c.missing ? t.needsText.color.opacity(0.25) : t.separator.color), lineWidth: 1))
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: 880, alignment: .leading)
    }
}

/// The first draft's wires: across a row left to right, between rows top to bottom (BoardCanvas draws only
/// left-to-right wires; the draft has drops).
struct NewSystemWires: View {
    let plan: NewSystemPlan
    let selected: String?
    @Environment(\.wbTheme) private var t

    var body: some View {
        Canvas { ctx, _ in
            for w in plan.wires {
                guard let a = plan.block(w.from), let b = plan.block(w.to) else { continue }
                let ra = NewSystemDraft.rect(a), rb = NewSystemDraft.rect(b)
                var p = Path()
                let from: CGPoint, to: CGPoint, down: Bool
                if b.row == a.row {
                    from = CGPoint(x: ra.maxX, y: ra.midY); to = CGPoint(x: rb.minX, y: rb.midY); down = false
                    let dx = max(24, abs(to.x - from.x) * 0.5)
                    p.move(to: from); p.addCurve(to: to, control1: CGPoint(x: from.x + dx, y: from.y), control2: CGPoint(x: to.x - dx, y: to.y))
                } else {
                    from = CGPoint(x: ra.midX, y: ra.maxY); to = CGPoint(x: rb.midX, y: rb.minY); down = true
                    let dy = max(20, abs(to.y - from.y) * 0.5)
                    p.move(to: from); p.addCurve(to: to, control1: CGPoint(x: from.x, y: from.y + dy), control2: CGPoint(x: to.x, y: to.y - dy))
                }
                let lit = selected != nil && (w.from == selected || w.to == selected)
                let c = (lit ? t.wireLive : w.ghost ? t.wireGhost : t.wireForward).color
                ctx.stroke(p, with: .color(c), style: StrokeStyle(lineWidth: lit ? 2.2 : 1.6, dash: w.ghost ? [5, 4] : []))
                var head = Path()
                if down {
                    head.move(to: to); head.addLine(to: CGPoint(x: to.x - 5, y: to.y - 9)); head.addLine(to: CGPoint(x: to.x + 5, y: to.y - 9))
                } else {
                    head.move(to: to); head.addLine(to: CGPoint(x: to.x - 9, y: to.y - 5)); head.addLine(to: CGPoint(x: to.x - 9, y: to.y + 5))
                }
                head.closeSubpath()
                ctx.fill(head, with: .color(c))
                for pt in [from, to] {
                    let r = CGRect(x: pt.x - 4.5, y: pt.y - 4.5, width: 9, height: 9)
                    ctx.fill(Path(ellipseIn: r), with: .color(t.portFill.color))
                    ctx.stroke(Path(ellipseIn: r), with: .color(t.portEdge.color), lineWidth: 1)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
