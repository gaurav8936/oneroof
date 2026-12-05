import XCTest
@testable import OneRoofCore

/// LAB-2630 · V2 F9 · Graph diff and history. The Acme docket's format-2 → format-3 migration read from git history
/// (the real change F0a made), synthetic cases for each kind of change, the overlay's union layout, Ship's text, and
/// the History list from `git log --follow` on a throwaway repository (renames included).
final class GraphDiffTests: XCTestCase {
    static var artifacts: URL {
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/test-artifacts/f9")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    /// A small recipe in the file format (JSON in `.yaml`, D69).
    static func recipe(_ id: String = "t", format: Int? = 3, kind: String = "system", roles: [String: [String: Any]],
                       stages: [[String: Any]], transitions: [[String: Any]] = [], gates: [[String: Any]]? = nil, extra: [String: Any] = [:]) -> Data {
        var o: [String: Any] = ["recipe": id, "kind": kind, "roles": roles, "stages": stages, "transitions": transitions]
        if let format { o["format"] = format }
        if let gates { o["gates"] = gates }
        for (k, v) in extra { o[k] = v }
        return try! JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys])
    }

    static func graph(_ d: Data) throws -> Graph { try RecipeCodec().graph(from: d) }

    static let threeStages: [[String: Any]] = [
        ["id": "a", "role": "a", "inputs": ["x"], "outputs": ["y", "verdict"]],
        ["id": "b", "role": "b", "inputs": ["y"], "outputs": ["z"]],
        ["id": "c", "role": "c", "inputs": ["y"], "outputs": ["z"]],
    ]
    static let threeRoles: [String: [String: Any]] = ["a": ["by": "code"], "b": ["by": "model", "model": "claude-haiku-4-5"], "c": ["by": "code"]]

    // MARK: Acme docket, format 2 → format 3 (git history)

    func testAcmeDocketFormat2To3FromHistory() throws {
        let file = GraphRoundTripTests.recipesDir.appendingPathComponent("docket-change-to-action.yaml")
        let history = RecipeHistory.entries(for: file)
        guard let v2 = history.last(where: { e in
            (RecipeHistory.contents(of: e, near: file)).flatMap { try? JSONValue(data: $0) }.map { $0["format"] == nil } ?? false
        }) else { throw XCTSkip("no git history with the format-2 docket here (a shallow or exported checkout)") }
        let old = try RecipeHistory.graph(at: v2, near: file)
        let new = try Self.graph(Data(contentsOf: file))
        let d = GraphDiff(from: old, to: new)
        let text = d.whatChanged(title: "in docket-change-to-action since \(v2.short)")
        try text.write(to: Self.artifacts.appendingPathComponent("docket-format2-to-3.txt"), atomically: true, encoding: .utf8)

        // Blocks: the same blocks; every stage changed (typed ports, `result` declared last).
        // Trials T0j (LAB-2699) added the post-gate write block since; everything else is the format change.
        XCTAssertEqual(d.addedBlocks.map(\.id), ["tracker_task"])
        XCTAssertEqual(d.removedBlocks.map(\.id), [])
        let stages = ["cutter", "shortlist", "matcher", "guard", "mapper", "checker", "interpreter", "router"]
        XCTAssertEqual(Set(d.changedBlocks.map(\.id)), Set(stages), text)
        XCTAssertEqual(d.changedBlocks.first { $0.id == "guard" }?.fields.map(\.line), ["+ outputs: result: result (ok, escalate)"],
                       "the guard's typed ports were already right (its engine part declared them); only `result` is new")

        // Wires: exactly the ones F0a's notes list.
        XCTAssertEqual(d.removedWires.map(\.id), ["checker>router"])
        XCTAssertEqual(Set(d.addedWires.map(\.id)), ["matcher>review", "interpreter>review", "router>review",
                                                      "review.on_approve", "review.on_correct", "review.on_escalate", "tracker_task>finish"])
        let changed = Dictionary(uniqueKeysWithValues: d.changedWires.map { ($0.id, $0) })
        XCTAssertEqual(Set(changed.keys), ["cutter>shortlist", "shortlist>matcher", "matcher>guard", "guard>mapper", "mapper>checker",
                                           "checker>interpreter", "interpreter>router"], text)
        XCTAssertFalse(changed.values.contains { $0.rewired }, "the migration rewired nothing: \(text)")
        let cs = try XCTUnwrap(changed["cutter>shortlist"]?.condition)
        XCTAssertEqual(cs.removed, ["step: done"])
        XCTAssertEqual(cs.added, ["result = ok"])
        XCTAssertEqual(changed["guard>mapper"]?.condition?.after, ["result ∈ ok · escalate"])
        XCTAssertEqual(changed["guard>mapper"]?.fields.map(\.name), ["says"])
        XCTAssertNil(changed["mapper>checker"]?.fields.first, "only its condition changed")

        // Settings: the format marker.
        XCTAssertEqual(d.settings, [DiffField("format", nil, "3")])

        // Ship's text.
        XCTAssertTrue(text.contains("  - checker.escalate → router."), text)
        XCTAssertTrue(text.contains("  + matcher."), text)
        XCTAssertTrue(text.contains("        - step: done\n        + result = ok"), text)
        XCTAssertTrue(text.contains("  + format: 3"), text)
        XCTAssertTrue(d.summary.hasPrefix("1 block added · 8 blocks changed · 7 wires added · 1 wire removed · 7 wires changed"), d.summary)

        // The reverse diff mirrors it.
        let back = GraphDiff(from: new, to: old)
        XCTAssertEqual(back.addedWires.map(\.id), ["checker>router"])
        XCTAssertEqual(back.removedWires.count, 7)
        XCTAssertEqual(back.settings, [DiffField("format", "3", nil)])
    }

    func testEveryAcmeRecipeDiffsEmptyAgainstItself() throws {
        for name in CanvasFixtures.acmeNames {
            let g = try CanvasFixtures.acme(name)
            let d = GraphDiff(from: g, to: g)
            XCTAssertTrue(d.isEmpty, name)
            XCTAssertEqual(d.summary, "No changes")
            XCTAssertEqual(d.whatChanged(title: "since now"), "What changed since now\nNo changes\n")
        }
    }

    // MARK: Synthetic cases

    func testAddedRemovedChangedBlocksAndTheRoleModel() throws {
        let old = try Self.graph(Self.recipe(roles: Self.threeRoles, stages: Self.threeStages,
                                             transitions: [["id": "a>b", "from": "a", "to": "b"], ["id": "a>c", "from": "a", "to": "c"]]))
        var roles = Self.threeRoles
        roles["b"] = ["by": "model", "model": "claude-sonnet-4-5"]
        roles["d"] = ["by": "code"]
        roles["c"] = nil
        var stages = Array(Self.threeStages.prefix(2))
        stages[1]["procedure"] = "read it twice"
        stages.append(["id": "d", "role": "d", "inputs": ["z"], "outputs": ["w"]])
        let new = try Self.graph(Self.recipe(roles: roles, stages: stages,
                                             transitions: [["id": "a>b", "from": "a", "to": "b"], ["id": "b>d", "from": "b", "to": "d"]]))
        let d = GraphDiff(from: old, to: new)
        XCTAssertEqual(d.addedBlocks.map(\.id), ["d"])
        XCTAssertEqual(d.removedBlocks.map(\.id), ["c"])
        XCTAssertEqual(d.changedBlocks.map(\.id), ["b"])
        XCTAssertEqual(d.changedBlocks[0].fields, [DiffField("procedure", nil, "read it twice"), DiffField("model", "claude-haiku-4-5", "claude-sonnet-4-5")])
        XCTAssertEqual(d.addedWires.map(\.id), ["b>d"])
        XCTAssertEqual(d.removedWires.map(\.id), ["a>c"])
        XCTAssertTrue(d.changedWires.isEmpty)
        XCTAssertEqual(d.mark(block: "d"), .added); XCTAssertEqual(d.mark(block: "c"), .removed)
        XCTAssertEqual(d.mark(block: "b"), .changed); XCTAssertEqual(d.mark(block: "a"), .same)
        XCTAssertEqual(d.mark(wire: "b>d"), .added); XCTAssertEqual(d.mark(wire: "a>c"), .removed); XCTAssertEqual(d.mark(wire: "a>b"), .same)
        XCTAssertEqual(d.summary, "1 block added · 1 block removed · 1 block changed · 1 wire added · 1 wire removed")
    }

    func testRewiredWireKeepsItsIdAndConditionChipsDiff() throws {
        let t: [[String: Any]] = [["id": "go", "from": "a", "to": "b", "when": ["all": [["verdict": "PASS"], ["rounds_left": true]]], "says": "on"]]
        let old = try Self.graph(Self.recipe(roles: Self.threeRoles, stages: Self.threeStages, transitions: t))
        let t2: [[String: Any]] = [["id": "go", "from": "a", "to": "c", "when": ["all": [["verdict": "FAIL"], ["rounds_left": true]]], "says": "on"]]
        let new = try Self.graph(Self.recipe(roles: Self.threeRoles, stages: Self.threeStages, transitions: t2))
        let d = GraphDiff(from: old, to: new)
        XCTAssertTrue(d.addedWires.isEmpty); XCTAssertTrue(d.removedWires.isEmpty)
        let c = try XCTUnwrap(d.changedWires.first)
        XCTAssertEqual(c.id, "go")
        XCTAssertTrue(c.rewired)
        XCTAssertEqual(c.before.to.block, "b"); XCTAssertEqual(c.after.to.block, "c")
        XCTAssertEqual(c.condition?.before, ["verdict = PASS", "rounds left"])
        XCTAssertEqual(c.condition?.removed, ["verdict = PASS"])
        XCTAssertEqual(c.condition?.added, ["verdict = FAIL"])
        XCTAssertEqual(d.mark(wire: "go"), .changed)
        XCTAssertEqual(d.summary, "1 wire rewired")
        let text = d.whatChanged(title: "since v1")
        XCTAssertTrue(text.contains("rewired: a.verdict → b.y  ⇒  a.verdict → c.y"), text)
        XCTAssertTrue(text.contains("condition: verdict = PASS · rounds left → verdict = FAIL · rounds left"), text)
    }

    func testAWireWhoseIdChangedButNotItsEndsIsOneChangedWire() throws {
        // A format-2 file derives ids; a format-3 file names them. Same ends, same source: the same wire.
        let old = try Self.graph(Self.recipe(format: nil, roles: Self.threeRoles, stages: Self.threeStages,
                                             transitions: [["from": "a", "to": "b", "says": "one"]]))
        let new = try Self.graph(Self.recipe(roles: Self.threeRoles, stages: Self.threeStages,
                                             transitions: [["id": "hand-off", "from": "a", "to": "b", "says": "two"]]))
        let d = GraphDiff(from: old, to: new)
        XCTAssertTrue(d.addedWires.isEmpty && d.removedWires.isEmpty)
        XCTAssertEqual(d.changedWires.map(\.id), ["hand-off"])
        XCTAssertEqual(d.changedWires[0].oldId, "a>b")
        XCTAssertEqual(d.changedWires[0].fields, [DiffField("says", "one", "two")])
        XCTAssertTrue(d.whatChanged(title: "").contains("~ hand-off (was a>b)"))
    }

    func testGateAnswersFramesAndSettings() throws {
        let gates: [[String: Any]] = [["id": "review", "answers": ["approve", "reject"], "on_approve": "b", "on_reject": "end"]]
        let old = try Self.graph(Self.recipe(roles: Self.threeRoles, stages: Self.threeStages,
                                             transitions: [["id": "a>review", "from": "a", "to": "review"]], gates: gates,
                                             extra: ["groups": ["g1": ["stages": ["a", "b"]]], "budget": ["minutes": 10], "pattern": "pipeline"]))
        let gates2: [[String: Any]] = [["id": "review", "answers": ["approve", "reject"], "on_approve": "c", "on_reject": "end"]]
        let new = try Self.graph(Self.recipe(roles: Self.threeRoles, stages: Self.threeStages,
                                             transitions: [["id": "a>review", "from": "a", "to": "review"]], gates: gates2,
                                             extra: ["groups": ["g1": ["stages": ["a", "c"]]], "budget": ["minutes": 20], "pattern": "pipeline", "use_case": "x"]))
        let d = GraphDiff(from: old, to: new)
        let w = try XCTUnwrap(d.changedWires.first { $0.id == "review.on_approve" })
        XCTAssertTrue(w.rewired)
        let g1 = try XCTUnwrap(d.changedFrames.first { $0.id == "group:g1" })
        XCTAssertEqual(g1.addedMembers, ["c"]); XCTAssertEqual(g1.removedMembers, ["b"])
        let budget = try XCTUnwrap(d.changedFrames.first { $0.id == "budget" })
        XCTAssertEqual(budget.fields, [DiffField("budget.minutes", "10", "20")])
        XCTAssertEqual(d.settings, [DiffField("use_case", nil, "x")])
        XCTAssertEqual(d.mark(frame: "group:g1"), .changed)
    }

    // MARK: The overlay

    func testOverlayPlacesRemovedBlocksAsGhostsWithoutMovingTheRest() throws {
        let old = try Self.graph(Self.recipe(roles: Self.threeRoles, stages: Self.threeStages,
                                             transitions: [["id": "a>b", "from": "a", "to": "b"], ["id": "a>c", "from": "a", "to": "c"]]))
        let new = try Self.graph(Self.recipe(roles: Self.threeRoles, stages: Array(Self.threeStages.prefix(2)),
                                             transitions: [["id": "a>b", "from": "a", "to": "b"]]))
        let layout = TidyLayout().layout(new)
        let o = DiffOverlay(label: "v1", base: old, current: new, layout: layout)
        XCTAssertEqual(o.graph.blocks.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(o.layout.positions["a"], layout.positions["a"], "current blocks keep their places")
        XCTAssertEqual(o.layout.positions["b"], layout.positions["b"])
        let c = try XCTUnwrap(o.scene.placed("c")), b = try XCTUnwrap(o.scene.placed("b"))
        XCTAssertFalse(c.rect.intersects(b.rect), "the ghost does not sit on a block")
        XCTAssertNotNil(o.scene.curves["a>c"], "the removed wire is drawn to its ghost")
        XCTAssertEqual(o.mark(block: "c"), .removed); XCTAssertEqual(o.mark(wire: "a>c"), .removed)
        XCTAssertEqual(o.announcement, "Compared with v1: 1 block removed · 1 wire removed")
    }

    // MARK: History from git

    private func git(_ dir: URL, _ args: [String]) throws {
        let (rc, out) = Foundations.run(GitDiff.git, ["-C", dir.path, "-c", "user.name=F9 Test", "-c", "user.email=f9@example.invalid",
                                                      "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null"] + args, timeout: 30)
        XCTAssertEqual(rc, 0, "git \(args.joined(separator: " ")): \(out)")
    }

    func testHistoryListsCommitsAcrossARenameAndReadsEachVersion() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("f9-history-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("recipes"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try git(dir, ["init", "-q"])
        let first = dir.appendingPathComponent("recipes/flow.yaml")
        try Self.recipe(roles: Self.threeRoles, stages: Self.threeStages, transitions: [["id": "a>b", "from": "a", "to": "b"]]).write(to: first)
        try git(dir, ["add", "."]); try git(dir, ["commit", "-q", "-m", "first flow"])
        try Self.recipe(roles: Self.threeRoles, stages: Self.threeStages,
                        transitions: [["id": "a>b", "from": "a", "to": "b"], ["id": "a>c", "from": "a", "to": "c"]]).write(to: first)
        try git(dir, ["commit", "-q", "-am", "wire c"])
        try git(dir, ["mv", "recipes/flow.yaml", "recipes/renamed.yaml"])
        try git(dir, ["commit", "-q", "-m", "rename"])
        let now = dir.appendingPathComponent("recipes/renamed.yaml")

        let h = RecipeHistory.entries(for: now)
        XCTAssertEqual(h.map(\.subject), ["rename", "wire c", "first flow"])
        XCTAssertEqual(h.map(\.path), ["recipes/renamed.yaml", "recipes/flow.yaml", "recipes/flow.yaml"])
        XCTAssertEqual(h[0].author, "F9 Test")
        XCTAssertTrue(h[2].title.contains("first flow"))
        let oldest = try RecipeHistory.graph(at: h[2], near: now)
        let d = GraphDiff(from: oldest, to: try Self.graph(Data(contentsOf: now)))
        XCTAssertEqual(d.addedWires.map(\.id), ["a>c"])
        XCTAssertEqual(d.summary, "1 wire added")

        // Not in a repository: no history, no error.
        let loose = FileManager.default.temporaryDirectory.appendingPathComponent("f9-loose-\(UUID().uuidString).yaml")
        try Data("{}".utf8).write(to: loose)
        defer { try? FileManager.default.removeItem(at: loose) }
        XCTAssertEqual(RecipeHistory.entries(for: loose), [])
    }

    func testHistoryParserReadsSubjectsWithSeparatorsAndMissingPaths() {
        let rs = RecipeHistory.recordSep, fs = RecipeHistory.fieldSep
        let out = "\(rs)aaa\(fs)a\(fs)2026-12-04T10:00:00+00:00\(fs)Ann\(fs)fix: a · b\n\nrecipes/x.yaml\n\(rs)bbb\(fs)b\(fs)2026-12-03T10:00:00+00:00\(fs)Bo\(fs)older\n"
        let h = RecipeHistory.parse(out, fallbackPath: "recipes/x.yaml")
        XCTAssertEqual(h.count, 2)
        XCTAssertEqual(h[0].subject, "fix: a · b")
        XCTAssertEqual(h[1].path, "recipes/x.yaml")
        XCTAssertEqual(h[1].title, "b · 2026-12-03 · older")
    }
}
