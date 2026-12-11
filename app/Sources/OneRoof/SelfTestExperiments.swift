import AppKit
import OneRoofCore
import OneRoofWorkbench

/// LAB-3007 / LAB-3008 / LAB-3009 · self-test verbs for the Experiments place, Train › Router and the Factory's model
/// router, as a person's clicks would do them (`experiments <verb> [arg]` in an ONEROOF_SELFTEST_SCRIPT):
///   project <dir>                 open a system project folder under Designing (as Open a project folder… does)
///   select <experiment id>        open Experiments on that experiment
///   plan · run                    press Plan / Run (a real run: the runner calls the models with your keys)
///   cell <request> <model>        open one square of the matrix
///   router                        open Train › Router
///   train                         press Train the router
///   factory <recipe file> <pattern>   Factory › Build › Designer on that recipe, then drop that palette pattern
/// Returns the delay before the next step.
@MainActor
enum SelfTestExperiments {
    static func run(_ arg: String, app: AppDelegate, log: (String) -> Void) -> Double {
        let parts = arg.split(separator: " ").map(String.init)
        guard let verb = parts.first else { return 0.5 }
        let rest = Array(parts.dropFirst())
        let ex = ExperimentsCenter.shared
        switch verb {
        case "project":
            let p = (rest.joined(separator: " ") as NSString).expandingTildeInPath
            ProjectCenter.shared.adopt(ProjectRef(name: (p as NSString).lastPathComponent, path: p, readOnly: false))
            return 2
        case "select":
            app.main.v2Open(.experiments)
            ex.reload(project: ProjectCenter.shared.current.path)
            if let f = ex.files.first(where: { $0.id == rest.first }) { ex.select(f.path) } else { log("  no experiment \(rest.first ?? "")") }
            return 1
        case "plan": ex.makePlan(); return 6
        case "run": ex.start(); return 2
        case "cell" where rest.count == 2: ex.focus = (rest[0], rest[1]); return 1
        case "router":
            BuildPlacesCenter.shared.binding("train").wrappedValue = .check
            RouterOpenRequest.shared.pending = true
            app.main.v2Open(.train)
            return 2
        case "train":
            TrainRouterCenter.shared.reload(project: ProjectCenter.shared.current.path)
            TrainRouterCenter.shared.train(project: ProjectCenter.shared.current.path)
            log("  " + (TrainRouterCenter.shared.message ?? ""))
            return 1.5
        case "factory" where rest.count == 2:
            let fb = FactoryBuildCenter.shared
            app.main.v2Open(.factory)
            fb.mode = .build
            do {
                let m = fb.attach(try WorkbenchModel.designer(recipe: URL(fileURLWithPath: ProjectCenter.shared.current.path).appendingPathComponent(rest[0]), readOnly: false))
                fb.designer = m; fb.tab = .designer
                let maxY = m.graph.blocks.compactMap { m.layout.positions[$0.id]?.y }.max() ?? 0
                if !m.addPattern(rest[1], at: GraphPoint(x: 80, y: maxY + 180)) { log("  pattern not added: \(m.message ?? "")") }
                m.selection = .of(["model_router"])
                DispatchQueue.main.async { m.fit() }
            } catch { log("  designer: \(error)") }
            return 3
        default:
            log("  bad experiments verb \(verb)")
            return 0.5
        }
    }
}
