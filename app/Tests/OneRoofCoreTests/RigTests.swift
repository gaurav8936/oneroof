import XCTest
@testable import OneRoofCore

/// LAB-2705 · Trials T2a · The rig (`trials/rig.yaml`): its codec round-trips, "Pull in from the project" reproduces
/// Acme's committed rig byte for byte (the exporter writes the same file), the X9 schema validates it, the CLI shows,
/// pulls and checks it, and the runner reads its clock (`today` feeds the document rules) and its invariants.
final class RigTests: XCTestCase {
    static let reference = EmulatorScenarioTests.reference
    var rigText: String { (try? String(contentsOfFile: Self.reference + "/" + Rig.file, encoding: .utf8)) ?? "" }

    func writableAcme() throws -> String {
        let tmp = NSTemporaryDirectory() + "t2a-\(UUID().uuidString)"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: tmp)
        addTeardownBlock { try? FileManager.default.removeItem(atPath: tmp) }
        return tmp
    }

    // MARK: Codec

    func testTheCodecRoundTripsAcmesRigByteForByte() throws {
        XCTAssertFalse(rigText.isEmpty, "Acme has a trials/rig.yaml")
        let rig = try RigCodec.decode(text: rigText)
        XCTAssertEqual(RigCodec.encode(rig), rigText, "decode → encode gives the file back byte for byte")
        XCTAssertEqual(try RigCodec.decode(text: RigCodec.encode(rig)), rig)
        XCTAssertEqual(rig.system, "acme-2015")
        XCTAssertEqual(rig.places.recipes.map(\.id), ["docket-change-to-action", "document-to-record", "obligation-lookup"])
        XCTAssertEqual(rig.places.modelSlots.first { $0.agent == "matcher" }?.pin, "int8-23MB")
        XCTAssertEqual(rig.places.modelSlots.first { $0.agent == "warrant-writer" }?.plays, ["docket-change-to-action/interpreter"])
        XCTAssertNotNil(rig.places.modelSlots.first { $0.agent == "intent-refiner" }?.noRecordings)
        XCTAssertEqual(rig.places.package?.version, "2015.1")
        XCTAssertEqual(rig.sources.first?.requests.count, 12)
        XCTAssertEqual(rig.cast?.people.count, 12)
        XCTAssertEqual(rig.standIns.map(\.system), ["compliance-tracker", "contract-register", "erp", "vendor-risk"], "Trials T0i/T0j: every recipe write system, and r01's probe")
        XCTAssertEqual(rig.clock, Rig.Clock(mode: "virtual", start: "2015-01-01T00:00:00Z", today: "2026-12-03"))
        XCTAssertTrue(Rig.invariantIds.allSatisfy { rig.isOn($0) })
    }

    func testUnknownKeysAreKeptAndBadValuesRefused() throws {
        var v = try ProjectYAML.parse(rigText)
        v = v.setting(["layout_note": .string("kept")])
        let rig = try RigCodec.decode(v)
        XCTAssertEqual(rig.extra.map(\.0), ["layout_note"])
        XCTAssertTrue(RigCodec.encode(rig).contains("\"layout_note\": \"kept\""))
        let bad = v.setting(["rig": .number(2), "clock": .object(["mode": "sundial", "today": "yesterday"]), "invariants": .object(["I9": .bool(true), "I5": "yes"])])
        XCTAssertThrowsError(try RigCodec.decode(bad)) { e in
            let m = (e as? RigCodec.Problem)?.messages ?? []
            XCTAssertTrue(m.contains("rig: format 2 is not 1"), "\(m)")
            XCTAssertTrue(m.contains("clock.mode sundial is not virtual or wall"), "\(m)")
            XCTAssertTrue(m.contains("clock.today yesterday is not a date (YYYY-MM-DD)"), "\(m)")
            XCTAssertTrue(m.contains { $0.hasPrefix("invariants.I9 is not one of") }, "\(m)")
            XCTAssertTrue(m.contains("invariants.I5 is true or false"), "\(m)")
        }
    }

    // MARK: Pull

    func testPullReproducesAcmesRig() throws {
        let p = try SystemProject.load(Self.reference)
        XCTAssertEqual(Rig.pulledText(p), rigText, "Pull in from the project = the file the exporter wrote")
        XCTAssertEqual(Rig.load(p), try RigCodec.decode(text: rigText))
    }

    func testPullFollowsTheProject() throws {
        let root = try writableAcme()
        let path = root + "/recipes/obligation-lookup.yaml"
        var o = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path))) as? [String: Any])
        o["version"] = 2
        try JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: path))
        let rig = Rig.pull(try SystemProject.load(root))
        XCTAssertEqual(rig.places.recipes.first { $0.id == "obligation-lookup" }?.version, 2, "places at their current versions")
    }

    // MARK: Schema (X9)

    func testTheSchemaValidatesAcmesRigAndRefusesABadOne() throws {
        let store = try XCTUnwrap(SchemaStore.shared)
        let e = try XCTUnwrap(store.schema(for: "trials/rig.yaml"))
        XCTAssertEqual(e.name, "rig")
        XCTAssertTrue(e.validator.unsupportedKeywords().isEmpty, "\(e.validator.unsupportedKeywords())")
        XCTAssertEqual(e.validator.validate(try ProjectYAML.parse(rigText)), [])
        let bad = try ProjectYAML.parse(rigText).setting(["rig": .number(3), "invariants": .object(["I8": .bool(true)])])
        let v = e.validator.validate(bad).map(\.description)
        XCTAssertTrue(v.contains("rig: must be 1"), "\(v)")
        XCTAssertTrue(v.contains("invariants.I8: is not a key this file has"), "\(v)")
        // X9 runs it with the other schemas: Acme stays clean.
        XCTAssertTrue(CrossPlaceChecks.run(project: Self.reference).ok)
    }

    // MARK: CLI

    func testRigCommandShowsPullsAndChecks() throws {
        var out: [String] = [], err: [String] = []
        let cli = TrialsCLI(cwd: NSTemporaryDirectory(), out: { out.append($0) }, err: { err.append($0) })
        XCTAssertEqual(cli.run(["rig", "--project", Self.reference, "--check"]), 0, out.joined() + err.joined())
        XCTAssertTrue(out.joined().contains("matches the project"))
        out = []
        XCTAssertEqual(cli.run(["rig", "--project", Self.reference, "--pull", "--dry-run"]), 0)
        XCTAssertEqual(out.joined().trimmingCharacters(in: .newlines), rigText.trimmingCharacters(in: .newlines))
        out = []
        XCTAssertEqual(cli.run(["rig", "--project", Self.reference]), 0)
        XCTAssertTrue(out.joined().contains("clock: virtual from 2015-01-01T00:00:00Z, today 2026-12-03"), out.joined())

        // A copy without a rig: pull writes it, equal to Acme's.
        let root = try writableAcme()
        try FileManager.default.removeItem(atPath: root + "/" + Rig.file)
        XCTAssertEqual(cli.run(["rig", "--project", root, "--check"]), 1)
        XCTAssertEqual(cli.run(["rig", "--project", root, "--pull"]), 0, err.joined())
        XCTAssertEqual(try String(contentsOfFile: root + "/" + Rig.file, encoding: .utf8), rigText)
        // Drift: the package moves on, the rig still pins the old version.
        let mp = root + "/package/manifest.yaml"
        var m = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: mp))) as? [String: Any])
        m["version"] = "2015.2"
        try JSONSerialization.data(withJSONObject: m, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: mp))
        out = []
        XCTAssertEqual(cli.run(["rig", "--project", root, "--check"]), 1)
        XCTAssertTrue(out.joined().contains("drifted from the project: places.package"), out.joined())
        XCTAssertEqual(cli.run(["rig", "--pull", "--check"]), 2)
        XCTAssertEqual(cli.run(["rig", "--bogus"]), 2)
    }

    // MARK: The runner reads the rig

    /// A copy of Acme with a SOC 2 age rule (`max_age_days: 365` on period_end, 2025-06-21) and the given rig today.
    func soc2Copy(today: String?) throws -> String {
        let root = try writableAcme()
        let rule: [String: Any] = ["rules": [["id": "soc2-fresh", "doc_type": "soc2", "field": "period_end", "max_age_days": 365,
                                              "reviewer": "rev-acme-ciso", "detail": "the report is more than a year old"]]]
        try JSONSerialization.data(withJSONObject: rule, options: [.sortedKeys]).write(to: URL(fileURLWithPath: root + "/data/register/rules.json"))
        let path = root + "/" + Rig.file
        var rig = try RigCodec.decode(text: try String(contentsOfFile: path, encoding: .utf8))
        rig.clock.today = today
        try RigCodec.encode(rig).write(toFile: path, atomically: true, encoding: .utf8)
        return root
    }

    func rulesDetail(_ root: String) throws -> String {
        let project = try SystemProject.load(root)
        let t = EmulatorTarget(project: project)
        var body = try XCTUnwrap(project.requests.first { $0["id"]?.string == "r04" }).object
        body["expected"] = nil; body["teaches"] = nil
        let a = try t.intake(.object(body), sample: "r04")
        let cid = try XCTUnwrap(a["case_id"]?.string)
        _ = try? t.run(case: cid)
        let step = try XCTUnwrap(try t.caseValue(cid)["steps"]?.array.first { $0["role"]?.string == "rules" })
        return try XCTUnwrap(step["output"]?["rules"]?.array.first?["detail"]?.string)
    }

    func testTheRigsTodayFeedsTheDocumentRules() throws {
        // Ten days after the period ended: fresh. A year and a half later: stale. Neither reads the real date.
        XCTAssertEqual(try rulesDetail(try soc2Copy(today: "2025-07-01")), "period_end 2025-06-21 is 10 days old (max 365)")
        XCTAssertEqual(try rulesDetail(try soc2Copy(today: "2026-12-03")), "period_end 2025-06-21 is 530 days old (max 365)")
        XCTAssertEqual(DocumentRules.apply(fields: [], docType: "soc2", register: Register(project: try SystemProject.load(Self.reference)), control: .object([:]),
                                           now: try XCTUnwrap(Rig.day("2026-12-03"))).results.count, 0, "Acme itself has no age rule")
        XCTAssertEqual(EmulatorTarget(project: try SystemProject.load(Self.reference)).engine.today, Rig.day("2026-12-03"))
    }

    func testTheRigsClockStartAndInvariantsReachTheRunner() throws {
        let root = try writableAcme()
        let path = root + "/" + Rig.file
        var rig = try RigCodec.decode(text: try String(contentsOfFile: path, encoding: .utf8))
        rig.clock.start = "2020-03-01T09:00:00Z"
        rig.invariants["I6"] = false
        try RigCodec.encode(rig).write(toFile: path, atomically: true, encoding: .utf8)
        let project = try SystemProject.load(root)
        XCTAssertEqual(EmulatorTarget(project: project).engine.clock.now(), ISO8601DateFormatter().date(from: "2020-03-01T09:00:00Z"))
        let s = try XCTUnwrap(ScenarioCodec.load(project).scenarios.first { $0.id == "r03-obligation-lookup" })
        let r = ScenarioRunner(project: project, parallel: false).run(s)
        XCTAssertEqual(r.rules.map(\.id), ["I1", "I2", "I3", "I4", "I5", "I7"], "I6 is off in this rig (I4 joined in Trials T0i)")
        XCTAssertEqual(r.result, .pass)
    }
}
