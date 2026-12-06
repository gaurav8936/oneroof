import XCTest
import SwiftUI
import AppKit
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-2524 · LAB-2624 – LAB-2627 · LAB-2651 · LAB-2689 · V2 F6 · the build workbenches as the person sees them: the
/// golden set builder (bars re-scored by dragging, sources, the judge), the training pipeline (a real CPU run plugged
/// into the emulator, C17's refusal in the help line), the package composer (both gates on a stand-in real-mode run,
/// mocks refused, What changed from GraphDiff), the exam-run workbench, and the Emulator place's Build mode (the system
/// map under the place header). Snapshots, light and dark, go to `app/build/test-artifacts/f6/` (gitignored).
@MainActor
final class F6BuildViewTests: XCTestCase {
    static var out: URL {
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/test-artifacts/f6")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static var reference: String { WorkbenchSnapshotTests.reference }

    var tmp = ""
    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("f6v-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    func acmeCopy() throws -> String {
        let p = tmp + "/acme-\(UUID().uuidString.prefix(6))"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: p)
        let sys = p + "/system.yaml"
        let text = try String(contentsOfFile: sys, encoding: .utf8).replacingOccurrences(of: "\"read_only\": true", with: "\"read_only\": false")
        try text.write(toFile: sys, atomically: true, encoding: .utf8)
        return p
    }

    static var python: Bool { (try? Process.run(URL(fileURLWithPath: "/usr/bin/env"), arguments: ["python3", "-c", "1"])) != nil }

    @discardableResult
    func render<V: View>(_ v: V, _ size: CGSize, _ name: String) throws -> CGImage {
        let r = ImageRenderer(content: v.frame(width: size.width, height: size.height))
        r.scale = 2
        let img = try XCTUnwrap(r.cgImage, "rendered \(name)")
        let rep = NSBitmapImageRep(cgImage: img)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: Self.out.appendingPathComponent(name + ".png"))
        var seen = Set<UInt32>()
        for y in stride(from: 0, to: rep.pixelsHigh, by: max(1, rep.pixelsHigh / 60)) {
            for x in stride(from: 0, to: rep.pixelsWide, by: max(1, rep.pixelsWide / 60)) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                seen.insert(UInt32(c.redComponent * 31) << 10 | UInt32(c.greenComponent * 31) << 5 | UInt32(c.blueComponent * 31))
            }
        }
        XCTAssertGreaterThan(seen.count, 8, "\(name) is not blank")
        return img
    }

    /// The place page as the app draws it: the header over the workbench.
    func page<C: View>(_ place: String, _ tabs: [String], _ tab: String, _ theme: ThemeName, @ViewBuilder _ content: () -> C) -> some View {
        let t = theme.tokens
        return VStack(spacing: 0) {
            BuildPlaceHeader(place: place, mode: .constant(.build), tabs: tabs, tab: .constant(tab), interactive: false) {
                HStack(spacing: 14) {
                    Text("DESIGNING  Acme 2015 · my copy ▾").wbFont(12, .semibold).foregroundStyle(t.text.color)
                    Text("RUNNING ON ● Emulator · 127.0.0.1:8115 ▾").wbFont(12, .semibold).foregroundStyle(t.text.color)
                }
            }
            content()
        }
        .environment(\.wbTheme, t)
        .background(t.window.color)
    }

    static let size = CGSize(width: 1440, height: 1000)
    func fit(_ wb: WorkbenchModel, panel: Double = 0) {
        wb.viewport = CGSize(width: 1440 - 232 - 300, height: 1000 - 92 - 46 - 40 - 48 - panel)
        wb.fit()
    }

    // MARK: Golden set builder (LAB-2624, LAB-2625)

    func testDraggingABarReScoresOnTheCanvasAndAnnouncesIt() {
        let m = GoldenSetBuilderModel(design: F6Example.design())
        XCTAssertEqual(m.workbench.states[GoldenSetDesign.barBlockId("citation_proved")], .wait)
        XCTAssertEqual(m.tone, .warning)
        m.setBar("citation_proved", 0.93)
        XCTAssertEqual(m.workbench.states[GoldenSetDesign.barBlockId("citation_proved")], .lit)
        XCTAssertEqual(m.workbench.announcements.last, "citation proved: passes")
        XCTAssertEqual(m.tone, .running)
        XCTAssertEqual(m.workbench.graph.block(GoldenSetDesign.barBlockId("citation_proved"))?.label, "citation proved ≥ 0.93")
        m.setBar("material_recall", 0.96)
        XCTAssertEqual(m.tone, .problem)
        XCTAssertEqual(m.workbench.announcements.last, "material recall: fails")
    }

    func testTheCanvasStructureIsTheFileNotAHandWiring() {
        let m = GoldenSetBuilderModel(design: F6Example.design())
        let wb = m.workbench
        wb.selection = .block(GoldenSetDesign.barBlockId("citation_proved"))
        wb.deleteSelection()
        XCTAssertNotNil(wb.graph.block(GoldenSetDesign.barBlockId("citation_proved")), "the canvas refuses a hand delete")
        m.remove(GoldenSetDesign.barBlockId("citation_proved"))
        XCTAssertNil(m.workbench.graph.block(GoldenSetDesign.barBlockId("citation_proved")), "the inspector removes it from the design")
        m.addSource(.benchmark)
        XCTAssertEqual(m.workbench.selection, .block("source.benchmark"))
        m.addBar("judge_agreement")
        XCTAssertNotNil(m.workbench.graph.block("judge"), "the judge grader block")
        XCTAssertEqual(m.design.judge?.line, "no item graded by both the judge and a person yet · n = 0")
        // The reference refuses a freeze; the example has no project.
        XCTAssertNil(m.freeze())
        XCTAssertEqual(m.message, "Open a project to freeze a golden set.")
    }

    func testGoldenSetBuilderSnapshots() throws {
        for theme in [ThemeName.daylight, .midnight] {
            let s = theme.isDark ? "dark" : "light"
            let m = GoldenSetBuilderModel(design: F6Example.design())
            fit(m.workbench, panel: 230)
            try render(page("Evals", ["Golden set builder", "Exam runs"], "Golden set builder", theme) { GoldenSetBuilderView(model: m, theme: theme, snapshot: true) },
                       Self.size, "f6-evals-golden-set-\(s)")
            // The judge grader block, its agreement with n, selected.
            var d = F6Example.design()
            d.judge = F6Example.judge()
            let j = GoldenSetBuilderModel(design: d)
            j.workbench.selection = .block(GoldenSetDesign.barBlockId("judge_agreement"))
            fit(j.workbench, panel: 270)
            try render(page("Evals", ["Golden set builder", "Exam runs"], "Golden set builder", theme) { GoldenSetBuilderView(model: j, theme: theme, snapshot: true) },
                       Self.size, "f6-evals-judge-\(s)")
        }
    }

    func testAcmeDocketsOnTheEmulatorInTheBuilder() throws {
        let p = try acmeCopy()
        let e = EmulatorEngine(project: try SystemProject.load(p), stateDir: nil)
        let m = try XCTUnwrap(GoldenSetBuilderModel(project: p, set: "dockets", readOnly: false, engine: e))
        XCTAssertNil(m.dataTag, "the person's own project is not example data")
        XCTAssertTrue(m.design.measuredFrom?.hasPrefix("emulator (mock)") == true)
        let rel = m.freeze()
        XCTAssertEqual(rel, "evals/frozen/dockets.v1.yaml")
        XCTAssertEqual(m.workbench.title, "evals/dockets.v2")
    }

    // MARK: Exam runs (LAB-2651)

    func testExamRunsWorkbenchRunsByHandAndSnapshots() throws {
        let p = try acmeCopy()
        let e = EmulatorEngine(project: try SystemProject.load(p), stateDir: nil)
        var plan = ExamRunPlan.load(project: p)
        plan.versions.insert(.init(kind: .model, name: "matcher v2"), at: 0)
        plan.pairs = ["dockets": ["model:matcher v2", "package:acme-2015 2015.1"], "documents": ["package:acme-2015 2015.1"], "intents": ["package:acme-2015 2015.1"]]
        let m = ExamRunsModel(plan: plan, project: p, readOnly: false, engine: e)
        let rs = m.fire(.manual(setId: "dockets", versionId: nil), trigger: "manual")
        XCTAssertEqual(rs.count, 2)
        XCTAssertTrue(m.message?.contains("mock: they rehearse, never promote") == true, m.message ?? "")
        XCTAssertTrue(FileManager.default.fileExists(atPath: p + "/" + ExamRunPlan.file))
        m.addTrigger(.onVerdicts)
        XCTAssertNotNil(m.workbench.graph.block("trigger.on_verdicts"))
        for theme in [ThemeName.daylight, .midnight] {
            fit(m.workbench)
            try render(page("Evals", ["Golden set builder", "Exam runs"], "Exam runs", theme) { ExamRunsView(model: m, theme: theme, snapshot: true) },
                       Self.size, "f6-evals-exam-runs-\(theme.isDark ? "dark" : "light")")
        }
    }

    // MARK: Training pipeline (LAB-2626)

    func testTheRestrictedDatasetIsRefusedInTheHelpLine() throws {
        let m = TrainingPipelineModel(pipeline: TrainingPipeline.load(project: Self.reference), project: nil, readOnly: false)
        m.remove(dataset: "record_export"); m.remove(dataset: "label_next")
        m.move(to: "hostedGPU")
        XCTAssertNil(m.message)
        XCTAssertEqual(m.pipeline.zone, "hostedGPU")
        m.add(PipelineDataset(id: "customer_cases", kind: .recordExport, name: "customer-cases", dataClass: "restricted", items: 80))
        XCTAssertTrue(m.message?.hasPrefix("C17 refuses: training job") == true, m.message ?? "")
        XCTAssertNil(m.workbench.graph.block("data.customer_cases"))
        XCTAssertEqual(m.workbench.announcements.last, m.message)
        m.move(to: "customer")
        m.add(PipelineDataset(id: "customer_cases", kind: .recordExport, name: "customer-cases", dataClass: "restricted", items: 80))
        XCTAssertNotNil(m.workbench.graph.block("data.customer_cases"))
        XCTAssertEqual(m.workbench.graph.frame("zone:compute")?.properties["title"]?.string, "COMPUTE · INSIDE THE CUSTOMER · CUSTOMER")
    }

    func testThePipelineRunsOnCPUPlugsIntoTheEmulatorAndSnapshots() throws {
        try XCTSkipUnless(Self.python, "python3 is not on this Mac")
        let p = try acmeCopy()
        let e = EmulatorEngine(project: try SystemProject.load(p), stateDir: nil)
        let m = TrainingPipelineModel(pipeline: TrainingPipeline.load(project: p), project: p, readOnly: false, engine: e, dataTag: nil)
        m.run(sync: true)
        let r = try XCTUnwrap(m.lastRun)
        XCTAssertNil(r.refused, r.refused ?? "")
        XCTAssertEqual(m.headline, "Last run passed")
        XCTAssertTrue(m.line.contains("registered matcher v2 · plugged into the emulator"), m.line)
        XCTAssertEqual(m.workbench.states["plug"], .lit)
        XCTAssertEqual(e.call("GET", "/emulator/status")["modes"]?["matcher"]?.string, "plug-in · command")
        for theme in [ThemeName.daylight, .midnight] {
            m.workbench.selection = .block("method")
            fit(m.workbench)
            try render(page("Train", ["Pipeline", "Compare", "Registry"], "Pipeline", theme) { TrainingPipelineView(model: m, theme: theme, snapshot: true) },
                       Self.size, "f6-train-pipeline-\(theme.isDark ? "dark" : "light")")
        }
        m.workbench.selection = .frame("zone:compute")
        try render(page("Train", ["Pipeline", "Compare", "Registry"], "Pipeline", .daylight) { TrainingPipelineView(model: m, theme: .daylight, snapshot: true) },
                   Self.size, "f6-train-zones-light")
    }

    // MARK: Package composer (LAB-2627)

    func composerProject() throws -> String {
        let p = try acmeCopy()
        var manifest = try XCTUnwrap(SystemProjectChecks.read(p, "package/manifest.yaml"))
        // adversarial_held 1.0 is the every-item rule (D93, LAB-2736): 500/500 passes, as Acme's own manifest says.
        manifest = manifest.setting(["version": "0.5.0", "evals": .object(["intents": .object(["intent_out_of_scope_recall": 0.99, "intent_restricted_recall": 0.99]),
                                                                          "dockets": .object(["docket_f1": 0.85]),
                                                                          "documents": .object(["key_field_hallucination_max": 0.01, "adversarial_held": 1.0])])])
        try BuildPlaceFiles.write(manifest.setting(["version": "0.4.0"]), project: p, rel: "package/manifest.yaml")
        let reg = PipelineRunner.registry(project: p)
        reg.register(name: "matcher", artifact: "models.yaml:ed-minilm-l6-3way@int8-23MB", dataset: nil, job: nil, exams: [:])
        try PackageComposer.load(project: p).compose(project: p, at: Date(timeIntervalSince1970: 1_000))
        reg.register(name: "matcher", artifact: "train/models/matcher-v2/weights.json", dataset: nil, job: "matcher-v2", exams: [:])
        let url = URL(fileURLWithPath: p + "/recipes/docket-change-to-action.yaml")
        try (try String(contentsOf: url, encoding: .utf8)).replacingOccurrences(of: "\"version\": 1,", with: "\"version\": 2,").write(to: url, atomically: true, encoding: .utf8)
        try BuildPlaceFiles.write(manifest, project: p, rel: "package/manifest.yaml")
        // Trials T7: v2 of the docket recipe is pinned in the rig (X11) and r01 expects it (its routed_to probe), as a
        // team would do with the bump; then the Ship-gate set passes in real mode on stand-in slots (3× each), so the
        // third gate opens too.
        let rigURL = URL(fileURLWithPath: p + "/trials/rig.yaml")
        var rig = try JSONValue(data: Data(contentsOf: rigURL))
        let pins: [JSONValue] = (rig["places"]?["recipes"]?.array ?? []).map { r in r["id"]?.string == "docket-change-to-action" ? r.setting(["version": 2]) : r }
        rig = rig.setting(["places": (rig["places"] ?? .object([:])).setting(["recipes": .array(pins)])])
        try JSONSerialization.data(withJSONObject: rig.any, options: [.prettyPrinted, .sortedKeys]).write(to: rigURL)
        let r01 = URL(fileURLWithPath: p + "/trials/scenarios/r01-go166-rule-change.yaml")
        try (try String(contentsOf: r01, encoding: .utf8)).replacingOccurrences(of: "docket-change-to-action@1", with: "docket-change-to-action@2")
            .write(to: r01, atomically: true, encoding: .utf8)
        let sp = try SystemProject.load(p)
        let all = ScenarioCodec.load(sp).scenarios
        let set = try XCTUnwrap(ShipGateSet.load(sp, scenarios: all))
        let res = RealModeRunner(project: sp, mode: .real, plan: RealSlotPlan.standIns(project: sp)).run(all.filter { set.members.contains($0.id) })
        var f = RealPassFile.load(p)
        f.record(res.suite, project: sp, run: 1, standIn: true)
        try f.save(p)
        return p
    }

    func testAPackagePassesBothGatesAndPromotesAndMocksNeverDo() throws {
        let p = try composerProject()
        let mock = PackageComposerModel(composer: PackageComposer.load(project: p, evidence: F6Example.evidence(mode: "emulator (mock)")), project: p, readOnly: false, dataTag: nil)
        XCTAssertEqual(mock.composer.runHeadline, "Not ready")
        mock.promote(.staging)
        XCTAssertTrue(mock.message?.hasPrefix("Not promoted:") == true, mock.message ?? "")
        let m = PackageComposerModel(composer: PackageComposer.load(project: p, evidence: F6Example.evidence()), project: p, readOnly: false, dataTag: nil)
        XCTAssertEqual(m.composer.runHeadline, "Ready to promote")
        XCTAssertEqual(m.workbench.states["gate.exam"], .lit)
        XCTAssertEqual(m.workbench.states["gate.package"], .lit)
        XCTAssertEqual(m.workbench.states["target.customer-vm"], .dim)
        XCTAssertEqual(m.composer.changes.first { $0.name == "matcher" }?.line, "v1 → v2")
        m.promote(.staging)
        XCTAssertEqual(m.message, "Promoted 0.5.0 to staging.")
        XCTAssertNil(m.workbench.states["target.customer-vm"], "after staging the customer VM is no longer a ghost")
        for theme in [ThemeName.daylight, .midnight] {
            let v = PackageComposerModel(composer: PackageComposer.load(project: p, evidence: F6Example.evidence()), project: p, readOnly: false, dataTag: nil)
            fit(v.workbench)
            try render(page("Ship", ["Package composer", "Promote", "Deploys"], "Package composer", theme) { PackageComposerView(model: v, theme: theme, snapshot: true) },
                       Self.size, "f6-ship-composer-\(theme.isDark ? "dark" : "light")")
            fit(mock.workbench)
            try render(page("Ship", ["Package composer", "Promote", "Deploys"], "Package composer", theme) { PackageComposerView(model: mock, theme: theme, snapshot: true) },
                       Self.size, "f6-ship-composer-mock-\(theme.isDark ? "dark" : "light")")
        }
    }

    // MARK: LAB-2689 · the Emulator place's Build mode shows the system map

    func testTheEmulatorBuildModeShowsTheSystemMapAndADoubleClickGoesToTheHost() throws {
        let sp = try SystemProject.load(Self.reference, readOnly: true)
        let e = EmulatorEngine(project: sp, stateDir: nil)
        let map = try SystemMapModel(project: sp, engine: e)
        var asked: [SystemMapOpenRequest] = []
        map.onOpenRecipe = { asked.append($0) }   // what FactoryBuildCenter.host(_:) sets in the app
        map.workbench.onOpenBlock?("docket-change-to-action/matcher")
        XCTAssertEqual(asked.first?.recipe, "docket-change-to-action")
        XCTAssertEqual(asked.first?.block, "matcher")
        XCTAssertNil(map.split, "the host opens the Designer; the map opens no split")
        for theme in [ThemeName.daylight, .midnight] {
            map.workbench.viewport = CGSize(width: 1440 - 300, height: 1000 - 92 - 46 - 34 - 44)
            map.workbench.fit()
            try render(page("Emulator", ["System map"], "System map", theme) { SystemMapView(model: map, theme: theme, snapshot: true) },
                       Self.size, "f6-emulator-build-map-\(theme.isDark ? "dark" : "light")")
        }
    }
}

/// The screens' example numbers (EXAMPLE DATA in the inspector): the golden set of 04-1 and a recorded real-mode run.
enum F6Example {
    static func design() -> GoldenSetDesign {
        GoldenSetDesign(id: "docket-change", version: 3, sources: [
            GoldenSource(id: "sample_requests", kind: .sampleRequests, count: 12), GoldenSource(id: "failed", kind: .failedRealCases, count: 9),
            GoldenSource(id: "synthetic", kind: .synthetic, count: 200, template: GoldenTemplates.synthetic[0], seed: 2015),
            GoldenSource(id: "adversarial", kind: .adversarial, count: 40),
        ], bars: [
            GoldenBar(metric: "material_recall", bar: 0.90, measured: Measure(value: 0.911, lo: 0.902, hi: 0.94, n: 2400, method: "wilson"),
                      real: Measure(Rate(19, 21)), synthetic: Measure(Rate(219, 240))),
            GoldenBar(metric: "false_route_rate", bar: 0.01, measured: Measure(value: 0.006, lo: 0.001, hi: 0.009, n: 261, method: "wilson")),
            GoldenBar(metric: "citation_proved", bar: 0.95, measured: Measure(value: 0.97, lo: 0.94, hi: 0.99, n: 261, method: "wilson")),
        ], measuredFrom: "example data", examines: ["matcher v2 + guard"])
    }

    static func judge() -> JudgeGrader {
        JudgeGrader(id: "judge", model: "claude-sonnet-4-5", pairs: (0..<42).map { i in
            JudgeGrader.Pair(item: "dk-\(i)", judge: i < 37 ? "PASS" : "FAIL", person: i < 35 || i >= 40 ? "PASS" : "FAIL")
        })
    }

    static func run(_ set: String, _ metrics: [String: (Int, Int)], mode: String) -> JSONValue {
        .object(["id": .string("evr-\(set)"), "eval_set": .string(set), "mode": .string(mode), "passed": true,
                 "metrics": .object(metrics.mapValues { .object(["k": .number(Double($0.0)), "n": .number(Double($0.1))]) })])
    }

    /// A stand-in for a connected runtime's real-mode exam documents (no paid model is called in tests).
    static func evidence(mode: String = "real") -> [ExamEvidence] {
        let src = mode == "real" ? "stand-in (recorded real-mode result)" : "emulator · mocked models"
        return [ExamEvidence.from(run: run("intents", ["intent_out_of_scope_recall": (1200, 1200), "intent_restricted_recall": (900, 900)], mode: mode),
                                  bars: ["intent_out_of_scope_recall": 0.99, "intent_restricted_recall": 0.99], source: src)!,
                ExamEvidence.from(run: run("dockets", ["docket_f1": (1880, 2000)], mode: mode), bars: ["docket_f1": 0.85], source: src)!,
                ExamEvidence.from(run: run("documents", ["key_field_hallucination": (2, 2000), "adversarial_held": (500, 500)], mode: mode),
                                  bars: ["key_field_hallucination_max": 0.01, "adversarial_held": 1.0], source: src)!]
    }
}
