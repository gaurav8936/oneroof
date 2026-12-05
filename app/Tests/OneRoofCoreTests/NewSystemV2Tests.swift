import XCTest
@testable import OneRoofCore

/// LAB-2526 · V2 F8 · New system: six questions → an archetype graph with a reason on every block, and Create project
/// writes a complete system folder that passes `oneroof-check`, whose draft trials load and are skipped, a draft made
/// live passes, and a sample rehearses end to end on the emulator's stand-in recordings. Acme stays unchanged.
final class NewSystemV2Tests: XCTestCase {
    static var reference: String {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("references/acme-2015").path
    }

    func tmp(_ name: String) -> String {
        let d = NSTemporaryDirectory() + "f8-\(name)-\(UUID().uuidString)"
        addTeardownBlock { try? FileManager.default.removeItem(atPath: d) }
        return d
    }

    func trials(_ project: String, _ args: [String] = []) -> (code: Int32, out: String) {
        var o = "", e = ""
        let code = TrialsCLI(cwd: project, out: { o += $0 + "\n" }, err: { e += $0 + "\n" }).run(["run", "--project", project, "--mode", "mock"] + args)
        return (code, o + e)
    }

    // MARK: The graph (§ 11.1, screen 00-4)

    func testTheScreensAnswersDrawARuleChangeGraphWithAReasonOnEveryBlock() {
        let p = NewSystemPlan(.example)
        XCTAssertEqual(p.primary, .ruleChange)
        XCTAssertTrue(p.archetypeLine.hasPrefix("ARCHETYPE · RULE CHANGE → ACTION"))
        XCTAssertEqual(p.channels, ["upload", "mailbox"])
        XCTAssertEqual(p.people, ["General Counsel"])
        XCTAssertEqual(p.signOffWhen, "before anything is written")
        XCTAssertEqual(p.locks.map(\.kind), [.restriction, .dataClass])
        XCTAssertEqual(p.writeLabel, "tracker task")
        XCTAssertEqual(p.wantedCases, 40)
        // The screen's blocks.
        XCTAssertEqual(p.block("request")?.label, "rule change")
        XCTAssertEqual(p.block("request")?.sub, "PDF · email")
        XCTAssertEqual(p.block("matter")?.kind, .small)
        XCTAssertEqual(p.block("matter")?.agentType, "matcher")
        XCTAssertEqual(p.block("say_why")?.agentType, "interpreter")
        XCTAssertEqual(p.block("signoff")?.label, "General Counsel")
        XCTAssertEqual(p.block("write")?.kind, .write)
        XCTAssertNotNil(p.block("lock_legal_advice_sent_without_a_lawyer"))
        XCTAssertTrue(p.ghosts.isEmpty, "every answer is given")
        for b in p.blocks { XCTAssertFalse(b.why.isEmpty, "\(b.id) says why it is there") }
        XCTAssertTrue(p.block("matter")!.why.hasPrefix("From answer 2:"))
        XCTAssertTrue(p.block("matter")!.why.contains("small trained model"))
        XCTAssertTrue(p.cards.contains { $0.title == "FROM ANSWER 5" && $0.text.contains("restriction card") && $0.text.contains("data-class rule") })
        // Every wire joins two blocks.
        let ids = Set(p.blocks.map(\.id))
        for w in p.wires { XCTAssertTrue(ids.contains(w.from) && ids.contains(w.to), w.id) }
        XCTAssertTrue(p.wires.contains { $0.from == "say_why" && $0.to == "signoff" })
        XCTAssertTrue(p.wires.contains { $0.from == "signoff" && $0.to == "write" })
    }

    func testMissingAnswersShowAsGhostBlocksAndRedCards() {
        var a = SixAnswers.example
        a.knows = ""
        let p = NewSystemPlan(a)
        XCTAssertEqual(p.block("exam")?.ghost, true)
        XCTAssertEqual(p.block("exam")?.sub, "needs answer 6")
        XCTAssertEqual(p.cards.last?.title, "Answer 6 is empty")
        XCTAssertTrue(p.cards.last!.missing)

        let bare = NewSystemPlan(SixAnswers(name: "Bare"))
        XCTAssertTrue(bare.archetypeGuessed)
        XCTAssertEqual(bare.primary, .documents)
        XCTAssertEqual(Set(bare.ghosts.map(\.id)), ["request", "decide", "lock", "signoff", "write", "exam"])
        XCTAssertEqual(bare.missing, [1, 2, 3, 4, 5, 6])
        XCTAssertTrue(bare.wires.contains { $0.from == "intent" && $0.to == "decide" && $0.ghost })
        XCTAssertEqual(NewSystemPlan(SixAnswers()).problems, ["the system needs a name"])
    }

    func testEachAnswerPatternGivesItsRecipe() {
        func arch(_ decide: String, _ comesIn: String = "") -> [NewSystemArchetype] { NewSystemPlan(SixAnswers(name: "x", comesIn: comesIn, decide: decide)).archetypes }
        XCTAssertEqual(arch("Extract the fields and check each against our floors"), [.documents])
        XCTAssertEqual(arch("Which obligations apply and when is the deadline"), [.lookup])
        XCTAssertEqual(arch("Does it matter to us"), [.ruleChange])
        XCTAssertEqual(arch("", "Vendor invoices"), [.documents], "answer 1 decides when answer 2 is empty")
        XCTAssertEqual(NewSystemPlan(.example).archetypes, [.ruleChange, .lookup], "\"which duty\" adds a lookup")
        let two = NewSystemPlan(.example)
        XCTAssertNotNil(two.block("lookup"))
        XCTAssertTrue(two.wires.contains { $0.from == "lookup" && $0.to == "signoff" })
    }

    func testPeopleLocksAndWritesAreReadFromPlainWords() {
        XCTAssertEqual(NewSystemPlan.people(in: "AP lead and the Controller, before payment").0, ["AP lead", "Controller"])
        XCTAssertEqual(NewSystemPlan.people(in: "AP lead and the Controller, before payment").1, "before payment")
        XCTAssertEqual(NewSystemPlan.people(in: "the CFO after review").0, ["CFO"])
        XCTAssertEqual(NewSystemPlan.locks(in: "Change bank details from an email; customer data to a hosted model").map(\.kind), [.restriction, .dataClass])
        XCTAssertEqual(NewSystemPlan.write(in: "A record in the ERP").0, "erp record")
        XCTAssertEqual(NewSystem.keyPhrase("Legal advice sent without a lawyer"), "legal advice")
    }

    // MARK: Create project

    func testCreateProjectFromScriptedAnswersIsCleanAndItsDraftTrialsLoadAndAreSkipped() throws {
        let dst = tmp("rule-desk")
        let made = try NewSystem.create(.example, reference: Self.reference, to: dst)
        let fm = FileManager.default
        for rel in ["intake/contract.json", "intake/intents.json", "intake/use_cases.json", "intake/restrictions.yaml", "intake/controls.defaults.yaml",
                    "team.yaml", "models.yaml", "package/manifest.yaml", "trials/cast.yaml", "new-system.json",
                    "recipes/rule-change-to-action.yaml", "recipes/lookup-no-model.yaml"] {
            XCTAssertTrue(fm.fileExists(atPath: dst + "/" + rel), rel)
        }
        XCTAssertEqual(made.recipes, ["rule-change-to-action", "lookup-no-model"])
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: dst + "/recipes").sorted(), ["lookup-no-model.yaml", "rule-change-to-action.yaml"])
        XCTAssertFalse(fm.fileExists(atPath: dst + "/agents/fast-reader.yaml"), "agents only for the recipes")
        XCTAssertTrue(fm.fileExists(atPath: dst + "/agents/matcher.yaml"))
        // Agents keep their § 9 types.
        XCTAssertEqual(SystemProjectChecks.read(dst, "agents/matcher.yaml")?["type"]?.string, "matcher")
        XCTAssertEqual(SystemProjectChecks.read(dst, "agents/warrant-writer.yaml")?["type"]?.string, "interpreter")

        // The contract: locks from answer 5, routed intents on the new recipes.
        let ints = SystemProjectChecks.read(dst, "intake/intents.json")!["intents"]!.array
        let lock = ints.first { $0["id"]?.string == "lock_legal_advice_sent_without_a_lawyer" }
        XCTAssertEqual(lock?["decision"]?.string, "person")
        XCTAssertEqual(ints.first { $0["id"]?.string == "reg_change_assess" }?["recipe"]?.string, "rule-change-to-action")
        XCTAssertNil(ints.first { $0["id"]?.string == "doc_invoice_process" }, "the documents intents go")
        let res = try String(contentsOfFile: dst + "/intake/restrictions.yaml", encoding: .utf8)
        XCTAssertTrue(res.contains("every-case-ends-with-a-person"))
        XCTAssertTrue(res.contains("never-legal-advice-sent-without-a-lawyer"))
        XCTAssertTrue(res.contains("data-class rule"))
        XCTAssertEqual(SystemProjectChecks.read(dst, "intake/controls.defaults.yaml")?["allowed_models"]?["restricted"]?.array.compactMap(\.string), ["rules"])

        // team.yaml from the people named; the register rebuilt from it.
        let team = try XCTUnwrap(TeamRegistry.load(project: dst))
        XCTAssertEqual(team.people.map(\.name), ["General Counsel"])
        XCTAssertTrue(team.problems.isEmpty, team.problems.joined(separator: "; "))
        XCTAssertEqual(SystemProjectChecks.read(dst, "data/register/reviewers.json")?["reviewers"]?.array.first?["id"]?.string, "rev-general-counsel")

        // models.yaml with versions; the package pins every one.
        let models = SystemProjectChecks.read(dst, "models.yaml")!["models"]!.array
        XCTAssertFalse(models.isEmpty)
        let pins = SystemProjectChecks.read(dst, "package/manifest.yaml")!["models"]!.object
        for m in models { XCTAssertNotNil(pins[m["id"]!.string!], "\(m["id"]!.string!) is pinned") }

        // oneroof-check: no errors; any warning is an X5 one (Acme itself has none since LAB-2646).
        let report = ProjectCheck.run(project: dst)
        XCTAssertEqual(report.errors, 0, report.text)
        XCTAssertTrue((report.all + report.crossPlace).filter { $0.severity == .warning }.allSatisfy { $0.check == "X5" }, report.text)

        // The draft trials load, all ghost, and the run skips them cleanly.
        let loaded = ScenarioCodec.load(try SystemProject.load(dst))
        XCTAssertTrue(loaded.problems.isEmpty, "\(loaded.problems)")
        XCTAssertEqual(loaded.scenarios.count, made.drafts.count)
        XCTAssertGreaterThanOrEqual(made.drafts.count, 4)
        XCTAssertTrue(loaded.scenarios.allSatisfy { $0.extra["ghost"]?.bool == true && $0.tags?.contains("draft") == true })
        XCTAssertTrue(loaded.scenarios.allSatisfy { $0.traces?.source?.kind == "new-system" })
        let run = trials(dst)
        XCTAssertEqual(run.code, 0, run.out)
        XCTAssertTrue(run.out.contains("0 failed · 0 changed · \(made.drafts.count) skipped"), run.out)
    }

    func testADraftMadeLiveRunsAndPasses() throws {
        let dst = tmp("live")
        let made = try NewSystem.create(.example, reference: Self.reference, to: dst)
        let f = dst + "/" + made.drafts[0]
        let text = try String(contentsOfFile: f, encoding: .utf8)
        XCTAssertTrue(text.contains("\nghost: true"))
        try text.replacingOccurrences(of: "\nghost: true", with: "").write(toFile: f, atomically: true, encoding: .utf8)
        let run = trials(dst)
        XCTAssertEqual(run.code, 0, run.out)
        XCTAssertTrue(run.out.contains("1/\(made.drafts.count) · 0 failed · 0 changed · \(made.drafts.count - 1) skipped"), run.out)
        XCTAssertEqual(ProjectCheck.run(project: dst).errors, 0)
    }

    func testANewProjectRehearsesASampleEndToEndOnTheStandInRecordings() throws {
        let dst = tmp("rehearse")
        try NewSystem.create(.example, reference: Self.reference, to: dst)
        let s = try RehearseSession.open(projectRoot: dst, recipe: "rule-change-to-action")
        XCTAssertTrue(s.blockers.isEmpty, s.blockers.joined(separator: "; "))
        XCTAssertTrue(s.scenarios.map(\.id).contains("draft-r01"), "the draft is a chip")
        let r = try s.rehearse("r01")
        XCTAssertTrue(r.ghost)
        XCTAssertTrue(r.refused.isEmpty)
        XCTAssertTrue(r.matches, r.actualOutcome)
        let blocks = r.steps.map(\.block)
        for b in ["cutter", "matcher", "guard", "interpreter", "router", "review"] { XCTAssertTrue(blocks.contains(b), "\(b) in \(blocks)") }
        // Model steps answer from the recordings (mock); nothing hosted is called.
        XCTAssertTrue(r.steps.filter { ["matcher", "interpreter"].contains($0.block) }.allSatisfy { $0.mode == "mock" })
        XCTAssertEqual(r.summary.hostedCalls, 0)
        XCTAssertEqual(r.steps.last(where: { $0.tag == "person" })?.who, "rev-general-counsel")
    }

    func testOtherArchetypesCreateCleanProjectsToo() throws {
        let docs = SixAnswers(name: "Vendor desk", customer: "Northwind Bank", comesIn: "Vendor invoices and SOC 2 reports, uploaded or by email",
                              decide: "Extract the fields and check each against our floors", signsOff: "AP lead and the Controller, before payment",
                              written: "A record in the ERP", never: "Change bank details from an email; customer data to a hosted model",
                              knows: "25 invoices we already checked by hand")
        let d = tmp("docs")
        let made = try NewSystem.create(docs, reference: Self.reference, to: d)
        XCTAssertEqual(made.recipes, ["documents-to-record"])
        XCTAssertEqual(made.team, ["rev-ap-lead", "rev-controller"])
        XCTAssertEqual(ProjectCheck.run(project: d).errors, 0, ProjectCheck.run(project: d).text)
        XCTAssertEqual(trials(d).code, 0)

        let bare = tmp("bare")
        let b = try NewSystem.create(SixAnswers(name: "Bare"), reference: Self.reference, to: bare)
        XCTAssertTrue(b.drafts.isEmpty, "no answer 6, no exam")
        XCTAssertEqual(b.team, ["rev-owning-reviewer"])
        XCTAssertEqual(ProjectCheck.run(project: bare).errors, 0, ProjectCheck.run(project: bare).text)
    }

    func testTheRecordKeepsTheAnswersAndEveryReason() throws {
        let dst = tmp("record")
        try NewSystem.create(.example, reference: Self.reference, to: dst)
        let rec = try XCTUnwrap(SystemProjectChecks.read(dst, NewSystem.recordFile))
        XCTAssertEqual(rec["answers"]?["signs_off"]?.string, SixAnswers.example.signsOff)
        XCTAssertEqual(rec["archetypes"]?.array.first?.string, "rule-change")
        XCTAssertEqual(rec["blocks"]?.array.count, NewSystemPlan(.example).blocks.count)
        let sys = try XCTUnwrap(SystemProjectChecks.read(dst, "system.yaml"))
        XCTAssertEqual(sys["read_only"]?.bool, false)
        XCTAssertEqual(sys["writes"]?.array.first?["label"]?.string, "tracker task")
    }

    func testAcmeIsUnchanged() {
        let run = trials(Self.reference)
        // 13 + the Trials T0h clock story + the two Trials T0m multi-request stories + the 16 Trials T3g stories, and the 13
        // Trials T6d fault stories; every story passes (the three T6 findings, LAB-2760/2761/2762, are fixed), nothing changed.
        XCTAssertEqual(run.code, AcmeFacts.findings.isEmpty ? 0 : 1, run.out)
        XCTAssertTrue(run.out.contains("\(AcmeFacts.score) · \(AcmeFacts.findings.count) failed · 0 changed"), run.out)
    }

    func testAnswersRoundTripThroughJSON() throws {
        let d = try JSONEncoder().encode(SixAnswers.example)
        XCTAssertEqual(try JSONDecoder().decode(SixAnswers.self, from: d), .example)
        let partial = try JSONDecoder().decode(SixAnswers.self, from: Data(#"{"name":"x","decide":"which duty"}"#.utf8))
        XCTAssertEqual(partial.decide, "which duty")
        XCTAssertEqual(partial.knows, "")
    }
}
