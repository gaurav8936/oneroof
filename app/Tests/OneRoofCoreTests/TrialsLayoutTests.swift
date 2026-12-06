import XCTest
@testable import OneRoofCore

/// LAB-2693 · Trials T0d · The `trials/` layout and `roof trials migrate` (D87): Acme ships in `trials/`; a project on
/// the old `scenarios/` layout still runs and checks, read-only, with an X10 warning; migrate moves it with `git mv`,
/// faults to `trials/faults/`, `suite.yaml` → `suites.yaml`, ids unchanged, so the baselines still match (13/13,
/// 0 changed), and its files equal the exporter's byte for byte.
final class TrialsLayoutTests: XCTestCase {
    var tmp: String!
    let fm = FileManager.default

    override func setUpWithError() throws {
        tmp = NSTemporaryDirectory() + "trials-layout-\(UUID().uuidString)"
        try fm.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? fm.removeItem(atPath: tmp) }

    struct Result { var code: Int32; var out: [String]; var err: [String]; var all: String { (out + err).joined(separator: "\n") } }

    func cli(_ args: [String]) -> Result {
        var o: [String] = [], e: [String] = []
        let code = TrialsCLI(cwd: tmp, out: { o.append($0) }, err: { e.append($0) }).run(args)
        return Result(code: code, out: o, err: e)
    }

    /// A copy of Acme turned back into the old layout, as a project made before Trials T0d had it (no `code:` lines).
    func legacyCopy(suite: Bool = false) throws -> String {
        let p = tmp + "/acme-old"
        try fm.copyItem(atPath: EmulatorScenarioTests.reference, toPath: p)
        let sys = p + "/system.yaml"   // writable, so only the layout can refuse a write
        try String(contentsOfFile: sys, encoding: .utf8).replacingOccurrences(of: "\"read_only\": true", with: "\"read_only\": false")
            .write(toFile: sys, atomically: true, encoding: .utf8)
        let old = p + "/scenarios"
        try fm.createDirectory(atPath: old, withIntermediateDirectories: true)
        for folder in ["scenarios", "faults"] {
            for n in try fm.contentsOfDirectory(atPath: p + "/trials/" + folder) {
                let text = try String(contentsOfFile: p + "/trials/\(folder)/\(n)", encoding: .utf8)
                let stripped = text.components(separatedBy: "\n").filter { !$0.hasPrefix("code:") }.joined(separator: "\n")
                try stripped.write(toFile: old + "/" + n, atomically: true, encoding: .utf8)
            }
        }
        try fm.moveItem(atPath: p + "/trials/cast.yaml", toPath: old + "/cast.yaml")
        try fm.moveItem(atPath: p + "/trials/.baseline", toPath: old + "/.baseline")
        if suite { try "budget:\n  mock: {seconds: 60}\n".write(toFile: old + "/suite.yaml", atomically: true, encoding: .utf8) }
        try fm.removeItem(atPath: p + "/trials")
        return p
    }

    func files(_ dir: String) -> [String] { TrialsMigration.filesUnder(dir) }

    // MARK: The shipped reference

    func testAcmeShipsInTrialsWithCodesAndFaultsInTheirOwnFolder() throws {
        let ref = EmulatorScenarioTests.reference
        XCTAssertFalse(fm.fileExists(atPath: ref + "/scenarios"))
        XCTAssertEqual(files(ref + "/trials/faults").count, AcmeFacts.faultStories, "Trials T6d: Acme's 14 fault stories")
        XCTAssertEqual(files(ref + "/trials/faults").first, "r01-matcher-times-out.yaml")
        XCTAssertEqual(files(ref + "/trials/scenarios").count, AcmeFacts.stories, "Trials T3g: 31 stories")
        XCTAssertEqual(files(ref + "/trials/.baseline").count, AcmeFacts.total - AcmeFacts.findings.count, "a filed finding is never accepted")
        let p = try SystemProject.load(ref, readOnly: true)
        XCTAssertEqual(TrialsLayout.of(p), .trials)
        let loaded = ScenarioCodec.load(p)
        XCTAssertEqual(loaded.scenarios.count, AcmeFacts.total, loaded.problems.description)
        XCTAssertEqual(loaded.layout, .trials)
        XCTAssertEqual(loaded.scenarios.first { $0.id == "r01-go166-rule-change" }?.extra["code"]?.string, "S-01")
        XCTAssertEqual(loaded.scenarios.first { $0.id == "r01-matcher-times-out" }?.extra["code"]?.string, "F-01")
        XCTAssertEqual(Cast.file(for: p), "trials/cast.yaml")
        XCTAssertEqual(Baselines.folderOf(p), "trials/.baseline")
        XCTAssertEqual(cli(["migrate", "--project", ref, "--dry-run"]).out.first, "oneroof-trials migrate: nothing to move (no scenarios/ folder; the trials live in trials/)")
    }

    func testStoryPathsInBothLayouts() {
        XCTAssertEqual(TrialsLayout.storyLayout("trials/scenarios/a.yaml"), .trials)
        XCTAssertEqual(TrialsLayout.storyLayout("trials/faults/a.yml"), .trials)
        XCTAssertEqual(TrialsLayout.storyLayout("scenarios/a.yaml"), .legacy)
        for not in ["trials/cast.yaml", "trials/suites.yaml", "scenarios/cast.yaml", "scenarios/suite.yaml", "trials/.baseline/a.json",
                    "trials/scenarios/.a.yaml", "trials/scenarios/a.layout.json", "trials/scenarios/a.md", "recipes/a.yaml", "trials/a.yaml"] {
            XCTAssertNil(TrialsLayout.storyLayout(not), not)
        }
    }

    // MARK: The old layout: read, never written

    func testTheOldLayoutStillRunsAndChecksButIsReadOnly() throws {
        let p = try legacyCopy()
        let run = cli(["run", "--project", p])
        XCTAssertEqual(run.code, AcmeFacts.findings.isEmpty ? 0 : 1, run.all)
        XCTAssertTrue(run.out.last?.hasPrefix("Acme 2015 scenarios \(AcmeFacts.score) · \(AcmeFacts.findings.count) failed · 0 changed") ?? false, run.all)
        XCTAssertTrue(run.all.contains("run `roof trials migrate`"), run.all)

        let report = CrossPlaceChecks.run(project: p)
        XCTAssertTrue(report.ok, report.text)
        let w = report.problems.filter { $0.check == "X10" && $0.severity == .warning }
        XCTAssertEqual(w.count, 1, report.text)
        XCTAssertTrue(w.first?.message.contains("roof trials migrate") ?? false)

        let accept = cli(["accept", "r10-payment-refused", "--note", "n", "--project", p])
        XCTAssertEqual(accept.code, 2)
        XCTAssertTrue(accept.all.contains("read-only since Trials T0d"), accept.all)
        let project = try SystemProject.load(p)
        let kept = try XCTUnwrap(try Baselines.load(project, "r10-payment-refused"), "the old baselines are read")
        var other = kept.outcome
        other.usd += 1
        XCTAssertThrowsError(try Baselines.write(project, "r10-payment-refused", outcome: other, note: "n", by: "owner")) {
            XCTAssertTrue("\($0.localizedDescription)".contains("roof trials migrate"), "\($0)")
        }
        let session = try RehearseSession.open(projectRoot: p, recipe: "docket-change-to-action")
        let draft = try session.draft("r01")
        XCTAssertThrowsError(try session.write(draft)) { XCTAssertTrue("\($0)".contains("roof trials migrate"), "\($0)") }
    }

    // MARK: Migrate

    func testMigrateMovesEverythingKeepsIdsAndMatchesTheExporterByteForByte() throws {
        let p = try legacyCopy(suite: true)
        let dry = cli(["migrate", "--project", p, "--dry-run"])
        XCTAssertEqual(dry.code, 0, dry.all)
        XCTAssertTrue(dry.all.contains("scenarios/suite.yaml → trials/suites.yaml"), dry.all)
        XCTAssertTrue(dry.all.contains("scenarios/r01-matcher-times-out.yaml → trials/faults/r01-matcher-times-out.yaml (code F-01)"), dry.all)
        XCTAssertTrue(fm.fileExists(atPath: p + "/scenarios/cast.yaml"), "a dry run moves nothing")

        let r = cli(["migrate", "--project", p, "--no-git"])
        XCTAssertEqual(r.code, 0, r.all)
        XCTAssertFalse(fm.fileExists(atPath: p + "/scenarios"), "the emptied old folder is gone")
        XCTAssertTrue(fm.fileExists(atPath: p + "/trials/suites.yaml"))
        // Trials T2a: an old project has no rig; Pull in from the project writes the one the exporter wrote.
        XCTAssertFalse(fm.fileExists(atPath: p + "/" + Rig.file))
        XCTAssertEqual(cli(["rig", "--project", p, "--pull", "--quiet"]).code, 0)
        let ref = EmulatorScenarioTests.reference
        // Trials T3a: the project's own flat suite file moved and was wrapped into `defaults:` (the reference's trial
        // sets are the exporter's, so that one file is the project's, not the reference's).
        for rel in files(ref + "/trials") where rel != "suites.yaml" {
            XCTAssertEqual(fm.contents(atPath: p + "/trials/" + rel), fm.contents(atPath: ref + "/trials/" + rel), "trials/\(rel) differs from the reference")
        }
        let wrapped = try XCTUnwrap(try TrialSuites.load(try SystemProject.load(p)))
        XCTAssertFalse(wrapped.legacy, "migrate wraps the flat file into defaults:")
        XCTAssertEqual(wrapped.defaults.budget[.mock]?.seconds, 60)
        XCTAssertTrue(wrapped.sets.isEmpty)
        XCTAssertTrue(try String(contentsOfFile: p + "/trials/suites.yaml", encoding: .utf8).contains("\"defaults\""))
        let run = cli(["run", "--project", p])
        XCTAssertEqual(run.code, AcmeFacts.findings.isEmpty ? 0 : 1, run.all)
        XCTAssertTrue(run.out.last?.hasPrefix("Acme 2015 scenarios \(AcmeFacts.score) · \(AcmeFacts.findings.count) failed · 0 changed") ?? false, run.all)
        XCTAssertFalse(run.all.contains("migrate"), "no old-layout note after the move")
        XCTAssertTrue(CrossPlaceChecks.run(project: p).problems.filter { $0.check == "X10" }.isEmpty)
        XCTAssertEqual(cli(["accept", "r10-payment-refused", "--note", "kept", "--project", p, "--by", "rev-acme-gc-reg"]).code, 0, "writable again")
    }

    func testMigrateUsesGitMvSoHistoryFollows() throws {
        let p = try legacyCopy()
        func git(_ args: [String]) -> (Int32, String) { TrialsMigration.git(p, args) }
        guard git(["init", "-q"]).0 == 0 else { throw XCTSkip("no git here") }
        _ = git(["add", "-A"])
        let c = git(["-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "-q", "-m", "old layout"])
        XCTAssertEqual(c.0, 0, c.1)
        let r = cli(["migrate", "--project", p])
        XCTAssertEqual(r.code, 0, r.all)
        let status = git(["status", "--porcelain"]).1.split(separator: "\n").map(String.init)
        // Every story, every baseline (a filed finding has none) and the one other file the move takes: 45 + 45 + 1.
        XCTAssertEqual(status.count, AcmeFacts.total + (AcmeFacts.total - AcmeFacts.findings.count) + 1, status.joined(separator: "\n"))
        XCTAssertTrue(status.allSatisfy { $0.hasPrefix("R") }, "every file is a staged rename: " + status.joined(separator: "\n"))
        XCTAssertTrue(status.contains { $0.hasPrefix("RM") && $0.hasSuffix("trials/faults/r01-matcher-times-out.yaml") }, "renamed, then its code line added")
    }

    func testMigrateRefusesWhenBothFoldersHoldFiles() throws {
        let p = try legacyCopy()
        try fm.createDirectory(atPath: p + "/trials/scenarios", withIntermediateDirectories: true)
        try "id: x\n".write(toFile: p + "/trials/scenarios/x.yaml", atomically: true, encoding: .utf8)
        let r = cli(["migrate", "--project", p])
        XCTAssertEqual(r.code, 1, r.all)
        XCTAssertTrue(r.all.contains("both trials/ and scenarios/ hold files"), r.all)
        XCTAssertTrue(fm.fileExists(atPath: p + "/scenarios/cast.yaml"), "nothing moved")
        // trials/ wins for loading, and X10 says scenarios/ is ignored.
        XCTAssertEqual(ScenarioCodec.load(try SystemProject.load(p)).scenarios.map(\.id), ["x"])
        XCTAssertTrue(CrossPlaceChecks.run(project: p).problems.contains { $0.check == "X10" && $0.message.contains("scenarios/ is ignored") })
    }

    func testWithCodeInsertsTheLineAfterId() {
        XCTAssertEqual(TrialsMigration.withCode("# c\nid: a\ntitle: t\n", "S-01"), "# c\nid: a\ncode: S-01\ntitle: t\n")
        XCTAssertFalse(TrialsMigration.canTakeCode("id: a\ncode: S-09\n"))
        XCTAssertFalse(TrialsMigration.canTakeCode("{\"id\": \"a\"}"))
    }
}
