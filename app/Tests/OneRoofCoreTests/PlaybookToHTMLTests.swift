import XCTest
@testable import OneRoofCore

/// LAB-3004 · LAB-3005 · Archetype 4 (playbook → HTML) and the studio task types. The six answers choose it; its recipe
/// type tags every model block with a task type (R0 reads them); Create project takes its stand-ins from the Proposal
/// desk example (the reference is unchanged), checks clean and rehearses a sample end to end on the emulator; the
/// example itself checks clean, its trials pass, and its HTML checks pass on a sample output.
final class PlaybookToHTMLTests: XCTestCase {
    static var repo: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }
    static var reference: String { repo.appendingPathComponent("references/acme-2015").path }
    static var example: String { repo.appendingPathComponent("examples/proposal-desk").path }

    func tmp(_ name: String) -> String {
        let d = NSTemporaryDirectory() + "a4-\(name)-\(UUID().uuidString)"
        addTeardownBlock { try? FileManager.default.removeItem(atPath: d) }
        return d
    }

    func answers() throws -> SixAnswers {
        let d = try XCTUnwrap(FileManager.default.contents(atPath: Self.example + "/new-system/answers.json"))
        return try JSONDecoder().decode(SixAnswers.self, from: d)
    }

    func trials(_ project: String, _ args: [String] = []) -> (code: Int32, out: String) {
        var o = "", e = ""
        let code = TrialsCLI(cwd: project, out: { o += $0 + "\n" }, err: { e += $0 + "\n" }).run(["run", "--project", project, "--mode", "mock", "--no-store"] + args)
        return (code, o + e)
    }

    // MARK: The plan picks archetype 4

    func testTheProposalAnswersChooseArchetypeFour() throws {
        let plan = NewSystemPlan(try answers())
        XCTAssertEqual(plan.archetypes, [.playbookToHTML])
        XCTAssertFalse(plan.archetypeGuessed)
        XCTAssertTrue(plan.archetypeLine.contains("PLAYBOOK → HTML"), plan.archetypeLine)
        for b in ["intake_read", "plan", "questions", "write_html", "html_checks", "signoff", "write"] { XCTAssertNotNil(plan.block(b), b) }
        XCTAssertEqual(plan.block("questions")?.kind, .person)
        XCTAssertTrue(plan.block("questions")!.why.contains("LAB-2984"))
        XCTAssertEqual(plan.locks.count, 2)
        XCTAssertTrue(plan.ghosts.isEmpty)
        XCTAssertEqual(plan.people, ["account lead"])
        let ids = Set(plan.blocks.map(\.id))
        for w in plan.wires { XCTAssertTrue(ids.contains(w.from) && ids.contains(w.to), w.id) }
        // Blocks of the longer chain never sit on each other.
        let spots = plan.blocks.map { "\($0.col),\($0.row)" }
        XCTAssertEqual(spots.count, Set(spots).count, "\(spots)")
    }

    func testASalesRequestAndAnHTMLProposalAreEnough() {
        let a = SixAnswers(name: "Desk", comesIn: "A sales request", written: "An HTML proposal")
        XCTAssertEqual(NewSystemPlan(a).archetypes, [.playbookToHTML])
        // The output decides the shape: "read the documents" in answer 2 does not add a documents recipe.
        let b = SixAnswers(name: "Desk", comesIn: "Sales requests", decide: "Read the request and pick the playbook", written: "An HTML proposal")
        XCTAssertEqual(NewSystemPlan(b).archetypes, [.playbookToHTML])
        // Answer 2 alone can choose it too.
        XCTAssertEqual(NewSystemPlan(SixAnswers(name: "x", decide: "Which playbook applies")).archetypes, [.playbookToHTML])
        // The other three are unchanged.
        XCTAssertEqual(NewSystemPlan(SixAnswers(name: "x", decide: "Does it matter to us")).archetypes, [.ruleChange])
        XCTAssertEqual(NewSystemPlan(SixAnswers(name: "x", written: "A record in the ERP")).archetypes, [.documents])
        XCTAssertEqual(NewSystemArchetype.playbookToHTML.recipeType, "playbook-to-html")
        XCTAssertEqual(NewSystemArchetype.playbookToHTML.standInSource, "proposal-desk")
        XCTAssertNil(NewSystemArchetype.documents.standInSource)
    }

    // MARK: Task types on model blocks

    func testTheRecipeTypeTagsEveryModelBlockWithATaskType() throws {
        let type = try XCTUnwrap(RecipeTypes.named("playbook-to-html"))
        XCTAssertEqual(type.crew, .system)
        let g = try RecipeTypes.graph(type, id: "playbook-to-html")
        let models = g.roles.filter { StudioTaskTypes.isModel($0) }
        XCTAssertEqual(models.count, 8)
        XCTAssertTrue(models.allSatisfy { $0.taskType != nil }, "\(models.map { "\($0.id)=\($0.taskTypeValue ?? "nil")" })")
        XCTAssertEqual(Set(models.compactMap(\.taskType)), Set(StudioTaskType.allCases), "the eight steps use all eight task types")
        XCTAssertTrue(g.roles.filter { !StudioTaskTypes.isModel($0) }.allSatisfy { $0.taskTypeValue == nil })
        XCTAssertEqual(g.frame("pattern")?.pattern, StudioTaskTypes.requiredPattern)
        // The file keeps the key; it is a known key (no YAML-view banner) and reads back the same.
        let file = String(decoding: try RecipeTypes.file(type, id: "playbook-to-html"), as: UTF8.self)
        XCTAssertTrue(file.contains("\"task_type\": \"generate-html\""), file)
        XCTAssertFalse(g.unmodelled.contains { $0.hasSuffix(".task_type") }, "\(g.unmodelled)")
        let back = try RecipeCodec().graph(from: Data(file.utf8))
        XCTAssertEqual(back.roles.compactMap(\.taskTypeValue).sorted(), models.compactMap(\.taskTypeValue).sorted())
        // No R0 task-type problem, and no error from any check.
        let problems = CanvasChecks.run(g, CheckContext())
        XCTAssertFalse(problems.contains { $0.message.contains("task_type") }, problems.map(\.message).joined(separator: "\n"))
        XCTAssertEqual(problems.filter { $0.severity == .error }.map(\.message), [])
        // The questions step is a person until human tools exist.
        let gate = try XCTUnwrap(g.blocks.first { $0.id == "questions" })
        XCTAssertEqual(gate.kind, .gate)
    }

    func testR0ReadsTheTaskTypeField() throws {
        let type = try XCTUnwrap(RecipeTypes.named("playbook-to-html"))
        var g = try RecipeTypes.graph(type, id: "p")
        let i = try XCTUnwrap(g.roles.firstIndex { $0.id == "planner" })
        // Missing on archetype 4: a warning on the planner's block.
        g.roles[i].properties[StudioTaskType.key] = nil
        var r0 = CanvasChecks.run(g, CheckContext()).filter { $0.check == "R0" && $0.message.contains("task_type") }
        XCTAssertEqual(r0.map(\.severity), [.warning])
        XCTAssertEqual(r0.first?.blocks, ["plan"])
        // Not one of the eight: an error, on any recipe.
        g.roles[i].properties[StudioTaskType.key] = .string("brainstorm")
        r0 = CanvasChecks.run(g, CheckContext()).filter { $0.check == "R0" && $0.message.contains("task_type") }
        XCTAssertEqual(r0.map(\.severity), [.error])
        XCTAssertTrue(r0[0].message.contains("not a studio task type"))
        // Another recipe type's model blocks need none.
        let docs = try RecipeTypes.graph(try XCTUnwrap(RecipeTypes.named("documents-to-record")), id: "d")
        XCTAssertFalse(CanvasChecks.run(docs, CheckContext()).contains { $0.message.contains("task_type") })
        // The inspector model reads it.
        let g2 = try RecipeTypes.graph(type, id: "p")
        let block = try XCTUnwrap(g2.blocks.first { $0.id == "html" })
        XCTAssertEqual(BlockEvidence.of(block, in: g2, project: nil).taskType, "generate-html")
        let code = try XCTUnwrap(g2.blocks.first { $0.id == "check" })
        XCTAssertNil(BlockEvidence.of(code, in: g2, project: nil).taskType)
    }

    // MARK: Create project from the six answers

    func testCreateProjectTakesItsStandInsFromTheExampleChecksCleanAndRehearses() throws {
        let dst = tmp("create")
        let made = try NewSystem.create(try answers(), reference: Self.reference, to: dst)
        XCTAssertEqual(made.recipes, ["playbook-to-html"])
        for a in Set(RecipeTypes.playbookAgents.values) { XCTAssertTrue(made.agents.contains(a), "\(a) in \(made.agents)") }
        XCTAssertFalse(made.agents.contains("fast-reader"), "the reference's agents stay behind")
        XCTAssertEqual(made.team, ["rev-account-lead"])
        let fm = FileManager.default
        for rel in ["tools/html-checks.py", "tools/playbook-match.py", "data/price-list.yaml", "data/brand/template.html",
                    "data/playbooks/services-sales-proposal.md", "data/recordings/section-writer.jsonl", "evals/sets/proposals.yaml", "types.yaml"] {
            XCTAssertTrue(fm.fileExists(atPath: dst + "/" + rel), rel)
        }
        // Every model block of the new recipe says its task type; the agent files say it too.
        let g = try RecipeCodec().load(URL(fileURLWithPath: dst + "/recipes/playbook-to-html.yaml")).0
        XCTAssertTrue(g.roles.filter { StudioTaskTypes.isModel($0) }.allSatisfy { $0.taskType != nil })
        XCTAssertEqual(SystemProjectChecks.read(dst, "agents/section-planner.yaml")?["task_type"]?.string, "plan")
        // The contract routes the proposal intent to the new recipe.
        let ints = SystemProjectChecks.read(dst, "intake/intents.json")!["intents"]!.array
        XCTAssertEqual(ints.first { $0["id"]?.string == "proposal_request" }?["recipe"]?.string, "playbook-to-html")
        XCTAssertNil(ints.first { $0["id"]?.string == "reg_change_assess" })

        // roof check: no errors.
        let report = ProjectCheck.run(project: dst)
        XCTAssertEqual(report.errors, 0, report.text)

        // The first trials are drafted from the four stand-ins (and the reference's two refusal samples); the run skips them.
        for p in ["p01", "p02", "p03", "p04"] { XCTAssertTrue(made.drafts.contains("trials/scenarios/draft-\(p).yaml"), "\(made.drafts)") }
        let run = trials(dst)
        XCTAssertEqual(run.code, 0, run.out)

        // A sample rehearses end to end on the stand-in recordings, every model step mock, nothing hosted.
        let s = try RehearseSession.open(projectRoot: dst, recipe: "playbook-to-html")
        XCTAssertTrue(s.blockers.isEmpty, s.blockers.joined(separator: "; "))
        let r = try s.rehearse("p01")
        XCTAssertTrue(r.refused.isEmpty, r.refused.joined(separator: "; "))
        let blocks = r.steps.map(\.block)
        for b in ["classify", "extract", "match", "route", "plan", "answer", "write", "html", "check", "critique", "cover", "review"] {
            XCTAssertTrue(blocks.contains(b), "\(b) in \(blocks)")
        }
        XCTAssertTrue(r.steps.filter { ["classify", "extract", "plan", "answer", "write", "html", "critique", "cover"].contains($0.block) }.allSatisfy { $0.mode == "mock" },
                      r.steps.map { "\($0.block)=\($0.mode)" }.joined(separator: " "))
        XCTAssertEqual(r.summary.hostedCalls, 0)
        XCTAssertFalse(blocks.contains("questions"), "nothing missing in p01: no question")
    }

    func testTheReferenceHasNoArchetypeFourStandIns() {
        // Option (b): the shipped reference is unchanged; the stand-ins come from the example beside it.
        XCTAssertFalse(FileManager.default.fileExists(atPath: Self.reference + "/agents/section-writer.yaml"))
        XCTAssertEqual(NewSystem.standInSource(.playbookToHTML, reference: Self.reference), Self.example)
        XCTAssertNil(NewSystem.standInSource(.documents, reference: Self.reference))
    }

    // MARK: The Proposal desk example

    func testTheExampleChecksCleanAndItsTrialsPass() {
        let report = ProjectCheck.run(project: Self.example)
        XCTAssertEqual(report.errors, 0, report.text)
        let run = trials(Self.example)
        XCTAssertEqual(run.code, 0, run.out)
        XCTAssertTrue(run.out.contains("0 failed"), run.out)
    }

    func testTheExampleHasThirtyRequestsAcrossFiveKinds() throws {
        let lines = try String(contentsOfFile: Self.example + "/data/requests.jsonl", encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, 30)
        var kinds: [String: Int] = [:]
        for l in lines {
            let v = try JSONValue(data: Data(l.utf8))
            for k in ["id", "kind", "segment", "difficulty", "text", "missing_facts"] { XCTAssertNotNil(v[k], "\(k) in \(l)") }
            kinds[v["kind"]!.string!, default: 0] += 1
            if v["kind"]?.string == "missing-facts" { XCTAssertFalse(v["missing_facts"]!.array.isEmpty, "\(l)") }
        }
        XCTAssertEqual(Set(kinds.keys), ["renewal", "single-service", "multi-service-enterprise", "campaign", "missing-facts"])
        XCTAssertTrue(kinds.values.allSatisfy { $0 >= 5 }, "\(kinds)")
    }

    func testTheHTMLChecksPassOnASampleOutputAndFailADoctoredOne() throws {
        func run(_ args: [String]) throws -> Int32 {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            p.arguments = ["python3", Self.example + "/tools/html-checks.py"] + args
            p.standardOutput = FileHandle.nullDevice
            try p.run(); p.waitUntilExit()
            return p.terminationStatus
        }
        XCTAssertEqual(try run([Self.example + "/data/sample-output/p01.html"]), 0)
        XCTAssertEqual(try run([Self.example + "/data/sample-output/p03.html", "--playbook", "marketing-campaign-proposal"]), 0)
        let bad = tmp("bad") + ".html"
        let html = try String(contentsOfFile: Self.example + "/data/sample-output/p01.html", encoding: .utf8)
        try html.replacingOccurrences(of: "$25,080", with: "$24,000").write(toFile: bad, atomically: true, encoding: .utf8)
        addTeardownBlock { try? FileManager.default.removeItem(atPath: bad) }
        XCTAssertEqual(try run([bad]), 1, "a price off the list fails")
    }
}
