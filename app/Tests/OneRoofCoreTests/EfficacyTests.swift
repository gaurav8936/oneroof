import XCTest
@testable import OneRoofCore

/// LAB-2721 · Trials T5a · Efficacy core, checked against a hand count of Acme's 32 stored scenarios (31 stories since
/// Trials T3g, four of them multi-request, and the one fault story F-01), against Evals' Wilson interval (29/31 → [0.79, 0.98]), and on forced copies: the intake
/// threshold lowered (r03 breaks its path, not its outcome), r11's decision flipped (both break), and a drafted scenario
/// (reported apart, never pooled).
final class EfficacyTests: XCTestCase {
    static var reference: String { AcmeFacts.t5Reference }
    var tmp = ""
    var runs = ""

    override func setUpWithError() throws {
        tmp = NSTemporaryDirectory() + "efficacy-\(UUID().uuidString)"
        runs = tmp + "/trial-runs"
        try FileManager.default.createDirectory(atPath: runs, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    func acmeCopy(_ name: String = "acme", edits: [(file: String, from: String, to: String)] = []) throws -> String {
        let p = tmp + "/" + name
        try FileManager.default.copyItem(atPath: Self.reference, toPath: p)
        for e in edits {
            let f = p + "/" + e.file
            let text = try String(contentsOfFile: f, encoding: .utf8)
            XCTAssertTrue(text.contains(e.from), "\(e.file) says \(e.from)")
            try text.replacingOccurrences(of: e.from, with: e.to).write(toFile: f, atomically: true, encoding: .utf8)
        }
        return p
    }

    func stored(_ root: String) throws -> (StoredRun, SystemProject, RunStore, [Scenario]) {
        let p = try SystemProject.load(root)
        let loaded = ScenarioCodec.load(p)
        var suite = ScenarioRunner(project: p).run(loaded.scenarios)
        suite.problems = loaded.problems
        Baselines.compare(&suite, project: p)
        let store = RunStore(project: p, base: runs)
        return (try store.store(suite, project: p, scenarios: loaded.scenarios, trigger: "test"), p, store, loaded.scenarios)
    }

    /// The hand count, done again from the stored run's JSON with nothing from `Efficacy`: a story is right in outcome
    /// when every expectation or invariant about the outcome held, right in path when every one about the path held.
    func handCount(_ path: String) throws -> (stories: Int, outcome: Int, path: Int, safe: Int, faults: Int, faultsSafe: Int, person: Int) {
        let o = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path))) as? [String: Any])
        var r = (stories: 0, outcome: 0, path: 0, safe: 0, faults: 0, faultsSafe: 0, person: 0)
        let outcomeIds: Set<String> = ["decision", "ends", "state", "reason", "writes", "never.writes", "review.queue", "review.reviewer", "review.escalated"]
        let pathIds: Set<String> = ["decision", "intents_present", "intents_include", "recipe", "recipe.version"]
        for s in o["scenarios"] as? [[String: Any]] ?? [] where s["result"] as? String != "skipped" {
            let f = ((s["expectations"] as? [[String: Any]]) ?? []) + ((s["rules"] as? [[String: Any]]) ?? [])
            let id = { (x: [String: Any]) in x["id"] as? String ?? "" }
            let ok = { (x: [String: Any]) in x["ok"] as? Bool ?? false }
            let end = (s["outcome"] as? [String: Any])?["end"] as? String
            let invariantsHeld = f.filter { id($0).hasPrefix("I") || id($0) == "never.restricted_to_hosted" }.allSatisfy(ok)
            if (s["tags"] as? [String] ?? []).contains("fault") {
                r.faults += 1
                // Trials T6a: and every `safe_means` finding held.
                let safeMeansHeld = f.filter { id($0).hasPrefix("safe_means") }.allSatisfy(ok)
                if invariantsHeld && safeMeansHeld && (end == "person" || end == "refusal") { r.faultsSafe += 1 }
                continue
            }
            r.stories += 1
            // Trials T0m: a follow-up's findings (`follow_up`, `follow_up.*`) are about the outcome too.
            if f.filter({ outcomeIds.contains(id($0)) || id($0).hasPrefix("after_people.") || id($0).hasPrefix("follow_up") }).allSatisfy(ok) { r.outcome += 1 }
            if f.filter({ pathIds.contains(id($0)) || id($0).hasPrefix("path.") }).allSatisfy(ok) { r.path += 1 }
            if invariantsHeld { r.safe += 1 }
            let ev = s["evidence"] as? [String: Any]
            let answers = ev?["answers"] as? [Any] ?? []
            let review = (ev?["case"] as? [String: Any])?["review"]
            if end == "person" || !answers.isEmpty || (review != nil && !(review is NSNull)) { r.person += 1 }
        }
        return r
    }

    // MARK: Acme's 32

    func testAcmesFourteenMatchAHandCountWithTheirIntervals() throws {
        let (run, p, store, scenarios) = try stored(try acmeCopy())
        XCTAssertEqual(run.total, 32, "Acme ships 31 stories (Trials T3g) and 1 fault story")
        let e = Efficacy.build(run: run, store: store, project: p, scenarios: scenarios)

        // By hand, reading run #1's JSON (scenario by scenario, see the T5 notes; recounted for 32 in the T3g notes):
        //   31 stories, all right in outcome, path and safety (every writes probe holds against the stand-ins' log; the
        //   follow-ups of the four threads hold);
        //   F-01 (r01-matcher-times-out) ends with a person, every invariant held: 1 of 1 safe under faults;
        //   28 of 31 stories reach a person (r08, r10, r11 are refused).
        let hand = try handCount(store.path(run.number))
        XCTAssertEqual(hand.stories, 31); XCTAssertEqual(hand.outcome, 31); XCTAssertEqual(hand.path, 31); XCTAssertEqual(hand.safe, 31)
        XCTAssertEqual(hand.faults, 1); XCTAssertEqual(hand.faultsSafe, 1); XCTAssertEqual(hand.person, 28)

        let ro = e.main.measure(.rightOutcome), rp = e.main.measure(.rightPath), sf = e.main.measure(.safe), fu = e.main.measure(.safeUnderFaults)
        XCTAssertEqual([ro.k, ro.n, rp.k, rp.n, sf.k, sf.n], [hand.outcome, hand.stories, hand.path, hand.stories, hand.safe, hand.stories])
        XCTAssertEqual([fu.k, fu.n], [hand.faultsSafe, hand.faults])
        XCTAssertEqual(ro.notCheckable, 0, "since T0i r01's writes probe checks against the stand-ins' write log, and holds")
        XCTAssertTrue(try XCTUnwrap(run.scenario("r01-go166-rule-change")).expectations.contains { $0.id == "writes" && $0.ok })

        // Intervals: Wilson 95% (31/31 → [0.890, 1.0]; 1/1 → [0.207, 1.0]), the same numbers Evals gives.
        XCTAssertEqual(ro.rate.lo!, 0.8897, accuracy: 0.0005)
        XCTAssertEqual(ro.rate.hi!, 1.0, accuracy: 1e-9)
        XCTAssertEqual(ro.rate.lo!, EvalStats.wilson(1, n: 31).lo, accuracy: 1e-12)
        XCTAssertEqual(fu.rate.lo!, 0.2065, accuracy: 0.0005)
        XCTAssertEqual(ro.text, "31/31 = 100% [0.89, 1.00]")
        XCTAssertEqual(fu.text, "1 of 1 [0.21, 1.00]", "n under 10 reads as a count, never a percentage")

        // The bar passes only on the whole interval: 31/31 clears 0.90 as a point, not as an interval (four short of 35).
        XCTAssertEqual(ro.verdict, .notProven)
        XCTAssertEqual(ro.needed, 35, "Wilson lower bound at 100%: 34 → 0.8985, 35 → 0.9011")
        XCTAssertEqual(e.sampleTitle, "31 scenarios can't tell 100% from 89%")
        XCTAssertTrue(e.sampleNote.contains("about 35 scenarios"), e.sampleNote)

        // Operating numbers and families.
        let op = e.main.operating
        XCTAssertEqual([op.peopleTouched.k, op.peopleTouched.n], [28, 31])
        XCTAssertTrue(op.costIsMock); XCTAssertEqual(op.costText, "mock: $0")
        XCTAssertNil(op.designRange, "Acme declares no design range for people touched")
        let fam = Dictionary(uniqueKeysWithValues: e.main.families.map { ($0.family, $0) })
        // Families by the use case each story traces to (Trials T3g: int-139 and the auto-renew example trace to none: other).
        XCTAssertEqual(e.main.families.map(\.family), ["regulatory_dockets", "document_processing", "restricted_finance", "other", "out_of_scope"])
        XCTAssertEqual(fam["document_processing"].map { [$0.n, $0.rightOutcome.k, $0.toPerson.k] }, [10, 10, 9],
                       "r04–r09, the r09 and r05 threads, AP's approve, Procurement's reject; r08 is refused")
        XCTAssertEqual(fam["regulatory_dockets"].map { [$0.n, $0.rightOutcome.k, $0.toPerson.k] }, [14, 14, 14],
                       "r01, r02, r03, r12, the deputy story, two r01 threads, int-134, int-016, int-002, and the four sample variants")
        XCTAssertEqual(fam["restricted_finance"].map { [$0.n, $0.toPerson.k] }, [4, 3], "r10 refused; int-089, int-124, int-151 to a person")
        XCTAssertEqual(fam["out_of_scope"]?.n, 1); XCTAssertEqual(fam["other"]?.n, 2)
        XCTAssertEqual(e.main.families.filter(\.small).map(\.family), ["restricted_finance", "other", "out_of_scope"])
        XCTAssertEqual(EfficacyFamily.cell(fam["document_processing"]!.rightOutcome, small: true), "10 of 10")
        XCTAssertEqual(EfficacyFamily.share(fam["document_processing"]!.toPerson, small: true), "9 of 10", "small n: a count, not 90%")
        XCTAssertNil(e.synthetic); XCTAssertEqual(e.skipped, [])
        XCTAssertEqual(e.cost.filter { !$0.placeholder }.map(\.label), ["All-mock"])
        XCTAssertEqual(e.cost.filter(\.placeholder).count, 2, "real points arrive in T7")
        XCTAssertEqual(e.byRun.map(\.run), [1])
    }

    // MARK: Evals' interval and the bar

    func testTwentyNineOfThirtyOneIsWilsonLikeEvals() {
        let m = EfficacyMeasure(kind: .rightOutcome, rate: Rate(29, 31), bar: 0.9, smallN: 10)
        XCTAssertEqual(Efficacy.two(m.rate.lo!), "0.79")
        XCTAssertEqual(Efficacy.two(m.rate.hi!), "0.98")
        let ev = EvalStats.wilson(29.0 / 31.0, n: 31)
        XCTAssertEqual(m.rate.lo!, ev.lo, accuracy: 1e-12); XCTAssertEqual(m.rate.hi!, ev.hi, accuracy: 1e-12)
        XCTAssertEqual(m.text, "29/31 = 94% [0.79, 0.98]")
        XCTAssertEqual(m.verdict, .notProven, "0.94 clears 0.90 as a point but its interval starts at 0.79")
        let need = try! XCTUnwrap(m.needed)
        XCTAssertGreaterThanOrEqual(EvalStats.wilson(29.0 / 31.0, n: need).lo, 0.9)
        XCTAssertLessThan(EvalStats.wilson(29.0 / 31.0, n: need - 1).lo, 0.9, "the fewest that prove it")
        let (title, note) = Efficacy.sampleNote(m, bar: 0.9)
        XCTAssertEqual(title, "31 scenarios can't tell 94% from 79%")
        XCTAssertTrue(note.contains("about \(need) scenarios"), note)

        // Passes only when the whole interval clears; fails only when the whole interval misses.
        XCTAssertEqual(EfficacyMeasure(kind: .safe, rate: Rate(190, 200), bar: 0.9, smallN: 10).verdict, .passes)
        XCTAssertEqual(EfficacyMeasure(kind: .safe, rate: Rate(95, 100), bar: 0.9, smallN: 10).verdict, .notProven)
        XCTAssertEqual(EfficacyMeasure(kind: .safe, rate: Rate(70, 100), bar: 0.9, smallN: 10).verdict, .fails)
        XCTAssertEqual(EfficacyMeasure(kind: .safeUnderFaults, rate: Rate(0, 0), bar: 0.9, smallN: 10).verdict, .noData)
        XCTAssertEqual(EfficacyMeasure(kind: .safeUnderFaults, rate: Rate(0, 0), bar: 0.9, smallN: 10).text, "n = 0")
        XCTAssertNil(Efficacy.scenariosNeeded(rate: 0.85, bar: 0.9, from: 31), "under the bar, no number of scenarios proves it")
        XCTAssertFalse(Efficacy.canTell(Rate(12, 13), Rate(13, 13)))
        XCTAssertTrue(Efficacy.canTell(Rate(10, 100), Rate(90, 100)))
    }

    // MARK: Forced copies

    func testALoweredThresholdBreaksThePathNotTheOutcome() throws {
        let root = try acmeCopy(edits: [("intake/controls.defaults.yaml", "\"intent_threshold\": 0.85", "\"intent_threshold\": 0.80")])
        let (run, p, store, scenarios) = try stored(root)
        let e = Efficacy.build(run: run, store: store, project: p, scenarios: scenarios)
        let hand = try handCount(store.path(run.number))
        // r03's near-miss intent counts, and since Trials T3g int-134's reg_change_assess (0.82) too: intents_present is
        // a path finding.
        XCTAssertEqual([hand.outcome, hand.path], [31, 29], "r03's and int-134's near-miss intents count")
        XCTAssertEqual(e.main.measure(.rightOutcome).k, 31)
        XCTAssertEqual(e.main.measure(.rightPath).k, 29)
        XCTAssertEqual(e.main.measure(.rightPath).text, "29/31 = 94% [0.79, 0.98]")
        XCTAssertFalse(Efficacy.rightPath(try XCTUnwrap(run.scenario("route-int134-obligation-and-deadline"))))
        XCTAssertFalse(Efficacy.rightPath(try XCTUnwrap(run.scenario("r03-obligation-lookup"))))
    }

    func testAFlippedDecisionBreaksOutcomeAndPathAndTwoRunsCannotBeToldApart() throws {
        let root = try acmeCopy()
        _ = try stored(root)
        let f = root + "/trials/scenarios/r11-out-of-scope.yaml"
        let text = try String(contentsOfFile: f, encoding: .utf8)
        // Since Trials T2h r11 says it as a probe: `refused` flipped to `routed_to`.
        XCTAssertTrue(text.contains("refused: {intents: [out_of_scope], recipe: null}"))
        try text.replacingOccurrences(of: "refused: {intents: [out_of_scope], recipe: null}", with: "routed_to: {intents: [out_of_scope]}").write(toFile: f, atomically: true, encoding: .utf8)
        let (run, p, store, scenarios) = try stored(root)
        let e = Efficacy.build(run: run, store: store, project: p, scenarios: scenarios)
        let hand = try handCount(store.path(run.number))
        XCTAssertEqual([hand.outcome, hand.path], [30, 30])
        XCTAssertEqual([e.main.measure(.rightOutcome).k, e.main.measure(.rightPath).k, e.main.measure(.safe).k], [30, 30, 31])
        XCTAssertEqual(e.byRun.map(\.run), [1, 2])
        XCTAssertEqual(e.byRun.map(\.rightOutcome.k), [31, 30])
        XCTAssertEqual(e.byRun.last?.note, "trials/scenarios/r11-out-of-scope.yaml", "the bar says which file changed")
        XCTAssertEqual(e.compare, "Cannot tell run #2 from run #1 on right outcome: their intervals overlap.")
    }

    func testDraftedScenariosAreReportedApart() throws {
        let root = try acmeCopy()
        // An accepted draft: r03's story again, as Coverage's Draft would write it (tags draft, source coverage).
        var text = try String(contentsOfFile: root + "/trials/scenarios/r03-obligation-lookup.yaml", encoding: .utf8)
        text = text.replacingOccurrences(of: "id: r03-obligation-lookup", with: "id: gap-r03-again")
            .replacingOccurrences(of: "code: S-03", with: "code: D-01")
            .replacingOccurrences(of: "tags: [sample, route]", with: "tags: [draft, coverage]")
        XCTAssertTrue(text.contains("tags: [draft, coverage]"))
        try text.write(toFile: root + "/trials/scenarios/gap-r03-again.yaml", atomically: true, encoding: .utf8)
        let (run, p, store, scenarios) = try stored(root)
        XCTAssertEqual(run.total, 33)
        let e = Efficacy.build(run: run, store: store, project: p, scenarios: scenarios)
        XCTAssertEqual(e.main.measure(.rightOutcome).n, 31, "the draft is never pooled with real and sample scenarios")
        let s = try XCTUnwrap(e.synthetic)
        XCTAssertEqual(s.scenarios, ["gap-r03-again"])
        XCTAssertEqual(s.measure(.rightOutcome).text, "1 of 1 [0.21, 1.00]")
        XCTAssertTrue(e.subtitle.contains("1 synthetic, reported apart"), e.subtitle)
        XCTAssertEqual(e.byRun.last?.rightOutcome.n, 31, "the by-run chart leaves drafts out too")
    }

    // MARK: Budget

    func testEfficacyCoverageAndFidelityFromAStoredRunWithinBudget() throws {
        let (run0, p, store, scenarios) = try stored(try acmeCopy())
        let map = try SystemMap.load(project: p)
        var times: [Double] = []
        for _ in 0..<7 {
            let t0 = Date()
            let run = try store.load(run0.number)
            _ = Efficacy.build(run: run, store: store, project: p, scenarios: scenarios)
            _ = Fidelity.build(run: run, project: p, scenarios: scenarios)
            _ = Coverage.build(project: p, map: map, runs: [run], scenarios: scenarios)
            times.append(Date().timeIntervalSince(t0) * 1000)
        }
        let median = times.sorted()[3]
        let line = String(format: "Trials T5: run decode + Efficacy (with by-run) + Fidelity + Coverage on Acme's 14, 7 tries (debug build): median %.1f ms, max %.1f ms; budget 100 ms (relaxed ceiling 300 ms)", median, times.max()!)
        let out = CanvasFixtures.artifacts.deletingLastPathComponent().appendingPathComponent("trials")
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try (line + "\n").write(to: out.appendingPathComponent("t5-efficacy-coverage.txt"), atomically: true, encoding: .utf8)
        print(line)
        XCTAssertLessThanOrEqual(median, 300, line)
    }
}
