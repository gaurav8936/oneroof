import XCTest
@testable import OneRoofCore

/// ONR-89 · QA › Run: plans defined in QA, a run per start (a new session), results by scenario, filters.
final class QARunTests: XCTestCase {
    private func tempStore() -> QAStore { QAStore(base: FileManager.default.temporaryDirectory.appendingPathComponent("qa-" + UUID().uuidString).path) }

    private func plan(_ id: String = "p1", project: String = "ONR-X", initiative: String? = "One Roof") -> QAPlan {
        QAPlan(id: id, title: "Plan \(id)", summary: "s", project: project, initiative: initiative, issues: ["ONR-1"], skill: "verifier",
               context: ["c1"], scenarios: [
                QAScenario(id: "a-01", title: "A", area: "keys", issue: "ONR-1", steps: ["do"], expected: "ok"),
                QAScenario(id: "b-01", title: "B", area: "resume", steps: ["do"], expected: "ok", mayChange: true)])
    }

    func test_ONR89_bundledPlanLoadsAndSeedsOnce() throws {
        let bundled = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources/qa/plans").standardized.path
        let store = tempStore(); defer { try? FileManager.default.removeItem(atPath: store.base) }
        store.seed(from: bundled)
        let plans = store.plans()
        XCTAssertFalse(plans.isEmpty, "the bundled plan decodes")
        let p = try XCTUnwrap(plans.first { $0.id == "onr-bugs-and-asks-20261216" })
        XCTAssertEqual(Set(p.scenarios.map(\.id)).count, p.scenarios.count, "scenario ids are unique")
        XCTAssertTrue(p.scenarios.allSatisfy { !$0.steps.isEmpty && !$0.expected.isEmpty && !$0.area.isEmpty })
        // The Crew plan (item 5) ships beside it, every scenario complete, ids unique.
        let crew = try XCTUnwrap(plans.first { $0.id == "onr-crew-20261216" })
        XCTAssertEqual(Set(crew.scenarios.map(\.id)).count, crew.scenarios.count)
        XCTAssertTrue(crew.scenarios.allSatisfy { !$0.steps.isEmpty && !$0.expected.isEmpty && !$0.area.isEmpty && $0.issue != nil })
        XCTAssertTrue(crew.scenarios.contains { $0.drivesUI == true } && crew.scenarios.contains { $0.drivesUI != true })
        // A plan edited in QA is never overwritten by the bundled copy.
        var edited = p; edited.title = "Edited"; try store.save(edited)
        store.seed(from: bundled)
        XCTAssertEqual(store.plans().first { $0.id == p.id }?.title, "Edited")
    }

    func test_ONR89_runResultsLastLineWinsAndBadLinesSkipped() throws {
        let store = tempStore(); defer { try? FileManager.default.removeItem(atPath: store.base) }
        let run = try store.newRun(plan(), now: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.resultsPath(run.id)))
        let lines = [#"{"scenario":"a-01","verdict":"fail","summary":"first"}"#, "not json",
                     #"{"scenario":"a-01","verdict":"pass","summary":"re-test","at":"2026-12-16T22:00:00Z"}"#]
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: URL(fileURLWithPath: store.resultsPath(run.id)))
        let v = try XCTUnwrap(store.runs().first)
        XCTAssertEqual(v.results.map(\.verdict), [.pass], "the re-test replaces the first line")
        XCTAssertEqual(v.pending, 1); XCTAssertFalse(v.finished)
        XCTAssertEqual(v.count(.pass), 1)
    }

    func test_ONR89_filtersByProjectInitiativePlanAreaVerdict() throws {
        let store = tempStore(); defer { try? FileManager.default.removeItem(atPath: store.base) }
        let r1 = try store.newRun(plan("p1", project: "ONR-X"), now: Date(timeIntervalSince1970: 1))
        _ = try store.newRun(plan("p2", project: "LAB-Y", initiative: nil), now: Date(timeIntervalSince1970: 2))
        try Data((#"{"scenario":"a-01","verdict":"pass","summary":"x"}"# + "\n" + #"{"scenario":"b-01","verdict":"fail","summary":"y"}"# + "\n").utf8)
            .write(to: URL(fileURLWithPath: store.resultsPath(r1.id)))
        let all = store.runs()
        XCTAssertEqual(QARunFilter().runs(all).count, 2)
        XCTAssertEqual(QARunFilter(project: "ONR-X").runs(all).map(\.record.planId), ["p1"])
        XCTAssertEqual(QARunFilter(initiative: "One Roof").runs(all).count, 1)
        XCTAssertEqual(QARunFilter(plan: "p2").runs(all).count, 1)
        let v = try XCTUnwrap(all.first { $0.id == r1.id })
        XCTAssertEqual(QARunFilter(area: "resume").results(v, plan: plan()).map(\.scenario), ["b-01"])
        XCTAssertEqual(QARunFilter(verdict: .pass).results(v, plan: plan()).map(\.scenario), ["a-01"])
    }

    func test_ONR89_briefCarriesThePlanResultsPathAndRules() throws {
        let store = tempStore(); defer { try? FileManager.default.removeItem(atPath: store.base) }
        let p = plan(); let run = try store.newRun(p)
        let brief = QARunBrief.opening(plan: p, run: run, resultsPath: store.resultsPath(run.id))
        for must in ["verifier", run.id, "[a-01]", "[b-01]", store.resultsPath(run.id), "never push", "Read and observe only",
                     "You may change things", #""verdict":"pass|fail|blocked|skipped""#, "ONR-X"] {
            XCTAssertTrue(brief.contains(must), "brief lacks \(must)")
        }
    }

    // MARK: review R1

    func test_ONR89_R1_1_twoStartsInOneSecondNeverShareARun() throws {
        let store = tempStore(); defer { try? FileManager.default.removeItem(atPath: store.base) }
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let a = try store.newRun(plan(), now: at), b = try store.newRun(plan(), now: at)
        XCTAssertNotEqual(a.id, b.id)
        XCTAssertEqual(store.runs().count, 2)
        store.discard(a.id)
        XCTAssertEqual(store.runs().map(\.id), [b.id], "a run whose session never started leaves nothing")
    }

    func test_ONR89_R1_5_6_historyKeepsItsScenariosAndTyposAreNotCounted() throws {
        let store = tempStore(); defer { try? FileManager.default.removeItem(atPath: store.base) }
        var p = plan()
        let run = try store.newRun(p)
        try Data((#"{"scenario":"a-01","verdict":"pass","summary":"x"}"# + "\n" + #"{"scenario":"b-0l","verdict":"pass","summary":"typo"}"# + "\n").utf8)
            .write(to: URL(fileURLWithPath: store.resultsPath(run.id)))
        // The plan is edited afterwards: the run keeps what it was asked.
        p.scenarios[0].area = "renamed"; p.scenarios.removeLast(); try store.save(p)
        let v = try XCTUnwrap(store.run(run.id))
        XCTAssertEqual(v.record.scenario("a-01")?.area, "keys")
        XCTAssertEqual(v.record.scenario("b-01")?.title, "B")
        XCTAssertEqual(v.count(.pass), 1, "the typo is not counted")
        XCTAssertEqual(v.unknown.map(\.scenario), ["b-0l"])
        XCTAssertEqual(v.pending, 1); XCTAssertFalse(v.finished, "b-01 is still untested")
        XCTAssertEqual(QARunFilter(area: "keys").results(v, plan: p).map(\.scenario), ["a-01"], "filters use the run's snapshot")
    }

    func test_ONR89_R1_9_planPathsExpandInTheShell() throws {
        let bundled = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources/qa/plans").standardized.path
        let store = tempStore(); defer { try? FileManager.default.removeItem(atPath: store.base) }
        store.seed(from: bundled)
        for s in store.plans().flatMap(\.scenarios) {
            for step in s.steps { XCTAssertFalse(step.contains("'~/"), "a quoted ~ never expands: \(s.id)") }
        }
    }

    func test_ONR89_R2_4_anUneditedSeededPlanFollowsTheNewBundle() throws {
        let fm = FileManager.default
        let bundle = fm.temporaryDirectory.appendingPathComponent("bundle-" + UUID().uuidString).path
        try fm.createDirectory(atPath: bundle, withIntermediateDirectories: true)
        let store = tempStore(); defer { try? fm.removeItem(atPath: store.base); try? fm.removeItem(atPath: bundle) }
        func write(_ p: QAPlan, _ path: String) throws { try JSONEncoder().encode(p).write(to: URL(fileURLWithPath: path)) }
        var v1 = plan("seeded"); v1.title = "v1"
        try write(v1, bundle + "/seeded.json")
        store.seed(from: bundle)
        var v2 = v1; v2.title = "v2"; try write(v2, bundle + "/seeded.json")
        store.seed(from: bundle)
        XCTAssertEqual(store.plans().first?.title, "v2", "nobody edited it: it follows the bundle")
        var mine = v2; mine.title = "mine"; try store.save(mine)
        var v3 = v2; v3.title = "v3"; try write(v3, bundle + "/seeded.json")
        store.seed(from: bundle)
        XCTAssertEqual(store.plans().first?.title, "mine", "an edited plan is kept")
    }

    func test_R4_aPlanWithRepeatedOrBlankIdsNeverStarts() throws {
        let store = tempStore(); defer { try? FileManager.default.removeItem(atPath: store.base) }
        var p = plan(); p.scenarios[1].id = "a-01"
        XCTAssertEqual(p.problem, "Scenario ids must be unique; repeated: a-01.")
        XCTAssertThrowsError(try store.newRun(p)) { XCTAssertTrue("\($0)".contains("a-01")) }
        XCTAssertTrue(store.runs().isEmpty, "no run folder is left")
        p.scenarios[1].id = "  "
        XCTAssertEqual(p.problem, "A scenario has no id.")
        p.scenarios = []
        XCTAssertNotNil(p.problem)
        XCTAssertNil(plan().problem)
    }

    func test_R5_newlineOnlyOrMultilineIdsAreRefused() throws {
        var p = plan(); p.scenarios[0].id = "\n"
        XCTAssertEqual(p.problem, "A scenario has no id.")
        p.scenarios[0].id = " \r\n\t "
        XCTAssertEqual(p.problem, "A scenario has no id.")
        p.scenarios[0].id = "a-01\nb"
        XCTAssertNotNil(p.problem)
        let store = tempStore(); defer { try? FileManager.default.removeItem(atPath: store.base) }
        XCTAssertThrowsError(try store.newRun(p)); XCTAssertTrue(store.runs().isEmpty)
    }

    func test_ONR89_scenariosThatClickThroughTheAppAreMarkedAndToldWhere() throws {
        let bundled = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources/qa/plans").standardized.path
        let store = tempStore(); defer { try? FileManager.default.removeItem(atPath: store.base) }
        store.seed(from: bundled)
        let p = try XCTUnwrap(store.plans().first { $0.id == "onr-bugs-and-asks-20261216" })
        XCTAssertEqual(Set(p.drivesUI.map(\.id)), ["openweight-01", "keys-01", "keys-02", "resume-01", "resume-02", "qa-01"])
        let run = try store.newRun(p)
        let brief = QARunBrief.opening(plan: p, run: run, resultsPath: store.resultsPath(run.id))
        XCTAssertTrue(brief.contains("One Roof's \"QA\" window"))
        XCTAssertNil(plan().drivesUI.first, "a plan with no UI scenarios warns about nothing")
    }
}
