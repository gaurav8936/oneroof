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
    private var builtFor: [String: String] = [:]

    init() {
        for p in ["evals", "train", "ship", "emulator"] {
            modes[p] = PlaceMode(rawValue: UserDefaults.standard.string(forKey: "place.mode.\(p)") ?? "") ?? .check
        }
    }

    func mode(_ place: String) -> PlaceMode { modes[place] ?? .check }
    func binding(_ place: String) -> Binding<PlaceMode> {
        Binding(get: { self.mode(place) }, set: { m in
            self.modes[place] = m
            UserDefaults.standard.set(m.rawValue, forKey: "place.mode.\(place)")
        })
    }

    var project: ProjectRef { ProjectCenter.shared.current }

    private var engine: EmulatorEngine? {
        EmulatorCenter.shared.ensureStarted()
        return EmulatorHub.shared.server(for: project.path)?.engine
    }

    /// A place's model is rebuilt when the project changes (or on demand).
    private func fresh(_ key: String) -> Bool {
        let p = project.path
        defer { builtFor[key] = p }
        return builtFor[key] != p
    }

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

    func goldenModel() -> GoldenSetBuilderModel? {
        guard !project.path.isEmpty, let set = shownSet else { return nil }
        // Rebuilt only when the project or the chosen set changes. (Comparing with the loaded design's id rebuilt it on
        // every redraw when the set file names a different id or is missing, and the window hung in a redraw loop.)
        if golden == nil || fresh("golden") || builtSet != set {
            golden = GoldenSetBuilderModel(project: project.path, set: set, readOnly: project.readOnly, engine: engine)
            builtFor["golden"] = project.path
            builtSet = set
        }
        return golden
    }
    private var builtSet: String?

    func examRunsModel() -> ExamRunsModel? {
        guard !project.path.isEmpty else { return nil }
        if examRuns == nil || fresh("runs") {
            examRuns = ExamRunsModel(plan: ExamRunPlan.load(project: project.path), project: project.path, readOnly: project.readOnly, engine: engine)
            if !project.readOnly { examRuns?.saveAsLive = SaveAsLiveModel(place: "Evals", projectRoot: project.path) }   // Trials T3e
        }
        return examRuns
    }

    func pipelineModel() -> TrainingPipelineModel? {
        guard !project.path.isEmpty else { return nil }
        if pipeline == nil || fresh("pipeline") {
            // V2 F9 batch 1 (LAB-2634): label next is the labelling queue's next batch (reviewers' corrections first).
            let label = engine.map { LabellingQueue.labelNext(project: project.path, cases: $0.call("GET", "/cases")["cases"]?.array ?? [],
                                                              work: $0.call("GET", "/record/work")["work"]?.array ?? []) } ?? 0
            pipeline = TrainingPipelineModel(pipeline: TrainingPipeline.load(project: project.path, labelNext: label), project: project.path, readOnly: project.readOnly,
                                             engine: engine, dataTag: project.readOnly ? "example data" : nil)
            if !project.readOnly { pipeline?.saveAsLive = SaveAsLiveModel(place: "Train", projectRoot: project.path) }   // Trials T3e
        }
        return pipeline
    }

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

    func composerModel() -> PackageComposerModel? {
        guard !project.path.isEmpty else { return nil }
        if composer == nil || fresh("composer") {
            composer = PackageComposerModel(composer: PackageComposer.load(project: project.path, evidence: evidence()), project: project.path,
                                            readOnly: project.readOnly, dataTag: project.readOnly ? "example data" : nil)
        }
        return composer
    }

    /// LAB-2689: the system map through F3's host, so a double-click opens the Factory Designer at the block.
    func mapModel() -> SystemMapModel? {
        if map == nil || fresh("map") {
            FactoryBuildCenter.shared.showFactory = { (NSApp.keyWindow?.windowController as? MainWindowController)?.v2Open(.factory) }
            map = FactoryBuildCenter.shared.systemMap()
        }
        return map
    }

    /// V2 F9 batch 1 (LAB-2634): the labelling queue over the open project's emulator record; a change re-counts
    /// Train's label-next block (the pipeline is rebuilt with the new count).
    func labellingModel() -> LabellingQueueModel? {
        guard !project.path.isEmpty else { return nil }
        if labelling == nil || fresh("labelling") {
            let e = engine
            let read: () -> (cases: [JSONValue], work: [JSONValue]) = {
                (e?.call("GET", "/cases")["cases"]?.array ?? [], e?.call("GET", "/record/work")["work"]?.array ?? [])
            }
            let r = read()
            let m = LabellingQueueModel(project: project.path, readOnly: project.readOnly, cases: r.cases, work: r.work)
            m.readRecord = read
            if !project.readOnly { m.saveAsLive = SaveAsLiveModel(place: "Train", projectRoot: project.path) }   // Trials T3e
            m.onFed = { [weak self] _ in self?.pipeline = nil; self?.builtFor["pipeline"] = nil }
            labelling = m
        }
        return labelling
    }

    /// V2 F9 batch 1 (LAB-2650): the dataset board on the open project's manifest.
    func datasetModel() -> DatasetBoardModel? {
        guard !project.path.isEmpty else { return nil }
        if dataset == nil || fresh("dataset") {
            let m = DatasetBoardModel(project: project.path, readOnly: project.readOnly)
            m.chooseFiles = {
                let panel = NSOpenPanel()
                panel.allowsMultipleSelection = true; panel.canChooseDirectories = false
                return panel.runModal() == .OK ? panel.urls : []
            }
            // The emulator's state is the person's: a new sample is read after its own Reset (Emulator › Check), never wiped here.
            dataset = m
        }
        return dataset
    }

    /// V2 F9 batch 2 (LAB-2635): the promotion path, its gates read through the package composer with the open target's
    /// exam evidence (so the trials gate holds here exactly as it does on the composer).
    func pathModel() -> PromotionPathModel? {
        guard !project.path.isEmpty else { return nil }
        if path == nil || fresh("path") {
            let p = project.path
            let m = PromotionPathModel(path: PromotionPath.load(project: p, readOnly: project.readOnly), project: p,
                                       composer: { [weak self] in PackageComposer.load(project: p, evidence: self?.evidence() ?? []) })
            if !project.readOnly { m.saveAsLive = SaveAsLiveModel(place: "Ship", projectRoot: p) }   // Trials T3e
            path = m
        }
        return path
    }

    /// V2 F9 batch 2 (LAB-2643): connectors over the project's write blocks; the stand-ins' last writes show what each
    /// connector would send.
    func connectorsModel() -> ConnectorsModel? {
        guard !project.path.isEmpty else { return nil }
        if connectors == nil || fresh("connectors") {
            let m = ConnectorsModel(project: project.path, readOnly: project.readOnly)
            if !project.readOnly { m.saveAsLive = SaveAsLiveModel(place: "Ship", projectRoot: project.path) }   // Trials T3e
            connectors = m
        }
        if let e = engine, let m = connectors {
            var last: [String: StandInWrite] = [:]
            for w in e.standInRecords {
                let recipe = m.design.writes.first { $0.block == w.block && $0.system == w.system }?.recipe ?? ""
                last["\(recipe)/\(w.block)"] = w
            }
            m.recorded = last
        }
        return connectors
    }

    /// V2 F9 batch 2 (LAB-2637): the trigger palette, firing into the open project's in-process emulator.
    func triggersModel() -> TriggersModel? {
        guard !project.path.isEmpty else { return nil }
        if triggers == nil || fresh("triggers") {
            let m = TriggersModel(project: project.path, readOnly: project.readOnly, engine: engine)
            // LAB-2788: the launchd job runs the oneroof-harness beside the app binary (written, never installed here).
            // Beside the app first, then the usual install places (the release bundle does not carry the CLI yet).
            let beside = (Bundle.main.executablePath.map { ($0 as NSString).deletingLastPathComponent } ?? "") + "/oneroof-harness"
            let home = NSHomeDirectory()
            m.harnessExecutable = [beside, home + "/.local/bin/oneroof-harness", "/opt/homebrew/bin/oneroof-harness", "/usr/local/bin/oneroof-harness"]
                .first { FileManager.default.isExecutableFile(atPath: $0) }
            if !project.readOnly { m.saveAsLive = SaveAsLiveModel(place: "Emulator", projectRoot: project.path) }   // Trials T3e
            triggers = m
        }
        return triggers
    }

    /// V2 F9 batch 3 (LAB-2644): the Watch workbench, on the open project's in-process emulator.
    func watchModel() -> WatchModel? {
        guard !project.path.isEmpty else { return nil }
        if watch == nil || fresh("watch") { watch = WatchModel(project: project.path, readOnly: project.readOnly, engine: engine) }
        return watch
    }

    func reset() { watch = nil; golden = nil; examRuns = nil; pipeline = nil; composer = nil; map = nil; labelling = nil; dataset = nil; path = nil; connectors = nil; triggers = nil; builtFor = [:]; setsFor = nil; builtSet = nil }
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
    @Environment(\.theme) private var t
    @ObservedObject var center = BuildPlacesCenter.shared
    @ObservedObject var projects = ProjectCenter.shared
    @State private var tab = ""

    private var title: String { place == "evals" ? "Evals" : place == "train" ? "Train" : place == "ship" ? "Ship" : "Emulator" }
    private var tabs: [String] {
        switch place {
        case "evals": return ["Golden set builder", "Exam runs", "Watch"]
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
        .onAppear { EmulatorCenter.shared.ensureStarted() }
        .onChange(of: projects.currentPath) { _, _ in center.reset() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(title), Build")
    }

    @ViewBuilder private var content: some View {
        switch place {
        case "evals":
            if center.evalsTab == "Exam runs", let m = center.examRunsModel() { ExamRunsView(model: m, theme: t.name) }
            else if center.evalsTab == "Watch", let m = center.watchModel() { WatchView(model: m, theme: t.name).id(ObjectIdentifier(m)) }   // V2 F9 batch 3
            else if let m = center.goldenModel() { GoldenSetBuilderView(model: m, theme: t.name).id(ObjectIdentifier(m)) }
            else { empty("This project has no golden set in evals/sets/.") }
        case "train":
            if center.trainTab == "Labelling queue", let m = center.labellingModel() { LabellingQueueView(model: m, theme: t.name).id(ObjectIdentifier(m)) }
            else if let m = center.pipelineModel() { TrainingPipelineView(model: m, theme: t.name).id(ObjectIdentifier(m)) } else { empty("Open a project under Designing.") }
        case "ship":
            if center.shipTab == "Path", let m = center.pathModel() { PromotionPathView(model: m, theme: t.name).id(ObjectIdentifier(m)) }
            else if center.shipTab == "Connectors", let m = center.connectorsModel() { ConnectorsView(model: m, theme: t.name).id(ObjectIdentifier(m)) }
            else if center.shipTab == "Targets" { ShipTargetsView(project: projects.current.path, theme: t.name, publish: center.runCommand).id(projects.current.path) }
            else if let m = center.composerModel() { PackageComposerView(model: m, theme: t.name) } else { empty("Open a project under Designing.") }
        default:
            if center.emulatorTab == "Dataset", let m = center.datasetModel() { DatasetBoardView(model: m, theme: t.name).id(ObjectIdentifier(m)) }
            else if center.emulatorTab == "Triggers", let m = center.triggersModel() { TriggersView(model: m, theme: t.name).id(ObjectIdentifier(m)) }
            else if let m = center.mapModel() { SystemMapView(model: m, theme: t.name).id(ObjectIdentifier(m)) } else { empty("Start the emulator to see the system map.") }
        }
    }

    private func empty(_ s: String) -> some View {
        Text(s).ui(14).foregroundStyle(t.text2.color).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
