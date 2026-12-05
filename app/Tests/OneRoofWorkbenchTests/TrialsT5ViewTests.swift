import XCTest
import SwiftUI
import AppKit
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-2722 · LAB-2563 · LAB-2564 · Trials T5 · the Efficacy and Coverage pages and the Overview's live tiles, on a
/// writable copy of Acme with two stored runs (clean, then r11's expected decision flipped so one story fails). Snapshots,
/// light and dark, go to `app/build/test-artifacts/trials/` (gitignored), compared by eye with the handoff's
/// 08_efficacy and 09_coverage.
@MainActor
final class TrialsT5ViewTests: XCTestCase {
    var tmp = ""
    var runs = ""
    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("trials-t5-\(UUID().uuidString)").path
        runs = tmp + "/trial-runs"
        try FileManager.default.createDirectory(atPath: runs, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    func edit(_ root: String, _ file: String, _ from: String, _ to: String) throws {
        let f = root + "/" + file
        let text = try String(contentsOfFile: f, encoding: .utf8)
        XCTAssertTrue(text.contains(from), "\(file) says \(from)")
        try text.replacingOccurrences(of: from, with: to).write(toFile: f, atomically: true, encoding: .utf8)
    }

    func twoRuns() throws -> (root: String, model: TrialsPlaceModel) {
        let root = tmp + "/acme"
        try FileManager.default.copyItem(atPath: TrialsPlaceViewTests.reference, toPath: root)
        try edit(root, "system.yaml", "\"read_only\": true", "\"read_only\": false")
        let m = TrialsPlaceModel(projectRoot: root, base: runs)
        m.load()
        m.runAll(trigger: "roof trials run", wait: true)
        try edit(root, "trials/scenarios/r11-out-of-scope.yaml", "refused: {intents: [out_of_scope], recipe: null}", "routed_to: {intents: [out_of_scope]}")
        m.load()
        m.runAll(trigger: "save · trials/scenarios/r11-out-of-scope.yaml", wait: true)
        XCTAssertEqual(m.run?.number, 2)
        return (root, m)
    }

    func page(_ m: TrialsPlaceModel, _ theme: ThemeName) -> some View {
        let t = theme.tokens
        return TrialsPlaceView(model: m, theme: theme, snapshot: true, trailing: AnyView(HStack(spacing: 14) {
            Text("DESIGNING  Acme 2015 · my copy ▾").wbFont(12, .semibold).foregroundStyle(t.text.color)
            Text("RUNNING ON ● Emulator · in-process ▾").wbFont(12, .semibold).foregroundStyle(t.text.color)
        }))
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

    func testEfficacyCoverageAndLiveTilesFromStoredRuns() throws {
        let (_, m) = try twoRuns()

        // The Overview's tiles are live: right outcome with its interval, safe under faults, people, coverage.
        let o = try XCTUnwrap(m.overview)
        let tiles = Dictionary(uniqueKeysWithValues: o.tiles.map { ($0.id, $0) })
        XCTAssertEqual(tiles["right"]?.value, "30 / 31")
        XCTAssertEqual(tiles["right"]?.line, "right outcome · [0.84, 0.99]")
        XCTAssertTrue(tiles["right"]?.foot.hasPrefix("not proven at the 0.90 bar") ?? false, tiles["right"]?.foot ?? "")
        XCTAssertEqual(tiles["faults"]?.value, "1 / 1")
        XCTAssertEqual(tiles["people"]?.value, "28 / 31", "the flip changes what r11 expects, not what it does: it is still refused")
        XCTAssertEqual(tiles["coverage"]?.value, "32 / 34", "the two write blocks (T0i) count; GC's and Procurement's rejects reach `end` (Trials T3g)")
        XCTAssertEqual(o.tiles.compactMap(\.comes), ["T7"], "only cost a case waits (real cost, T7)")

        // The page-only parts wait for their tab (the Overview opens without them).
        XCTAssertNil(m.t5.fidelity); XCTAssertNil(m.t5.coverageMap); XCTAssertEqual(m.t5.efficacy?.byRun, [])
        m.tab = .efficacy
        // Efficacy and Coverage are read from the stored runs.
        let e = try XCTUnwrap(m.t5.efficacy)
        XCTAssertEqual(e.run, 2)
        XCTAssertEqual(e.byRun.map(\.rightOutcome.k), [31, 30])
        XCTAssertEqual(e.compare, "Cannot tell run #2 from run #1 on right outcome: their intervals overlap.")
        let c = try XCTUnwrap(m.t5.coverage)
        XCTAssertEqual(c.counter(.gateAnswers).text, "10/12")
        let heat = try XCTUnwrap(m.t5.coverageMap)
        XCTAssertEqual(heat.states["intake.refinement"], .error, "never exercised: red")
        XCTAssertEqual(heat.states["docket-change-to-action/matcher"], .lit)
        XCTAssertEqual(heat.tokens["docket-change-to-action/matcher"], "11", "every story that walks the docket recipe, F-01 included (Trials T3g)")
        XCTAssertNotNil(heat.editor.structureLock)
        m.t5.gapsOnly = true
        XCTAssertEqual(m.t5.coverageMap?.states["docket-change-to-action/matcher"], .dim, "gaps only dims what is exercised")
        m.t5.gapsOnly = false
        XCTAssertNotNil(m.t5.fidelity?.slot("warrant-writer"))
        if let ms = m.t5.computeMs {
            let line = String(format: "Trials T5 state for run #2 in the place (efficacy + by-run + fidelity + coverage over the latest run per set + heat canvas): %.1f ms", ms)
            try (line + "\n").write(to: TrialsPlaceViewTests.out.appendingPathComponent("t5-place-refresh.txt"), atomically: true, encoding: .utf8)
        }

        // Snapshots, light and dark.
        let size = CGSize(width: 1500, height: 1220)
        for (theme, look) in [(ThemeName.daylight, "light"), (.midnight, "dark")] {
            m.tab = .efficacy
            try render(page(m, theme), "trials-8-efficacy-\(look)", size: size)
            m.tab = .coverage
            try render(page(m, theme), "trials-9-coverage-\(look)", size: size)
            m.tab = .overview
            try render(page(m, theme), "trials-1-overview-t5-\(look)", size: CGSize(width: 1440, height: 1000))
        }
    }

    func testDraftOnTheCoveragePageWritesAGhostAndTheReferenceSaysWhyNot() throws {
        let (root, m) = try twoRuns()
        // Trials T3g covers General Counsel's reject; the lookup's reject is still a gap.
        let gap = try XCTUnwrap(m.t5.coverage?.gaps.first { $0.item.id == "obligation-lookup/review:reject" })
        m.draftGap(gap)
        XCTAssertEqual(m.t5.drafted[gap.id], "trials/scenarios/gap-obligation-lookup-review-reject.yaml")
        XCTAssertTrue(m.message?.contains("it reaches the gap") ?? false, m.message ?? "")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root + "/trials/scenarios/gap-obligation-lookup-review-reject.yaml"))

        let ref = TrialsPlaceModel(projectRoot: TrialsPlaceViewTests.reference, base: runs)
        ref.load()
        ref.runAll(trigger: "test", wait: true)
        let g = try XCTUnwrap(ref.t5.coverage?.gaps.first)
        ref.draftGap(g)
        XCTAssertTrue(ref.message?.hasPrefix("Not drafted: ") ?? false, ref.message ?? "")
        XCTAssertTrue(ref.message?.contains("read-only") ?? false, ref.message ?? "")
    }
}
