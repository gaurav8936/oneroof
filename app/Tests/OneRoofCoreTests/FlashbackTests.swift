import XCTest
@testable import OneRoofCore

/// LAB-2953 · Flashback: golden days (LAB-2959), drift rules (LAB-2956), the archive's idempotent ingest (LAB-2954),
/// the learnings ledger (LAB-2957), handoff names and the cost cap. Every fixture is synthetic.
final class FlashbackTests: XCTestCase {

    // MARK: Golden days (LAB-2959)

    func test_golden_allDaysPass() {
        for d in FlashbackGoldenDays.all {
            let (_, rep) = FlashbackGoldenDays.run(d)
            XCTAssertTrue(rep.passed, rep.summary)
        }
    }

    func test_golden_releaseDay_namesTheResearchNotesDriftWithAgentAndSession() {
        let (digest, _) = FlashbackGoldenDays.run(FlashbackGoldenDays.releaseDay)
        let drift = digest.items(.drift)
        XCTAssertEqual(drift.count, 1)
        XCTAssertEqual(drift.first?.rule, "docs-folder-forbidden")
        XCTAssertEqual(drift.first?.agent, "kimi")
        XCTAssertTrue(drift.first?.sources.contains { $0.kind == .session && $0.ref == "kimi:session_0001" } ?? false)
        XCTAssertTrue(drift.first?.text.contains("_common/docs/reports/research_notes") ?? false)
        XCTAssertTrue(digest.headlines.contains { $0.hasPrefix("drift.") }, "drift leads the card")
    }

    func test_golden_quietDay_inventsNothing() {
        let (digest, rep) = FlashbackGoldenDays.run(FlashbackGoldenDays.quietDay)
        XCTAssertTrue(rep.passed, rep.summary)
        XCTAssertEqual(digest.items.map(\.section), [.loopsLearned])
        XCTAssertEqual(digest.counts.sessions, 0)
    }

    func test_golden_checkCatchesAnInventedLine() {
        let day = FlashbackGoldenDays.quietDay
        var (digest, _) = FlashbackGoldenDays.run(day)
        digest.items.append(Flashback.Item(id: "made.up", section: .shipped, text: "Released everything",
                                           sources: [Flashback.Source(.tag, ref: "nowhere@v9")]))
        digest.items.append(Flashback.Item(id: "no.source", section: .did, text: "Did a thing", sources: []))
        let rep = FlashbackGolden.check(digest, inputs: day.inputs, expect: day.expect)
        XCTAssertFalse(rep.passed)
        XCTAssertEqual(rep.unsourced, ["no.source"])
        XCTAssertEqual(rep.unresolved, ["made.up → tag:nowhere@v9"])
        XCTAssertEqual(rep.forbiddenFound, ["shipped: released"])
    }

    func test_golden_checkFailsOverTheCostCap() {
        let day = FlashbackGoldenDays.quietDay
        var (digest, _) = FlashbackGoldenDays.run(day)
        digest.model.spentUSD = digest.model.capUSD + 0.01
        XCTAssertFalse(FlashbackGolden.check(digest, inputs: day.inputs, expect: day.expect).passed)
    }

    func test_build_isDeterministic() {
        let a = FlashbackGoldenDays.run(FlashbackGoldenDays.releaseDay).0
        let b = FlashbackGoldenDays.run(FlashbackGoldenDays.releaseDay).0
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.date, "2030-03-10")
    }

    // MARK: Cost cap

    func test_costCap_hardStop() {
        var cap = FlashbackCostCap(capUSD: 0.10)
        XCTAssertTrue(cap.allows(0.06))
        XCTAssertTrue(cap.spend(0.06))
        XCTAssertFalse(cap.allows(0.05), "a call that would pass the cap never starts")
        XCTAssertFalse(cap.spend(0.04))
        XCTAssertTrue(cap.reached)
        XCTAssertFalse(cap.allows(0))
    }

    // MARK: Drift rules (LAB-2956)

    func test_drift_docsFolderOutsideVocabulary() {
        var f = FlashbackDrift.Facts()
        let root = "/p/acme/acme-docs"
        f.docsFolders = [FlashbackDrift.DocsFolder(path: root + "/brainstorms", docsRoot: root, changed: Date()),
                         FlashbackDrift.DocsFolder(path: root + "/runbooks", docsRoot: root, changed: Date()),
                         FlashbackDrift.DocsFolder(path: root + "/projects/x/research-notes", docsRoot: root, changed: Date())]
        let out = FlashbackDrift.detect(f, rules: .init(), projectsRoot: "/p")
        XCTAssertEqual(out.map(\.rule).sorted(), ["docs-folder-forbidden", "docs-folder-outside-vocabulary"])
        XCTAssertEqual(out.first { $0.rule == "docs-folder-outside-vocabulary" }?.subject, "acme/acme-docs/brainstorms")
        XCTAssertEqual(out.first { $0.rule == "docs-folder-forbidden" }?.subject, "acme/acme-docs/projects/x/research-notes")
    }

    func test_drift_commitRules() {
        var f = FlashbackDrift.Facts()
        f.commits = [Flashback.CommitFact(sha: "1", repo: "r", subject: "ABC-1 · [code] ok", at: Date()),
                     Flashback.CommitFact(sha: "2", repo: "r", subject: "Merge pull request #1 from x/develop", at: Date()),
                     Flashback.CommitFact(sha: "3", repo: "r", subject: "wip", at: Date(), files: ["M\tscratchpad/a.md"])]
        let out = FlashbackDrift.detect(f, rules: .init(), projectsRoot: "/p")
        XCTAssertEqual(out.map(\.rule), ["commit-without-key"], "a modified (not added) scratchpad file is not a new commit of it")
        XCTAssertEqual(out.first?.subject, "r@3")
    }

    func test_drift_remoteRule_longestPrefixWinsAndOffWhenEmpty() {
        var f = FlashbackDrift.Facts()
        f.commits = [Flashback.CommitFact(sha: "1", repo: "work/app", subject: "ABC-1 · [c] x", at: Date())]
        f.remotes = [FlashbackDrift.RepoRemote(repo: "work/app", path: "/p/work/app", relPath: "work/app", pushURL: "git@github.com:employer/app.git")]
        XCTAssertTrue(FlashbackDrift.detect(f, rules: .init(), projectsRoot: "/p").isEmpty, "no remotes listed: the rule is off")
        var rules = FlashbackDrift.Rules()
        rules.remotes = [.init(pathPrefix: "", allow: ["github\\.com[:/]me/"]), .init(pathPrefix: "work", allow: ["github\\.com[:/]employer/"])]
        XCTAssertTrue(FlashbackDrift.detect(f, rules: rules, projectsRoot: "/p").isEmpty)
        rules.remotes.removeLast()
        XCTAssertEqual(FlashbackDrift.detect(f, rules: rules, projectsRoot: "/p").map(\.rule), ["push-remote-not-allowed"])
    }

    func test_drift_changelogHeadingMatchesExactVersion() {
        let tag = Flashback.TagFact(name: "v2.1.1", repo: "r", at: Date())
        var f = FlashbackDrift.Facts()
        f.releases = [FlashbackDrift.Release(tag: tag, changelog: "## 2.1.10\n")]
        XCTAssertEqual(FlashbackDrift.detect(f, rules: .init(), projectsRoot: "/p").map(\.rule), ["release-without-changelog"])
        f.releases = [FlashbackDrift.Release(tag: tag, changelog: "## 2.1.1 — 10 Dec\n")]
        XCTAssertTrue(FlashbackDrift.detect(f, rules: .init(), projectsRoot: "/p").isEmpty)
        f.releases = [FlashbackDrift.Release(tag: tag, changelog: nil)]
        XCTAssertTrue(FlashbackDrift.detect(f, rules: .init(), projectsRoot: "/p").isEmpty, "a repo with no CHANGELOG.md is not checked")
    }

    func test_drift_rulesFileRoundTripsAndIsWrittenOnce() throws {
        let dir = NSTemporaryDirectory() + "flashback-rules-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: dir) }
        _ = FlashbackDrift.loadRules(root: dir)
        XCTAssertTrue(FileManager.default.fileExists(atPath: FlashbackDrift.rulesPath(root: dir)))
        var r = FlashbackDrift.Rules(); r.forbiddenDocsFolders = ["junk"]
        try JSONEncoder().encode(r).write(to: URL(fileURLWithPath: FlashbackDrift.rulesPath(root: dir)))
        XCTAssertEqual(FlashbackDrift.loadRules(root: dir).forbiddenDocsFolders, ["junk"])
    }

    // MARK: Archive (LAB-2954)

    func test_archive_ingestIsIdempotentAndKeepsSessionsAfterTheSourceGoes() throws {
        let fm = FileManager.default
        let home = NSTemporaryDirectory() + "flashback-home-\(UUID().uuidString)"
        defer { try? fm.removeItem(atPath: home) }
        let dir = home + "/.claude/projects/-p-acme"
        try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let now = Date()
        let iso = ISO8601DateFormatter()
        let t1 = iso.string(from: now.addingTimeInterval(-600)), t2 = iso.string(from: now.addingTimeInterval(-500))
        let lines = [
            #"{"type":"user","timestamp":"\#(t1)","cwd":"/p/acme/widgets","message":{"role":"user","content":"Fix ACM-5 with key sk-ant-abcdefghijklmnopqrstuvwxyz please"}}"#,   // ae:allow-secret (synthetic fixture)
            #"{"type":"assistant","timestamp":"\#(t2)","message":{"id":"m1","model":"claude-x","usage":{"input_tokens":10,"output_tokens":5},"content":[{"type":"tool_use","name":"Write","input":{"file_path":"/p/acme/widgets/a.swift"}},{"type":"tool_use","name":"Bash","input":{"command":"mkdir -p docs/research_notes && ls"}}]}}"#,
        ]
        let file = dir + "/0000aaaa-bbbb.jsonl"
        try lines.joined(separator: "\n").write(toFile: file, atomically: true, encoding: .utf8)
        let db = home + "/archive.sqlite"
        let a = try FlashbackArchive(path: db)
        let r1 = a.ingest(home: home, days: 7, now: now, projectsRoot: "/p")
        XCTAssertEqual(r1.archived, 1)
        let r2 = a.ingest(home: home, days: 7, now: now, projectsRoot: "/p")
        XCTAssertEqual(r2.read, 0); XCTAssertEqual(r2.skipped, 1)
        XCTAssertEqual(a.count, 1)
        try fm.removeItem(atPath: file)
        let again = try FlashbackArchive(path: db)
        let s = again.sessions(from: now.addingTimeInterval(-3600), to: now)
        XCTAssertEqual(s.count, 1, "kept after the transcript is gone")
        XCTAssertEqual(s.first?.repo, "acme/widgets")
        XCTAssertEqual(s.first?.tickets, ["ACM-5"])
        XCTAssertEqual(s.first?.tokens, 15)
        XCTAssertFalse(s.first?.ask.contains("sk-ant-") ?? true, "secrets are redacted on ingest")
        XCTAssertTrue(s.first?.ask.contains("[redacted:key]") ?? false)
        XCTAssertEqual(s.first?.filesTouched, ["/p/acme/widgets/a.swift", "/p/acme/widgets/docs/research_notes"])
        XCTAssertNil(s.first?.costUSD, "no price table: not priced, never guessed")
    }

    func test_archive_filesWritten_codexAndKimi() {
        let codex = Data(#"{"type":"response_item","payload":{"type":"custom_tool_call","input":"*** Begin Patch\n*** Add File: notes/x.md\n+hi\n*** End Patch"}}"#.utf8)
        XCTAssertEqual(FlashbackArchive.filesWritten(codex, agent: "codex", cwd: "/p/r"), ["/p/r/notes/x.md"])
        let kimi = Data(#"{"type":"context.append_loop_event","event":{"type":"tool.call","name":"WriteFile","args":{},"display":{"kind":"file_io","operation":"write","path":"/p/r/y.md"}}}"#.utf8)
        XCTAssertEqual(FlashbackArchive.filesWritten(kimi, agent: "kimi", cwd: ""), ["/p/r/y.md"])
    }

    func test_observabilityRedactorAndPricesStandIn() {
        let r: FlashbackRedacting = Redactor()
        XCTAssertTrue(r.scrub("key ghp_abcdefghijklmnopqrstuvwxyz12 here").contains("[redacted:"))   // ae:allow-secret (synthetic fixture)
        let p: FlashbackPricing = ModelPrices(table: ["m": ModelPrice(input: 1, output: 2)])
        XCTAssertEqual(p.costUSD(model: "m", tokens: TokenCount(input: 1_000_000, output: 1_000_000)) ?? 0, 3, accuracy: 1e-9)
        XCTAssertNil(p.costUSD(model: "other", tokens: TokenCount(input: 5)))
    }

    func test_redactor() {
        let r = FlashbackBasicRedactor()
        XCTAssertEqual(r.scrub("mail a@b.co with ghp_abcdefghijklmnopqrstuvwxyz12"), "mail [redacted:email] with [redacted:key]")
        XCTAssertEqual(r.scrub("https://u:pw@host/x"), "https://[redacted:url-password]@host/x")   // ae:allow-secret (synthetic fixture)
    }

    // MARK: Learnings (LAB-2957)

    func test_learnings_dedupeAcrossDaysAndCount() {
        var l = FlashbackLearnings.Ledger()
        let d1 = Date(timeIntervalSince1970: 1_900_000_000), d2 = d1.addingTimeInterval(86_400)
        l.record([FlashbackLearnings.gotcha(path: "/g/20300101_lift_deletes_ignored_folder.md", text: "# Lift deletes ignored folders\n\nWrap it.", at: d1, day: "2030-01-01")])
        l.record([FlashbackLearnings.gotcha(path: "/g/20300102_ignored_folder_deleted_by_lift.md", text: "# Lift deletes the ignored folder\n", at: d2, day: "2030-01-02")])
        l.record([FlashbackLearnings.gotcha(path: "/g/20300102_ignored_folder_deleted_by_lift.md", text: "# Lift deletes the ignored folder\n", at: d2, day: "2030-01-02")])
        XCTAssertEqual(l.entries.count, 1, "the same lesson in other words is one entry")
        XCTAssertEqual(l.entries.values.first?.days, ["2030-01-01", "2030-01-02"], "counted once per day")
        XCTAssertEqual(l.recurring().count, 1)
        XCTAssertEqual(l.entries.values.first?.sources.count, 2)
    }

    func test_learnings_loopFailureKeyIgnoresNumbers() {
        let a = Flashback.LoopRunFact(id: "1", loop: "w", title: "Watch", result: "fail", summary: "swap 81% for 12 min", at: Date())
        let b = Flashback.LoopRunFact(id: "2", loop: "w", title: "Watch", result: "fail", summary: "swap 93% for 40 min", at: Date())
        XCTAssertEqual(FlashbackLearnings.loopRun(a, day: "d1").key, FlashbackLearnings.loopRun(b, day: "d2").key)
    }

    func test_learnings_memoryNoteUsesDescription() {
        XCTAssertEqual(FlashbackLearnings.firstParagraph("# T\n\n**Found:** 2030 · **Scope:** x\n\nThe `plist` breaks **twice**.\n"), "The plist breaks twice.")
        let e = FlashbackLearnings.memory(path: "/m/feedback_short_answers.md",
                                          text: "---\nname: short\ndescription: Keep answers short and plain\n---\nbody", at: Date(), day: "d")
        XCTAssertEqual(e.title, "Correction: Keep answers short and plain")
        XCTAssertEqual(e.kind, .agent)
    }

    // MARK: Handoffs and git

    func test_handoffFileName() {
        var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
        let h = FlashbackNightly.handoff(fileName: "2030-03-09_0911_acm-disk-cleanup-done_NEXT-monitor-the-watch_NEXT-owner-reviews-acm-9_NEXT-SESSION-opening-message.txt",
                                         folder: "/h", calendar: utc)
        XCTAssertEqual(h?.did, "Acm disk cleanup done")
        XCTAssertEqual(h?.next, ["Monitor the watch", "Owner reviews acm 9"])
        XCTAssertEqual(h?.at, utc.date(from: DateComponents(year: 2030, month: 3, day: 9, hour: 9, minute: 11)))
        XCTAssertNil(FlashbackNightly.handoff(fileName: "README.md", folder: "/h"))
    }

    func test_parseLog_withFilesAndRefs() {
        let out = "\u{1e}abc1234\u{1f}1900000000\u{1f}ABC-1 · [c] Add x\u{1f}HEAD -> main, tag: v1.0.0\n\nA\tdocs/x.md\nM\tREADME.md\n\u{1e}def5678\u{1f}1900000100\u{1f}Merge pull request #2 from o/develop\u{1f}\n"
        let c = FlashbackNightly.parseLog(out, repo: "o/r", repoPath: "/p/o/r")
        XCTAssertEqual(c.map(\.sha), ["abc1234", "def5678"])
        XCTAssertEqual(c.first?.files, ["A\tdocs/x.md", "M\tREADME.md"])
        XCTAssertEqual(c.first?.branches, ["HEAD -> main", "tag: v1.0.0"])
        XCTAssertTrue(c.last?.isMerge ?? false)
    }

    func test_digest_writeReadAndDates() throws {
        let dir = NSTemporaryDirectory() + "flashback-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let d = FlashbackGoldenDays.run(FlashbackGoldenDays.releaseDay).0
        _ = try Flashback.write(d, root: dir)
        XCTAssertEqual(Flashback.dates(root: dir), ["2030-03-10"])
        XCTAssertEqual(Flashback.read(date: "2030-03-10", root: dir), d)
        XCTAssertEqual(Flashback.latest(root: dir)?.date, "2030-03-10")
    }

    func test_loopSeed_isNightlyAndRunsTheTool() {
        let l = FlashbackLoop.definition(tool: "/Applications/One Roof.app/Contents/MacOS/oneroof-flashback", repoPath: "/p/r")
        XCTAssertEqual(l.id, FlashbackLoop.id)
        XCTAssertEqual(l.trigger, .at(hour: 5, minute: 0))
        XCTAssertEqual(l.check, "'/Applications/One Roof.app/Contents/MacOS/oneroof-flashback' digest")
        XCTAssertEqual(l.limits.maxRounds, 1)
        XCTAssertTrue(FlashbackLoop.needsUpdate(l, tool: "/other/oneroof-flashback"))
        XCTAssertFalse(FlashbackLoop.needsUpdate(l, tool: "/Applications/One Roof.app/Contents/MacOS/oneroof-flashback"))
    }

    func test_restoreKeys() {
        XCTAssertEqual(Flashback.restoreKeys("Lab 2949 machine regression and owner qa", teams: ["LAB"]), "LAB-2949 machine regression and owner qa")
        XCTAssertEqual(Flashback.restoreKeys("Run 10 tiny spots", teams: ["LAB"]), "Run 10 tiny spots", "only teams seen today")
    }

    func test_drift_commitSubjectSkipAndOldRulesFile() throws {
        var f = FlashbackDrift.Facts()
        f.commits = [Flashback.CommitFact(sha: "1", repo: "partner/app", subject: "Their own style (#12)", at: Date()),
                     Flashback.CommitFact(sha: "2", repo: "mine/app", subject: "no key", at: Date())]
        var rules = FlashbackDrift.Rules(); rules.commitSubjectSkip = ["partner"]
        XCTAssertEqual(FlashbackDrift.detect(f, rules: rules, projectsRoot: "/p").map(\.subject), ["mine/app@2"])
        let old = try JSONDecoder().decode(FlashbackDrift.Rules.self, from: Data(#"{"version":1,"forbiddenDocsFolders":["x"]}"#.utf8))
        XCTAssertEqual(old.forbiddenDocsFolders, ["x"])
        XCTAssertEqual(old.commitSubject, FlashbackDrift.Rules().commitSubject, "a missing key keeps its default")
    }

    func test_loopFailuresGroupedPerLoop() {
        var i = Flashback.Inputs(windowStart: Date(timeIntervalSince1970: 0), windowEnd: Date(timeIntervalSince1970: 1000))
        i.loopRuns = (1...3).map { Flashback.LoopRunFact(id: "r\($0)", loop: "w", title: "Watch", result: "fail", summary: "s\($0)", at: Date(timeIntervalSince1970: Double($0))) }
        let d = Flashback.build(i)
        XCTAssertEqual(d.items(.loopsLearned).map(\.text), ["Watch failed 3 times: s3"])
        XCTAssertEqual(d.items(.loopsLearned).first?.sources.count, 3)
        XCTAssertEqual(d.counts.loopFailures, 3)
    }
}
