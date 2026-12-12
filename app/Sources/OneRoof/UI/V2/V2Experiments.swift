import AppKit
import SwiftUI
import OneRoofWorkbench
import OneRoofCore

// LAB-3007 · The Experiments place (SANDBOX, ⌃⌘M): one step of a system, every request × every model, run by the
// experiment runner (`roof experiment`, LAB-3006). List the experiment files; open one; Plan (the grid, live prices, the
// budget cap); Run (the runner in the background, its progress read from the run folder); the results: each model's
// totals, the quality-per-cost frontier, and the requests × models matrix with invalid outputs apart from fails;
// Export for Train, and Train the router (Train › Router, LAB-3008). The app never computes or invents a result: every
// number is read from the files the runner wrote, and with no run there is an empty state that says what to do.

@MainActor
final class ExperimentsCenter: ObservableObject {
    static let shared = ExperimentsCenter()

    @Published var files: [ExperimentFileInfo] = []
    @Published var selectedPath: String?
    @Published var plan: ExperimentPlan?
    @Published var planError: String?
    @Published var planning = false
    @Published var running = false
    @Published var stage = ""
    @Published var progress: ExperimentProgress?
    @Published var message: String?
    @Published var run: ExperimentRun?
    @Published var results: ExperimentResults?
    /// The matrix cell the person opened: (request, model).
    @Published var focus: (String, String)?
    private var timer: Timer?
    private let io = DispatchQueue(label: "oneroof.experiments", qos: .userInitiated)

    static var dataDir: String { EvalEngine.dataDir }
    static var examples: [String] {
        [AppResources.path(bundled: "examples/proposal-desk/experiments", checkout: "examples/proposal-desk/experiments"),
         AppResources.path(bundled: "evals/experiments", checkout: "app/Resources/evals/experiments")].compactMap { $0 }
    }

    var selected: ExperimentFileInfo? { files.first { $0.path == selectedPath } }

    func reload(project: String) {
        files = ExperimentCatalog.files(projectRoot: project, examples: Self.examples, dataDir: Self.dataDir)
        if selected == nil { selectedPath = files.first?.path }
        loadRun()
    }

    func select(_ path: String) {
        guard path != selectedPath else { return }
        selectedPath = path; plan = nil; planError = nil; message = nil; focus = nil
        loadRun()
    }

    var runFolder: String? { selected.map { ExperimentCatalog.defaultRunFolder(dataDir: Self.dataDir, id: $0.id) } }

    func loadRun() {
        guard let f = runFolder, let r = ExperimentRun.load(f) else { run = nil; results = nil; return }
        run = r; results = ExperimentResults(run: r)
    }

    nonisolated static func call(_ args: [String], timeout: TimeInterval = 900) -> EvalEngine.Output { ExperimentRunner.call(args, timeout: timeout) }

    /// The runner's error, in its own words (`--json` errors are `{"error": …}` on stdout).
    nonisolated static func errorText(_ o: EvalEngine.Output) -> String {
        if let v = try? JSONValue(data: o.stdout), let e = v["error"]?.string { return e }
        let s = o.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? "the runner exited \(o.code)" : String(s.suffix(600))
    }

    func makePlan() {
        guard let f = selected else { return }
        planning = true; planError = nil
        io.async {
            let o = Self.call(ExperimentCommand.plan(f.path), timeout: 120)
            let pl = o.code == 0 ? ExperimentPlan.decode(o.stdout) : nil
            DispatchQueue.main.async {
                self.planning = false
                self.plan = pl
                self.planError = pl == nil ? Self.errorText(o) : nil
            }
        }
    }

    /// Run, then score, then summarise (summary.json for the CLI's readers). Progress is read from runs.jsonl each second.
    func start() {
        guard let f = selected, let out = runFolder, !running else { return }
        running = true; message = nil; stage = "Running"
        let total = (plan?.cells).flatMap { $0 > 0 ? $0 : nil } ?? max(1, f.models.count * f.repeats)
        progress = ExperimentProgress.read(folder: out, total: total)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.progress = ExperimentProgress.read(folder: out, total: total)
                self.loadRun()
            }
        }
        io.async {
            let r = Self.call(ExperimentCommand.run(f.path, out: out))
            var msg: String
            switch r.code {
            case 0: msg = "Run finished."
            case 3: msg = "Stopped at the budget cap: what finished is below. Raise budget.max_usd in the file and Run again to resume."
            case 6: msg = "No key for a model's provider. Add one in Settings › Evals (OpenRouter, or the provider's own), then Run again: \(Self.errorText(r))"
            case 7: msg = "Prices could not be read from OpenRouter, so nothing ran (the runner never runs a model it cannot price): \(Self.errorText(r))"
            default: msg = "The run stopped: \(Self.errorText(r))"
            }
            if FileManager.default.fileExists(atPath: (out as NSString).appendingPathComponent("runs.jsonl")) {
                DispatchQueue.main.async { self.stage = "Scoring" }
                let s = Self.call(ExperimentCommand.score(out), timeout: 600)
                if s.code != 0 && s.code != 3 { msg += " Scoring stopped: \(Self.errorText(s))" }
                _ = Self.call(ExperimentCommand.summary(out), timeout: 120)
            }
            DispatchQueue.main.async {
                self.timer?.invalidate(); self.timer = nil
                self.running = false; self.stage = ""
                self.progress = ExperimentProgress.read(folder: out, total: total)
                self.message = msg
                self.loadRun()
            }
        }
    }

    func exportForTrain() {
        guard let out = runFolder else { return }
        io.async {
            let o = Self.call(ExperimentCommand.export(out), timeout: 120)
            let v = try? JSONValue(data: o.stdout)
            let text = o.code == 0 ? "Exported \(Int(v?["rows"]?.double ?? 0)) rows (request × model) for Train: " + ((v?["files"]?.array ?? []).compactMap(\.string).joined(separator: ", "))
                                   : "Export stopped: \(Self.errorText(o))"
            DispatchQueue.main.async { self.message = text }
        }
    }
}

/// Train › Router asks to open (Experiments → Train the router).
@MainActor
final class RouterOpenRequest: ObservableObject {
    static let shared = RouterOpenRequest()
    /// Set by Experiments; Train's page consumes it when it shows (it may not exist yet).
    @Published var pending = false
}

struct V2ExperimentsPage: View {
    @Environment(\.theme) private var t
    @ObservedObject var center = ExperimentsCenter.shared
    @ObservedObject var projects = ProjectCenter.shared

    var body: some View {
        HStack(spacing: 0) {
            list.resizableColumn(.experimentsList, edge: .trailing)   // LAB-3099
            Rectangle().fill(t.separator.color).frame(width: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let f = center.selected { detail(f) } else { emptyFiles }
                }
                .frame(maxWidth: 1240, alignment: .leading)
                .padding(.horizontal, 24).padding(.vertical, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(t.window.color)
        .onAppear { center.reload(project: projects.current.path) }
        .onChange(of: projects.currentPath) { _, p in center.reload(project: p) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Experiments")
    }

    // MARK: The list

    private var list: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("SANDBOX · COMPARE MODELS ON ONE STEP").ui(10.5, .bold).tracking(0.7).foregroundStyle(t.text3.color)
            Text("Experiments").ui(22, .bold).foregroundStyle(t.text.color).accessibilityAddTraits(.isHeader)
            DesigningPicker()
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(["project", "example", "yours"], id: \.self) { src in
                        let fs = center.files.filter { $0.source == src }
                        if !fs.isEmpty {
                            MicroLabel(src == "project" ? "This project" : src == "example" ? "Examples" : "Yours").padding(.top, 8)
                            ForEach(fs) { f in row(f) }
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            Text("A file is `<name>.experiment.yaml` in the project's experiments/ folder. Schema and an annotated example: `roof experiment help`.")
                .ui(11).foregroundStyle(t.text3.color).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(t.surface.color)
    }

    private func row(_ f: ExperimentFileInfo) -> some View {
        let on = f.path == center.selectedPath
        return Button { center.select(f.path) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(f.title).ui(12.5, .semibold).foregroundStyle(t.text.color).lineLimit(2)
                Text("\(f.taskType) · \(f.models.count) models · \(f.system)").ui(11, mono: true).foregroundStyle(t.text2.color).lineLimit(1)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Radius.row, style: .continuous).fill(on ? t.selection.color : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(f.title), \(f.taskType), \(f.models.count) models")
        .accessibilityAddTraits(on ? [.isSelected, .isButton] : .isButton)
    }

    private var emptyFiles: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("No experiment files yet").ui(20, .semibold).foregroundStyle(t.text.color)
            Text("Write one in the project's experiments/ folder (start from the Proposal desk's classify-request.experiment.yaml), or open the Proposal desk under Designing.")
                .ui(13).foregroundStyle(t.text2.color)
        }
    }

    // MARK: One experiment

    @ViewBuilder private func detail(_ f: ExperimentFileInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(f.title).ui(26, .bold).foregroundStyle(t.text.color).accessibilityAddTraits(.isHeader)
            Text("\(f.system) · step \(f.stepKey) · task type \(f.taskType) · \(f.models.count) models × \(f.repeats) repeats"
                 + (f.incumbent.map { " · incumbent \($0)" } ?? "")).ui(13).foregroundStyle(t.text2.color)
            Text(f.path).ui(11, mono: true).foregroundStyle(t.text3.color).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
        }
        planCard(f)
        if let m = center.message {
            Text(m).ui(12.5).foregroundStyle(t.text.color).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(t.control.color.opacity(0.6)))
        }
        if let r = center.run, let res = center.results, !r.cells.isEmpty {
            resultsView(r, res)
        } else if !center.running {
            noRun(f)
        }
    }

    private func planCard(_ f: ExperimentFileInfo) -> some View {
        StudioCard(title: "Plan", trailing: AnyView(HStack(spacing: 8) {
            RoofButton(center.planning ? "Planning…" : "Plan", .secondary) { center.makePlan() }.fixedSize().disabled(center.planning || center.running)
                .help("Live prices from OpenRouter; no model calls")
            RoofButton(center.running ? "\(center.stage)…" : "Run", .primary) { center.start() }.fixedSize()
                .disabled(center.running || center.plan == nil)
                .help(center.plan == nil ? "Plan first: the run needs the grid and its cost" : "Runs every cell through the experiment runner, under the budget cap")
        })) {
            if let p = center.plan {
                HStack(spacing: 24) {
                    stat("\(p.requests) × \(p.models) × \(p.repeats)", "requests × models × repeats")
                    stat("\(p.cells)", "cells")
                    stat("\(expUSD(p.low)) – \(expUSD(p.high))", "cost estimate")
                    stat(p.maxUSD.map(expUSD) ?? "none", "budget cap")
                    stat(p.budget ?? "unknown", "fits the cap?")
                }
                ForEach(p.rows, id: \.model) { r in
                    HStack {
                        Text(r.model).ui(12, mono: true).foregroundStyle(t.text.color)
                        Spacer()
                        Text("\(r.cells) cells · \(r.low.map(expUSD) ?? "no price") – \(r.high.map(expUSD) ?? "")").ui(12, mono: true).foregroundStyle(t.text2.color)
                    }
                }
                if !p.unpriced.isEmpty { Text("Not priced (the runner refuses them): \(p.unpriced.joined(separator: ", "))").ui(12).foregroundStyle(t.needsText.color) }
                Text("Prices: \(p.pricesSource ?? "unknown"). The cap is hard: the runner reserves each cell's worst case and stops before it could cross.")
                    .ui(11.5).foregroundStyle(t.text3.color)
            } else if let e = center.planError {
                Text(e).ui(12).foregroundStyle(t.needsText.color).textSelection(.enabled)
            } else {
                Text("Plan reads live prices and shows the grid and its cost before anything runs.").ui(12.5).foregroundStyle(t.text2.color)
            }
            if center.running, let pr = center.progress {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: pr.fraction).tint(t.accent.color)
                    Text("\(center.stage): \(pr.done) of \(pr.total) cells · \(pr.errors) with errors · \(expUSD(pr.spent)) spent")
                        .ui(12, mono: true).foregroundStyle(t.text2.color)
                }
                .accessibilityElement(children: .combine)
            }
            Text(ExperimentCommand.shell(["run", f.path, "--parallel", "4"])).ui(11, mono: true).foregroundStyle(t.text3.color)
                .textSelection(.enabled).lineLimit(1).truncationMode(.middle)
        }
    }

    private func noRun(_ f: ExperimentFileInfo) -> some View {
        StudioCard(title: "Results") {
            Text("No run yet").ui(17, .semibold).foregroundStyle(t.text.color)
            Text("Press Plan, then Run. The models are called through your keys in Settings › Evals (an OpenRouter key covers every model here); with no key the runner stops and says which. Nothing here is computed by One Roof: the matrix appears as the runner writes each cell.")
                .ui(12.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Results

    @ViewBuilder private func resultsView(_ r: ExperimentRun, _ res: ExperimentResults) -> some View {
        StudioCard(title: "Results · \(r.cells.count) of \(r.expectedCells) cells · \(r.scoredCount) scored",
                   trailing: AnyView(HStack(spacing: 8) {
                       if r.isMock { StudioBadge(text: "mock models") }
                       RoofButton("Export for Train", .secondary) { center.exportForTrain() }.fixedSize().disabled(r.scoredCount == 0 || center.running)
                       RoofButton("Train the router", .primary) {
                           BuildPlacesCenter.shared.binding("train").wrappedValue = .check
                           RouterOpenRequest.shared.pending = true
                           (NSApp.keyWindow?.windowController as? MainWindowController)?.v2Open(.train)
                       }.fixedSize().disabled(r.scoredCount == 0 || r.isMock).help(r.isMock ? "Mock models teach a router nothing" : "Train › Router")
                   })) {
            if r.isMock { Text("Every model in this run is a free offline stand-in (mock/…): the numbers test the file, not the models.").ui(12).foregroundStyle(t.needsText.color) }
            totalsTable(res)
        }
        StudioCard(title: "Quality per cost · the frontier") { FrontierChart(totals: res.totals) }
        StudioCard(title: "Requests × models · pass rate and cost per cell; invalid apart from fails") { matrix(res) }
        if let (rq, m) = center.focus { focusCard(r, rq, m) }
    }

    private func totalsTable(_ res: ExperimentResults) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 0) {
                head("Model", w: 320, left: true); head("Pass"); head("Invalid"); head("Fail"); head("Mean $"); head("Total $"); head("p50 s"); head("Frontier")
            }
            ForEach(res.totals, id: \.model) { m in
                HStack(spacing: 0) {
                    Text(m.model).ui(12, mono: true).foregroundStyle(t.text.color).frame(width: 320, alignment: .leading).lineLimit(1)
                    num(m.cell.passRate.map(expPct) ?? "—")
                    num("\(m.cell.invalid)", tone: m.cell.invalid > 0 ? t.needsText.color : nil)
                    num("\(m.cell.failed)")
                    num(expUSD(m.cell.meanCost)); num(expUSD(m.cell.costSum))
                    num(m.p50Latency.map { String(format: "%.1f", $0) } ?? "—")
                    num(m.onFrontier ? "◆" : "")
                }
                .accessibilityElement(children: .combine)
            }
            Text("Pass rate counts an invalid output as not passed. Invalid: the call failed or the output failed a validity check (not a usable answer). Fail: a usable answer that a quality check rejected.")
                .ui(11.5).foregroundStyle(t.text3.color).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
        }
    }

    private func matrix(_ res: ExperimentResults) -> some View {
        ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 2) {
                    Text("request").ui(11, .semibold).foregroundStyle(t.text3.color).frame(width: 150, alignment: .leading)
                    ForEach(res.models, id: \.self) { m in
                        Text(m.split(separator: "/").last.map(String.init) ?? m).ui(10.5, .semibold, mono: true).foregroundStyle(t.text2.color)
                            .frame(width: 128).lineLimit(1).help(m)
                    }
                }
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(res.requests, id: \.id) { rq in
                        HStack(spacing: 2) {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(rq.id).ui(11.5, .semibold, mono: true).foregroundStyle(t.text.color)
                                Text(rq.kind).ui(10).foregroundStyle(t.text3.color).lineLimit(1)
                            }.frame(width: 150, alignment: .leading)
                            ForEach(res.models, id: \.self) { m in matrixCell(res.cell(rq.id, m), rq.id, m) }
                        }
                    }
                }
            }
        }
    }

    private func matrixCell(_ c: MatrixCell?, _ rq: String, _ m: String) -> some View {
        let rate = c?.passRate
        let fill: Color = rate == nil ? t.control.color.opacity(0.4) : t.diffAddText.color.opacity(0.08 + 0.42 * (rate ?? 0))
        return Button { center.focus = (rq, m) } label: {
            HStack(spacing: 4) {
                Text(rate.map(expPct) ?? (c == nil ? "" : "…")).ui(11.5, .semibold, mono: true).foregroundStyle(t.text.color)
                if let c, c.invalid > 0 {
                    Text("\(c.invalid) inv").ui(9.5, .bold, mono: true).foregroundStyle(t.needsText.color)
                        .padding(.horizontal, 3).overlay(RoundedRectangle(cornerRadius: 3).stroke(t.needsText.color, lineWidth: 1))
                }
                Spacer(minLength: 0)
                Text(c.map { expUSD($0.meanCost) } ?? "").ui(9.5, mono: true).foregroundStyle(t.text2.color)
            }
            .padding(.horizontal, 6).frame(width: 128, height: 30)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(fill))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(rq), \(m): \(rate.map(expPct) ?? "not scored") pass, \(c?.invalid ?? 0) invalid, \(c?.failed ?? 0) failed")
    }

    private func focusCard(_ r: ExperimentRun, _ rq: String, _ m: String) -> some View {
        StudioCard(title: "\(rq) × \(m)", trailing: AnyView(RoofButton("Close", .plain) { center.focus = nil }.fixedSize())) {
            ForEach(r.cells.filter { $0.requestId == rq && $0.model == m }, id: \.cell) { c in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("repeat \(c.repeatIndex)").ui(11.5, mono: true).foregroundStyle(t.text2.color).frame(width: 70, alignment: .leading)
                    Text(c.pass == nil ? "not scored" : c.isInvalid ? "INVALID" : (c.pass! ? "PASS" : "FAIL")).ui(11.5, .bold, mono: true)
                        .foregroundStyle(c.isInvalid ? t.needsText.color : (c.pass == true ? t.diffAddText.color : t.diffDelText.color)).frame(width: 70, alignment: .leading)
                    Text("\(expUSD(c.costUSD)) · \(String(format: "%.1f", c.latency)) s").ui(11.5, mono: true).foregroundStyle(t.text2.color)
                    if let why = c.invalidReason { Text(why).ui(11.5).foregroundStyle(t.text2.color).lineLimit(2) }
                }
            }
            Text("Each answer is in runs.jsonl and each verdict with its reason in scores.jsonl: \(r.folder)").ui(11, mono: true).foregroundStyle(t.text3.color)
                .textSelection(.enabled)
        }
    }

    // MARK: Small parts

    private func stat(_ v: String, _ k: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(v).ui(15, .semibold, mono: true).foregroundStyle(t.text.color)
            Text(k).ui(11).foregroundStyle(t.text3.color)
        }
    }
    private func head(_ s: String, w: CGFloat = 78, left: Bool = false) -> some View {
        Text(s).ui(11, .semibold).foregroundStyle(t.text3.color).frame(width: w, alignment: left ? .leading : .trailing)
    }
    private func num(_ s: String, tone: Color? = nil) -> some View {
        Text(s).ui(12, mono: true).foregroundStyle(tone ?? t.text.color).frame(width: 78, alignment: .trailing)
    }
}

func expUSD(_ x: Double) -> String { x == 0 ? "$0" : x < 0.01 ? String(format: "$%.5f", x) : String(format: "$%.3f", x) }
func expPct(_ x: Double) -> String { String(format: "%.0f%%", x * 100) }

/// Quality (pass rate) against mean cost per call, one dot per model; the frontier joined, cheapest first.
struct FrontierChart: View {
    @Environment(\.theme) private var t
    let totals: [ModelTotals]

    var body: some View {
        let pts = totals.compactMap { m in m.cell.passRate.map { (m.model, m.cell.meanCost, $0, m.onFrontier) } }
        VStack(alignment: .leading, spacing: 6) {
            if pts.isEmpty {
                Text("Nothing scored yet.").ui(12.5).foregroundStyle(t.text2.color)
            } else {
                ZoomableContainer(id: "experiments.frontier", tokens: t) {
                    GeometryReader { g in
                        let maxC = max(pts.map(\.1).max() ?? 0, 1e-9) * 1.1
                        let w = g.size.width - 60, h = g.size.height - 30
                        let at = { (c: Double, q: Double) -> CGPoint in CGPoint(x: 50 + w * CGFloat(c / maxC), y: 8 + h * CGFloat(1 - q)) }
                        ZStack(alignment: .topLeading) {
                            Path { p in p.move(to: CGPoint(x: 50, y: 8)); p.addLine(to: CGPoint(x: 50, y: 8 + h)); p.addLine(to: CGPoint(x: 50 + w, y: 8 + h)) }
                                .stroke(t.separator.color, lineWidth: 1)
                            Path { p in
                                let f = pts.filter(\.3).sorted { $0.1 < $1.1 }
                                for (i, x) in f.enumerated() { i == 0 ? p.move(to: at(x.1, x.2)) : p.addLine(to: at(x.1, x.2)) }
                            }.stroke(t.accent.color, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                            // LAB-3103: each name placed clear of the others (two models of about the same cost and pass rate
                            // drew their names on top of each other).
                            let names = pts.map { $0.0.split(separator: "/").last.map(String.init) ?? $0.0 }
                            let spots = ChartLabels.place(pts.indices.map { i in
                                let c = at(pts[i].1, pts[i].2)
                                return (x: Double(c.x), y: Double(c.y), width: Double(names[i].count) * 6.4 + 2, height: 13)
                            }, maxX: Double(g.size.width))
                            ForEach(pts.indices, id: \.self) { i in
                                let x = pts[i], c = at(x.1, x.2), w = CGFloat(names[i].count) * 6.4 + 2
                                Circle().fill(x.3 ? t.accent.color : t.text3.color).frame(width: 9, height: 9).position(c)
                                Text(names[i]).ui(10.5, mono: true).foregroundStyle(t.text.color)
                                    .fixedSize().position(x: CGFloat(spots[i].x) + w / 2, y: CGFloat(spots[i].y) + 6.5)
                            }
                            Text("100%").ui(10).foregroundStyle(t.text3.color).position(x: 26, y: 8)
                            Text("0%").ui(10).foregroundStyle(t.text3.color).position(x: 26, y: 8 + h)
                            Text("mean cost per call → \(expUSD(maxC))").ui(10).foregroundStyle(t.text3.color).fixedSize().position(x: 50 + w - 70, y: h + 22)
                        }
                    }
                    .frame(height: 220)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Frontier: " + pts.filter(\.3).map { "\($0.0) \(expPct($0.2)) at \(expUSD($0.1))" }.joined(separator: "; "))
                Text("Up and to the left is better. A model on the dashed line is beaten by no other on both pass rate and cost.").ui(11.5).foregroundStyle(t.text3.color)
            }
        }
    }
}
