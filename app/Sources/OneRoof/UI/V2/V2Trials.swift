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
    @Environment(\.theme) private var t
    @ObservedObject var projects = ProjectCenter.shared
    @ObservedObject var center = TrialsCenter.shared

    var body: some View {
        Group {
            if let m = center.model(for: projects.current.path) {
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
