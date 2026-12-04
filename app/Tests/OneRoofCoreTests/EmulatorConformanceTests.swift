import XCTest
@testable import OneRoofCore

/// LAB-2495 · D7: the emulator's code parts held to the labs' own outputs (references/acme-2015/conformance/, exported
/// from the labs at snapshot time). A failure here is drift between the emulator and the labs: fix the Swift, never the fixture.
final class EmulatorConformanceTests: XCTestCase {
    static let reference: String? = {
        var u = URL(fileURLWithPath: #filePath)
        for _ in 0..<6 {
            u.deleteLastPathComponent()
            let p = u.appendingPathComponent("references/acme-2015").path
            if FileManager.default.fileExists(atPath: p + "/system.yaml") { return p }
        }
        return nil
    }()

    func fixture(_ name: String) throws -> JSONValue {
        let root = try XCTUnwrap(Self.reference, "references/acme-2015 is not in this checkout")
        return try JSONValue(data: Data(contentsOf: URL(fileURLWithPath: root + "/conformance/\(name)")))
    }

    lazy var project: SystemProject = try! SystemProject.load(Self.reference!, readOnly: true)

    func testTheReferenceLoads() throws {
        try XCTSkipIf(Self.reference == nil)
        XCTAssertEqual(project.id, "acme-2015")
        XCTAssertTrue(project.problems.isEmpty, "\(project.problems)")
        XCTAssertEqual(project.recipes.count, 3)
        XCTAssertEqual(SystemProject.orderedRoles(project.recipes.first { $0["id"] == "docket-change-to-action" }!).map(\.name),
                       ["cutter", "shortlist", "matcher", "guard", "mapper", "checker", "interpreter", "router"])
    }

    func testFingerprints() throws {
        for c in try fixture("fingerprints.json")["cases"]?.array ?? [] {
            XCTAssertEqual(Span.normalise(c["text"]!.string!), c["normalised"]?.string)
            XCTAssertEqual(Span.hash(c["text"]!.string!), c["span_hash"]?.string)
        }
    }

    func testIntentScoring() throws {
        let scorer = IntentScorer(project: project, documents: EmulatorEngine(project: project).documents)
        var bad: [String] = []
        for c in try fixture("intent_scoring.json")["cases"]?.array ?? [] {
            let (got, _) = scorer.score(text: c["text"]?.string ?? "", attachments: c["attachments"]?.array ?? [])
            let want = (c["scores"]?.object ?? [:]).mapValues { $0.double ?? -1 }
            let have = Dictionary(got, uniquingKeysWith: { a, _ in a })
            if have != want { bad.append("\(c["text"]?.string?.prefix(60) ?? ""): want \(want) got \(have)") }
        }
        XCTAssertTrue(bad.isEmpty, bad.joined(separator: "\n"))
    }

    func testRouting() throws {
        let e = EmulatorEngine(project: project)
        var bad: [String] = []
        let cases = try fixture("routing.json")["cases"]?.array ?? []
        for c in cases {
            let r = e.call("POST", "/intake", .object(["channel": c["channel"] ?? "rest", "sender": c["sender"] ?? "eval", "text": c["text"] ?? "", "attachments": c["attachments"] ?? .array([])]))
            for k in ["decision", "use_case", "recipe"] where (r[k] ?? .null) != (c[k] ?? .null) {
                bad.append("\(c["id"]?.string ?? "?") \(k): want \(c[k]?.text ?? "null") got \(r[k]?.text ?? "null") · \(r["reason"]?.string ?? "")")
            }
            if Set(r["intents_present"]?.strings ?? []) != Set(c["intents_present"]?.strings ?? []) {
                bad.append("\(c["id"]?.string ?? "?") intents: want \(c["intents_present"]?.strings ?? []) got \(r["intents_present"]?.strings ?? [])")
            }
        }
        XCTAssertTrue(bad.isEmpty, "\(bad.count) of \(cases.count) routing cases differ:\n" + bad.joined(separator: "\n"))
    }

    func testInjectionAndPII() throws {
        let gate = InputGate()
        let f = try fixture("injection_pii.json")
        for c in f["injection"]?.array ?? [] {
            let text = c["text"]!.string!
            let want = Set((c["hits"]?.array ?? []).compactMap { $0["kind"]?.string })
            let got = Set(gate.injection.filter { InputGate.matches($0.0, text) }.map(\.1))
            XCTAssertEqual(got, want, text)
        }
        for c in f["pii"]?.array ?? [] {
            let text = c["text"]!.string!
            let want = Set((c["flags"]?.object ?? c["pii"]?.object ?? [:]).keys)
            let got = Set(gate.pii.filter { InputGate.matches($0.0, text) }.map(\.1))
            XCTAssertEqual(got, want, text)
        }
    }

    func testGuard() throws {
        for c in try fixture("guard.json")["cases"]?.array ?? [] {
            let d = ValueGuard.deltas(c["before"]!.string!, c["after"]!.string!)
            XCTAssertEqual(.array(d), c["deltas"] ?? .array([]), c["before"]?.string ?? "")
            XCTAssertEqual(ValueGuard.describe(d), c["describe"]?.string)
        }
    }

    func testDocketsCutShortlistAndAlign() throws {
        let root = try XCTUnwrap(Self.reference)
        let dir = root + "/conformance/dockets"
        let e = EmulatorEngine(project: project)
        var bad: [String] = []
        for f in (try FileManager.default.contentsOfDirectory(atPath: dir)).sorted() where f.hasSuffix(".json") {
            let fx = try JSONValue(data: Data(contentsOf: URL(fileURLWithPath: dir + "/" + f)))
            let ref = fx["docket"]!.string!
            guard let pair = e.docketPair(ref) else { bad.append("\(ref): no docket in the project"); continue }
            let old = Provisions.parse(pair.old), new = Provisions.parse(pair.new)
            let wantOld = fx["cutter"]?["old"]?.array ?? [], wantNew = fx["cutter"]?["new"]?.array ?? []
            if old.map(\.address) != wantOld.compactMap({ $0["address"]?.string }) { bad.append("\(ref): old addresses differ") }
            if old.map(\.hash) != wantOld.compactMap({ $0["hash"]?.string }) { bad.append("\(ref): old hashes differ") }
            if new.map(\.address) != wantNew.compactMap({ $0["address"]?.string }) { bad.append("\(ref): new addresses differ") }
            if new.map(\.hash) != wantNew.compactMap({ $0["hash"]?.string }) { bad.append("\(ref): new hashes differ") }
            let res = Aligner.align(old: old, new: new) { o, n in
                e.recordings.find(role: "matcher", key: Aligner.pairKey(old: o, new: n)).flatMap { PairScore($0.output) }
            }
            if !res.missing.isEmpty { bad.append("\(ref): \(res.missing.count) pair(s) without a recording") }
            let want = fx["alignment"]?["stats"]?["counts"] ?? .null
            if res.stats["counts"] != want { bad.append("\(ref): counts want \(want.text) got \(res.stats["counts"]?.text ?? "")") }
            let wantChanges = fx["alignment"]?["changes"]?.array ?? []
            let gotRows = res.changes.map { "\($0["label"]?.string ?? "") \($0["old_address"]?.string ?? "")→\($0["new_address"]?.string ?? "") \($0["decided_by"]?.string ?? "")" }
            let wantRows = wantChanges.map { "\($0["label"]?.string ?? "") \($0["old_address"]?.string ?? "")→\($0["new_address"]?.string ?? "") \($0["decided_by"]?.string ?? "")" }
            if gotRows != wantRows { bad.append("\(ref): changes differ\n  want \(wantRows)\n  got  \(gotRows)") }
        }
        XCTAssertTrue(bad.isEmpty, bad.joined(separator: "\n"))
    }

    func testTheInputGateOnTheReferenceDocuments() throws {
        let e = EmulatorEngine(project: project)
        var bad: [String] = []
        for c in try fixture("input_gate.json")["cases"]?.array ?? [] {
            guard let id = c["doc_id"]?.string else { continue }
            guard let d = e.documentBytes(.object(["kind": "document", "ref": .string(id)])) else { bad.append("\(id): no file"); continue }
            let got = e.gate.document(d, name: id + ".pdf", seen: [])
            let want = c["safety"]?["documents"]?[0]
            if got["decision"] != want?["decision"] { bad.append("\(id): want \(want?["decision"]?.string ?? "") got \(got["decision"]?.string ?? "") \(got["reasons"]?.text ?? "")") }
        }
        XCTAssertTrue(bad.isEmpty, bad.joined(separator: "\n"))
    }

    func testEverySampleRequestGetsItsDecision() throws {
        let e = EmulatorEngine(project: project)
        let seeded = e.call("POST", "/emulator/seed")["seeded"]?.array ?? []
        XCTAssertEqual(seeded.count, 12)
        let off = seeded.filter { $0["decision"] != $0["expected"] }
        XCTAssertTrue(off.isEmpty, off.map(\.text).joined(separator: "\n"))
    }

    func testCasesEndWhereTheLabsEnded() throws {
        let e = EmulatorEngine(project: project)
        _ = e.call("POST", "/emulator/seed")
        let cases = e.call("GET", "/cases?limit=50")["cases"]?.array ?? []
        var bad: [String] = []
        for c in try fixture("cases.json")["cases"]?.array ?? [] {
            let rid = c["request"]?.string ?? ""
            guard let mine = cases.first(where: { e.call("GET", "/cases/\($0["id"]!.string!)")["request"]?.string == rid }) else { bad.append("\(rid): no case"); continue }
            let full = e.call("GET", "/cases/\(mine["id"]!.string!)")
            if full["state"] != c["state"] { bad.append("\(rid): state want \(c["state"]?.string ?? "") got \(full["state"]?.string ?? "")") }
            if full["review"]?["queue"] != c["review"]?["queue"] { bad.append("\(rid): queue want \(c["review"]?["queue"]?.string ?? "") got \(full["review"]?["queue"]?.string ?? "")") }
        }
        XCTAssertTrue(bad.isEmpty, bad.joined(separator: "\n"))
    }

    func testTheStudioReadsTheReferenceOverTheLoopbackPort() throws {
        try XCTSkipIf(Self.reference == nil)
        let server = EmulatorServer(engine: EmulatorEngine(project: project))
        let port = try server.start()
        defer { server.stop() }
        let client = SystemClient(.emulator(port: port), timeout: 20)
        _ = try client.post("/emulator/seed")
        let snap = SystemSnapshot.take(client)
        XCTAssertTrue(snap.failures.isEmpty, "\(snap.failures)")
        XCTAssertNotNil(snap.sampleCase)
        var lines: [String] = []
        for stage in Blueprint.stages {
            let c = CoverageCount.of(Blueprint.capabilities(stage), in: snap)
            lines.append("\(stage.rawValue): live \(c.live) · one roof \(c.studio) · unproven \(c.unproven) · missing \(c.missing)")
        }
        print("COVERAGE ON THE EMULATOR\n" + lines.joined(separator: "\n"))
        for s in ["dockets", "documents"] { let r = try client.post("/evals/\(s)/run"); print("EXAM \(s): \(r["must_pass"]?.text ?? "") passed \(r["passed"]?.text ?? "")") }
        let exam = try client.post("/evals/intents/run")
        XCTAssertEqual(exam["mode"], "emulator (mock)")
        print("EXAM intents: \(exam["must_pass"]?.text ?? "") passed \(exam["passed"]?.text ?? "")")
    }
}
