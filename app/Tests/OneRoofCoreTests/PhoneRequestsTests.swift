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
        XCTAssertEqual(PhoneRequests.subagents("4"), 0)
    }
}
