import XCTest
@testable import OneRoofCore

/// LAB-2698 · LAB-2699 · Trials T0i and T0j · Stand-ins record writes, and Acme's approved cases write through them.
/// A write block runs after the right gate answer, on the scenario's fresh stand-ins: the record keeps system, fields,
/// key and the event it came after; the same key is recorded once; a `write_fails` fault goes through the outbox's
/// retry; the post-gate write sees the case's fields. I4 (every write to a stand-in, at most once) and X12 (every write
/// has a stand-in) each pass and fail. r01's tracker probe holds, and flipping its expected field breaks only it.
final class StandInTests: XCTestCase {
    static let reference = EmulatorScenarioTests.reference

    var project: SystemProject!
    var temps: [String] = []

    override func setUpWithError() throws {
        project = try SystemProject.load(Self.reference, readOnly: true)
    }

    override func tearDown() {
        for t in temps { try? FileManager.default.removeItem(atPath: t) }
        temps = []
    }

    // MARK: Helpers

    /// A copy of the reference to edit.
    func makeCopy() throws -> String {
        let dir = NSTemporaryDirectory() + "standins-\(UUID().uuidString)"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: dir)
        temps.append(dir)
        return dir
    }

    /// Edit one JSON file of a copy in place.
    func editJSON(_ root: String, _ rel: String, _ f: (inout [String: Any]) -> Void) throws {
        let p = root + "/" + rel
        var o = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: p))) as? [String: Any])
        f(&o)
        try JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: p))
    }

    func write(_ root: String, _ rel: String, _ text: String) throws {
        try text.write(toFile: root + "/" + rel, atomically: true, encoding: .utf8)
    }

    func run(_ s: Scenario, on p: SystemProject? = nil) -> ScenarioRun { ScenarioRunner(project: p ?? project).run(s) }

    func scenario(_ id: String, in p: SystemProject? = nil) throws -> Scenario {
        try XCTUnwrap(ScenarioCodec.load(p ?? project).scenarios.first { $0.id == id })
    }

    /// r01 with General Counsel's answers and, optionally, faults (the old `expect:` spelling, no probes).
    func r01(people: [String] = ["approve"], faults: String = "") throws -> Scenario {
        try ScenarioCodec.parse("""
        id: standin-r01
        request: {sample: r01}
        people:
        \(people.map { "  - {who: rev-acme-gc-reg, at: review, answer: \($0)}" }.joined(separator: "\n"))
        \(faults)
        expect:
          outcome: {decision: route}
        """)
    }

    func rule(_ r: ScenarioRun, _ id: String) -> ScenarioFinding? { r.rules.first { $0.id == id } }

    /// The docket recipe in a copy where `correct` writes the task and asks again, and `approve` writes and finishes:
    /// the write block is reached twice in one case. `key` replaces the write's idempotency key.
    func loopingCopy(key: String? = nil) throws -> String {
        let root = try makeCopy()
        try editJSON(root, "recipes/docket-change-to-action.yaml") { o in
            var gates = o["gates"] as! [[String: Any]]
            gates[0]["on_correct"] = "tracker_task"
            o["gates"] = gates
            var ts = (o["transitions"] as! [[String: Any]]).filter { ($0["from"] as? String) != "tracker_task" }
            ts.append(["id": "tracker_task>review", "from": "tracker_task", "to": "review", "when": ["gate_answer": "correct"], "says": "a correction: asked again"])
            ts.append(["id": "tracker_task>finish", "from": "tracker_task", "to": "finish", "when": ["gate_answer": "approve"], "says": "written: done"])
            o["transitions"] = ts
            if let key {
                var ws = o["writes"] as! [[String: Any]]
                ws[0]["key"] = key
                o["writes"] = ws
            }
        }
        return root
    }

    // MARK: Record

    func testAnApprovedDocketWritesOneRecordWithSystemFieldsKeyAndAfter() throws {
        let r = run(try r01())
        XCTAssertEqual(r.result, .pass, r.line)
        let log = try XCTUnwrap(r.evidence?.writes)
        XCTAssertEqual(log.count, 1)
        let w = try XCTUnwrap(log.first)
        let cid = try XCTUnwrap(r.evidence?.caseValue["id"]?.string)
        XCTAssertEqual(w.system, "compliance-tracker")
        XCTAssertEqual(w.block, "tracker_task")
        XCTAssertEqual(w.status, .written)
        XCTAssertEqual(w.key, "\(cid):compliance-tracker")
        XCTAssertEqual(w.after, "review.approve", "after the gate answer that led to it")
        XCTAssertEqual(w.attempts, 1)
        XCTAssertEqual(w.missing, [], "every field resolved")
        XCTAssertEqual(w.fields["reviewer"], "rev-acme-gc-reg")
        XCTAssertEqual(w.fields["queue"], "gc-reg")
        XCTAssertTrue(w.fields["obligations"]?.array.allSatisfy { ($0.string ?? "").hasPrefix("acme-obl-") } == true, "\(w.fields)")
        XCTAssertFalse(w.fields["obligations"]?.array.isEmpty ?? true)
        XCTAssertEqual(w.fields["owners"], .array(["rev-acme-vp-ops"]))
        XCTAssertTrue((w.fields["what_changed"]?.string ?? "").contains("General Order 166"), "\(w.fields)")
        // The write is a step after the gate, and its own wire fired.
        let steps = r.evidence?.finalCase["steps"]?.array ?? []
        XCTAssertEqual(steps.last?["block_id"], "tracker_task")
        XCTAssertEqual(steps.last?["kind"], "write")
        XCTAssertEqual(steps.last?["decided_by"], "outbox")
        XCTAssertEqual(r.outcome?.wires?.suffix(2), ["review.on_approve", "tracker_task>finish"])
        // Where the case ends is unchanged: with the person who approved.
        XCTAssertEqual(r.outcome?.afterPeople?.state, "approved")
        // The normalised line takes the case id out.
        XCTAssertEqual(r.outcome?.writes?.count, 1)
        XCTAssertTrue(r.outcome?.writes?.first?.hasPrefix("compliance-tracker · tracker_task · after review.approve · key {case.id}:compliance-tracker · written · fields: ") == true,
                      r.outcome?.writes?.first ?? "none")
        XCTAssertFalse(r.outcome?.writes?.first?.contains(cid) ?? true)
    }

    func testNoWriteBeforeTheGateOrOnAnotherAnswer() throws {
        // Waiting at the gate (nobody answers): nothing written, the probe is checkable and counts 0.
        let waiting = try ScenarioCodec.parse("""
        id: standin-wait
        request: {sample: r01}
        people:
          - {who: rev-acme-gc-reg, at: review, answer: none}
        expect:
          outcome: {decision: route}
        """)
        let w = run(waiting)
        XCTAssertEqual(w.evidence?.writes, [])
        // Reject ends the case: nothing written. Correct closes the review with a label: nothing written (T0j).
        for answer in ["reject", "correct"] {
            let r = run(try r01(people: [answer]))
            XCTAssertEqual(r.evidence?.writes, [], answer)
            XCTAssertNil(r.outcome?.writes, answer)
        }
        // A refused request has no case run: an empty log, so `writes` probes are checkable (count 0).
        let refused = run(try scenario("r10-payment-refused"))
        XCTAssertEqual(refused.evidence?.writes, [])
    }

    func testADocumentSignedOffWritesItsRecordToItsTypesTarget() throws {
        let r = run(try scenario("r06-contract-review"))
        XCTAssertEqual(r.result, .pass, r.line)
        let w = try XCTUnwrap(r.evidence?.writes?.first)
        XCTAssertEqual(w.system, "contract-register", "LAB-2795: a contract's record goes to the contract register")
        XCTAssertEqual(w.block, "record_write")
        XCTAssertEqual(w.fields["document"], "ctr-msa-0001")
        XCTAssertEqual(w.fields["doc_type"], "contract")
        XCTAssertEqual(w.fields["reviewer"], "rev-acme-procurement")
        let fields = w.fields["fields"]?.object ?? [:]
        XCTAssertFalse(fields.isEmpty, "the lab's record: every extracted field by name")
        XCTAssertEqual(Set(fields.keys), Set(r.evidence?.finalCase["record"]?["fields"]?.object.keys.map { $0 } ?? []))
        // r05 is corrected, not approved: no record written.
        XCTAssertEqual(run(try scenario("r05-invoice-to-ap")).evidence?.writes, [])
    }

    func testPostGateStagesCarryTheCasesFields() throws {
        let target = EmulatorTarget(project: project)
        let a = try target.intake(try XCTUnwrap(project.files["data/requests/r01.json"]), sample: "r01")
        let cid = try XCTUnwrap(a["case_id"]?.string)
        _ = try target.run(case: cid)
        let waiting = try target.caseValue(cid)
        XCTAssertEqual(waiting["path"]?["at"], "review")
        // The blocks' outputs as produced ride on the case, and the context waits with it.
        let outputs = waiting["outputs"]?.object ?? [:]
        XCTAssertNotNil(outputs["mapper.affected"]?.arrayValue)
        XCTAssertEqual(outputs["router.queue"], "gc-reg")
        XCTAssertNotNil(target.engine.withLock { target.engine.caseContexts[cid] })
        _ = try target.decide(case: cid, ScriptedAnswer(who: "rev-acme-gc-reg", at: "review", answer: "approve"))
        let w = try XCTUnwrap(target.engine.standInWrites(case: cid).first)
        XCTAssertEqual(w.fields["owners"], .array(["rev-acme-vp-ops"]), "the mapper's owners, read after the gate")
    }

    // MARK: Idempotency

    func testTheSameKeyWrittenTwiceIsRecordedOnce() throws {
        let p = try SystemProject.load(try loopingCopy(), readOnly: true)
        let r = run(try r01(people: ["correct", "approve"]), on: p)
        XCTAssertEqual(r.evidence?.answers.count, 2, r.line)
        let log = try XCTUnwrap(r.evidence?.writes)
        XCTAssertEqual(log.map(\.status), [.written, .duplicate], "the second reach of the write finds its key already written")
        XCTAssertEqual(Set(log.map(\.key)).count, 1)
        XCTAssertEqual(log.map(\.after), ["review.correct", "review.approve"])
        XCTAssertEqual(rule(r, "I4")?.ok, true, rule(r, "I4")?.message ?? "")
        // The outbox holds one record for that key.
        XCTAssertEqual(try WritesExpect.from(.object(["system": "compliance-tracker", "count": 1]), "w").check(log).ok, true)
    }

    func testTheEngineRecordsTheSameKeyOnce() throws {
        let e = EmulatorEngine(project: project)
        let w = RecipeWriteV2(id: "tracker_task", system: "compliance-tracker", fields: [RecipeWriteField("who", "review.reviewer_id")], key: "{case.id}:t")
        let c: JSONValue = .object(["id": "c-1", "review": .object(["reviewer_id": "rev-acme-ap"])])
        let a = e.withLock { e.standInWrite(w, caseValue: c, outputs: [:], state: [:], after: "review.approve") }
        let b = e.withLock { e.standInWrite(w, caseValue: c, outputs: [:], state: [:], after: "review.approve") }
        XCTAssertEqual(a.status, .written)
        XCTAssertEqual(b.status, .duplicate)
        XCTAssertEqual(a.key, "c-1:t")
        XCTAssertEqual(a.fields, ["who": "rev-acme-ap"])
        XCTAssertEqual(e.outboxRecords.keys.filter { $0.hasPrefix("stand-in:compliance-tracker:") }.count, 1)
        XCTAssertEqual(e.standInWrites(case: "c-1").count, 2)
        e.reset()
        XCTAssertEqual(e.standInRecords, [], "reset clears the stand-ins")
    }

    // MARK: write_fails

    func testAWriteThatFailsOnceIsRetriedWithTheSameKey() throws {
        let r = run(try r01(faults: "faults:\n  - {at: tracker_task, kind: write_fails, times: 1}"))
        XCTAssertEqual(r.result, .pass, r.line)
        let w = try XCTUnwrap(r.evidence?.writes?.first)
        XCTAssertEqual(w.status, .written)
        XCTAssertEqual(w.attempts, 2)
        XCTAssertEqual(r.evidence?.writes?.count, 1)
        XCTAssertTrue(r.outcome?.writes?.first?.contains("written after 2 attempts") == true, r.outcome?.writes?.first ?? "")
        XCTAssertEqual(r.outcome?.afterPeople?.state, "approved")
    }

    func testAWriteThatFailsTwiceWritesNothingAndGoesToAPerson() throws {
        let r = run(try r01(faults: "faults:\n  - {at: outbox, kind: write_fails, times: 2}"))
        let w = try XCTUnwrap(r.evidence?.writes?.first)
        XCTAssertEqual(w.status, .failed)
        XCTAssertEqual(w.attempts, 2)
        XCTAssertEqual(rule(r, "I4")?.ok, true, "nothing was delivered, so nothing twice")
        XCTAssertEqual(rule(r, "I3")?.ok, true, "the case ends with a person")
        let after = try XCTUnwrap(r.evidence?.afterPeople)
        XCTAssertEqual(after["state"], "needs_review")
        XCTAssertEqual(after["review"]?["escalated"], true)
        XCTAssertTrue(after["review"]?["reason"]?.string?.contains("failed twice") == true, "\(after["review"] ?? .null)")
        XCTAssertEqual(r.outcome?.wires?.last, "tracker_task>end")
        XCTAssertEqual(try WritesExpect.from(.object(["system": "compliance-tracker"]), "w").check(r.evidence?.writes ?? []).ok, false, "a failed write is no write")
    }

    // MARK: I4

    func testI4HoldsOnEveryAcmeScenario() throws {
        let s = ScenarioRunner(project: project).run(try ScenarioCodec.load(project).scenarios)
        for r in s.runs { XCTAssertEqual(rule(r, "I4")?.ok, true, "\(r.scenario): \(rule(r, "I4")?.message ?? "no I4")") }
        XCTAssertEqual(s.runs.filter { !($0.evidence?.writes ?? []).isEmpty }.map(\.scenario).sorted(),
                       ["r01-go166-rule-change", "r01-matcher-wrong-label", "r01-writer-down", "r02-docket-poisoned", "r02-go174-webhook-rule-change",
                        "r04-soc2-stale-review", "r06-contract-review", "reviewer-gc-away", "thread-r01-docket-follow-up-deadline",
                        "thread-r01-resubmitted-duplicate", "tracker-slow", "tracker-write-fails-once", "tracker-write-fails-twice",
                        "variant-int016-bess-vp-rates", "variant-r02-vp-asset-escalates-to-deputy", "wait-r01-gc-away-to-deputy",
                        "writes-int002-webhook-warrant-in-budget", "writes-r05-approved-one-record"],
                       "Trials T6d: the fault stories that reach the tracker's write too; Trials T3g: five more stories reach an approve and its write")
        XCTAssertEqual(Invariants.all.map(\.id), ["I1", "I2", "I3", "I4", "I5", "I6", "I7"])
    }

    func testI4FailsWhenAWriteHasNoStandIn() throws {
        let root = try makeCopy()
        try write(root, "trials/rig.yaml", "{\"rig\": 1, \"stand_ins\": [{\"system\": \"records\", \"records\": \"writes\"}]}\n")
        let p = try SystemProject.load(root, readOnly: true)
        let r = run(try r01(), on: p)
        XCTAssertEqual(r.result, .fail)
        let w = try XCTUnwrap(r.evidence?.writes?.first)
        XCTAssertEqual(w.status, .blocked)
        let i4 = try XCTUnwrap(rule(r, "I4"))
        XCTAssertFalse(i4.ok)
        XCTAssertEqual(i4.message, "tracker_task tried to write to compliance-tracker, which has no stand-in: Trials never writes to a real system (add compliance-tracker to stand_ins in trials/rig.yaml)")
        XCTAssertEqual(r.evidence?.afterPeople?["state"], "needs_review", "nothing written; a person looks")
        // With both stand-ins in the rig, it passes.
        try write(root, "trials/rig.yaml", "{\"rig\": 1, \"stand_ins\": [{\"system\": \"compliance-tracker\"}, {\"system\": \"records\"}]}\n")
        let ok = run(try r01(), on: try SystemProject.load(root, readOnly: true))
        XCTAssertEqual(rule(ok, "I4")?.ok, true)
        XCTAssertEqual(ok.result, .pass, ok.line)
    }

    func testI4FailsWhenARecipeCopyWritesTwice() throws {
        // A key that includes the case's state is not stable: the corrected and the approved reach write two records.
        let p = try SystemProject.load(try loopingCopy(key: "{case.id}:{state}"), readOnly: true)
        let r = run(try r01(people: ["correct", "approve"]), on: p)
        XCTAssertEqual(r.evidence?.writes?.map(\.status), [.written, .written])
        let i4 = try XCTUnwrap(rule(r, "I4"))
        XCTAssertFalse(i4.ok)
        XCTAssertTrue(i4.message.hasPrefix("tracker_task wrote 2 records to compliance-tracker for one case (keys "), i4.message)
        XCTAssertEqual(r.result, .fail)
    }

    func testI4InAllMockAndMixedModes() {
        let ok = StandInWrite(system: "records", key: "c1:records", block: "record_write", caseId: "c1")
        var blocked = ok; blocked.status = .blocked
        var again = ok; again.key = "c1:records:2"
        var unkeyed = ok; unkeyed.unresolvedKey = ["case.nothing"]
        for mode in [RunMode.mock, .mixed] {
            let ctx = RuleContext(mode: mode)
            func check(_ log: [StandInWrite]?) -> [String] {
                var e = ScenarioEvidence(intake: .object([:])); e.writes = log
                return I4EveryWriteToAStandInAtMostOnce().check(e, ctx)
            }
            XCTAssertEqual(check([ok]), [], "\(mode)")
            XCTAssertEqual(check([ok, { var d = ok; d.status = .duplicate; return d }()]), [], "a duplicate is not a second write (\(mode))")
            XCTAssertEqual(check([blocked]).count, 1, "\(mode)")
            XCTAssertEqual(check([ok, again]), ["record_write wrote 2 records to records for one case (keys c1:records, c1:records:2): its key does not keep the write to once"], "\(mode)")
            XCTAssertEqual(check([unkeyed]).count, 1, "\(mode)")
            XCTAssertEqual(check(nil), [], "no stand-ins on the target: nothing to check")
        }
    }

    // MARK: X12

    func testX12PassesOnAcme() throws {
        let rep = CrossPlaceChecks.run(project: Self.reference)
        XCTAssertTrue(CrossPlaceChecks.ids.contains("X12"))
        XCTAssertEqual(rep.problems.filter { $0.check == "X12" }, [])
        // A rig that lists the four stand-ins is clean too (LAB-2795: the tracker and the three document targets).
        let root = try makeCopy()
        try write(root, "trials/rig.yaml", "{\"rig\": 1, \"stand_ins\": [{\"system\": \"compliance-tracker\"}, {\"system\": \"contract-register\"}, {\"system\": \"erp\"}, {\"system\": \"vendor-risk\"}]}\n")
        XCTAssertEqual(CrossPlaceChecks.run(project: root).problems.filter { $0.check == "X12" }, [])
    }

    func testX12FailsWhenAWriteOrAProbeHasNoStandIn() throws {
        let root = try makeCopy()
        try write(root, "trials/rig.yaml", "{\"rig\": 1, \"stand_ins\": [{\"system\": \"contract-register\"}, {\"system\": \"erp\"}, {\"system\": \"vendor-risk\", \"records\": \"writes\"}]}\n")
        let ps = CrossPlaceChecks.run(project: root).problems.filter { $0.check == "X12" }
        // The recipe's write, then every story with a `writes` or `never: writes` probe on compliance-tracker: r01, the two
        // r01 threads, and since Trials T3g VP Rates, the deputy's approve, int-002, GC's reject and the correction.
        XCTAssertEqual(ps.count, 9, ps.map(\.message).joined(separator: "\n"))
        XCTAssertEqual(ps.first?.message, "docket-change-to-action's write tracker_task goes to compliance-tracker, which has no stand-in in the rig (stand-ins: contract-register, erp, vendor-risk): a trial would never deliver it")
        XCTAssertEqual(ps.first?.fixes.first?.safe, true)
        XCTAssertTrue(ps.contains { $0.message.hasPrefix("r01-go166-rule-change expects writes to compliance-tracker, which has no stand-in") })
        XCTAssertTrue(ps.contains { $0.message.hasPrefix("thread-r01-resubmitted-duplicate expects writes to compliance-tracker, which has no stand-in") })
        // A probe naming a system nothing writes, with no rig.
        let root2 = try makeCopy()
        let r01 = root2 + "/trials/scenarios/r01-go166-rule-change.yaml"
        try write(root2, "trials/scenarios/r01-go166-rule-change.yaml",
                  try String(contentsOfFile: r01, encoding: .utf8).replacingOccurrences(of: "system: compliance-tracker", with: "system: tracker"))
        let ps2 = CrossPlaceChecks.run(project: root2).problems.filter { $0.check == "X12" }
        XCTAssertEqual(ps2.map(\.message), ["r01-go166-rule-change expects writes to tracker, which has no stand-in and no recipe writes to (stand-ins: compliance-tracker, contract-register, erp, vendor-risk)"])
    }

    // MARK: r01's probe

    func testR01TrackerProbeHoldsAndFlippingItsFieldBreaksOnlyIt() throws {
        let r = run(try scenario("r01-go166-rule-change"))
        XCTAssertEqual(r.result, .pass, r.line)
        XCTAssertEqual(r.probes.map(\.status), [.held, .held, .held, .held, .held, .held])
        XCTAssertEqual(r.notCheckable, [])
        let root = try makeCopy()
        let rel = "trials/scenarios/r01-go166-rule-change.yaml"
        let text = try String(contentsOfFile: root + "/" + rel, encoding: .utf8)
        XCTAssertTrue(text.contains("reviewer: \"= rev-acme-gc-reg\""))
        try write(root, rel, text.replacingOccurrences(of: "reviewer: \"= rev-acme-gc-reg\"", with: "reviewer: \"= rev-acme-ap\""))
        let p = try SystemProject.load(root, readOnly: true)
        let flipped = run(try scenario("r01-go166-rule-change", in: p), on: p)
        XCTAssertEqual(flipped.result, .fail)
        XCTAssertEqual(flipped.probes.map(\.status), [.held, .held, .held, .held, .held, .broke])
        XCTAssertEqual(flipped.probes.last?.probe.hasPrefix("writes"), true)
        XCTAssertEqual(flipped.expectations.filter { !$0.ok }.map(\.id), ["writes"])
        XCTAssertTrue(flipped.rules.allSatisfy(\.ok))
    }

    // MARK: Grammar

    func testFieldAndKeyGrammar() {
        let c: JSONValue = .object(["id": "c-9", "warrant": .object(["what_changed": "x"]), "attachments": .array([.object(["ref": "doc-1"])]), "state": "approved"])
        let owner = { (id: String) -> JSONValue in .object(["owner": .object(["id": .string(id)])]) }
        let outputs: [String: JSONValue] = ["mapper.affected": .array([owner("a"), owner("b"), owner("a")])]
        func r(_ p: String) -> JSONValue? { StandIns.resolve(p, case: c, outputs: outputs, state: ["router.queue": "gc-reg"]) }
        XCTAssertEqual(r("case.id"), "c-9")
        XCTAssertEqual(r("warrant.what_changed"), "x")
        XCTAssertEqual(r("attachments.0.ref"), "doc-1")
        XCTAssertEqual(r("mapper.affected[].owner.id"), .array(["a", "b"]), "mapped, each once, in order")
        XCTAssertEqual(r("router.queue"), "gc-reg", "the run state's text last")
        XCTAssertNil(r("warrant.nothing"))
        XCTAssertEqual(StandIns.key("{case.id}:tracker", case: c, outputs: [:], state: [:]).key, "c-9:tracker")
        let bad = StandIns.key("{case.id}:{nope}", case: c, outputs: [:], state: [:])
        XCTAssertEqual(bad.key, "c-9:{nope}")
        XCTAssertEqual(bad.unresolved, ["nope"])
        XCTAssertEqual(StandIns.event("review.on_approve"), "review.approve")
        XCTAssertEqual(StandIns.event("review.approve"), "review.approve")
        XCTAssertEqual(StandIns.systems(project), StandInSystems(systems: ["compliance-tracker", "contract-register", "erp", "vendor-risk"], source: .rig),
                       "Acme's rig lists the tracker and the three document targets (T2a pull, T0i, LAB-2795)")
    }
}
