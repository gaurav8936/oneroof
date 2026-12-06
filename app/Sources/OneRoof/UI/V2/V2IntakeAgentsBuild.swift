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
    private var intakePath: String?
    private var agentsPath: String?

    init() {
        intakeMode = PlaceMode(rawValue: UserDefaults.standard.string(forKey: "intake.mode") ?? "") ?? .check
        agentsMode = PlaceMode(rawValue: UserDefaults.standard.string(forKey: "agents.mode") ?? "") ?? .check
    }

    var project: ProjectRef { ProjectCenter.shared.current }

    func mode(_ p: Place) -> PlaceMode { p == .intake ? intakeMode : p == .agents ? agentsMode : .check }
    func setMode(_ p: Place, _ m: PlaceMode) { if p == .intake { intakeMode = m } else if p == .agents { agentsMode = m } }
    func modeBinding(_ p: Place) -> Binding<PlaceMode> { Binding(get: { self.mode(p) }, set: { self.setMode(p, $0) }) }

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

    /// The agent builder opens on the reference's interpreter (screen 03-1), else the project's first agent.
    func agentsModel() -> AgentBuilderModel? {
        let p = project.path
        guard !p.isEmpty else { return nil }
        if agentsPath != p || agents == nil {
            do {
                let sp = try SystemProject.load(p, readOnly: project.readOnly)
                let ids = AgentBuilder.agents(sp)
                let first = ids.first { id in sp.agents.first { $0["id"]?.string == id }?["type"]?.string == "interpreter" } ?? ids.first
                guard let id = first else { agents = nil; error = "\(project.name) has no agents yet: add one in agents/"; agentsPath = p; return nil }
                agents = AgentBuilderModel(builder: try AgentBuilder(project: sp, agent: id)); agents?.attachSaveAsLive(); agents?.openSavedDraft(); error = nil   // Trials T3e; draft back: T3c
            } catch { agents = nil; self.error = (error as? LocalizedError)?.errorDescription ?? "\(error)" }
            agentsPath = p
        }
        return agents
    }

    /// The team workbench on the open project's `team.yaml` (V2 F9 batch 1).
    func teamModel() -> TeamWorkbenchModel? {
        let p = project.path
        guard !p.isEmpty else { return nil }
        if teamPath != p || team == nil {
            team = TeamWorkbenchModel(project: p, readOnly: project.readOnly)
            if !project.readOnly { team?.saveAsLive = SaveAsLiveModel(place: "Agents", projectRoot: p) }   // Trials T3e
            teamPath = p
        }
        return team
    }

    /// The model catalogue workbench on the open project's `models.yaml` (V2 F9 batch 2).
    func catalogueModel() -> ModelCatalogueModel? {
        let p = project.path
        guard !p.isEmpty else { return nil }
        if cataloguePath != p || catalogue == nil {
            catalogue = ModelCatalogueModel(project: p, readOnly: project.readOnly)
            if !project.readOnly { catalogue?.saveAsLive = SaveAsLiveModel(place: "Agents", projectRoot: p) }   // Trials T3e
            cataloguePath = p
        }
        return catalogue
    }

    func reload() { intake = nil; agents = nil; team = nil; catalogue = nil; intakePath = nil; agentsPath = nil; teamPath = nil; cataloguePath = nil }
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

    var body: some View {
        VStack(spacing: 0) {
            if place == .intake { intake } else { agents }
        }
        .workbenchTheme(t)
        .background(t.window.color)
        .background(PlaceModeKeys(place: place))
        .onChange(of: projects.currentPath) { _, _ in center.reload() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(place.title), Build")
    }

    private var pickers: some View { HStack(spacing: 14) { DesigningPicker(); RunningOnPicker() } }

    @ViewBuilder private var intake: some View {
        if let m = center.intakeModel() {
            let tab = Binding<String>(get: { m.tab.rawValue }, set: { m.tab = IntakeBuildTab(rawValue: $0) ?? .board })
            PlaceBuildHeader(place: "Intake", mode: center.modeBinding(.intake), tabs: IntakeBuildTab.allCases.map { ($0.rawValue, $0.title, true) }, tab: tab) { pickers }
            IntakeBuildView(model: m).id(ObjectIdentifier(m))
        } else { empty }
    }

    @ViewBuilder private var agents: some View {
        if let m = center.agentsModel() {
            let tab = Binding<String>(get: { m.tab.rawValue }, set: { m.tab = AgentsBuildTab(rawValue: $0) ?? .builder })
            PlaceBuildHeader(place: "Agents", mode: center.modeBinding(.agents), tabs: AgentsBuildTab.allCases.map { ($0.rawValue, $0.title, $0.available) }, tab: tab) { pickers }
            if m.tab == .team, let tm = center.teamModel() {   // V2 F9 batch 1 (LAB-2633)
                TeamWorkbenchView(model: tm, theme: t.name).id(ObjectIdentifier(tm))
            } else if m.tab == .models, let cm = center.catalogueModel() {   // V2 F9 batch 2 (LAB-2636)
                ModelCatalogueView(model: cm, theme: t.name).id(ObjectIdentifier(cm))
            } else {
            AgentsBuildView(model: m).id(ObjectIdentifier(m))
                .onAppear {
                    m.openEvals = { [weak win] in win?.place = .evals }
                    m.rehearse = { [weak win] _ in win?.place = .factory; FactoryBuildCenter.shared.mode = .build }
                }
            }
        } else if !center.project.path.isEmpty {
            agentless
        } else { empty }
    }

    /// LAB-2767 · a project with no agents still opens Team and Models (they read team.yaml and models.yaml); the builder
    /// and the types say why they are off.
    @ViewBuilder private var agentless: some View {
        let current = AgentsBuildTab.opening(center.agentlessTab, hasAgents: false)
        let tab = Binding<String>(get: { current.rawValue }, set: { center.agentlessTab = AgentsBuildTab(rawValue: $0) ?? .team })
        PlaceBuildHeader(place: "Agents", mode: center.modeBinding(.agents), tabs: AgentsBuildTab.allCases.map { ($0.rawValue, $0.title, $0.available(hasAgents: false)) }, tab: tab) { pickers }
        if current == .models, let cm = center.catalogueModel() {
            ModelCatalogueView(model: cm, theme: t.name).id(ObjectIdentifier(cm))
        } else if let tm = center.teamModel() {
            TeamWorkbenchView(model: tm, theme: t.name).id(ObjectIdentifier(tm))
        }
        if let e = center.error { Text(e + " · Team and Models open without one.").ui(12).foregroundStyle(t.text2.color).padding(6) }
    }

    private var empty: some View {
        VStack(spacing: 12) {
            PlaceBuildHeader(place: place.title, mode: center.modeBinding(place), tabs: [], tab: .constant("")) { pickers }
            Text(center.error ?? "No project is open. Choose one under Designing.").ui(14).foregroundStyle(t.text2.color)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
