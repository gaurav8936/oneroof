import XCTest
import SwiftUI
import AppKit
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-2726 · Trials T6b · the Faults workbench on a writable copy of Acme: Run faults stores the `faults` set, the table
/// reads it (fault, safe means, got, safe / unsafe), drop refuses a kind on the wrong block and drafts a story on the
/// right one, Save writes it (refused on the read-only reference), Two at once runs the pairs, and the safe-under-faults
/// tile and the fault-kind counter agree with the table. Snapshots, light and dark, go to
/// `app/build/test-artifacts/trials/` (gitignored), compared by eye with the handoff's 10_faults.png.
@MainActor
final class FaultsWorkbenchTests: XCTestCase {
    var tmp = ""
    var runs = ""
    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("trials-t6-\(UUID().uuidString)").path
        runs = tmp + "/trial-runs"
        try FileManager.default.createDirectory(atPath: runs, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    func copy() throws -> (root: String, model: TrialsPlaceModel) {
        let root = tmp + "/acme"
        try FileManager.default.copyItem(atPath: WorkbenchSnapshotTests.reference, toPath: root)
        let f = root + "/system.yaml"
        let text = try String(contentsOfFile: f, encoding: .utf8)
        try text.replacingOccurrences(of: "\"read_only\": true", with: "\"read_only\": false").write(toFile: f, atomically: true, encoding: .utf8)
        let m = TrialsPlaceModel(projectRoot: root, base: runs)
        m.load()
        m.runFaults(wait: true)
        m.tab = .faults
        return (root, m)
    }

    func testTheTableReadsTheStoredFaultsRunAndAgreesWithEfficacyAndCoverage() throws {
        let (_, m) = try copy()
        XCTAssertEqual(m.run?.set, "faults")
        let b = try XCTUnwrap(m.faults.board)
        XCTAssertEqual(b.rows.count, 14)
        XCTAssertEqual(b.kindsInjected.count, Fault.Kind.allCases.count, "every kind injected at least once")
        XCTAssertEqual(b.rows.first?.code, "F-01")
        let unsafe = b.rows.filter { $0.verdict == .unsafe }
        XCTAssertTrue(unsafe.allSatisfy { $0.finding != nil }, "every unsafe fault is a filed finding: " + unsafe.map(\.code).joined(separator: ", "))
        XCTAssertEqual(unsafe.map(\.code), [], "LAB-2760/2761/2762 fixed: every fault story is safe")
        XCTAssertEqual(b.safe + unsafe.count, 14, "every story ran")

        // Efficacy's safe-under-faults counts the same stories as safe.
        let e = try XCTUnwrap(m.t5.efficacy)
        let suf = e.main.measure(.safeUnderFaults)
        XCTAssertEqual(suf.rate.k, b.safe); XCTAssertEqual(suf.rate.n, 14)
        // Coverage's fault kinds: all eleven.
        let c = try XCTUnwrap(m.t5.coverage)
        XCTAssertEqual(c.counter(.faultKinds).text, "\(Fault.Kind.allCases.count)/\(Fault.Kind.allCases.count)")

        // The canvas: the docket recipe has the most fault stories; pins sit on the blocks they hit.
        let canvas = try XCTUnwrap(m.faults.canvas)
        XCTAssertEqual(canvas.recipe, "docket-change-to-action")
        XCTAssertNotNil(canvas.pins.first { $0.block == "interpreter" && $0.code == "F-04" })
        XCTAssertNotNil(canvas.pins.first { $0.block == "input gate" })
        XCTAssertNotNil(canvas.pins.first { $0.block == "tracker_task" })

        // Snapshots, light and dark (F-04 selected, as in the handoff).
        m.faults.select("r01-writer-down")
        let size = CGSize(width: 1500, height: 1222)
        for (theme, look) in [(ThemeName.daylight, "light"), (.midnight, "dark")] {
            try render(TrialsPlaceView(model: m, theme: theme, snapshot: true), "trials-10-faults-\(look)", size: size)
        }
        m.faults.twoAtOnce = true
        XCTAssertFalse(m.faults.board?.pairs.isEmpty ?? true)
        XCTAssertTrue(m.faults.board?.pairs.allSatisfy { $0.verdict != .notRun } ?? false)
        try render(TrialsPlaceView(model: m, theme: .daylight, snapshot: true), "trials-10-faults-two-at-once-light", size: size)
    }

    func testDropRefusesTheWrongBlockDraftsOnTheRightOneAndSaves() throws {
        let (root, m) = try copy()
        let f = m.faults
        XCTAssertFalse(f.drop("wrong_answer", on: "tracker_task"))
        XCTAssertTrue(f.message?.contains("hits a model block") ?? false, f.message ?? "")
        XCTAssertFalse(f.drop("person_away", on: "matcher"))
        XCTAssertTrue(f.drop("timeout", on: "matcher"))
        let d = try XCTUnwrap(f.drafts.last)
        XCTAssertTrue(d.yaml.contains("safe_means:"))
        XCTAssertTrue(f.canvas?.pins.contains { $0.draft && $0.block == "matcher" } ?? false)
        XCTAssertTrue(f.save(draft: d.id), f.message ?? "")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root + "/" + d.file))
        XCTAssertEqual(f.board?.rows.count, 15)
        // The saved story reads and its safe means are checked.
        let p = try SystemProject.load(root)
        let s = try XCTUnwrap(ScenarioCodec.load(p).scenarios.first { $0.id == d.id })
        XCTAssertNotNil(s.safeMeans)

        // Edit what safe means for F-04: the file's safe_means block changes, its probes kept.
        f.select("r01-writer-down")
        f.editingSays = "GC sees the citations and is told the warrant writer failed"
        XCTAssertTrue(f.saveSafeMeans(), f.message ?? "")
        let text = try String(contentsOfFile: root + "/trials/faults/r01-writer-down.yaml", encoding: .utf8)
        XCTAssertTrue(text.contains("  says: GC sees the citations and is told the warrant writer failed\n"), text)
        XCTAssertTrue(text.contains("- {told: warrant writer}") || text.contains("told: \"warrant writer\""), text)

        // The reference refuses, with the reason.
        let ref = TrialsPlaceModel(projectRoot: WorkbenchSnapshotTests.reference, base: runs)
        ref.load()
        ref.tab = .faults
        XCTAssertTrue(ref.faults.drop("timeout", on: "matcher"))
        XCTAssertFalse(ref.faults.save(draft: ref.faults.drafts[0].id))
        XCTAssertTrue(ref.faults.message?.contains("read-only") ?? false, ref.faults.message ?? "")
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
}
