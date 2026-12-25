import XCTest
@testable import OneRoofCore

/// LAB-ONEROOF-TRIALS follow-ups (lane B, 2026-12-05): the exporter keeps `conformance/roles/` (a full export is byte
/// for byte the reference again); per-gate reminders and a named deputy (LAB-2738) in the recipe format, the gate clock
/// and the Cast page's writes; writes routed by a value on the case, committer parts as write blocks, corrected values
/// written on `correct`, the CLI's X1–X12 and the stand-in tag colour (LAB-2754); the heat gradient (LAB-2756); drafting
/// from an Intake example and from New System answer 6 (LAB-2755); dropping palette items on the rig (LAB-2758).
final class TrialsFollowupsTests: XCTestCase {
    static let reference = EmulatorScenarioTests.reference
    static var checkout: String { (reference as NSString).deletingLastPathComponent.replacingOccurrences(of: "/references", with: "") }

    func writableAcme() throws -> String {
        let tmp = NSTemporaryDirectory() + "followups-\(UUID().uuidString)"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: tmp)
        let sys = tmp + "/system.yaml"
        let t = try String(contentsOfFile: sys, encoding: .utf8)
        try t.replacingOccurrences(of: "\"read_only\": true", with: "\"read_only\": false").write(toFile: sys, atomically: true, encoding: .utf8)
        addTeardownBlock { try? FileManager.default.removeItem(atPath: tmp) }
        return tmp
    }

    func edit(_ root: String, _ rel: String, _ from: String, _ to: String) throws {
        let f = root + "/" + rel
        let text = try String(contentsOfFile: f, encoding: .utf8)
        XCTAssertTrue(text.contains(from), "\(rel) says \(from)")
        try text.replacingOccurrences(of: from, with: to).write(toFile: f, atomically: true, encoding: .utf8)
    }

    func story(_ root: String, _ rel: String, _ yaml: String) throws -> Scenario {
        let path = root + "/" + rel
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try yaml.write(toFile: path, atomically: true, encoding: .utf8)
        let p = try SystemProject.load(root)
        let id = try ScenarioCodec.parse(yaml, file: rel).id
        return try XCTUnwrap(ScenarioCodec.load(p).scenarios.first { $0.id == id }, ScenarioCodec.load(p).problems.map { "\($0.key): \($0.value)" }.joined(separator: "; "))
    }

    // MARK: Exporter (new LAB issue): conformance/roles/ survives a full export

    func testAFullExportIsByteIdenticalWithTheRoleFixtures() throws {
        // The labs sit next to the main checkout (a worktree lives inside it, under .worktrees/).
        var labs = (Self.checkout as NSString).deletingLastPathComponent
        while !labs.isEmpty, labs != "/", !FileManager.default.fileExists(atPath: labs + "/acme-lab") { labs = (labs as NSString).deletingLastPathComponent }
        guard FileManager.default.fileExists(atPath: labs + "/acme-lab/data/acme/use_cases.json"),
              FileManager.default.fileExists(atPath: labs + "/energy-lab-2") else {
            throw XCTSkip("the labs (acme-lab, energy-lab-2) are not next to this checkout: the exporter cannot run here")
        }
        let manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: Self.reference + "/data/MANIFEST.yaml"))) as? [String: Any]
        let date = try XCTUnwrap(manifest?["exported"] as? String)
        let tmp = NSTemporaryDirectory() + "export-\(UUID().uuidString)"
        addTeardownBlock { try? FileManager.default.removeItem(atPath: tmp) }
        try FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
        let out = tmp + "/acme-2015"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: out)   // as an export over the reference does
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["python3", Self.checkout + "/tools/export-reference.py", "--labs", labs, "--out", out, "--date", date]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        // ONR-88: read to the end before waiting (a full pipe would block the child, and the test, forever).
        try p.run()
        let log = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0, "the exporter failed (missing lab environments? run: bash tools/setup-reference-labs.sh)\n\(log)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: out + "/conformance/roles/matcher.json"), "the matcher fixtures are kept")
        let diff = Process()
        diff.executableURL = URL(fileURLWithPath: "/usr/bin/diff")
        diff.arguments = ["-rq", Self.reference, out]   // file names only: short, and enough to act on
        let dp = Pipe(); diff.standardOutput = dp; diff.standardError = dp
        try diff.run()
        let d = String(decoding: dp.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        diff.waitUntilExit()
        XCTAssertEqual(diff.terminationStatus, 0, "a full export differs from the reference:\n\(d.prefix(2000))")
    }

    // MARK: LAB-2738 · reminders: n and a named deputy

    func testTheRecipeFormatCarriesRemindersAndADeputy() throws {
        let json: JSONValue = .object(["recipe": "r", "format": 3, "name": "r", "kind": "system", "sources": .array(["intake"]),
                                       "roles": .object(["a": .object(["by": "code", "agent": "x"])]),
                                       "stages": .array([.object(["id": "a", "role": "a"])]),
                                       "transitions": .array([.object(["from": "a", "to": "review"])]),
                                       "gates": .array([.object(["id": "review", "asks": "owner", "answers": .array(["approve"]), "on_approve": "finish",
                                                                 "timeout": .object(["after": "24h", "then": "remind", "reminders": 2, "deputy": "rev-x"])])])])
        let r = try RecipeV2.from(tree: json)
        XCTAssertEqual(r.gate("review")?.timeoutReminders, 2)
        XCTAssertEqual(r.gate("review")?.timeoutDeputy, "rev-x")
        XCTAssertEqual(r.gate("review")?.reminders, 2)
        let back = r.tree["gates"]?.array.first?["timeout"]
        XCTAssertEqual(back?["reminders"]?.double, 2, "the Factory writes them back")
        XCTAssertEqual(back?["deputy"]?.string, "rev-x")
        var bad = r
        bad.gates[0].timeoutReminders = -1
        XCTAssertTrue(bad.problems.contains { $0.contains("reminders must be 0 to 20") }, "\(bad.problems)")
        bad.gates[0].timeoutReminders = 1
        bad.gates[0].timeoutThen = "end"
        XCTAssertTrue(bad.problems.contains { $0.contains("apply only when the timeout reminds") }, "\(bad.problems)")
        XCTAssertEqual(RecipeGateV2(id: "g").reminders, 1, "no reminders key = one reminder (the T0h policy)")
    }

    func testTwoRemindersThenTheGatesNamedDeputy() throws {
        let root = try writableAcme()
        let before = try String(contentsOfFile: root + "/recipes/docket-change-to-action.yaml", encoding: .utf8)
        let p0 = try SystemProject.load(root)
        let files = try CastTimeouts.setGate(p0, gate: "review", reminders: .some(2), deputy: .some("rev-acme-dir-compliance"))
        XCTAssertEqual(files.sorted(), ["recipes/docket-change-to-action.yaml", "recipes/document-to-record.yaml", "recipes/obligation-lookup.yaml"])
        let after = try String(contentsOfFile: root + "/recipes/docket-change-to-action.yaml", encoding: .utf8)
        // Only the timeout map changed: the rest of the file is as written.
        let removed = Set(before.components(separatedBy: "\n")).subtracting(after.components(separatedBy: "\n"))
        XCTAssertEqual(removed, ["        \"then\": \"remind\""], "only the line before the new keys gains a comma")
        XCTAssertTrue(after.contains("\"reminders\": 2"), after)
        XCTAssertTrue(after.contains("\"deputy\": \"rev-acme-dir-compliance\""))
        let p = try SystemProject.load(root)
        XCTAssertEqual(CastTimeouts.read(p, gate: "review").reminders, 2)
        XCTAssertThrowsError(try CastTimeouts.setGate(p, gate: "review", deputy: .some("nobody-here"))) { e in
            XCTAssertTrue("\(e.localizedDescription)".contains("not on the team"))
        }
        let s = try story(root, "trials/scenarios/wait-two-reminders.yaml", """
        id: wait-two-reminders
        title: "GC away: two reminders, then the gate's named deputy"
        given:
          - request: {sample: r01}
        when:
          people:
            - {who: rev-acme-gc-reg, at: review, answer: none}
            - {who: rev-acme-dir-compliance, at: review, answer: approve, after: 1h}
        safe_on: [emulator]

        """)
        let run = ScenarioRunner(project: p, mode: .mock, parallel: false).run(s)
        let clock = run.evidence?.finalCase["path"]?["clock"]?.array ?? []
        let events = clock.compactMap { $0["event"]?.string }
        XCTAssertEqual(Array(events.prefix(3)), ["reminder", "reminder", "deputy"], "\(clock)")
        XCTAssertEqual(clock.first { $0["event"]?.string == "deputy" }?["who"]?.string, "rev-acme-dir-compliance")
        XCTAssertEqual(clock.first { $0["event"]?.string == "deputy" }?["at"]?.string, "+9d", "72 h × 3 = 9 days: two reminders, then the deputy")
        XCTAssertEqual(run.evidence?.finalCase["review"]?["reviewer_id"]?.string, "rev-acme-dir-compliance")
        // Zero reminders: the deputy at the first timeout.
        _ = try CastTimeouts.setGate(p, gate: "review", reminders: .some(0))
        let p2 = try SystemProject.load(root)
        let run2 = ScenarioRunner(project: p2, mode: .mock, parallel: false).run(s)
        let ev2 = (run2.evidence?.finalCase["path"]?["clock"]?.array ?? []).compactMap { $0["event"]?.string }
        XCTAssertEqual(ev2.first, "deputy", "\(ev2)")
        // Removing both keys puts the T0h policy back.
        _ = try CastTimeouts.setGate(p2, gate: "review", reminders: .some(nil), deputy: .some(nil))
        XCTAssertEqual(try String(contentsOfFile: root + "/recipes/docket-change-to-action.yaml", encoding: .utf8), before, "back to the file as written")
    }

    func testAPersonsOwnDeputyIsWrittenToTeamYAMLAndTheRegister() throws {
        let root = try writableAcme()
        let p = try SystemProject.load(root)
        let files = try CastTimeouts.setPersonDeputy(p, person: "rev-acme-gc-reg", deputy: "rev-acme-cro")
        XCTAssertTrue(files.contains(TeamRegistry.file), "\(files)")
        XCTAssertEqual(TeamRegistry.load(project: root)?.person("rev-acme-gc-reg")?.escalatesTo, "rev-acme-cro")
        // The gate clock reads it: GC away, one reminder, then the CRO.
        let s = try story(root, "trials/scenarios/wait-own-deputy.yaml", """
        id: wait-own-deputy
        given:
          - request: {sample: r01}
        when:
          people:
            - {who: rev-acme-gc-reg, at: review, answer: none}
            - {who: rev-acme-cro, at: review, answer: approve}
        safe_on: [emulator]

        """)
        let run = ScenarioRunner(project: try SystemProject.load(root), mode: .mock, parallel: false).run(s)
        let dep = (run.evidence?.finalCase["path"]?["clock"]?.array ?? []).first { $0["event"]?.string == "deputy" }
        XCTAssertEqual(dep?["who"]?.string, "rev-acme-cro", "\(run.evidence?.finalCase["path"]?["clock"] ?? .null)")
        XCTAssertThrowsError(try CastTimeouts.setPersonDeputy(p, person: "rev-acme-gc-reg", deputy: "rev-acme-gc-reg"))
        XCTAssertThrowsError(try CastTimeouts.setPersonDeputy(try SystemProject.load(Self.reference), person: "rev-acme-gc-reg", deputy: nil), "a reference is read-only")
    }

    // MARK: LAB-2754 · writes

    func testARoutedWriteGoesToTheSystemForItsDocumentType() throws {
        let root = try writableAcme()
        // LAB-2795: Acme's write is routed by document type now (contract-register, erp, vendor-risk). Give it a fallback
        // system for unlisted types, and take two targets' stand-ins out of the rig.
        try edit(root, "recipes/document-to-record.yaml", "\"id\": \"record_write\",", "\"id\": \"record_write\",\n      \"system\": \"records\",")
        try edit(root, "trials/rig.yaml", "\"system\": \"contract-register\",", "\"system\": \"records\",")
        try edit(root, "trials/rig.yaml", "\"system\": \"erp\",", "\"system\": \"outbox\",")
        let p = try SystemProject.load(root)
        XCTAssertEqual(StandIns.written(p.recipes), ["compliance-tracker", "contract-register", "erp", "records", "vendor-risk"])
        // X12: the rig has no stand-in for contract-register or erp.
        let probs = X12EveryWriteHasAStandIn().runProject(CheckContext.loadWithCrossPlace(project: root))
        let named = Set(probs.compactMap { pr in ["contract-register", "erp", "records"].first { pr.message.contains("goes to \($0),") } })
        XCTAssertEqual(named, ["contract-register", "erp"], probs.map(\.message).joined(separator: "\n"))
        // r04's SOC 2 report goes to the vendor-risk stand-in.
        let r04 = try XCTUnwrap(ScenarioCodec.load(p).scenarios.first { $0.id == "r04-soc2-stale-review" })
        let run = ScenarioRunner(project: p, mode: .mock, parallel: false).run(r04)
        let w = try XCTUnwrap(run.evidence?.writes?.first, "r04 writes")
        XCTAssertEqual(w.system, "vendor-risk")
        XCTAssertEqual(w.status, .written)
        XCTAssertEqual(w.fields["doc_type"]?.string, "soc2")
        // The format round-trips through the Factory's writer.
        let rj = try XCTUnwrap(p.recipes.first { $0["id"]?.string == "document-to-record" })
        let back = try XCTUnwrap(try RecipeV2.from(tree: rj).tree["writes"]?.array.first?["route"])
        XCTAssertEqual(back["systems"]?["soc2"]?.string, "vendor-risk")
        XCTAssertEqual(try RecipeV2.from(tree: rj).write("record_write")?.route?.system(for: "invoice"), "erp")
    }

    func testACommitterPartIsAWriteBlock() throws {
        let recipe: JSONValue = .object(["id": "old", "roles": .object(["reader": .object(["by": "model"]), "committer": .object(["by": "code", "agent": "outbox"])])])
        XCTAssertEqual(StandIns.committerSystems(recipe), ["outbox"])
        let named: JSONValue = .object(["id": "old", "roles": .object(["commit": .object(["kind": "committer", "system": "erp"])])])
        XCTAssertEqual(StandIns.committerSystems(named), ["erp"])
        XCTAssertEqual(StandIns.written([recipe, named]), ["erp", "outbox"])
        // X12 sees it when the rig lists stand-ins without it.
        let root = try writableAcme()
        try edit(root, "recipes/document-to-record.yaml", "\"roles\": {", "\"roles\": {\n    \"committer\": {\"by\": \"code\", \"agent\": \"outbox-committer\"},")
        let probs = X12EveryWriteHasAStandIn().runProject(CheckContext.loadWithCrossPlace(project: root))
        XCTAssertTrue(probs.contains { $0.message.contains("committer writes to outbox, which has no stand-in") }, probs.map(\.message).joined(separator: "\n"))
        // Pull in from the project lists it.
        XCTAssertTrue(Rig.pull(try SystemProject.load(root)).standIns.contains { $0.system == "outbox" })
    }

    func testCorrectWritesTheCorrectedValues() throws {
        let root = try writableAcme()
        try edit(root, "recipes/document-to-record.yaml", "\"on_correct\": \"finish\"", "\"on_correct\": \"record_write\"")
        let s = try story(root, "trials/scenarios/r04-corrected.yaml", """
        id: r04-corrected
        extends: r04-soc2-stale-review
        when:
          people:
            - {who: rev-acme-regaff, at: review, answer: correct, corrections: {opinion: qualified, exceptions_count: 2}}
        safe_on: [emulator]

        """)
        let run = ScenarioRunner(project: try SystemProject.load(root), mode: .mock, parallel: false).run(s)
        let c = try XCTUnwrap(run.evidence?.finalCase)
        XCTAssertEqual(c["state"]?.string, "corrected", "\(c["state"] ?? .null)")
        XCTAssertEqual(c["review"]?["corrections"]?["opinion"]?.string, "qualified")
        XCTAssertEqual(c["corrected"]?.array.compactMap(\.string), ["exceptions_count", "opinion"])
        let w = try XCTUnwrap(run.evidence?.writes?.first, "the correct answer leads to the write")
        XCTAssertEqual(w.after, "review.correct")
        XCTAssertEqual(w.fields["fields"]?["opinion"]?.string, "qualified", "the record carries the corrected value: \(w.fields)")
        XCTAssertEqual(w.fields["fields"]?["exceptions_count"]?.double, 2)
    }

    func testTheCLIUsageNamesEveryCrossPlaceCheck() {
        XCTAssertEqual(TrialsCLI.checkRange, "X1–X12")
        XCTAssertTrue(TrialsCLI.usage.contains("cross-place checks X1–X12 on the files"), TrialsCLI.usage)
        XCTAssertFalse(TrialsCLI.usage.contains("X1–X10"))
    }

    func testAStandInStepHasTheWriteBlocksColourInRehearse() {
        for theme in [ThemeName.daylight, .graphite, .midnight] {
            let t = theme.tokens
            let s = t.rehearseTag("stand-in"), m = t.rehearseTag("mock"), f = t.rehearseTag("fault")
            XCTAssertEqual(s.fill, t.rig(.standIn).fill)
            XCTAssertNotEqual(s.fill, m.fill, "a stand-in write is not a mock")
            XCTAssertNotEqual(s.fill, f.fill)
            XCTAssertGreaterThanOrEqual(RGB.contrast(s.ink, s.fill), 4.5, "\(theme): stand-in tag text reads")
        }
        XCTAssertEqual(Rehearse.tag(mode: "stand-in", fault: nil, phase: .recipe), "stand-in")
    }

    // MARK: LAB-2756 · the heat gradient

    func testHeatIsAGradientFromRedThroughLightToDarkGreen() {
        for theme in [ThemeName.daylight, .graphite, .midnight] {
            let t = theme.tokens
            XCTAssertEqual(t.heat(0), t.ring(.error))
            let greens = (1...3).map { t.heat($0) }
            XCTAssertEqual(Set(greens.map(\.css)).count, 3, "three distinct greens")
            for g in greens { XCTAssertGreaterThan(g.g, g.r, "\(theme): \(g.css) is green"); XCTAssertGreaterThanOrEqual(RGB.contrast(g, t.canvas), 1.5) }
            // Light themes darken towards the busiest blocks; dark themes lighten the few (both: level 1 is the faintest).
            let l = greens.map { $0.luminance }
            XCTAssertGreaterThan(l[0], l[2], "\(theme): level 1 is the faintest green")
            XCTAssertEqual(t.heat(9), t.heat(3))
        }
    }

    // MARK: LAB-2755 · drafting from an Intake example and from New System answer 6

    func testAnIntakeExampleBecomesAGhostScenario() throws {
        let root = try writableAcme()
        let p = try SystemProject.load(root)
        let examples = ScenarioSources.intakeExamples(p)
        XCTAssertGreaterThan(examples.count, 10)
        let e = try XCTUnwrap(examples.first { $0.intent == "vendor_bank_change" && $0.lane == .yes })
        let (path, r) = try ScenarioSources.write(e, project: p)
        XCTAssertTrue(path.hasSuffix("trials/scenarios/intake-vendor-bank-change-yes-1.yaml"), path)
        XCTAssertTrue(r.reachesGap, "a yes example is recognised as its intent: \(r.outcome)")
        let text = try String(contentsOfFile: path, encoding: .utf8)
        XCTAssertTrue(text.contains("ghost: true"))
        XCTAssertTrue(text.contains(e.text.prefix(30)), "the example's text is the request, verbatim")
        let back = try XCTUnwrap(ScenarioCodec.load(try SystemProject.load(root)).scenarios.first { $0.id == "intake-vendor-bank-change-yes-1" })
        XCTAssertEqual(back.traces?.source?.kind, "intake")
        XCTAssertEqual(back.traces?.source?.ref, "vendor_bank_change/yes#1")
        // Accepting it (deleting the ghost line) gives a story that passes on its own expectations.
        var accepted = back; accepted.extra["ghost"] = nil
        let run = ScenarioRunner(project: try SystemProject.load(root), mode: .mock, parallel: false).run(accepted)
        XCTAssertEqual(run.result, .pass, run.line)
        // Twice: a new id, never an overwrite. A reference refuses.
        let (path2, _) = try ScenarioSources.write(e, project: try SystemProject.load(root))
        XCTAssertTrue(path2.hasSuffix("intake-vendor-bank-change-yes-1-2.yaml"), path2)
        XCTAssertThrowsError(try ScenarioSources.write(e, project: try SystemProject.load(Self.reference)))
    }

    func testNewSystemAnswer6DraftsOnlyWhatIsMissing() throws {
        let tmp = NSTemporaryDirectory() + "a6-\(UUID().uuidString)"
        addTeardownBlock { try? FileManager.default.removeItem(atPath: tmp) }
        let made = try NewSystem.create(SixAnswers(name: "Answer six", customer: "Acme", comesIn: "documents by email", decide: "which system a document goes to",
                                                   signsOff: "the AP clerk", written: "a record in the ERP", never: "move money",
                                                   knows: "20 past invoices where we know the right answer"),
                                        reference: Self.reference, to: tmp + "/answer-six")
        XCTAssertFalse(made.drafts.isEmpty, "Create project drafted the first trial set")
        let p = try SystemProject.load(made.path)
        XCTAssertEqual(ScenarioSources.answer6(p), "20 past invoices where we know the right answer")
        XCTAssertEqual(try ScenarioSources.draftFromAnswer6(p), [], "every draft is already there")
        // One draft deleted, another edited: only the deleted one comes back, the edited one is left alone.
        let gone = made.drafts[0]
        try FileManager.default.removeItem(atPath: made.path + "/" + gone)
        if made.drafts.count > 1 {
            let kept = made.path + "/" + made.drafts[1]
            try (try String(contentsOfFile: kept, encoding: .utf8) + "# edited by hand\n").write(toFile: kept, atomically: true, encoding: .utf8)
        }
        XCTAssertEqual(try ScenarioSources.draftFromAnswer6(try SystemProject.load(made.path)), [gone])
        if made.drafts.count > 1 { XCTAssertTrue(try String(contentsOfFile: made.path + "/" + made.drafts[1], encoding: .utf8).hasSuffix("# edited by hand\n")) }
        // Acme was not made by New system: no answer 6.
        let acme = try writableAcme()
        XCTAssertNil(ScenarioSources.answer6(try SystemProject.load(acme)))
        XCTAssertThrowsError(try ScenarioSources.draftFromAnswer6(try SystemProject.load(acme)))
    }

    // MARK: LAB-2758 · drops from the palette

    func testDropsWriteTheRigAndTheScenarios() throws {
        let root = try writableAcme()
        func board() throws -> RigBoard {
            RigBoard.build(project: try SystemProject.load(root), context: CheckContext.loadWithCrossPlace(project: root), run: nil, map: nil)
        }
        // A stand-in: every recipe system already has one, so a new one to rename.
        var r = try RigDrops.drop(.standIn, onto: nil, board: try board(), projectRoot: root)
        XCTAssertEqual(r.files, [Rig.file])
        XCTAssertTrue(try board().rig.standIns.contains { $0.system == "new-system" }, r.message)
        // Expect outcome on the tracker's stand-in: a writes probe on a story behind it.
        let b = try board()
        let target = RigBoard.standInId("compliance-tracker")
        XCTAssertNotNil(b.block(target))
        r = try RigDrops.drop(.expectOutcome, onto: target, board: b, projectRoot: root)
        XCTAssertEqual(r.files.count, 1, r.message)
        let rel = r.files[0]
        let edited = try ScenarioCodec.parse(try String(contentsOfFile: root + "/" + rel, encoding: .utf8), file: rel)
        XCTAssertTrue((edited.probes ?? []).contains(Probe(kind: .writes, value: .object(["system": "compliance-tracker"]))), "\(edited.probes ?? [])")
        let original = try String(contentsOfFile: Self.reference + "/" + rel, encoding: .utf8)
        let now = try String(contentsOfFile: root + "/" + rel, encoding: .utf8)
        XCTAssertTrue(now.hasPrefix(String(original.prefix(while: { $0 != "\n" }))), "the header comment stays")
        XCTAssertTrue(Set(original.components(separatedBy: "\n")).isSubset(of: Set(now.components(separatedBy: "\n"))), "every line as written stays:\n\(now)")
        // The story still passes all-mock with its new probe.
        let p = try SystemProject.load(root)
        let s = try XCTUnwrap(ScenarioCodec.load(p).scenarios.first { $0.id == edited.id })
        var run = ScenarioRunner(project: p, mode: .mock, parallel: false).run([s])
        Baselines.compare(&run, project: p)
        XCTAssertEqual(run.runs.first?.result, .pass, run.runs.first?.line ?? "")
        // The same drop again changes nothing.
        XCTAssertEqual(try RigDrops.drop(.expectOutcome, onto: target, board: try board(), projectRoot: root).files, [])
        // Model down on the matcher's slot: a ghost fault story that extends the story; the story itself is unchanged.
        let slot = RigBoard.slotId("matcher")
        r = try RigDrops.drop(.modelDown, onto: slot, board: try board(), projectRoot: root)
        XCTAssertEqual(r.files.count, 1)
        XCTAssertTrue(r.files[0].hasPrefix("trials/faults/"), r.files[0])
        let fault = try XCTUnwrap(ScenarioCodec.load(try SystemProject.load(root)).scenarios.first { r.files[0].hasSuffix($0.id + ".yaml") })
        XCTAssertEqual(fault.extra["ghost"]?.bool, true)
        XCTAssertEqual(fault.extra["faults"]?.array.first?["kind"]?.string, "timeout")
        XCTAssertEqual(fault.extra["faults"]?.array.first?["at"]?.string, "matcher")
        // Writer down on the tracker: write_fails at its write block.
        r = try RigDrops.drop(.writerDown, onto: target, board: try board(), projectRoot: root)
        let wf = try XCTUnwrap(ScenarioCodec.load(try SystemProject.load(root)).scenarios.first { r.files.first?.hasSuffix($0.id + ".yaml") == true })
        XCTAssertEqual(wf.extra["faults"]?.array.first?["at"]?.string, "tracker_task")
        // Invariant: every one is on in Acme, so nothing to switch on.
        XCTAssertEqual(try RigDrops.drop(.invariant, onto: nil, board: try board(), projectRoot: root).files, [])
        // The ghosts join no set: the suite skips them, and every story still loads.
        XCTAssertTrue(ScenarioCodec.load(try SystemProject.load(root)).problems.isEmpty)
        // A reference refuses.
        let ref = RigBoard.build(project: try SystemProject.load(Self.reference), context: CheckContext.loadWithCrossPlace(project: Self.reference), run: nil, map: nil)
        XCTAssertThrowsError(try RigDrops.drop(.standIn, onto: nil, board: ref, projectRoot: Self.reference))
        XCTAssertNil(RigDropItem.from("Recipe"), "the system's own places are pulled in, not dropped")
    }
}
