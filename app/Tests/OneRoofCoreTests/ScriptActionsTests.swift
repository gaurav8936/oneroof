import XCTest
@testable import OneRoofCore

/// LAB-2928 · ⌘K actions from ~/.config/oneroof/actions.
final class ScriptActionsTests: XCTestCase {
    func testHeaderNamesTheActionAndAFileWithoutOneUsesItsName() throws {
        let dir = NSTemporaryDirectory() + "actions-\(UUID().uuidString.prefix(6))"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        func write(_ n: String, _ body: String, exec: Bool) throws {
            let p = dir + "/" + n
            try body.write(toFile: p, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: exec ? 0o755 : 0o644], ofItemAtPath: p)
        }
        try write("pr.sh", "#!/bin/zsh\n# title: Open a PR\n# description: gh pr create --fill\ngh pr create --fill\n", exec: true)
        try write("deploy it.sh", "#!/bin/sh\necho hi\n", exec: true)
        try write("notes.txt", "# title: Not runnable\n", exec: false)
        try write(".hidden", "x", exec: true)
        let all = ScriptActions.load(folder: dir)
        XCTAssertEqual(all.map(\.title), ["deploy it", "Not runnable", "Open a PR"])
        let pr = all.first { $0.title == "Open a PR" }
        XCTAssertEqual(pr?.description, "gh pr create --fill")
        XCTAssertNil(pr?.problem)
        XCTAssertNotNil(all.first { $0.title == "Not runnable" }?.problem, "never run, the fix is shown")
        XCTAssertEqual(ScriptActions.command(all[0]), "'" + dir + "/deploy it.sh'")
    }

    func testMissingFolderIsNoActions() {
        XCTAssertTrue(ScriptActions.load(folder: "/nonexistent/actions").isEmpty)
    }
}
