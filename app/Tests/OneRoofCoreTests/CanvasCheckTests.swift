import XCTest
@testable import OneRoofCore

/// LAB-2520 · LAB-2603 · LAB-2641 · V2 F2 · Every canvas check passes on a design that keeps its rule and fails on one
/// that breaks it, named after the check (`test_C5_lmValueReachesWriteWithoutVerifier_fails`). Most cases start from
/// Acme 2015's docket recipe with the reference's own context (clean) and break one thing.
final class CanvasCheckTests: XCTestCase {
    static var reference: String { ReferenceManifestTests.reference }
    lazy var acme = CheckContext.load(project: Self.reference)

    func docket() throws -> Graph { try CanvasFixtures.docket() }
    func doc() throws -> Graph { try CanvasFixtures.acme("document-to-record.yaml") }

    func run(_ check: any CanvasCheck, _ g: Graph, _ ctx: CheckContext? = nil) -> [CanvasProblem] { check.run(g, ctx ?? acme) }
    func project(_ check: any CanvasCheck, _ ctx: CheckContext) -> [CanvasProblem] { check.runProject(ctx) }

    // MARK: Building blocks for small graphs

    func role(_ id: String, _ kind: BlockKind, ins: [(String, PortType)] = [], outs: [(String, PortType, [String]?)] = []) -> Block {
        var inD: [String: PortDecl] = [:], outD: [String: PortDecl] = [:]
        for (n, t) in ins { inD[n] = PortDecl(t) }
        for (n, t, v) in outs { outD[n] = PortDecl(t, values: v) }
        return Block(id: id, kind: kind, typeRef: TypeRef(.role, id, inputs: ins.map(\.0), outputs: outs.map(\.0), inputDecls: inD, outputDecls: outD), label: id)
    }
    func wire(_ a: String, _ ap: String, _ b: String, _ bp: String, when: Condition? = nil, back: Bool = false) -> GraphWire {
        GraphWire(id: "\(a)>\(b)", from: PortRef(a, ap), to: PortRef(b, bp), when: when, isSendBack: back)
    }
    var finish: Block { Block(id: "finish", kind: .finish, typeRef: TypeRef(.finish, "finish"), label: "Finish line") }

    // MARK: Acme 2015

    func testAcme2015IsCleanUnderEveryCheck() throws {
        let r = ProjectCheck.run(project: Self.reference)
        XCTAssertEqual(r.recipes.count, 3)
        XCTAssertTrue(r.unreadable.isEmpty, "\(r.unreadable)")
        XCTAssertEqual(r.all.map { "\($0.check) \($0.message)" }, [], r.text)
        XCTAssertEqual(r.teamProblems, [])
        XCTAssertTrue(r.ok)
        // And in Ship, where a missing exam is an error.
        XCTAssertTrue(ProjectCheck.run(project: Self.reference, place: .ship).ok)
    }

    func testEveryCheckHasAPassingAndAFailingTest() {
        let names = Self.defaultTestSuite.tests.map(\.name)
        for id in CanvasChecks.ids {
            XCTAssertTrue(names.contains { $0.contains("test_\(id)_") && $0.hasSuffix("_passes]") }, "\(id) has a passing test")
            XCTAssertTrue(names.contains { $0.contains("test_\(id)_") && $0.hasSuffix("_fails]") }, "\(id) has a failing test")
        }
        XCTAssertEqual(CanvasChecks.ids, ["R0"] + (1...17).map { "C\($0)" })
    }

    // MARK: R0 · the recipe file's rules (RecipeV2.problems)

    func test_R0_recipeFileRules_passes() throws {
        XCTAssertEqual(run(RecipeFileRules(), try docket()), [])
    }

    func test_R0_stageWithUndeclaredRole_fails() throws {
        var g = try docket()
        let i = g.blocks.firstIndex { $0.id == "guard" }!
        g.blocks[i].typeRef?.name = "nobody"
        let p = run(RecipeFileRules(), g)
        XCTAssertTrue(p.contains { $0.message == "stage guard is played by nobody, which is not a role" }, "\(p.map(\.message))")
        XCTAssertEqual(p.map(\.message).sorted(), try RecipeCodec.recipe(from: g).problems.sorted(), "R0 is RecipeV2.problems")
    }

    // MARK: C1

    func test_C1_checkerIsNotTheMaker_passes() throws {
        XCTAssertEqual(run(C1CheckerIsNotTheMaker(), try docket()), [])
        // A checker on another model passes.
        var g = try docket()
        g.roles[g.roles.firstIndex { $0.id == "checker" }!].properties["independent_of"] = .string("interpreter")
        g.setModel("claude-sonnet-4-5", ofRole: "checker")
        g.roles[g.roles.firstIndex { $0.id == "checker" }!].agent = "warrant-writer"
        XCTAssertEqual(run(C1CheckerIsNotTheMaker(), g), [])
    }

    func test_C1_checkerSameAgentAndModelAsMaker_fails() throws {
        var g = try docket()
        let i = g.roles.firstIndex { $0.id == "checker" }!
        g.roles[i].properties["independent_of"] = .string("interpreter")
        g.roles[i].agent = "warrant-writer"; g.roles[i].model = "claude-haiku-4-5"
        let p = run(C1CheckerIsNotTheMaker(), g)
        XCTAssertEqual(p.count, 1)
        XCTAssertEqual(p.first?.blocks, ["checker", "interpreter"])
        XCTAssertTrue(p.first?.fixes.contains { !$0.safe && $0.title.contains("claude-sonnet-4-5") } ?? false)
        // A judge fed by its maker on the same agent and model fails too (no `independent_of` needed).
        var j = Graph(blocks: [role("maker", .lm, outs: [("handoff", .handoff, nil)]), role("judge", .lm, ins: [("handoff", .handoff)], outs: [("verdict", .verdict, ["PASS", "FAIL"])]), finish],
                      wires: [wire("maker", "handoff", "judge", "handoff"), wire("judge", "verdict", "finish", "in")],
                      roles: [GraphRole(id: "maker", by: "model", agent: "claude", model: "opus"), GraphRole(id: "judge", by: "model", agent: "claude", model: "opus")])
        XCTAssertEqual(run(C1CheckerIsNotTheMaker(), j, CheckContext()).count, 1)
        j.setModel("sonnet", ofRole: "judge")
        XCTAssertEqual(run(C1CheckerIsNotTheMaker(), j, CheckContext()), [])
    }

    // MARK: C2

    func test_C2_publicDataOnAllowedModels_passes() throws {
        XCTAssertEqual(run(C2RestrictedDataNeverReachesAHostedModel(), try docket()), [])
        XCTAssertEqual(run(C2RestrictedDataNeverReachesAHostedModel(), try doc()), [], "confidential documents on models allowed confidential")
    }

    func test_C2_restrictedDataReachesHostedModel_fails() throws {
        var g = try docket()
        g.settings["data_class"] = .string("restricted")
        let p = run(C2RestrictedDataNeverReachesAHostedModel(), g)
        let lm = try XCTUnwrap(p.first { $0.blocks == ["interpreter"] })
        XCTAssertTrue(lm.message.contains("hosted model"), lm.message)
        XCTAssertTrue(lm.wires.contains("checker>interpreter"), "the incoming wire is red too")
        XCTAssertTrue(p.contains { $0.blocks == ["matcher"] }, "the small model may not see restricted data either")
    }

    // MARK: C3

    func test_C3_restrictedIntentsGoToAPerson_passes() {
        XCTAssertEqual(project(C3RestrictedIntentNeverWiredToARecipe(), acme), [])
    }

    func test_C3_restrictedIntentWiredToARecipe_fails() throws {
        var ctx = acme
        var intake = try XCTUnwrap(ctx.intake)
        let i = intake.useCases.firstIndex { $0.id == "document_processing" }!
        intake.useCases[i].intents.append("payment_request")
        let r = intake.useCases.firstIndex { $0.id == "restricted_finance" }!
        intake.useCases[r].recipe = "document-to-record"
        ctx.intake = intake
        let p = project(C3RestrictedIntentNeverWiredToARecipe(), ctx)
        XCTAssertTrue(p.contains { $0.message.contains("intent payment_request is restricted") && $0.message.contains("document_processing") }, "\(p.map(\.message))")
        XCTAssertTrue(p.contains { $0.message.contains("use case restricted_finance is restricted") })
        XCTAssertTrue(p.allSatisfy { $0.fixes.allSatisfy(\.safe) }, "sending to a person only tightens")
    }

    // MARK: C4

    func test_C4_checkerWritesAVerdict_passes() throws {
        XCTAssertEqual(run(C4CheckerWritesAVerdict(), try docket()), [], "the docket's checker is a verifier (type), not a judge")
        let g = Graph(blocks: [role("judge", .lm, ins: [("warrant", .warrant)], outs: [("verdict", .verdict, ["PASS", "FAIL"])])])
        XCTAssertEqual(run(C4CheckerWritesAVerdict(), g, CheckContext()), [])
    }

    func test_C4_judgeWithoutVerdict_fails() throws {
        let g = Graph(blocks: [role("judge", .lm, ins: [("warrant", .warrant)], outs: [("notes", .warrant, nil)])])
        let p = run(C4CheckerWritesAVerdict(), g, CheckContext())
        XCTAssertEqual(p.map(\.blocks), [["judge"]])
        let fixed = CanvasFixes.applying(p[0].fixes, to: g)
        XCTAssertEqual(fixed.block("judge")?.ports.output("verdict")?.type, .verdict)
        XCTAssertEqual(run(C4CheckerWritesAVerdict(), fixed, CheckContext()), [])
    }

    // MARK: C5

    func lmToWrite(verifier: Bool) -> Graph {
        let lm = role("reader", .lm, ins: [("document", .document)], outs: [("fields", .fields, nil)])
        let v = role("verify", .code, ins: [("fields", .fields)], outs: [("fields", .fields, nil)])
        let w = Block(id: "erp", kind: .write, typeRef: TypeRef(.write, "erp", inputs: ["fields"], inputDecls: ["fields": PortDecl(.fields)]), label: "ERP")
        let wires = verifier ? [wire("reader", "fields", "verify", "fields"), wire("verify", "fields", "erp", "fields")] : [wire("reader", "fields", "erp", "fields")]
        return Graph(blocks: [lm] + (verifier ? [v] : []) + [w], wires: wires, roles: [GraphRole(id: "reader", by: "model", model: "m"), GraphRole(id: "verify", by: "code")])
    }

    func test_C5_lmValueReachesWriteThroughVerifier_passes() {
        XCTAssertEqual(run(C5LMValueReachesAWriteOnlyThroughAVerifier(), lmToWrite(verifier: true), CheckContext()), [])
    }

    func test_C5_lmValueReachesWriteWithoutVerifier_fails() throws {
        let g = lmToWrite(verifier: false)
        let p = run(C5LMValueReachesAWriteOnlyThroughAVerifier(), g, CheckContext())
        XCTAssertEqual(p.count, 1)
        XCTAssertEqual(p[0].wires, ["reader>erp"])
        let fix = try XCTUnwrap(p[0].fixes.first { $0.isGraphFix })
        XCTAssertFalse(fix.safe)
        let fixed = CanvasFixes.applying([fix], to: g)
        XCTAssertEqual(run(C5LMValueReachesAWriteOnlyThroughAVerifier(), fixed, CheckContext()), [], "a verifier now stands before the write")
    }

    // MARK: C6

    func loop(budget: Budget?) -> Graph {
        let maker = role("maker", .agent, ins: [("scope", .scope)], outs: [("handoff", .handoff, nil)])
        let checker = role("checker", .code, ins: [("handoff", .handoff)], outs: [("scope", .scope, nil)])
        return Graph(blocks: [maker, checker, finish],
                     wires: [wire("maker", "handoff", "checker", "handoff"), wire("checker", "scope", "maker", "scope", back: true), wire("checker", "scope", "finish", "in")],
                     frames: budget.map { [GraphFrame(id: "budget", kind: .budget, members: ["maker", "checker"], budget: $0)] } ?? [])
    }

    func test_C6_loopInsideABudget_passes() throws {
        XCTAssertEqual(run(C6EveryLoopHasALimit(), loop(budget: Budget(["rounds": .number(3)])), CheckContext()), [])
        XCTAssertEqual(run(C6EveryLoopHasALimit(), try docket()), [], "the review gate's re-ask waits for a person")
    }

    func test_C6_loopWithoutLimit_fails() throws {
        let g = loop(budget: nil)
        let p = run(C6EveryLoopHasALimit(), g, CheckContext())
        XCTAssertEqual(p.count, 1)
        XCTAssertEqual(p[0].wires, ["checker>maker"])
        let fix = try XCTUnwrap(p[0].fixes.first)
        XCTAssertTrue(fix.safe)
        let fixed = CanvasFixes.applying([fix], to: g)
        XCTAssertEqual(fixed.frame("budget")?.budget?.rounds, 3)
        XCTAssertEqual(run(C6EveryLoopHasALimit(), fixed, CheckContext()), [])
        // A rounds-left condition stops it by itself.
        var cond = g
        cond.wires[1].when = .all([.verdict(.fail), .roundsLeft])
        XCTAssertEqual(run(C6EveryLoopHasALimit(), cond, CheckContext()), [])
    }

    // MARK: C7

    func test_C7_everyOutputReadOrRecorded_passes() throws {
        for name in CanvasFixtures.acmeNames { XCTAssertEqual(run(C7EveryOutputIsRead(), try CanvasFixtures.acme(name)), [], name) }
    }

    func test_C7_unreadOutput_fails() throws {
        var g = try docket()
        g.blocks[g.blocks.firstIndex { $0.id == "mapper" }!].properties["recorded_only"] = nil
        let p = run(C7EveryOutputIsRead(), g)
        XCTAssertEqual(p.map(\.id), ["C7:port:mapper.unmapped"])
        XCTAssertEqual(p[0].severity, .warning, "an unread output is amber")
        let fixed = CanvasFixes.applying(p[0].fixes, to: g)
        XCTAssertEqual(run(C7EveryOutputIsRead(), fixed), [])
        XCTAssertEqual(fixed, try docket(), "marking it recorded only gives back the reference file's graph")
    }

    // MARK: C8

    func test_C8_gateResolvesToARoleCard_passes() throws {
        for name in CanvasFixtures.acmeNames { XCTAssertEqual(run(C8EveryGateNamesAPersonOrRole(), try CanvasFixtures.acme(name)), [], name) }
        let team = try XCTUnwrap(acme.team)
        guard case .role(let card) = team.resolve("the owning reviewer") else { return XCTFail("the review gate resolves to a role card") }
        XCTAssertEqual(card.id, "owning-reviewer")
        guard case .person(let p) = team.resolve("Chief Risk Officer") else { return XCTFail("a person resolves by name") }
        XCTAssertEqual(p.id, "rev-acme-cro")
    }

    func test_C8_gateNamesNobodyOnTheTeam_fails() throws {
        var g = try docket()
        g.setProperty("asks", .string("the CFO"), ofBlock: "review")
        let p = run(C8EveryGateNamesAPersonOrRole(), g)
        XCTAssertEqual(p.map(\.blocks), [["review"]])
        XCTAssertTrue(p[0].fixes.contains { $0.title.contains("Owning reviewer") })
        // Picking a role card from the team resolves it (Who slot: `who` wins over `asks`).
        let pick = try XCTUnwrap(p[0].fixes.first { $0.id == "C8.who.review.field-owner" })
        XCTAssertEqual(run(C8EveryGateNamesAPersonOrRole(), CanvasFixes.applying([pick], to: g)), [])
        // With no team, a gate must still name someone.
        var none = try docket()
        none.setProperty("asks", .string(""), ofBlock: "review")
        let i = none.blocks.firstIndex { $0.id == "review" }!
        none.blocks[i].sub = nil
        XCTAssertEqual(run(C8EveryGateNamesAPersonOrRole(), none, CheckContext()).count, 1)
    }

    // MARK: C9

    func test_C9_everyDeclaredValueHasAPath_passes() throws {
        for name in CanvasFixtures.acmeNames { XCTAssertEqual(run(C9EveryDeclaredValueHasAPath(), try CanvasFixtures.acme(name)), [], name) }
    }

    func test_C9_valueWithoutAPath_fails() throws {
        var g = try docket()
        g.wires.removeAll { $0.id == "matcher>review" }
        let p = run(C9EveryDeclaredValueHasAPath(), g)
        XCTAssertEqual(p.count, 1)
        XCTAssertTrue(p[0].message.contains("when result is escalate"), p[0].message)
        let fixed = CanvasFixes.applying(p[0].fixes, to: g)
        XCTAssertEqual(run(C9EveryDeclaredValueHasAPath(), fixed), [], "an explicit otherwise to the end")
        XCTAssertEqual(fixed.wires.last?.says, "recorded, not sent on")
        // A gate answer that leads nowhere.
        var gate = try docket()
        gate.wires.removeAll { $0.id == "review.on_reject" }
        XCTAssertTrue(run(C9EveryDeclaredValueHasAPath(), gate).contains { $0.at == [.port("review", "reject")] })
    }

    // MARK: C10

    func test_C10_everyBlockReachable_passes() throws {
        for name in CanvasFixtures.acmeNames { XCTAssertEqual(run(C10EveryBlockIsReachable(), try CanvasFixtures.acme(name)), [], name) }
    }

    func test_C10_orphanBlock_fails() throws {
        var g = try docket()
        g.blocks.append(role("orphan", .code, ins: [("changes", .changes)], outs: [("changes", .changes, nil)]))
        g.wires.append(wire("guard", "changes", "orphan", "changes"))
        let p = run(C10EveryBlockIsReachable(), g)
        XCTAssertEqual(p.map(\.blocks), [["orphan"]])
        XCTAssertTrue(p[0].message.contains("never reaches a finish"))
        // Ghosts are fine while designing, problems for Rehearse.
        var ghosted = try docket()
        ghosted.ghosts = [Block(id: "ghost1", kind: .lm, typeRef: nil, label: "suggested")]
        XCTAssertEqual(run(C10EveryBlockIsReachable(), ghosted), [])
        var rehearse = acme; rehearse.place = .rehearse
        XCTAssertEqual(run(C10EveryBlockIsReachable(), ghosted, rehearse).map(\.blocks), [["ghost1"]])
    }

    // MARK: C11

    func test_C11_everyModelPinned_passes() throws {
        XCTAssertEqual(run(C11EveryModelIsPinned(), try docket()), [], "Acme's package pins every model (Scenarios H3)")
        var ctx = acme
        ctx.registry = CheckModelRegistry([ModelEntry(id: "claude-haiku-4-5", kind: "closed", versions: ["20251001"]),
                                           ModelEntry(id: "ed-minilm-l6-3way", kind: "classic")])
        var g = try docket()
        g.setModel("claude-haiku-4-5@20251001", ofRole: "interpreter")
        XCTAssertEqual(run(C11EveryModelIsPinned(), g, ctx), [])
    }

    func test_C11_floatingModel_fails() throws {
        var ctx = acme
        // Without the package's pins (Scenarios H3: a pinned package makes a bare id pinned, as X3 says), the registry decides.
        ctx.package = nil
        ctx.registry = CheckModelRegistry([ModelEntry(id: "claude-haiku-4-5", kind: "closed", versions: ["20251001", "20260301"]),
                                           ModelEntry(id: "ed-minilm-l6-3way", kind: "classic")])
        let g = try docket()
        let p = run(C11EveryModelIsPinned(), g, ctx)
        XCTAssertEqual(p.map(\.blocks), [["interpreter"]])
        let pin = try XCTUnwrap(p[0].fixes.first)
        XCTAssertTrue(pin.safe)
        XCTAssertEqual(pin.title, "Pin current (claude-haiku-4-5@20260301)")
        XCTAssertEqual(run(C11EveryModelIsPinned(), CanvasFixes.applying([pin], to: g), ctx), [])
        // A model outside the registry, and `latest`.
        var other = g
        other.setModel("gpt-latest", ofRole: "interpreter")
        XCTAssertTrue(run(C11EveryModelIsPinned(), other).first?.message.contains("floats") ?? false)
        other.setModel("mystery-model", ofRole: "interpreter")
        XCTAssertTrue(run(C11EveryModelIsPinned(), other).first?.message.contains("not in the model registry") ?? false)
    }

    // MARK: C12

    func test_C12_agentsHaveExams_passes() throws {
        for name in CanvasFixtures.acmeNames { XCTAssertEqual(run(C12AnAgentHasAnExam(), try CanvasFixtures.acme(name)), [], name) }
    }

    func test_C12_agentWithoutExam_fails() throws {
        var ctx = acme
        for k in ctx.agents.keys { ctx.agents[k]?.exam = nil }
        let g = try docket()
        let design = run(C12AnAgentHasAnExam(), g, ctx)
        XCTAssertEqual(Set(design.flatMap(\.blocks)), ["matcher", "interpreter"])
        XCTAssertTrue(design.allSatisfy { $0.severity == .warning }, "a warning while designing")
        ctx.place = .ship
        XCTAssertTrue(run(C12AnAgentHasAnExam(), g, ctx).allSatisfy { $0.severity == .error }, "an error in Ship")
        // A set that lists the agent is an exam too.
        ctx.exams["dockets"] = ["matcher", "warrant-writer"]
        XCTAssertEqual(run(C12AnAgentHasAnExam(), g, ctx), [])
    }

    // MARK: C13

    func test_C13_nestedBudgetsFit_passes() throws {
        var g = try docket()
        g.frames.append(GraphFrame(id: "group:tail", kind: .pattern, members: ["interpreter", "router"], budget: Budget(["minutes": .number(1)])))
        XCTAssertEqual(run(C13NestedBudgetsFit(), g), [])
    }

    func test_C13_childBudgetExceedsParent_fails() throws {
        var g = try docket()
        g.frames.append(GraphFrame(id: "group:tail", kind: .pattern, members: ["interpreter", "router"], budget: Budget(["minutes": .number(5)])))
        let i = g.frames.firstIndex { $0.id == "budget" }!
        g.frames[i].budget?.values["per_case_usd"] = .number(0.9)
        let p = run(C13NestedBudgetsFit(), g)
        XCTAssertEqual(p.count, 2, "\(p.map(\.message))")
        XCTAssertTrue(p.contains { $0.at.first == .frame("group:tail") && $0.message.contains("5 minutes") })
        XCTAssertTrue(p.contains { $0.message.contains("the customer allows 0.5 for a case") })
        XCTAssertTrue(p.allSatisfy { $0.fixes.allSatisfy(\.safe) })
        XCTAssertEqual(run(C13NestedBudgetsFit(), CanvasFixes.applying(p.flatMap(\.fixes), to: g)), [])
    }

    // MARK: C14

    func test_C14_noSecretsInPinnedParts_passes() throws {
        XCTAssertEqual(run(C14SecretsNeverInPinnedParts(), try docket()), [])
        XCTAssertEqual(project(C14SecretsNeverInPinnedParts(), acme), [], "env names are fine; images are pinned without values")
        var ctx = acme
        ctx.environments = EnvironmentsModel(json: .object(["environments": .array([.object(["id": .string("prod"),
            "config": .object(["key": .string("cluster-secret:acme/anthropic")])])])]))
        XCTAssertEqual(project(C14SecretsNeverInPinnedParts(), ctx), [], "a reference in an environment is where secrets belong")
    }

    func test_C14_secretInPinnedPart_fails() throws {
        var g = try docket()
        g.setProperty("api_key", .string("sk-" + "abcdefghijklmnopqrstuvwx"), ofBlock: "interpreter")
        XCTAssertEqual(run(C14SecretsNeverInPinnedParts(), g).map(\.blocks), [["interpreter"]])
        var ctx = acme
        var pkg = try XCTUnwrap(ctx.package)
        if case .object(var o) = pkg {
            o["pinned"] = .array([.object(["name": .string("acme-lab"), "config": .object(["token": .string("keychain:acme-token")])])])
            o["config"] = .object(["ANTHROPIC_API_KEY": .string("sk-" + "0123456789abcdefghijkl")])
            pkg = .object(o)
        }
        ctx.package = pkg
        let p = project(C14SecretsNeverInPinnedParts(), ctx)
        XCTAssertTrue(p.contains { $0.message.contains("key or token value") && $0.at == [.file("package/manifest.yaml", key: "config.ANTHROPIC_API_KEY")] }, "\(p.map(\.message))")
        XCTAssertTrue(p.contains { $0.message.contains("referenced from a pinned part") })
    }

    // MARK: C15

    func envs(_ staging: String?, _ prod: String?) -> EnvironmentsModel {
        func e(_ id: String, _ to: [String], _ rb: String?) -> JSONValue {
            var o: [String: JSONValue] = ["id": .string(id), "promotes_to": .array(to.map(JSONValue.string))]
            if let rb { o["rollback"] = .string(rb) }
            return .object(o)
        }
        return EnvironmentsModel(json: .object(["environments": .array([e("emulator", ["staging"], nil), e("staging", ["prod"], staging), e("prod", [], prod)])]))!
    }

    func test_C15_rollbackPathExists_passes() {
        XCTAssertEqual(project(C15ARollbackPathAlwaysExists(), acme), [], "no environments yet: nothing to check")
        var ctx = acme; ctx.environments = envs("previous-freight", "staging")
        XCTAssertEqual(project(C15ARollbackPathAlwaysExists(), ctx), [])
    }

    func test_C15_noRollbackPath_fails() throws {
        var ctx = acme; ctx.environments = envs(nil, "nowhere")
        let p = project(C15ARollbackPathAlwaysExists(), ctx)
        XCTAssertEqual(p.count, 2, "\(p.map(\.message))")
        XCTAssertTrue(p.contains { $0.message == "staging is promoted into but has no rollback path" })
        XCTAssertTrue(p.contains { $0.message.contains("prod rolls back to nowhere") })
        XCTAssertTrue(p.allSatisfy { $0.fixes.first?.safe == true })
    }

    // MARK: C16

    func test_C16_customerFloorsOnlyTighten_passes() {
        XCTAssertEqual(project(C16CustomerFloorsOnlyTighten(), acme), [])
        var ctx = acme
        ctx.controls?.customer = .object(["intent_threshold": .number(0.9), "restricted_threshold": .number(0.5),
                                          "allowed_models": .object(["public": .array([.string("rules")])]),
                                          "approval_limits": .object(["invoice_usd": .number(25000)])])
        XCTAssertEqual(project(C16CustomerFloorsOnlyTighten(), ctx), [], "the customer tightened everything")
    }

    func test_C16_customerLoosensAFloor_fails() throws {
        var ctx = acme
        ctx.controls?.customer = .object(["intent_threshold": .number(0.7), "allowed_models": .object(["restricted": .array([.string("rules"), .string("claude-haiku-4-5")])]),
                                          "approval_limits": .object(["invoice_usd": .number(90000), "auto_commit": .bool(true)]),
                                          "data_classes": .object(["vendor_payments": .string("public")])])
        var team = try XCTUnwrap(ctx.team)
        team.roles[team.roles.firstIndex { $0.id == "escalation" }!].approvalLimits["invoice_usd"] = 1_000_000
        ctx.team = team
        let p = project(C16CustomerFloorsOnlyTighten(), ctx)
        let keys = Set(p.flatMap(\.at).map(\.description))
        for k in ["file:intake/controls.yaml#intent_threshold", "file:intake/controls.yaml#allowed_models.restricted",
                  "file:intake/controls.yaml#approval_limits.invoice_usd", "file:intake/controls.yaml#approval_limits.auto_commit",
                  "file:intake/controls.yaml#data_classes.vendor_payments", "file:team.yaml#roles[id=escalation].approval_limits.invoice_usd"] {
            XCTAssertTrue(keys.contains(k), "\(k) in \(keys.sorted())")
        }
        XCTAssertTrue(p.allSatisfy { $0.fixes.allSatisfy(\.safe) }, "putting a floor back only tightens")
    }

    // MARK: C17

    func zones(_ allowHostedConfidential: Bool) -> [TrainingModel.Zone] {
        [.init(id: "thisMac", location: "local", allows: ["public", "synthetic", "confidential"]),
         .init(id: "modal", location: "hosted", allows: allowHostedConfidential ? ["public", "synthetic", "confidential"] : ["public", "synthetic"])]
    }

    func test_C17_trainingInsideTheBoundary_passes() throws {
        XCTAssertEqual(project(C17TrainingComputeInsideTheDataBoundary(), acme), [], "no zones yet: nothing to check")
        var ctx = acme
        ctx.training?.zones = zones(false)
        XCTAssertEqual(ctx.training?.jobs.map(\.id), ["matcher-finetune"])
        XCTAssertEqual(project(C17TrainingComputeInsideTheDataBoundary(), ctx), [], "synthetic data on this Mac")
    }

    func test_C17_restrictedDatasetInHostedZone_fails() throws {
        var ctx = acme
        var t = try XCTUnwrap(ctx.training)
        t.zones = zones(false)
        t.jobs[0].target = "modal"
        t.datasets["matcher-pairs-acme-2015"] = "confidential"
        ctx.training = t
        let p = project(C17TrainingComputeInsideTheDataBoundary(), ctx)
        XCTAssertEqual(p.count, 1)
        XCTAssertTrue(p[0].message.contains("confidential data into modal"), p[0].message)
        XCTAssertEqual(p[0].fixes.map(\.title), ["Run it in thisMac (local)"])
    }
}
