import AppKit
import SwiftUI
import OneRoofCore
import OneRoofWorkbench

// LAB-2523 · V2 F5 · Intake and Agents get Check | Build, like the Factory (design reference V2 § 4.2, § 11.2, § 11.4).
// Check is the V1 page, unchanged; Build is the contract board, the input gate strip, the examples and Intake Rehearse
// (Intake), and the agent builder and the agent types (Agents), on the open project's files. ⌘1 / ⌘2 switch; each
// place remembers its mode. Same host pattern as F3's `FactoryBuildCenter`.

@MainActor
final class PlaceBuildCenter: ObservableObject {
    static let shared = PlaceBuildCenter()

    @Published var intakeMode: PlaceMode { didSet { UserDefaults.standard.set(intakeMode.rawValue, forKey: "intake.mode") } }
    @Published var agentsMode: PlaceMode { didSet { UserDefaults.standard.set(agentsMode.rawValue, forKey: "agents.mode") } }
    @Published private(set) var intake: IntakeBuildModel?
    @Published private(set) var agents: AgentBuilderModel?
    /// V2 F9 batch 1 (LAB-2633): Agents › Build › Team.
    @Published private(set) var team: TeamWorkbenchModel?
    private var teamPath: String?
    /// V2 F9 batch 2 (LAB-2636): Agents › Build › Models.
    @Published private(set) var catalogue: ModelCatalogueModel?
    private var cataloguePath: String?
    @Published var error: String?
    /// LAB-2767 · the Agents › Build tab while the project has no agents (Team or Models still open).
    @Published var agentlessTab: AgentsBuildTab = .team
    /// Non-blocking async loading keys (LAB-3129).
    @Published private(set) var loadingKeys: Set<String> = []
    @Published private(set) var agentsLoadedPath: String?
    private var intakePath: String?
    private var agentsPath: String?
    private var generation = 0

    init() {
        intakeMode = PlaceMode(rawValue: UserDefaults.standard.string(forKey: "intake.mode") ?? "") ?? .check
        agentsMode = PlaceMode(rawValue: UserDefaults.standard.string(forKey: "agents.mode") ?? "") ?? .check
    }

    var project: ProjectRef { ProjectCenter.shared.current }

    func mode(_ p: Place) -> PlaceMode { p == .intake ? intakeMode : p == .agents ? agentsMode : .check }
    func setMode(_ p: Place, _ m: PlaceMode) { if p == .intake { intakeMode = m } else if p == .agents { agentsMode = m } }
    func modeBinding(_ p: Place) -> Binding<PlaceMode> { Binding(get: { self.mode(p) }, set: { self.setMode(p, $0) }) }

    /// Synchronous accessor kept for direct deep-link callers (e.g. `V2Trials`). Live Build views use `ensureLoaded`.
    func intakeModel() -> IntakeBuildModel? {
        let p = project.path
        guard !p.isEmpty else { return nil }
        if intakePath != p || intake == nil {
            do { intake = try IntakeBuildModel(project: p, readOnly: project.readOnly); intake?.attachSaveAsLive(); intake?.openSavedDrafts(); error = nil }   // Trials T3e; drafts back: T3c
            catch { intake = nil; self.error = (error as? LocalizedError)?.errorDescription ?? "\(error)" }
            intakePath = p
        }
        return intake
    }

    /// Loads Intake or Agents Build models off `@MainActor` so switching screens never stalls the UI (LAB-3129).
    func ensureLoaded(place: Place) async {
        let p = project.path
        let ro = project.readOnly
        let projectName = project.name
        guard !p.isEmpty else { return }
        let gen = generation

        if place == .intake {
            guard intake == nil || intakePath != p else { return }
            guard !loadingKeys.contains("intake") else { return }
            loadingKeys.insert("intake")
            let result: Result<IntakeBuildModel, Error> = await Task.detached(priority: .userInitiated) {
                Result { try IntakeBuildModel(project: p, readOnly: ro) }
            }.value
            loadingKeys.remove("intake")
            guard gen == generation, project.path == p else { return }
            switch result {
            case .success(let m):
                m.attachSaveAsLive()
                m.openSavedDrafts()
                intake = m
                intakePath = p
                error = nil
            case .failure(let err):
                intake = nil
                intakePath = p
                error = (err as? LocalizedError)?.errorDescription ?? "\(err)"
            }
            return
        }

        // Agents place: load agent builder first if not yet attempted for this project.
        if agentsPath != p && !loadingKeys.contains("agents") {
            loadingKeys.insert("agents")
            let result: Result<AgentBuilderModel?, Error> = await Task.detached(priority: .userInitiated) {
                Result {
                    let sp = try SystemProject.load(p, readOnly: ro)
                    let ids = AgentBuilder.agents(sp)
                    let first = ids.first { id in sp.agents.first { $0["id"]?.string == id }?["type"]?.string == "interpreter" } ?? ids.first
                    guard let id = first else { return nil }
                    return AgentBuilderModel(builder: try AgentBuilder(project: sp, agent: id))
                }
            }.value
            loadingKeys.remove("agents")
            guard gen == generation, project.path == p else { return }
            agentsPath = p
            agentsLoadedPath = p
            switch result {
            case .success(let m):
                if let m {
                    m.attachSaveAsLive()
                    m.openSavedDraft()
                    agents = m
                    error = nil
                } else {
                    agents = nil
                    error = "\(projectName) has no agents yet: add one in agents/"
                }
            case .failure(let err):
                agents = nil
                error = (err as? LocalizedError)?.errorDescription ?? "\(err)"
            }
        }

        let activeTab = agents?.tab ?? AgentsBuildTab.opening(agentlessTab, hasAgents: false)
        if activeTab == .team && (team == nil || teamPath != p) && !loadingKeys.contains("team") {
            loadingKeys.insert("team")
            let built: TeamWorkbenchModel = await Task.detached(priority: .userInitiated) {
                TeamWorkbenchModel(project: p, readOnly: ro)
            }.value
            loadingKeys.remove("team")
            guard gen == generation, project.path == p else { return }
            if !ro { built.saveAsLive = SaveAsLiveModel(place: "Agents", projectRoot: p) }
            team = built
            teamPath = p
        } else if activeTab == .models && (catalogue == nil || cataloguePath != p) && !loadingKeys.contains("models") {
            loadingKeys.insert("models")
            let built: ModelCatalogueModel = await Task.detached(priority: .userInitiated) {
                ModelCatalogueModel(project: p, readOnly: ro)
            }.value
            loadingKeys.remove("models")
            guard gen == generation, project.path == p else { return }
            if !ro { built.saveAsLive = SaveAsLiveModel(place: "Agents", projectRoot: p) }
            catalogue = built
            cataloguePath = p
        }
    }

    func reload() {
        generation += 1
        loadingKeys.removeAll()
        intake = nil; agents = nil; team = nil; catalogue = nil
        intakePath = nil; agentsPath = nil; agentsLoadedPath = nil; teamPath = nil; cataloguePath = nil
    }
}

/// Hidden ⌘1 / ⌘2 for Intake and Agents, Check or Build.
struct PlaceModeKeys: View {
    let place: Place
    @ObservedObject var center = PlaceBuildCenter.shared
    var body: some View {
        ZStack {
            Button("Check") { center.setMode(place, .check) }.keyboardShortcut(KeymapV2.checkMode.swiftUI)
            Button("Build") { center.setMode(place, .build) }.keyboardShortcut(KeymapV2.buildMode.swiftUI)
        }
        .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
    }
}

/// Check | Build in the Check page's header for Intake and Agents.
struct PlaceModeSwitch: View {
    let place: Place
    @Environment(\.theme) private var t
    @ObservedObject var center = PlaceBuildCenter.shared
    var body: some View {
        ModeSwitch(mode: center.modeBinding(place)).workbenchTheme(t).background(PlaceModeKeys(place: place))
    }
}

/// Intake or Agents in Build mode: the header, then the workbench.
struct PlaceBuildPage: View {
    let place: Place
    @ObservedObject var win: WindowState
    @Environment(\.theme) private var t
    @ObservedObject var center = PlaceBuildCenter.shared
    @ObservedObject var projects = ProjectCenter.shared

    private var loadToken: String {
        let tab = place == .agents ? (center.agents?.tab.rawValue ?? center.agentlessTab.rawValue) : "intake"
        return "\(place.rawValue)|\(projects.currentPath)|\(tab)"
    }

    var body: some View {
        VStack(spacing: 0) {
            if place == .intake { intake } else { agents }
        }
        .workbenchTheme(t)
        .background(t.window.color)
        .background(PlaceModeKeys(place: place))
        .task(id: loadToken) { await center.ensureLoaded(place: place) }
        .onChange(of: projects.currentPath) { _, _ in center.reload() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(place.title), Build")
    }

    private var pickers: some View { HStack(spacing: 14) { DesigningPicker(); RunningOnPicker() } }

    @ViewBuilder private var intake: some View {
        if let m = center.intake {
            let tab = Binding<String>(get: { m.tab.rawValue }, set: { m.tab = IntakeBuildTab(rawValue: $0) ?? .board })
            PlaceBuildHeader(place: "Intake", mode: center.modeBinding(.intake), tabs: IntakeBuildTab.allCases.map { ($0.rawValue, $0.title, true) }, tab: tab) { pickers }
            IntakeBuildView(model: m).id(ObjectIdentifier(m))
        } else if !projects.current.path.isEmpty && (center.loadingKeys.contains("intake") || center.error == nil) {
            loadingShell
        } else { empty }
    }

    @ViewBuilder private var agents: some View {
        if let m = center.agents {
            let tab = Binding<String>(get: { m.tab.rawValue }, set: { m.tab = AgentsBuildTab(rawValue: $0) ?? .builder })
            PlaceBuildHeader(place: "Agents", mode: center.modeBinding(.agents), tabs: AgentsBuildTab.allCases.map { ($0.rawValue, $0.title, $0.available) }, tab: tab) { pickers }
            if m.tab == .team {
                if let tm = center.team { TeamWorkbenchView(model: tm, theme: t.name).id(ObjectIdentifier(tm)) }
                else { loadingBody }
            } else if m.tab == .models {
                if let cm = center.catalogue { ModelCatalogueView(model: cm, theme: t.name).id(ObjectIdentifier(cm)) }
                else { loadingBody }
            } else {
                AgentsBuildView(model: m).id(ObjectIdentifier(m))
                    .onAppear {
                        m.openEvals = { [weak win] in win?.place = .evals }
                        m.rehearse = { [weak win] _ in win?.place = .factory; FactoryBuildCenter.shared.mode = .build }
                    }
            }
        } else if !projects.current.path.isEmpty && center.agentsLoadedPath != projects.current.path {
            loadingShell
        } else if !projects.current.path.isEmpty {
            agentless
        } else { empty }
    }

    /// LAB-2767 · a project with no agents still opens Team and Models (they read team.yaml and models.yaml); the builder
    /// and the types say why they are off.
    @ViewBuilder private var agentless: some View {
        let current = AgentsBuildTab.opening(center.agentlessTab, hasAgents: false)
        let tab = Binding<String>(get: { current.rawValue }, set: { center.agentlessTab = AgentsBuildTab(rawValue: $0) ?? .team })
        PlaceBuildHeader(place: "Agents", mode: center.modeBinding(.agents), tabs: AgentsBuildTab.allCases.map { ($0.rawValue, $0.title, $0.available(hasAgents: false)) }, tab: tab) { pickers }
        if current == .models {
            if let cm = center.catalogue { ModelCatalogueView(model: cm, theme: t.name).id(ObjectIdentifier(cm)) }
            else { loadingBody }
        } else {
            if let tm = center.team { TeamWorkbenchView(model: tm, theme: t.name).id(ObjectIdentifier(tm)) }
            else { loadingBody }
        }
        if let e = center.error { Text(e + " · Team and Models open without one.").ui(12).foregroundStyle(t.text2.color).padding(6) }
    }

    private var loadingShell: some View {
        VStack(spacing: 0) {
            PlaceBuildHeader(place: place.title, mode: center.modeBinding(place), tabs: [], tab: .constant("")) { pickers }
            loadingBody
        }
    }

    private var loadingBody: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text("Loading \(place.title)…").ui(13).foregroundStyle(t.text2.color)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var empty: some View {
        VStack(spacing: 12) {
            PlaceBuildHeader(place: place.title, mode: center.modeBinding(place), tabs: [], tab: .constant("")) { pickers }
            Text(center.error ?? "No project is open. Choose one under Designing.").ui(14).foregroundStyle(t.text2.color)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
