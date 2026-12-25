import XCTest
@testable import OneRoofCore

/// ONR-210 · a review round starts only for the session's own work: files another process writes into a repo the
/// session reaches (a daily security scan's reports, another session's edits) never start one.
final class ReviewOwnWorkTests: XCTestCase {
    let wt = "/P/labs/oneroof/.worktrees/onr-qa-x"
    func wtRoot(_ p: String) -> String? { p == wt || p.hasPrefix(wt + "/") ? wt : nil }
    func noWt(_ p: String) -> String? { nil }
    func repoRoot(_ p: String) -> String? {
        ["/P/labs/oneroof", "/P/_common"].first { p == $0 || p.hasPrefix($0 + "/") }
    }

    func test_ownership_worktreeStart_mainCheckoutAndOthersAreOther() {
        XCTAssertEqual(ReviewTargets.ownership(of: wt, startFolder: wt + "/app", worktreeRoot: wtRoot, repoRoot: repoRoot), .worktree)
        XCTAssertEqual(ReviewTargets.ownership(of: "/P/labs/oneroof", startFolder: wt, worktreeRoot: wtRoot, repoRoot: repoRoot), .other)
        XCTAssertEqual(ReviewTargets.ownership(of: "/P/_common", startFolder: wt, worktreeRoot: wtRoot, repoRoot: repoRoot), .other)
    }

    func test_ownership_sharedCheckoutStart_isStart_noStartFolderIsOther() {
        XCTAssertEqual(ReviewTargets.ownership(of: "/P/labs/oneroof", startFolder: "/P/labs/oneroof/app",
                                               worktreeRoot: noWt, repoRoot: repoRoot), .start)
        XCTAssertEqual(ReviewTargets.ownership(of: "/P/_common", startFolder: "/P/labs/oneroof",
                                               worktreeRoot: noWt, repoRoot: repoRoot), .other)
        XCTAssertEqual(ReviewTargets.ownership(of: "/P/_common", startFolder: nil, worktreeRoot: noWt, repoRoot: repoRoot), .other)
    }

    /// The 12-19 case: the session wrote a handoff in _common; launchd's DAST reports landed there after it launched.
    func test_otherRepo_scanReportsAreNotTheSessions_itsOwnFileIs() {
        let changed = ["docs/next-session-handoff/h.txt", "security/reports/2026-12-19T15-00-05Z_dast-daily/a.json"]
        XCTAssertEqual(ReviewTargets.ownPaths(changed, repo: "/P/_common", written: ["/P/_common/docs/next-session-handoff/h.txt"],
                                              ownership: .other), ["docs/next-session-handoff/h.txt"])
        // Nothing written there: nothing uncommitted in that repo is the session's (its commits still count).
        XCTAssertEqual(ReviewTargets.ownPaths(changed, repo: "/P/_common", written: [], ownership: .other), [])
    }

    func test_worktree_everyChangeSinceLaunchCounts() {
        let changed = ["app/a.swift", "docs/b.md"]
        XCTAssertEqual(ReviewTargets.ownPaths(changed, repo: wt, written: [], ownership: .worktree), changed)
    }

    /// A shared checkout the session started in: its own files; everything only when One Roof saw it write nothing.
    func test_sharedStart_ownFilesOnly_unlessNoneSeen() {
        let changed = ["app/mine.swift", "app/another-sessions.swift"]
        XCTAssertEqual(ReviewTargets.ownPaths(changed, repo: "/P/labs/oneroof", written: ["/P/labs/oneroof/app/mine.swift"],
                                              ownership: .start), ["app/mine.swift"])
        XCTAssertEqual(ReviewTargets.ownPaths(changed, repo: "/P/labs/oneroof", written: [], ownership: .start), changed)
        // A file written in another repo does not make this one "seen".
        XCTAssertEqual(ReviewTargets.ownPaths(changed, repo: "/P/labs/oneroof", written: ["/P/_common/x.md"],
                                              ownership: .start), changed)
    }

    func test_writtenPathsAreStandardised_andSiblingRepoPrefixIsNotInside() {
        XCTAssertEqual(ReviewTargets.ownPaths(["a.md"], repo: "/P/_common/", written: ["/P/_common/./a.md"], ownership: .other), ["a.md"])
        XCTAssertEqual(ReviewTargets.ownPaths(["a.md"], repo: "/P/_common", written: ["/P/_common-old/a.md"], ownership: .other), [])
    }

    /// Review R1 #1: a file written in a linked worktree does not make the main checkout "seen".
    func test_sharedStart_writeInLinkedWorktree_doesNotCountForTheCheckout() {
        let changed = ["app/mine.swift", "app/another-sessions.swift"]
        XCTAssertEqual(ReviewTargets.ownPaths(changed, repo: "/P/labs/oneroof", written: [wt + "/a.swift"], ownership: .start), changed)
        XCTAssertEqual(ReviewTargets.ownPaths(changed + [".worktrees/onr-qa-x/a.swift"], repo: "/P/labs/oneroof",
                                              written: [wt + "/a.swift"], ownership: .other), [])
    }

    /// Review R1 #2: the session's worktree was removed after landing; the main checkout stays someone else's.
    func test_removedWorktreeStart_mainCheckoutStaysOther() {
        for start in [wt, wt + "/app"] {
            XCTAssertEqual(ReviewTargets.ownership(of: "/P/labs/oneroof", startFolder: start, worktreeRoot: noWt, repoRoot: repoRoot),
                           .other, start)
        }
    }

    func test_everything_keepsEveryPath() {
        XCTAssertEqual(ReviewTargets.SessionWork.everything.paths(["x", "y"], in: "/P/_common"), ["x", "y"])
    }

    /// The done-when, on a real repo: after a PASS, another process drops an untracked file in a second watched repo →
    /// the session's view of that repo is unchanged (no new round); the session's own new commit still changes it.
    func test_realRepo_foreignUntrackedFile_noChange_ownCommit_changes() throws {
        let fm = FileManager.default
        let dir = (NSTemporaryDirectory() as NSString).appendingPathComponent("onr210-\(UUID().uuidString)")
        let repo = dir + "/common", start = dir + "/start"
        try fm.createDirectory(atPath: repo, withIntermediateDirectories: true)
        try fm.createDirectory(atPath: start, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: dir) }
        @discardableResult func git(_ args: String...) -> String {
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            p.arguments = ["-C", repo, "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false"] + args
            let out = Pipe(); p.standardOutput = out; p.standardError = Pipe()
            try? p.run(); p.waitUntilExit()
            return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        }
        git("init", "-q"); try "x".write(toFile: repo + "/README", atomically: true, encoding: .utf8)
        git("add", "README"); git("commit", "-qm", "init")
        let base = git("rev-parse", "--short", "HEAD").trimmingCharacters(in: .whitespacesAndNewlines)

        let mine = repo + "/notes/handoff.txt"
        try fm.createDirectory(atPath: repo + "/notes", withIntermediateDirectories: true)
        try "my handoff".write(toFile: mine, atomically: true, encoding: .utf8)
        let work = ReviewTargets.SessionWork(startFolder: start, written: [mine])
        func view() -> String {
            let untracked = git("ls-files", "--others", "--exclude-standard").split(separator: "\n").map(String.init)
            let own = work.paths(untracked, in: repo)
            let head = git("rev-parse", "--short", "HEAD").trimmingCharacters(in: .whitespacesAndNewlines)
            let log = head == base ? [] : ReviewDiff.deliverableCommits(
                git("log", "--format=" + ReviewDiff.logFormat, "\(base)..\(head)").split(separator: "\n").map(String.init), keys: ["ONR-210"])
            return ReviewDiff.fingerprint(head: log.joined(separator: "\n"), trackedPatch: "", untracked: own)
        }
        let passed = view()   // the PASS was for this state

        try fm.createDirectory(atPath: repo + "/security/reports/dast-daily", withIntermediateDirectories: true)
        try "{}".write(toFile: repo + "/security/reports/dast-daily/a.json", atomically: true, encoding: .utf8)
        XCTAssertEqual(view(), passed, "a scan's report is not the session's change")

        try "other".write(toFile: repo + "/other.md", atomically: true, encoding: .utf8)
        git("add", "other.md"); git("commit", "-qm", "OTH-1 · [other] another session's commit")
        XCTAssertEqual(view(), passed, "another session's commit is not the session's change")

        git("add", "notes/handoff.txt"); git("commit", "-qm", "ONR-210 · [onr-bugs] my commit")
        XCTAssertNotEqual(view(), passed, "the session's own commit starts a round")
    }
}
