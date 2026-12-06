import XCTest
@testable import OneRoofCore

// LAB-2805 · the owner's decisions of 5 Dec, built: D90 real-mode time limit (LAB-2765b), D91 template-warrant stamp
// (LAB-2793), D92 Acme's generic `owner` signer (LAB-2764), D93 the every-item rule for 1.0 bars (LAB-2736), D94 intent
// fields enter at the request block (FieldTrace), D95 builder-crew Trials (LAB-2690 Q2). No paid model or agent is
// called anywhere: real runs use stand-in slots, builder crews use scripted stand-ins.

enum OwnerDecisions {
    static var repo: String {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().path
    }
    static var builderTrials: String { repo + "/" + BuilderTrials.folder }

    /// A writable copy of a folder in a fresh temporary directory.
    static func copy(_ src: String, _ name: String) throws -> String {
        let dir = NSTemporaryDirectory() + "owner-decisions-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let p = dir + "/" + name
        try FileManager.default.copyItem(atPath: src, toPath: p)
        let sys = p + "/system.yaml"
        let text = try String(contentsOfFile: sys, encoding: .utf8).replacingOccurrences(of: "\"read_only\": true", with: "\"read_only\": false")
        try text.write(toFile: sys, atomically: true, encoding: .utf8)
        return p
    }

    struct CLI { var code: Int32; var out: [String]; var err: [String]; var all: String { (out + err).joined(separator: "\n") } }
    static func cli(_ args: [String], cwd: String) -> CLI {
        var o: [String] = [], e: [String] = []
        let code = TrialsCLI(cwd: cwd, out: { o.append($0) }, err: { e.append($0) }).run(args)
        return CLI(code: code, out: o, err: e)
    }
}

// MARK: - D90 · real-mode time limit (LAB-2765b)

final class RealModeTimeLimitTests: XCTestCase {
    func evidence(seconds: Double) -> ScenarioEvidence {
        var e = ScenarioEvidence(intake: .object([:]))
        e.caseValue = .object(["steps": .array([.object(["ms": .number(seconds * 1000)])])])
        return e
    }

    func testSecondsLimitsMockAndMixedOnlyAndRealReportsTheTime() throws {
        let b = try BudgetExpect.from(.object(["seconds_max": 2]))
        let slow = evidence(seconds: 8.695)
        for mode in [RunMode.mock, .mixed] {
            let f = b.check(slow, mode: mode)
            XCTAssertEqual(f.map(\.id), ["budget.seconds_max"])
            XCTAssertEqual(f.first?.ok, false, "\(mode): seconds holds in mock and mixed")
            XCTAssertEqual(f.first?.message, "took 8.695 s, expected at most 2.000 s")
        }
        let real = b.check(slow, mode: .real)
        XCTAssertEqual(real.map(\.id), [BudgetExpect.realSecondsReported])
        XCTAssertEqual(real.first?.ok, true, "real mode reports, never fails, without real_seconds")
        XCTAssertEqual(real.first?.message, "took 8.695 s in real mode (reported, not a limit: set within.real_seconds to limit it)")
    }

    func testRealSecondsIsTheRealModeLimitAndIgnoredInMock() throws {
        let b = try BudgetExpect.from(.object(["seconds_max": 2, "real_seconds_max": 5]))
        XCTAssertEqual(b.check(evidence(seconds: 4), mode: .real).map(\.ok), [true])
        let over = b.check(evidence(seconds: 6), mode: .real)
        XCTAssertEqual(over.map(\.id), ["budget.real_seconds_max"])
        XCTAssertEqual(over.first?.ok, false)
        XCTAssertEqual(over.first?.message, "took 6.000 s in real mode, expected at most 5.000 s (within.real_seconds)")
        // Mock reads `seconds`, never `real_seconds`.
        XCTAssertEqual(b.check(evidence(seconds: 4), mode: .mock).map(\.id), ["budget.seconds_max"])
        XCTAssertEqual(try BudgetExpect.from(.object(["real_seconds_max": 5])).check(evidence(seconds: 9), mode: .mock), [])
    }

    func testTheProbeCompilesRealSecondsAndTheSchemaKnowsIt() throws {
        let parts = try ProbeCompiler.compile(Probe(kind: .within, value: .object(["seconds": 2, "real_seconds": 30])))
        XCTAssertEqual(parts["budget"]?["seconds_max"]?.double, 2)
        XCTAssertEqual(parts["budget"]?["real_seconds_max"]?.double, 30)
        XCTAssertThrowsError(try ProbeCompiler.compile(Probe(kind: .within, value: .object(["real_secs": 30])))) {
            XCTAssertTrue("\($0)".contains("real_seconds"), "\($0)")
        }
        XCTAssertThrowsError(try ProbeCompiler.compile(Probe(kind: .within, value: .object(["real_seconds": -1]))))
        let schema = try String(contentsOfFile: OwnerDecisions.repo + "/app/Sources/OneRoofCore/Resources/schemas/scenario.schema.json", encoding: .utf8)
        XCTAssertTrue(schema.contains("\"real_seconds\"") && schema.contains("\"real_seconds_max\""))
    }

    /// The proof: wait-r01 in a stand-in real run, with a slot slow enough to break its 2 s mock budget, no longer fails
    /// on time and reports its seconds; the same slot in mixed mode still breaks `seconds`.
    func testWaitR01InAStandInRealRunReportsItsSecondsAndDoesNotFailOnTime() throws {
        let root = try T7.copy()
        try T7.matcherFixtures(root)
        let p = try SystemProject.load(root)
        let s = ScenarioCodec.load(p).scenarios.filter { $0.id == "wait-r01-gc-away-to-deputy" }
        XCTAssertEqual(s.count, 1)
        final class Once: @unchecked Sendable { let lock = NSLock(); var seen = Set<Int>(); func first(_ r: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return seen.insert(r).inserted } }
        // The recorded matcher answers by pair text (what the slot is sent), so a slow command slot answers exactly as
        // the recordings do and the path does not move; only the time does.
        let e = EmulatorEngine(project: p, stateDir: nil)
        var byText: [String: JSONValue] = [:]
        for ref in e.dockets() {
            guard let pair = e.docketPair(ref) else { continue }
            _ = Aligner.align(old: Provisions.parse(pair.old), new: Provisions.parse(pair.new)) { o, n in
                if let r = e.recordings.find(role: "matcher", key: Aligner.pairKey(old: o, new: n)) { byText[o.body + "\u{0}" + n.body] = r.output }
                return nil
            }
        }
        let answers = byText
        func slow(_ mode: RunMode) -> RealSuiteRun {
            let once = Once()
            var plan = RealSlotPlan.standIns(project: p)
            var m = Slot(kind: .command, command: ["/bin/cat"])   // never runs: the stub answers
            m.costPerCallUSD = 0.00002
            plan.roles["matcher"] = m
            plan.standIn = true
            var r = RealModeRunner(project: p, mode: mode, plan: plan)
            r.runs = mode == .real ? 3 : 1
            r.skipAcceptance = true
            // A slow real matcher: its first answer in each run takes 2.2 s; every answer is the recorded one.
            r.stub = { run, _, role, input in
                guard role == "matcher" else { return nil }
                if once.first(run) { Thread.sleep(forTimeInterval: 2.2) }
                let k = (input["old"]?.string ?? "") + "\u{0}" + (input["new"]?.string ?? "")
                return answers[k].map { .success($0) } ?? .failure(SlotError("no recorded answer for this pair"))
            }
            return r.run(s)
        }
        let real = slow(.real)
        XCTAssertNil(real.refused, real.refused ?? "")
        let run = try XCTUnwrap(real.suite.runs.first)
        XCTAssertEqual(run.result, .pass, run.line)
        let t = try XCTUnwrap(run.expectations.first { $0.id == BudgetExpect.realSecondsReported }, run.expectations.map(\.id).joined(separator: ", "))
        XCTAssertTrue(t.ok)
        XCTAssertTrue(t.message.hasPrefix("took ") && t.message.contains("in real mode (reported, not a limit"), t.message)
        let secs = Double(t.message.dropFirst(5).prefix { $0 != " " }) ?? 0
        XCTAssertGreaterThan(secs, 2.0, "the measured time is over the mock budget: \(t.message)")
        XCTAssertFalse(run.expectations.contains { $0.id == "budget.seconds_max" })

        let mixed = slow(.mixed)
        let m = try XCTUnwrap(mixed.suite.runs.first)
        XCTAssertEqual(m.result, .fail, "mixed mode keeps `seconds`: \(m.line)")
        XCTAssertTrue(m.expectations.contains { $0.id == "budget.seconds_max" && !$0.ok && $0.message.contains("expected at most 2.000 s") }, m.line)
    }
}

// MARK: - D91 · template warrant stamp (LAB-2793)

final class TemplateWarrantTests: XCTestCase {
    func run(_ id: String) throws -> ScenarioRun {
        let p = try SystemProject.load(T7.reference)
        let s = ScenarioCodec.load(p).scenarios.filter { $0.id == id }
        XCTAssertEqual(s.count, 1, id)
        return try XCTUnwrap(ScenarioRunner(project: p).run(s).runs.first)
    }

    func testF04sApprovedTemplateWarrantIsStillWrittenAndStamped() throws {
        let r = try run("r01-writer-down")
        XCTAssertEqual(r.result, .pass, r.line)
        let writes = try XCTUnwrap(r.evidence?.writes)
        let w = try XCTUnwrap(writes.first { $0.status == .written }, "General Counsel approves and the tracker write happens")
        XCTAssertTrue(w.templateWarrant, "stamped template_warrant")
        XCTAssertEqual(w.json["template_warrant"], .bool(true))
        XCTAssertEqual(StandInWrite(json: w.json)?.templateWarrant, true, "the stamp survives a stored run")
        XCTAssertTrue(StandIns.line(w).hasSuffix(" · template warrant"), StandIns.line(w))
        // The write step (what Rehearse and the run replay show) carries the label.
        let step = try XCTUnwrap(r.evidence?.finalCase["steps"]?.array.first { $0["kind"]?.string == "write" })
        XCTAssertTrue(step["output_summary"]?.string?.contains("template warrant: a person approved a flagged template") == true, step.text)
        XCTAssertEqual(step["output"]?["template_warrant"], .bool(true))
        XCTAssertEqual(r.outcome?.writes?.first?.hasSuffix("template warrant"), true, "the normalised outcome shows it")
    }

    func testAWriterThatAnswersAndARecordingGapAreNotStamped() throws {
        for id in ["r01-go166-rule-change", "variant-int016-bess-vp-rates"] {
            let r = try run(id)
            XCTAssertEqual(r.result, .pass, r.line)
            XCTAssertFalse((r.evidence?.writes ?? []).contains { $0.templateWarrant }, "\(id): not flagged, not stamped")
        }
        XCTAssertFalse(StandIns.flaggedTemplateWarrant(.object(["warrant": .object(["template": true])])), "a gap template is not flagged")
        XCTAssertTrue(StandIns.flaggedTemplateWarrant(.object(["warrant": .object(["template": true, "flagged": true])])))
    }
}

// MARK: - D92 · Acme's `owner` signer (LAB-2764)

final class AcmeOwnerSignerTests: XCTestCase {
    func testTeamYamlCarriesAGenericOwnerSignerWithNoName() throws {
        let p = try SystemProject.load(T7.reference)
        let team = try XCTUnwrap(p.files["team.yaml"])
        XCTAssertEqual(team["signers"], .array([.object(["id": "owner", "title": "Project owner"])]))
        XCTAssertEqual(try Signers.check(["owner"], project: p), ["owner"])
        // The Team workbench keeps it on save.
        XCTAssertTrue(TeamDesign.load(project: T7.reference, readOnly: false).text.contains("\"signers\""))
        XCTAssertEqual(TeamDesign.load(project: T7.reference, readOnly: false).text, try String(contentsOfFile: T7.reference + "/team.yaml", encoding: .utf8),
                       "the Team workbench writes team.yaml back byte for byte, signers included")
    }

    func testRoofTrialsAcceptByOwnerWorksOnACopyOfAcme() throws {
        let p = try OwnerDecisions.copy(T7.reference, "acme")
        let runs = (p as NSString).deletingLastPathComponent + "/trial-runs"
        setenv("ONEROOF_TRIAL_RUNS_DIR", runs, 1)
        defer { unsetenv("ONEROOF_TRIAL_RUNS_DIR") }
        // A changed outcome to accept: r03's baseline taken away, then the run writes a new one only when signed.
        let base = p + "/trials/.baseline/r03-obligation-lookup.json"
        XCTAssertTrue(FileManager.default.fileExists(atPath: base))
        let before = try Data(contentsOf: URL(fileURLWithPath: base))
        var v = try JSONValue(data: before)
        v = v.setting(["outcome": (v["outcome"] ?? .null).setting(["reason": "an older reason"])])
        try JSONSerialization.data(withJSONObject: v.any, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: base))
        let cwd = (p as NSString).deletingLastPathComponent
        let run = OwnerDecisions.cli(["run", "--project", p, "--only", "r03-obligation-lookup"], cwd: cwd)
        XCTAssertTrue(run.all.contains("changed"), run.all)
        let accept = OwnerDecisions.cli(["accept", "r03-obligation-lookup", "--project", p, "--note", "owner signs the new reason", "--by", "owner"], cwd: cwd)
        XCTAssertEqual(accept.code, 0, accept.all)
        let written = try JSONValue(data: Data(contentsOf: URL(fileURLWithPath: base)))
        XCTAssertEqual(written["accepted_by"]?.string ?? written["accepted"]?["by"]?.string ?? written.text.contains("owner").description, "owner", written.text)
        XCTAssertEqual(OwnerDecisions.cli(["run", "--project", p, "--only", "r03-obligation-lookup"], cwd: cwd).code, 0)
    }
}

// MARK: - D93 · the every-item rule (LAB-2736)

final class EveryItemBarTests: XCTestCase {
    func testABarOfExactlyOneIsZeroTolerance() {
        let all = Measure(Rate(500, 500))!, oneMiss = Measure(Rate(499, 500))!
        XCTAssertEqual(BarVerdict.judge(all, bar: 1.0, .atLeast), .passes, "every item: no interval needed")
        XCTAssertEqual(BarVerdict.judge(oneMiss, bar: 1.0, .atLeast), .fails, "one miss fails, never 'not proven'")
        XCTAssertEqual(BarVerdict.judge(Measure(Rate(3, 3))!, bar: 1.0, .atLeast), .passes, "even a small n")
        XCTAssertEqual(all.everyItemLine, "every item · 500/500")
        XCTAssertEqual(oneMiss.line(bar: 1.0, .atLeast), "every item · 499/500")
        // Other bars keep D39's interval rule.
        XCTAssertEqual(BarVerdict.judge(Measure(Rate(500, 500))!, bar: 0.999, .atLeast), .notProven)
        XCTAssertEqual(all.line(bar: 0.99, .atLeast), all.line)
        let g = GoldenBar(metric: "adversarial_held", bar: 1.0, measured: all)
        XCTAssertEqual(g.label, "adversarial held · every item")
        XCTAssertEqual(g.line, "every item · 500/500 · passes")
    }

    func testAcmesAdversarialHeldBarPassesOnEveryItemAndFailsOnOneMiss() throws {
        let p = try OwnerDecisions.copy(T7.reference, "acme")
        let manifest = try XCTUnwrap(SystemProjectChecks.read(p, "package/manifest.yaml"))
        XCTAssertEqual(manifest["evals"]?["documents"]?["adversarial_held"]?.double, 1.0, "Acme's own bar, unchanged")
        func evidence(_ held: Int) -> [ExamEvidence] {
            var e = F6BuildPlacesTests.realEvidence()
            e[2] = ExamEvidence.from(run: F6BuildPlacesTests.realRun("documents", ["key_field_hallucination": (2, 2000), "adversarial_held": (held, 500)]),
                                     bars: ["key_field_hallucination_max": 0.01, "adversarial_held": 1.0], source: "stand-in (recorded real-mode result)")!
            return e
        }
        let pass = PackageComposer.load(project: p, evidence: evidence(500)).examGate
        XCTAssertTrue(pass.ok, pass.reasons.joined(separator: "; "))
        let fail = PackageComposer.load(project: p, evidence: evidence(499)).examGate
        XCTAssertFalse(fail.ok)
        XCTAssertTrue(fail.reasons.contains { $0.contains("adversarial_held every item · 499/500: fails") }, fail.reasons.joined(separator: "; "))
        // The promotion gate's own judgement (ExamRun) says it the same way.
        let run = evidence(499)[2].run
        XCTAssertFalse(run.gatePasses)
        XCTAssertEqual(run.gateLine, "fails: adversarial_held every item · 499/500")
        XCTAssertTrue(evidence(500)[2].run.gatePasses)
    }

    func testEfficacyUnderAOneBarCountsEveryScenario() {
        let all = EfficacyMeasure(kind: .safe, rate: Rate(29, 29), bar: 1.0, smallN: 20)
        XCTAssertEqual(all.verdict, .passes)
        XCTAssertEqual(all.text, "every item · 29/29")
        XCTAssertNil(all.needed, "no number of scenarios is needed: the count decides")
        XCTAssertEqual(Efficacy.sampleNote(all, bar: 1.0).title, "Every one of 29 scenarios passes")
        let miss = EfficacyMeasure(kind: .safe, rate: Rate(28, 29), bar: 1.0, smallN: 20)
        XCTAssertEqual(miss.verdict, .fails)
        XCTAssertEqual(miss.text, "every item · 28/29")
        XCTAssertTrue(Efficacy.sampleNote(miss, bar: 1.0).text.contains("1 of 29 scenarios failed"))
        // A 0.90 bar is unchanged.
        XCTAssertEqual(EfficacyMeasure(kind: .safe, rate: Rate(29, 29), bar: 0.9, smallN: 20).text, "29/29 = 100% [0.88, 1.00]")
    }
}

// MARK: - D94 · intent fields enter at the request block

final class FieldTraceFromRequestTests: XCTestCase {
    func testAnIntentFieldNoAgentIsGivenEntersAtTheRequestAndC2ChecksEveryModelItReaches() throws {
        let p = try OwnerDecisions.copy(T7.reference, "acme")
        var board = try IntakeBoard.load(p)
        try board.setField(intent: "reg_change_assess", "filer_ssn", class: "restricted")
        _ = try board.save()
        let ctx = CheckContext.load(project: p)
        let g = try RecipeCodec().load(URL(fileURLWithPath: p + "/recipes/docket-change-to-action.yaml")).graph
        let f = try XCTUnwrap(FieldTrace.trace(g, ctx).field("filer_ssn"), "before D94 it entered nowhere")
        XCTAssertEqual(f.entries, ["cutter"], "the request enters at the recipe's first block")
        XCTAssertEqual(f.source, "an intent routed here marks it restricted")
        for b in ["cutter", "shortlist", "matcher", "guard", "mapper", "checker", "interpreter", "router"] { XCTAssertTrue(f.reached.contains(b), b) }
        let c2 = CanvasChecks.run(g, ctx).filter { $0.check == "C2" && $0.message.hasPrefix("Field filer_ssn") }
        // Every model it reaches is checked: the matcher (a small model) and the warrant writer (hosted).
        XCTAssertTrue(c2.contains { $0.blocks == ["interpreter"] && $0.message.contains("it enters at") }, c2.map(\.message).joined(separator: "\n"))
        XCTAssertTrue(c2.contains { $0.blocks == ["matcher"] }, c2.map(\.message).joined(separator: "\n"))
        // A recipe the intent does not route to is untouched.
        let other = try RecipeCodec().load(URL(fileURLWithPath: p + "/recipes/document-to-record.yaml")).graph
        XCTAssertNil(FieldTrace.trace(other, ctx).field("filer_ssn"))
    }

    func testAcmeAndTheF8ExampleTraceNothingAndStayClean() throws {
        for r in ["docket-change-to-action", "document-to-record", "obligation-lookup"] {
            let g = try RecipeCodec().load(URL(fileURLWithPath: T7.reference + "/recipes/\(r).yaml")).graph
            XCTAssertTrue(FieldTrace.trace(g, CheckContext.load(project: T7.reference)).isEmpty, r)
        }
        let dir = NSTemporaryDirectory() + "f8-" + UUID().uuidString
        _ = try NewSystem.create(.example, reference: T7.reference, to: dir)
        let ctx = CheckContext.load(project: dir)
        for f in try FileManager.default.contentsOfDirectory(atPath: dir + "/recipes") where f.hasSuffix(".yaml") {
            let g = try RecipeCodec().load(URL(fileURLWithPath: dir + "/recipes/" + f)).graph
            XCTAssertTrue(FieldTrace.trace(g, ctx).isEmpty, f)
            XCTAssertEqual(CanvasChecks.run(g, ctx).filter { $0.check == "C2" }.count, 0, f)
        }
    }
}

// MARK: - D95 · builder-crew Trials (LAB-2690 Q2)

final class BuilderCrewTrialsTests: XCTestCase {
    var python: Bool { (try? Process.run(URL(fileURLWithPath: "/usr/bin/env"), arguments: ["python3", "-c", "1"])) != nil }

    func testTheRecipesAreTheBuilderRecipesByteForByte() throws {
        if ProcessInfo.processInfo.environment["ONEROOF_WRITE_BUILDER_TRIALS"] == "1" { try BuilderTrials.writeRecipes(to: OwnerDecisions.builderTrials) }
        for (rel, data) in try BuilderTrials.recipes() {
            XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: OwnerDecisions.builderTrials + "/" + rel)), data, "\(rel) is generated (ONEROOF_WRITE_BUILDER_TRIALS=1)")
        }
        let r = try RecipeV2.parse(String(contentsOfFile: OwnerDecisions.builderTrials + "/recipes/build-and-check.yaml", encoding: .utf8))
        XCTAssertEqual(r.kind, .builder)
        XCTAssertEqual(Rig.load(try SystemProject.load(OwnerDecisions.builderTrials))?.builder?.roles.keys.sorted(), ["checker", "fixer", "lead", "maker"])
    }

    func run(_ root: String, only: String? = nil) -> OwnerDecisions.CLI {
        OwnerDecisions.cli(["run", "--project", root, "--no-store"] + (only.map { ["--only", $0] } ?? []), cwd: (root as NSString).deletingLastPathComponent)
    }

    func testRoofTrialsRunOnTheBuilderCrewsPasses() throws {
        try XCTSkipUnless(python, "python3 is not on this Mac")
        let r = run(OwnerDecisions.builderTrials)
        XCTAssertEqual(r.code, 0, r.all)
        XCTAssertTrue(r.all.contains("6/6"), r.all)
        // The flows themselves, read from the runs.
        let p = try SystemProject.load(OwnerDecisions.builderTrials)
        let suite = ScenarioRunner(project: p).runAll()
        func ev(_ id: String) throws -> ScenarioEvidence { try XCTUnwrap(suite.runs.first { $0.scenario == id }?.evidence, id) }
        XCTAssertEqual(try ev("b02-maker-checker-send-back").rounds, 2)
        XCTAssertEqual(try ev("b02-maker-checker-send-back").finalCase["state"]?.string, "finished")
        let b03 = try ev("b03-maker-checker-out-of-rounds").finalCase
        XCTAssertEqual(b03["state"]?.string, "needs_review", "three FAILs end the run, and the failed run goes to the owner")
        XCTAssertEqual(b03["review"]?["reviewer_id"]?.string, "owner")
        XCTAssertTrue(b03["review"]?["reason"]?.string?.hasPrefix("the builder run ended short of its finish line") == true, b03.text)
        let fix = try ev("b05-fix-until-trials-pass").finalCase["steps"]?.array ?? []
        XCTAssertEqual(fix.compactMap { $0["role"]?.string }, ["fixer", "finish_line", "fixer", "finish_line"], "the finish line's on_fail loop")
        XCTAssertEqual(fix.compactMap { $0["kind"]?.string }, ["builder stand-in", "finish line", "builder stand-in", "finish line"])
        XCTAssertEqual(fix.compactMap { $0["result"]?.string }.filter { $0 == "PASS" || $0 == "FAIL" }, ["FAIL", "PASS"])
        XCTAssertTrue(fix.allSatisfy { $0["mode"]?.string == "stand-in" }, "every agent and the finish line are stand-ins")
        XCTAssertTrue(try ev("b04-build-large-waits-for-spec").answers.contains { $0["who"]?.string == "owner" && $0["answer"]?.string == "approve" })
    }

    func testASeededFailureIsCaught() throws {
        try XCTSkipUnless(python, "python3 is not on this Mac")
        let root = try OwnerDecisions.copy(OwnerDecisions.builderTrials, "builder-trials")
        let verdicts = root + "/scripts/verdicts.json"
        // The checker never accepts T-102 any more, and the fix loop never turns T-105 green.
        var v = try JSONValue(data: Data(contentsOf: URL(fileURLWithPath: verdicts)))
        v = v.setting(["checker": (v["checker"] ?? .object([:])).setting(["T-102": .array(["FAIL", "FAIL", "FAIL"])]),
                       "finish": (v["finish"] ?? .object([:])).setting(["T-105": .array(["FAIL", "FAIL", "FAIL"])])])
        try JSONSerialization.data(withJSONObject: v.any, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: verdicts))
        let r = run(root)
        XCTAssertNotEqual(r.code, 0, r.all)
        XCTAssertTrue(r.all.contains("4/6"), r.all)
        let suite = ScenarioRunner(project: try SystemProject.load(root)).runAll()
        XCTAssertEqual(Set(suite.runs.filter { $0.result == .fail }.map(\.scenario)), ["b02-maker-checker-send-back", "b05-fix-until-trials-pass"])
    }
}
