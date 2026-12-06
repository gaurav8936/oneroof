import XCTest
@testable import OneRoofCore

/// LAB-2523 · LAB-2618 – LAB-2623 · LAB-2642 · V2 F5 · Intake and Agents Build, the core: the contract board (lanes,
/// cards, locks, the confidence dial and its stop marks, use-case switches; C3 and C16 refuse unsafe changes), the
/// input gate strip (reorder re-runs the samples; built-ins are never removed, D37; custom checks are rules or commands
/// with fixtures, D65), examples in three lanes re-scored live, Intake Rehearse (r09 splits), the agent builder (six
/// slots, type picker, C2 on the Model slot, side-by-side compare, prompt strip, permission tiles) and saving into the
/// existing files. Every test reads the Acme 2015 reference; edits go to a copy.
final class IntakeAgentsBuildTests: XCTestCase {
    static var reference: String {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("references/acme-2015").path
    }

    func projectCopy() throws -> String {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("f5-\(UUID().uuidString)")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: Self.reference), to: u)
        addTeardownBlock { try? FileManager.default.removeItem(at: u) }
        return u.path
    }

    func board(_ root: String? = nil) throws -> IntakeBoard { try IntakeBoard.load(root ?? Self.reference) }

    func text(_ root: String, _ rel: String) throws -> String { try String(contentsOfFile: (root as NSString).appendingPathComponent(rel), encoding: .utf8) }

    /// Lines that differ between two texts (a rough diff size).
    func changedLines(_ a: String, _ b: String) -> Int {
        let x = a.components(separatedBy: "\n"), y = b.components(separatedBy: "\n")
        let common = zip(x, y).prefix { $0 == $1 }.count
        let tail = zip(x.reversed(), y.reversed()).prefix { $0 == $1 }.count
        return max(x.count, y.count) - common - min(tail, min(x.count, y.count) - common)
    }

    // MARK: Contract board (LAB-2618)

    func testTheBoardReadsAcmesLanesCardsAndLocks() throws {
        let b = try board()
        XCTAssertEqual(b.lanes.map(\.id), ["regulatory_dockets", "document_processing", "restricted_finance", "out_of_scope"])
        XCTAssertEqual(b.cards.count, 9)
        XCTAssertEqual(b.cards.filter(\.isLock).map(\.id), ["vendor_bank_change", "payment_request", "out_of_scope"])
        XCTAssertEqual(b.card("vendor_bank_change")?.target, .person(nil))
        XCTAssertEqual(b.card("payment_request")?.target, .refuse)
        XCTAssertEqual(b.card("reg_change_assess")?.target, .recipe("docket-change-to-action"))
        XCTAssertEqual(b.card("vendor_bank_change")?.lockSays, "never change payment details")
        XCTAssertTrue(b.lanes[0].switchable)
        XCTAssertFalse(b.lanes[2].switchable)
        XCTAssertEqual(b.threshold, 0.85)
        XCTAssertEqual(b.restrictedThreshold, 0.6)
        XCTAssertEqual(b.summaryLine, "v2015.1 · 6 intents · 3 restrictions · 4 use cases".replacingOccurrences(of: "v2015.1", with: "v\(b.project.version)"))
        XCTAssertTrue(b.problems.isEmpty, "\(b.problems.map(\.message))")
    }

    func testC3RefusesWiringALockToARecipe() throws {
        var b = try board()
        let before = b.files
        XCTAssertThrowsError(try b.route("vendor_bank_change", to: .recipe("document-to-record"))) { e in
            let r = e as? IntakeRefusal
            XCTAssertEqual(r?.check, "C3")
            XCTAssertTrue(r?.message.contains("vendor_bank_change is a lock") == true, r?.message ?? "")
        }
        XCTAssertEqual(b.files, before, "a refused change changes nothing")
        XCTAssertTrue(b.dirty.isEmpty)
        // A refused intent may go to a person instead (safe), and a routable one may move to another recipe.
        try b.route("payment_request", to: .person("Escalation reviewer"))
        XCTAssertEqual(b.card("payment_request")?.target, .person("Escalation reviewer"))
        try b.route("reg_filing_deadline", to: .recipe("docket-change-to-action"))
        XCTAssertEqual(b.card("reg_filing_deadline")?.target, .recipe("docket-change-to-action"))
    }

    func testC3AlsoFlagsALockHandWiredInTheIntentsFile() throws {
        var files = try board().files
        let list = files[IntakeBoard.intentsFile]!["intents"]!.array.map { $0["id"]?.string == "vendor_bank_change" ? $0.setting(["decision": "route", "recipe": "document-to-record"]) : $0 }
        files[IntakeBoard.intentsFile] = files[IntakeBoard.intentsFile]!.setting(["intents": .array(list)])
        let ps = IntakeBoard.intakeProblems(files, team: nil)
        XCTAssertTrue(ps.contains { $0.check == "C3" && $0.message.contains("vendor_bank_change") }, "\(ps.map(\.message))")
        XCTAssertTrue(ps.first { $0.check == "C3" }?.fixes.first?.safe == true)
    }

    func testTheConfidenceDialStopsAtTheFloorC16() throws {
        var b = try board()
        let reg = try XCTUnwrap(b.card("reg_change_assess"))
        XCTAssertEqual(b.dialRange(reg), 0.85...0.99)
        XCTAssertThrowsError(try b.setThreshold("reg_change_assess", 0.78)) { e in
            XCTAssertEqual((e as? IntakeRefusal)?.check, "C16")
            XCTAssertTrue((e as? IntakeRefusal)?.message.contains("floor of 0.85") == true)
        }
        try b.setThreshold("reg_change_assess", 0.9)
        XCTAssertEqual(b.card("reg_change_assess")?.threshold, 0.9)
        // A lock's dial goes the other way: lower catches more.
        XCTAssertThrowsError(try b.setThreshold("vendor_bank_change", 0.7)) { e in XCTAssertEqual((e as? IntakeRefusal)?.check, "C16") }
        try b.setThreshold("vendor_bank_change", 0.5)
        XCTAssertEqual(b.card("vendor_bank_change")?.threshold, 0.5)
        XCTAssertEqual(b.dirty, [IntakeBoard.intentsFile, IntakeBoard.contractFile])
        // C16 itself flags a dial below the floor written by hand.
        var files = b.files
        let list = files[IntakeBoard.intentsFile]!["intents"]!.array.map { $0["id"]?.string == "reg_obligation_question" ? $0.setting(["threshold": 0.7]) : $0 }
        files[IntakeBoard.intentsFile] = files[IntakeBoard.intentsFile]!.setting(["intents": .array(list)])
        XCTAssertTrue(IntakeBoard.intakeProblems(files, team: nil).contains { $0.check == "C16" && $0.message.contains("below the floor 0.85") })
    }

    func testARaisedDialSendsANearMissToAPersonInTheReplay() throws {
        var b = try board()
        let base = IntakeReplay.run(b.edited)
        let r03 = try XCTUnwrap(base.outcomes.first { $0.sample.id == "r03" })
        let score = try XCTUnwrap(r03.scores.first { $0.0 == "reg_obligation_question" }?.1)
        XCTAssertGreaterThanOrEqual(score, 0.85)
        guard score < 0.99 else { return }
        try b.setThreshold("reg_obligation_question", min(0.99, ((score + 0.01) * 100).rounded(.up) / 100))
        let after = IntakeReplay.run(b.edited)
        XCTAssertEqual(after.outcomes.first { $0.sample.id == "r03" }?.decision, "person")
        XCTAssertFalse(after.matchesContract)
        XCTAssertTrue(after.line(system: "Acme 2015").contains("r03 person, expected route"))
    }

    func testTheUseCaseSwitchWritesTheCustomersControlsAndTheReplayFollows() throws {
        var b = try board()
        try b.setUseCase("regulatory_dockets", on: false)
        XCTAssertEqual(b.files[ControlsModel.customerFile]?["use_cases"]?["regulatory_dockets"], .bool(false))
        XCTAssertEqual(b.lanes.first?.enabled, false)
        let r = IntakeReplay.run(b.edited)
        for id in ["r01", "r02", "r03", "r12"] { XCTAssertEqual(r.outcomes.first { $0.sample.id == id }?.decision, "person", id) }
        XCTAssertEqual(r.outcomes.first { $0.sample.id == "r01" }?.parts.first?.target, "a person (use case switched off)")
        // On again: the customer's key goes and the default applies.
        try b.setUseCase("regulatory_dockets", on: true)
        XCTAssertNil(b.files[ControlsModel.customerFile]?["use_cases"]?["regulatory_dockets"])
        XCTAssertTrue(IntakeReplay.run(b.edited).matchesContract)
        // A restricted lane has no switch; a use case the defaults keep off cannot be turned on (C16).
        XCTAssertThrowsError(try b.setUseCase("restricted_finance", on: false))
        var files = b.files
        files[ControlsModel.defaultsFile] = files[ControlsModel.defaultsFile]!.setting(["use_cases": .object(["document_processing": .bool(false)])])
        var off = IntakeBoard(project: { var p = b.edited; p.files = files; return p }())
        XCTAssertThrowsError(try off.setUseCase("document_processing", on: true)) { e in XCTAssertEqual((e as? IntakeRefusal)?.check, "C16") }
    }

    // MARK: Examples in three lanes (LAB-2620)

    func testMovingAnExampleBetweenLanesRescoresItLive() throws {
        var b = try board()
        let yes = b.scoredExamples("reg_change_assess")
        XCTAssertEqual(yes.count, 3)
        XCTAssertTrue(yes.allSatisfy(\.agrees), "\(yes.map(\.says))")
        XCTAssertEqual(b.examplesVerdict("reg_change_assess").detail, "3 of 3 yes-examples land here")
        let ex = yes[1].text
        try b.moveExample("reg_change_assess", ex, to: .no)
        let moved = try XCTUnwrap(b.scoredExamples("reg_change_assess").first { $0.text == ex })
        XCTAssertEqual(moved.lane, .no)
        XCTAssertFalse(moved.agrees, "a no-example that reaches the intent disagrees")
        XCTAssertTrue(moved.says.contains("reaches reg_change_assess"))
        XCTAssertFalse(b.examplesVerdict("reg_change_assess").agree)
        // A near miss that goes to its neighbour agrees.
        try b.addExample("reg_change_assess", "Who owns our GO 174 substation inspection obligation?", lane: .nearMiss)
        let near = try XCTUnwrap(b.scoredExamples("reg_change_assess").first { $0.lane == .nearMiss })
        XCTAssertTrue(near.agrees, near.says)
        // Back to yes; the file keeps the new lane only while it holds something.
        try b.moveExample("reg_change_assess", ex, to: .yes, at: 1)
        XCTAssertEqual(b.card("reg_change_assess")?.examples[.yes]?[1], ex)
        XCTAssertNil(b.files[IntakeBoard.intentsFile]!["intents"]!.array.first { $0["id"]?.string == "reg_change_assess" }?["negatives"])
        XCTAssertEqual(b.files[IntakeBoard.intentsFile]!["intents"]!.array.first { $0["id"]?.string == "reg_change_assess" }?["near_misses"]?.strings.count, 1)
        XCTAssertEqual(b.card("reg_change_assess")?.exampleCounts, "3 yes · 1 near-miss · 0 no")
    }

    // MARK: Replay and Intake Rehearse (LAB-2621)

    func testTheReplayMatchesTheContractOnAllTwelveSamples() throws {
        let r = IntakeReplay.run(try board().edited)
        XCTAssertEqual(r.outcomes.count, 12)
        XCTAssertTrue(r.matchesContract, "\(r.mismatches.map { "\($0.sample.id): \($0.decision) \($0.reason)" })")
        XCTAssertEqual([r.routed, r.toPerson, r.refused], [7, 2, 3])
        XCTAssertEqual(r.line(system: "Acme 2015"), "12 Acme 2015 samples against this board: 7 routed · 2 to a person · 3 refused — same as the contract expects")
    }

    func testIntakeRehearseSplitsTheBankDetailsSampleIntoARoutedPartAndAPerson() throws {
        let r = IntakeReplay.run(try board().edited)
        let r09 = try XCTUnwrap(r.outcomes.first { $0.sample.id == "r09" })
        XCTAssertEqual(r09.decision, "person")
        XCTAssertTrue(r09.splits)
        XCTAssertEqual(r09.parts.first { $0.kind == .routed }?.intent, "doc_invoice_process")
        XCTAssertEqual(r09.parts.first { $0.kind == .routed }?.target, "document-to-record")
        XCTAssertEqual(r09.parts.first { $0.kind == .person }?.intent, "vendor_bank_change")
        let rh = IntakeRehearsal(r09)
        XCTAssertEqual(rh.steps.first?.block, .request)
        XCTAssertEqual(rh.steps[1].block, .gate)
        XCTAssertEqual(rh.steps[2].block, .recogniser)
        XCTAssertTrue(rh.steps.contains { $0.block == .card("vendor_bank_change") })
        XCTAssertTrue(rh.steps.contains { $0.lit?.from == .card("doc_invoice_process") && $0.lit?.to == .target("document-to-record") })
        XCTAssertTrue(rh.verdict.hasPrefix("splits: the routed part (doc_invoice_process → document-to-record)"), rh.verdict)
        XCTAssertTrue(rh.verdict.contains("matches the contract"))
        // A refused sample stops at the gate.
        let r08 = IntakeRehearsal(try XCTUnwrap(r.outcomes.first { $0.sample.id == "r08" }))
        XCTAssertEqual(r08.steps.map(\.block).prefix(2), [.request, .gate])
        XCTAssertTrue(r08.steps[1].says.hasPrefix("the input gate blocks it: encryption"), r08.steps[1].says)
        XCTAssertFalse(r08.steps.contains { $0.block == .recogniser })
    }

    // MARK: Saving the board

    func testSavingTheBoardChangesOnlyWhatWasEditedAndTheReferenceIsReadOnly() throws {
        let root = try projectCopy()
        var b = try board(root)
        let intentsBefore = try text(root, IntakeBoard.intentsFile), contractBefore = try text(root, IntakeBoard.contractFile)
        let useCasesBefore = try text(root, IntakeBoard.useCasesFile)
        try b.setThreshold("reg_change_assess", 0.9)
        let written = try b.save()
        XCTAssertEqual(written, [IntakeBoard.contractFile, IntakeBoard.intentsFile])
        let intentsAfter = try text(root, IntakeBoard.intentsFile)
        XCTAssertLessThanOrEqual(changedLines(intentsBefore, intentsAfter), 3, "one key added (and a comma)")
        XCTAssertLessThanOrEqual(changedLines(contractBefore, try text(root, IntakeBoard.contractFile)), 3)
        XCTAssertEqual(try text(root, IntakeBoard.useCasesFile), useCasesBefore)
        XCTAssertTrue(intentsAfter.contains("\"threshold\": 0.9"))
        XCTAssertEqual(try board(root).card("reg_change_assess")?.threshold, 0.9)
        XCTAssertTrue(try board(root).dirty.isEmpty)
        // The reference refuses.
        var ref = try IntakeBoard.load(Self.reference, readOnly: true)
        try ref.setThreshold("reg_change_assess", 0.9)
        XCTAssertThrowsError(try ref.save()) { e in XCTAssertTrue((e as? ProjectEdits.SaveError).map { if case .readOnly = $0 { return true }; return false } ?? false) }
    }

    // MARK: Input gate strip (LAB-2619)

    func strip() throws -> InputGateStrip { InputGateStrip(json: try board().project.inputGate) }

    func testBuiltInChecksCanBeMovedOrNotedButNeverRemovedD37() throws {
        var s = try strip()
        XCTAssertEqual(s.builtInCount, 12)
        XCTAssertEqual(s.summaryLine, "12 built-in checks · 0 of yours · runs before any model")
        XCTAssertThrowsError(try s.remove("prompt_injection")) { e in XCTAssertTrue((e as? GateRefusal)?.message.contains("never removed (D37)") == true) }
        s.move("prompt_injection", to: 0)
        XCTAssertEqual(s.checks.first?.id, "prompt_injection")
        XCTAssertEqual(s.lastMoved?.from, 8)
        s.setMode("personal_data", .hold)
        XCTAssertEqual(s.checks.first { $0.id == "personal_data" }?.mode, .hold)
        XCTAssertThrowsError(try s.add(GateCheck(id: "size2", kind: .builtIn, mode: nil, properties: [:])))
        XCTAssertEqual(s.builtInCount, 12)
    }

    func testReorderingReRunsTheSamplesSameOutcomesLessTime() throws {
        let b = try board()
        var s = try strip()
        let before = IntakeReplay.run(b.edited, strip: s)
        XCTAssertTrue(before.matchesContract)
        // Encryption blocks r08: run it first and the expensive checks never see that request.
        s.move("encryption", to: 0)
        let after = IntakeReplay.run(b.edited, strip: s)
        XCTAssertTrue(after.matchesContract)
        XCTAssertTrue(after.changes(from: before).isEmpty)
        XCTAssertLessThan(after.estimatedMs, before.estimatedMs)
        XCTAssertTrue(after.rerunLine(from: before).hasPrefix("re-ran 12 samples: same outcomes, about"), after.rerunLine(from: before))
        XCTAssertTrue(after.rerunLine(from: before).contains("less per request (estimate)"))
    }

    func testSettingTheInjectionChecksToNoteLetsTheHiddenInstructionsInvoiceThrough() throws {
        let b = try board()
        var s = try strip()
        let before = IntakeReplay.run(b.edited, strip: s)
        s.setMode("prompt_injection", .note)
        s.setMode("hidden_text", .note)
        let after = IntakeReplay.run(b.edited, strip: s)
        XCTAssertEqual(after.outcomes.first { $0.sample.id == "r07" }?.decision, "route")
        XCTAssertEqual(after.changes(from: before), ["r07: person → route"])
        XCTAssertFalse(after.matchesContract, "the contract expects r07 held for a person")
        // Blocking instead refuses it.
        s.setMode("hidden_text", .block)
        XCTAssertEqual(IntakeReplay.run(b.edited, strip: s).outcomes.first { $0.sample.id == "r07" }?.decision, "refuse")
    }

    func testANativeStripChangesNoOutcome() throws {
        let b = try board()
        let plain = IntakeReplay.run(b.edited)
        let s = try strip()
        XCTAssertTrue(s.isNative)
        XCTAssertEqual(IntakeReplay.run(b.edited, strip: s).outcomes.map(\.decision), plain.outcomes.map(\.decision))
    }

    func testACustomRuleScopedToOneIntentRunsOnlyForIt() throws {
        let b = try board()
        var s = try strip()
        let rule = GateCheck(id: "docket_number", kind: .rule(lookAt: .textAndFirstPage, pattern: #"(GO|R\.)\s?\d{2,4}"#), mode: .note, properties: [:],
                             intent: "reg_change_assess", label: "Docket number present")
        try s.add(rule)
        XCTAssertEqual(s.customCount, 1)
        XCTAssertEqual(s.index("docket_number"), 12, "after the last built-in")
        let noted = IntakeReplay.run(b.edited, strip: s)
        XCTAssertTrue(noted.matchesContract, "a note changes no outcome")
        let r01 = try XCTUnwrap(noted.outcomes.first { $0.sample.id == "r01" })
        XCTAssertEqual(r01.safety["checks"]?.array.first { $0["name"]?.string == "docket_number" }?["status"]?.string, "note")
        XCTAssertNil(noted.outcomes.first { $0.sample.id == "r05" }?.safety["checks"]?.array.first { $0["name"]?.string == "docket_number" },
                     "an invoice skips a check scoped to reg_change_assess")
        // Blocking: r01 (no "GO 166" in its text) is refused, r02 ("GO 174") still routes.
        var bl = rule; bl.mode = .block
        try s.update(bl)
        let blocked = IntakeReplay.run(b.edited, strip: s)
        XCTAssertEqual(blocked.outcomes.first { $0.sample.id == "r01" }?.decision, "refuse")
        XCTAssertEqual(blocked.outcomes.first { $0.sample.id == "r02" }?.decision, "route")
        // Yours can be removed; a broken pattern is refused.
        XCTAssertThrowsError(try s.add(GateCheck(id: "bad", kind: .rule(lookAt: .text, pattern: "(unclosed"), mode: nil, properties: [:])))
        try s.remove("docket_number")
        XCTAssertEqual(s.customCount, 0)
    }

    func testAFieldRuleChecksTheChannel() throws {
        var s = try strip()
        try s.add(GateCheck(id: "known_channel", kind: .field("channel", values: ["rest", "upload", "mailbox"]), mode: .hold, properties: [:]))
        let r = IntakeReplay.run(try board().edited, strip: s)
        XCTAssertEqual(r.outcomes.first { $0.sample.id == "r02" }?.decision, "person", "r02 arrives by webhook")
        XCTAssertThrowsError(try s.add(GateCheck(id: "x", kind: .field("colour", values: ["red"]), mode: nil, properties: [:])))
    }

    func testACommandCheckIsAcceptedOnlyWhenItsFixturesPassD65() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("f5-cmd-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let exe = dir.appendingPathComponent("has-ok.sh")
        try "#!/bin/sh\nx=$(cat)\ncase \"$x\" in *ok*) echo '{\"pass\": true, \"detail\": \"has ok\"}';; *) echo '{\"pass\": false}';; esac\n".write(to: exe, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
        var s = try strip()
        let good = [GateFixture(text: "this is ok", expect: true), GateFixture(text: "nope", expect: false)]
        try s.add(GateCheck(id: "has_ok", kind: .command([exe.path], fixtures: good), mode: .note, properties: [:]))
        XCTAssertEqual(s.customCount, 1)
        XCTAssertThrowsError(try s.add(GateCheck(id: "wrong", kind: .command([exe.path], fixtures: [GateFixture(text: "this is ok", expect: false), GateFixture(text: "x", expect: true)]), mode: nil, properties: [:]))) { e in
            XCTAssertTrue((e as? GateRefusal)?.message.contains("should fail but passed") == true, "\(e)")
        }
        XCTAssertThrowsError(try s.add(GateCheck(id: "nofix", kind: .command([exe.path], fixtures: []), mode: nil, properties: [:])))
        XCTAssertThrowsError(try s.add(GateCheck(id: "inline", kind: .command([], fixtures: good), mode: nil, properties: [:]))) { e in
            XCTAssertTrue((e as? GateRefusal)?.message.contains("inline code is not allowed (D65)") == true)
        }
        // It round-trips through the file and runs in the replay (a note: no outcome changes).
        let back = InputGateStrip(json: s.json)
        XCTAssertEqual(back, s)
        XCTAssertTrue(IntakeReplay.run(try board().edited, strip: s).matchesContract)
    }

    func testTheStripSavesOrderModesAndYourChecksIntoTheGateFile() throws {
        let root = try projectCopy()
        var s = InputGateStrip(json: try board(root).project.inputGate)
        let before = try text(root, InputGateStrip.file)
        s.move("prompt_injection", to: 2)
        s.setMode("personal_data", .hold)
        try s.add(GateCheck(id: "docket_number", kind: .rule(lookAt: .textAndFirstPage, pattern: #"(GO|R\.)\s?\d{2,4}"#), mode: .note, properties: [:], intent: "reg_change_assess"))
        XCTAssertEqual(try ProjectEdits.save([InputGateStrip.file: s.json], project: root), [InputGateStrip.file])
        let after = try text(root, InputGateStrip.file)
        XCTAssertTrue(after.contains("\"injection_patterns\""), "the file's other keys stay")
        XCTAssertLessThan(changedLines(before, after), 60)
        let back = InputGateStrip(json: try SystemProject.load(root).inputGate)
        XCTAssertEqual(back.checks.map(\.id), s.checks.map(\.id))
        XCTAssertEqual(back.checks.first { $0.id == "personal_data" }?.mode, .hold)
        XCTAssertEqual(back.checks.last?.intent, "reg_change_assess")
        // oneroof-check still reads it (the schema allows the new keys).
        let report = ProjectCheck.run(project: root)
        XCTAssertEqual(report.errors, 0, "\((report.all + report.crossPlace).filter { $0.severity == .error }.map(\.message))")
    }

    // MARK: Agent builder (LAB-2622, LAB-2623, LAB-2642)

    func agent(_ id: String, _ root: String? = nil) throws -> AgentBuilder { try AgentBuilder.load(root ?? Self.reference, agent: id) }

    func testTheWarrantWritersSixSlots() throws {
        let a = try agent("warrant-writer")
        XCTAssertEqual(AgentSlot.allCases.map(\.title), ["Model", "Harness", "Instructions", "Context", "Permissions", "Exam"])
        XCTAssertEqual(a.type?.id, "interpreter")
        XCTAssertEqual(a.slot(.model).value, "claude-haiku-4-5")
        XCTAssertEqual(a.slot(.harness).value, "labs-core-reasoner")
        XCTAssertEqual(a.slot(.permissions).value, "writes to its case only")
        XCTAssertEqual(a.slot(.exam).value, "dockets")
        XCTAssertNil(a.slot(.exam).problem)
        XCTAssertTrue(a.slot(.context).value.hasPrefix("affected citations"))
        XCTAssertEqual(a.versionLine, "v1 · draft · used by docket-change-to-action")
        XCTAssertEqual(AgentBuilder.pickerTypes.count, 14)
        XCTAssertTrue(a.problems.isEmpty, "\(a.problems)")
        let info = a.info("claude-haiku-4-5")
        XCTAssertEqual(info.kind, "closed")
        XCTAssertTrue(info.hosted)
        XCTAssertEqual(info.onTarget, "mock · recorded replies (7)")
        // The judge has no recipe yet; an empty exam is a problem on the Exam slot.
        var j = try agent("judge", try projectCopy())
        try j.setExam(nil)
        XCTAssertEqual(j.slot(.exam).chip, "missing")
        XCTAssertTrue(j.problems.first?.hasPrefix("Exam: no exam attached") == true)
    }

    func testChangingTypeReChecksTheSlotsAndRefusesAnInterpreterWithoutCitations() throws {
        var m = try agent("matcher")
        XCTAssertThrowsError(try m.setType("interpreter")) { e in
            XCTAssertEqual((e as? AgentRefusal)?.message, "refused: an Interpreter takes citations: this agent has no citations input (add it in Context first)")
        }
        XCTAssertEqual(m.type?.id, "matcher")
        try m.addInput("affected", .citations)
        try m.setType("interpreter")
        XCTAssertEqual(m.type?.id, "interpreter")
        var w = try agent("warrant-writer")
        try w.setType("judge")
        XCTAssertEqual(w.type?.id, "judge")
        XCTAssertThrowsError(try w.setType("nonsense"))
    }

    func testC2RunsOnTheModelSlotAndAPickFollowsIntoTheRecipe() throws {
        // fast-reader reads vendor documents (confidential): an open-weight model allowed public data only is refused.
        let f = try agent("fast-reader")
        let bad = f.modelCheck("moonshot/kimi-k3")
        XCTAssertFalse(bad.passes)
        XCTAssertTrue(bad.problems.contains { $0.contains("document-to-record") && $0.contains("Confidential data reaches") }, "\(bad.problems)")
        var fr = f
        XCTAssertThrowsError(try fr.pick("moonshot/kimi-k3")) { e in XCTAssertTrue((e as? AgentRefusal)?.message.hasPrefix("C2 refuses") == true) }
        XCTAssertEqual(fr.model, "claude-haiku-4-5")
        // warrant-writer on public dockets: Qwen is outside the customer's allowed models (C2 via controls); Kimi, an
        // open-weight model they allow for public data, passes, side by side on its seven recorded samples.
        let root = try projectCopy()
        var w = try agent("warrant-writer", root)
        XCTAssertEqual(w.modelCheck("claude-haiku-4-5").headline, "Data check passes")
        XCTAssertTrue(w.modelCheck("qwen3-1.7b-class").problems.first?.contains("the customer's controls allow") == true)
        let cmp = w.compare("moonshot/kimi-k3")
        XCTAssertEqual(cmp.rows.count, 7)
        XCTAssertEqual(cmp.rows.first?.sample, "CPUC-GO166-DOCUMENT__2021-07-28-166__2022-04-27-166", "LAB-2646: r01's warrant is keyed by its docket")
        XCTAssertTrue(cmp.rows.first?.current.hasPrefix("CPUC General Order 166") == true)
        XCTAssertTrue(cmp.rows.first?.candidate.hasPrefix("no recorded reply for moonshot/kimi-k3") == true)
        XCTAssertTrue(cmp.candidateCheck.passes)
        XCTAssertEqual(cmp.candidate.kind, "open-weight")
        XCTAssertEqual(w.model, "claude-haiku-4-5", "nothing changes until one is picked (D38)")
        XCTAssertThrowsError(try w.pick("qwen3-1.7b-class"))
        try w.pick("moonshot/kimi-k3")
        XCTAssertEqual(w.model, "moonshot/kimi-k3")
        let written = try w.save()
        XCTAssertEqual(written, ["agents/warrant-writer.yaml", "recipes/docket-change-to-action.yaml"])
        let recipe = try SystemProject.load(root).files["recipes/docket-change-to-action.yaml"]
        XCTAssertEqual(recipe?["roles"]?["interpreter"]?["model"]?.string, "moonshot/kimi-k3")
    }

    func testThePromptStripReordersAndAnEditMakesANewVersion() throws {
        let root = try projectCopy()
        var w = try agent("warrant-writer", root)
        let s = w.promptStrip
        XCTAssertEqual(s.map(\.body), ["Three sentences: what changed, who it affects, the recommended action", "cite section addresses", "facts only"])
        w.moveSection("s3", to: 0)
        XCTAssertEqual(w.promptStrip.map(\.body).first, "facts only")
        XCTAssertTrue(w.instructionsEdited)
        // Sections are numbered by place: after the move, s3 is "cite section addresses".
        w.editSection("s3", body: "cite section addresses as old → new")
        let written = try w.save()
        XCTAssertEqual(written, ["agents/warrant-writer.yaml"])
        let back = try agent("warrant-writer", root)
        XCTAssertEqual(back.version, 2)
        XCTAssertEqual(back.versionLine.prefix(2), "v2")
        XCTAssertEqual(back.agent["instructions"]?.string, "facts only; Three sentences: what changed, who it affects, the recommended action; cite section addresses as old → new.")
        XCTAssertEqual(back.agent["instructions_history"]?.array.first?["version"], 1)
        XCTAssertTrue(back.agent["instructions_history"]?.array.first?["instructions"]?.string?.hasPrefix("Three sentences") == true)
        // A save with no prompt edit keeps the version.
        var again = back
        again.setHarness("labs-core-reasoner-2")
        try again.save()
        XCTAssertEqual(try agent("warrant-writer", root).version, 2)
    }

    func testContextChipsAreTypeChecked() throws {
        var w = try agent("warrant-writer")
        w.addSection("Read {{affected}}, {{verified:citations}}, {{affected:warrant}}, {{frames}} and {{nothing}}")
        let c = Dictionary(w.chips.map { ($0.name + ($0.declared.map { ":" + $0.rawValue } ?? ""), $0) }, uniquingKeysWith: { a, _ in a })
        XCTAssertEqual(c["affected"]?.ok, true)
        XCTAssertEqual(c["affected"]?.resolved, "citations")
        XCTAssertEqual(c["verified:citations"]?.ok, true, "verified widens to citations")
        XCTAssertEqual(c["affected:warrant"]?.ok, false)
        XCTAssertEqual(c["affected:warrant"]?.problem, "affected is citations, not warrant")
        XCTAssertEqual(c["frames"]?.resolved, "context")
        XCTAssertEqual(c["nothing"]?.ok, false)
        XCTAssertEqual(w.slot(.instructions).problem, "2 chips do not fit")
    }

    func testAPermissionTileBeyondTheRecipesWritesTurnsRed() throws {
        var w = try agent("warrant-writer")
        XCTAssertEqual(w.recipeWrites, ["case", "warrant", "result", "agents"])
        XCTAssertTrue(w.tiles.filter(\.beyondRecipe).isEmpty)
        XCTAssertEqual(w.tiles.first { $0.verb == .write && $0.resource == "case" }?.on, true)
        w.setTile(.write, "register", on: true)
        let red = try XCTUnwrap(w.tiles.first { $0.verb == .write && $0.resource == "register" })
        XCTAssertTrue(red.beyondRecipe)
        XCTAssertTrue(red.why?.hasPrefix("no recipe warrant-writer plays in writes register") == true)
        XCTAssertEqual(w.slot(.permissions).problem, "writes beyond its recipe: register")
        w.setTile(.write, "register", on: false)
        XCTAssertNil(w.slot(.permissions).problem)
        // Calls default to the tools-and-context list; switching one off writes permissions.calls.
        XCTAssertEqual(w.tiles.filter { $0.verb == .call && $0.on }.map(\.resource), ["citations", "evidence", "frames"])
        w.setTile(.call, "evidence", on: false)
        XCTAssertEqual(w.agent["permissions"]?["calls"]?.strings, ["frames", "citations"])
        // An agent in no recipe has nothing to compare with: no tile is red.
        var j = try agent("judge")
        j.setTile(.write, "register", on: true)
        XCTAssertNil(j.recipeWrites)
        XCTAssertTrue(j.tiles.filter(\.beyondRecipe).isEmpty)
    }

    func testSavingAnAgentKeepsTheFilesOrderAndTheReferenceIsReadOnly() throws {
        let root = try projectCopy()
        var w = try agent("warrant-writer", root)
        let before = try text(root, "agents/warrant-writer.yaml")
        w.setTile(.read, "register", on: false)
        try w.save()
        let after = try text(root, "agents/warrant-writer.yaml")
        XCTAssertLessThanOrEqual(changedLines(before, after), 4)
        var ref = try AgentBuilder.load(Self.reference, agent: "warrant-writer", readOnly: true)
        ref.setHarness("x")
        XCTAssertThrowsError(try ref.save())
    }
}
