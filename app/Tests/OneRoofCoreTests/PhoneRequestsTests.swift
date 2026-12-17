import XCTest
@testable import OneRoofCore

/// ONR-98 · the request folder the helper writes and the app reads.
final class PhoneRequestsTests: XCTestCase {
    var dir: String!

    override func setUp() {
        dir = NSTemporaryDirectory() + "phone-requests-" + UUID().uuidString
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: dir) }

    private func write(_ name: String, _ obj: Any) {
        let d = try! JSONSerialization.data(withJSONObject: obj)
        FileManager.default.createFile(atPath: dir + "/" + name, contents: d)
    }

    func test_pending_readsValidRequestsOldestFirst() {
        write("bbbbbbbb-2.json", ["id": "bbbbbbbb-2", "action": "review.stop", "session": "s1", "args": [:], "created": 20.0])
        write("aaaaaaaa-1.json", ["id": "aaaaaaaa-1", "action": "session.rename", "session": "s1", "args": ["name": "x"], "created": 10.0])
        let p = PhoneRequests.pending(folder: dir)
        XCTAssertEqual(p.map(\.id), ["aaaaaaaa-1", "bbbbbbbb-2"])
        XCTAssertEqual(p[0].arg("name"), "x")
    }

    func test_pending_skipsMismatchedIdBadNamesResultsAndAppFile() {
        write("cccccccc-3.json", ["id": "dddddddd-4", "action": "review.stop", "args": [:], "created": 1.0])   // id ≠ name
        write("../escape.json", ["id": "x", "action": "a", "args": [:], "created": 1.0])
        write("short.json", ["id": "short", "action": "a", "args": [:], "created": 1.0])                       // too short
        write("eeeeeeee-5.json", ["id": "eeeeeeee-5", "action": "review.stop", "args": [:], "created": 1.0])
        write("eeeeeeee-5.result.json", ["id": "eeeeeeee-5", "ok": true, "message": "", "done": 1.0])          // already done
        write("app.json", ["version": "x"])
        write("ffffffff-6.json", ["not": "a request"])
        XCTAssertEqual(PhoneRequests.pending(folder: dir).count, 0)
        try? FileManager.default.removeItem(atPath: NSTemporaryDirectory() + "escape.json")
    }

    func test_finish_writesResultAndRemovesRequest_actsOnce() {
        write("aaaaaaaa-1.json", ["id": "aaaaaaaa-1", "action": "review.goOn", "session": "s1", "args": [:], "created": 10.0])
        PhoneRequests.finish(folder: dir, .init(id: "aaaaaaaa-1", ok: true, message: "done", done: 11))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir + "/aaaaaaaa-1.json"))
        let d = FileManager.default.contents(atPath: PhoneRequests.resultPath(dir, "aaaaaaaa-1"))!
        let r = try! JSONDecoder().decode(PhoneRequestResult.self, from: d)
        XCTAssertTrue(r.ok); XCTAssertEqual(r.message, "done")
        XCTAssertTrue(PhoneRequests.pending(folder: dir).isEmpty)
    }

    func test_validId_rejectsPathCharacters() {
        XCTAssertTrue(PhoneRequests.validId("0123456789abcdef0123456789abcdef"))
        XCTAssertFalse(PhoneRequests.validId("../../etc/passwd"))
        XCTAssertFalse(PhoneRequests.validId("abc/defgh"))
        XCTAssertFalse(PhoneRequests.validId("abc"))
    }

    func test_expired_afterTwoMinutes() {
        let r = PhoneRequest(id: "aaaaaaaa-1", action: "review.stop", created: 1000)
        XCTAssertFalse(PhoneRequests.expired(r, now: 1000 + 119))
        XCTAssertTrue(PhoneRequests.expired(r, now: 1000 + 121))
    }

    func test_heartbeat_listsActions() {
        PhoneRequests.heartbeat(folder: dir, version: "2.2.6", now: 5)
        let d = FileManager.default.contents(atPath: dir + "/app.json")!
        let o = try! JSONSerialization.jsonObject(with: d) as! [String: Any]
        XCTAssertEqual(o["version"] as? String, "2.2.6")
        XCTAssertEqual(o["actions"] as? [String], PhoneRequests.actions)
    }

    func test_stickers_issueKeys_roundsAndSubagents() {
        XCTAssertTrue(PhoneRequests.stickerAllowed("wip"))
        XCTAssertTrue(PhoneRequests.stickerAllowed("my label"))
        XCTAssertFalse(PhoneRequests.stickerAllowed("dnu"))
        XCTAssertFalse(PhoneRequests.stickerAllowed(""))
        XCTAssertFalse(PhoneRequests.stickerAllowed("a\nb"))
        XCTAssertEqual(PhoneRequests.issueKey(" onr-98 "), "ONR-98")
        XCTAssertNil(PhoneRequests.issueKey("ONR-"))
        XCTAssertNil(PhoneRequests.issueKey("98-ONR"))
        XCTAssertEqual(PhoneRequests.rounds("9"), 5)
        XCTAssertEqual(PhoneRequests.rounds("x"), 3)
        XCTAssertEqual(PhoneRequests.subagents("3"), 3)
        XCTAssertEqual(PhoneRequests.subagents("1"), 1)   // offered on the Mac (Up to 1)
        XCTAssertEqual(PhoneRequests.subagents("4"), 0)
    }

    // MARK: Review R1/R2

    private func step(_ seat: String = "Claude1", mode: String = "Auto") -> PhoneRequestStep {
        PhoneRequestStep(id: "s1", title: "Build it", kind: "code", seat: seat, model: nil, reason: "fits", mode: mode, after: [])
    }
    private func fp(_ steps: [PhoneRequestStep], repo: String = "/p/a", objective: String = "x", doneWhen: String = "", budget: String = "") -> String {
        PhoneRequests.fingerprint(steps, repo: repo, objective: objective, doneWhen: doneWhen, budget: budget)
    }

    func test_fingerprint_sameInputsSameValue() {
        XCTAssertEqual(fp([step()]), fp([step()]))
    }

    func test_fingerprint_changesWithSeatModeFolderAndWork() {
        let base = fp([step()])
        XCTAssertNotEqual(base, fp([step("Codex1")]), "seat")
        XCTAssertNotEqual(base, fp([step(mode: "Full")]), "permission mode")
        XCTAssertNotEqual(base, fp([step()], repo: "/p/b"), "folder")
        XCTAssertNotEqual(base, fp([step()], objective: "y"), "objective")
        XCTAssertNotEqual(base, fp([step()], doneWhen: "tests pass"), "done when")
        XCTAssertNotEqual(base, fp([step()], budget: "1h"), "budget")
        XCTAssertNotEqual(base, fp([step(), PhoneRequestStep(id: "s2", title: "Test", kind: "test", seat: "Claude1", model: nil, reason: nil, mode: "Auto", after: ["s1"])]), "a step added")
    }

    func test_reviewerOverride_neverTheLead() {
        XCTAssertNil(PhoneRequests.reviewerOverride("claude", lead: "claude"))
        XCTAssertNil(PhoneRequests.reviewerOverride("Claude", lead: "claude"))
        XCTAssertNil(PhoneRequests.reviewerOverride("auto", lead: "claude"))
        XCTAssertNil(PhoneRequests.reviewerOverride("", lead: "claude"))
        XCTAssertEqual(PhoneRequests.reviewerOverride("codex", lead: "claude"), "codex")
    }

    func test_queue_skipsARequestInFlightUntilFinished() {
        write("aaaaaaaa-1.json", ["id": "aaaaaaaa-1", "action": "session.issue", "session": "s1", "args": ["issue": "ONR-1"], "created": 10.0])
        let q = PhoneRequestQueue()
        XCTAssertEqual(q.take(folder: dir).map(\.id), ["aaaaaaaa-1"])
        XCTAssertTrue(q.take(folder: dir).isEmpty, "the next read while the lookup runs takes nothing")
        q.finish(folder: dir, .init(id: "aaaaaaaa-1", ok: true, message: "attached", done: 11))
        XCTAssertTrue(q.inFlight.isEmpty)
        XCTAssertTrue(q.take(folder: dir).isEmpty, "answered once: the result file keeps it from being taken again")
    }

    func test_resultsAreKeptLongEnoughForARetryToReplay() {
        XCTAssertGreaterThanOrEqual(PhoneRequests.resultAge, 3600)
    }
}
