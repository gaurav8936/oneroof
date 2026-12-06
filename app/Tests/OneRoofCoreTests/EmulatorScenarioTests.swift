import XCTest
@testable import OneRoofCore

/// LAB-ONEROOF-TESTS · C4 · emulator scenarios on the shipped reference, Acme 2015: what a person sees when they run
/// the studio on the emulator. Every sample request ends with the lab's decision; routed cases run their crew; every
/// step says who decided it and whether it was real code or a recording; exams are labelled emulator (mock) and never
/// open the promotion gate; reset clears; a copied project behaves the same.
final class EmulatorScenarioTests: XCTestCase {
    static let reference = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("references/acme-2015").path

    private func engine(_ root: String = reference) throws -> EmulatorEngine {
        let project = try SystemProject.load(root, readOnly: true)
        return EmulatorEngine(project: project, stateDir: NSTemporaryDirectory() + "emu-scn-\(UUID().uuidString)")
    }

    private func requests(_ root: String = reference) -> [JSONValue] {
        let dir = root + "/data/requests"
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".json") }.sorted().compactMap { f in
            FileManager.default.contents(atPath: dir + "/" + f).flatMap { try? JSONSerialization.jsonObject(with: $0) }.map { JSONValue(any: $0) }
        }
    }

    private func body(_ r: JSONValue) -> JSONValue {
        var o = r.object; o["expected"] = nil; o["teaches"] = nil; return .object(o)
    }

    func testEverySampleRequestEndsWithTheLabsDecision() throws {
        let e = try engine()
        let rs = requests()
        XCTAssertEqual(rs.count, 12, "Acme 2015 ships 12 sample requests")
        for r in rs {
            let id = r["id"]?.string ?? "?"
            let a = e.call("POST", "/intake", body(r))
            XCTAssertEqual(a["decision"]?.string, r["expected"]?["decision"]?.string, "\(id): \(a["reason"]?.string ?? a.text)")
            let want = Set(r["expected"]?["intents_present"]?.array.compactMap(\.string) ?? [])
            let got = Set((a["intents_present"] ?? a["present"])?.array.compactMap(\.string) ?? [])
            if !got.isEmpty { XCTAssertEqual(got, want, "\(id) intents") }
        }
    }

    func testRoutedCasesRunTheirCrewAndEveryStepSaysWhoDecided() throws {
        let e = try engine()
        var ran = 0
        for r in requests() where r["expected"]?["decision"]?.string == "route" {
            let id = r["id"]?.string ?? "?"
            let a = e.call("POST", "/intake", body(r))
            guard let cid = a["case_id"]?.string ?? a["case"]?["id"]?.string else { XCTFail("\(id): no case id"); continue }
            _ = e.call("POST", "/cases/\(cid)/run")
            let t = e.call("GET", "/emulator/trace/\(cid)")
            let steps = t["steps"]?.array ?? []
            XCTAssertGreaterThanOrEqual(steps.count, 6, "\(id): at least the six intake steps")
            if steps.count == 6 { print("SCENARIO \(id) state=\(t["state"]?.string ?? "") (no crew steps)") }
            for s in steps {
                let mode = s["mode"]?.string ?? ""
                XCTAssertFalse(mode.isEmpty, "\(id) step \(s["step"]?.string ?? "?") has no mode")
                XCTAssertNotEqual(s["decided_by"]?.string ?? "", "", "\(id) step \(s["step"]?.string ?? "?") has no decided_by")
            }
            XCTAssertNotEqual(t["state"]?.string, "failed", "\(id) failed: \(t.text.prefix(300))")
            ran += 1
        }
        XCTAssertEqual(ran, 7, "7 of the 12 samples route to a crew")
    }

    func testModelStepsAreRecordingsNeverInventions() throws {
        let e = try engine()
        for r in requests() where r["expected"]?["decision"]?.string == "route" {
            let a = e.call("POST", "/intake", body(r))
            guard let cid = a["case_id"]?.string else { continue }
            _ = e.call("POST", "/cases/\(cid)/run")
            for s in e.call("GET", "/emulator/trace/\(cid)")["steps"]?.array ?? [] {
                let mode = s["mode"]?.string ?? ""
                // A step the case did not need (the strong reader when every field read cleanly, r05 since LAB-2645)
                // decides nothing: allowed only when its result says skipped too.
                if mode == "skipped" { XCTAssertEqual(s["result"]?.string, "skipped", "a skipped step decided something"); continue }
                XCTAssertTrue(["real", "mock", "recording", "no recording", "none", "fallback", "escalate", "fail"].contains(where: mode.hasPrefix) || mode.hasPrefix("plug-in"),
                              "unexpected mode \(mode) for \(s["step"]?.string ?? "")")
                if mode == "none" { XCTAssertNotEqual(s["result"]?.string, "invented") }
            }
        }
        let rec = e.call("GET", "/emulator/recordings")["roles"]?.array ?? []
        XCTAssertTrue(rec.contains { $0["role"]?.string == "matcher" && ($0["recordings"]?.double ?? 0) > 100 }, "the lab's matcher answers ship")
    }

    func testExamsRunAsEmulatorMockAndNeverOpenTheGate() throws {
        let e = try engine()
        let sets = e.call("GET", "/evals")["sets"]?.array ?? []
        XCTAssertEqual(Set(sets.compactMap { $0["id"]?.string }), ["intents", "dockets", "documents"])
        for s in sets {
            let id = s["id"]?.string ?? ""
            let run = e.call("POST", "/evals/\(id)")
            XCTAssertTrue((run["mode"]?.string ?? run["run"]?["mode"]?.string ?? "").contains("emulator"), "\(id) mode: \(run.text.prefix(200))")
        }
        let exams = (e.call("GET", "/evals")["sets"]?.array ?? []).compactMap(ExamRun.from)
        XCTAssertEqual(exams.count, 3)
        XCTAssertTrue(exams.allSatisfy { $0.id != nil }, "every set has a last run")
        let pkg = PackageChecks.run(e.call("GET", "/package")["manifest"] ?? .null)
        let gate = PromotionGate.decide(exams: exams, package: pkg, emulator: true)
        XCTAssertFalse(gate.ok, "D18: emulator results never open the gate")
        XCTAssertEqual(gate.reasons.first, PromotionGate.emulatorReason)
    }

    func testTheStudioSnapshotReadsEveryEndpointFromTheEmulator() throws {
        let e = try engine()
        for p in SystemSnapshot.readPaths {
            let r = e.handle(method: "GET", path: p, body: nil)
            XCTAssertEqual(r.status / 100, 2, "\(p) answered \(r.status)")
        }
    }

    func testResetClearsCases() throws {
        let e = try engine()
        _ = e.call("POST", "/intake", body(requests()[0]))
        XCTAssertGreaterThan(e.call("GET", "/cases")["cases"]?.array.count ?? 0, 0)
        e.reset()
        XCTAssertEqual(e.call("GET", "/cases")["cases"]?.array.count ?? 0, 0)
    }

    func testACopiedProjectBehavesTheSame() throws {
        let dst = NSTemporaryDirectory() + "acme-copy-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: dst) }
        _ = try SystemProjectChecks.copyProject(from: Self.reference, to: dst, name: "my-acme")
        let a = try engine(), b = try engine(dst)
        for r in requests() {
            XCTAssertEqual(a.call("POST", "/intake", body(r))["decision"]?.string, b.call("POST", "/intake", body(r))["decision"]?.string,
                           "\(r["id"]?.string ?? "")")
        }
    }

    func testANewSystemDraftRunsOnTheEmulator() throws {
        let dst = NSTemporaryDirectory() + "newsys-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: dst) }
        try NewSystem.draft(NewSystemAnswers(name: "Vendor desk", customer: "Northwind", archetypes: [.documents]), reference: Self.reference, to: dst)
        let e = try engine(dst)
        XCTAssertEqual(e.call("GET", "/health")["status"]?.string, "ok")
        XCTAssertEqual(e.call("GET", "/factory/recipes")["recipes"]?.array.count, 1)
        let a = e.call("POST", "/intake", .object(["channel": "rest", "text": "What's the weather in Fresno?"]))
        XCTAssertEqual(a["decision"]?.string, "refuse", "out of scope still refused in a draft")
    }

    func testCapabilitiesOnTheEmulatorAreLiveOnlyFromItsAnswers() throws {
        let e = try engine()
        let a = e.call("POST", "/intake", body(requests()[0]))
        var s = SystemSnapshot(lastIntake: a)
        for p in SystemSnapshot.readPaths { s.bodies[SystemSnapshot.key(p)] = e.call("GET", p) }
        let intake = CoverageCount.of(Blueprint.capabilities(.intake), in: s)
        XCTAssertGreaterThanOrEqual(intake.live, 10, "Intake on the emulator after one request: \(intake)")
        let all = CoverageCount.of(Blueprint.all, in: s)
        XCTAssertEqual(all.total, 85)
        XCTAssertGreaterThan(all.provided, 50, "\(all)")
    }
}
