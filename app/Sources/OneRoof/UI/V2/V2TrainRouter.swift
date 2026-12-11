import AppKit
import SwiftUI
import OneRoofCore

// LAB-3008 · Train › Router: the router model v0, trained from the open project's experiment runs (Experiments place,
// LAB-3007). The router per step (every candidate with its evidence and state, and the model it picks now), the exam
// against baselines (always-cheapest, always-strongest, the fixed rule, the oracle; regret; leave one kind out), and the
// fitness record (every state move). Training is code over the runner's files; nothing is estimated or invented.

@MainActor
final class TrainRouterCenter: ObservableObject {
    static let shared = TrainRouterCenter()
    @Published var runs: [ExperimentRun] = []
    @Published var router: RouterModelV0?
    @Published var exams: [RouterExamReport] = []
    @Published var folder = ""
    @Published var message: String?
    @Published var thresholds = RouterThresholds()

    /// The project's system id (system.yaml `id`), to pick its runs.
    static func systemId(_ root: String) -> String? {
        let p = (root as NSString).appendingPathComponent("system.yaml")
        return (try? String(contentsOfFile: p, encoding: .utf8)).flatMap { try? ProjectYAML.parse($0) }?["id"]?.string
    }

    func reload(project: String) {
        let sys = Self.systemId(project)
        runs = ExperimentCatalog.runFolders(dataDir: EvalEngine.dataDir).compactMap(ExperimentRun.load)
            .filter { !$0.isMock && $0.scoredCount > 0 && (sys == nil || $0.system == sys) }
        folder = RouterStore.folder(projectRoot: project, dataDir: EvalEngine.dataDir)
        router = RouterStore.load(folder)
        exams = RouterStore.loadExam(folder)
        thresholds = RouterThresholds.load(projectRoot: project)
    }

    func train(project: String) {
        do {
            let (r, e, f) = try RouterStore.trainAndSave(runs: runs, projectRoot: project, dataDir: EvalEngine.dataDir)
            router = r; exams = e; folder = f
            message = "Trained on \(runs.count) run\(runs.count == 1 ? "" : "s") (\(runs.reduce(0) { $0 + $1.scoredCount }) scored cells); written to \(RouterStore.routerPath(f))."
        } catch {
            message = "Not saved: \(error.localizedDescription)"
        }
    }
}

struct TrainRouterView: View {
    @Environment(\.theme) private var t
    @ObservedObject var center = TrainRouterCenter.shared
    @ObservedObject var projects = ProjectCenter.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Which model should play each step, and is that better than a fixed choice?").ui(26, .bold).foregroundStyle(t.text.color)
            Text("A router per step, trained on Experiments' runs. The rule: hard filters (state eligible or canary; an invalid output counts against a model) → Wilson lower bound rank → cost → latency; no model admitted → the incumbent. Promotion: canary n ≥ \(center.thresholds.canaryN) and LCB ≥ \(fmt(center.thresholds.canaryLCB)); eligible n ≥ \(center.thresholds.eligibleN) and LCB ≥ \(fmt(center.thresholds.eligibleLCB)); demoted below \(fmt(center.thresholds.demoteBelow)) (from \(center.thresholds.source)).")
                .ui(13).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 900, alignment: .leading)
            sources
            if let m = center.message { Text(m).ui(12.5).foregroundStyle(t.text.color).textSelection(.enabled) }
            if let r = center.router {
                ForEach(r.steps, id: \.step) { s in stepCard(r, s) }
                ForEach(center.exams, id: \.step) { e in examCard(e) }
                fitnessCard(r)
            } else {
                StudioCard(title: "Router") {
                    Text("No router yet").ui(17, .semibold).foregroundStyle(t.text.color)
                    Text(center.runs.isEmpty ? "Run an experiment on this project's step in Experiments (⌃⌘M) first: the router learns only from scored runs, never from mock models."
                                             : "Press Train the router: it reads the runs above and writes router.json and its exam.")
                        .ui(12.5).foregroundStyle(t.text2.color)
                }
            }
        }
        .onAppear { center.reload(project: projects.current.path) }
        .onChange(of: projects.currentPath) { _, p in center.reload(project: p) }
    }

    private var sources: some View {
        StudioCard(title: "Training data · \(center.runs.count) experiment run\(center.runs.count == 1 ? "" : "s")", trailing: AnyView(HStack(spacing: 8) {
            RoofButton("Open Experiments", .secondary) { (NSApp.keyWindow?.windowController as? MainWindowController)?.v2Open(.experiments) }.fixedSize()
            RoofButton("Train the router", .primary) { center.train(project: projects.current.path) }.fixedSize()
                .disabled(center.runs.isEmpty).help(center.runs.isEmpty ? "No scored run for this project yet" : "Train, examine, and write router.json")
        })) {
            ForEach(center.runs, id: \.folder) { r in
                HStack {
                    Text(r.title).ui(12.5, .semibold).foregroundStyle(t.text.color)
                    Text("step \(r.stepKey) · \(r.taskType) · \(r.scoredCount) scored cells · \(r.models.count) models").ui(12, mono: true).foregroundStyle(t.text2.color)
                    Spacer()
                }
            }
            Text("Saved in \(center.folder)").ui(11, mono: true).foregroundStyle(t.text3.color).textSelection(.enabled)
        }
    }

    private func stepCard(_ r: RouterModelV0, _ s: RouterStep) -> some View {
        let d = r.decide(step: s.step)
        return StudioCard(title: "Router · step \(s.step) · \(s.taskType) · trained \(r.trainedAt)") {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Picks").ui(12).foregroundStyle(t.text3.color)
                Text(d.model).ui(15, .semibold, mono: true).foregroundStyle(t.text.color)
                if d.fallback { StudioBadge(text: "incumbent") }
            }
            Text(d.why).ui(12.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 0) {
                h("Model", 300, true); h("State"); h("n"); h("Passed"); h("Invalid"); h("LCB"); h("Mean $"); h("p50 s")
            }.padding(.top, 6)
            ForEach(s.candidates.sorted { $0.lcb > $1.lcb }, id: \.model) { c in
                HStack(spacing: 0) {
                    Text((c.model == d.model ? "▸ " : "  ") + c.model).ui(12, mono: true).foregroundStyle(t.text.color).frame(width: 300, alignment: .leading).lineLimit(1)
                    v(c.state.rawValue.uppercased(), tone: c.state == .eligible ? t.diffAddText.color : c.state == .demoted ? t.diffDelText.color : nil)
                    v("\(c.n)"); v("\(c.passes)"); v("\(c.invalid)", tone: c.invalid > 0 ? t.needsText.color : nil)
                    v(fmt(c.lcb)); v(expUSD(c.meanCost)); v(String(format: "%.2f", c.medianLatency))
                }
                .accessibilityElement(children: .combine)
            }
            Text("Incumbent: \(s.incumbent)").ui(11.5).foregroundStyle(t.text3.color)
        }
    }

    private func examCard(_ e: RouterExamReport) -> some View {
        StudioCard(title: "Exam · step \(e.step) · leave one kind out (\(e.folds.count) folds)") {
            HStack(spacing: 0) { h("Policy", 220, true); h("Quality", 90); h("Cost / request", 120); h("Regret", 90); h("Extra cost", 110); h("Invalid", 80); h("Chose", 260, true) }
            ForEach(e.rows, id: \.policy) { row in
                HStack(spacing: 0) {
                    Text(row.policy).ui(12.5, row.policy == "router" ? .semibold : .regular).foregroundStyle(t.text.color).frame(width: 220, alignment: .leading)
                    v(expPct(row.quality), w: 90); v(expUSD(row.cost), w: 120); v(String(format: "%+.1f pts", -row.regret * 100), w: 90)
                    v(expUSD(row.extraCost), w: 110); v(expPct(row.invalidRate), w: 80)
                    Text(Set(row.choices.values).sorted().map { $0.split(separator: "/").last.map(String.init) ?? $0 }.joined(separator: ", "))
                        .ui(11, mono: true).foregroundStyle(t.text2.color).frame(width: 260, alignment: .leading).lineLimit(1).padding(.leading, 12)
                }
                .accessibilityElement(children: .combine)
            }
            Text(e.note).ui(11.5).foregroundStyle(t.text3.color).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func fitnessCard(_ r: RouterModelV0) -> some View {
        StudioCard(title: "Fitness record · \(r.fitness.count) state moves") {
            if r.fitness.isEmpty { Text("No state has moved yet.").ui(12.5).foregroundStyle(t.text2.color) }
            ForEach(Array(r.fitness.enumerated().reversed()), id: \.offset) { _, m in
                HStack(spacing: 10) {
                    Text(m.at).ui(11, mono: true).foregroundStyle(t.text3.color).frame(width: 170, alignment: .leading)
                    Text(m.model).ui(12, mono: true).foregroundStyle(t.text.color).frame(width: 300, alignment: .leading).lineLimit(1)
                    Text("\(m.from.rawValue) → \(m.to.rawValue)").ui(12, .semibold).foregroundStyle(t.text.color).frame(width: 150, alignment: .leading)
                    Text(m.why).ui(12).foregroundStyle(t.text2.color)
                }
            }
        }
    }

    private func h(_ s: String, _ w: CGFloat = 76, _ left: Bool = false) -> some View {
        Text(s).ui(11, .semibold).foregroundStyle(t.text3.color).frame(width: w, alignment: left ? .leading : .trailing)
    }
    private func v(_ s: String, w: CGFloat = 76, tone: Color? = nil) -> some View {
        Text(s).ui(12, mono: true).foregroundStyle(tone ?? t.text.color).frame(width: w, alignment: .trailing)
    }
    private func fmt(_ x: Double) -> String { String(format: "%.2f", x) }
}
