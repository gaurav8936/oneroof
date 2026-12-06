import XCTest
@testable import OneRoofCore

/// LAB-2613 / 2614 / 2615 · V2 F4a, and LAB-2537 / 2544 · SCN-H1a, H1b · The emulator walks a system recipe by its
/// transitions: r01 takes the guard's and the checker's escalate paths by condition (not by stage order), every trace step
/// carries its block id, `<stage>.result` and the declared outputs are in the run state, `on_missing` applies per block,
/// a command block runs a designer's own code part, and a gate's answer continues the recipe.
final class GraphExecutorTests: XCTestCase {
    static let reference = EmulatorScenarioTests.reference

    /// A writable copy of the reference (removed after the test).
    func copy(_ edit: (String) throws -> Void = { _ in }) throws -> SystemProject {
        let tmp = NSTemporaryDirectory() + "f4a-\(UUID().uuidString)"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: tmp)
        addTeardownBlock { try? FileManager.default.removeItem(atPath: tmp) }
        try edit(tmp)
        return try SystemProject.load(tmp)
    }

    func editRecipe(_ root: String, _ name: String, _ f: (inout [String: Any]) -> Void) throws {
        let p = root + "/recipes/\(name).yaml"
        var o = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: p))) as? [String: Any])
        f(&o)
        try JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: p))
    }

    /// Intake + run of one sample on a fresh engine; returns (engine, case, trace).
    func run(_ sample: String, project: SystemProject, faults: [Fault] = []) throws -> (EmulatorEngine, JSONValue, JSONValue) {
        let t = EmulatorTarget(project: project)
        if !faults.isEmpty { try t.setFaults(FaultPlan(faults)) }
        var body = try XCTUnwrap(project.requests.first { $0["id"]?.string == sample }).object
        body["expected"] = nil; body["teaches"] = nil
        let a = try t.intake(.object(body), sample: sample)
        let cid = try XCTUnwrap(a["case_id"]?.string)
        _ = try? t.run(case: cid)
        return (t.engine, try t.caseValue(cid), try t.trace(case: cid))
    }

    func hops(_ c: JSONValue) -> [String] { (c["path"]?["hops"]?.array ?? []).map { $0["id"]?.string ?? "\($0["from"]?.string ?? "")>\($0["to"]?.string ?? "")" } }
    func outputs(_ c: JSONValue) -> [String: JSONValue] { c["path"]?["state"]?["outputs"]?.object ?? [:] }

    // MARK: LAB-2613 · transitions, not stage order

    func testR01TakesTheGuardsAndTheCheckersEscalatePathsByCondition() throws {
        let p = try SystemProject.load(Self.reference, readOnly: true)
        let (_, c, trace) = try run("r01", project: p)
        XCTAssertEqual(hops(c), ["cutter>shortlist", "shortlist>matcher", "matcher>guard", "guard>mapper", "mapper>checker",
                                 "checker>interpreter", "interpreter>router", "router>review"])
        XCTAssertEqual(c["path"]?["at"]?.string, "review", "the case waits at the review gate")
        let guardHop = try XCTUnwrap(c["path"]?["hops"]?.array.first { $0["id"]?.string == "guard>mapper" })
        XCTAssertEqual(TransitionCondition.from(guardHop["when"]), TransitionCondition(output: "result", in: ["ok", "escalate"]))
        XCTAssertEqual(outputs(c)["guard.result"], "escalate", "the guard overruled the matcher")
        XCTAssertEqual(outputs(c)["checker.result"], "escalate")
        XCTAssertEqual(outputs(c)["checker.escalate"], "true", "a declared output, written into the run state")
        XCTAssertEqual(c["state"]?.string, "needs_review")
        XCTAssertEqual(c["review"]?["queue"]?.string, "gc-reg")
        XCTAssertEqual(trace["transitions"]?.array.count, 8, "/emulator/trace carries the hops")
        XCTAssertEqual(trace["rounds"]?.double, 1)
    }

    func testTheWalkFollowsTheWiresNotTheOrderTheStagesAreWritten() throws {
        // The docket recipe with its stages written backwards: a stage-order runner would start at the router.
        let p = try copy { root in try self.editRecipe(root, "docket-change-to-action") { o in o["stages"] = Array((o["stages"] as! [Any]).reversed()) } }
        let (_, c, _) = try run("r01", project: p)
        XCTAssertEqual(hops(c).first, "cutter>shortlist")
        XCTAssertEqual(hops(c).last, "router>review")
        XCTAssertEqual((c["steps"]?.array ?? []).compactMap { $0["block_id"]?.string },
                       ["cutter", "shortlist", "matcher", "guard", "mapper", "checker", "interpreter", "router"])
        XCTAssertEqual(c["review"]?["queue"]?.string, "gc-reg")
    }

    func testAMatcherWithNoAnswerTakesTheEscalateWireToAPerson() throws {
        let p = try SystemProject.load(Self.reference, readOnly: true)
        let (_, c, _) = try run("r01", project: p, faults: [Fault(kind: .missingRecording, at: "matcher")])
        XCTAssertEqual(hops(c), ["cutter>shortlist", "shortlist>matcher", "matcher>review"])
        XCTAssertEqual(c["review"]?["queue"]?.string, "regaff")
        XCTAssertEqual(c["review"]?["escalated"]?.bool, true)
    }

    func testTheStrongReaderRunsOnlyWhenAFieldFailsTheRules() throws {
        let p = try SystemProject.load(Self.reference, readOnly: true)
        // r05: every field proved, `rules.failing` is empty, so rules → router; the strong reader is never reached.
        let (_, r05, _) = try run("r05", project: p)
        XCTAssertEqual(hops(r05), ["fast_reader>prover", "prover>rules", "rules>router", "router>review"])
        XCTAssertFalse((r05["steps"]?.array ?? []).contains { $0["block_id"]?.string == "strong_reader" })
        XCTAssertEqual(outputs(r05)["rules.failing"], "")
        // r04: a field needs review, so the strong reader reads it.
        let (_, r04, _) = try run("r04", project: p)
        XCTAssertTrue(hops(r04).contains("rules>strong_reader"))
        XCTAssertFalse((outputs(r04)["rules.failing"]?.string ?? "").isEmpty)
    }

    // MARK: LAB-2614 · block ids

    func testEveryTraceStepCarriesItsBlockId() throws {
        let p = try SystemProject.load(Self.reference, readOnly: true)
        for sample in ["r01", "r03", "r05", "r10"] {
            let (_, c, trace) = try run(sample, project: p)
            let steps = trace["steps"]?.array ?? []
            XCTAssertFalse(steps.isEmpty)
            for s in steps { XCTAssertFalse((s["block_id"]?.string ?? "").isEmpty, "\(sample): \(s["step"]?.text ?? "?") has no block_id") }
            // Case steps carry the recipe's stage ids (F0's block ids); intake steps `intake.<step>`.
            let stages = Set((p.recipes.first { $0["id"] == c["recipe"] }?["stages"]?.array ?? []).compactMap { $0["id"]?.string })
            for s in c["steps"]?.array ?? [] { XCTAssertTrue(stages.contains(s["block_id"]?.string ?? ""), "\(sample): \(s["block_id"]?.text ?? "")") }
            XCTAssertEqual(steps.first?["block_id"]?.string, "intake.schema")
        }
    }

    func testAnOlderRecipeWithoutTransitionsStillRunsInOrderWithBlockIds() throws {
        let p = try EmuMini.make()
        let e = EmulatorEngine(project: p)
        let a = e.call("POST", "/intake", .object(["channel": "rest", "text": "What changed in the mini order?", "attachments": .array([.object(["kind": "docket_pair", "ref": "mini"])])]))
        let c = e.call("POST", "/cases/\(a["case_id"]!.string!)/run")
        XCTAssertEqual((c["steps"]?.array ?? []).compactMap { $0["block_id"]?.string }.first, "cutter")
        XCTAssertEqual(c["path"], .null, "no transitions, no walk")
        XCTAssertEqual(c["state"]?.string, "needs_review")
    }

    // MARK: on_missing per block

    func testOnMissingIsReadPerBlockBeforeTheAgentsOwn() throws {
        // The matcher agent says escalate; this recipe's matcher block says fail.
        let p = try copy { root in
            try self.editRecipe(root, "docket-change-to-action") { o in
                var roles = o["roles"] as! [String: Any]
                var m = roles["matcher"] as! [String: Any]
                m["on_missing"] = "fail"
                roles["matcher"] = m
                o["roles"] = roles
            }
        }
        let (_, c, _) = try run("r01", project: p, faults: [Fault(kind: .missingRecording, at: "matcher")])
        XCTAssertEqual(c["state"]?.string, "failed")
        XCTAssertEqual(c["steps"]?.array.last?["result"]?.string, "failed")
        XCTAssertEqual(hops(c).last, "matcher>end")
    }

    // MARK: LAB-2615 · the command block

    /// The obligation lookup with a designer's own code part between the lookup and the router.
    func commandProject(script: String) throws -> SystemProject {
        try copy { root in
            let tool = root + "/tools/stamp.sh"
            try FileManager.default.createDirectory(atPath: root + "/tools", withIntermediateDirectories: true)
            try script.write(toFile: tool, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool)
            try self.editRecipe(root, "obligation-lookup") { o in
                var roles = o["roles"] as! [String: Any]
                roles["stamp"] = ["by": "code", "kind": "command", "command": ["tools/stamp.sh"], "timeout": 10]
                o["roles"] = roles
                var stages = o["stages"] as! [[String: Any]]
                stages.insert(["id": "stamp", "role": "stamp", "inputs": ["obligations"],
                               "outputs": ["stamp", ["name": "result", "type": "result", "values": ["ok", "escalate"]]]], at: 1)
                o["stages"] = stages
                var ts = (o["transitions"] as! [[String: Any]]).filter { $0["id"] as? String != "lookup>router" }
                ts.insert(["id": "lookup>stamp", "from": "lookup", "to": "stamp", "when": ["output": "result", "equals": "ok"]], at: 0)
                ts.insert(["id": "stamp>router", "from": "stamp", "to": "router", "when": ["output": "result", "equals": "ok"]], at: 1)
                ts.insert(["id": "stamp>review", "from": "stamp", "to": "review", "when": ["output": "result", "equals": "escalate"]], at: 2)
                o["transitions"] = ts
            }
        }
    }

    func testARecipeWithACommandBlockRehearses() throws {
        let p = try commandProject(script: """
        #!/bin/sh
        read line
        echo '{"result": "ok", "outputs": {"stamp": "S-0001"}, "summary": "stamped the answer"}'
        """)
        let (_, c, trace) = try run("r03", project: p)
        let stamp = try XCTUnwrap(c["steps"]?.array.first { $0["block_id"]?.string == "stamp" })
        XCTAssertEqual(stamp["mode"]?.string, "real")
        XCTAssertEqual(stamp["decided_by"]?.string, "command")
        XCTAssertEqual(stamp["output_summary"]?.string, "stamped the answer")
        XCTAssertEqual(stamp["input"]?["case"]?["id"], c["id"], "the block gets the case on stdin")
        XCTAssertEqual(stamp["input"]?["outputs"]?["lookup.result"]?.string, "ok", "and the run state so far")
        XCTAssertEqual(outputs(c)["stamp.stamp"], "S-0001", "its declared output is in the run state")
        XCTAssertEqual(hops(c), ["lookup>stamp", "stamp>router", "router>review"])
        XCTAssertEqual(c["review"]?["queue"]?.string, "compliance")
        XCTAssertTrue((trace["steps"]?.array ?? []).contains { $0["block_id"]?.string == "stamp" })
        // The r03 scenario rehearses on it: all three levels and every rule hold.
        let s = try XCTUnwrap(ScenarioCodec.load(p).scenarios.first { $0.id == "r03-obligation-lookup" })
        let r = ScenarioRunner(project: p).run(s)
        XCTAssertEqual(r.result, .pass, r.line)
    }

    func testACommandThatDoesNotAnswerFollowsTheBlocksOnMissing() throws {
        let p = try commandProject(script: "#!/bin/sh\necho 'boom' >&2\nexit 3\n")
        let (_, c, _) = try run("r03", project: p)
        let stamp = try XCTUnwrap(c["steps"]?.array.first { $0["block_id"]?.string == "stamp" })
        XCTAssertEqual(stamp["result"]?.string, "escalate")
        XCTAssertTrue(stamp["output_summary"]?.string?.contains("exited 3: boom") ?? false, stamp["output_summary"]?.text ?? "")
        XCTAssertEqual(hops(c).last, "stamp>review")
        XCTAssertEqual(c["state"]?.string, "needs_review")
        XCTAssertEqual(c["review"]?["queue"]?.string, "regaff", "no router ran: the root reviewer")
    }

    // MARK: LAB-2544 · a gate's answer continues the recipe

    func testApprovingR01FinishesRejectEndsEscalateAsksAgain() throws {
        let p = try SystemProject.load(Self.reference, readOnly: true)
        for (answer, state, last, at) in [("approve", "approved", "review.on_approve", nil), ("correct", "corrected", "review.on_correct", nil),
                                          ("reject", "rejected", "review.on_reject", nil), ("escalate", "escalated", "review.on_escalate", "review")] as [(String, String, String, String?)] {
            let (e, c, _) = try run("r01", project: p)
            let d = e.call("POST", "/cases/\(c["id"]!.string!)/decision", .object(["decision": .string(answer), "reviewer": "rev-acme-gc-reg"]))
            XCTAssertEqual(d["state"]?.string, state, answer)
            // Trials T0j: approve goes on through the tracker write, whose own wire comes last.
            let hs = hops(d)
            XCTAssertEqual(answer == "approve" ? hs.dropLast().last : hs.last, last, answer)
            if answer == "approve" { XCTAssertEqual(hs.last, "tracker_task>finish") }
            XCTAssertEqual(d["path"]?["at"]?.string, at, answer)
            let hop = try XCTUnwrap(d["path"]?["hops"]?.array.last { $0["when"]?["gate_answer"] != nil })
            XCTAssertEqual(hop["when"]?["gate_answer"]?.string, answer)
        }
    }

    func testAStageAfterTheGateRunsWhenThePersonApproves() throws {
        let p = try copy { root in
            let tool = root + "/tools/notify.sh"
            try FileManager.default.createDirectory(atPath: root + "/tools", withIntermediateDirectories: true)
            try "#!/bin/sh\nread line\necho '{\"result\": \"ok\", \"summary\": \"the owner was told\"}'\n".write(toFile: tool, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool)
            try self.editRecipe(root, "obligation-lookup") { o in
                var roles = o["roles"] as! [String: Any]
                roles["notify"] = ["by": "code", "command": "tools/notify.sh"]
                o["roles"] = roles
                o["stages"] = (o["stages"] as! [[String: Any]]) + [["id": "notify", "role": "notify", "outputs": ["result"]]]
                o["transitions"] = (o["transitions"] as! [[String: Any]]) + [["id": "notify>finish", "from": "notify", "to": "finish"]]
                var gates = o["gates"] as! [[String: Any]]
                gates[0]["on_approve"] = "notify"
                o["gates"] = gates
            }
        }
        let (e, c, _) = try run("r03", project: p)
        XCTAssertFalse((c["steps"]?.array ?? []).contains { $0["block_id"]?.string == "notify" }, "nothing runs past the gate before the answer")
        let d = e.call("POST", "/cases/\(c["id"]!.string!)/decision", .object(["decision": "approve", "reviewer": "rev-acme-dir-compliance"]))
        XCTAssertEqual(d["steps"]?.array.last?["block_id"]?.string, "notify")
        XCTAssertEqual(d["steps"]?.array.last?["output_summary"]?.string, "the owner was told")
        XCTAssertEqual(Array(hops(d).suffix(2)), ["review.on_approve", "notify>finish"])
        XCTAssertEqual(d["state"]?.string, "approved", "the person's answer stands once the stages after the gate finish")
        XCTAssertEqual(d["path"]?["at"], .null)
    }
}
