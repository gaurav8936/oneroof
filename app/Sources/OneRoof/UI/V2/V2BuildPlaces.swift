import AppKit
import SwiftUI
import OneRoofCore
import OneRoofWorkbench

// LAB-2524 · V2 F6 · Check | Build for Evals, Train, Ship and the Emulator (design reference V2 § 4.2, § 11.5–11.8).
// F3's host pattern: one center per app keeps each place's mode (⌘1 / ⌘2, remembered) and builds the place's workbench
// model on the open project and its in-process emulator. Check pages are unchanged; Build is the golden set builder and
// exam runs (Evals), the training pipeline (Train), the package composer (Ship) and the system map (Emulator, LAB-2689:
// a double-click opens the Factory Designer at the block through `FactoryBuildCenter.host`, `showFactory` set here).

@MainActor
final class BuildPlacesCenter: ObservableObject {
    static let shared = BuildPlacesCenter()

    @Published private var modes: [String: PlaceMode] = [:]
    @Published var evalsTab = "Golden set builder"
    @Published var evalsSet = "dockets"
    @Published private(set) var golden: GoldenSetBuilderModel?
    @Published private(set) var examRuns: ExamRunsModel?
    @Published private(set) var pipeline: TrainingPipelineModel?
    @Published private(set) var composer: PackageComposerModel?
    @Published private(set) var map: SystemMapModel?
    /// V2 F9 batch 1: Train › Labelling queue (LAB-2634) and Emulator › Dataset (LAB-2650).
    @Published var trainTab = "Pipeline"
    @Published var emulatorTab = "System map"
    @Published private(set) var labelling: LabellingQueueModel?
    @Published private(set) var dataset: DatasetBoardModel?
    /// V2 F9 batch 2: Ship › Path (LAB-2635) and Connectors (LAB-2643), Emulator › Triggers (LAB-2637).
    @Published var shipTab = "Package composer"
    @Published private(set) var path: PromotionPathModel?
    @Published private(set) var connectors: ConnectorsModel?
    @Published private(set) var triggers: TriggersModel?
    /// V2 F9 batch 3 (LAB-2644): Evals › Watch (drift watches, the shadow block, the exam schedule).
    @Published private(set) var watch: WatchModel?
    /// LAB-3082: runs a command in a terminal the owner sees (Ship › Targets › "Publish here"); set by the app.
    var runCommand: ((String, String) -> Void)?
    /// Non-blocking async loading state (LAB-3129): prevents heavy disk/emulator work from freezing View.body.
    @Published private(set) var loadingKeys: Set<String> = []
    private var builtFor: [String: String] = [:]
    private var builtSet: String?
    private var generation = 0

    init() {
        for p in ["evals", "train", "ship", "emulator"] {
            modes[p] = PlaceMode(rawValue: UserDefaults.standard.string(forKey: "place.mode.\(p)") ?? "") ?? .check
        }
    }

    func mode(_ place: String) -> PlaceMode { modes[place] ?? .check }
    func setMode(_ place: String, _ m: PlaceMode) {
        modes[place] = m
        UserDefaults.standard.set(m.rawValue, forKey: "place.mode.\(place)")
    }
    func binding(_ place: String) -> Binding<PlaceMode> {
        Binding(get: { self.mode(place) }, set: { self.setMode(place, $0) })
    }

    var project: ProjectRef { ProjectCenter.shared.current }

    /// The project's golden sets (`evals/sets/*.yaml`), read once per project, not on every redraw.
    private var setsFor: (path: String, sets: [String])?
    var sets: [String] {
        let p = project.path
        if let c = setsFor, c.path == p { return c.sets }
        let dir = (p as NSString).appendingPathComponent("evals/sets")
        let found = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".yaml") }
            .map { ($0 as NSString).deletingPathExtension }.sorted()
        setsFor = (p, found)
        return found
    }

    /// The set the builder shows: the chosen one when this project has it, else its first set.
    var shownSet: String? { sets.contains(evalsSet) ? evalsSet : sets.first }

    /// The exams the open target has run, labelled by their mode: the emulator's are mock (D18); a connected runtime's
    /// say their own mode.
    func evidence() -> [ExamEvidence] {
        let center = StudioCenter.shared
        return (center.snapshot.body("/evals")?["sets"]?.array ?? []).compactMap { s in
            guard let id = s["id"]?.string, let last = s["last_run"], last != .null else { return nil }
            let mode = last["mode"]?.string ?? (center.isEmulator ? "emulator (mock)" : "real")
            let doc: JSONValue = .object(["eval_set": .string(id), "id": last["id"] ?? .null, "metrics": last["metrics"] ?? .object([:]),
                                          "passed": last["passed"] ?? .null, "mode": .string(mode)])
            return ExamEvidence.from(run: doc, bars: s["must_pass"]?.object.compactMapValues(\.double) ?? [:],
                                     source: center.isEmulator ? "emulator · \(last["id"]?.string ?? "")" : StudioCenter.targetLabel(center.system))
        }
    }

    private func loadKey(place: String, tab: String) -> String {
        switch place {
        case "evals":
            if tab == "Exam runs" { return "runs" }
            if tab == "Watch" { return "watch" }
            if tab == "Models" { return "models" }
            return "golden"
        case "train":
            return tab == "Labelling queue" ? "labelling" : "pipeline"
        case "ship":
            if tab == "Path" { return "path" }
            if tab == "Connectors" { return "connectors" }
            if tab == "Targets" { return "targets" }
            return "composer"
        default:
            if tab == "Dataset" { return "dataset" }
            if tab == "Triggers" { return "triggers" }
            return "map"
        }
    }

    func isLoading(place: String, tab: String) -> Bool {
        loadingKeys.contains(loadKey(place: place, tab: tab))
    }

    /// Loads the active Build place/tab model asynchronously off `@MainActor` (LAB-3129).
    func ensureLoaded(place: String, tab: String) async {
        let p = project.path
        let ro = project.readOnly
        guard !p.isEmpty else { return }
        let key = loadKey(place: place, tab: tab)
        guard key != "targets", key != "models" else { return }
        if loadingKeys.contains(key) { return }
        let gen = generation

        switch key {
        case "golden":
            guard let set = shownSet else { return }
            if golden != nil && builtFor["golden"] == p && builtSet == set { return }
            loadingKeys.insert(key)
            // Phase 1: load golden set design immediately off-main-thread (~15ms) so canvas renders without a 4s freeze.
            let loadedDesign: GoldenSetDesign? = await Task.detached(priority: .userInitiated) {
                GoldenSetDesign.load(project: p, set: set)
            }.value
            guard gen == generation, project.path == p, shownSet == set else { loadingKeys.remove(key); return }
            guard let d = loadedDesign else { golden = nil; builtFor["golden"] = p; builtSet = set; loadingKeys.remove(key); return }
            let model = GoldenSetBuilderModel(design: d, project: p, readOnly: ro, engine: EmulatorHub.shared.server(for: p)?.engine, dataTag: ro ? "example data" : nil)
            model.workbench.legendProvider = { CapabilityOverlay.coverage(project: p) }
            golden = model
            builtFor["golden"] = p
            builtSet = set
            loadingKeys.remove(key)
            // Phase 2: start emulator + run live bar measurement in background without blocking the UI.
            Task { [weak self, weak model] in
                let eng = await EmulatorCenter.shared.ensureStartedAsync()
                guard let eng, let self, let model, self.generation == gen, self.golden === model else { return }
                let measured = await Task.detached(priority: .utility) {
                    var copy = d
                    copy.measure(engine: eng, project: p)
                    return copy
                }.value
                guard self.generation == gen, self.golden === model else { return }
                model.engine = eng
                model.applyMeasured(measured)
            }

        case "runs":
            if examRuns != nil && builtFor["runs"] == p { return }
            loadingKeys.insert(key)
            let eng = await EmulatorCenter.shared.ensureStartedAsync()
            let built: ExamRunsModel = await Task.detached(priority: .userInitiated) {
                ExamRunsModel(plan: ExamRunPlan.load(project: p), project: p, readOnly: ro, engine: eng)
            }.value
            loadingKeys.remove(key)
            guard gen == generation, project.path == p else { return }
            if !ro { built.saveAsLive = SaveAsLiveModel(place: "Evals", projectRoot: p) }
            built.workbench.legendProvider = { CapabilityOverlay.coverage(project: p) }
            examRuns = built
            builtFor["runs"] = p

        case "watch":
            if watch != nil && builtFor["watch"] == p { return }
            loadingKeys.insert(key)
            let eng = await EmulatorCenter.shared.ensureStartedAsync()
            let built: WatchModel = await Task.detached(priority: .userInitiated) {
                WatchModel(project: p, readOnly: ro, engine: eng)
            }.value
            loadingKeys.remove(key)
            guard gen == generation, project.path == p else { return }
            built.workbench.legendProvider = { CapabilityOverlay.coverage(project: p) }
            watch = built
            builtFor["watch"] = p

        case "pipeline":
            if pipeline != nil && builtFor["pipeline"] == p { return }
            loadingKeys.insert(key)
            let eng = await EmulatorCenter.shared.ensureStartedAsync()
            let built: TrainingPipelineModel = await Task.detached(priority: .userInitiated) {
                let label = eng.map {
                    LabellingQueue.labelNext(project: p, cases: $0.call("GET", "/cases")["cases"]?.array ?? [],
                                             work: $0.call("GET", "/record/work")["work"]?.array ?? [])
                } ?? 0
                return TrainingPipelineModel(pipeline: TrainingPipeline.load(project: p, labelNext: label), project: p, readOnly: ro,
                                             engine: eng, dataTag: ro ? "example data" : nil)
            }.value
            loadingKeys.remove(key)
            guard gen == generation, project.path == p else { return }
            if !ro { built.saveAsLive = SaveAsLiveModel(place: "Train", projectRoot: p) }
            built.workbench.legendProvider = { CapabilityOverlay.coverage(project: p) }
            pipeline = built
            builtFor["pipeline"] = p

        case "labelling":
            if labelling != nil && builtFor["labelling"] == p { return }
            loadingKeys.insert(key)
            let eng = await EmulatorCenter.shared.ensureStartedAsync()
            let read: () -> (cases: [JSONValue], work: [JSONValue]) = {
                (eng?.call("GET", "/cases")["cases"]?.array ?? [], eng?.call("GET", "/record/work")["work"]?.array ?? [])
            }
            let built: LabellingQueueModel = await Task.detached(priority: .userInitiated) {
                let r = read()
                return LabellingQueueModel(project: p, readOnly: ro, cases: r.cases, work: r.work)
            }.value
            loadingKeys.remove(key)
            guard gen == generation, project.path == p else { return }
            built.readRecord = read
            if !ro { built.saveAsLive = SaveAsLiveModel(place: "Train", projectRoot: p) }
            built.onFed = { [weak self] _ in self?.pipeline = nil; self?.builtFor["pipeline"] = nil }
            labelling = built
            builtFor["labelling"] = p

        case "composer":
            if composer != nil && builtFor["composer"] == p { return }
            loadingKeys.insert(key)
            let ev = evidence()
            let built: PackageComposerModel = await Task.detached(priority: .userInitiated) {
                PackageComposerModel(composer: PackageComposer.load(project: p, evidence: ev), project: p,
                                     readOnly: ro, dataTag: ro ? "example data" : nil)
            }.value
            loadingKeys.remove(key)
            guard gen == generation, project.path == p else { return }
            built.workbench.legendProvider = { CapabilityOverlay.coverage(project: p) }
            composer = built
            builtFor["composer"] = p

        case "path":
            if path != nil && builtFor["path"] == p { return }
            loadingKeys.insert(key)
            let loadedPath: PromotionPath = await Task.detached(priority: .userInitiated) {
                PromotionPath.load(project: p, readOnly: ro)
            }.value
            loadingKeys.remove(key)
            guard gen == generation, project.path == p else { return }
            let m = PromotionPathModel(path: loadedPath, project: p,
                                       composer: { [weak self] in PackageComposer.load(project: p, evidence: self?.evidence() ?? []) })
            if !ro { m.saveAsLive = SaveAsLiveModel(place: "Ship", projectRoot: p) }
            path = m
            builtFor["path"] = p

        case "connectors":
            if connectors != nil && builtFor["connectors"] == p {
                refreshConnectorRecords()
                return
            }
            loadingKeys.insert(key)
            let built: ConnectorsModel = await Task.detached(priority: .userInitiated) {
                ConnectorsModel(project: p, readOnly: ro)
            }.value
            let eng = await EmulatorCenter.shared.ensureStartedAsync()
            loadingKeys.remove(key)
            guard gen == generation, project.path == p else { return }
            if !ro { built.saveAsLive = SaveAsLiveModel(place: "Ship", projectRoot: p) }
            connectors = built
            builtFor["connectors"] = p
            if let eng { applyConnectorRecords(eng, to: built) }

        case "map":
            if map != nil && builtFor["map"] == p { return }
            loadingKeys.insert(key)
            let eng = await EmulatorCenter.shared.ensureStartedAsync()
            let built: SystemMapModel? = await Task.detached(priority: .userInitiated) {
                guard let sp = try? SystemProject.load(p, readOnly: ro) else { return nil }
                return try? SystemMapModel(project: sp, engine: eng)
            }.value
            loadingKeys.remove(key)
            guard gen == generation, project.path == p else { return }
            if let built {
                FactoryBuildCenter.shared.showFactory = { (NSApp.keyWindow?.windowController as? MainWindowController)?.v2Open(.factory) }
                FactoryBuildCenter.shared.host(built)
            }
            map = built
            builtFor["map"] = p

        case "dataset":
            if dataset != nil && builtFor["dataset"] == p { return }
            loadingKeys.insert(key)
            let built: DatasetBoardModel = await Task.detached(priority: .userInitiated) {
                DatasetBoardModel(project: p, readOnly: ro)
            }.value
            loadingKeys.remove(key)
            guard gen == generation, project.path == p else { return }
            built.chooseFiles = {
                let panel = NSOpenPanel()
                panel.allowsMultipleSelection = true; panel.canChooseDirectories = false
                return panel.runModal() == .OK ? panel.urls : []
            }
            dataset = built
            builtFor["dataset"] = p

        case "triggers":
            if triggers != nil && builtFor["triggers"] == p { return }
            loadingKeys.insert(key)
            let eng = await EmulatorCenter.shared.ensureStartedAsync()
            let beside = (Bundle.main.executablePath.map { ($0 as NSString).deletingLastPathComponent } ?? "") + "/oneroof-harness"
            let home = NSHomeDirectory()
            let built: TriggersModel = await Task.detached(priority: .userInitiated) {
                let m = TriggersModel(project: p, readOnly: ro, engine: eng)
                m.harnessExecutable = [beside, home + "/.local/bin/oneroof-harness", "/opt/homebrew/bin/oneroof-harness", "/usr/local/bin/oneroof-harness"]
                    .first { FileManager.default.isExecutableFile(atPath: $0) }
                return m
            }.value
            loadingKeys.remove(key)
            guard gen == generation, project.path == p else { return }
            if !ro { built.saveAsLive = SaveAsLiveModel(place: "Emulator", projectRoot: p) }
            triggers = built
            builtFor["triggers"] = p

        default:
            break
        }
    }

    private func refreshConnectorRecords() {
        guard let m = connectors, let e = EmulatorHub.shared.server(for: project.path)?.engine else { return }
        applyConnectorRecords(e, to: m)
    }

    private func applyConnectorRecords(_ e: EmulatorEngine, to m: ConnectorsModel) {
        var last: [String: StandInWrite] = [:]
        for w in e.standInRecords {
            let recipe = m.design.writes.first { $0.block == w.block && $0.system == w.system }?.recipe ?? ""
            last["\(recipe)/\(w.block)"] = w
        }
        m.recorded = last
    }

    func reset() {
        generation += 1
        loadingKeys.removeAll()
        watch = nil; golden = nil; examRuns = nil; pipeline = nil; composer = nil; map = nil; labelling = nil; dataset = nil; path = nil; connectors = nil; triggers = nil; builtFor = [:]; setsFor = nil; builtSet = nil
    }
}

/// Hidden ⌘1 / ⌘2 for a place with Check and Build.
struct BuildPlaceShortcuts: View {
    let place: String
    @ObservedObject var center = BuildPlacesCenter.shared
    var body: some View {
        ZStack {
            Button("Check") { center.binding(place).wrappedValue = .check }.keyboardShortcut(KeymapV2.checkMode.swiftUI)
            Button("Build") { center.binding(place).wrappedValue = .build }.keyboardShortcut(KeymapV2.buildMode.swiftUI)
        }
        .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
    }
}

/// Check | Build for a Check page's header (Train, Ship, Emulator) or a strip over it (Evals).
struct BuildPlaceModeSwitch: View {
    let place: String
    @Environment(\.theme) private var t
    @ObservedObject var center = BuildPlacesCenter.shared
    var body: some View {
        ModeSwitch(mode: center.binding(place)).workbenchTheme(t).background(BuildPlaceShortcuts(place: place))
    }
}

/// A place in Build mode: the header, then the place's workbench.
struct BuildPlacePage: View {
    let place: String
    var model: AppModel? = nil
    var win: WindowState? = nil
    @Environment(\.theme) private var t
    @ObservedObject var center = BuildPlacesCenter.shared
    @ObservedObject var projects = ProjectCenter.shared
    @State private var tab = ""

    private var title: String { place == "evals" ? "Evals" : place == "train" ? "Train" : place == "ship" ? "Ship" : "Emulator" }
    private var tabs: [String] {
        switch place {
        case "evals": return ["Golden set builder", "Exam runs", "Watch", "Models"]
        case "train": return ["Pipeline", "Labelling queue"]
        case "ship": return ["Package composer", "Path", "Connectors", "Targets"]   // LAB-3019: Targets
        default: return ["System map", "Dataset", "Triggers"]
        }
    }

    /// The tab binding per place (V2 F9 batch 1 gives Train and the Emulator a second tab).
    private var tabBinding: Binding<String> {
        switch place {
        case "evals": return $center.evalsTab
        case "train": return $center.trainTab
        case "emulator": return $center.emulatorTab
        case "ship": return $center.shipTab
        default: return .constant(tabs[0])
        }
    }

    private var loadToken: String {
        "\(place)|\(tabBinding.wrappedValue)|\(projects.currentPath)|\(place == "evals" ? center.evalsSet : "")"
    }

    var body: some View {
        VStack(spacing: 0) {
            BuildPlaceHeader(place: title, mode: center.binding(place), tabs: tabs, tab: tabBinding) {
                HStack(spacing: 14) {
                    if place == "evals" && center.evalsTab == "Golden set builder" {
                        Picker("Set", selection: Binding(get: { center.shownSet ?? center.evalsSet }, set: { center.evalsSet = $0 })) {
                            ForEach(center.sets, id: \.self) { Text($0).tag($0) }
                        }.frame(width: 180)
                    }
                    DesigningPicker(); RunningOnPicker()
                }
            }
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .workbenchTheme(t)
        .background(t.window.color)
        .background(BuildPlaceShortcuts(place: place))
        .task(id: loadToken) { await center.ensureLoaded(place: place, tab: tabBinding.wrappedValue) }
        .onChange(of: projects.currentPath) { _, _ in center.reset() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(title), Build")
    }

    @ViewBuilder private var content: some View {
        let hasProject = !projects.current.path.isEmpty
        let busy = center.isLoading(place: place, tab: tabBinding.wrappedValue)
        switch place {
        case "evals":
            if center.evalsTab == "Models", let m = model, let w = win {
                EvalsModelsView(model: m, win: w)
            } else if center.evalsTab == "Exam runs" {
                if let m = center.examRuns { ExamRunsView(model: m, theme: t.name) }
                else if hasProject { loadingView }
                else { empty("Open a project under Designing.") }
            } else if center.evalsTab == "Watch" {
                if let m = center.watch { WatchView(model: m, theme: t.name).id(ObjectIdentifier(m)) }
                else if hasProject { loadingView }
                else { empty("Open a project under Designing.") }
            } else {
                if let m = center.golden { GoldenSetBuilderView(model: m, theme: t.name).id(ObjectIdentifier(m)) }
                else if busy || (hasProject && center.shownSet != nil) { loadingView }
                else { empty("This project has no golden set in evals/sets/.") }
            }
        case "train":
            if center.trainTab == "Labelling queue" {
                if let m = center.labelling { LabellingQueueView(model: m, theme: t.name).id(ObjectIdentifier(m)) }
                else if hasProject { loadingView }
                else { empty("Open a project under Designing.") }
            } else {
                if let m = center.pipeline { TrainingPipelineView(model: m, theme: t.name).id(ObjectIdentifier(m)) }
                else if hasProject { loadingView }
                else { empty("Open a project under Designing.") }
            }
        case "ship":
            if center.shipTab == "Path" {
                if let m = center.path { PromotionPathView(model: m, theme: t.name).id(ObjectIdentifier(m)) }
                else if hasProject { loadingView }
                else { empty("Open a project under Designing.") }
            } else if center.shipTab == "Connectors" {
                if let m = center.connectors { ConnectorsView(model: m, theme: t.name).id(ObjectIdentifier(m)) }
                else if hasProject { loadingView }
                else { empty("Open a project under Designing.") }
            } else if center.shipTab == "Targets" {
                ShipTargetsView(project: projects.current.path, theme: t.name, publish: center.runCommand).id(projects.current.path)
            } else {
                if let m = center.composer { PackageComposerView(model: m, theme: t.name) }
                else if hasProject { loadingView }
                else { empty("Open a project under Designing.") }
            }
        default:
            if center.emulatorTab == "Dataset" {
                if let m = center.dataset { DatasetBoardView(model: m, theme: t.name).id(ObjectIdentifier(m)) }
                else if hasProject { loadingView }
                else { empty("Open a project under Designing.") }
            } else if center.emulatorTab == "Triggers" {
                if let m = center.triggers { TriggersView(model: m, theme: t.name).id(ObjectIdentifier(m)) }
                else if hasProject { loadingView }
                else { empty("Open a project under Designing.") }
            } else {
                if let m = center.map { SystemMapView(model: m, theme: t.name).id(ObjectIdentifier(m)) }
                else if busy || hasProject { loadingView }
                else { empty("Start the emulator to see the system map.") }
            }
        }
    }

    private var loadingView: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text("Loading \(title)…").ui(13).foregroundStyle(t.text2.color)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func empty(_ s: String) -> some View {
        Text(s).ui(14).foregroundStyle(t.text2.color).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
