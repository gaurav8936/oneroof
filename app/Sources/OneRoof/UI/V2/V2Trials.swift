import AppKit
import SwiftUI
import OneRoofCore
import OneRoofWorkbench

// LAB-2558 · LAB-2703 · LAB-2559 · LAB-2561 · Trials T1 · the Trials place in the app (SANDBOX: Emulator · Trials ·
// Learn, D70). The page itself is OneRoofWorkbench's `TrialsPlaceView` (snapshot-tested there); the app gives it the
// open project, its Designing / Running on pickers, ⌘1 / ⌘2, and the doors out: "Open in its place" goes to Intake
// (Build) for an intake step, or the Factory Designer at the block for a recipe step (F3's `openFromMap`); the one
// sentence's links open Evals and the Factory.

@MainActor
final class TrialsCenter: ObservableObject {
    static let shared = TrialsCenter()
    private var models: [String: TrialsPlaceModel] = [:]

    init() {
        // Trials T4c: a Build place's impact panel opens the Trials place on its Impact tab, showing that change.
        ImpactHandOffs.openImpact = { root in
            Task { @MainActor in
                guard let m = TrialsCenter.shared.model(for: root) else { return }
                m.tab = .impact
                Self.window()?.v2Open(.trials)
            }
        }
    }

    func model(for path: String) -> TrialsPlaceModel? {
        guard !path.isEmpty else { return nil }
        if let m = models[path] { return m }
        let m = TrialsPlaceModel(projectRoot: path)
        m.onOpen = { req in Self.open(req) }
        m.onPlace = { p in Self.window()?.v2Open(p == "evals" ? .evals : .factory) }
        m.load()
        models[path] = m
        return m
    }

    static func window() -> MainWindowController? { NSApp.keyWindow?.windowController as? MainWindowController }

    static func open(_ req: TrialsOpenRequest) {
        switch req.target {
        case .intake:
            PlaceBuildCenter.shared.intakeMode = .build
            // LAB-2739: Intake Build opens at the block (F5's focus): the intent, the lane or the input gate.
            if let b = req.block { PlaceBuildCenter.shared.intakeModel()?.focus(step: b, intent: req.intent, useCase: req.useCase) }
            window()?.v2Open(.intake)
        case .factory:
            guard let r = req.mapRequest else { return }
            FactoryBuildCenter.shared.openFromMap(r)
            window()?.v2Open(.factory)
        }
    }
}

struct V2TrialsPage: View {
    /// ONR-89: the app, so QA › Run can start its tester as a new session in this window.
    var app: AppModel? = nil
    var win: WindowState? = nil
    @Environment(\.theme) private var t
    @ObservedObject var projects = ProjectCenter.shared
    @ObservedObject var center = TrialsCenter.shared

    var body: some View {
        Group {
            if let m = center.model(for: projects.current.path) {
                let _ = { if let app { m.qaRun = QARunCenter.shared.model(app: app, win: win) } }()
                TrialsPlaceView(model: m, theme: t.name, trailing: AnyView(HStack(spacing: 14) { DesigningPicker(); RunningOnPicker() }))
                    .id(projects.current.path)
                    .background(TrialsShortcuts(model: m))
                    .onAppear { if !m.isRunning && m.replay == nil { m.load() } }
            } else {
                Text("Open a project to see its trials.").ui(13).foregroundStyle(t.text2.color).padding(32)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(t.window.color)
    }
}

/// ⌘1 Check · ⌘2 Build while the Trials place shows (the Factory's pattern, V2 F3).
struct TrialsShortcuts: View {
    let model: TrialsPlaceModel
    var body: some View {
        ZStack {
            Button("Check") { model.mode = .check }.keyboardShortcut(KeymapV2.checkMode.swiftUI)
            Button("Build") { model.mode = .build }.keyboardShortcut(KeymapV2.buildMode.swiftUI)
            Button("Run") { model.mode = .run }.keyboardShortcut(KeymapV2.runMode.swiftUI)   // ONR-89
        }
        .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
    }
}

// MARK: - Trials T3d · the header badge (LAB-2713)

/// One badge model per open project, read every 2 s (cheap: it reads the newest stored run, never runs anything).
@MainActor
final class TrialsBadgeCenter {
    static let shared = TrialsBadgeCenter()
    private var models: [String: TrialsBadgeModel] = [:]

    func model(for path: String) -> TrialsBadgeModel? {
        guard !path.isEmpty else { return nil }
        if let m = models[path] { return m }
        // Trials T3c (LAB-2567): on-save running is on for every system project; each live save re-runs the crossing
        // stories in the background, so the badge stays green, amber or red.
        let runner = ["system.yaml", "system.yml", "system.json"].contains { FileManager.default.fileExists(atPath: (path as NSString).appendingPathComponent($0)) }
            ? OnSaveRunner(root: path) : nil
        if let runner { OnSaveRunners.shared.register(runner) }
        let m = TrialsBadgeModel(root: path, onSave: runner, watch: true)
        m.start()
        models[path] = m
        return m
    }

    /// The badge's link: Trials, Runs, at that run.
    static func open(run: Int?, path: String) {
        guard let m = TrialsCenter.shared.model(for: path) else { return }
        m.load()
        if let n = run { m.select(n) }
        m.tab = .runs
        TrialsCenter.window()?.v2Open(.trials)
    }
}

/// `Trials 12/12 · 40 s ago` next to Running on, in every place's header.
struct TrialsHeaderBadge: View {
    @Environment(\.theme) private var t
    @ObservedObject var projects = ProjectCenter.shared

    var body: some View {
        let path = projects.current.path
        if let m = TrialsBadgeCenter.shared.model(for: path) {
            TrialsBadgeView(badge: m.badge) { TrialsBadgeCenter.open(run: m.badge.run, path: path) }
                .workbenchTheme(t)
        }
    }
}


// MARK: - ONR-89 · QA › Run

/// QA › Run's one model (plans and runs live in One Roof's data, not in a project). Its "Run in a new session" starts a
/// fresh session in the window QA is open in: it shows in Sessions like any other, tagged with its run.
@MainActor
final class QARunCenter {
    static let shared = QARunCenter()
    private var model: QARunModel?

    /// The bundled plans (Resources/qa/plans), copied into One Roof's QA folder the first time.
    static var bundledPlans: String? {
        // Review R4 (Antigravity #1): the app's resource lookup; a #filePath here baked this Mac's path into releases.
        AppResources.path(bundled: "qa/plans", checkout: "app/Resources/qa/plans")
    }

    func model(app: AppModel, win: WindowState?) -> QARunModel {
        let m = model ?? QARunModel(seedFrom: Self.bundledPlans)
        model = m
        m.onStart = { [weak app, weak m] plan, run in
            guard let app else { return nil }
            // Review R1 #8: the window the button was pressed in (the key window), not the last one that drew QA.
            return QARunCenter.start(plan, run: run, app: app, win: QARunCenter.window()?.win ?? win, report: { m?.message = $0 })
        }
        m.sessionLive = { [weak app] id in app?.item(id)?.liveAgent != nil }
        m.sessionState = { [weak app] id in
            guard let app else { return nil }
            guard let item = app.item(id) else { return "not in Sessions" }
            if item.liveAgent != nil { return item.status == .needsYou ? "waiting for you" : (item.status == .running ? "working" : "running") }
            return item.session.launchedAt == nil ? "not started yet" : "ended"
        }
        m.onOpenSession = { [weak app] id in
            guard let app, let item = app.item(id) else { return }
            app.reveal(item)
            // Review R7: the run's session lives in the QA window; open Sessions there, not in the window in front.
            let c = MainWindowController.forWorkspace(app.workspaceId(of: item)) ?? QARunCenter.window()
            c?.window?.makeKeyAndOrderFront(nil)
            c?.v2Open(.sessions)
        }
        return m
    }

    static func window() -> MainWindowController? { NSApp.keyWindow?.windowController as? MainWindowController }

    /// One Roof's "QA" window: the one open, else one made and opened now.
    static func qaWindow(app: AppModel) -> WindowState? {
        if let w = app.windows.first(where: { $0.name == "QA" }) {
            if MainWindowController.forWorkspace(w.id) == nil { _ = (NSApp.delegate as? AppDelegate)?.openWindow(for: w) }
            return w
        }
        guard let delegate = NSApp.delegate as? AppDelegate else { return nil }
        let r = WorkspaceStore.shared.create(name: "QA", colour: nil)
        let w = WindowState(id: r.id, name: r.name, colour: r.colour)
        app.adopt(w)
        _ = delegate.openWindow(for: w)
        return w
    }

    /// The tester: a new session (agent from the plan, Claude by default) at ~/Projects with the plan as its opening
    /// message and the run in its tags; started now, not selected (QA stays in front).
    static func start(_ plan: QAPlan, run: QARunRecord, app: AppModel, win: WindowState?, report: (String) -> Void) -> (id: String, name: String)? {
        // Review R4 (Codex #5): only an omitted tester means Claude; a name One Roof does not know is refused.
        let wanted = (plan.agent ?? "claude").trimmingCharacters(in: .whitespaces).lowercased()
        guard let agent = AgentKind.allCases.first(where: { $0.rawValue == wanted || $0.displayName.lowercased() == wanted }) else {
            report("The plan's tester \"\(plan.agent ?? "")\" is not an agent One Roof knows (claude, codex, kimi, gemini, agy…). Fix the plan.")
            return nil
        }
        guard app.settings.isAgentEnabled(agent) else { report("\(agent.displayName) is turned off in Settings."); return nil }
        // Review R2 #1: a tester runs on a subscription agent; a hosted one needs a connection and model picked first.
        guard agent.isAgent, !agent.isHosted else { report("QA testers run on a subscription agent (Claude, Codex, …), not \(agent.displayName)."); return nil }
        let store = QAStore()
        let brief = QARunBrief.opening(plan: plan, run: run, resultsPath: store.resultsPath(run.id))
        let d = app.settings.defaults(for: agent)
        var s = Session(name: "QA: \(plan.title)", agent: agent, account: d.account, repoPath: Workspace.projectsRoot,
                        workstream: plan.project, objective: "QA run \(run.id): \(plan.title)", openingMessage: brief,
                        tags: ["qa", "qa-run:\(run.id)"], lifecycle: .next, startInRepo: false,
                        model: d.model.isEmpty ? nil : d.model)
        s.ticketTeam = plan.project.split(separator: "-").first.map(String.init)
        // QA run 1 sat at its first command: the tester got no permission mode (Manual). It starts in the owner's mode
        // for that agent (Settings › Permissions, Auto by default), as New Session does.
        // ONR-112 R1 #3: the same launch default as every new session ("No waiting" starts a Manual tester in Auto).
        let launch = app.settings.launchPermission(for: agent)
        s.permissionMode = launch.mode
        s.permissionFlags = launch.flags
        // Owner 2026-12-16: a QA run never lands in the window you work in: its own "QA" window (made the first time).
        let qaWindow = Self.qaWindow(app: app)
        app.createPlanned(s, launchNow: true, in: qaWindow ?? win, select: qaWindow != nil)
        NSLog("One Roof: QA run \(run.id) started as session \(s.name) (ONR-89)")
        return (s.id, s.name)
    }
}
