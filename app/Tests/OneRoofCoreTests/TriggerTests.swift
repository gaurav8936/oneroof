import XCTest
@testable import OneRoofCore

/// LAB-2637 · V2 F9 batch 2 · The trigger palette: request, Linear, schedule, webhook, folder, record threshold, exam
/// failed. A schedule's cron reads as a sentence and gives its next fires; on the emulator a due schedule sends its
/// request through intake and starts the recipe. Linear and webhooks read what they are handed: nothing outside is called.
final class TriggerTests: XCTestCase {
    static var reference: String { ReferenceManifestTests.reference }
    var tmp = ""

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("f9b2t-\(UUID().uuidString.prefix(8))").path
        try FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    func acmeCopy() throws -> String {
        let p = tmp + "/acme-\(UUID().uuidString.prefix(6))"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: p)
        try? FileManager.default.removeItem(atPath: p + "/emulator-state")
        return p
    }

    static func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    // MARK: Cron

    func testCronReadsAsASentenceAndGivesItsNextFires() throws {
        let weekdays = try CronSchedule("0 7 * * 1-5")
        XCTAssertEqual(weekdays.sentence, "weekdays at 07:00")
        // Saturday 5 Dec 2026, 08:00 UTC → Monday 7 Dec 07:00.
        XCTAssertEqual(weekdays.next(after: Self.date("2026-12-05T08:00:00Z")), Self.date("2026-12-07T07:00:00Z"))
        XCTAssertEqual(weekdays.next(after: Self.date("2026-12-04T06:59:00Z")), Self.date("2026-12-04T07:00:00Z"))
        XCTAssertEqual(weekdays.fires(from: Self.date("2026-12-01T00:00:00Z"), to: Self.date("2026-12-08T00:00:00Z")).count, 5)
        XCTAssertEqual(try CronSchedule("*/15 * * * *").sentence, "every 15 minutes")
        XCTAssertEqual(try CronSchedule("30 9 * * 1").sentence, "Mondays at 09:30")
        XCTAssertEqual(try CronSchedule("0 2 * * *").sentence, "every day at 02:00")
        XCTAssertEqual(try CronSchedule("0 6 1 * *").sentence, "on day 1 of every month at 06:00")
        XCTAssertEqual(try CronSchedule("*/15 * * * *").next(after: Self.date("2026-12-05T08:07:30Z")), Self.date("2026-12-05T08:15:00Z"))
        // In a time zone: 07:00 in Los Angeles is 15:00 UTC in December.
        XCTAssertEqual(weekdays.next(after: Self.date("2026-12-04T12:00:00Z"), timeZone: TimeZone(identifier: "America/Los_Angeles")!), Self.date("2026-12-04T15:00:00Z"))
        for bad in ["0 7 * *", "61 7 * * *", "0 25 * * *", "x 7 * * *", "0 7 * * 1-9"] {
            XCTAssertThrowsError(try CronSchedule(bad), bad)
        }
    }

    // MARK: The palette

    func testEveryKindOfTriggerIsAddedWiredAndChecked() throws {
        let p = try acmeCopy()
        var d = TriggerDesign.load(project: p, readOnly: false)
        XCTAssertEqual(d.recipes, ["docket-change-to-action", "document-to-record", "obligation-lookup"])
        XCTAssertEqual(d.triggers.map(\.id), ["request-docket-change-to-action", "request-document-to-record", "request-obligation-lookup"], "every recipe takes intake requests")
        XCTAssertTrue(d.triggers.allSatisfy(\.implied))
        XCTAssertEqual(d.problems, [])
        XCTAssertEqual(try d.save(project: p), [], "implied triggers are not written")
        var ids: [Trigger.Kind: String] = [:]
        for k in Trigger.Kind.allCases { ids[k] = try d.add(k) }
        XCTAssertEqual(d.trigger(ids[.schedule]!)?.sentence, "weekdays at 07:00")
        XCTAssertEqual(d.trigger(ids[.schedule]!)?.request, "r01")
        XCTAssertEqual(d.trigger(ids[.recordThreshold]!)?.starts, "pipeline:train")
        XCTAssertEqual(d.trigger(ids[.recordThreshold]!)?.sentence, "when 50 new verdicts")
        XCTAssertEqual(d.trigger(ids[.examFailed]!)?.sentence, "dockets fails its bar")
        XCTAssertEqual(d.trigger(ids[.linear]!)?.sentence, "label needs-action")
        XCTAssertEqual(d.problems, [])
        // Refusals: each keeps the trigger as it was.
        XCTAssertThrowsError(try d.setCron(ids[.schedule]!, "0 25 * * *")) { XCTAssertTrue($0.localizedDescription.contains("outside 0–23")) }
        XCTAssertEqual(d.trigger(ids[.schedule]!)?.settings["cron"]?.string, "0 7 * * 1-5")
        XCTAssertThrowsError(try d.rewire(ids[.recordThreshold]!, to: "recipe:obligation-lookup")) { XCTAssertEqual($0.localizedDescription, "a record threshold starts Train's pipeline") }
        XCTAssertThrowsError(try d.rewire(ids[.webhook]!, to: "recipe:nope")) { XCTAssertTrue($0.localizedDescription.contains("is not a recipe")) }
        XCTAssertThrowsError(try d.update(ids[.webhook]!) { $0.settings["path"] = "hooks" }) { XCTAssertTrue($0.localizedDescription.contains("starts with /")) }
        XCTAssertThrowsError(try d.update(ids[.folder]!) { $0.settings["path"] = "../outside" })
        XCTAssertThrowsError(try d.update(ids[.schedule]!) { $0.request = "r99" }) { XCTAssertTrue($0.localizedDescription.contains("not a sample")) }
        XCTAssertThrowsError(try d.remove("request-obligation-lookup")) { XCTAssertTrue($0.localizedDescription.contains("every recipe takes intake requests")) }
        try d.setCron(ids[.schedule]!, "30 6 * * 1-5")
        XCTAssertEqual(try d.save(project: p), [TriggerDesign.file])
        let back = TriggerDesign.load(project: p)
        XCTAssertEqual(back.triggers.filter { !$0.implied }, d.triggers.filter { !$0.implied })
        XCTAssertTrue(SystemProjectChecks.checkManifest(p).ok)
        XCTAssertEqual(CrossPlaceChecks.run(project: p).problems.filter { $0.check == "X9" }.map(\.message), [], "triggers.yaml matches its schema")
        let g = back.graph()
        XCTAssertEqual(g.wire("starts:\(ids[.schedule]!)")?.properties["chip"]?.string, "weekdays at 06:30")
        XCTAssertEqual(g.wire("starts:\(ids[.recordThreshold]!)")?.to.block, "starts:pipeline:train")
        XCTAssertNotNil(g.frame("lane:starts"))

        // What is due, from what is handed in.
        let now = Self.date("2026-12-07T06:30:30Z")   // Monday
        let due = back.due(TriggerInputs(now: now, newVerdicts: 51, failedExams: ["dockets"], issues: [.object(["id": "LAB-1", "labels": .array([.string("needs-action")])])],
                                         folders: ["inbox": ["go-166.pdf"]], webhookCalls: ["/hooks/docket-change-to-action"])).map(\.trigger.kind)
        XCTAssertEqual(Set(due), Set<Trigger.Kind>([.schedule, .recordThreshold, .examFailed, .linear, .folder, .webhook]))
        XCTAssertTrue(back.due(TriggerInputs(now: now, lastFired: [ids[.schedule]!: Self.date("2026-12-07T06:30:00Z")], newVerdicts: 3)).isEmpty, "fired already; 3 < 50")
        // The reference refuses.
        var ref = TriggerDesign.load(project: Self.reference)
        XCTAssertThrowsError(try ref.add(.schedule)) { XCTAssertTrue($0.localizedDescription.contains("read-only")) }
    }

    // MARK: A schedule starts a recipe on the emulator

    func testAScheduleStartsARecipeOnTheEmulator() throws {
        let p = try acmeCopy()
        var d = TriggerDesign.load(project: p, readOnly: false)
        let id = try d.add(.schedule, starts: "recipe:docket-change-to-action")
        try d.save(project: p)
        let sp = try SystemProject.load(p, readOnly: false)
        let e = EmulatorEngine(project: sp, stateDir: nil)
        let monday = Self.date("2026-12-07T07:00:20Z")
        let due = d.due(TriggerInputs(now: monday)).filter { $0.trigger.kind == .schedule }
        XCTAssertEqual(due.map(\.trigger.id), [id])
        XCTAssertEqual(due.first?.why, "weekdays at 07:00: due at 2026-12-07T07:00:00Z")
        let casesBefore = e.call("GET", "/cases")["cases"]?.array.count ?? 0
        let f = TriggerRunner.fire(try XCTUnwrap(d.trigger(id)), engine: e, project: sp, at: monday)
        XCTAssertEqual(f.outcome, "started", f.detail)
        XCTAssertEqual(f.recipe, "docket-change-to-action")
        let cid = try XCTUnwrap(f.caseId)
        let c = e.call("GET", "/cases/\(cid)")
        XCTAssertEqual(c["recipe"]?.string, "docket-change-to-action")
        XCTAssertEqual(c["path"]?["at"]?.string, "review", "the docket recipe ran to its review gate")
        XCTAssertEqual(f.state, c["state"]?.string)
        XCTAssertEqual(e.call("GET", "/cases")["cases"]?.array.count, casesBefore + 1)
        let audit = e.call("GET", "/audit").text
        XCTAssertTrue(audit.contains("trigger:\(id)"), "the case was started by the trigger: \(audit.prefix(400))")
        // A schedule whose request intake routes to another recipe is not run there.
        try d.update(id) { $0.request = "r06" }
        let other = TriggerRunner.fire(try XCTUnwrap(d.trigger(id)), engine: e, project: sp, at: monday)
        XCTAssertEqual(other.outcome, "routed elsewhere", other.detail)
        XCTAssertNotEqual(other.recipe, "docket-change-to-action")
        // A record threshold is queued for Train, never run on the emulator.
        let th = try d.add(.recordThreshold)
        XCTAssertEqual(TriggerRunner.fire(try XCTUnwrap(d.trigger(th)), engine: e, project: sp).outcome, "queued")
    }
}
