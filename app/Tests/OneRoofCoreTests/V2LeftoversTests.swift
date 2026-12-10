import XCTest
@testable import OneRoofCore

/// LAB-2671 · LAB-2687 · LAB-2735 · LAB-2737 · LAB-2740 · V2 per-phase leftovers (lane C), the core half:
/// one recipe view for the checks, `exam` validated by the loader, REFERENCE.md naming team.yaml; drafts loose by
/// default; contract board moves, new intents and use cases, the controls edited in place; the Model slot's fallback
/// ladder and Compare with vN; better lock phrases, pruned stand-ins and a fresh MANIFEST, write blocks and Rehearse for
/// New system; data stores in the recipe file and the retrieval index the runtime reads.
final class V2LeftoversTests: XCTestCase {
    static var reference: String { ReferenceManifestTests.reference }
    var tmp: String!

    override func setUpWithError() throws {
        tmp = NSTemporaryDirectory() + "v2-leftovers-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    /// A writable copy of Acme (`read_only: false`).
    func writableCopy(_ name: String = "acme") throws -> String {
        let p = tmp + "/" + name
        try FileManager.default.copyItem(atPath: Self.reference, toPath: p)
        let sys = p + "/system.yaml"
        let text = try String(contentsOfFile: sys, encoding: .utf8).replacingOccurrences(of: "\"read_only\": true", with: "\"read_only\": false")
        try text.write(toFile: sys, atomically: true, encoding: .utf8)
        return p
    }

    func recipeFiles(_ root: String) -> [URL] {
        let d = URL(fileURLWithPath: root).appendingPathComponent("recipes")
        return ((try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "yaml" && !$0.lastPathComponent.contains(".layout") }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    // MARK: LAB-2671 · one recipe view

    func testCheckProblemsSeesEachAcmeRecipeAsTheCodecDoesSoAcmeIsCleanOnEveryPath() throws {
        let ctx = CheckContext.load(project: Self.reference)
        let files = recipeFiles(Self.reference)
        XCTAssertEqual(files.count, 3)
        for f in files {
            let text = try String(contentsOf: f, encoding: .utf8)
            let r = try RecipeV2.parse(text)
            let canvas = CanvasChecks.run(try RecipeCodec().graph(from: Data(text.utf8)), ctx)
            XCTAssertNotNil(r.codecGraph, "\(f.lastPathComponent): a parsed recipe keeps its file")
            XCTAssertEqual(r.checkProblems(ctx).map(\.id), canvas.map(\.id), f.lastPathComponent)
            XCTAssertEqual(r.checkProblems(ctx).map { "\($0.check) \($0.message)" }, [], "\(f.lastPathComponent): Acme is clean on the RecipeV2 path too")
            // Through the loader's own list (RecipesV2.load) as well, where the file is not shadowed by a built-in.
            if let loaded = RecipesV2.load(from: f.deletingLastPathComponent()).recipes.first(where: { $0.id == r.id }), !loaded.builtIn {
                XCTAssertEqual(loaded.checkProblems(ctx).map(\.id), [], f.lastPathComponent)
            }
        }
        // An edit after reading checks the edited recipe, not the stale file.
        var r = try RecipeV2.parse(try String(contentsOf: files[0], encoding: .utf8))
        r.stages.append(RecipeStageV2(id: "lonely", role: "nobody"))
        XCTAssertNil(r.codecGraph)
        XCTAssertTrue(r.checkProblems(ctx).contains { $0.check == "C10" && $0.blocks == ["lonely"] })
        // Built in code: its own tree (unchanged behaviour).
        XCTAssertNil(RecipesV2.docketChangeToAction.codecGraph)
    }

    func testTheLoaderValidatesAnAgentsExam() throws {
        let ok = SystemProjectChecks.checkAgents(Self.reference)
        XCTAssertTrue(ok.allSatisfy(\.ok), ok.filter { !$0.ok }.map { "\($0.file): \($0.message)" }.joined(separator: "; "))
        XCTAssertTrue(ok.contains { $0.file == "agents/matcher.yaml" && $0.message == "six parts · exam dockets" })
        let p = try writableCopy()
        let f = p + "/agents/matcher.yaml"
        let text = try String(contentsOfFile: f, encoding: .utf8)
        try text.replacingOccurrences(of: "\"exam\": \"dockets\"", with: "\"exam\": \"no-such-set\"").write(toFile: f, atomically: true, encoding: .utf8)
        let w = try String(contentsOfFile: p + "/agents/judge.yaml", encoding: .utf8)
        try w.replacingOccurrences(of: "\"exam\": \"dockets\"", with: "\"exam\": 3").write(toFile: p + "/agents/judge.yaml", atomically: true, encoding: .utf8)
        let bad = SystemProjectChecks.checkAgents(p).filter { !$0.ok }
        XCTAssertEqual(bad.map(\.file), ["agents/judge.yaml", "agents/matcher.yaml"])
        XCTAssertEqual(bad.first { $0.file == "agents/judge.yaml" }?.message, "exam must name a golden set in evals/sets")
        XCTAssertEqual(bad.first { $0.file == "agents/matcher.yaml" }?.message, "its exam no-such-set is not a golden set in evals/sets (dockets, documents, intents)")
    }

    func testReferenceMdNamesTeamYamlThroughTheExporter() throws {
        let md = try String(contentsOfFile: Self.reference + "/REFERENCE.md", encoding: .utf8)
        XCTAssertTrue(md.contains("## People (`team.yaml`)"), md)
        XCTAssertTrue(md.contains("| Field owner (`field-owner`) | 3 | invoice_usd 25,000 |"))
        let exporter = try String(contentsOfFile: URL(fileURLWithPath: Self.reference).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("tools/export-reference.py").path, encoding: .utf8)
        XCTAssertTrue(exporter.contains("team=team_section("), "the full export writes it")
        XCTAssertTrue(exporter.contains("rels.append(write_reference_team(out))"), "--recipes-only refreshes it")
        // The manifest holds the new bytes.
        let m = SystemProjectChecks.checkManifest(Self.reference)
        XCTAssertFalse(m.findings.contains { $0.file == "REFERENCE.md" && !$0.ok }, "\(m.findings.filter { !$0.ok })")
    }

    // MARK: LAB-2687 · drafts are loose by default

    func testADraftHoldsTheOutcomeOnlyUnlessThePathIsPinnedAndStillPassesOnceAccepted() throws {
        let ses = try RehearseSession.open(projectRoot: AcmeFacts.t5Reference, recipe: "docket-change-to-action")
        let loose = try ses.draft("r01")
        XCTAssertNil(loose.scenario.expect.extra["path"], "outcome only by default")
        XCTAssertNil(loose.scenario.expect.extra["budget"])
        XCTAssertNotNil(loose.scenario.expect.outcome?.ends)
        XCTAssertTrue(loose.yaml.contains("It holds the outcome only"), loose.yaml)
        let full = try ses.draft("r01", level: .full)
        XCTAssertNotNil(full.scenario.expect.extra["path"]?["passes"])
        XCTAssertNotNil(full.scenario.expect.extra["budget"])
        XCTAssertTrue(full.yaml.contains("loosen them to what matters"))
        // Accepted, the loose draft passes on the runner (a reroute ending the same way would too).
        var accepted = try ScenarioCodec.parse(loose.yaml)
        accepted.extra["ghost"] = nil
        let run = ScenarioRunner(project: ses.project, mode: .mock, parallel: false).run(accepted)
        XCTAssertEqual(run.result, .pass, (run.expectations + run.rules).filter { !$0.ok }.map(\.message).joined(separator: "; "))
        // The CLI: --draft is loose, --draft --full pins the path, --full alone is a usage error.
        func cli(_ args: [String]) -> (Int32, String) {
            var o = ""
            let c = TrialsCLI(cwd: tmp, out: { o += $0 + "\n" }, err: { o += $0 + "\n" }).run(args)
            return (c, o)
        }
        let a = cli(["rehearse", "docket-change-to-action", "--sample", "r01", "--draft", "--project", AcmeFacts.t5Reference])
        XCTAssertEqual(a.0, 0); XCTAssertFalse(a.1.contains("passes:"), a.1)
        let b = cli(["rehearse", "docket-change-to-action", "--sample", "r01", "--draft", "--full", "--project", AcmeFacts.t5Reference])
        XCTAssertEqual(b.0, 0); XCTAssertTrue(b.1.contains("passes"), b.1)
        XCTAssertEqual(cli(["rehearse", "docket-change-to-action", "--sample", "r01", "--full", "--project", AcmeFacts.t5Reference]).0, 2)
    }

    // MARK: LAB-2735 · the contract board

    func testCardsMoveBetweenLanesAndFollowTheLanesRecipeOrBecomeLocks() throws {
        let p = try writableCopy()
        var b = try IntakeBoard.load(p)
        // A routed card follows its new lane's recipe.
        try b.moveIntent("doc_invoice_process", toLane: "regulatory_dockets")
        XCTAssertEqual(b.card("doc_invoice_process")?.useCase, "regulatory_dockets")
        XCTAssertEqual(b.card("doc_invoice_process")?.target, .recipe("docket-change-to-action"))
        XCTAssertTrue(b.lanes.first { $0.id == "regulatory_dockets" }!.cards.contains("doc_invoice_process"))
        XCTAssertFalse(b.lanes.first { $0.id == "document_processing" }!.cards.contains("doc_invoice_process"))
        // Into a restricted lane: a lock a person decides (stricter, never refused).
        try b.moveIntent("reg_change_assess", toLane: "restricted_finance")
        XCTAssertEqual(b.card("reg_change_assess")?.target, .person(nil))
        XCTAssertEqual(b.card("reg_change_assess")?.isLock, true)
        // A lock a restriction names may not sit in a lane that routes to a recipe: C3 refuses, nothing changes.
        XCTAssertThrowsError(try b.moveIntent("vendor_bank_change", toLane: "document_processing")) { e in
            XCTAssertEqual((e as? IntakeRefusal)?.check, "C3")
        }
        XCTAssertEqual(b.card("vendor_bank_change")?.useCase, "restricted_finance")
        // A lock moved between restricted lanes stays a lock.
        try b.moveIntent("payment_request", toLane: "out_of_scope")
        XCTAssertEqual(b.card("payment_request")?.useCase, "out_of_scope")
        XCTAssertEqual(b.card("payment_request")?.isLock, true)
        XCTAssertNotEqual(b.card("payment_request")?.target.decision, "route")
        XCTAssertEqual(b.problems.map(\.message), [])
        XCTAssertThrowsError(try b.moveIntent("doc_soc2_review", toLane: "no_such_lane"))
        // The use cases' intent lists follow; saved and read back, the board is the same.
        let written = try b.save()
        XCTAssertTrue(written.contains("intake/use_cases.json") && written.contains("intake/intents.json"), "\(written)")
        let uc = SystemProjectChecks.read(p, "intake/use_cases.json")!["use_cases"]!.array
        XCTAssertTrue(uc.first { $0["id"]?.string == "regulatory_dockets" }!["intents"]!.strings.contains("doc_invoice_process"))
        XCTAssertFalse(uc.first { $0["id"]?.string == "document_processing" }!["intents"]!.strings.contains("doc_invoice_process"))
        XCTAssertEqual(try IntakeBoard.load(p).cards, b.cards)
    }

    func testNewIntentsAndUseCasesAreMadeOnTheBoard() throws {
        let p = try writableCopy()
        var b = try IntakeBoard.load(p)
        let before = IntakeReplay.run(b.edited, strip: InputGateStrip(json: b.project.inputGate)).outcomes.map(\.decision)
        try b.addUseCase(id: "Rate cases", title: "Rate case questions", recipe: "obligation-lookup", restricted: false)
        XCTAssertEqual(b.lanes.first { $0.id == "rate_cases" }?.recipe, "obligation-lookup")
        try b.addIntent(id: "rate case question", title: "", lane: "rate_cases", keywords: ["Rate Case", "tariff filing"])
        let c = try XCTUnwrap(b.card("rate_case_question"))
        XCTAssertEqual(c.target, .recipe("obligation-lookup"))
        XCTAssertEqual(c.keywords, ["rate case", "tariff filing"])
        XCTAssertEqual(c.title, "Rate Case Question")
        try b.addIntent(id: "move_funds", title: "Move funds", lane: "restricted_finance")
        XCTAssertEqual(b.card("move_funds")?.target, .person(nil))
        XCTAssertTrue(b.card("move_funds")!.isLock)
        // Refusals in the board's words.
        XCTAssertThrowsError(try b.addIntent(id: "rate_case_question", title: "", lane: "rate_cases"))
        XCTAssertThrowsError(try b.addUseCase(id: "rate_cases", title: "", recipe: "obligation-lookup", restricted: false))
        XCTAssertThrowsError(try b.addUseCase(id: "x", title: "", recipe: "no-such-recipe", restricted: false))
        XCTAssertThrowsError(try b.addUseCase(id: "y", title: "", recipe: nil, restricted: false), "a routable lane names its recipe")
        try b.addUseCase(id: "held", title: "Held", recipe: nil, restricted: true)
        XCTAssertEqual(b.lanes.first { $0.id == "held" }?.restricted, true)
        XCTAssertEqual(b.problems.map(\.message), [])
        // The samples route as before (none says "rate case").
        XCTAssertEqual(IntakeReplay.run(b.edited, strip: InputGateStrip(json: b.project.inputGate)).outcomes.map(\.decision), before)
        try b.save()
        let ints = SystemProjectChecks.read(p, "intake/intents.json")!["intents"]!.array
        XCTAssertNotNil(ints.first { $0["id"]?.string == "rate_case_question" })
        XCTAssertNotNil(SystemProjectChecks.read(p, "intake/contract.json")!["intents"]!.array.first { $0["id"]?.string == "rate_case_question" })
        XCTAssertEqual(SystemProjectChecks.read(p, "intake/use_cases.json")!["use_cases"]!.array.first { $0["id"]?.string == "rate_cases" }?["intents"]?.strings, ["rate_case_question"])
        // Cross-place: a lane routed to a recipe that declares another use case is X1's to say (its fix sets the recipe's
        // use_case); the recipes themselves stay clean.
        let check = ProjectCheck.run(project: p)
        XCTAssertEqual(check.recipes.flatMap(\.problems).filter { $0.severity == .error }.map(\.message), [])
        XCTAssertTrue(check.projectProblems.filter { $0.severity == .error }.allSatisfy { $0.check == "X1" && $0.message.contains("rate_case") }, check.jsonText)
    }

    func testTheControlsAreEditedInPlaceAndOnlyTighten() throws {
        let p = try writableCopy()
        var b = try IntakeBoard.load(p)
        XCTAssertEqual(b.budgets.map(\.key), ["daily_usd", "per_case_usd"])
        try b.setBudget("daily_usd", 3)
        XCTAssertEqual(b.budgets.first { $0.key == "daily_usd" }?.value, 3)
        XCTAssertThrowsError(try b.setBudget("per_case_usd", 0.9)) { e in XCTAssertEqual((e as? IntakeRefusal)?.check, "C16") }
        XCTAssertThrowsError(try b.setApprovalLimit("invoice_usd", 30000)) { e in XCTAssertEqual((e as? IntakeRefusal)?.check, "C16") }
        // Below a role card's own limit is refused too (C16: role cards approve no more than the customer allows).
        XCTAssertThrowsError(try b.setApprovalLimit("invoice_usd", 20000)) { e in
            XCTAssertTrue((e as? IntakeRefusal)?.message.contains("role card field-owner") ?? false, "\(e)")
        }
        try b.setApprovalLimit("invoice_usd", 25000)   // the default: no key written
        // LAB-2799: a raise is checked against the recipes the lane routes to (C2) right on the board: the docket's
        // matcher agent may see public data only, so regulatory_dockets cannot carry confidential data yet.
        XCTAssertThrowsError(try b.setDataClass(useCase: "regulatory_dockets", "confidential")) { e in
            XCTAssertEqual((e as? IntakeRefusal)?.check, "C2")
            XCTAssertTrue((e as? IntakeRefusal)?.message.hasPrefix("regulatory_dockets cannot carry confidential data yet: docket-change-to-action: ") ?? false, "\(e)")
        }
        XCTAssertEqual(b.lanes.first { $0.id == "regulatory_dockets" }?.dataClass, "public", "refused: nothing changed")
        XCTAssertThrowsError(try b.setDataClass(useCase: "document_processing", "public")) { e in XCTAssertEqual((e as? IntakeRefusal)?.check, "C16") }
        XCTAssertThrowsError(try b.setDataClass(useCase: "document_processing", "secret"))
        // Back to the default removes the key, so the default applies.
        try b.setDataClass(useCase: "regulatory_dockets", "public")
        try b.save()
        let cust = try XCTUnwrap(SystemProjectChecks.read(p, "intake/controls.yaml"))
        XCTAssertEqual(cust["budgets"]?["daily_usd"]?.double, 3)
        XCTAssertNil(cust["approval_limits"])
        XCTAssertNil(cust["data_classes"], "the class went back to the default")
        XCTAssertEqual(C16CustomerFloorsOnlyTighten().runProject(CheckContext.load(project: p)).map(\.message), [])
    }

    // MARK: LAB-2735 · the agent builder

    func testTheModelSlotGetsAFallbackLadderThatNeverWidensWhereDataGoes() throws {
        let p = try writableCopy()
        var a = try AgentBuilder.load(p, agent: "warrant-writer")
        XCTAssertEqual(a.model, "claude-haiku-4-5")
        XCTAssertEqual(a.fallbackLadder, [])
        XCTAssertTrue(a.fallbackCandidates.contains("claude-sonnet-4-5"))
        XCTAssertFalse(a.fallbackCandidates.contains("moonshot/kimi-k3"), "Kimi may not see confidential data, which Haiku sees")
        XCTAssertTrue(a.fallbackRefusal("moonshot/kimi-k3")?.contains("a fallback never widens where data goes") ?? false, a.fallbackRefusal("moonshot/kimi-k3") ?? "")
        XCTAssertNotNil(a.fallbackRefusal("claude-haiku-4-5"))
        try a.addFallback("claude-sonnet-4-5")
        XCTAssertEqual(a.fallbackLadder, ["claude-sonnet-4-5"])
        XCTAssertThrowsError(try a.addFallback("moonshot/kimi-k3"))
        // The breaker replays outcomes: a timeout on Haiku is served by Sonnet. No model is called.
        let served = a.fallbackReplay([GatewayBreaker.Call(at: 0, outcome: ["claude-haiku-4-5": "timeout"])])
        XCTAssertEqual(served.first?.model, "claude-sonnet-4-5")
        XCTAssertTrue(try a.pendingChanges().keys.contains("models.yaml"))
        let w = try a.save()
        XCTAssertTrue(w.contains("models.yaml"), "\(w)")
        let ladders = SystemProjectChecks.read(p, "models.yaml")?["gateway"]?["ladders"]?.array
        XCTAssertEqual(ladders?.first?["for"]?.string, "claude-haiku-4-5")
        XCTAssertEqual(ladders?.first?["then"]?.strings, ["claude-sonnet-4-5"])
        XCTAssertEqual(try AgentBuilder.load(p, agent: "warrant-writer").fallbackLadder, ["claude-sonnet-4-5"])
        var b = try AgentBuilder.load(p, agent: "warrant-writer")
        try b.removeFallback("claude-sonnet-4-5")
        XCTAssertEqual(b.fallbackLadder, [])
        // The reference refuses to save.
        var r = try AgentBuilder.load(Self.reference, agent: "warrant-writer", readOnly: true)
        try? r.addFallback("claude-sonnet-4-5")
        XCTAssertThrowsError(try r.save())
    }

    func testCompareWithAnEarlierVersionShowsThePromptLineByLine() throws {
        let p = try writableCopy()
        var a = try AgentBuilder.load(p, agent: "warrant-writer")
        XCTAssertEqual(a.promptVersions, [1])
        let first = try XCTUnwrap(a.promptStrip.first)
        a.editSection(first.id, body: "Two sentences only: what changed and the recommended action")
        // Unsaved: the saved text against the edit.
        let unsaved = try XCTUnwrap(a.compare(version: 1))
        XCTAssertTrue(unsaved.edited)
        XCTAssertEqual(unsaved.to, 2)
        XCTAssertGreaterThan(unsaved.added, 0)
        try a.save()
        let b = try AgentBuilder.load(p, agent: "warrant-writer")
        XCTAssertEqual(b.version, 2)
        XCTAssertEqual(b.promptVersions, [1, 2])
        let d = try XCTUnwrap(b.compare(version: 1))
        XCTAssertFalse(d.edited)
        XCTAssertTrue(d.lines.contains { $0.change == .added && $0.text.contains("Two sentences only") }, "\(d.lines)")
        XCTAssertTrue(d.lines.contains { $0.change == .removed }, "\(d.lines)")
        XCTAssertTrue(d.summary.hasPrefix("v1 → v2: "), d.summary)
        XCTAssertEqual(b.compare(version: 2)?.summary, "v2 → v2: the same text")
        XCTAssertNil(b.compare(version: 7))
        XCTAssertEqual(PromptVersionDiff(from: 1, to: 2, old: "A. B.", new: "A. C.").lines.map(\.change), [.same, .added, .removed])
    }

    // MARK: LAB-2737 · New system

    func testLockPhrasesKeepTheVerbsObjectAndCatchInflections() throws {
        XCTAssertEqual(NewSystem.keyPhrase("Legal advice sent without a lawyer"), "legal advice")
        XCTAssertEqual(NewSystem.keyPhrase("Move money"), "move money")
        XCTAssertEqual(NewSystem.keyPhrase("Never approve anything"), "approve")
        XCTAssertEqual(NewSystem.keyPhrase("pay anyone over $10k"), "pay over 10k")
        XCTAssertEqual(NewSystem.keyPhrase("write to the ERP"), "write erp")
        func matches(_ phrase: String, _ text: String) -> Bool {
            (try? NSRegularExpression(pattern: NewSystem.lockPattern(phrase), options: [.caseInsensitive]))?
                .firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
        }
        XCTAssertTrue(matches("move money", "Can you start moving the money today?"))
        XCTAssertTrue(matches("legal advice", "We need legal advice on this filing"))
        XCTAssertFalse(matches("move money", "money will move later"), "the order of the words counts")
        XCTAssertTrue(matches("approve", "Please approve this invoice"))
        XCTAssertEqual(NewSystem.lockKeywords("Move money"), ["money move", "move money"])
    }

    func testANewProjectPrunesStandInsKeepsAFreshManifestAndWritesARealWriteBlock() throws {
        let dst = tmp + "/rule-desk"
        let made = try NewSystem.create(.example, reference: Self.reference, to: dst)
        let fm = FileManager.default
        // Rule change + lookup: no documents archetype, exam or sample, so the documents go; dockets stay.
        XCTAssertFalse(fm.fileExists(atPath: dst + "/data/documents"))
        XCTAssertTrue(fm.fileExists(atPath: dst + "/data/dockets"))
        XCTAssertTrue(fm.fileExists(atPath: dst + "/data/register/reviewers.json"))
        let samples = try fm.contentsOfDirectory(atPath: dst + "/data/requests").sorted()
        let kept = Set(SystemProjectChecks.read(dst, "intake/intents.json")!["intents"]!.array.compactMap { $0["id"]?.string })
        for s in samples {
            let intents = SystemProjectChecks.read(dst, "data/requests/" + s)?["expected"]?["intents_present"]?.array.compactMap(\.string) ?? []
            XCTAssertTrue(intents.allSatisfy(kept.contains), "\(s) expects \(intents)")
        }
        XCTAssertLessThan(samples.count, 12)
        XCTAssertFalse(samples.contains("r04.json"), "a documents sample goes")
        // The manifest matches the folder: nothing listed but missing, nothing changed, nothing unlisted.
        let m = SystemProjectChecks.checkManifest(dst, classes: ["public", "synthetic", "confidential", "restricted"])
        XCTAssertEqual(m.findings.filter { !$0.ok }.map { "\($0.file): \($0.message)" }, [])
        // Answer 4 is a write block after the sign-off in every recipe.
        for id in made.recipes {
            let text = try String(contentsOfFile: dst + "/recipes/\(id).yaml", encoding: .utf8)
            let r = try RecipeV2.parse(text)
            XCTAssertEqual(r.writes.map(\.id), ["tracker_task"], id)
            XCTAssertEqual(r.writes.first?.after, "review.approve", id)
            XCTAssertEqual(r.gate("review")?.on["approve"], "tracker_task", id)
            XCTAssertTrue(r.transitions.contains { $0.from == "tracker_task" && $0.to == "finish" }, id)
            XCTAssertEqual(r.problems, [], id)
            let g = try RecipeCodec().graph(from: Data(text.utf8))
            XCTAssertEqual(g.block("tracker_task")?.kind, .write)
        }
        XCTAssertEqual(SystemProjectChecks.read(dst, "system.yaml")?["writes"]?.array.first?["blocks"]?.strings,
                       made.recipes.map { "\($0)#tracker_task" })
        let check = ProjectCheck.run(project: dst)
        XCTAssertEqual(check.recipes.flatMap(\.problems).filter { $0.severity == .error }.map(\.message), [])
        // The intent block names every intent the recipes route.
        XCTAssertEqual(NewSystemPlan(.example).block("intent")?.sub, "reg_change · reg_obligation_question · reg_filing_deadline")
    }

    func testRehearseFromTheNewSystemPageRunsAStandInWithNothingHosted() throws {
        let r = try NewSystem.rehearse(.example, reference: Self.reference)
        addTeardownBlock { try? FileManager.default.removeItem(atPath: r.project) }
        XCTAssertEqual(r.rehearsal.recipe, "rule-change-to-action")
        XCTAssertGreaterThan(r.rehearsal.steps.count, 3)
        XCTAssertEqual(r.rehearsal.summary.hostedCalls, 0)
        XCTAssertTrue(r.rehearsal.refused.isEmpty)
        // On a created project it rehearses there (nothing new is written).
        let dst = tmp + "/made"
        _ = try NewSystem.create(.example, reference: Self.reference, to: dst)
        let again = try NewSystem.rehearse(.example, reference: Self.reference, project: dst)
        XCTAssertEqual(again.project, dst)
        XCTAssertEqual(again.rehearsal.steps.count, r.rehearsal.steps.count)
    }

    func testNoJudgeArchetypeWhileTheJudgeHasNoRecordings() throws {
        // The judge's stand-in recordings are empty on purpose (REFERENCE.md: the lab ran it off), so a "two answers →
        // judge" system would only escalate. New system offers the three archetypes with recordings (LAB-2737, documented).
        let rec = try String(contentsOfFile: Self.reference + "/data/recordings/judge.jsonl", encoding: .utf8)
        XCTAssertTrue(rec.split(separator: "\n").isEmpty)
        // LAB-3004 adds archetype 4 (playbook → HTML), whose recordings come from examples/proposal-desk; still no judge.
        XCTAssertEqual(NewSystemArchetype.allCases.map(\.rawValue), ["rule-change", "documents", "lookup", "playbook-to-html"])
    }

    // MARK: LAB-2740 · data stores, write blocks, the retrieval index

    /// Acme's lookup recipe with its register as a data store the lookup reads.
    func lookupWithStore() throws -> Data {
        let url = URL(fileURLWithPath: Self.reference + "/recipes/obligation-lookup.yaml")
        var o = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        o["stores"] = [["id": "register", "kind": "register", "path": "data/register", "read_by": ["lookup"]]]
        let codec = RecipeCodec()
        return try codec.file(from: codec.graph(from: JSONSerialization.data(withJSONObject: o)), preserving: nil)
    }

    func testAStoreHasAFileFormThatRoundTripsAndChecks() throws {
        let data = try lookupWithStore()
        let codec = RecipeCodec()
        let g = try codec.graph(from: data)
        let st = try XCTUnwrap(g.block("register"))
        XCTAssertEqual(st.typeRef?.part, .store)
        XCTAssertEqual(st.kind, .data)
        XCTAssertEqual(st.sub, "data/register")
        XCTAssertEqual(st.ports.outputs.map(\.type), [.register])
        let w = try XCTUnwrap(g.wires.first { $0.from.block == "register" })
        XCTAssertEqual(w.source, .reads)
        XCTAssertEqual(w.to, PortRef("lookup", "register"))
        XCTAssertFalse(g.unmodelled.contains { $0.hasPrefix("stores") }, "\(g.unmodelled)")
        // Byte round trip; a second save writes the same bytes.
        XCTAssertEqual(try codec.file(from: g, preserving: data), data)
        XCTAssertEqual(try codec.file(from: try codec.graph(from: data), preserving: nil), data)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("\"read_by\": [\"lookup\"]") || text.contains("\"read_by\": [\n"), text)
        // The recipe reader keeps it and finds nothing wrong; neither do the canvas checks.
        let r = try RecipeV2.parse(text)
        XCTAssertEqual(r.stores, [RecipeStoreV2(id: "register", path: "data/register", readBy: ["lookup"])])
        XCTAssertEqual(r.problems, [])
        XCTAssertEqual(try RecipeV2.parse(r.tree.pretty).stores, r.stores, "RecipeV2's own tree keeps the store")
        let ctx = CheckContext.load(project: Self.reference)
        XCTAssertEqual(CanvasChecks.run(g, ctx).filter { $0.severity == .error }.map(\.message), [])
        XCTAssertEqual(r.checkProblems(ctx).map(\.message), [])
        // Read by nobody: C10. A bad entry: R0.
        var lone = g
        lone.wires.removeAll { $0.source == .reads }
        XCTAssertTrue(CanvasChecks.run(lone, ctx).contains { $0.check == "C10" && $0.blocks == ["register"] && $0.message.contains("no step reads") })
        var bad = r
        bad.stores = [RecipeStoreV2(id: "register", kind: "lake", path: " ", readBy: ["nowhere"])]
        XCTAssertEqual(Set(bad.problems.filter { $0.hasPrefix("store register") }), [
            "store register names no path (where it lives in the project)", "store register: kind lake is not a store kind (register, index)",
            "store register is read by nowhere, which is not a stage"])
        // The schema allows it.
        let schema = try String(contentsOfFile: URL(fileURLWithPath: Self.reference).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("app/Sources/OneRoofCore/Resources/schemas/recipe.schema.json").path, encoding: .utf8)
        XCTAssertTrue(schema.contains("\"stores\"") && schema.contains("\"read_by\""))
    }

    func testStoresAreAddedWiredAndEditedOnTheCanvasAsOneUndoStepEach() throws {
        let src = try Data(contentsOf: URL(fileURLWithPath: Self.reference + "/recipes/obligation-lookup.yaml"))
        let codec = RecipeCodec()
        let e = GraphEditor(graph: try codec.graph(from: src), layout: GraphLayout(), undoManager: UndoManager())
        let tpl = try XCTUnwrap(BlockTemplate.designerPalette().flatMap(\.items).first { $0.id == "register" })
        XCTAssertEqual(tpl.part, .store)
        let id = try e.add(tpl, at: GraphPoint(x: 0, y: 200))
        XCTAssertEqual(e.graph.block(id)?.properties["path"]?.string, "data/register")
        _ = try e.connect(PortRef(id, "register"), PortRef("lookup", "register"))
        XCTAssertEqual(e.graph.wires.last?.source, .reads)
        XCTAssertFalse(e.graph.wires.last?.isSendBack ?? true)
        XCTAssertThrowsError(try e.setStorePath(id, "  "))
        XCTAssertThrowsError(try e.setStorePath(id, "../outside"))
        try e.setStorePath(id, "data/register/obligations.json")
        XCTAssertEqual(e.graph.block(id)?.sub, "data/register/obligations.json")
        let file = String(decoding: try codec.file(from: e.graph, preserving: src), as: UTF8.self)
        let r = try RecipeV2.parse(file)
        XCTAssertEqual(r.stores.first?.readBy, ["lookup"])
        XCTAssertEqual(r.stores.first?.path, "data/register/obligations.json")
        XCTAssertEqual(r.problems, [])
        try e.setStoreKind(id, "index")
        XCTAssertEqual(e.graph.block(id)?.ports.outputs.map(\.name), ["index"])
        XCTAssertEqual(e.graph.wires.first { $0.from.block == id }?.from.port, "index")
        e.undoManager.undo()
        XCTAssertEqual(e.graph.block(id)?.ports.outputs.map(\.name), ["register"])
    }

    func testTheRetrievalIndexIsADropSlotAndTheRuntimeReadsTheSettings() throws {
        let p = try writableCopy()
        let url = URL(fileURLWithPath: p + "/recipes/docket-change-to-action.yaml")
        let codec = RecipeCodec()
        let e = GraphEditor(graph: try codec.graph(from: Data(contentsOf: url)), layout: GraphLayout(), undoManager: UndoManager())
        XCTAssertThrowsError(try e.setRetrievalIndex("shortlist", store: "nope"))
        let idx = try e.add(try XCTUnwrap(BlockTemplate.designerPalette().flatMap(\.items).first { $0.id == "index" }), at: GraphPoint(x: 0, y: 300))
        try e.setRetrievalIndex("shortlist", store: idx)
        XCTAssertEqual(RetrievalSettings.of(try XCTUnwrap(e.graph.block("shortlist"))).index, idx)
        XCTAssertTrue(e.graph.wires.contains { $0.from.block == idx && $0.to.block == "shortlist" && $0.source == .reads })
        var s = RetrievalSettings.of(e.graph.block("shortlist")!)
        s.k = 2; s.method = .hybrid
        try e.setRetrieval("shortlist", s)
        try codec.file(from: e.graph, preserving: Data(contentsOf: url)).write(to: url)
        // The emulator reads them: top 2, the index named, hybrid said to have run as BM25.
        let ses = try RehearseSession.open(projectRoot: p, recipe: "docket-change-to-action")
        let r = try ses.rehearse("r01")
        let step = try XCTUnwrap(r.steps.first { $0.block == "shortlist" })
        XCTAssertTrue(step.output.contains("top 2"), step.output)
        XCTAssertTrue(step.output.contains("so BM25 ran"), step.output)
        // Acme itself (no settings) runs as before: no "top" in the line.
        let acme = try RehearseSession.open(projectRoot: Self.reference, recipe: "docket-change-to-action").rehearse("r01")
        XCTAssertFalse(try XCTUnwrap(acme.steps.first { $0.block == "shortlist" }).output.contains("top "))
    }
}
