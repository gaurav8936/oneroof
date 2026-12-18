import XCTest
@testable import OneRoofCore

/// ONR-185 (owner 2026-12-18): a finished managed helper (Codex, Antigravity …) whose session is gone opened the LEAD's
/// terminal. Its row now selects the helper itself, and the panel shows the helper's own last screen, kept on disk.
final class HelperScreensTests: XCTestCase {
    private var dir: String!

    override func setUp() {
        dir = NSTemporaryDirectory() + "onr185-" + UUID().uuidString
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: dir) }

    private func lead() -> BoardItem {
        var s = Session(name: "Lead", agent: .claude, repoPath: "/tmp")
        var o = SessionOrchestration()
        o.crew = CrewSetup(companions: [], subagents: SubagentPolicy(mode: .managed, cap: 2, allowed: [.codex, .agy]))
        s.orchestration = o
        return BoardItem(id: s.id, session: s, status: .idle, adopted: false, title: nil)
    }

    func test_ONR185_aFinishedHelperRowOpensTheHelperNotTheLead() {
        let l = lead()
        let entries = [DelegationLedger.Entry(n: 1, agent: .codex, runtime: "roof-x-delegate-codex-1", at: Date(), intended: nil, task: "Run git status"),
                       DelegationLedger.Entry(n: 2, agent: .agy, runtime: nil, at: Date(), intended: "roof-x-delegate-agy-2", task: "Reply DONE")]
        let g = SessionAgentGroups.build(lead: l, companions: [], items: [l], subagents: [], delegated: entries)
        let subs = try! XCTUnwrap(g.first { $0.kind == .subagents })
        XCTAssertEqual(subs.members.map(\.target), [.finishedHelper(leadId: l.id, helperId: "roof-x-delegate-codex-1"),
                                                     .finishedHelper(leadId: l.id, helperId: "roof-x-delegate-agy-2")])
        XCTAssertFalse(subs.members.contains { $0.target == .lead(l.id) }, "never the lead's terminal")
    }

    func test_ONR185_screenIsSavedOnlyWhenItChanges() {
        XCTAssertTrue(HelperScreens.save("codex> git status\nclean\n", for: "roof-x-delegate-codex-1", dir: dir))
        XCTAssertFalse(HelperScreens.save("codex> git status\nclean", for: "roof-x-delegate-codex-1", dir: dir), "same screen: no write")
        XCTAssertTrue(HelperScreens.save("codex> git status\nclean\nDONE", for: "roof-x-delegate-codex-1", dir: dir))
        XCTAssertEqual(HelperScreens.load("roof-x-delegate-codex-1", dir: dir), "codex> git status\nclean\nDONE")
        XCTAssertFalse(HelperScreens.save("   \n", for: "roof-x-delegate-codex-1", dir: dir), "an empty screen never replaces a saved one")
        XCTAssertEqual(HelperScreens.load("roof-x-delegate-codex-1", dir: dir), "codex> git status\nclean\nDONE")
    }

    func test_ONR185_existingFindsTheHelperByEitherId() {
        HelperScreens.save("screen", for: "roof-x-delegate-agy-2", dir: dir)
        XCTAssertEqual(HelperScreens.existing([nil, "SESSION-UUID", "roof-x-delegate-agy-2"], dir: dir), "roof-x-delegate-agy-2")
        XCTAssertNil(HelperScreens.existing(["nobody"], dir: dir))
    }

    func test_ONR185_oldScreensArePruned() throws {
        HelperScreens.save("old", for: "old-helper", dir: dir)
        HelperScreens.save("new", for: "new-helper", dir: dir)
        let old = Date().addingTimeInterval(-(HelperScreens.keepFor + 60))
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: HelperScreens.path("old-helper", dir: dir))
        HelperScreens.prune(dir: dir)
        XCTAssertNil(HelperScreens.load("old-helper", dir: dir))
        XCTAssertEqual(HelperScreens.load("new-helper", dir: dir), "new")
    }
}
