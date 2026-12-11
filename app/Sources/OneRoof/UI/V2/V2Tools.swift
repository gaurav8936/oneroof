import AppKit
import SwiftUI
import OneRoofCore
import OneRoofWorkbench

// 2.2.0 · LAB-2982 · the Tools place (BUILD, between Intake and Factory: recipes and agents use tools, so tools come
// first; decision docs/decisions/20261210_11_tools-place-and-what-a-tool-is.md). The page is OneRoofWorkbench's
// `ToolsPlaceView`; the app gives it the open project and the Designing / Running on pickers.
// LAB-2988 · Settings › Connectors is `ConnectorsSettingsView`, given the hosted connections and agent accounts it
// lists read-only (they stay in Settings › Hosted and Settings › Seats & accounts).

@MainActor
final class ToolsCenter: ObservableObject {
    static let shared = ToolsCenter()
    private var models: [String: ToolsPlaceModel] = [:]

    func model(for path: String) -> ToolsPlaceModel {
        if let m = models[path] { return m }
        let m = ToolsPlaceModel(project: path.isEmpty ? nil : path)
        models[path] = m
        return m
    }
}

struct V2ToolsPage: View {
    @Environment(\.theme) private var t
    @ObservedObject var model: AppModel
    @ObservedObject var projects = ProjectCenter.shared

    var body: some View {
        let m = ToolsCenter.shared.model(for: projects.current.path)
        ToolsPlaceView(model: m, theme: t.name, trailing: AnyView(HStack(spacing: 14) { DesigningPicker(); RunningOnPicker() }))
            .id(projects.current.path)
            .onAppear { ToolsSelfTest.drive(m) }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(t.window.color)
    }
}

struct ConnectorsSettingsPane: View {
    @Environment(\.theme) private var t
    @ObservedObject var model: AppModel
    @StateObject private var connectors: ConnectorsSettingsModel

    init(model: AppModel) {
        self.model = model
        _connectors = StateObject(wrappedValue: ConnectorsSettingsModel(hosted: model.settings.hostedConnections,
                                                                        accounts: model.settings.accounts,
                                                                        canSave: true))
    }

    var body: some View {
        ConnectorsSettingsView(model: connectors, theme: t.name)
            .onAppear {
                if SelfTest.isActive, ProcessInfo.processInfo.environment["ONEROOF_SELFTEST_CONNECTORS"] == "testall" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { connectors.testAll() }
                }
            }
    }
}

/// Self-test drive (no keystrokes): `ONEROOF_SELFTEST_TOOLS=select:oneroof.clock,run,tab:Tests,tests,import:<server>,
/// replay:<conversation>,confirm` runs each step about a second apart once the Tools place shows.
/// `ONEROOF_SELFTEST_STUDIO_PROJECT=<folder>` opens that system project (not remembered); with
/// `ONEROOF_SELFTEST_FACTORY_BLOCK=<recipe file>:<block>` the Factory Designer opens that recipe at that block.
enum ToolsSelfTest {
    @MainActor private static var driven = false

    @MainActor static func drive(_ m: ToolsPlaceModel) {
        guard SelfTest.isActive, !driven, let script = ProcessInfo.processInfo.environment["ONEROOF_SELFTEST_TOOLS"] else { return }
        driven = true
        for (i, step) in script.split(separator: ",").map(String.init).enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8 + Double(i) * 1.2) {
                let parts = step.split(separator: ":", maxSplits: 1).map(String.init)
                let arg = parts.count > 1 ? parts[1] : ""
                switch parts[0] {
                case "select": m.select(arg)
                case "run": m.run()
                case "confirm": m.run(confirmed: true)
                case "emulator": m.mode = .emulator
                case "tab": if let tab = ToolsPlaceModel.Tab(rawValue: arg) { m.tab = tab }
                case "tests": m.runTests()
                case "import": if let s = m.servers.first(where: { $0.id == arg }) { m.importTools(s) }
                case "replay": if let c = m.conversations.first(where: { $0.id == arg }) { m.replay(c); m.replay(c, set: "declines") }
                case "answer": m.answer(.object(["choice": .string(arg)]))
                default: break
                }
            }
        }
    }

    /// Called once at launch by the self-test (SelfTest.swift).
    static func start(_ app: AppDelegate) {
        let env = ProcessInfo.processInfo.environment
        guard env["ONEROOF_SELFTEST_STUDIO_PROJECT"] != nil || env["ONEROOF_SELFTEST_FACTORY_BLOCK"] != nil else { return }
        DispatchQueue.main.async { MainActor.assumeIsolated { startOnMain(env) } }
    }

    @MainActor private static func startOnMain(_ env: [String: String]) {
        if let p = env["ONEROOF_SELFTEST_STUDIO_PROJECT"], !p.isEmpty { ProjectCenter.shared.useForSelfTest(p) }
        if let fb = env["ONEROOF_SELFTEST_FACTORY_BLOCK"] {
            let parts = fb.split(separator: ":").map(String.init)
            guard parts.count == 2 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                let fc = FactoryBuildCenter.shared
                fc.mode = .build
                let url = URL(fileURLWithPath: ProjectCenter.shared.current.path).appendingPathComponent(parts[0])
                if let m = try? WorkbenchModel.designer(recipe: url, readOnly: false) {
                    fc.designer = fc.attach(m); fc.tab = .designer
                    m.selection = .block(parts[1])
                }
            }
        }
    }
}
