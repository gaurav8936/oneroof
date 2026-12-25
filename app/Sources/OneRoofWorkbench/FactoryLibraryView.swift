import SwiftUI
import AppKit
import OneRoofCore

// LAB-2607 · LAB-2610 · LAB-2521 · V2 F3 · The Factory's Build mode around the Designer (design reference V2 § 4.2,
// § 10, § 11.3; screens 02-1 and 00-3): the header with Check | Build (⌘1 / ⌘2) and the Build tabs, the Library (every
// recipe as a card with its graph drawn small, system crews and builder crews in separate rows, filters, a shared-parts
// strip and pattern counts, "uses" on each card) and the gallery of the eight recipe types with their cost-mix bars.
// Pure views over OneRoofCore; the app hands in the project and the actions.

/// Check (the V1 page) or Build (the workbench), per place (§ 4.2).
/// ONR-89: Run (QA runs its plans as new sessions and shows the results); a place opts in through `ModeSwitch(modes:)`.
public enum PlaceMode: String, CaseIterable, Sendable {
    case check, build, run
    public var title: String { rawValue.capitalized }
}

/// The Factory's Build tabs (§ 4.2: Library · Designer · Rehearse · In flight). Rehearse is F4's overlay on the open
/// recipe; In flight is F7's (§ 12.2): the recipe's live cases on the same canvas.
public enum FactoryBuildTab: String, CaseIterable, Sendable {
    case library, designer, rehearse, inFlight
    /// V2 F9 batch 1 (LAB-2649): a finished run's path replayed from its run record.
    case replay
    public var title: String {
        switch self {
        case .library: return "Library"
        case .designer: return "Designer"
        case .rehearse: return "Rehearse"
        case .inFlight: return "In flight"
        case .replay: return "Run replay"
        }
    }
    public var available: Bool { true }
}

/// The place header in Build mode (screen 02-1): place name, Check | Build, the shortcut hints, then the tabs and,
/// on the right, whatever the app puts there (Designing, Running on).
public struct FactoryBuildHeader<Trailing: View>: View {
    @Binding var mode: PlaceMode
    @Binding var tab: FactoryBuildTab
    var interactive: Bool
    let trailing: Trailing
    @Environment(\.wbTheme) private var t

    public init(mode: Binding<PlaceMode>, tab: Binding<FactoryBuildTab>, interactive: Bool = true, @ViewBuilder trailing: () -> Trailing) {
        _mode = mode; _tab = tab; self.interactive = interactive; self.trailing = trailing()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Text("Factory").wbFont(17, .semibold).foregroundStyle(t.text.color)
                ModeSwitch(mode: $mode, interactive: interactive)
                Spacer()
                Text("⌘K add a block · ⌘Z undo · ⌘R rehearse · ⌘S save · ⌘1 Check · ⌘2 Build").wbFont(11.5).foregroundStyle(t.text3.color)
            }
            HStack(spacing: 22) {
                ForEach(FactoryBuildTab.allCases, id: \.self) { tb in tabButton(tb) }
                Spacer()
                trailing
            }
        }
        .padding(.horizontal, 24).padding(.top, 12)
        .background(t.window.color)
        .overlay(alignment: .bottom) { Rectangle().fill(t.separator.color).frame(height: 1) }
    }

    @ViewBuilder private func tabButton(_ tb: FactoryBuildTab) -> some View {
        let on = tab == tb
        let label = VStack(spacing: 6) {
            Text(tb.title).wbFont(13, on ? .semibold : .regular)
                .foregroundStyle((tb.available ? (on ? t.text : t.text2) : t.text3).color)
            Rectangle().fill(on ? t.text.color : .clear).frame(height: 2)
        }
        .fixedSize()
        if interactive {
            Button { if tb.available { tab = tb } } label: { label }
                .buttonStyle(.plain)
                .disabled(!tb.available)
                .help(tb == .rehearse ? "Rehearse the open recipe on the emulator (⌘R)" : tb.available ? tb.title : "In flight (cases on the canvas, § 12.2) is not built yet.")
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("factory.tab.\(tb.rawValue)")
        } else { label }
    }
}

/// Check | Build (§ 4.2), a two-part switch.
public struct ModeSwitch: View {
    @Binding var mode: PlaceMode
    var interactive = true
    /// The modes this place has (ONR-89: QA adds Run; the others keep Check | Build).
    var modes: [PlaceMode] = [.check, .build]
    @Environment(\.wbTheme) private var t

    public init(mode: Binding<PlaceMode>, interactive: Bool = true, modes: [PlaceMode] = [.check, .build]) {
        _mode = mode; self.interactive = interactive; self.modes = modes
    }

    public var body: some View {
        HStack(spacing: 0) {
            ForEach(modes, id: \.self) { m in
                let on = mode == m
                let label = Text(m.title).wbFont(12.5, .semibold)
                    .foregroundStyle((on ? t.window : t.text).color)
                    .padding(.horizontal, 14).padding(.vertical, 5)
                    .background((on ? t.text : t.window.opacity(0)).color, in: RoundedRectangle(cornerRadius: 6))
                if interactive {
                    Button { mode = m } label: { label }.buttonStyle(.plain)
                        .accessibilityLabel("\(m.title), command \((modes.firstIndex(of: m) ?? 0) + 1)")
                        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                        .accessibilityIdentifier("place.mode.\(m.rawValue)")
                } else { label }
            }
        }
        .padding(2)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(t.separatorStrong.color, lineWidth: 1))
    }
}

// MARK: - The Library (§ 11.3, screen 02-1)

/// The Library's data: the project's recipes and the builder crews, each with a thumbnail model, and the strip.
@Observable
public final class FactoryLibraryModel {
    public enum Filter: String, CaseIterable, Sendable { case all, system, builder, live, draft, unproven }
    public private(set) var cards: [LibraryCard]
    public var filter: Filter = .all
    public private(set) var shared: [SharedPart]
    public private(set) var patterns: [(String, Int)]
    @ObservationIgnored var thumbs: [String: WorkbenchModel] = [:]
    public let project: String?
    /// Whether the cards are example data (the reference, read-only) or the person's own project.
    public let example: Bool
    /// V2 F9 batch 4: the Templates… / Import… preview panel, while one is open.
    public var importer: LibraryImportModel?
    @ObservationIgnored var builders: [Graph] = []

    /// `parts` defaults to the project's parts library (F9) and the engine parts its recipes share.
    public init(project: String?, builders: [Graph] = [], example: Bool = false, parts: (any SharedPartsSource)? = nil) {
        self.project = project; self.example = example; self.builders = builders
        let ctx = project.map { CheckContext.load(project: $0) } ?? CheckContext()
        let system = project.map { FactoryLibrary.systemCards(project: $0, context: ctx) } ?? []
        let builder = builders.map { FactoryLibrary.card($0, context: CheckContext()) }
        let all = system + builder
        cards = all
        let source = parts ?? CombinedSharing((project.map { [ProjectPartsSharing(project: URL(fileURLWithPath: $0))] } ?? []) + [EnginePartSharing()])
        shared = source.parts(all)
        patterns = FactoryLibrary.patternCounts(all)
    }

    /// Reads the project's recipes again (after Templates… or Import… wrote one).
    public func refresh() {
        let ctx = project.map { CheckContext.load(project: $0) } ?? CheckContext()
        cards = (project.map { FactoryLibrary.systemCards(project: $0, context: ctx) } ?? []) + builders.map { FactoryLibrary.card($0, context: CheckContext()) }
        thumbs = [:]
        patterns = FactoryLibrary.patternCounts(cards)
    }

    public func visible(_ crew: RecipeType.Crew) -> [LibraryCard] {
        cards.filter { c in
            guard c.crew == crew else { return false }
            switch filter {
            case .all: return true
            case .system: return crew == .system
            case .builder: return crew == .builder
            case .live: return c.status == .live
            case .draft: return c.status == .draft
            case .unproven: return c.status == .unproven
            }
        }
    }

    public func count(_ f: Filter) -> Int {
        switch f {
        case .all: return cards.count
        case .system: return cards.filter { $0.crew == .system }.count
        case .builder: return cards.filter { $0.crew == .builder }.count
        case .live: return cards.filter { $0.status == .live }.count
        case .draft: return cards.filter { $0.status == .draft }.count
        case .unproven: return cards.filter { $0.status == .unproven }.count
        }
    }

    /// The card's small graph: the workbench canvas at the zoom that fits it (no checks, nothing interactive).
    func thumb(_ c: LibraryCard, size: CGSize) -> WorkbenchModel {
        if let m = thumbs[c.id] { return m }
        let m = WorkbenchModel(graph: c.graph, layout: c.layout, title: c.id)
        m.checks = []
        m.viewport = MiniGraph.canvas(for: size)
        m.fit()
        thumbs[c.id] = m
        return m
    }

    /// Saved parts (`parts/<id>.yaml`): "lanes@v2 is used by 2 recipes; a change shows both".
    public var partsLine: String {
        let ps = shared.filter(\.isPart)
        guard !ps.isEmpty else { return "none saved yet: save a pattern frame as a part from the Designer's palette" }
        return ps.map { p in
            p.recipes.isEmpty ? "\(p.label) is used by no recipe yet"
                : "\(p.label) is used by \(p.recipes.count) recipe\(p.recipes.count == 1 ? "" : "s")\(p.recipes.count > 1 ? "; a change shows \(p.recipes.count == 2 ? "both" : "all \(p.recipes.count)")" : "")"
        }.joined(separator: " · ")
    }

    /// Engine parts several system crews name: "reviewer-router is used by 2 recipes; a change shows both".
    public var sharedLine: String {
        let engine = shared.filter { !$0.isPart }
        guard !engine.isEmpty else { return "no engine part is used by more than one recipe" }
        let byCount = Dictionary(grouping: engine, by: \.recipes.count)
        return byCount.keys.sorted(by: >).map { n in
            let names = byCount[n]!.map(\.label)
            let list = names.count <= 2 ? names.joined(separator: " and ") : names.dropLast().joined(separator: ", ") + " and " + names.last!
            return "\(list) \(names.count == 1 ? "is" : "are") used by \(n) recipes; a change shows \(n == 2 ? "both" : "all \(n)")"
        }.joined(separator: " · ")
    }
}

public struct FactoryLibraryView: View {
    @Bindable var model: FactoryLibraryModel
    var interactive: Bool
    var open: (LibraryCard) -> Void
    var newRecipe: () -> Void
    var startFromType: () -> Void
    @Environment(\.wbTheme) private var t

    public init(model: FactoryLibraryModel, interactive: Bool = true, open: @escaping (LibraryCard) -> Void = { _ in },
                newRecipe: @escaping () -> Void = {}, startFromType: @escaping () -> Void = {}) {
        self.model = model; self.interactive = interactive; self.open = open; self.newRecipe = newRecipe; self.startFromType = startFromType
    }

    public var body: some View {
        Scrolling(enabled: interactive) {
            VStack(alignment: .leading, spacing: 16) {
                head
                filters
                section("SYSTEM CREWS · RUN INSIDE THE PRODUCT", model.visible(.system))
                section("BUILDER CREWS · BUILD OR CHANGE THE PRODUCT", model.visible(.builder))
                strip
            }
            .padding(.horizontal, 40).padding(.vertical, 24)
            .frame(maxWidth: 1400, alignment: .leading)
        }
        .background(t.window.color)
        .overlay(alignment: .top) {   // V2 F9 batch 4: Templates… / Import…
            if let imp = model.importer {
                LibraryImportPanel(library: model, model: imp, interactive: interactive, open: open).frame(maxWidth: 1180).padding(.horizontal, 40).padding(.top, 28)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Factory library")
        .accessibilityIdentifier("factory.library")
    }

    private var head: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text("FACTORY · LIBRARY").wbFont(11, .bold).foregroundStyle(t.text2.color)
                Text("Which recipes does this system have, and what is each made of?").wbFont(26, .bold).foregroundStyle(t.text.color)
                    .accessibilityAddTraits(.isHeader)
                Text("Every card is the recipe's own graph, drawn small. Open one to edit it on the canvas.").wbFont(14).foregroundStyle(t.text2.color)
            }
            Spacer()
            HStack(spacing: 8) {
                SmallButton(title: "New recipe", primary: true, interactive: interactive, action: newRecipe).accessibilityIdentifier("library.new")
                SmallButton(title: "Start from a type", interactive: interactive, action: startFromType).accessibilityIdentifier("library.types")
                SmallButton(title: "Templates…", interactive: interactive) { model.showTemplates() }.accessibilityIdentifier("library.templates")   // V2 F9 batch 4
                SmallButton(title: "Import…", interactive: interactive) { if let u = LibraryImportPanel.pick(folder: false) { model.showImport(u) } }
                    .accessibilityIdentifier("library.import")
            }
        }
    }

    private var filters: some View {
        HStack(spacing: 8) {
            ForEach(FactoryLibraryModel.Filter.allCases, id: \.self) { f in
                let on = model.filter == f
                let label = Text("\(name(f)) \(model.count(f))").wbFont(12.5, .semibold)
                    .foregroundStyle((on ? t.window : t.text).color)
                    .padding(.horizontal, 11).padding(.vertical, 5)
                    .background((on ? t.text : t.surface).color, in: Capsule())
                    .overlay(Capsule().stroke(t.separatorStrong.color, lineWidth: on ? 0 : 1))
                if interactive { Button { model.filter = f } label: { label }.buttonStyle(.plain) } else { label }
            }
            Spacer()
            if model.example {
                Text("EXAMPLE DATA").wbFont(10.5, .bold).foregroundStyle(t.mockInk.color)
                    .padding(.horizontal, 7).padding(.vertical, 3).background(t.mockFill.color, in: RoundedRectangle(cornerRadius: 4))
            }
        }
    }

    private func name(_ f: FactoryLibraryModel.Filter) -> String {
        switch f {
        case .all: return "All"
        case .system: return "System crews"
        case .builder: return "Builder crews"
        case .live: return "Live"
        case .draft: return "Drafts"
        case .unproven: return "Unproven"
        }
    }

    @ViewBuilder private func section(_ title: String, _ cards: [LibraryCard]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).wbFont(11, .bold).foregroundStyle(t.text2.color)
            if cards.isEmpty {
                Text("None here yet.").wbFont(12.5).foregroundStyle(t.text3.color)
            } else {
                let rows = stride(from: 0, to: cards.count, by: 3).map { Array(cards[$0..<min($0 + 3, cards.count)]) }
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .top, spacing: 16) {
                        ForEach(row) { c in card(c) }
                        ForEach(0..<(3 - row.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                    }
                }
            }
        }
    }

    @ViewBuilder private func card(_ c: LibraryCard) -> some View {
        let thumbSize = CGSize(width: 372, height: 120)
        let v = VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(c.id).wbFont(13.5, .semibold, mono: true).foregroundStyle(t.text.color).lineLimit(1)
                Spacer(minLength: 4)
                tag(c.crew == .system ? "SYSTEM" : "BUILDER", ink: t.accentText, fill: t.accent.opacity(0.12))
                tag(c.status.rawValue.uppercased(), ink: c.status == .live ? t.diffAddText : c.status == .unproven ? t.mockInk : t.text2,
                    fill: c.status == .live ? t.diffAddFill : c.status == .unproven ? t.mockFill : t.control)
            }
            MiniGraph(model: model.thumb(c, size: thumbSize))
                .frame(height: thumbSize.height)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            Text(c.line).wbFont(12).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
            if !c.usedBy.isEmpty {
                Text("uses: " + c.usedBy.joined(separator: " · ")).wbFont(11.5).foregroundStyle(t.text3.color).lineLimit(2)
            }
            CostBar(mix: c.costMix).frame(height: 5)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(t.surface.color, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.separator.color, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(c.id), \(c.crew.rawValue) crew, \(c.status.rawValue). \(c.line)")
        .accessibilityIdentifier("library.card.\(c.id)")
        .accessibilityAddTraits(.isButton)
        if interactive { v.onTapGesture { open(c) }.accessibilityAction { open(c) } } else { v }
    }

    private func tag(_ s: String, ink: RGB, fill: RGB) -> some View {
        Text(s).wbFont(10, .bold).foregroundStyle(ink.color)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(fill.color, in: RoundedRectangle(cornerRadius: 4))
    }

    private var strip: some View {
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                (Text("Shared parts").bold() + Text(" · " + model.partsLine)).wbFont(12.5).foregroundStyle(t.text.color)
                (Text("Engine parts").bold() + Text(" · " + model.sharedLine)).wbFont(12.5).foregroundStyle(t.text.color)
            }
            if !model.patterns.isEmpty {
                (Text("Patterns").bold() + Text(" · " + model.patterns.map { "\($0.0) ×\($0.1)" }.joined(separator: ", "))).wbFont(12.5).foregroundStyle(t.text.color)
            }
            Spacer()
        }
        .padding(16)
        .background(t.surface.color, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.separator.color, lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("library.shared")
    }
}

/// A recipe's graph drawn small: the workbench canvas itself, not a second drawing. It is laid out on a canvas
/// `scale` times larger and shrunk, so blocks keep their labels (the canvas draws bars only below 30 %).
struct MiniGraph: View {
    @Bindable var model: WorkbenchModel
    static let scale = 2.6
    static func canvas(for size: CGSize) -> CGSize { CGSize(width: size.width * scale, height: size.height * scale) }
    var body: some View {
        GeometryReader { g in
            WorkbenchCanvas(model: model, interactive: false)
                .frame(width: g.size.width * Self.scale, height: g.size.height * Self.scale)
                .scaleEffect(1 / Self.scale, anchor: .topLeading)
                .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The cost-mix bar (§ 10): code grey, small model teal, language model purple, person amber, in proportion.
struct CostBar: View {
    let mix: CostMix
    @Environment(\.wbTheme) private var t
    var body: some View {
        GeometryReader { g in
            let total = max(1, mix.total), w = g.size.width
            HStack(spacing: 0) {
                Rectangle().fill(t.block(.code).border.color).frame(width: w * CGFloat(mix.code) / CGFloat(total))
                Rectangle().fill(t.block(.small).border.color).frame(width: w * CGFloat(mix.small) / CGFloat(total))
                Rectangle().fill(t.block(.lm).border.color).frame(width: w * CGFloat(mix.lm) / CGFloat(total))
                Rectangle().fill(t.block(.person).border.color).frame(width: w * CGFloat(mix.person) / CGFloat(total))
            }
            .clipShape(Capsule())
        }
        .accessibilityLabel(mix.line)
    }
}

// MARK: - The eight recipe types (§ 10, screen 00-3)

public struct RecipeTypesGallery: View {
    var interactive: Bool
    var use: (RecipeType) -> Void
    @Environment(\.wbTheme) private var t

    public init(interactive: Bool = true, use: @escaping (RecipeType) -> Void = { _ in }) { self.interactive = interactive; self.use = use }

    public var body: some View {
        Scrolling(enabled: interactive) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Eight recipe types to start from, each a graph you can change.").wbFont(24, .bold).foregroundStyle(t.text.color)
                Text("A type is a pattern with its slots laid out. Use one, change what you need, and it becomes your recipe. The cost line shows how much of it is a language model.")
                    .wbFont(13.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
                group("For crews inside a system", RecipeTypes.all.filter { $0.crew == .system })
                group("For builder crews", RecipeTypes.all.filter { $0.crew == .builder })
            }
            .padding(28)
        }
        .background(t.window.color)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Recipe types")
    }

    private func group(_ title: String, _ types: [RecipeType]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).wbFont(17, .semibold).foregroundStyle(t.text.color)
            ForEach(Array(stride(from: 0, to: types.count, by: 2)), id: \.self) { i in
                HStack(alignment: .top, spacing: 14) {
                    ForEach(types[i..<min(i + 2, types.count)]) { card($0) }
                }
            }
        }
    }

    private func card(_ type: RecipeType) -> some View {
        let g = (try? RecipeTypes.graph(type, id: type.id)) ?? Graph()
        let mix = CostMix.of(g)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(type.title).wbFont(15, .semibold).foregroundStyle(t.text.color)
                    Text(type.line).wbFont(12).foregroundStyle(t.text2.color)
                }
                Spacer()
                SmallButton(title: "Use this", interactive: interactive) { use(type) }.accessibilityIdentifier("types.use.\(type.id)")
            }
            MiniGraph(model: thumb(type, g)).frame(height: 150).clipShape(RoundedRectangle(cornerRadius: 8))
            HStack(spacing: 10) {
                Text(mix.line).wbFont(11.5).foregroundStyle(t.text2.color).fixedSize()
                CostBar(mix: mix).frame(height: 5)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(t.surface.color, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.separator.color, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(type.title): \(type.line). \(mix.line)")
    }

    private func thumb(_ type: RecipeType, _ g: Graph) -> WorkbenchModel {
        let m = WorkbenchModel(graph: g, layout: TidyLayout(.d61(for: g)).layout(g), title: type.id)
        m.checks = []
        m.viewport = MiniGraph.canvas(for: CGSize(width: 560, height: 150))
        m.fit()
        return m
    }
}
