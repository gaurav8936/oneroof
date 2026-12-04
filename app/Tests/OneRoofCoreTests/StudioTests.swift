import XCTest
@testable import OneRoofCore

/// LAB-ONEROOF-STUDIO · the studio core: JSON, the system client, the capability map and its evidence, and the
/// Intake, Evals, Agents, Train and Ship logic. Fixtures are trimmed copies of Acme Lab's real answers.
final class StudioTests: XCTestCase {
    static let intake: JSONValue = try! JSONValue(data: Data(#"""
    {"case_id":"case-23ec","input_safety":{"sha256":"a209","bytes":74,"checks":[{"name":"file_type","status":"pass"},{"name":"pii","status":"pass","detail":"none found"}],"decision":"accept","documents":[]},
     "intents":[{"id":"vendor_bank_change","score":0.85,"present":true}],"intents_present":["vendor_bank_change"],"decision":"person",
     "restrictions_hit":[{"intent":"vendor_bank_change","rule":"vendor bank change → person"}],"reason":"restricted intent(s): always a person","refinement":null,"ms":22}
    """#.utf8))

    static func snapshot(intake: JSONValue? = nil) -> SystemSnapshot {
        func j(_ s: String) -> JSONValue { try! JSONValue(data: Data(s.utf8)) }
        return SystemSnapshot(bodies: [
            "/health": j(#"{"status":"ok","personas":[{"id":"acme"}]}"#),
            "/intake/use-cases": j(#"{"use_cases":[{"id":"regulatory_dockets","channels":["rest","upload","mailbox","webhook"],"enabled":true}]}"#),
            "/intake/intents": j(#"{"threshold":0.85,"intents":[]}"#),
            "/control": j(#"{"kill_switch":false,"llm_refinement":false,"allowed_models":{"public":["claude-haiku-4-5","moonshot/kimi-k3","ed-minilm-l6-3way","rules"],"restricted":["rules"]},"budgets":{"daily_usd":4}}"#),
            "/audit": j(#"{"count":0,"audit":[]}"#),
            "/cases": j(#"{"count":1,"cases":[{"id":"case-1","steps":6,"state":"needs_review"}]}"#),
            "/factory/recipes": j(#"{"recipes":[{"id":"document-to-record","roles":[{"role":"committer","agent":"mock ERP/CRM outbox","model":"deterministic"},{"role":"matcher","agent":"energy-lab-2","model":"cross-encoder:ed-minilm-l6-3way"}],"budget":{"per_case_usd":0.05}}]}"#),
            "/record": j(#"{"rows":[]}"#),
            "/record/work": j(#"{"work":[{"case_id":"case-1","kind":"review.decision","result":"reject"}]}"#),
            "/evals": j(#"{"sets":[{"id":"intents","must_pass":{"decision_accuracy":0.85},"last_run":{"id":"evr-1","metrics":{"decision_accuracy":{"k":19,"n":20,"lo":0.75,"hi":0.99}},"passed":true}},{"id":"dockets","must_pass":{"completed":1.0},"last_run":null}]}"#),
            "/package": j(#"{"manifest":{"images":{"acme-lab":"reg/labs/acme-lab:oss-123","postgres":"postgres:16-alpine"},"env":{"ACME_MODE":"stub"},"evals":["intents"],"install":"install.sh"}}"#),
            "/deploys": j(#"{"deploys":[{"target":"hypothesys-prod","path":"staging-verified freight → Kargo prod"},{"target":"acme-vm","kind":"docker compose bundle","path":"install.sh: pre-flight"}]}"#),
        ], lastIntake: intake, sampleCase: j(#"{"id":"case-1","state":"needs_review","steps":[{"role":"checker","agent":"citation + guard checker","output_summary":"17/17 citations verified","lab_call":{}}]}"#))
    }

    func testJSONValuePathsAndText() throws {
        let v = Self.intake
        XCTAssertEqual(v.at("input_safety.sha256")?.string, "a209")
        XCTAssertEqual(v["intents"]?[0]?["score"]?.double, 0.85)
        XCTAssertEqual(v["intents"]?[0]?["present"]?.bool, true)
        XCTAssertTrue(v["refinement"]?.isNull == true)
        XCTAssertNil(v.at("nope.deeper"))
        XCTAssertEqual(try JSONValue(data: Data(v.text.utf8)), v, "round-trips through its own text")
        let coded = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(v))
        XCTAssertEqual(coded, v)
    }

    func testTheMapHasAll85CapabilitiesInSixStages() {
        XCTAssertEqual(Blueprint.all.count, 85)
        XCTAssertEqual(Blueprint.stages.map { Blueprint.capabilities($0).count }, [15, 15, 14, 13, 14, 14])
        XCTAssertEqual(Set(Blueprint.all.map(\.id)).count, 85, "names unique within a stage")
        XCTAssertTrue(Blueprint.all.allSatisfy { !$0.evidence.isEmpty && !$0.whereInOneRoof.isEmpty })
    }

    func testEvidenceIsNeverAssumed() {
        let empty = SystemSnapshot()
        for c in Blueprint.all {
            let (st, why) = c.status(in: empty)
            XCTAssertNotEqual(st, .live, "\(c.name) is live with no system: \(why)")
        }
        let s = Self.snapshot()
        func status(_ stage: Place, _ name: String, _ snap: SystemSnapshot? = nil) -> Capability.Status {
            Blueprint.capabilities(stage).first { $0.name == name }!.status(in: snap ?? s).0
        }
        XCTAssertEqual(status(.intake, "REST API"), .live)
        XCTAssertEqual(status(.intake, "Routing"), .unproven, "needs one intake answer")
        XCTAssertEqual(status(.intake, "Routing", Self.snapshot(intake: Self.intake)), .live)
        XCTAssertEqual(status(.intake, "Restrictions as code", Self.snapshot(intake: Self.intake)), .live)
        XCTAssertEqual(status(.factory, "Connectors"), .live, "the recipe has an outbox committer")
        XCTAssertEqual(status(.factory, "Citation verifier"), .live)
        XCTAssertEqual(status(.factory, "Circuit breakers"), .missing)
        XCTAssertEqual(status(.factory, "Pattern library"), .studio)
        XCTAssertEqual(status(.agents, "Classic models"), .live)
        XCTAssertEqual(status(.agents, "Reviewer verdicts"), .live)
        XCTAssertEqual(status(.ship, "Compliance and agreements"), .missing)
        XCTAssertEqual(status(.ship, "On the customer's premises"), .live)
        let c = CoverageCount.of(Blueprint.all, in: Self.snapshot(intake: Self.intake))
        XCTAssertEqual(c.total, 85)
        XCTAssertGreaterThan(c.provided, 60)
    }

    func testClientTimesCallsAndExplainsSignIn() throws {
        let c = SystemClient(StudioSystem(id: "t", name: "T", baseURL: "http://x/", token: "tok", placement: "test"))
        var seen: URLRequest?
        c.transport = { r in seen = r; return r.url!.path == "/health" ? (200, Data(#"{"status":"ok"}"#.utf8)) : (302, Data()) }
        XCTAssertEqual(try c.get("/health")["status"]?.string, "ok")
        XCTAssertEqual(seen?.url?.absoluteString, "http://x/health")
        XCTAssertEqual(seen?.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
        XCTAssertThrowsError(try c.get("/control")) { XCTAssertTrue("\($0.localizedDescription)".contains("sign-in")) }
        XCTAssertEqual(c.calls.map(\.status), [200, 302])
        let snap = SystemSnapshot.take(c)
        XCTAssertTrue(snap.reachable)
        XCTAssertEqual(snap.failures.count, SystemSnapshot.readPaths.count - 1)
    }

    func testSystemsAlwaysIncludeAcme() {
        let f = NSTemporaryDirectory() + "systems-\(UUID().uuidString.prefix(6)).json"
        defer { try? FileManager.default.removeItem(atPath: f) }
        XCTAssertEqual(StudioSystems.load(from: f).map(\.id), ["acme-local"])
        StudioSystems.save([StudioSystem(id: "vm", name: "Acme VM", baseURL: "http://vm:8113", placement: "customer VM")], to: f)
        XCTAssertEqual(StudioSystems.load(from: f).map(\.id), ["acme-local", "vm"])
    }

    // Intake

    func testIntakeRequestShape() {
        XCTAssertEqual(IntakeRequest(text: "hi").problems(), [])
        XCTAssertTrue(IntakeRequest(channel: "fax", text: "hi").problems().contains { $0.contains("channel must be") })
        XCTAssertTrue(IntakeRequest(text: " ").problems().contains("a request needs text or an attachment"))
        XCTAssertTrue(IntakeRequest(channel: "mailbox", text: "hi", sender: "x").problems().contains { $0.contains("sender's address") })
        XCTAssertTrue(IntakeRequest(channel: "upload", text: "hi").problems().contains("an upload needs a file"))
        let big = IntakeRequest(channel: "upload", text: "", attachments: ["/a/b.pdf"]).problems { _ in 30 * 1024 * 1024 }
        XCTAssertTrue(big.contains { $0.contains("over 25 MB") })
        let body = IntakeRequest(channel: "upload", text: "see file", attachments: ["/a/b.pdf"]).body { _ in Data("PDF".utf8) }
        XCTAssertEqual(body["attachments"]?[0]?["filename"]?.string, "b.pdf")
        XCTAssertEqual(body["attachments"]?[0]?["content_b64"]?.string, Data("PDF".utf8).base64EncodedString())
        XCTAssertEqual(body["attachments"]?[0]?["content_type"]?.string, "application/pdf")
    }

    // Evals

    func testWilsonMatchesTheEngine() {
        let r = Rate(20, 20)   // the engine reports lo 0.8389 for 20/20
        XCTAssertEqual(r.lo!, 0.8389, accuracy: 0.0005)
        XCTAssertEqual(r.hi, 1)
        XCTAssertEqual(Rate(0, 20).hi!, 0.1611, accuracy: 0.0005)
        XCTAssertNil(Rate(0, 0).rate)
        XCTAssertEqual(Rate(0, 0).line, "— (n=0)")
        XCTAssertEqual(Rate(19, 20).line, "95% (76–99%, n=20)")
    }

    func testMetricsLibrary() {
        let c = StudioMetrics.confusion(expected: [["a"], ["a", "b"], []], predicted: [["a"], ["a"], ["c"]])
        XCTAssertEqual(c, StudioMetrics.Confusion(tp: 2, fp: 1, fn: 1, tn: 0))
        XCTAssertEqual(c.f1!, 2.0 / 3.0, accuracy: 1e-9)
        XCTAssertEqual(StudioMetrics.ece([(0.9, true), (0.9, false)])!, 0.4, accuracy: 1e-9)
        XCTAssertEqual(StudioMetrics.ece([(1.0, true), (0.0, false)])!, 0, accuracy: 1e-9)
        XCTAssertEqual(StudioMetrics.silentErrors([(0.95, false, false), (0.95, false, true), (0.5, false, false)]).k, 1)
        let split = StudioMetrics.bySource([("syn", true), ("syn", false), ("real", true)], source: { $0.0 }, ok: { $0.1 })
        XCTAssertEqual(split.map(\.source), ["real", "syn"], "never pooled")
    }

    func testExamRunsAndTheGate() {
        let sets = Self.snapshot().body("/evals")!["sets"]!.array.compactMap(ExamRun.from)
        XCTAssertEqual(sets.map(\.set), ["intents", "dockets"])
        XCTAssertTrue(sets[0].gatePasses)
        XCTAssertEqual(sets[0].gateLine, "passes 1 bar")
        XCTAssertFalse(sets[1].gatePasses, "never run = not passed")
        XCTAssertEqual(sets[1].gateLine, "not run yet")
        let pkg = PackageChecks.run(Self.snapshot().body("/package")!["manifest"]!)
        XCTAssertTrue(pkg.allSatisfy(\.ok), "\(pkg)")
        XCTAssertTrue(PromotionGate.decide(exams: [sets[0]], package: pkg).ok)
        let bad = PromotionGate.decide(exams: sets, package: pkg)
        XCTAssertFalse(bad.ok)
        XCTAssertTrue(bad.reasons.contains { $0.hasPrefix("dockets") })
    }

    // Ship

    func testPackageChecksCatchFloatingImagesAndSecrets() {
        let fakeKey = "sk" + "-" + String(repeating: "a", count: 21)   // built at run time: the release check scans tracked files for keys
        let m = JSONValue.object(["images": .object(["a": .string("reg/a:latest"), "b": .string("reg/b"), "c": .string("reg/c@sha256:abc")]),
                                  "env": .object(["KEY": .string(fakeKey)])])
        let f = PackageChecks.run(m)
        XCTAssertEqual(f.first { $0.check == "Pinned images" }?.detail, "floating: a, b")
        XCTAssertFalse(f.first { $0.check == "No secrets in the package" }!.ok)
        XCTAssertFalse(f.first { $0.check == "Install path" }!.ok)
    }

    func testBundlesKeepThePreviousVersion() throws {
        let b = BundleStore(dir: NSTemporaryDirectory() + "bundles-\(UUID().uuidString.prefix(6))")
        defer { try? FileManager.default.removeItem(atPath: b.dir) }
        _ = try b.save(Data("one".utf8), system: "acme", version: "0.1.0")
        Thread.sleep(forTimeInterval: 0.02)
        _ = try b.save(Data("two!".utf8), system: "acme", version: "0.1.1")
        XCTAssertEqual(b.list(system: "acme").map(\.version), ["0.1.1", "0.1.0"])
        XCTAssertEqual(b.list(system: "acme").last?.bytes, 3)
    }

    // Agents

    func testAgentDefinitionsAndCatalogue() {
        let s = Self.snapshot()
        let defs = AgentDefinition.fromRecipes(s.body("/factory/recipes")!, system: "Acme Lab")
        XCTAssertEqual(defs.map(\.name), ["mock ERP/CRM outbox", "energy-lab-2"])
        XCTAssertEqual(defs[0].permissions, "writes through the outbox only")
        XCTAssertEqual(defs[1].serving, "CPU (ONNX)")
        let cat = ModelCatalogue.from(control: s.body("/control")!)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: cat.map { ($0.model, $0.kind) }),
                       ["claude-haiku-4-5": .closed, "moonshot/kimi-k3": .openWeight, "ed-minilm-l6-3way": .classic, "rules": .rules])
        XCTAssertEqual(cat.first { $0.model == "rules" }?.dataClasses, ["public", "restricted"])
    }

    // Train

    func testDataBoundaryAndJobs() throws {
        XCTAssertEqual(DataBoundary.allowed("restricted"), [.customer])
        XCTAssertEqual(DataBoundary.allowed("confidential"), [.thisMac, .customer])
        var j = TrainJob(title: "t", template: "classic", command: "python train.py --data {dataset}", dir: "/nope", dataClass: "restricted", target: .hostedGPU)
        let p = j.problems
        XCTAssertTrue(p.contains { $0.contains("placeholders") })
        XCTAssertTrue(p.contains { $0.contains("restricted data may train only on") })
        XCTAssertTrue(p.contains("a hosted GPU job needs a dollar cap"))
        let dir = NSTemporaryDirectory()
        j = TrainJob(title: "t", template: "classic", command: "echo working; echo 'METRIC loss=0.25 f1=0.9'", dir: dir, budgetMinutes: 1)
        XCTAssertEqual(j.problems, [])
        let done = TrainRunner.run(j)
        XCTAssertEqual(done.status, .done)
        XCTAssertEqual(done.metrics, ["loss": 0.25, "f1": 0.9])
        var other = done; other.metrics["loss"] = 0.2; other.command = "echo other"
        let cmp = Comparison.of(done, other)
        XCTAssertEqual(cmp.rows.first { $0.name == "loss" }?.differs, true)
        XCTAssertEqual(cmp.rows.first { $0.name == "f1" }?.differs, false)
        XCTAssertEqual(TrainRunner.run(TrainJob(title: "s", template: "x", command: "exit 2", dir: dir)).status, .failed)
    }

    func testDatasetsRegistryExportAndLabelNext() throws {
        let dir = NSTemporaryDirectory() + "train-\(UUID().uuidString.prefix(6))"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        try "{\"a\":1}\n{\"a\":2}\n".write(toFile: dir + "/x.jsonl", atomically: true, encoding: .utf8)
        let v1 = try XCTUnwrap(DatasetVersion.make(name: "pairs", files: [dir + "/x.jsonl"], dataClass: "synthetic", heldOut: ["negation"]))
        XCTAssertEqual(v1.items, 2)
        XCTAssertEqual(v1.hash.count, 64)
        try "{\"a\":1}\n".write(toFile: dir + "/x.jsonl", atomically: true, encoding: .utf8)
        XCTAssertNotEqual(DatasetVersion.make(name: "pairs", files: [dir + "/x.jsonl"], dataClass: "synthetic")?.hash, v1.hash, "content changes the version")

        let reg = ModelRegistry(file: dir + "/reg.json")
        let a = reg.register(name: "matcher", artifact: "m1.onnx", dataset: v1.id, job: "j1", exams: ["f1": 0.85])
        let b = reg.register(name: "matcher", artifact: "m2.onnx", dataset: v1.id, job: "j2", exams: ["f1": 0.88])
        XCTAssertEqual(b.id, "matcher:v2")
        XCTAssertEqual(reg.lineage(b.id).map(\.id), ["matcher:v2", "matcher:v1"])
        XCTAssertEqual(a.parent, nil)

        let rows = try JSONValue(data: Data(#"[{"id":"w1","text":"mail ap@vendor.example or +1 (555) 010-2000"},{"id":"w1","text":"dup"},{"id":"w2","iban":"DE89370400440532013000"}]"#.utf8)).array
        let out = RecordExport.jsonl(rows)
        XCTAssertEqual(out.kept, 2); XCTAssertEqual(out.duplicates, 1)
        XCTAssertTrue(out.text.contains("[email]") && out.text.contains("[phone]") && out.text.contains("[account]"))
        XCTAssertFalse(out.text.contains("ap@vendor"))

        let s = Self.snapshot()
        let q = ActiveLearning.queue(cases: s.body("/cases")!["cases"]!.array, work: s.body("/record/work")!["work"]!.array)
        XCTAssertEqual(q.first?.why, "a person said reject", "corrections first")
    }
}

extension StudioTests {
    func testExamDetailScoresTheItems() throws {
        let run = try JSONValue(data: Data(#"""
        {"id":"evr-1","eval_set":"intents","mode":"stub","source":"evals/golden/intents.jsonl","results":[
          {"id":"a","expected":["x"],"got":["x"],"ok":true},
          {"id":"b","expected":["x","y"],"got":["x"],"ok":false},
          {"id":"c","expected":[],"got":["z"],"ok":false}]}
        """#.utf8))
        let d = ExamDetail.from(run: run)
        XCTAssertEqual(d.items, 3)
        XCTAssertEqual(d.ok.k, 1)
        XCTAssertEqual(d.confusion, StudioMetrics.Confusion(tp: 2, fp: 1, fn: 1, tn: 0))
        XCTAssertNil(d.ece, "no confidence in the items: no ECE, never a made-up one")
        XCTAssertTrue(d.synthetic)
        XCTAssertEqual(d.failures, ["b: expected x,y got x", "c: expected  got z"])
        let withConf = try JSONValue(data: Data(#"{"results":[{"ok":true,"confidence":0.9},{"ok":false,"confidence":0.9}]}"#.utf8))
        XCTAssertEqual(ExamDetail.from(run: withConf).ece!, 0.4, accuracy: 1e-9)
    }
}
