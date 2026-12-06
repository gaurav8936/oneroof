import XCTest
@testable import OneRoofCore

/// Renewals example · The renewals desk (`examples/vendor-renewals`): a brand-new use case built on New system's documents
/// archetype and extended by hand (three command blocks, a renewal intent, per-field data classes, a cast with rules;
/// Blueprint v2: `split_schedule` cuts the fees out before the hosted readers).
/// It stays green: the six answers still choose the archetype, the project checks clean with no warnings, every trial
/// passes and every fault is safe, five runs give the same outcome, each contract gets its decision, pricing never
/// reaches a model, a command block sees the carried outputs and the rig's date, and the manifest lists every file.
final class RenewalsUseCaseTests: XCTestCase {
    static var project: String {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("examples/vendor-renewals").path
    }

    func tmp(_ name: String) -> String {
        let d = NSTemporaryDirectory() + "renewals-\(name)-\(UUID().uuidString)"
        addTeardownBlock { try? FileManager.default.removeItem(atPath: d) }
        return d
    }

    /// The project copied to a scratch folder (tests that edit it never touch the example).
    func copy(_ name: String) throws -> String {
        let d = tmp(name)
        try FileManager.default.copyItem(atPath: Self.project, toPath: d)
        return d
    }

    func trials(_ project: String, _ args: [String] = []) -> (code: Int32, out: String) {
        var o = "", e = ""
        let code = TrialsCLI(cwd: project, out: { o += $0 + "\n" }, err: { e += $0 + "\n" })
            .run(["run", "--project", project, "--mode", "mock", "--no-store"] + args)
        return (code, o + e)
    }

    // MARK: Stage 1 · the six answers

    func testTheSixAnswersStillChooseTheDocumentsArchetype() throws {
        let d = try XCTUnwrap(FileManager.default.contents(atPath: Self.project + "/new-system/answers.json"))
        let answers = try JSONDecoder().decode(SixAnswers.self, from: d)
        let plan = NewSystemPlan(answers)
        XCTAssertEqual(plan.archetypes, [.documents])
        XCTAssertFalse(plan.archetypeGuessed)
        let ids = Set(plan.blocks.map(\.id))
        for b in ["read", "prove", "strong", "signoff", "write"] { XCTAssertTrue(ids.contains(b), "\(b) in \(ids.sorted())") }
        XCTAssertEqual(plan.blocks.filter { $0.id.hasPrefix("lock_") }.count, 2, "two locks: the termination notice and pricing")
        XCTAssertFalse(plan.blocks.contains { $0.ghost }, "all six answered: no ghost block")
    }

    // MARK: The gate: check, trials, determinism

    func testTheProjectChecksCleanWithNoWarnings() {
        let r = ProjectCheck.run(project: Self.project)
        XCTAssertEqual(r.errors, 0, r.text)
        XCTAssertEqual(r.warnings, 0, r.text)
    }

    func testEveryTrialPassesAndEveryFaultIsSafe() {
        let run = trials(Self.project)
        XCTAssertEqual(run.code, 0, run.out)
        XCTAssertTrue(run.out.contains("15/15 · 0 failed · 0 changed · 0 skipped"), run.out)
        let faults = trials(Self.project, ["--only", "reader-times-out,price-code-fails,register-write-fails-twice"])
        XCTAssertEqual(faults.code, 0, faults.out)
        XCTAssertTrue(faults.out.contains("3/3 · 0 failed"), faults.out)
    }

    func testFiveRunsGiveTheSameOutcome() throws {
        func outcome() throws -> String {
            let out = tmp("run") + ".json"
            _ = TrialsCLI(cwd: Self.project, out: { _ in }, err: { _ in })
                .run(["run", "--project", Self.project, "--mode", "mock", "--no-store", "--json", out])
            let v = try XCTUnwrap(FileManager.default.contents(atPath: out).flatMap { try? JSONValue(data: $0) })
            // Wall-clock timings are the only thing allowed to differ.
            func strip(_ v: JSONValue) -> JSONValue {
                switch v {
                case .object(let o): return .object(o.filter { !["seconds", "spent_seconds"].contains($0.key) }.mapValues(strip))
                case .array(let a): return .array(a.map(strip))
                case .string(let s): return .string(s.replacingOccurrences(of: #"took [0-9.]+ s"#, with: "took <t> s", options: .regularExpression))
                default: return v
                }
            }
            return strip(v).text
        }
        let first = try outcome()
        for i in 2...5 { XCTAssertEqual(try outcome(), first, "run \(i) differs from run 1") }
    }

    // MARK: Factory · what each contract gets

    func testEachContractGetsItsRecommendation() throws {
        // By scenario id: a sample id picks the first scenario built on it, which can be a fault story (r02 → price-code-fails).
        let want = ["r01-brightfern-renew": "renew", "r02-quillmoor-renegotiate": "renegotiate", "r03-tamberlake-terminate": "terminate",
                    "r04-ospreyridge-notice-missed": "person", "r05-hollowmere-over-limit": "renew", "r06-larchwood-second-read": "renew",
                    "r07-silverbirch-term-cap": "renegotiate", "r08-cindergate-no-fee-schedule": "person"]
        func rehearse(_ sample: String) throws -> Rehearsal {
            let s = try RehearseSession.open(projectRoot: Self.project, recipe: "contract-renewal")
            XCTAssertTrue(s.blockers.isEmpty, s.blockers.joined(separator: "; "))
            return try s.rehearse(sample)
        }
        for (sample, decision) in want.sorted(by: { $0.key < $1.key }) {
            let r = try rehearse(sample)
            XCTAssertTrue(r.matches, "\(sample): \(r.actualOutcome)")
            let decide = try XCTUnwrap(r.steps.first { $0.block == "decide" }, sample)
            XCTAssertEqual(decide.mode, "real", "\(sample): the decision is code")
            // A step's output line is the block's summary: "<decision>: <reasons>".
            XCTAssertTrue(decide.output.hasPrefix("\(decision):"), "\(sample) should be \(decision): \(decide.output)")
            XCTAssertEqual(r.summary.hostedCalls, 0, "\(sample): stand-in recordings only")
        }
        // Brightfern's notice deadline (2027-01-30) is 56 days from the rig's today (2026-12-05).
        XCTAssertTrue(try rehearse("r01-brightfern-renew").steps.first { $0.block == "decide" }?.output.contains("in 56 days") ?? false)
        // The over-limit renewal is still a renewal: the limit changes who approves, not what is recommended.
        XCTAssertTrue(try rehearse("r05-hollowmere-over-limit").steps.first { $0.block == "decide" }?.output.contains("the controller approves") ?? false)
        // The second read climbs the ladder for one term only.
        XCTAssertEqual(try rehearse("r06-larchwood-second-read").steps.first { $0.block == "second_read" }?.mode, "mock")
        XCTAssertNil(try rehearse("r01-brightfern-renew").steps.first { $0.block == "second_read" }, "a clean read skips the strong reader")
    }

    func testACommandBlockSeesTheCarriedOutputsAndTheRigsDate() throws {
        // A scratch copy whose decide block only reports what it was given, on a rig clock far from today's date.
        let p = try copy("command")
        let stub = """
        #!/usr/bin/env python3
        import json, sys
        i = json.load(sys.stdin)["input"]
        f = (i.get("carried") or {}).get("read_terms.fields")
        print(json.dumps({"result": "ok", "outputs": {"decision": "renew", "approver": "procurement-lead"},
                          "summary": f"today {i.get('today', 'none')} · read_terms.fields {len(f) if isinstance(f, list) else 'missing'} records"}))
        """
        try stub.write(toFile: p + "/tools/renewal-decision.py", atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: p + "/tools/renewal-decision.py")
        let rig = p + "/trials/rig.yaml"
        let text = try String(contentsOfFile: rig, encoding: .utf8)
        XCTAssertTrue(text.contains("\"today\": \"2026-12-05\""))
        try text.replacingOccurrences(of: "\"today\": \"2026-12-05\"", with: "\"today\": \"2031-06-30\"")
            .write(toFile: rig, atomically: true, encoding: .utf8)
        let r = try RehearseSession.open(projectRoot: p, recipe: "contract-renewal").rehearse("r01-brightfern-renew")
        let decide = try XCTUnwrap(r.steps.first { $0.block == "decide" })
        XCTAssertEqual(decide.output, "today 2031-06-30 · read_terms.fields 5 records",
                       "the block gets the reader's five fields as records, and today from the rig's virtual clock")
    }

    // MARK: Data classes · pricing never reaches a model

    func testPricingIsRestrictedAndOnlyCodeReadsIt() throws {
        let ints = try XCTUnwrap(SystemProjectChecks.read(Self.project, "intake/intents.json")?["intents"]?.array)
        let renewal = try XCTUnwrap(ints.first { $0["id"]?.string == "vendor_renewal_review" })
        XCTAssertEqual(renewal["fields"]?["renewal_annual_usd"]?.string, "restricted")
        XCTAssertEqual(renewal["fields"]?["notice_days"]?.string, "confidential")
        for reader in ["fast-reader", "strong-reader"] {
            let a = try XCTUnwrap(SystemProjectChecks.read(Self.project, "agents/\(reader).yaml"))
            XCTAssertNil(a["fields"]?["renewal_annual_usd"], "\(reader) is never given pricing")
        }
        // No recording of a model reader names a price field.
        let rec = String(decoding: FileManager.default.contents(atPath: Self.project + "/data/recordings/fast-reader.jsonl") ?? Data(), as: UTF8.self)
        XCTAssertFalse(rec.contains("annual_usd"))
        // Give the hosted reader a price field and C2 refuses it.
        let p = try copy("c2")
        let path = p + "/agents/fast-reader.yaml"
        var agent = try XCTUnwrap(SystemProjectChecks.read(p, "agents/fast-reader.yaml")?.object)
        var fields = agent["fields"]?.object ?? [:]
        fields["renewal_annual_usd"] = "restricted"
        agent["fields"] = .object(fields)
        try Data(JSONValue.object(agent).text.utf8).write(to: URL(fileURLWithPath: path))
        let r = ProjectCheck.run(project: p)
        XCTAssertGreaterThan(r.errors, 0, r.text)
        XCTAssertTrue(r.text.contains("C2"), r.text)
    }

    // MARK: Blueprint v2 · the fees never reach a hosted block

    /// D94's request-block trace found the first build's leak: the restricted fees came in with the request (inside the
    /// contract text, Schedule A) and reached both hosted readers. `split_schedule` (code) now cuts Schedule A out before
    /// the readers and hands it only to `price`. Proved two ways: C2 on the request-block trace, and what the readers are
    /// actually sent.
    func testTheFeesNeverReachAHostedBlockAndTheReadersNeverSeeScheduleA() throws {
        let ctx = CheckContext.load(project: Self.project)
        let g = try RecipeCodec().load(URL(fileURLWithPath: Self.project + "/recipes/contract-renewal.yaml")).graph
        let trace = FieldTrace.trace(g, ctx)
        for fee in ["current_annual_usd", "renewal_annual_usd"] {
            let f = try XCTUnwrap(trace.field(fee), fee)
            XCTAssertEqual(f.dataClass, "restricted")
            XCTAssertEqual(f.entries.first, "split_schedule", "the request enters at the split")
            for hosted in ["read_terms", "second_read"] { XCTAssertFalse(f.reached.contains(hosted), "\(fee) never reaches \(hosted)") }
            XCTAssertTrue(f.reached.contains("price"), "\(fee) reaches the price code")
        }
        XCTAssertTrue(CanvasChecks.run(g, ctx).filter { $0.check == "C2" }.isEmpty)
        // Without the split's route the same trace flags both readers (the first build's finding).
        let p = try copy("no-split")
        var a = try XCTUnwrap(SystemProjectChecks.read(p, "agents/split-schedule.yaml")?.object)
        a["field_routes"] = nil
        try Data(JSONValue.object(a).text.utf8).write(to: URL(fileURLWithPath: p + "/agents/split-schedule.yaml"))
        let leak = CanvasChecks.run(try RecipeCodec().load(URL(fileURLWithPath: p + "/recipes/contract-renewal.yaml")).graph, CheckContext.load(project: p))
            .filter { $0.check == "C2" }
        XCTAssertEqual(Set(leak.flatMap(\.blocks)), ["read_terms", "second_read"], leak.map(\.message).joined(separator: "\n"))

        // What the readers are shown: every reader step carries the cut text, and it holds no Schedule A and no fee.
        let project0 = try SystemProject.load(Self.project)
        let runs = ScenarioRunner(project: project0).run(ScenarioCodec.load(project0).scenarios.filter { ["r01-brightfern-renew", "r06-larchwood-second-read"].contains($0.id) })
        XCTAssertEqual(runs.runs.count, 2)
        for run in runs.runs {
            let steps = run.evidence?.finalCase["steps"]?.array ?? []
            let readers = steps.filter { ["fast_reader", "strong_reader"].contains($0["role"]?.string ?? "") && $0["mode"]?.string != "skipped" }
            XCTAssertFalse(readers.isEmpty, run.scenario)
            for st in readers {
                let shown = st["input"]?["shown"]
                XCTAssertEqual(shown?["by"]?.string, "split_schedule", "\(run.scenario): shown by the split")
                let text = try XCTUnwrap(shown?["text"]?.string, run.scenario)
                // Clause 4 may still say "Schedule A sets out the fees"; the schedule itself (its heading and lines) is gone.
                XCTAssertFalse(text.contains("SCHEDULE A - FEES"), "\(run.scenario) \(st["role"]?.string ?? ""): never sees Schedule A")
                XCTAssertFalse(text.contains("annual fee") || text.contains("USD "), "\(run.scenario): never sees a fee")
            }
            let price = try XCTUnwrap(steps.first { $0["role"]?.string == "price" }, run.scenario)
            XCTAssertTrue(price["input"]?["carried"]?["split_schedule.schedule"]?["lines"]?.text.contains("annual fee: USD") == true, "\(run.scenario): the price code gets the schedule")
        }
        // And a real reader slot is sent only the cut text (captured from the slot call, nothing answered by a model).
        final class Seen: @unchecked Sendable { let lock = NSLock(); var payloads: [JSONValue] = []; func add(_ v: JSONValue) { lock.lock(); payloads.append(v); lock.unlock() } }
        let seen = Seen()
        let project = try SystemProject.load(Self.project)
        var plan = RealSlotPlan.standIns(project: project)
        plan.roles["fast-reader"] = Slot(kind: .command, command: ["/bin/cat"])
        var runner = RealModeRunner(project: project, mode: .mixed, plan: plan)
        runner.skipAcceptance = true
        runner.stub = { _, _, role, input in
            guard role == "fast-reader" else { return nil }
            seen.add(input)
            return .failure(SlotError("captured"))
        }
        _ = runner.run(ScenarioCodec.load(project).scenarios.filter { $0.id == "r01-brightfern-renew" })
        XCTAssertFalse(seen.payloads.isEmpty, "the reader slot was called")
        for v in seen.payloads {
            let text = try XCTUnwrap(v["text"]?.string, "the reader slot is sent the shown text")
            XCTAssertTrue(text.contains("renews automatically"))
            XCTAssertFalse(text.contains("SCHEDULE A - FEES") || text.contains("84,000") || text.contains("86,100"), text)
        }
    }

    // MARK: Intake · near misses stay with a person

    func testNearMissesNeverRouteAndTheLockGoesToAPerson() {
        let run = trials(Self.project, ["--only", "near-miss-auto-renew-question,near-miss-new-msa,lock-termination-notice,refused-pay-renewal-invoice"])
        XCTAssertEqual(run.code, 0, run.out)
        XCTAssertTrue(run.out.contains("4/4 · 0 failed"), run.out)
    }

    // MARK: The files

    func testTheManifestListsEveryFileAndEveryVendorIsFictitious() throws {
        let m = SystemProjectChecks.checkManifest(Self.project, classes: ["synthetic"])
        XCTAssertTrue(m.findings.allSatisfy(\.ok), m.findings.filter { !$0.ok }.map { "\($0.file): \($0.message)" }.joined(separator: "\n"))
        for f in try FileManager.default.contentsOfDirectory(atPath: Self.project + "/data/documents/renewal") where f.hasSuffix(".txt") {
            let text = try String(contentsOfFile: Self.project + "/data/documents/renewal/" + f, encoding: .utf8)
            XCTAssertTrue(text.contains("fictitious"), "\(f) says it is fictitious")
        }
    }
}
