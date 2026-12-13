import AppKit
import SwiftUI
import OneRoofCore
import OneRoofWorkbench

// LAB-2521 · V2 F3 · The Factory's Check | Build modes (design reference V2 § 4.2, § 11.3). Check is the V1 page,
// unchanged; Build is the Library and the Designer (the workbench on a recipe file of the open project). ⌘1 / ⌘2
// switch; the block selected in Build is kept, and Check opens on its Recipes tab when a recipe is open. A ⇧⌘K hit in
// another recipe opens that recipe in the Designer at the block.

@MainActor
final class FactoryBuildCenter: ObservableObject {
    static let shared = FactoryBuildCenter()
    private static let modeKey = "factory.mode"

    @Published var mode: PlaceMode {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: Self.modeKey) }
    }
    @Published var tab: FactoryBuildTab = .library
    /// The recipe open in the Designer.
    @Published var designer: WorkbenchModel?
    @Published private(set) var library: FactoryLibraryModel?
    @Published var showingTypes = false
    @Published var error: String?
    @Published private(set) var loadingLibrary = false
    private var libraryPath: String?
    private var libraryGen = 0
    /// V2 F7: how a gate answered on the In flight canvas reaches the app (`AppModel.answerGate`), set by the place page.
    var answerGate: ((_ runId: String, _ gate: String, _ answer: String) -> Void)?
    /// V2 F7: shows the Factory place (a system-map double-click from another place); set by the window.
    var showFactory: (() -> Void)?

    init() { mode = PlaceMode(rawValue: UserDefaults.standard.string(forKey: Self.modeKey) ?? "") ?? .check }

    var project: ProjectRef { ProjectCenter.shared.current }
    var themeName: ThemeName { NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .midnight : .daylight }

    /// Loads the Library off `@MainActor` so opening Factory › Build never freezes the UI (LAB-3129).
    func ensureLibraryLoaded() async {
        let p = project.path
        let ro = project.readOnly
        guard !p.isEmpty else { library = nil; libraryPath = nil; return }
        if libraryPath == p, library != nil { return }
        if loadingLibrary { return }
        loadingLibrary = true
        libraryGen += 1
        let gen = libraryGen
        let built: FactoryLibraryModel = await Task.detached(priority: .userInitiated) {
            let builders = RecipesV2.load().recipes.filter { $0.kind == .builder }.compactMap { try? RecipeCodec().graph(from: Data($0.json.utf8)) }
            return FactoryLibraryModel(project: p, builders: builders, example: ro)
        }.value
        loadingLibrary = false
        guard gen == libraryGen, project.path == p else { return }
        library = built
        libraryPath = p
    }

    func reloadLibrary() {
        library = nil
        libraryPath = nil
        Task { await ensureLibraryLoaded() }
    }

    func open(_ card: LibraryCard) {
        guard let file = card.file else {
            // LAB-2683: a builder recipe from the recipes folder opens in the Designer (a built-in read-only).
            do {
                designer = attach(try WorkbenchModel.designer(builder: card.id))
                tab = .designer; error = nil
                DispatchQueue.main.async { [weak self] in self?.designer?.fit() }
            } catch { self.error = (error as? LocalizedError)?.errorDescription ?? "\(error)" }
            return
        }
        do {
            designer = attach(try WorkbenchModel.designer(recipe: URL(fileURLWithPath: project.path).appendingPathComponent(file), readOnly: project.readOnly))
            tab = .designer; error = nil
            DispatchQueue.main.async { [weak self] in self?.designer?.fit() }
        } catch { self.error = (error as? LocalizedError)?.errorDescription ?? "\(error)" }
    }

    /// ⇧⌘K (F9) in the Designer: a hit in another recipe opens that recipe here, at the block (LAB-2674).
    @discardableResult
    func attach(_ m: WorkbenchModel) -> WorkbenchModel {
        m.versions.openHit = { [weak self] hit in self?.openHit(hit) }
        // V2 F9 batch 3 (LAB-2638) / LAB-3129: hydrate projected $ a case and p50 off `@MainActor` so Designer opens cleanly.
        if let root = m.projectPath, let recipe = m.graph.settings["recipe"]?.string {
            let graph = m.graph
            Task { [weak m] in
                let proj: CostProjection? = await Task.detached(priority: .utility) {
                    let engine = EmulatorHub.shared.server(for: root)?.engine
                    let store = (try? SystemProject.load(root)).map { RunStore(project: $0) }
                    return CostProjection.load(project: root, recipe: recipe, graph: graph, engine: engine, store: store)
                }.value
                m?.projection = proj
            }
        }
        // Trials T3e: Save draft / Save as live, held by the project's must-pass trial sets; a saved draft opens back.
        if let h = m.attachSaveAsLive() {
            h.onSaved = { [weak self] in self?.reloadLibrary() }
            m.openSavedDraft()
        }
        return m
    }

    func openHit(_ hit: BlockHit) {
        do {
            let m = attach(try WorkbenchModel.designer(hit: hit, readOnly: project.readOnly))
            designer = m; tab = .designer; error = nil
            DispatchQueue.main.async { m.fit(); m.zoomToSelection(onlyIfHidden: true) }
        } catch { self.error = (error as? LocalizedError)?.errorDescription ?? "\(error)" }
    }

    /// The Rehearse tab (F4) and the In flight tab (F7): overlays on the open recipe; leaving the tab goes back to
    /// designing.
    func select(_ next: FactoryBuildTab) {
        guard let m = designer else {
            if next == .rehearse { error = "Open a recipe from the Library first, then rehearse it."; tab = .library }
            if next == .inFlight { error = "Open a recipe from the Library first to see its cases in flight."; tab = .library }
            if next == .replay { error = "Open a recipe from the Library first, then replay one of its finished runs."; tab = .library }
            return
        }
        // V2 F9 batch 1 (LAB-2649): the run replay is the Rehearse overlay fed a run record.
        if next != .replay && m.isReplayingRun { m.stopRunReplay() }
        if next == .replay {
            if !m.isReplayingRun { m.startRunReplay(runs: FactoryCenter.shared.runs) }
            if !m.isReplayingRun { error = m.message; tab = .designer }
            return
        }
        if next != .inFlight && m.isInFlight { m.stopInFlight() }
        if next == .rehearse && !m.isRehearsing { m.startRehearse(project: project.path) }
        if next != .rehearse && m.isRehearsing { m.stopRehearse() }
        if next == .inFlight && !m.isInFlight {
            if let source = inFlightSource(for: m) { m.startInFlight(source: source) }
            else { error = "Start the emulator for \(project.name) to see its cases in flight."; tab = .designer }
        }
    }

    /// V2 F7: a builder recipe's cases are the Factory's runs (answered through `AppModel.answerGate`); a system
    /// recipe's are the open project's emulator cases (answered through the emulator's `decide()`).
    func inFlightSource(for m: WorkbenchModel) -> InFlightSource? {
        let recipe = m.graph.settings["recipe"]?.string ?? m.title
        if m.graph.settings["kind"]?.string == "builder" {
            return FactoryRunSource(runs: { FactoryCenter.shared.runs }, recipes: { RecipesV2.all() }) { [weak self] id, gate, answer in
                self?.answerGate?(id, gate, answer)
            }
        }
        EmulatorCenter.shared.ensureStarted()
        guard let engine = EmulatorHub.shared.server(for: project.path)?.engine else { return nil }
        return RuntimeCaseSource(engine: engine, graphs: [recipe: m.graph])
    }

    /// V2 F7: the system map's double-click opens the owning recipe here, in the Designer at the block (D63), instead
    /// of the map's own split view. Call it on every `SystemMapModel` the app shows.
    func host(_ map: SystemMapModel) {
        map.onOpenRecipe = { [weak self] req in self?.openFromMap(req) }
    }

    func openFromMap(_ req: SystemMapOpenRequest) {
        guard let url = req.definition else { error = "\(req.recipe) has no file to open"; return }
        do {
            let m = attach(try WorkbenchModel.designer(recipe: url, readOnly: project.readOnly))
            if let b = req.block, m.graph.block(b) != nil { m.selection = .block(b) }
            designer = m; mode = .build; tab = .designer; error = nil
            showFactory?()
            DispatchQueue.main.async { m.fit(); m.zoomToSelection(onlyIfHidden: true) }
        } catch { self.error = (error as? LocalizedError)?.errorDescription ?? "\(error)" }
    }

    /// V2 F7: the open project's system map on its emulator, with double-click routed to the Designer.
    func systemMap() -> SystemMapModel? {
        let ref = project
        guard !ref.path.isEmpty, let sp = try? SystemProject.load(ref.path, readOnly: ref.readOnly) else { return nil }
        EmulatorCenter.shared.ensureStarted()
        guard let map = try? SystemMapModel(project: sp, engine: EmulatorHub.shared.server(for: sp.root)?.engine) else { return nil }
        host(map)
        return map
    }

    func newRecipe(_ type: RecipeType?) {
        guard !project.path.isEmpty else { error = "Open a project first."; return }
        do {
            designer = attach(try WorkbenchModel.newRecipe(type, project: project.path, readOnly: project.readOnly))
            tab = .designer; showingTypes = false; error = nil
            DispatchQueue.main.async { [weak self] in self?.designer?.fit() }
        } catch { self.error = (error as? LocalizedError)?.errorDescription ?? "\(error)" }
    }
}

/// Hidden ⌘1 / ⌘2 buttons (§ 4.2) for any Factory page, Check or Build.
struct PlaceModeShortcuts: View {
    @ObservedObject var center = FactoryBuildCenter.shared
    var body: some View {
        ZStack {
            Button("Check") { center.mode = .check }.keyboardShortcut(KeymapV2.checkMode.swiftUI)
            Button("Build") { center.mode = .build }.keyboardShortcut(KeymapV2.buildMode.swiftUI)
        }
        .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
    }
}

/// Check | Build for the Check page's header.
struct FactoryModeSwitch: View {
    @Environment(\.theme) private var t
    @ObservedObject var center = FactoryBuildCenter.shared
    var body: some View {
        ModeSwitch(mode: $center.mode).workbenchTheme(t)
            .background(PlaceModeShortcuts())
    }
}

/// The Factory in Build mode: header, then the Library or the Designer.
struct FactoryBuildPage: View {
    @Environment(\.theme) private var t
    @ObservedObject var center = FactoryBuildCenter.shared
    @ObservedObject var projects = ProjectCenter.shared

    var body: some View {
        VStack(spacing: 0) {
            FactoryBuildHeader(mode: $center.mode, tab: $center.tab) {
                HStack(spacing: 14) { DesigningPicker(); RunningOnPicker() }
            }
            if let e = center.error {
                Text(e).ui(12).foregroundStyle(t.needsText.color).padding(.horizontal, 24).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .workbenchTheme(t)
        .background(t.window.color)
        .background(PlaceModeShortcuts())
        .sheet(isPresented: $center.showingTypes) {
            VStack(spacing: 0) {
                RecipeTypesGallery { center.newRecipe($0) }.workbenchTheme(t)
                HStack { Spacer(); RoofButton("Cancel", .secondary) { center.showingTypes = false }.fixedSize() }.padding(12)
            }
            .frame(width: 1240, height: 860)
        }
        .task(id: projects.currentPath) { await center.ensureLibraryLoaded() }
        .onChange(of: projects.currentPath) { _, _ in center.designer = nil; center.tab = .library; center.reloadLibrary() }
        .onChange(of: center.tab) { _, tb in center.select(tb) }
        // The overlay's own "Designing" (or the run bar's Rehearse) moves the tab with it.
        .onChange(of: center.designer?.isRehearsing ?? false) { _, on in
            if center.designer?.runReplay != nil || center.tab == .replay {   // V2 F9 batch 1: a replay is not Rehearse
                if !on && center.tab == .replay { center.tab = .designer }
                return
            }
            if on && center.tab != .rehearse { center.tab = .rehearse } else if !on && center.tab == .rehearse { center.tab = .designer }
        }
        .background {
            Button("Rehearse") { center.tab = center.tab == .rehearse ? .designer : .rehearse }
                .keyboardShortcut("r", modifiers: .command).opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Factory, Build")
    }

    @ViewBuilder private var content: some View {
        switch center.tab {
        case .designer, .rehearse, .inFlight, .replay:
            if let m = center.designer {
                WorkbenchView(model: m, theme: t.name).id(ObjectIdentifier(m))
            } else {
                VStack(spacing: 12) {
                    Text("Open a recipe from the Library, or start a new one.").ui(14).foregroundStyle(t.text2.color)
                    HStack {
                        RoofButton("Library", .secondary) { center.tab = .library }.fixedSize()
                        RoofButton("New recipe", .primary) { center.newRecipe(nil) }.fixedSize()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        default:
            if let lib = center.library {
                FactoryLibraryView(model: lib, open: { center.open($0) }, newRecipe: { center.newRecipe(nil) }, startFromType: { center.showingTypes = true })
            } else if !projects.current.path.isEmpty {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Loading Factory…").ui(13).foregroundStyle(t.text2.color)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text("No project is open. Choose one under Designing.").ui(14).foregroundStyle(t.text2.color)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}
