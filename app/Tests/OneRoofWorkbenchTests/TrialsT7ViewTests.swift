import XCTest
import SwiftUI
import AppKit
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-2573 · LAB-2731 · Trials T7 · the package composer's Ship-gate trials gate and the Efficacy page's real points,
/// on writable copies of Acme with stand-in real runs (no paid model). Snapshots, light and dark, go to
/// `app/build/test-artifacts/trials/` (gitignored).
@MainActor
final class TrialsT7ViewTests: XCTestCase {
    var tmp = ""
    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("trials-t7-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    func copy(_ name: String) throws -> String {
        let root = tmp + "/" + name
        try FileManager.default.copyItem(atPath: TrialsPlaceViewTests.reference, toPath: root)
        let f = root + "/system.yaml"
        try (try String(contentsOfFile: f, encoding: .utf8)).replacingOccurrences(of: "\"read_only\": true", with: "\"read_only\": false")
            .write(toFile: f, atomically: true, encoding: .utf8)
        return root
    }

    func render<V: View>(_ v: V, _ name: String, size: CGSize) throws {
        let r = ImageRenderer(content: v.frame(width: size.width, height: size.height))
        r.scale = 2
        let img = try XCTUnwrap(r.cgImage, "rendered \(name)")
        let rep = NSBitmapImageRep(cgImage: img)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: TrialsPlaceViewTests.out.appendingPathComponent(name + ".png"))
        var seen = Set<UInt32>()
        for y in stride(from: 0, to: rep.pixelsHigh, by: max(1, rep.pixelsHigh / 60)) {
            for x in stride(from: 0, to: rep.pixelsWide, by: max(1, rep.pixelsWide / 60)) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                seen.insert(UInt32(c.redComponent * 31) << 10 | UInt32(c.greenComponent * 31) << 5 | UInt32(c.blueComponent * 31))
            }
        }
        XCTAssertGreaterThan(seen.count, 8, "\(name) is not blank")
    }

    /// Every Ship-gate story in real mode on stand-in slots, 3× each, recorded as real passes; returns the suite.
    @discardableResult
    func passAllInReal(_ root: String, plan: RealSlotPlan? = nil, only: Set<String>? = nil) throws -> SuiteRun {
        let p = try SystemProject.load(root)
        let all = ScenarioCodec.load(p).scenarios
        let gate = try XCTUnwrap(ShipGateSet.load(p, scenarios: all))
        let ss = all.filter { gate.members.contains($0.id) && (only?.contains($0.id) ?? true) }
        let res = RealModeRunner(project: p, mode: .real, plan: plan ?? RealSlotPlan.standIns(project: p)).run(ss)
        var f = RealPassFile.load(root)
        f.record(res.suite, project: p, run: 1, standIn: true)
        try f.save(root)
        return res.suite
    }

    func composerPage(_ m: PackageComposerModel, _ theme: ThemeName) -> some View {
        let t = theme.tokens
        return VStack(spacing: 0) {
            BuildPlaceHeader(place: "Ship", mode: .constant(.build), tabs: ["Package composer", "Promote", "Deploys"], tab: .constant("Package composer"), interactive: false) {
                HStack(spacing: 14) {
                    Text("DESIGNING  Acme 2015 · my copy ▾").wbFont(12, .semibold).foregroundStyle(t.text.color)
                    Text("RUNNING ON ● Emulator · in-process ▾").wbFont(12, .semibold).foregroundStyle(t.text.color)
                }
            }
            PackageComposerView(model: m, theme: theme, snapshot: true)
        }
        .environment(\.wbTheme, t)
        .background(t.canvas.color)
    }

    func testTheComposerShowsTheShipGateTrialsGateHeldThenOpen() throws {
        let root = try copy("acme")
        try passAllInReal(root)
        // Held: the lookup recipe changed (stale), r01 failed in real, r02 was skipped (no warrant-writer slot).
        let url = URL(fileURLWithPath: root + "/recipes/obligation-lookup.yaml")
        var recipe = try JSONValue(data: Data(contentsOf: url))
        recipe = recipe.setting(["settings": .object((recipe["settings"]?.object ?? [:]).merging(["top_k": 7]) { _, b in b })])
        try JSONSerialization.data(withJSONObject: recipe.any, options: [.prettyPrinted, .sortedKeys]).write(to: url)
        var f = RealPassFile.load(root)
        f.latest["r01-go166-rule-change"] = RealPassLatest(result: "fail", at: "2026-12-05T10:00:00Z", run: 7, why: "r01-go166-rule-change: writes compliance tracker: 0 write(s), expected 1")
        f.latest["r02-go174-webhook-rule-change"] = RealPassLatest(result: "skipped", at: "2026-12-05T10:00:00Z", run: 7,
                                                                   why: "real mode: warrant-writer answered from recordings: plug a real slot into every model role")
        try f.save(root)

        let held = PackageComposerModel(composer: PackageComposer.load(project: root, evidence: F6Example.evidence()), project: root, readOnly: false, dataTag: nil)
        let g = try XCTUnwrap(held.composer.trials)
        XCTAssertFalse(g.ok)
        XCTAssertEqual(g.count(.failed), 1)
        XCTAssertEqual(g.count(.skipped), 1)
        XCTAssertGreaterThan(g.count(.stale), 0)
        XCTAssertEqual(held.composer.runHeadline, "Not ready")
        XCTAssertNotNil(held.workbench.graph.block("gate.trials"))
        XCTAssertEqual(held.workbench.states["gate.trials"], .error)
        held.promote(.staging)
        XCTAssertTrue(held.message?.contains("Trials:") == true, held.message ?? "")
        held.workbench.selection = .block("gate.trials")
        let size = CGSize(width: 1440, height: 1000)
        for (theme, look) in [(ThemeName.daylight, "light"), (.midnight, "dark")] {
            held.workbench.viewport = CGSize(width: 1440 - 232 - 300, height: 1000 - 92 - 46 - 40 - 48)
            held.workbench.fit()
            try render(composerPage(held, theme), "trials-t7-ship-gate-held-\(look)", size: size)
        }

        // Open: the stale, failed and skipped stories re-run on stand-in slots and pass.
        let reRun = Set(g.rows.filter { !$0.status.opens }.map(\.id))
        let suite = try passAllInReal(root, only: reRun)
        XCTAssertEqual(suite.passed, reRun.count, suite.failures.joined(separator: "\n"))
        let open = PackageComposerModel(composer: PackageComposer.load(project: root, evidence: F6Example.evidence()), project: root, readOnly: false, dataTag: nil)
        XCTAssertTrue(open.composer.trialsGate.ok, open.composer.trialsGate.reasons.joined(separator: "\n"))
        XCTAssertEqual(open.workbench.states["gate.trials"], .lit)
        open.workbench.selection = .block("gate.trials")
        for (theme, look) in [(ThemeName.daylight, "light"), (.midnight, "dark")] {
            open.workbench.viewport = CGSize(width: 1440 - 232 - 300, height: 1000 - 92 - 46 - 40 - 48)
            open.workbench.fit()
            try render(composerPage(open, theme), "trials-t7-ship-gate-open-\(look)", size: size)
        }
    }

    func testEfficacyShowsRealAndMixedPointsFromStoredRuns() throws {
        let root = try copy("acme-eff")
        let runs = tmp + "/trial-runs"
        let p = try SystemProject.load(root)
        let store = RunStore(project: p, base: runs)
        let all = ScenarioCodec.load(p).scenarios
        // A real run (stand-in slots, 3×) and a mixed run (stand-in matcher), stored with their cassettes.
        let real = RealModeRunner(project: p, mode: .real, plan: RealSlotPlan.standIns(project: p)).run(all)
        let rs = try store.store(real.suite, project: p, scenarios: all, trigger: "roof trials run --mode real", set: "ship-gate")
        try real.book.save(store, run: rs.number)
        var mixedPlan = RealSlotPlan.standIns(project: p)
        mixedPlan.mixed = ["matcher"]
        let mixed = RealModeRunner(project: p, mode: .mixed, plan: mixedPlan).run(all)
        _ = try store.store(mixed.suite, project: p, scenarios: all, trigger: "roof trials run --mode mixed", set: "all")
        // Then the all-mock run the page opens on.
        let m = TrialsPlaceModel(projectRoot: root, base: runs)
        m.load()
        m.runAll(trigger: "roof trials run", wait: true)
        XCTAssertEqual(m.run?.mode, "mock")
        m.tab = .efficacy
        let e = try XCTUnwrap(m.t5.efficacy)
        let solid = e.cost.filter { !$0.placeholder }
        XCTAssertEqual(solid.map(\.mode), ["mock", "mixed", "real"], e.cost.map(\.label).joined(separator: ", "))
        XCTAssertTrue(solid.dropFirst().allSatisfy(\.standIn))
        XCTAssertGreaterThan(solid[2].usd, solid[1].usd, "every role real costs more than the matcher alone")
        XCTAssertEqual(solid[0].usd, 0)
        XCTAssertTrue(e.realCostLine?.contains("stand-in costs, not prices") == true, e.realCostLine ?? "")
        let size = CGSize(width: 1500, height: 1220)
        for (theme, look) in [(ThemeName.daylight, "light"), (.midnight, "dark")] {
            let t = theme.tokens
            let v = TrialsPlaceView(model: m, theme: theme, snapshot: true, trailing: AnyView(HStack(spacing: 14) {
                Text("DESIGNING  Acme 2015 · my copy ▾").wbFont(12, .semibold).foregroundStyle(t.text.color)
                Text("RUNNING ON ● Emulator · in-process ▾").wbFont(12, .semibold).foregroundStyle(t.text.color)
            }))
            try render(v, "trials-t7-efficacy-real-\(look)", size: size)
        }
    }
}
