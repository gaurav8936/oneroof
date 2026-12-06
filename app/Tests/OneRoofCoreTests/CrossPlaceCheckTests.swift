import XCTest
@testable import OneRoofCore

/// LAB-2554 · LAB-2555 · LAB-2556 · LAB-2557 · Scenarios H3 · Every cross-place check passes on Acme 2015 and fails on a
/// copy that breaks it, named after the check (`test_X4_interpreterInTheMatcherSlot_fails`), plus the schemas (X9), the
/// CLI (`roof trials check`), the loader, `oneroof-check`'s cross-place section and the 50 ms budget.
final class CrossPlaceCheckTests: XCTestCase {
    static var reference: String { ReferenceManifestTests.reference }
    var tmp = ""

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("h3-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    // MARK: Helpers

    /// A writable copy of the reference.
    func acmeCopy() throws -> String {
        let p = tmp + "/acme-\(UUID().uuidString.prefix(6))"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: p)
        return p
    }

    /// Edit a JSON-syntax project file as a Foundation tree.
    func edit(_ project: String, _ rel: String, _ change: (inout [String: Any]) -> Void) throws {
        let path = project + "/" + rel
        var o = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path))) as? [String: Any])
        change(&o)
        try JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: path))
    }

    /// Change the list item with `id` in `o[key]`.
    func item(_ o: inout [String: Any], _ key: String, _ id: String, _ change: (inout [String: Any]) -> Void) {
        var list = o[key] as? [[String: Any]] ?? []
        if let i = list.firstIndex(where: { $0["id"] as? String == id }) { change(&list[i]) } else { XCTFail("no \(id) in \(key)") }
        o[key] = list
    }

    func write(_ project: String, _ rel: String, _ text: String) throws {
        try text.write(toFile: project + "/" + rel, atomically: true, encoding: .utf8)
    }

    func run(_ project: String) -> CrossPlaceChecks.Report { CrossPlaceChecks.run(project: project) }
    func problems(_ check: String, _ project: String) -> [CanvasProblem] { run(project).problems.filter { $0.check == check } }
    func errors(_ check: String, _ project: String) -> [CanvasProblem] { problems(check, project).filter { $0.severity == .error } }
    func messages(_ ps: [CanvasProblem]) -> String { ps.map(\.message).joined(separator: "\n") }

    /// The warrant writer's recordings as they were before LAB-2646: `input_ref: {request: rNN}` (a docket row gets the
    /// sample that names its docket), for the request-keyed warning path.
    func requestKeyedWarrants(_ p: String) throws {
        let path = p + "/data/recordings/warrant-writer.jsonl"
        let rows = try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n").map { line -> String in
            let s = String(line)
            if s.contains("CPUC-GO166") { return s.replacingOccurrences(of: #""input_ref": {"docket""#, with: #""input_ref": {"request": "r01", "docket""#) }
            if s.contains("CPUC-GO174") { return s.replacingOccurrences(of: #""input_ref": {"docket""#, with: #""input_ref": {"request": "r02", "docket""#) }
            return s
        }
        try write(p, "data/recordings/warrant-writer.jsonl", rows.joined(separator: "\n") + "\n")
    }

    lazy var acme = run(Self.reference)

    // MARK: Acme 2015

    func testAcme2015IsCleanUnderEveryCrossPlaceCheck() {
        XCTAssertEqual(acme.errors, 0, acme.text)
        XCTAssertTrue(acme.ok)
        // LAB-2646 fixed: the warrant writer answers by content (its docket pair), so Acme has no warning left.
        XCTAssertEqual(acme.problems.map { "\($0.check) \($0.severity.rawValue)" }, [], acme.text)
        XCTAssertEqual(CrossPlaceChecks.ids, ["X1", "X2", "X3", "X4", "X5", "X6", "X7", "X8", "X9", "X10", "X11", "X12"])
    }

    func testTheChecksShareF2sPlumbing() {
        // Each X-check is an F2 CanvasCheck: same protocol, same problem and fix shapes, sorted by the same function.
        for c in CrossPlaceChecks.standard { XCTAssertTrue(c is any CrossPlaceCheck, c.id) }
        let ctx = CheckContext.loadWithCrossPlace(project: Self.reference)
        XCTAssertEqual(CrossPlaceChecks.run(ctx).map(\.id), CanvasChecks.runProject(ctx, checks: CrossPlaceChecks.standard).map(\.id))
        // Without the files (the canvas), they find nothing: no recipe check is slowed down.
        XCTAssertEqual(CanvasChecks.runProject(CheckContext.load(project: Self.reference), checks: CrossPlaceChecks.standard).count, 0)
    }

    // MARK: X1

    func test_X1_routedIntentNamesARecipe_passes() {
        XCTAssertEqual(acme.problems.filter { $0.check == "X1" }, [])
    }

    func test_X1_routedIntentNamesAMissingOrMismatchedRecipe_fails() throws {
        let p = try acmeCopy()
        try edit(p, "intake/intents.json") { o in self.item(&o, "intents", "doc_invoice_process") { $0["recipe"] = "invoice-to-erp" } }
        try edit(p, "recipes/obligation-lookup.yaml") { $0["use_case"] = "regulatory_questions" }
        let ps = errors("X1", p)
        XCTAssertTrue(messages(ps).contains("intent doc_invoice_process routes to invoice-to-erp, which is not a recipe in recipes/"), messages(ps))
        XCTAssertTrue(messages(ps).contains("intent reg_obligation_question (use case regulatory_dockets) routes to obligation-lookup, whose use_case is regulatory_questions"), messages(ps))
        XCTAssertTrue(ps.contains { $0.at.contains(.file("recipes/obligation-lookup.yaml", key: "use_case")) })
        // "Send to a person" is a file fix; applied, that intent no longer routes.
        let missing = try XCTUnwrap(ps.first { $0.message.contains("invoice-to-erp") })
        let person = try XCTUnwrap(missing.fixes.first { $0.title.hasPrefix("Send") })
        try ProjectFixes.apply(person, project: p)
        XCTAssertFalse(messages(errors("X1", p)).contains("invoice-to-erp"))
    }

    // MARK: X2

    func test_X2_restrictedIntentEndsAtAPerson_passes() {
        XCTAssertEqual(acme.problems.filter { $0.check == "X2" }, [])
    }

    func test_X2_restrictedIntentRoutedOrNamedWrongly_fails() throws {
        let p = try acmeCopy()
        try edit(p, "intake/intents.json") { o in self.item(&o, "intents", "payment_request") { $0["decision"] = "route"; $0["recipe"] = "document-to-record" } }
        try edit(p, "intake/restrictions.yaml") { o in self.item(&o, "restrictions", "never-move-money") { $0["intents"] = ["payment_request", "wire_money"] } }
        let ps = errors("X2", p)
        XCTAssertTrue(messages(ps).contains("intent payment_request is restricted (it is marked restricted; restriction never-move-money names it; its use case restricted_finance is restricted; the controls class restricted_finance as restricted) but its decision is route"), messages(ps))
        XCTAssertTrue(messages(ps).contains("names the recipe document-to-record"))
        XCTAssertTrue(messages(ps).contains("restriction never-move-money names wire_money, which is not an intent"))
        // Both safe fixes, applied, put the intent back with a person.
        for prob in ps where prob.message.contains("payment_request is restricted") { try ProjectFixes.apply(try XCTUnwrap(prob.fixes.first { $0.safe }), project: p) }
        XCTAssertFalse(messages(errors("X2", p)).contains("payment_request is restricted"))
    }

    // MARK: X3 (and C11 agrees)

    func test_X3_everyModelPinnedInThePackage_passes() throws {
        XCTAssertEqual(acme.problems.filter { $0.check == "X3" }, [])
        let ctx = CheckContext.load(project: Self.reference)
        XCTAssertEqual(ctx.packageModelPins?["claude-haiku-4-5"], "20251001")
        XCTAssertEqual(C11EveryModelIsPinned().run(try CanvasFixtures.docket(), ctx), [], "C11 agrees: the package pins the bare id")
    }

    func test_X3_unpinnedModel_fails_withPinCurrent_andC11Agrees() throws {
        let p = try acmeCopy()
        try edit(p, "package/manifest.yaml") { o in var m = o["models"] as! [String: Any]; m["claude-haiku-4-5"] = nil; o["models"] = m }
        let ps = errors("X3", p)
        XCTAssertEqual(ps.count, 1, messages(ps))
        XCTAssertEqual(ps[0].message, "claude-haiku-4-5 is named but the package does not pin it")
        XCTAssertTrue(ps[0].at.contains(.file("recipes/docket-change-to-action.yaml", key: "roles.interpreter.model")))
        XCTAssertTrue(ps[0].at.contains(.file("agents/warrant-writer.yaml", key: "model")))
        let pin = try XCTUnwrap(ps[0].fixes.first)
        XCTAssertEqual(pin.title, "Pin current (claude-haiku-4-5@20251001)")
        XCTAssertTrue(pin.safe)
        // C11 on the canvas says the same about the same model.
        let c11 = C11EveryModelIsPinned().run(try ProjectCheck.graph(p, "recipes/docket-change-to-action.yaml"), CheckContext.load(project: p))
        XCTAssertEqual(c11.flatMap(\.blocks), ["interpreter"])
        // Pin current fixes both.
        try ProjectFixes.apply(pin, project: p)
        XCTAssertEqual(errors("X3", p), [])
        XCTAssertEqual(C11EveryModelIsPinned().run(try ProjectCheck.graph(p, "recipes/docket-change-to-action.yaml"), CheckContext.load(project: p)), [])
    }

    func test_X3_noPinsAtAllOrAWrongVersion_fails() throws {
        let p = try acmeCopy()
        try edit(p, "package/manifest.yaml") { $0["models"] = nil }
        let none = errors("X3", p)
        XCTAssertTrue(none.first?.message.hasPrefix("the package pins no models") ?? false, messages(none))
        let all = try XCTUnwrap(none.first?.fixes.first)
        XCTAssertTrue(all.safe)
        try ProjectFixes.apply(all, project: p)
        XCTAssertEqual(errors("X3", p), [], "pinning current pins all six")

        try edit(p, "package/manifest.yaml") { o in var m = o["models"] as! [String: Any]; m["claude-sonnet-4-5"] = "19990101"; o["models"] = m }
        XCTAssertTrue(messages(errors("X3", p)).contains("the package pins claude-sonnet-4-5@19990101, which models.yaml does not list (20250929)"))
        // A recipe naming another version than the package ships.
        try edit(p, "package/manifest.yaml") { o in var m = o["models"] as! [String: Any]; m["claude-sonnet-4-5"] = "20250929"; o["models"] = m }
        try edit(p, "recipes/document-to-record.yaml") { o in
            var roles = o["roles"] as! [String: Any]; var r = roles["strong_reader"] as! [String: Any]; r["model"] = "claude-sonnet-4-5@20240101"; roles["strong_reader"] = r; o["roles"] = roles
        }
        XCTAssertTrue(messages(errors("X3", p)).contains("claude-sonnet-4-5@20240101 is named, but the package ships claude-sonnet-4-5@20250929"))
    }

    // MARK: X4

    func test_X4_agentTypeMatchesItsWire_passes() {
        XCTAssertEqual(acme.problems.filter { $0.check == "X4" }, [])
    }

    func test_X4_interpreterInTheMatcherSlot_fails() throws {
        let p = try acmeCopy()
        try edit(p, "recipes/docket-change-to-action.yaml") { o in
            var roles = o["roles"] as! [String: Any]; var m = roles["matcher"] as! [String: Any]; m["agent"] = "warrant-writer"; roles["matcher"] = m; o["roles"] = roles
        }
        let ps = errors("X4", p)
        XCTAssertEqual(ps.count, 1, messages(ps))
        XCTAssertEqual(ps[0].blocks, ["matcher"])
        XCTAssertTrue(ps[0].message.hasPrefix("docket-change-to-action: matcher is played by warrant-writer, an Interpreter that does not fit its wire: "), ps[0].message)
        XCTAssertTrue(ps[0].message.contains("takes citations, the stage brings candidates (pairs)"), ps[0].message)
        XCTAssertTrue(ps[0].message.contains("it has no input candidates"), ps[0].message)
        XCTAssertEqual(ps[0].fixes.first?.title, "Swap agent (matcher)", "the matcher is the one agent that fits")
    }

    // MARK: X5

    func test_X5_mockedRolesHaveRecordings_passes_declaredGapsAreNotHoles() throws {
        XCTAssertEqual(acme.problems.filter { $0.check == "X5" && $0.severity == .error }, [])
        XCTAssertTrue(acme.coverage.contains("warrant-writer: 2 of 2 dockets the scenarios send are recorded (7 recordings)"), "\(acme.coverage)")
        // LAB-2580's done-when: with llm_refinement on, the intent refiner (no recordings, declared) is a declared gap.
        let p = try acmeCopy()
        try edit(p, "intake/controls.defaults.yaml") { $0["llm_refinement"] = true }
        let r = run(p)
        XCTAssertEqual(r.problems.filter { $0.check == "X5" && $0.severity == .error }, [], r.text)
        XCTAssertTrue(r.coverage.contains { $0.hasPrefix("intent-refiner: declared, no recordings (the lab ran with this model off") }, "\(r.coverage)")
    }

    func test_X5_undeclaredEmptyRecordingsOrAMissingSample_fails() throws {
        let p = try acmeCopy()
        try edit(p, "intake/controls.defaults.yaml") { $0["llm_refinement"] = true }
        try edit(p, "agents/intent-refiner.yaml") { o in var e = o["emulator"] as! [String: Any]; e["no_recordings"] = nil; o["emulator"] = e }
        let rows = try String(contentsOfFile: p + "/data/recordings/warrant-writer.jsonl", encoding: .utf8).split(separator: "\n").filter { !$0.contains("CPUC-GO174") }
        try write(p, "data/recordings/warrant-writer.jsonl", rows.joined(separator: "\n") + "\n")
        let ps = errors("X5", p)
        XCTAssertTrue(messages(ps).contains("intent-refiner has no recordings (data/recordings/intent-refiner.jsonl is empty), and \(AcmeFacts.total) scenario(s) reach it"), messages(ps))
        // Trials T6d: the two GO 174 fault stories send the same docket; Trials T3g: two r02 variants too.
        XCTAssertTrue(messages(ps).contains("warrant-writer has no recording for docket CPUC-GO174-DOCUMENT__2021-07-28-174__2024-09-11-174, which r02-docket-poisoned, r02-go174-webhook-rule-change, unrecorded-matcher-pairs, variant-r02-vp-asset-escalates-to-deputy, writes-r02-corrected-no-tracker-task send(s)"), messages(ps))
        XCTAssertTrue(ps.allSatisfy { $0.fixes.map(\.title).contains("Record from a slot") })
    }

    func test_X5_aFaultOrAnExpectedMissIsDeclaredByTheScenario_andRequestKeyedRecordingsWarn() throws {
        // r01-matcher-times-out faults the matcher: even with the matcher's recordings gone, that scenario is not a hole.
        let p = try acmeCopy()
        try write(p, "data/recordings/matcher.jsonl", "")
        let ps = errors("X5", p)
        XCTAssertTrue(messages(ps).contains("matcher has no recordings"), messages(ps))
        XCTAssertFalse(messages(ps).contains("r01-matcher-times-out"), "the faulted scenario declares its own miss")
        // A scenario with its own request (not a sample): docket-keyed recordings (LAB-2646) give no warning.
        try write(p, "trials/scenarios/inline-docket.yaml", """
        id: inline-docket
        request: {channel: rest, text: "Compare GO 166 2021 and 2022", attachments: [{kind: docket_pair, ref: CPUC-GO166-DOCUMENT__2021-07-28-166__2022-04-27-166}]}
        expect:
          outcome: {decision: route, recipe: docket-change-to-action}
        """)
        XCTAssertEqual(problems("X5", p).filter { $0.severity == .warning }.count, 0)
        // Recordings keyed only by request id still warn, and name that scenario.
        try requestKeyedWarrants(p)
        let w = problems("X5", p).filter { $0.severity == .warning }
        XCTAssertEqual(w.count, 1)
        XCTAssertTrue(w[0].message.contains("LAB-2646") && w[0].message.contains("scenarios with their own request: inline-docket"), w[0].message)
    }

    // MARK: X6

    func test_X6_everyExamHasABar_passes() {
        XCTAssertEqual(acme.problems.filter { $0.check == "X6" }, [])
    }

    func test_X6_missingExamOrNoBar_fails() throws {
        let p = try acmeCopy()
        try edit(p, "package/manifest.yaml") { o in
            var e = o["evals"] as! [String: Any]; e["warrants"] = ["warrant_f1": 0.9]; e["documents"] = [String: Any](); e["dockets"] = ["docket_recall": 0.8]; o["evals"] = e
        }
        let ps = errors("X6", p)
        XCTAssertTrue(messages(ps).contains("the package names the exam warrants, which has no golden set in evals/sets/ (sets: dockets, documents, intents)"), messages(ps))
        XCTAssertTrue(messages(ps).contains("the package's exam documents has no bar"))
        XCTAssertTrue(messages(ps).contains("the package's bar docket_recall for dockets is not one of the set's bars (docket_f1)"))
        let add = try XCTUnwrap(ps.first { $0.message.contains("documents has no bar") }?.fixes.first)
        XCTAssertTrue(add.safe)
        try ProjectFixes.apply(add, project: p)
        XCTAssertFalse(messages(errors("X6", p)).contains("documents has no bar"))
    }

    // MARK: X7

    func test_X7_dataClassesFlow_passes() {
        XCTAssertEqual(acme.problems.filter { $0.check == "X7" }, [])
    }

    func test_X7_confidentialDataMeetsAPublicOnlyAgentOrModel_fails() throws {
        let p = try acmeCopy()
        try edit(p, "agents/citation-prover.yaml") { o in var perm = o["permissions"] as! [String: Any]; perm["data_classes"] = ["public"]; o["permissions"] = perm }
        var ps = errors("X7", p)
        XCTAssertEqual(ps.count, 1, messages(ps))
        XCTAssertEqual(ps[0].message, "document-to-record carries confidential data (use case document_processing); it stops at prover: agent citation-prover may see public, not confidential")
        XCTAssertEqual(ps[0].blocks, ["prover"])
        XCTAssertEqual(ps[0].wires, ["fast_reader>prover"], "the first wire where it breaks")
        // A restricted recipe on a hosted model.
        let q = try acmeCopy()
        try edit(q, "intake/controls.defaults.yaml") { o in var d = o["data_classes"] as! [String: Any]; d["regulatory_dockets"] = "restricted"; o["data_classes"] = d }
        try edit(q, "agents/warrant-writer.yaml") { o in var perm = o["permissions"] as! [String: Any]; perm["data_classes"] = ["restricted"]; o["permissions"] = perm }
        for a in ["provision-cutter", "bm25-shortlist", "matcher", "numbers-guard", "obligation-mapper", "citation-checker"] {
            try edit(q, "agents/\(a).yaml") { o in var perm = o["permissions"] as! [String: Any]; perm["data_classes"] = ["restricted"]; o["permissions"] = perm }
        }
        try edit(q, "models.yaml") { o in
            o["models"] = (o["models"] as! [[String: Any]]).map { m in var m = m; m["data_classes"] = ["restricted"]; return m }
        }
        ps = errors("X7", q).filter { $0.message.hasPrefix("docket-change-to-action") }
        XCTAssertEqual(ps.first?.message, "docket-change-to-action carries restricted data (use case regulatory_dockets); it stops at interpreter: model claude-haiku-4-5 is hosted (gateway), and restricted data never leaves", messages(ps))
        XCTAssertTrue(ps.first?.fixes.first?.title.hasPrefix("Swap to an open-weight model (") ?? false)
    }

    // MARK: X8

    func test_X8_everyGateAnswerHasAPathAndAPerson_passes() {
        XCTAssertEqual(acme.problems.filter { $0.check == "X8" }, [])
    }

    func test_X8_answerWithoutAPathOrNobodyInTheCast_fails() throws {
        let p = try acmeCopy()
        try edit(p, "recipes/obligation-lookup.yaml") { o in
            o["gates"] = (o["gates"] as! [[String: Any]]).map { g in var g = g; g["on_reject"] = nil; g["on_correct"] = "nowhere"; return g }
        }
        try write(p, "trials/cast.yaml", "people:\n  - {who: rev-acme-cro, default: approve}\n")
        let ps = errors("X8", p)
        XCTAssertTrue(messages(ps).contains("obligation-lookup: gate review's answer reject has no path (no on_reject, no wire)"), messages(ps))
        XCTAssertTrue(messages(ps).contains("obligation-lookup: gate review's answer correct goes to nowhere, which is not a block, finish or end"))
        XCTAssertTrue(messages(ps).contains("nobody in the cast can answer gate review (it asks the owning reviewer:"), messages(ps))
        XCTAssertTrue(ps.contains { $0.fixes.first?.title == "Add a transition for reject" })
    }

    // MARK: X9

    func test_X9_everyFileMatchesItsSchema_passes() throws {
        XCTAssertEqual(acme.problems.filter { $0.check == "X9" }, [])
        let store = try XCTUnwrap(SchemaStore.shared)
        // Every exchanged file of the reference is described by a schema except the lab's own scoring rules.
        let files = CrossPlaceFacts.exchangedFiles(Self.reference)
        XCTAssertEqual(files.filter { store.schema(for: $0) == nil }, ["intake/rules.json"])
        for (rel, name) in [("recipes/document-to-record.yaml", "recipe"), ("agents/matcher.yaml", "agent"), ("intake/intents.json", "intents"),
                            ("team.yaml", "team"), ("trials/cast.yaml", "cast"), ("trials/scenarios/r01-go166-rule-change.yaml", "scenario"),
                            ("models.yaml", "models"), ("package/manifest.yaml", "manifest"), ("recipes/x.layout.json", "layout"),
                            ("recipes/x.notes.json", "notes"), ("trials/suites.yaml", "suite"), ("evals/items/dockets.jsonl", "eval-item")] {
            XCTAssertEqual(store.schema(for: rel)?.name, name, rel)
        }
    }

    func test_X9_malformedIntentsJSON_fails_namingTheFileAndThePath() throws {
        let p = try acmeCopy()
        try edit(p, "intake/intents.json") { o in
            var list = o["intents"] as! [[String: Any]]
            list[2]["decision"] = "maybe"; list[4]["id"] = nil; list[0]["keywords"] = "not a list"
            o["intents"] = list; o["threshold"] = 1.5
        }
        let ps = errors("X9", p)
        let m = messages(ps)
        XCTAssertTrue(m.contains("intake/intents.json: intents[2].decision: must be one of route, person, refuse, found maybe (schema intents)"), m)
        XCTAssertTrue(m.contains("intake/intents.json: intents[4]: id is required"), m)
        XCTAssertTrue(m.contains("intake/intents.json: intents[0].keywords: must be array, found string"), m)
        XCTAssertTrue(m.contains("intake/intents.json: threshold: must be at most 1, found 1.5"), m)
        XCTAssertTrue(ps.contains { $0.at == [.file("intake/intents.json", key: "intents[2].decision")] })
        // Not JSON at all.
        try write(p, "intake/intents.json", "{\"intents\": [ {\"id\": \"x\", }")
        let bad = errors("X9", p)
        XCTAssertEqual(bad.count, 1, messages(bad))
        XCTAssertTrue(bad[0].message.hasPrefix("intake/intents.json does not read: not JSON"), bad[0].message)
        XCTAssertEqual(bad[0].at, [.file("intake/intents.json", key: nil)])
    }

    func test_X9_sidecarsSuiteAndScenarioFiles_validate_andBadOnesFail() throws {
        let p = try acmeCopy()
        // The canvas writes a layout and a notes sidecar: both validate.
        let url = URL(fileURLWithPath: p + "/recipes/docket-change-to-action.yaml")
        let g = try ProjectCheck.graph(p, "recipes/docket-change-to-action.yaml")
        try CanvasSidecars.writeLayout(g, TidyLayout().layout(g, existing: GraphLayout(), scope: .all), definition: url)
        try CanvasSidecars.writeNotes(["matcher": "trained in Train"], definition: url)
        try write(p, "trials/suites.yaml", """
        budget:
          mock:  {seconds: 30}
          mixed: {usd: 0.50, seconds: 300}
          real:  {usd: 3.00, seconds: 900}
        real: {runs: 3, outcome: all, path: majority}
        on_save: impacted
        ship: {mode: real, must_pass: all}
        smoke: [r11-out-of-scope, r10-payment-refused, r03-obligation-lookup]
        """)
        XCTAssertEqual(problems("X9", p), [], messages(problems("X9", p)))
        XCTAssertEqual(problems("X10", p), [], "the smoke list names scenarios that exist")
        // Broken ones.
        try write(p, "recipes/docket-change-to-action.notes.json", "{\"matcher\": 3}\n")
        try write(p, "trials/suites.yaml", "on_save: sometimes\nreal: {runs: 0}\nsmoke: [r99-nothing]\n")
        let m = messages(errors("X9", p))
        XCTAssertTrue(m.contains("recipes/docket-change-to-action.notes.json: matcher: must be string, found integer (schema notes)"), m)
        XCTAssertTrue(m.contains("trials/suites.yaml: on_save: must be one of impacted, all, off, found sometimes (schema suite)"), m)
        XCTAssertTrue(m.contains("trials/suites.yaml: real.runs: must be at least 1, found 0"), m)
        XCTAssertTrue(messages(errors("X10", p)).contains("the suite's smoke list names r99-nothing, which is not a scenario"))
    }

    func testEverySchemaUsesOnlyWhatTheValidatorChecks() throws {
        let store = try XCTUnwrap(SchemaStore.shared)
        XCTAssertGreaterThanOrEqual(store.entries.count, 23)
        for e in store.entries {
            XCTAssertEqual(e.validator.unsupportedKeywords(), [], e.name)
            XCTAssertFalse(e.files.isEmpty, "\(e.name) says which files it describes")
        }
        // The names the design lists (§ 22.7.4) plus the ones the issue asks for.
        for n in ["use_cases", "intents", "restrictions", "controls", "input_gate", "recipe", "agent", "models", "eval-set", "eval-item",
                  "manifest", "scenario", "suite", "cast", "team", "layout", "notes"] { XCTAssertNotNil(store.entry(n), n) }
    }

    func testTheValidatorSubset() {
        let s = SchemaValidator(.object([
            "$defs": .object(["n": .object(["type": .string("integer"), "minimum": .number(1)])]),
            "type": .string("object"), "required": .array([.string("a")]), "additionalProperties": .bool(false),
            "properties": .object([
                "a": .object(["type": .array([.string("string"), .string("null")]), "minLength": .number(1)]),
                "b": .object(["type": .string("array"), "minItems": .number(1), "items": .object(["$ref": .string("#/$defs/n")])]),
                "c": .object(["const": .string("x")]),
                "d": .object(["anyOf": .array([.object(["type": .string("boolean")]), .object(["type": .string("number")])])]),
            ]),
        ]))
        XCTAssertEqual(s.validate(.object(["a": .string("ok"), "b": .array([.number(2)]), "c": .string("x"), "d": .bool(true)])), [])
        XCTAssertEqual(s.validate(.object(["a": .null])), [])
        let bad = s.validate(.object(["a": .string(""), "b": .array([.number(0.5)]), "c": .string("y"), "d": .string("no"), "e": .number(1)]))
        XCTAssertEqual(bad.map(\.description), [
            "a: must not be empty", "b[0]: must be integer, found number", "c: must be x", "d: must be boolean or number, found string",
            "e: is not a key this file has"])
        XCTAssertEqual(s.validate(.array([])).map(\.description), ["(top): must be object, found array"])
        XCTAssertEqual(s.validate(.object([:])).map(\.description), ["(top): a is required"])
        XCTAssertTrue(SchemaStore.glob("scenarios/*.yaml", "scenarios/r01.yaml"))
        XCTAssertTrue(SchemaStore.glob("trials/scenarios/*.yaml", "trials/scenarios/r01.yaml"))
        XCTAssertFalse(SchemaStore.glob("scenarios/*.yaml", "scenarios/.baseline/r01.yaml"))
        XCTAssertTrue(SchemaStore.glob("recipes/*.layout.json", "recipes/a.b.layout.json"))
        XCTAssertFalse(SchemaStore.glob("recipes/*.yaml", "recipes/a.layout.json"))
    }

    // MARK: X10

    func test_X10_scenariosNameThingsThatExist_passes() {
        XCTAssertEqual(acme.problems.filter { $0.check == "X10" }, [])
    }

    func test_X10_scenarioNamingThingsThatDoNotExist_fails() throws {
        let p = try acmeCopy()
        try write(p, "trials/scenarios/r13-made-up.yaml", """
        id: r13-made-up
        traces: {use_case: weather, intents: [forecast]}
        request: {sample: r99}
        people:
          - {who: rev-acme-nobody, at: approval, answer: approve}
        faults:
          - {at: flux_capacitor, kind: timeout, after_s: 1}
        expect:
          outcome: {decision: route, recipe: docket-change-to-action, intents_present: [reg_change_assess, forecast], review: {queue: helpdesk, reviewer: rev-acme-ghost}}
          path:
            passes: [cutter, teleporter]
            avoids: [committer, wormhole]
            wires:
              - {from: guard, to: oracle}
              - {id: review.on_vanish}
            steps: {sorcerer: {result: ok}}
        """)
        try write(p, "trials/cast.yaml", "people:\n  - {who: rev-acme-gc-reg, default: approve}\n  - {who: rev-acme-phantom, default: approve}\n")
        let m = messages(errors("X10", p))
        for want in ["r13-made-up: the sample r99 is not in data/requests/", "r13-made-up: the use case weather does not exist",
                     "r13-made-up: the intent forecast does not exist", "r13-made-up: the queue helpdesk is nobody's",
                     "r13-made-up: the reviewer rev-acme-ghost is not on the team", "r13-made-up: rev-acme-nobody is not on the team",
                     "r13-made-up: approval is not a gate of docket-change-to-action",
                     "r13-made-up: passes teleporter, which is not a block of docket-change-to-action or an intake step",
                     "r13-made-up: avoids wormhole", "r13-made-up: a wire to oracle", "r13-made-up: the wire review.on_vanish does not exist",
                     "r13-made-up: a step sorcerer", "r13-made-up: a fault at flux_capacitor", "the cast names rev-acme-phantom, who is not on the team"] {
            XCTAssertTrue(m.contains(want), "missing: \(want)\n\(m)")
        }
        XCTAssertFalse(m.contains("avoids committer"), "a write kind may be avoided although the recipe has none")
        XCTAssertFalse(m.contains("passes cutter"))
        // A scenario file that does not load is X10's too.
        try write(p, "trials/scenarios/r14-broken.yaml", "id: r14-broken\nexpect: [1, 2]\n")
        XCTAssertTrue(messages(errors("X10", p)).contains("does not load"))
    }

    // MARK: Wiring: CLI, loader, oneroof-check, budget

    func testRoofScenariosCheckRunsTheTenAndExitsByErrors() throws {
        var out: [String] = [], err: [String] = []
        let cli = TrialsCLI(cwd: tmp, out: { out.append($0) }, err: { err.append($0) })
        XCTAssertEqual(cli.run(["check", "--project", Self.reference, "--json", "x.json"]), 0, err.joined())
        XCTAssertTrue(out.joined().contains("acme-2015: cross-place checks X1–X12: clean, 0 warning(s)"), out.joined())
        let j = try JSONValue(data: Data(contentsOf: URL(fileURLWithPath: tmp + "/x.json")))
        XCTAssertEqual(j["ok"], .bool(true))
        XCTAssertEqual(j["checks"]?.array.count, 12)

        let p = try acmeCopy()
        try edit(p, "recipes/docket-change-to-action.yaml") { o in
            var roles = o["roles"] as! [String: Any]; var m = roles["matcher"] as! [String: Any]; m["agent"] = "warrant-writer"; roles["matcher"] = m; o["roles"] = roles
        }
        out = []
        XCTAssertEqual(cli.run(["check", "--project", p]), 1)
        XCTAssertTrue(out.joined().contains("✗ X4 docket-change-to-action: matcher is played by warrant-writer"), out.joined())
        XCTAssertEqual(cli.run(["check", "--project", tmp + "/nowhere"]), 2)
        XCTAssertEqual(cli.run(["check", "--bogus"]), 2)
    }

    func testTheLoaderAndOneroofCheckShowTheCrossPlaceSection() throws {
        // Acme has no cross-place warning since LAB-2646; a copy with request-keyed warrants shows the section's warning.
        XCTAssertTrue(ProjectCheck.run(project: Self.reference).crossPlace.isEmpty)
        let warned = try acmeCopy()
        try requestKeyedWarrants(warned)
        let places = SystemProjectChecks.checkAll(warned)
        let cross = try XCTUnwrap(places.first { $0.place == "Cross-place" })
        XCTAssertTrue(cross.findings.allSatisfy(\.ok), "\(cross.findings)")
        XCTAssertTrue(cross.findings.contains { $0.message.hasPrefix("X5 warning: warrant-writer") })
        XCTAssertFalse(try XCTUnwrap(places.first { $0.place == "Checks" }).findings.contains { $0.message.hasPrefix("X") }, "no duplicates in Checks")

        let r = ProjectCheck.run(project: warned)
        XCTAssertTrue(r.ok)
        XCTAssertEqual(r.crossPlace.map(\.check), ["X5"])
        XCTAssertTrue(r.text.contains("  cross-place (X1–X12): 0 problem(s), 1 warning(s)"), r.text)
        XCTAssertEqual(r.json["cross_place_checks"]?.array.count, 12)
        XCTAssertEqual(r.json["cross_place"]?.array.count, 1)

        let p = try acmeCopy()
        try edit(p, "intake/intents.json") { o in self.item(&o, "intents", "payment_request") { $0["decision"] = "route" } }
        XCTAssertFalse(ProjectCheck.run(project: p).ok, "an X error fails oneroof-check")
        // V2 F5 (LAB-2618): C3 now also reads intents.json, so without the cross-place section the same edit is C3's error
        // (a lock wired to route), and no X problem is reported.
        let noX = ProjectCheck.run(project: p, crossPlace: false)
        XCTAssertTrue(noX.crossPlace.isEmpty)
        XCTAssertEqual(Set(noX.all.filter { $0.severity == .error }.map(\.check)), ["C3"])
    }

    /// Trials T3g (LAB-2716): the `readdir` listing finds exactly the files the FileManager listing found (hidden files,
    /// folders and other extensions left out; a link followed).
    func testTheExchangedFilesAreTheFileManagersListing() throws {
        let p = try acmeCopy()
        try FileManager.default.createDirectory(atPath: p + "/agents/folder.yaml", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: p + "/agents/linked.yaml", withDestinationPath: p + "/agents/matcher.yaml")
        try "x".write(toFile: p + "/agents/.hidden.yaml", atomically: true, encoding: .utf8)
        let fm = FileManager.default
        var want: [String] = []
        for dir in [""] + CrossPlaceFacts.exchangedFolders {
            let full = dir.isEmpty ? p : p + "/" + dir
            for n in (try? fm.contentsOfDirectory(atPath: full)) ?? [] where !n.hasPrefix(".") && ["json", "jsonl", "yaml", "yml"].contains((n as NSString).pathExtension.lowercased()) {
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: full + "/" + n, isDirectory: &isDir), !isDir.boolValue { want.append(dir.isEmpty ? n : dir + "/" + n) }
            }
        }
        let got = CrossPlaceFacts.exchangedFiles(p)
        XCTAssertEqual(got, want.sorted())
        XCTAssertTrue(got.contains("agents/linked.yaml")); XCTAssertFalse(got.contains("agents/folder.yaml")); XCTAssertFalse(got.contains("agents/.hidden.yaml"))
        XCTAssertTrue(got.contains("trials/scenarios/variant-r01-gc-rejects.yaml"))
    }

    func testCrossPlaceChecksRunUnder50msOnAcme() throws {
        _ = CrossPlaceChecks.run(project: Self.reference)  // warm: the schemas load once per process
        var times: [Double] = []
        for _ in 0..<9 { times.append(CrossPlaceChecks.run(project: Self.reference).millis) }
        let median = times.sorted()[times.count / 2]
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/test-artifacts/scenarios")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? "roof trials check on Acme 2015 (in process, X1–X10 incl. loading): median \(String(format: "%.1f", median)) ms; runs \(times.map { String(format: "%.1f", $0) }.joined(separator: ", "))\n"
            .write(to: dir.appendingPathComponent("cross-place-perf.txt"), atomically: true, encoding: .utf8)
        PerfBudget.check(median, le: 50, "cross-place checks X1–X12 on Acme, median of 9 (ms) over \(times.map { Int($0) })")   // LAB-2768
    }
}
